# Backend Template — FastAPI + SQLAlchemy + GCP

Template backend Python per progetti Cloud Run su Google Cloud Platform.
Architettura a domini verticali, autenticazione Firebase, database Cloud SQL PostgreSQL,
infrastruttura come codice con Terraform.

---

## Stack

| Layer | Tecnologia |
|---|---|
| Framework | FastAPI 0.111+ (async) |
| ORM | SQLAlchemy 2.0 async |
| Database | PostgreSQL su Cloud SQL |
| Connessione DB | Cloud SQL Python Connector |
| Migrazioni | Alembic |
| Autenticazione | Firebase Admin SDK (JWT) |
| Validazione | Pydantic 2.x |
| Logging | structlog (JSON su Cloud Run) |
| Runtime | Uvicorn / Gunicorn |
| Dipendenze | uv + `pyproject.toml` + `uv.lock` |
| Infrastruttura GCP | Cloud Run, Cloud Build, Artifact Registry, Secret Manager |
| Infrastruttura (IaC) | Terraform (modulo `backend-infra`, ambienti dev/prod) |
| CI/CD | Bitbucket Pipelines |

---

## Da dove iniziare — ordine di lettura della documentazione

Tutta la documentazione di dettaglio è in [`documentation/`](documentation/). Leggila in
quest'ordine per orientarti:

| # | File | Quando leggerlo |
|---|---|---|
| 1 | **`README.md`** (questo) | Panoramica, struttura repo, quick start. |
| 2 | [`documentation/BACKEND_STACK_GCP.md`](documentation/BACKEND_STACK_GCP.md) | Capire **come è fatto**: stack, architettura a domini, flusso richiesta, scelte GCP. |
| 3 | [`documentation/UV_PYPROJECT.md`](documentation/UV_PYPROJECT.md) | Gestione dipendenze quotidiana: uv, `pyproject.toml`, `uv.lock`. |
| 4 | [`documentation/SETUP_DEV.md`](documentation/SETUP_DEV.md) | **Primo provisioning** dell'ambiente dev (Terraform + secret). |
| 5 | [`documentation/SETUP_PROD.md`](documentation/SETUP_PROD.md) | Provisioning ambiente prod (VPC, IP privato, HA, backup). |
| 6 | [`documentation/OPERAZIONI_GCP.md`](documentation/OPERAZIONI_GCP.md) | Reference operativa: backend state, secret, deploy, troubleshooting GCP. |
| 7 | [`documentation/CICD_PIPELINE.md`](documentation/CICD_PIPELINE.md) | Pipeline CI/CD: test → build → migrazione → deploy. |

