# CI/CD Pipeline — Bitbucket Pipelines

## Panoramica

Il deploy in produzione è automatizzato tramite **Bitbucket Pipelines**. Il flusso standard è:

```
feature branch → PR verso main-dev → merge → PR verso main → approvazione → merge → deploy automatico
```

Nessun deploy manuale è necessario per produzione: basta fare merge su `main` con PR approvata.
Non esiste uno script di deploy prod: la produzione è **solo** la pipeline su merge in `main`.
`configurations/gcp/deploy_dev.sh` resta per i deploy manuali in **development**.

---

## Flusso completo

### Pipeline A — Su ogni PR verso `main`
Scatta automaticamente quando si apre o aggiorna una PR con destinazione `main`.

```
Step 1: Lint, Typecheck & Tests
        ruff check → ruff format --check → mypy src/ → pytest
```

Se un qualsiasi controllo (lint, format, type, test) fallisce, Bitbucket blocca il merge.

### Pipeline B — Su ogni merge in `main`
Scatta automaticamente dopo il merge.

```
Step 1: Lint, Typecheck & Tests
Step 2: Build & Push immagine Docker (tag = SHA commit, es. a1b2c3d)
Step 3: Database Migration (Cloud Run Job)
Step 4: Deploy Cloud Run
```

Se un qualsiasi step fallisce, il pipeline si ferma e i successivi non vengono eseguiti.

---

## deploy_dev.sh — Flusso sviluppo locale

`configurations/gcp/deploy_dev.sh` è lo script per deploy manuali sull'ambiente **development**.
Non include migrazione database (che va eseguita separatamente con `alembic upgrade head`).

```
Step 1: Tests (pytest — blocca deploy se regression)
Step 2: Abilita API GCP necessarie
Step 3: Verifica / crea bucket Cloud Build
Step 4: Verifica / crea repository Artifact Registry
Step 5: Build & Push immagine Docker (tag :latest)
Step 6: Deploy Cloud Run (dev)
```

Per eseguire le migrazioni in development:
```bash
# Con Cloud SQL Auth Proxy attivo (porta 5432 locale)
alembic upgrade head
```

---

## File coinvolti

| File | Ruolo |
|---|---|
| `bitbucket-pipelines.yml` | Definizione della pipeline (copiare da `configurations/gcp/bitbucket-pipelines.example.yml`; la root è neutra) |
| `.gcloudignore` | Esclusioni upload Cloud Build — copiare da `configurations/gcp/.gcloudignore` a root (`gcloud builds submit` lo cerca in root; fallback `.gitignore`) |
| `configurations/gcp/ci_gcloud_setup.sh` | Script condiviso: installa gcloud CLI e autentica SA CI/CD (usato dagli step pipeline) |
| `configurations/gcp/deploy_dev.sh` | Deploy manuale ambiente dev (include test, esclude migrazione) |
| `pyproject.toml` | Dipendenze dev (`pytest`, `ruff`, `mypy`, ...) in `[dependency-groups] dev` |
| `tests/` | Suite di test |
| `configurations/gcp/terraform/modules/backend-infra/` | Modulo Terraform con SA CI/CD |
| `configurations/gcp/terraform/environments/prod/` | Ambiente prod con `enable_cicd_sa = true` |

---

## Infrastruttura GCP — Service Account CI/CD

Il SA `cicd-<app_name>-prod@<project-id>.iam.gserviceaccount.com` è creato da Terraform (`enable_cicd_sa = true` in `environments/prod/main.tf`, già abilitato) con i permessi minimi:

| Ruolo | Scope | Motivo |
|---|---|---|
| `roles/cloudbuild.builds.editor` | Progetto | Lanciare build Cloud Build |
| `roles/artifactregistry.repoAdmin` | Repository Artifact Registry | Push immagini + gestione tag (`:latest`). `writer` non include `tags.delete` necessario per sovrascrivere tag esistenti |
| `roles/run.admin` | Progetto | Deploy Cloud Run services e jobs |
| `roles/iam.serviceAccountUser` | SA Cloud Run | Impersonare il SA Cloud Run durante il deploy |
| `roles/iam.serviceAccountUser` | Progetto (richiesto per Cloud Build service agent — i service agent GCP non accettano binding SA-level) | Impersonare il service agent durante `gcloud builds submit` |
| `roles/storage.admin` | Bucket Cloud Build | Staging sorgenti e log di build |
| `roles/secretmanager.secretAccessor` | Secret app | Lettura secret necessari al migration job |

La **JSON key** del SA non è gestita da Terraform. Va generata una volta e salvata come variabile sicura su Bitbucket (vedi sezione Setup).

---

## Variabili Bitbucket

*Repository settings → Repository variables*

| Variabile | Tipo | Descrizione |
|---|---|---|
| `GCLOUD_SA_KEY` | Secured | Contenuto **base64** della JSON key del SA `cicd-bitbucket` (vedi Setup) |

I valori GCP (project, region, image URL, ecc.) sono hardcoded come `export` negli step di `bitbucket-pipelines.yml` — non richiedono variabili Bitbucket aggiuntive.

---

