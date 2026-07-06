# Backend Template — FastAPI multi-cloud (GCP / AWS / Azure / on-prem)

Template backend Python **svincolato dal cloud provider**. Forkalo e usalo su Google Cloud,
AWS, Azure o **puramente in locale/on-premise**. Il codice di dominio non cambia mai: una sola
env var, **`CLOUD_PROVIDER`** (`gcp` | `aws` | `azure` | `local`), seleziona auth e connessione
DB. Architettura a domini verticali, infrastruttura come codice con Terraform per ogni cloud.

---

## Matrice provider

| `CLOUD_PROVIDER` | Auth | Compute | Database | IaC |
|---|---|---|---|---|
| `local` | JWT HS256 (dev) | Uvicorn / Docker | Postgres (qualsiasi) | docker-compose |
| `gcp` | Firebase Auth | Cloud Run | Cloud SQL | Terraform |
| `aws` | Cognito | ECS Fargate + ALB | RDS PostgreSQL | Terraform |
| `azure` | Entra External ID | Container Apps | PostgreSQL Flexible | Terraform |

## Stack comune (tutti i provider)

| Layer | Tecnologia |
|---|---|
| Framework | FastAPI 0.111+ (async) |
| ORM | SQLAlchemy 2.0 async |
| Database | PostgreSQL |
| Migrazioni | Alembic |
| Auth | astrazione `src/core/auth/` (verifica JWT/JWKS) |
| Validazione | Pydantic 2.x |
| Logging | structlog |
| Runtime | Uvicorn / Gunicorn |
| Dipendenze | uv + `pyproject.toml` (extra `gcp`/`aws`/`azure`) |
| CI/CD | Bitbucket Pipelines |

---

## Da dove iniziare — ordine di lettura della documentazione

Tutta la documentazione di dettaglio è in [`documentation/`](documentation/):

| # | File | Quando leggerlo |
|---|---|---|
| 1 | **`README.md`** (questo) | Panoramica, matrice provider, quick start. |
| 2 | [`documentation/README.md`](documentation/README.md) | Indice: scegli il provider e il relativo setup. |
| 3 | [`documentation/ARCHITECTURE.md`](documentation/ARCHITECTURE.md) | Capire **come è fatto**: stack, astrazione multi-cloud, architettura a domini, flusso richiesta. |
| 4 | [`documentation/UV_PYPROJECT.md`](documentation/UV_PYPROJECT.md) | Gestione dipendenze: uv, `pyproject.toml`, extra per-provider. |
| 5 | Setup del tuo provider | [local](documentation/local/SETUP_LOCAL.md) · [gcp](documentation/gcp/SETUP_DEV.md) · [aws](documentation/aws/SETUP.md) · [azure](documentation/azure/SETUP.md) |

**Percorso minimo (locale/on-prem)**: 1 → 3 → [local/SETUP_LOCAL.md](documentation/local/SETUP_LOCAL.md).
**Percorso cloud**: 1 → 2 → 3 → setup del provider scelto.

---

## Struttura della repository

```
├── main.py                     # Entry point (espone l'app a Gunicorn/Uvicorn)
├── pyproject.toml              # Dipendenze core + extra gcp/aws/azure + config tool
├── uv.lock                     # Lock versioni esatte (committato, riproducibile)
├── Dockerfile                  # Multi-stage build (uv) — usato da tutti i provider
├── alembic.ini                 # Configurazione Alembic
├── bitbucket-pipelines.yml     # Pipeline CI/CD (GCP; template aws/azure in configurations/)
│
├── src/
│   ├── app.py                  # Factory create_app() + lifespan + middleware
│   ├── config/                 # settings (selettore CLOUD_PROVIDER), database (engine async)
│   ├── core/                   # Infrastruttura HTTP: exceptions, middleware, dependencies
│   │   └── auth/               # Astrazione auth: firebase/cognito/entra/local + factory
│   ├── shared/                 # Modelli base, schemi e utility condivisi
│   ├── features/               # Domini verticali (auth, items)
│   └── api/                    # Router aggregatore /api/v1
│
├── migrations/                 # Alembic — env.py + versions/ (versioning schema DB)
├── tests/                      # pytest + pytest-asyncio (unit + integration)
├── scripts/                    # check_db.py, seed_data.py
│
├── configurations/
│   ├── local/                  # docker-compose Postgres + .env.local + make_dev_token.py
│   ├── gcp/                    # terraform + script gcloud (Cloud Run, Cloud SQL, Secret Mgr)
│   ├── aws/                    # terraform + script (ECS Fargate, RDS, Cognito, ECR)
│   └── azure/                  # terraform + script (Container Apps, Postgres, ACR, Entra)
│       # ogni cloud: terraform/{modules/backend-infra, environments/{dev,prod}} + scripts/
│
└── documentation/              # local/ gcp/ aws/ azure/ + ARCHITECTURE.md + README indice
```

> **Infrastruttura**: uno stack **Terraform** per cloud (`configurations/<provider>/terraform`),
> pattern modulo unico flag-driven + ambienti dev/prod. L'ambiente `local` usa docker-compose.

---

## Setup infrastruttura (per provider)

Il provisioning è **una tantum** per ambiente. Ogni cloud ha la sua guida passo-passo:

