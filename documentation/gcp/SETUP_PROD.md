# Setup ambiente Production — Guida passo-passo

Questa guida porta da zero a un ambiente prod funzionante su GCP con CI/CD Bitbucket Pipelines.
Da seguire **una volta sola** per ogni nuovo progetto.

Riferimento tecnico dettagliato: [OPERAZIONI_GCP.md](OPERAZIONI_GCP.md)
Pipeline CI/CD: [CICD_PIPELINE.md](CICD_PIPELINE.md)

---

## Prerequisiti

Strumenti richiesti nel PATH:

```bash
gcloud version           # Google Cloud CLI
terraform version        # >= 1.5
cloud-sql-proxy --version  # v2.x
psql --version           # PostgreSQL client
```

Autenticazione:

```bash
gcloud auth login
gcloud auth application-default login   # richiesto da Terraform e Cloud SQL Proxy
```

---

## Checklist setup prod

### 1. Crea progetto GCP

Crea un progetto GCP **separato** dal dev (es. `myapp-prod`) dalla console GCP o con:

```bash
gcloud projects create myapp-prod --name="MyApp Prod"
gcloud config set project myapp-prod
```

Abilita la fatturazione sul progetto dalla console GCP prima di continuare.

> Progetto separato da dev = billing separato, IAM separato, nessun rischio di
> operazioni dev che impattano prod.

---

### 2. Configura terraform.tfvars

```bash
nano configurations/gcp/terraform/environments/prod/terraform.tfvars
```

Valori obbligatori:

| Variabile | Esempio | Note |
|---|---|---|
| `project_id` | `"myapp-prod"` | ID progetto GCP prod |
| `app_name` | `"myapp"` | Stesso valore usato in dev |
| `db_name` | `"myapp_db"` | Stesso nome database |
| `subnet_range` | `"10.0.0.0/26"` | CIDR VPC per Direct Egress — /26 = ~50 istanze Cloud Run concorrenti. Verificare no conflitti con altre VPC del progetto |

Valori opzionali:

| Variabile | Default | Quando cambiare |
|---|---|---|
| `region` | `"europe-west1"` | Se vuoi altra regione |
| `db_tier` | `"db-g1-small"` | Aumenta per carichi reali (es. `db-n1-standard-2`) |
| `office_ip` | `""` | IP ufficio per whitelist diretta — opzionale in prod con VPC |

---

### 3. Crea bucket Terraform state (obbligatorio per prod)

Lo stato Terraform su prod **non deve essere locale**. Il backend GCS è già attivo
nel blocco `terraform` (`prefix = "backend-infra/prod"`). Crea il bucket dedicato
(con versioning) e passane il nome all'init:

```bash
# Bucket state dedicato (separato da quello Cloud Build)
cd configurations/gcp/terraform
bash bootstrap_state.sh myapp-prod europe-west1
```

Poi imposta il bucket in `backend.hcl` e inizializza:

```bash
cd environments/prod
cp backend.hcl.example backend.hcl   # imposta bucket = "myapp-prod-tfstate"
terraform init -backend-config=backend.hcl
```

---

### 4. Applica Terraform

```bash
# init già fatto al passo 3 (con -backend-config=backend.hcl)
terraform -chdir=configurations/gcp/terraform/environments/prod plan   # verifica prima
terraform -chdir=configurations/gcp/terraform/environments/prod apply
```

Terraform crea:
- VPC dedicata + subnet per Direct VPC Egress
- Private Service Connection (peering con Google services per Cloud SQL IP privato)
- Istanza Cloud SQL PostgreSQL (IP privato, SSL obbligatorio, HA, backup 7gg)
- Service Account Cloud Run con IAM DB Auth + permessi necessari
- Service Account CI/CD Bitbucket (`cicd-<app>-prod`) con permessi minimi
- Repository Artifact Registry Docker
- Bucket GCS Cloud Build (dual-region EU)
- Struttura Secret Manager (contenitori vuoti)

> L'apply richiede ~15-20 minuti — VPC peering e Cloud SQL con HA impiegano tempo.

Verifica gli output al termine:

```bash
terraform -chdir=configurations/gcp/terraform/environments/prod output
```

---

### 5. Esegui init_secrets.sh