**Percorso minimo per sviluppare in locale**: 1 → 3 → [Quick start](#quick-start-per-nuovi-sviluppatori).
**Percorso per chi fa il provisioning GCP**: 1 → 2 → 4 (→ 5 per prod) → 6.

---

## Struttura della repository

```
├── main.py                     # Entry point (espone l'app a Gunicorn/Uvicorn)
├── pyproject.toml              # Dipendenze runtime + gruppo dev + config tool
├── uv.lock                     # Lock versioni esatte (committato, riproducibile)
├── Dockerfile                  # Multi-stage build (uv) per Cloud Run
├── alembic.ini                 # Configurazione Alembic
├── bitbucket-pipelines.yml     # Pipeline CI/CD
├── .env.example                # Template variabili d'ambiente (placeholder)
├── .dockerignore / .gcloudignore / .gitignore   # Esclusioni build/deploy/git
│
├── src/
│   ├── app.py                  # Factory create_app() + lifespan + middleware
│   ├── config/                 # settings, database (engine async), firebase
│   ├── core/                   # Infrastruttura HTTP: security, exceptions, dependencies
│   ├── shared/                 # Modelli base, schemi e utility condivisi
│   ├── features/               # Domini verticali
│   │   ├── auth/
│   │   └── items/              # Feature di riferimento (pattern completo)
│   └── api/                    # Router aggregatore /api/v1
│
├── migrations/                 # Alembic — env.py + versions/ (versioning schema DB)
├── tests/                      # pytest + pytest-asyncio (unit + integration)
│
├── scripts/
│   ├── check_db.py             # Verifica connessione DB
│   └── seed_data.py            # Popola DB con dati di test
│
├── configurations/
│   ├── deploy_dev.sh           # Deploy manuale su Cloud Run DEV (build → migra → deploy)
│   ├── init_secrets.sh         # Post-Terraform: utenti DB, permessi SQL, valori secret
│   ├── ci_gcloud_setup.sh      # Autenticazione gcloud usata dalla pipeline CI/CD
│   └── terraform/
│       ├── bootstrap_state.sh  # Crea il bucket GCS per lo state (con versioning)
│       ├── modules/
│       │   └── backend-infra/  # Modulo riusabile: VPC, Cloud SQL, SA, Secrets, AR, GCS
│       │       ├── main.tf
│       │       ├── variables.tf
│       │       └── outputs.tf
│       └── environments/
│           ├── dev/            # main.tf, variables.tf, terraform.tfvars, backend.hcl.example
│           └── prod/           # idem (VPC, IP privato, HA, backup, CI/CD SA)
│
└── documentation/              # Documentazione di dettaglio (vedi ordine di lettura sopra)
```

> **Nota infrastruttura**: il provisioning è interamente **Terraform**. Gli script bash
> legacy (`setup_dev/`, `setup_prod/`) sono stati rimossi. Il deploy di **prod** non è uno
> script ma la **pipeline CI/CD** (merge su `main`); `deploy_dev.sh` resta per il deploy
> manuale di dev.

---

## Setup infrastruttura GCP

Gestita con **Terraform** (VPC, Cloud SQL, Service Account, Artifact Registry, Secret Manager).
Eseguire **una sola volta** per ambiente. Guida passo-passo: [`SETUP_DEV.md`](documentation/SETUP_DEV.md) / [`SETUP_PROD.md`](documentation/SETUP_PROD.md).

### Prerequisiti

- [Terraform >= 1.5](https://developer.hashicorp.com/terraform/install)
- [uv](https://docs.astral.sh/uv/) — `curl -LsSf https://astral.sh/uv/install.sh | sh`
- `gcloud auth login` e `gcloud auth application-default login`
- `cloud-sql-proxy` — [installazione](https://cloud.google.com/sql/docs/postgres/sql-proxy)
- `psql` — `brew install libpq` (macOS) o `apt install postgresql-client` (Linux)

### Flusso di provisioning (dev)

```bash
# 1. Compila i placeholder in configurations/terraform/environments/dev/terraform.tfvars
#    (project_id, app_name, db_name, region, ...)

# 2. Crea il bucket GCS per lo state Terraform (con versioning) e configura il backend
cd configurations/terraform
bash bootstrap_state.sh your-project-id europe-west1
cd environments/dev
cp backend.hcl.example backend.hcl          # imposta bucket = "your-project-id-tfstate"
terraform init -backend-config=backend.hcl

# 3. Crea VPC, Cloud SQL, SA, Artifact Registry, Secret Manager (struttura)
terraform plan          # verifica prima
terraform apply

# 4. Init secrets: utenti DB, permessi SQL, valori in Secret Manager
cd -                    # torna alla root del progetto
ENVIRONMENT=dev bash configurations/init_secrets.sh
```

> Stessa sequenza per **prod** sostituendo `dev` con `prod`. In prod il bucket state è
> obbligatorio e separato da quello Cloud Build (vedi `SETUP_PROD.md`).

### Cosa crea Terraform vs init_secrets.sh

| Risorsa | Terraform | init_secrets.sh |
|---|---|---|
| VPC, subnet, VPC peering (prod) | ✅ | — |
| Cloud SQL instance + database | ✅ | — |
| Service Account + IAM bindings | ✅ | — |
| Artifact Registry + GCS bucket | ✅ | — |
| Secret Manager (struttura vuota) | ✅ | — |
| Utenti PostgreSQL (owner, app) | — | ✅ |
| Permessi SQL (GRANT, DEFAULT PRIVILEGES) | — | ✅ |
| Valori dei secret | — | ✅ |
| IAM Cloud Run Service Agent (VPC egress prod) | — | ✅ |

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

## Quick start per nuovi sviluppatori

```bash
# 1. Clona la repo del progetto
git clone <url-repo-progetto>
cd nome-progetto

# 2. Installa dipendenze da uv.lock (crea il venv .venv e lo popola)
#    uv: curl -LsSf https://astral.sh/uv/install.sh | sh
uv sync --frozen

# 3. Copia e compila il file di configurazione
cp .env.example .env.development
# Apri .env.development e compila i valori (chiedi al team lead i segreti DEV)

# 4. Autentica con Google Cloud (per Cloud SQL Connector e Firebase ADC)
gcloud auth application-default login

# 5. Applica le migrazioni Alembic sul DB di DEV
uv run alembic upgrade head

# 6. Avvia il backend in sviluppo
uv run uvicorn main:app --reload --port 8000
```

Backend disponibile su: `http://localhost:8000`
Swagger UI: `http://localhost:8000/docs`

> `uv run <comando>` esegue il comando dentro il venv `.venv` senza doverlo attivare.
> In alternativa attiva il venv una volta: `source .venv/bin/activate`.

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

| Ambiente | Come | Dettagli |
|---|---|---|
| **DEV** | `bash configurations/deploy_dev.sh` | Deploy manuale. Legge la configurazione dagli output Terraform (nessun placeholder da modificare). |
| **PROD** | Pipeline CI/CD (merge su `main`) | Vedi [`CICD_PIPELINE.md`](documentation/CICD_PIPELINE.md). |

Ogni deploy esegue in sequenza: **build immagine → migrazione database (Cloud Run Job) → deploy servizio**. Se la migrazione fallisce, il deploy si blocca. I segreti vengono letti automaticamente da Secret Manager.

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
