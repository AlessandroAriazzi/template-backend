# CLAUDE.md

Context per agenti di coding. Backend template FastAPI (modular monolith) per web/mobile/SaaS.

## Overview

- **Stack**: FastAPI async, SQLAlchemy 2.0 async, PostgreSQL, Alembic, Pydantic 2, structlog.
- **Multi-cloud**: backend svincolato dal provider. Env `CLOUD_PROVIDER` (`gcp`|`aws`|`azure`|
  `local`) seleziona **auth** (`src/core/auth/`: Firebase/Cognito/Entra/Local) e **DB engine**
  (`src/config/database.py`: Cloud SQL Connector per gcp, `DATABASE_URL` per gli altri). Il
  codice di dominio (`core`/`shared`/`features`) non cambia mai. Default `local` (gira ovunque).
- **Architettura**: modular monolith a domini verticali in `src/features/*`. Non microservizi.
- **Feature reali**: `items/` = feature di riferimento completa (6 file, paginazione + soft
  delete + ownership). `auth/` = solo lettura claims normalizzati (niente `models.py`/`repository.py`).
- Doc: `documentation/README.md` (indice provider), `documentation/ARCHITECTURE.md`. Setup per
  provider in `documentation/{local,gcp,aws,azure}/`. Aggiungere feature: skill `/add-feature`.

## Comandi (sempre via `uv`)

```bash
uv sync                                   # deps core (local). Cloud: --extra gcp|aws|azure
uv run uvicorn main:app --reload          # dev server su :8000
uv run pytest                             # test
uv run ruff check src/ tests/             # lint
uv run ruff format src/ tests/            # format
uv run mypy src/                          # type-check (strict)
uv run alembic revision --autogenerate -m "create X table"   # nuova migrazione
uv run alembic upgrade head               # applica migrazioni
```

Lavoro locale: prefissa i comandi che toccano DB/settings con
`ENV_FILE=configurations/local/.env.local` (imposta `CLOUD_PROVIDER=local`, `DATABASE_URL`,
`LOCAL_JWT_SECRET`). Postgres locale: `docker compose -f configurations/local/docker-compose.yml up -d`.

Quality gate CI (`bitbucket-pipelines.yml`): ruff check + ruff format --check + mypy + pytest.
**Prima di dire "fatto": ruff, mypy e pytest devono passare.**

**Root neutra**: la radice è svincolata dal cloud (default `local`/on-prem). `bitbucket-pipelines.yml`
a root = solo quality gate; il deploy per-cloud si abilita copiando `configurations/<cloud>/bitbucket-pipelines.example.yml`.
Build immagine sempre server-side; l'ignore del contesto è nativo per provider (non esistono
`.awsignore`/`.acrignore`): gcp `.gcloudignore` (in `configurations/gcp/`, da copiare a root),
aws `.gitattributes` (`export-ignore`, root), azure `.dockerignore` (root). Buildspec AWS è inline
nel modulo Terraform (nessun `buildspec.yml` nel repo).

## Architettura a layer

```
router.py  →  service.py  →  repository.py  →  models.py
   (HTTP)      (business)      (query DB)       (ORM)
```

- Router non tocca mai il repository. Service non sa nulla di HTTP. Repository non ha business logic.
- **Import rule**: una feature può importare `core/`, `shared/`, `config/`, e i `models.py` di
  altre feature (per FK). **Mai** `schemas.py` o `service.py` di un'altra feature.
- `core/` = infrastruttura HTTP pura (auth, exceptions, middleware). `shared/` = dominio
  condiviso (mixin ORM, `PaginatedResponse`, utils).
- **Auth astratta** (`src/core/auth/`): `AuthProvider` Protocol + provider per cloud +
  `get_auth_provider()` factory (import SDK lazy). Ogni provider ritorna claims normalizzati
  `{uid, email, name, email_verified}`. Nuovo IdP = nuovo provider + branch nel factory.

## Convenzioni (dal codice reale — seguirle)

