# CLAUDE.md

Context per agenti di coding. Backend template FastAPI (modular monolith) per web/mobile/SaaS.

## Overview

- **Stack**: FastAPI async, SQLAlchemy 2.0 async, PostgreSQL su Cloud SQL (Cloud SQL Python
  Connector), Alembic, Pydantic 2, Firebase Auth (JWT), structlog. Deploy su Cloud Run.
- **Architettura**: modular monolith a domini verticali in `src/features/*`. Non microservizi.
- **Feature reali**: `items/` = feature di riferimento completa (6 file, paginazione + soft
  delete + ownership). `auth/` = solo lettura claims Firebase (niente `models.py`/`repository.py`).
- Doc dettagliata: `documentation/BACKEND_STACK_GCP.md`. Aggiungere feature: skill `/add-feature`.

## Comandi (sempre via `uv`)

```bash
uv sync                                   # installa deps (runtime + dev) da uv.lock
uv run uvicorn main:app --reload          # dev server su :8000
uv run pytest                             # test
uv run ruff check src/ tests/             # lint
uv run ruff format src/ tests/            # format
uv run mypy src/                          # type-check (strict)
uv run alembic revision --autogenerate -m "create X table"   # nuova migrazione
uv run alembic upgrade head               # applica migrazioni
```

Quality gate CI (`bitbucket-pipelines.yml`): ruff check + ruff format --check + mypy + pytest.
**Prima di dire "fatto": ruff, mypy e pytest devono passare.**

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

## Testing & tipi

- `pytest-asyncio` in `auto` mode: i test `async` non richiedono decoratori.
- **Unit test** (`test_service.py`): service con repo `AsyncMock`. Girano **offline**, senza DB.
- **Integration test** (`test_router.py`): fixture `client` → **richiede Cloud SQL dev** (env
  vars + credenziali). ⚠️ Non gira offline. Le fixture `client_ci`/`mock_db` in `conftest.py`
  esistono ma sono **inutilizzate** (codice morto).
- **mypy strict** + plugin `pydantic.mypy`. Usare `dict[str, Any]`, mai `dict` nudo (viola
  `disallow_any_generics`). Annotare i tipi di ritorno.
- **ruff**: set esteso; `ignore = ["E501", "B008"]`. `B008` è ignorato perché `Depends()`/
  `Query()` nei default degli argomenti è il pattern idiomatico FastAPI.

## Gotcha

- `settings` (`src/config/settings.py`) richiede env vars obbligatorie: `PROJECT_ID`,
  `INSTANCE_CONNECTION_NAME`, `DB_USER`, `DB_NAME`. Senza, l'import fallisce.
- Senza `LOCAL_DB_URL`, `Connector()` in `src/config/database.py` richiede credenziali GCP
  (ADC) già a import-time. Per lavoro offline impostare `LOCAL_DB_URL`.
- `ENVIRONMENT` è `Literal["development","production"]`.
