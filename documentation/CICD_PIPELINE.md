# CI/CD Pipeline — Bitbucket Pipelines

## Panoramica

Il deploy in produzione è automatizzato tramite **Bitbucket Pipelines**. Il flusso standard è:

```
feature branch → PR verso main-dev → merge → PR verso main → approvazione → merge → deploy automatico
```

Nessun deploy manuale è necessario per produzione: basta fare merge su `main` con PR approvata.
Il file `configurations/deploy_prod.sh` rimane disponibile per deploy manuali di emergenza.

---

## Flusso completo

### Pipeline A — Su ogni PR verso `main`
Scatta automaticamente quando si apre o aggiorna una PR con destinazione `main`.

```
Step 1: Tests (pytest — mock DB, nessun Cloud SQL richiesto)
```

Se i test falliscono, Bitbucket blocca il merge.

### Pipeline B — Su ogni merge in `main`
Scatta automaticamente dopo il merge.

```
Step 1: Tests
Step 2: Build & Push immagine Docker (tag = SHA commit, es. a1b2c3d)
Step 3: Database Migration (Cloud Run Job)
Step 4: Deploy Cloud Run
```

Se un qualsiasi step fallisce, il pipeline si ferma e i successivi non vengono eseguiti.

---

## deploy_dev.sh — Flusso sviluppo locale

`configurations/deploy_dev.sh` è lo script per deploy manuali sull'ambiente **development**.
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
| `bitbucket-pipelines.yml` | Definizione della pipeline |
| `configurations/ci_gcloud_setup.sh` | Script condiviso: installa gcloud CLI e autentica SA CI/CD (usato dagli step pipeline) |
| `configurations/deploy_dev.sh` | Deploy manuale ambiente dev (include test, esclude migrazione) |
| `configurations/deploy_prod.sh` | Deploy manuale di emergenza prod |
| `pyproject.toml` | Dipendenze dev (`pytest`, `pytest-asyncio`, `pytest-cov`) in `[project.optional-dependencies] dev` |
| `tests/` | Suite di test |
| `configurations/terraform/modules/backend-infra/` | Modulo Terraform con SA CI/CD |
| `configurations/terraform/environments/prod/` | Ambiente prod con `enable_cicd_sa = true` |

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

I test usano **mock completi** — nessun database reale richiesto in CI.

```
tests/
  conftest.py                    ← fixture globali
                                   db / client  → Cloud SQL dev (test locali con DB reale)
                                   mock_db / client_ci → mock AsyncSession (CI, nessun DB)
  core/
    test_security.py             ← verify_firebase_token lancia 401 su token invalido
  features/
    items/
      test_router.py             ← CRUD HTTP (usa fixture client)
      test_service.py            ← ItemService con mock repository (nessun DB)
```

**Fixture `client_ci`** (usata in CI): fa override di `get_db` con `MagicMock(spec=AsyncSession)`, bypassa completamente Cloud SQL. Nessuna variabile d'ambiente DB necessaria in pipeline.

**Fixture `client`** (test locali): usa `engine` reale, richiede Cloud SQL dev attivo e variabili d'ambiente configurate in `.env`.

Per eseguire i test localmente:
```bash
uv sync --frozen
uv run pytest -v
```

Per il report di copertura:
```bash
uv run pytest --cov=src --cov-report=term-missing
```

---

## Setup iniziale (una tantum)

### 1. Applicare Terraform

```bash
terraform -chdir=configurations/terraform/environments/prod apply
```

Crea il SA `cicd-bitbucket` con tutti i permessi necessari.

### 2. Generare la JSON key e codificarla in base64

Ottenere l'email del SA CI/CD dall'output Terraform:
```bash
terraform -chdir=configurations/terraform/environments/prod output -raw cicd_sa_email
```

```bash
gcloud iam service-accounts keys create key.json \
  --iam-account=$(terraform -chdir=configurations/terraform/environments/prod output -raw cicd_sa_email) \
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