- **Tutto `async`.** Ogni endpoint fa `await` sul service.
- **Modelli**: `Mapped[...] = mapped_column(...)` (SQLAlchemy 2.0). Ereditano `Base` +
  `TimestampMixin`; aggiungere `SoftDeleteMixin` se serve soft delete. Vedi
  `src/shared/models/base.py`.
- **Schemi Pydantic 2**: `model_config = ConfigDict(from_attributes=True)` per le response ORM.
- **Errori**: sollevare sottoclassi di `AppError` (`NotFoundError`, `ForbiddenError`,
  `ConflictError`, `ValidationError`, `UnauthorizedError`) da `src/core/exceptions.py` — **mai**
  `HTTPException`. Gli handler in `src/core/exception_handlers.py` mappano a status + envelope
  unico `{"error", "message", ["details"]}`.
- **Auth**: `current_user: dict[str, Any] = Depends(get_current_user)`; `current_user["uid"]` =
  owner. Ogni risorsa filtra/valida per `owner_uid`.
- **Paginazione**: `PaginatedResponse[T]` da `src/shared/schemas/pagination.py` (campi
  `items,total,page,page_size,pages`). Endpoint list: `Query(page, ge=1)`,
  `Query(page_size, ge=1, le=100)`.
- **DI**: ogni feature ha `dependencies.py` con factory `get_<name>_service(db=Depends(get_db))`.
- **Log**: `structlog.get_logger()`, eventi `{entità}.{azione}.{esito}` (es. `item.create.ok`).
  Mai loggare token/password/PII.

## Database & migrazioni

- Naming convention su `Base.metadata` → nomi indici/vincoli deterministici.
- `migrations/env.py` fa **auto-discovery** dei modelli: **non** importare a mano il modello
  in `env.py` quando aggiungi una feature.
- **Nessuna migrazione baseline** in `migrations/versions/`: il primo
  `alembic revision --autogenerate` del progetto genera lo schema iniziale.
- Engine per provider: `DATABASE_URL` (asyncpg) per local/aws/azure/on-prem; Cloud SQL
  Connector per gcp. `migrations/env.py` rispecchia la stessa logica (psycopg2 / pg8000).

## Testing & tipi

- `pytest-asyncio` in `auto` mode: i test `async` non richiedono decoratori.
- **Unit test** (`test_service.py`): service con repo `AsyncMock`. Girano **offline**, senza DB.
- **Integration test** (`test_router.py`): fixture `client` → richiede un Postgres raggiungibile
  (compose locale o dev cloud). `tests/conftest.py` imposta env di default `local` a import-time
  così il resto della suite importa **offline**.
- **Auth test** (`tests/core/auth/`, `tests/features/auth/test_auth_e2e.py`): girano offline —
  JWKS/discovery mockati, HS256 in-process. Coprono normalizzazione claims e catena `/auth/me`.
- **mypy strict** + plugin `pydantic.mypy`. Usare `dict[str, Any]`, mai `dict` nudo (viola
  `disallow_any_generics`). Annotare i tipi di ritorno.
- **ruff**: set esteso; `ignore = ["E501", "B008"]`. `B008` è ignorato perché `Depends()`/
  `Query()` nei default degli argomenti è il pattern idiomatico FastAPI.

## Gotcha

- `settings` (`src/config/settings.py`) valida le env **per provider** con `@model_validator`:
  l'import fallisce con messaggio chiaro se mancano le var richieste dal `CLOUD_PROVIDER` scelto
  (es. `local` richiede `DATABASE_URL` + `LOCAL_JWT_SECRET`; `gcp` `PROJECT_ID` + Cloud SQL).
- `DATABASE_URL` è la connection string standard (asyncpg). `LOCAL_DB_URL` resta come **alias
  retro-compatibile** (`settings.database_url` fa da fallback).
- SDK cloud (`firebase-admin`, Cloud SQL Connector, ecc.) sono negli extra e importati **lazy**:
  con `CLOUD_PROVIDER=local` non servono. `uv sync --extra <provider>` per il cloud target.
- `ENVIRONMENT` è `Literal["development","production"]`.