| Provider | Guida | Sintesi |
|---|---|---|
| **Locale/on-prem** | [local/SETUP_LOCAL.md](documentation/local/SETUP_LOCAL.md) | `docker compose up` + `.env.local` + migrazioni. Nessun cloud. |
| **GCP** | [gcp/SETUP_DEV.md](documentation/gcp/SETUP_DEV.md) · [gcp/SETUP_PROD.md](documentation/gcp/SETUP_PROD.md) | Terraform (VPC, Cloud SQL, SA, Secret Mgr) + `init_secrets.sh`. |
| **AWS** | [aws/SETUP.md](documentation/aws/SETUP.md) | Terraform (VPC, RDS, ECS Fargate+ALB, Cognito, ECR, Secrets Mgr). |
| **Azure** | [azure/SETUP.md](documentation/azure/SETUP.md) | Terraform (Container Apps, Postgres Flexible, ACR, Entra, Key Vault). |

Prerequisiti comuni: [uv](https://docs.astral.sh/uv/), Docker. Per i cloud: Terraform ≥ 1.5 +
la CLI del provider (`gcloud` / `aws` / `az`). Dettagli nella guida del provider.

---

## Come usare questo template

### Opzione A — Import su Bitbucket (consigliata)

Crea una nuova repository su Bitbucket → **Import repository** → inserisci l'URL di questo template.
Ottieni una copia pulita e indipendente, senza storia fork.

### Opzione B — Clone manuale

```bash
git clone <url-template> nome-progetto
cd nome-progetto
rm -rf .git
git init
git remote add origin <url-nuova-repo>
git add .
git commit -m "Initial commit from template"
git push -u origin main
```

---

## Quick start (locale, nessun cloud)

```bash
# 1. Clona e installa le dipendenze core (nessun SDK cloud richiesto)
git clone <url-repo-progetto> && cd nome-progetto
uv sync                       # uv: curl -LsSf https://astral.sh/uv/install.sh | sh

# 2. Avvia PostgreSQL locale
docker compose -f configurations/local/docker-compose.yml up -d

# 3. Migrazioni + server (env già pronto in configurations/local/.env.local)
ENV_FILE=configurations/local/.env.local uv run alembic upgrade head
ENV_FILE=configurations/local/.env.local uv run uvicorn main:app --reload --port 8000

# 4. Token di test + chiamata autenticata
TOKEN=$(ENV_FILE=configurations/local/.env.local uv run python configurations/local/scripts/make_dev_token.py)
curl -H "Authorization: Bearer $TOKEN" http://localhost:8000/api/v1/auth/me
```

Backend su `http://localhost:8000` · Swagger UI su `/docs`. Guida completa:
[local/SETUP_LOCAL.md](documentation/local/SETUP_LOCAL.md). Per un cloud, imposta
`CLOUD_PROVIDER` e segui la guida del provider.

> `uv run <comando>` esegue nel venv `.venv` senza attivarlo. La prima migrazione genera lo
> schema: `alembic revision --autogenerate -m "initial schema"` (vedi guida locale).

---

## Comandi utili

```bash
# Applicare migrazioni
uv run alembic upgrade head

# Generare nuova migrazione dopo modifica a models.py
uv run alembic revision --autogenerate -m "descrizione modifica"

# Rollback ultima migrazione
uv run alembic downgrade -1

# Verifica connessione DB
uv run python scripts/check_db.py

# Popola DB con dati di test
uv run python scripts/seed_data.py

# Esegui test
uv run pytest

# Solo test unitari (veloci, nessuna connessione esterna)
uv run pytest tests/features/*/test_service.py tests/core/

# Lint e format
uv run ruff check src/
uv run ruff format src/

# Aggiungere / aggiornare dipendenze (vedi UV_PYPROJECT.md)
uv add <pacchetto>            # runtime
uv add --dev <pacchetto>      # sviluppo
uv lock --upgrade-package <pacchetto>
```

---

## Deploy

Deploy manuale per ogni cloud (legge la config dagli output Terraform):

| Provider | Comando |
|---|---|
| **GCP** | `bash configurations/gcp/deploy_dev.sh` (prod: pipeline su `main`, vedi [gcp/CICD_PIPELINE.md](documentation/gcp/CICD_PIPELINE.md)) |
| **AWS** | `ENVIRONMENT=dev bash configurations/aws/scripts/deploy.sh` |
| **Azure** | `ENVIRONMENT=dev bash configurations/azure/scripts/deploy.sh` |

Flusso comune: **build immagine → migrazione DB → deploy servizio**. Se la migrazione fallisce,
il deploy si blocca. I segreti (es. `DATABASE_URL`) sono iniettati dal secret store del cloud
(Secret Manager / Secrets Manager / Key Vault). Template pipeline per-cloud in
`configurations/<provider>/`.

---

## Aggiungere una nuova feature

1. Crea `src/features/nome-feature/` con i 6 file del pattern:
   `models.py`, `schemas.py`, `repository.py`, `service.py`, `router.py`, `dependencies.py`
2. Registra il router in `src/api/router.py`
3. Genera la migrazione: `uv run alembic revision --autogenerate -m "create nome_feature table"`
4. Applica: `uv run alembic upgrade head`

> Il modello **non** va importato a mano in `migrations/env.py`: l'autogenerate fa
> auto-discovery di ogni `src/features/*/models.py`.

Consulta `src/features/items/` come feature di riferimento — mostra il pattern completo con
**paginazione** (`PaginatedResponse`) e **soft delete** (`SoftDeleteMixin`).