## Configurazione bitbucket-pipelines.yml

Prima di abilitare la pipeline, aggiornare i placeholder nel file `bitbucket-pipelines.yml`:

| Placeholder | Valore da sostituire |
|---|---|
| `<PROJECT_ID>` | ID progetto GCP prod (es. `myapp-prod`) |
| `<REGION>` | Regione GCP (es. `europe-west1`) |
| `<SERVICE_NAME>` | Nome Cloud Run service prod (es. `backend-myapp-prod`) |
| `<IMAGE_BASE_URL>` | Base URL Artifact Registry (es. `europe-west1-docker.pkg.dev/myapp-prod/backend-myapp-prod`) |
| `<MIGRATION_JOB>` | Nome Cloud Run job migrazione prod (es. `migration-job-prod`) |

---

## Branch protection — `main`

Configurato in *Bitbucket → Repository settings → Branch restrictions*:

**Branch permissions:**
- Write access: solo utenti specifici (nessuno) → blocca push diretti su `main`

**Merge settings (Merge checks):**
- Minimum number of approvals: **1**
- Minimum number of successful builds: **1**

Il merge è possibile solo tramite PR approvata con pipeline verde.

---

## Suite di test

Il gate di qualità gira lint + format + type + test:

```bash
uv run ruff check src/ tests/
uv run ruff format --check src/ tests/
uv run mypy src/
uv run pytest -v --tb=short
```

Struttura e livelli:

```
tests/
  conftest.py                    ← fixture globali
                                   db / client         → Cloud SQL dev reale (integration)
                                   mock_db / client_ci → mock AsyncSession (senza DB)
  core/
    test_security.py             ← verify_firebase_token lancia 401 su token invalido (no DB)
  features/
    items/
      test_router.py             ← CRUD HTTP end-to-end (fixture client → Cloud SQL reale)
      test_service.py            ← ItemService con mock repository (no DB)
```

**Test senza DB** (`test_service.py`, `test_security.py`): usano `AsyncMock`/`mock_db`, girano
ovunque senza credenziali.

**Test di integrazione** (`test_router.py`): la fixture `client` usa `engine` reale →
richiede **Cloud SQL dev attivo** e variabili d'ambiente configurate.

> ⚠️ **Gap noto:** lo step `run-tests` della pipeline **non** esegue `ci_gcloud_setup.sh`,
> quindi non ha accesso a Cloud SQL. Gli integration test che usano `client` non possono
> girare così: adeguare i test a `client_ci`/`mock_db`, oppure aggiungere l'autenticazione
> GCP allo step, oppure marcare gli integration test perché girino solo in locale.

Per il report di copertura:
```bash
uv run pytest --cov=src --cov-report=term-missing
```

---

## Setup iniziale (una tantum)

### 1. Applicare Terraform

```bash
terraform -chdir=configurations/gcp/terraform/environments/prod apply
```

Crea il SA `cicd-bitbucket` con tutti i permessi necessari.

### 2. Generare la JSON key e codificarla in base64

Ottenere l'email del SA CI/CD dall'output Terraform:
```bash
terraform -chdir=configurations/gcp/terraform/environments/prod output -raw cicd_sa_email
```

```bash
gcloud iam service-accounts keys create key.json \
  --iam-account=$(terraform -chdir=configurations/gcp/terraform/environments/prod output -raw cicd_sa_email) \
  --project=<PROJECT_ID>

base64 -i key.json | tr -d '\n'
```

Copiare l'output (senza il `%` finale che zsh aggiunge al prompt) e incollarlo come variabile **Secured** `GCLOUD_SA_KEY` in *Bitbucket → Repository settings → Repository variables*.
**Eliminare immediatamente il file** dopo aver copiato il valore:

```bash
rm key.json
```

> Il base64 è necessario perché il JSON è multilinea: Bitbucket corrompe i valori multilinea quando li passa alle variabili d'ambiente. Il pipeline decodifica con `echo "${GCLOUD_SA_KEY}" | base64 -d`.

### 3. Configurare i placeholder in bitbucket-pipelines.yml

Sostituire i valori `<...>` nella sezione `gcp_vars` del file con i valori reali del progetto (vedi tabella "Configurazione bitbucket-pipelines.yml" sopra).

### 4. Abilitare Pipelines su Bitbucket

*Repository settings → Pipelines → Settings → Enable Pipelines* → ON

### 5. Configurare branch protection

Vedi sezione "Branch protection" sopra.

---

## Valori GCP di riferimento (da aggiornare per ogni progetto)

| Parametro | Descrizione |
|---|---|
| Project ID | ID progetto GCP prod |
| Region | Regione risorse GCP (Cloud Run, AR, Cloud Build) |
| Cloud Run service | `backend-<app_name>-prod` |
| Image base URL | `<REGION>-docker.pkg.dev/<PROJECT_ID>/<AR_REPO>` |
| Cloud Build bucket | `gs://<PROJECT_ID>-cloudbuild-prod` |
| Migration job | `migration-job-prod` |
| Cloud Run SA | SA con permessi Cloud SQL e Secret Manager |
| VPC / Subnet | Rete privata per egress prod |