Questo script crea gli utenti PostgreSQL, configura i permessi e popola i secret su Secret Manager.
Va eseguito **una volta sola** per ogni nuovo ambiente.

```bash
ENVIRONMENT=prod bash configurations/gcp/init_secrets.sh
```

Lo script chiede interattivamente:
1. **Password utente `postgres`** — superuser, solo per emergenze. Password molto forte, salva in gestore password aziendale
2. **Password utente `{db_name}_owner`** — usata dalle migration Alembic

> In prod non esiste l'utente `{db_name}_app` con password — l'app usa autenticazione IAM (token automatico, nessuna password da gestire).

Lo script in prod esegue anche:
- Assegnazione `roles/compute.networkUser` al Cloud Run Service Agent (necessario per Direct VPC Egress)

> Se lo script fallisce con "Cloud Run Service Agent non trovato", attendere qualche minuto dopo `terraform apply` e rieseguire — il Service Agent viene creato da GCP in modo asincrono all'abilitazione dell'API.

---

### 6. Configura Bitbucket Pipelines

Questi passi abilitano il deploy automatico su ogni merge in `main`.

#### 6a. Aggiorna i placeholder in bitbucket-pipelines.yml

Nel file `bitbucket-pipelines.yml` alla radice del repo, sostituire tutti i `<...>` negli step `build-push`, `run-migration` e `deploy-cloudrun`:

| Placeholder | Valore |
|---|---|
| `<PROJECT_ID>` | ID progetto GCP prod (es. `myapp-prod`) |
| `<REGION>` | Regione (es. `europe-west1`) |
| `<SERVICE_NAME>` | Nome Cloud Run service (es. `backend-myapp-prod`) |
| `<IMAGE_BASE_URL>` | Output Terraform `artifact_registry_url` (es. `europe-west1-docker.pkg.dev/myapp-prod/backend-myapp-prod`) |
| `<MIGRATION_JOB>` | Nome Cloud Run migration job (es. `migration-job-prod`) |

Per leggere i valori dall'output Terraform:

```bash
terraform -chdir=configurations/gcp/terraform/environments/prod output artifact_registry_url
# → europe-west1-docker.pkg.dev/myapp-prod/backend-myapp-prod

# SERVICE_NAME = backend-{app_name}-prod
# MIGRATION_JOB = migration-job-prod
```

#### 6b. Genera JSON key del SA CI/CD

```bash
# Ottieni email SA CI/CD dall'output Terraform
CICD_SA=$(terraform -chdir=configurations/gcp/terraform/environments/prod output -raw cicd_sa_email)
echo "SA CI/CD: ${CICD_SA}"

# Genera key
gcloud iam service-accounts keys create key.json \
  --iam-account="${CICD_SA}" \
  --project=myapp-prod

# Codifica in base64 (senza newline)
base64 -i key.json | tr -d '\n'
```

Copia l'output. **Elimina il file immediatamente** dopo averlo copiato:

```bash
rm key.json
```

> Il base64 è necessario perché il JSON è multilinea — Bitbucket corrompe valori multilinea nelle variabili d'ambiente.

#### 6c. Aggiungi variabile su Bitbucket

In Bitbucket: *Repository settings → Repository variables*

| Nome | Tipo | Valore |
|---|---|---|
| `GCLOUD_SA_KEY` | Secured | L'output base64 del passo precedente |

#### 6d. Abilita Pipelines su Bitbucket

*Repository settings → Pipelines → Settings → Enable Pipelines* → ON

#### 6e. Configura branch protection su `main`

*Repository settings → Branch restrictions → Add a branch restriction*

- Branch: `main`
- Write access: nessuno (blocca push diretti)
- Merge checks:
  - Minimum approvals: **1**
  - Minimum successful builds: **1**

---

### 7. Prima migration database prod

La prima migration va eseguita **manualmente** — il Cloud Run Job di migration verrà creato automaticamente dal primo deploy tramite pipeline (step "Database Migration" in `bitbucket-pipelines.yml`).

Se vuoi anticipare la migration prima del primo deploy pipeline, usa Cloud SQL Auth Proxy:

```bash
# Connection name dall'output Terraform
CONN=$(terraform -chdir=configurations/gcp/terraform/environments/prod output -raw instance_connection_name)

# In prod l'istanza è su IP privato — serve accesso VPN/bastion o usare il proxy via IAM
cloud-sql-proxy "${CONN}" &
PROXY_PID=$!

# Configura variabili d'ambiente per Alembic (vedi .env.example)
# In prod usa le credenziali owner (non IAM — il proxy locale usa password)
ENVIRONMENT=production alembic upgrade head

kill $PROXY_PID
```

> In prod senza VPN/bastion, il modo più semplice per la prima migration è fare un merge su `main` con la prima migration in `migrations/versions/`. La pipeline CI/CD eseguirà automaticamente il Cloud Run Job.

---

### 8. Primo deploy

Il primo deploy avviene tramite pipeline CI/CD:

```bash
# Dalla feature branch, crea PR verso main
# La pipeline esegue i test automaticamente

# Dopo approvazione e merge, la pipeline esegue:
# Step 1: Lint, Typecheck & Tests
# Step 2: Build & Push Docker (tag = SHA commit)
# Step 3: Database Migration (Cloud Run Job)
# Step 4: Deploy Cloud Run
```

> Non esiste uno script di deploy prod: la produzione è **solo** la pipeline CI/CD su merge in
> `main`. Per un rollback vedi la sezione Rollback in [OPERAZIONI_GCP.md](OPERAZIONI_GCP.md).

---

### 9. Verifica

```bash
# URL del servizio
gcloud run services describe backend-{app_name}-prod \
  --region=europe-west1 --project=myapp-prod \
  --format='value(status.url)'

# Health check (verifica anche la connessione DB all'avvio via lifespan)
curl https://<SERVICE_URL>/health

# Log in tempo reale
gcloud logging read \
  "resource.type=cloud_run_revision AND resource.labels.service_name=backend-{app_name}-prod" \
  --limit=50 --project=myapp-prod --freshness=10m
```

---

## Riepilogo sequenza

```
1.  Crea progetto GCP prod (separato da dev)
2.  Configura terraform.tfvars
3.  Crea bucket GCS tfstate (obbligatorio)
4.  terraform apply                      ← infrastruttura + SA CI/CD
5.  init_secrets.sh                      ← utenti DB + Secret Manager
6a. Aggiorna placeholder bitbucket-pipelines.yml
6b. Genera JSON key SA CI/CD
6c. Aggiungi GCLOUD_SA_KEY su Bitbucket (Secured)
6d. Abilita Pipelines su Bitbucket
6e. Configura branch protection main
7.  [opzionale] alembic upgrade head     ← prima migration manuale
8.  Merge su main → pipeline esegue primo deploy automatico
9.  Verifica health endpoint
```

---

## Differenze chiave dev vs prod

| Aspetto | Dev | Prod |
|---|---|---|
| Progetto GCP | Separato | Separato |
| Cloud SQL IP | Pubblico (proxy sidecar) | Privato (Direct VPC Egress) |
| Autenticazione DB app | Password (`db_app`) | IAM token (nessuna password) |
| Autenticazione DB migration | Password (`db_owner`) | Password (`db_owner`) |
| Tag immagine | `:latest` | `:SHA_COMMIT` |
| Min instances Cloud Run | 0 (scale-to-zero) | 1 (no cold start) |
| Deploy | Manuale (`deploy_dev.sh`) | Automatico via pipeline CI/CD |
| Migration | Manuale (`alembic upgrade head`) | Automatica via Cloud Run Job in pipeline |
| HA Cloud SQL | No | Sì (REGIONAL failover) |
| Backup DB | No | Sì (7 giorni + PITR) |
| Branch protection | No | Sì (1 approvazione + pipeline verde) |

---

## Risorse utili

- [OPERAZIONI_GCP.md](OPERAZIONI_GCP.md) — dettaglio tecnico di ogni script
- [CICD_PIPELINE.md](CICD_PIPELINE.md) — pipeline CI/CD Bitbucket dettagliata
- [SETUP_DEV.md](SETUP_DEV.md) — guida equivalente per l'ambiente dev
- [BACKEND_STACK_GCP.md](BACKEND_STACK_GCP.md) — architettura e convenzioni codice
