# Operazioni GCP — Guida Operativa

Questa guida documenta come configurare, inizializzare e deployare il backend su GCP.
Copre l'intera catena operativa: Terraform → `init_secrets.sh` → `deploy_dev.sh` / `deploy_prod.sh`.

---

## Indice

1. [Prerequisiti](#1-prerequisiti)
2. [Terraform — Struttura e configurazione](#2-terraform--struttura-e-configurazione)
3. [init_secrets.sh — Setup iniziale](#3-init_secretssh--setup-iniziale)
4. [deploy_dev.sh — Deploy development](#4-deploy_devsh--deploy-development)
5. [deploy_prod.sh — Deploy production](#5-deploy_prodsh--deploy-production)
6. [Flusso completo — primo setup](#6-flusso-completo--primo-setup)
7. [Troubleshooting](#7-troubleshooting)

---

## 1. Prerequisiti

### Tool richiesti

| Tool | Versione minima | Installazione |
|---|---|---|
| `gcloud` CLI | qualsiasi | [cloud.google.com/sdk](https://cloud.google.com/sdk/docs/install) |
| `terraform` | >= 1.5 | [developer.hashicorp.com/terraform](https://developer.hashicorp.com/terraform/install) |
| `cloud-sql-proxy` | v2.x | [cloud.google.com/sql/docs/postgres/sql-proxy](https://cloud.google.com/sql/docs/postgres/sql-proxy) |
| `psql` | qualsiasi | `brew install libpq` (macOS) / `apt install postgresql-client` (Linux) |

Verifica che tutti siano nel `PATH`:

```bash
gcloud version
terraform version
cloud-sql-proxy --version
psql --version
```

### Autenticazione gcloud

```bash
gcloud auth login
gcloud auth application-default login
```

Il secondo comando (`application-default`) è necessario per Terraform e per Cloud SQL Auth Proxy.

### Ruoli IAM richiesti sull'operatore

Per eseguire `terraform apply` e `init_secrets.sh` l'account gcloud deve avere sul progetto GCP:

| Ruolo | Necessario per |
|---|---|
| `roles/owner` o combinazione sotto | — |
| `roles/cloudsql.admin` | Creare/modificare istanze e utenti Cloud SQL |
| `roles/secretmanager.admin` | Creare secret e versioni |
| `roles/iam.serviceAccountAdmin` | Creare Service Account |
| `roles/iam.securityAdmin` | Assegnare IAM binding |
| `roles/artifactregistry.admin` | Creare repository |
| `roles/storage.admin` | Creare bucket GCS |
| `roles/serviceusage.serviceUsageAdmin` | Abilitare API |

---

## 2. Terraform — Struttura e configurazione

### Struttura directory

```
terraform/
├── modules/
│   └── backend-infra/          # Modulo riusabile — non modificare direttamente
│       ├── main.tf             # Risorse GCP (Cloud SQL, VPC, SA, Secrets, AR, GCS)
│       ├── variables.tf        # Variabili del modulo con validazioni
│       └── outputs.tf          # Output esposti agli ambienti e agli script
└── environments/
    ├── dev/                    # Caller dev — qui si configura
    │   ├── main.tf             # Backend GCS + chiamata al modulo + output
    │   ├── variables.tf        # Variabili accettate dall'ambiente dev
    │   └── terraform.tfvars    # Valori concreti — modificare questo file
    └── prod/                   # Caller prod — qui si configura
        ├── main.tf
        ├── variables.tf
        └── terraform.tfvars
```

**Pattern modulo + caller**: il modulo `backend-infra` contiene tutta la logica di provisioning. Gli ambienti (`dev/`, `prod/`) lo chiamano con parametri diversi. Non modificare il modulo direttamente — configurare solo i `terraform.tfvars` degli ambienti.

### Naming convention delle risorse create

Tutte le risorse seguono la convenzione `{tipo}-{app_name}-{environment}`:

| Risorsa | Nome generato | Esempio |
|---|---|---|
| Cloud SQL instance | `sqldb-{app}-{env}` | `sqldb-myapp-prod` |
| Service Account | `sa-{app}-cloudrun-{env}` | `sa-myapp-cloudrun-prod` |
| Artifact Registry repo | `backend-{app}-{env}` | `backend-myapp-dev` |
| VPC | `vpc-{app}-{env}` | `vpc-myapp-prod` |
| Subnet | `subnet-{app}-{env}` | `subnet-myapp-prod` |
| GCS bucket Cloud Build | `{project_id}-cloudbuild-{env}` | `myproject-cloudbuild-prod` |
| Cloud Run service | `backend-{app}-{env}` | `backend-myapp-dev` |

### Variabili configurabili (terraform.tfvars)

#### Variabili dev (`terraform/environments/dev/terraform.tfvars`)

| Variabile | Tipo | Obbligatorio | Default modulo | Descrizione |
|---|---|---|---|---|
| `project_id` | string | sì | — | ID progetto GCP |
| `region` | string | no | `europe-west1` | Regione GCP |
| `app_name` | string | sì | — | Nome app — usato per naming di tutte le risorse |
| `db_name` | string | sì | — | Nome database PostgreSQL |
| `db_tier` | string | no | `db-g1-small` | Tier macchina Cloud SQL |
| `office_ip` | string | no | `""` | IP ufficio per whitelist Cloud SQL (es. `203.0.113.10`) |
| `attachments_bucket_name` | string | no | `""` | Nome bucket GCS allegati — vuoto = non creato |

#### Variabili prod (`terraform/environments/prod/terraform.tfvars`)

| Variabile | Tipo | Obbligatorio | Default | Descrizione |
|---|---|---|---|---|
| `project_id` | string | sì | — | ID progetto GCP |
| `region` | string | no | `europe-west1` | Regione GCP |
| `app_name` | string | sì | — | Nome app |
| `db_name` | string | sì | — | Nome database PostgreSQL |
| `db_tier` | string | no | `db-g1-small` | Tier macchina Cloud SQL — scalare in base al carico |
| `subnet_range` | string | sì | — | CIDR subnet Direct VPC Egress (es. `10.0.0.0/26`) |
| `enable_public_ip` | bool | no | `false` | IP pubblico su Cloud SQL — sconsigliato |
| `office_ip` | string | no | `""` | IP ufficio — **obbligatorio** se `enable_public_ip = true` |
| `attachments_bucket_name` | string | no | `""` | Nome bucket GCS allegati — vuoto = non creato |

> **Precondition prod**: se `enable_public_ip = true` e `office_ip = ""`, `terraform apply` fallisce con errore esplicito prima di creare qualsiasi risorsa.

### Differenze architetturali dev vs prod

| Configurazione | Dev | Prod |
|---|---|---|
| IP Cloud SQL | Pubblico | Privato (VPC) |
| VPC dedicata | No | Sì |
| SSL obbligatorio | No | Sì (`ENCRYPTED_ONLY`) |
| High Availability | No | Sì (REGIONAL + failover) |
| Backup giornalieri | No | Sì (7 giorni + PITR) |
| Deletion protection | No | Sì |
| Autenticazione DB app | Password | IAM token (nessuna password) |
| Artifact Registry | `backend-{app}-dev` | `backend-{app}-prod` |
| Cloud Build bucket | Regionale (`{region}`) | Dual-region EU |
| `force_destroy` bucket | `true` (cleanup facile) | `false` (protezione artefatti) |
| Logging query lente | > 1000ms | > 500ms |
| Log connessioni DB | No | Sì |
| Firma URL GCS (`tokenCreator`) | Sì | Sì |
| Bucket allegati | Opzionale | Opzionale |

### Backend remoto GCS (stato Terraform)

Il backend GCS è **attivo** in entrambi gli ambienti: il blocco `terraform` definisce
`backend "gcs"` con `prefix` fisso (`backend-infra/dev` / `backend-infra/prod`). Il `bucket`,
che varia per progetto, si passa all'init tramite `backend.hcl` (config parziale del backend).
Lo stato è quindi sempre remoto e con lock nativo GCS.

**Setup backend remoto (una tantum per ambiente):**

```bash
# Crea bucket dedicato allo stato (con versioning + uniform access + no public)
cd terraform
bash bootstrap_state.sh your-project-id europe-west1

# Imposta il bucket e inizializza
cd environments/dev   # o environments/prod
cp backend.hcl.example backend.hcl   # imposta bucket = "your-project-id-tfstate"
terraform init -backend-config=backend.hcl
```

`bootstrap_state.sh` abilita il **versioning** (recupero di state corrotti/eliminati),
l'uniform bucket-level access e la public access prevention.

> **Nota**: dev e prod usano prefix distinti (`backend-infra/dev` vs `backend-infra/prod`) nello stesso bucket, oppure bucket separati. `backend.hcl` (col bucket reale) è gitignorato; si committa solo `backend.hcl.example`.

### Secret Manager — perché i valori sono vuoti dopo apply

Terraform crea la **struttura** dei secret (ID, policy di replica, IAM binding) ma **non inserisce i valori**. I valori vengono scritti da `init_secrets.sh` tramite `gcloud secrets versions add`.

Questo è intenzionale: i valori dei secret (password DB, SA email, connection string) non devono mai finire nel Terraform state file.

### Output Terraform esposti

Gli output sono letti automaticamente da `init_secrets.sh` e dai deploy script — non è necessario copiare valori manualmente.

| Output | Usato da | Contenuto |
|---|---|---|
| `instance_name` | `init_secrets.sh` | Nome istanza Cloud SQL (es. `sqldb-myapp-dev`) |
| `instance_connection_name` | `init_secrets.sh`, `deploy_dev.sh`, `deploy_prod.sh` | Connection name formato `PROJECT:REGION:INSTANCE` |
| `service_account_email` | `init_secrets.sh` | Email SA Cloud Run |
| `artifact_registry_url` | `deploy_dev.sh`, `deploy_prod.sh` | URL base AR (`REGION-docker.pkg.dev/PROJECT/REPO`) |
| `app_name` | `deploy_dev.sh`, `deploy_prod.sh` | Nome app — costruisce `SERVICE_NAME` |
| `region` | `deploy_dev.sh`, `deploy_prod.sh` | Regione GCP |
| `project_id` | `deploy_dev.sh`, `deploy_prod.sh` | ID progetto |
| `vpc_name` | `deploy_prod.sh` | Nome VPC (solo prod) |
| `subnet_name` | `deploy_prod.sh` | Nome subnet (solo prod) |
| `db_user_iam` | — | Nome utente PostgreSQL IAM (solo prod) |
| `attachments_bucket_name` | app | Nome bucket allegati (null se non abilitato) |

### Bucket allegati (opzionale)

Il modulo crea un bucket GCS per allegati applicativi solo se `attachments_bucket_name` è valorizzato. Il nome deve essere **globalmente unico** in tutto GCP.

Per abilitarlo, decommentare la riga nel `terraform.tfvars` dell'ambiente:

```hcl
# dev
attachments_bucket_name = "your-project-id-attachments-dev"

# prod
attachments_bucket_name = "your-project-id-attachments-prod"
```

Risorse create automaticamente quando il bucket è abilitato:

| Risorsa | Dettaglio |
|---|---|
| `google_storage_bucket` | Bucket con versioning abilitato, `uniform_bucket_level_access`, `force_destroy=false` |
| `google_storage_bucket_iam_member` | SA Cloud Run → `roles/storage.objectAdmin` (legge, scrive, elimina oggetti) |
| `google_project_iam_member` (token_creator) | SA Cloud Run → `roles/iam.serviceAccountTokenCreator` (firma URL presigned) |

> **Nota**: `roles/iam.serviceAccountTokenCreator` è assegnato **sempre** al SA Cloud Run (anche senza bucket allegati), perché serve per firmare URL GCS tramite la libreria `google-auth`. Il binding è project-level — necessario per firmare con la propria identity.

**Utilizzo nella app (Python)**:

```python
from google.cloud import storage
import datetime

def generate_signed_url(bucket_name: str, blob_name: str, expiration_minutes: int = 15) -> str:
    client = storage.Client()
    bucket = client.bucket(bucket_name)
    blob = bucket.blob(blob_name)
    url = blob.generate_signed_url(
        version="v4",
        expiration=datetime.timedelta(minutes=expiration_minutes),
        method="GET",
    )
    return url
```

In Cloud Run la firma avviene automaticamente tramite le credenziali del SA — nessuna chiave JSON necessaria.

### Workflow Terraform

```bash
# Prima volta (o dopo aver modificato terraform.tfvars)
terraform -chdir=terraform/environments/dev init
terraform -chdir=terraform/environments/dev plan
terraform -chdir=terraform/environments/dev apply

# Verificare gli output dopo apply
terraform -chdir=terraform/environments/dev output
```

---

## 3. `init_secrets.sh` — Setup iniziale

### Quando eseguirlo

**Una sola volta per ambiente**, dopo `terraform apply` e prima del primo deploy. Può essere rieseguito in sicurezza (idempotente) — aggiorna password se gli utenti esistono già.

### Uso

```bash
ENVIRONMENT=dev  bash scripts/init_secrets.sh
ENVIRONMENT=prod bash scripts/init_secrets.sh
```

### Cosa fa, step by step

#### Step 1 — Legge output Terraform

```bash
INSTANCE_NAME=$(terraform -chdir="terraform/environments/${ENVIRONMENT}" output -raw instance_name)
INSTANCE_CONNECTION_NAME=$(terraform -chdir="terraform/environments/${ENVIRONMENT}" output -raw instance_connection_name)
SA_EMAIL=$(terraform -chdir="terraform/environments/${ENVIRONMENT}" output -raw service_account_email)
```

Se `terraform apply` non è stato completato, lo script esce con errore esplicito.

#### Step 2 — Raccoglie password

Le password vengono richieste interattivamente con `read -rsp` (silent — non appaiono a schermo, non vanno in bash history, non appaiono in `ps aux`).

Utenti per cui viene richiesta la password:

| Utente | Ambiente | Scopo |
|---|---|---|
| `postgres` | dev + prod | Setup iniziale e accesso emergenza. Non usato dall'app |
| `{db_name}_owner` | dev + prod | Esegue migration Alembic, gestisce schema |
| `{db_name}_app` | solo dev | Usato dal backend in dev (SELECT, INSERT, UPDATE, DELETE) |

In prod non viene chiesta la password per l'utente app — si autentica tramite IAM (nessuna password).

#### Step 3 — Crea utenti PostgreSQL

```bash
gcloud sql users set-password postgres --instance=... --password=...
gcloud sql users create {db_name}_owner --instance=... --password=...  # o set-password se esiste
gcloud sql users create {db_name}_app --instance=... --password=...    # solo dev
```

L'utente IAM per prod viene creato da Terraform (`google_sql_user` con `type = CLOUD_IAM_SERVICE_ACCOUNT`).

#### Step 4 — Avvia Cloud SQL Auth Proxy

```bash
cloud-sql-proxy "${INSTANCE_CONNECTION_NAME}" --port=5433 --quiet &
PROXY_PID=$!
trap "kill ${PROXY_PID}; rm -f ${SQL_OWNERSHIP} ${SQL_PERMISSIONS}" EXIT
```

Il `trap EXIT` garantisce che il proxy venga fermato e i file temporanei eliminati in qualsiasi caso di uscita (successo, errore, CTRL+C).

#### Step 5 — Verifica autenticazione reale

Dopo che `pg_isready` conferma che il proxy risponde sulla porta TCP, viene eseguito un test di connessione reale:

```bash
PGPASSWORD="${DB_PASSWORD_POSTGRES}" psql \
  --host=127.0.0.1 --port=5433 \
  --username=postgres --dbname="${DB_NAME}" \
  --command="SELECT 1" --quiet
```

`pg_isready` controlla solo il TCP. Il test psql verifica che le credenziali gcloud siano valide e che la password postgres inserita sia corretta. Se fallisce, errore esplicito prima di procedere.

#### Step 6 — Applica ownership e permessi SQL

I file SQL vengono scritti in file temporanei (`mktemp`) con permessi `600` — mai visibili in `ps aux` o nei log gcloud.

**Ownership** (eseguito come `postgres`):
```sql
ALTER DATABASE {db_name} OWNER TO {db_name}_owner;
ALTER SCHEMA public OWNER TO {db_name}_owner;
```

**Permessi dev** (eseguiti come `{db_name}_owner`):
```sql
GRANT CONNECT ON DATABASE {db_name} TO {db_name}_app;
GRANT USAGE ON SCHEMA public TO {db_name}_app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO {db_name}_app;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO {db_name}_app;
ALTER DEFAULT PRIVILEGES FOR ROLE {db_name}_owner IN SCHEMA public
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO {db_name}_app;
ALTER DEFAULT PRIVILEGES FOR ROLE {db_name}_owner IN SCHEMA public
    GRANT USAGE, SELECT ON SEQUENCES TO {db_name}_app;
```

**Permessi prod** — identici ma per l'utente IAM (nome con caratteri speciali → doppi apici obbligatori):
```sql
GRANT CONNECT ON DATABASE {db_name} TO "sa-myapp-cloudrun-prod@project.iam";
-- ...
```

`ALTER DEFAULT PRIVILEGES` garantisce che le tabelle create dalle future migration Alembic abbiano già i permessi corretti — senza dover rieseguire GRANT manualmente.

#### Step 7 — Salva secret in Secret Manager

```bash
echo -n "${VALUE}" | gcloud secrets versions add "${SECRET_NAME}" --data-file=-
```

I secret vengono aggiunti come **nuova versione** (`versions add`). Se lo script viene rieseguito, la versione più recente sovrascrive quella precedente — ma le versioni vecchie rimangono accessibili per audit.

**Secret salvati in dev:**

| Nome secret | Contenuto |
|---|---|
| `dev-project-id` | ID progetto GCP |
| `dev-instance-connection` | Connection name Cloud SQL |
| `dev-db-name` | Nome database |
| `dev-db-user-postgres` | `postgres` |
| `dev-db-password-postgres` | Password postgres |
| `dev-db-user-owner` | `{db_name}_owner` |
| `dev-db-password-owner` | Password owner |
| `dev-cloudrun-sa-email` | Email SA Cloud Run |
| `dev-db-user-app` | `{db_name}_app` |
| `dev-db-password-app` | Password app |

**Secret salvati in prod** (stessi, ma senza `db-password-app`, aggiunge `db-user-iam`):

| Nome secret | Contenuto |
|---|---|
| `prod-project-id` | ID progetto GCP |
| `prod-instance-connection` | Connection name Cloud SQL |
| `prod-db-name` | Nome database |
| `prod-db-user-postgres` | `postgres` |
| `prod-db-password-postgres` | Password postgres |
| `prod-db-user-owner` | `{db_name}_owner` |
| `prod-db-password-owner` | Password owner |
| `prod-cloudrun-sa-email` | Email SA Cloud Run |
| `prod-db-user-iam` | Nome utente PostgreSQL IAM |

#### Step 8 — [Solo prod] Assegna roles/compute.networkUser

Direct VPC Egress richiede che il **Cloud Run Service Agent** (non il SA dell'app) abbia `roles/compute.networkUser`. Lo script rileva dinamicamente l'email del Service Agent (esistono due formati storici):

```bash
# Formato v1 (storico)
service-{PROJECT_NUMBER}@serverless-robot-prod.iam.gserviceaccount.com
# Formato v2 (più recente)
service-{PROJECT_NUMBER}@gcp-sa-cloud-run.iam.gserviceaccount.com
```

Viene provato v1, poi v2. Se nessuno esiste, errore esplicito.

### Least privilege — cosa legge il SA Cloud Run

Il SA Cloud Run ha `secretAccessor` **solo** sui secret necessari all'applicazione a runtime. Non può leggere le password admin:

**Può leggere:**
- `{env}-project-id`
- `{env}-instance-connection`
- `{env}-db-name`
- `{env}-cloudrun-sa-email`
- `{env}-db-user-app` + `{env}-db-password-app` (solo dev)
- `{env}-db-user-iam` (solo prod)

**Non può leggere:**
- `{env}-db-password-postgres` (superuser — nessun bisogno a runtime)
- `{env}-db-user-owner` / `{env}-db-password-owner` (migration — non usati dall'app)

### Idempotenza

Lo script può essere rieseguito senza effetti collaterali:
- Utenti DB già esistenti → password aggiornata (non errore)
- Secret già con versioni → aggiunge nuova versione (la più recente è quella letta)
- `roles/compute.networkUser` già assegnato → IAM binding idempotente

---

## 4. `deploy_dev.sh` — Deploy development

### Quando usarlo

Ogni volta che si vuole deployare una nuova versione del codice in development. Non richiede commit pulito — il tag è sempre `:latest`.

### Uso

```bash
bash scripts/deploy_dev.sh
```

Nessun placeholder da modificare — la configurazione viene letta automaticamente da `terraform output`.

### Come legge la configurazione

```bash
TERRAFORM_DIR="terraform/environments/dev"

PROJECT_ID=$(terraform -chdir="${TERRAFORM_DIR}" output -raw project_id)
REGION=$(terraform -chdir="${TERRAFORM_DIR}" output -raw region)
APP_NAME=$(terraform -chdir="${TERRAFORM_DIR}" output -raw app_name)
INSTANCE_CONNECTION_NAME=$(terraform -chdir="${TERRAFORM_DIR}" output -raw instance_connection_name)
AR_URL=$(terraform -chdir="${TERRAFORM_DIR}" output -raw artifact_registry_url)

SERVICE_NAME="backend-${APP_NAME}-dev"
AR_REPO="${AR_URL##*/}"              # estrae solo il nome repo dall'URL completo
IMAGE_NAME="${AR_URL}/${SERVICE_NAME}"
CLOUDBUILD_BUCKET="gs://${PROJECT_ID}-cloudbuild-dev"
```

### Step-by-step

#### Step 1 — Esecuzione test

```bash
uv sync --frozen
uv run pytest -v --tb=short
```

I test usano mock completi — nessun Cloud SQL richiesto. Se i test falliscono lo script si ferma (`set -euo pipefail`) prima di fare qualsiasi chiamata GCP.

#### Step 2 — Abilita API GCP

```bash
gcloud services enable \
  run.googleapis.com cloudbuild.googleapis.com \
  artifactregistry.googleapis.com sqladmin.googleapis.com \
  secretmanager.googleapis.com
```

Operazione idempotente — se le API sono già abilitate non fa nulla.

#### Step 3 — Crea bucket Cloud Build (se non esiste)

```bash
gsutil ls "${CLOUDBUILD_BUCKET}" || gsutil mb -p "${PROJECT_ID}" -l "${REGION}" "${CLOUDBUILD_BUCKET}"
```

Bucket regionale (stesso region di deploy) — ottimale per dev, minimizza latenza transfer.

#### Step 4 — Crea repository Artifact Registry (se non esiste)

```bash
gcloud artifacts repositories describe "${AR_REPO}" ... || \
gcloud artifacts repositories create "${AR_REPO}" --repository-format=docker ...
```

Il repository si chiama `backend-{app_name}-dev`.

#### Step 5 — Build immagine con Cloud Build

```bash
gcloud builds submit \
  --tag="${IMAGE_NAME}:latest" \
  --region="${REGION}" \
  --gcs-source-staging-dir="${CLOUDBUILD_BUCKET}/_cloudbuild/source" \
  --gcs-log-dir="${CLOUDBUILD_BUCKET}/log"
```

Il codice sorgente viene caricato sul bucket GCS e buildato nella regione specificata. Il tag è `:latest` in dev — non deterministico ma sufficiente.

#### Step 6 — Deploy Cloud Run

```bash
gcloud run deploy "backend-${APP_NAME}-dev" \
  --image="${IMAGE_NAME}:latest" \
  --allow-unauthenticated \
  --service-account="$(gcloud secrets versions access latest --secret=dev-cloudrun-sa-email)" \
  --add-cloudsql-instances="${INSTANCE_CONNECTION_NAME}" \
  --set-env-vars=ENVIRONMENT=development \
  --set-secrets=\
PROJECT_ID=dev-project-id:latest,\
INSTANCE_CONNECTION_NAME=dev-instance-connection:latest,\
DB_NAME=dev-db-name:latest,\
DB_USER=dev-db-user-app:latest,\
DB_PASS=dev-db-password-app:latest \
  --memory=512Mi --cpu=1 \
  --min-instances=0 --max-instances=5 \
  --timeout=300 --port=8080 --concurrency=80
```

**Punti chiave:**
- `--allow-unauthenticated`: endpoint pubblico in dev (per test facili)
- `--add-cloudsql-instances`: Cloud SQL Auth Proxy gestito da Cloud Run (sidecar automatico)
- `--min-instances=0`: scale-to-zero per risparmiare in dev
- Secret iniettati come variabili d'ambiente dal Secret Manager — mai in chiaro nel codice

### Migrazione database in development

La migrazione **non è inclusa** nello script di deploy. Va eseguita separatamente con Cloud SQL Auth Proxy attivo:

```bash
# Avvia proxy in background
cloud-sql-proxy <INSTANCE_CONNECTION_NAME> &

# Esegui migrazione
alembic upgrade head

# Ferma proxy
kill %1
```

In alternativa, la migrazione dev può essere inclusa in una pipeline CI/CD separata o eseguita manualmente dopo ogni modifica dello schema.

---

## 5. `deploy_prod.sh` — Deploy production

### Quando usarlo

Per ogni release in produzione. Richiede working tree git pulito.

### Uso

```bash
bash scripts/deploy_prod.sh
```

### Differenze chiave rispetto a dev

| Aspetto | Dev | Prod |
|---|---|---|
| Tag immagine | `:latest` | `:${GIT_SHA}` (SHA commit corto) |
| Working tree | Non verificato | Deve essere pulito (git diff) |
| Conferma | Nessuna | Conferma interattiva richiesta |
| Connessione DB | `--add-cloudsql-instances` (sidecar) | Direct VPC Egress (`--network`, `--subnet`) |
| Autenticazione | `--allow-unauthenticated` | `--allow-unauthenticated` (sicurezza via Firebase JWT) |
| Ingress | `all` (default) | `all` |
| Bucket Cloud Build | Regionale | Dual-region EU |
| Min instances | 0 (scale-to-zero) | 1 (no cold start) |
| Secret DB app | `db-user-app` + `db-password-app` | `db-user-iam` (nessuna password) |

### Step-by-step

#### Step 0 — Verifica working tree e conferma

```bash
if ! git diff --quiet || ! git diff --cached --quiet; then
  echo "❌ Ci sono modifiche non committate."
  exit 1
fi

GIT_SHA=$(git rev-parse --short HEAD)

read -rp "⚠️  Stai deployando in PRODUZIONE. Conferma (s/N): " confirm
[[ "${confirm}" != "s" && "${confirm}" != "S" ]] && exit 0
```

Il tag SHA è deterministico: sai esattamente quale codice è in produzione e puoi rollbackare.

#### Step 1 — Abilita API GCP

Identico a dev.

#### Step 2 — Crea bucket Cloud Build dual-region EU

```bash
gsutil mb -p "${PROJECT_ID}" -l eu "${CLOUDBUILD_BUCKET}"
```

`-l eu` crea un bucket dual-region (europe-west1 + europe-west4) — resilienza geografica per gli artefatti build.

#### Step 3 — Crea repository Artifact Registry (se non esiste)

Il repository si chiama `backend-{app_name}-prod` — separato da dev, nessuna collisione di tag.

#### Step 4 — Build con tag SHA + alias latest

```bash
gcloud builds submit --tag="${IMAGE_NAME}:${GIT_SHA}" ...

# Aggiunge alias :latest sull'immagine già pushata (non ri-builda)
gcloud artifacts docker tags add \
  "${IMAGE_NAME}:${GIT_SHA}" \
  "${IMAGE_NAME}:latest"
```

Il deploy usa sempre il tag SHA. Il tag `:latest` è un alias leggibile per riferimento rapido — non viene usato nel deploy.

#### Step 5 — Migrazione database (Cloud Run Job)

Il Job si chiama `migration-job-prod`. La differenza principale rispetto a dev è la connessione via Direct VPC Egress invece di Cloud SQL sidecar:

```bash
gcloud run jobs create migration-job-prod \
  --image="${IMAGE_NAME}:${GIT_SHA}" \
  --command="alembic" --args="upgrade,head" \
  --service-account="$(gcloud secrets versions access latest --secret=prod-cloudrun-sa-email)" \
  --network="projects/${PROJECT_ID}/global/networks/${VPC_NAME}" \
  --subnet="projects/${PROJECT_ID}/regions/${REGION}/subnetworks/${SUBNET_NAME}" \
  --vpc-egress=private-ranges-only \
  --set-env-vars=ENVIRONMENT=production \
  --set-secrets=PROJECT_ID=prod-project-id:latest,...,DB_USER=prod-db-user-owner:latest,DB_PASS=prod-db-password-owner:latest \
  --memory=512Mi --cpu=1 --max-retries=0 --task-timeout=600s
```

Il job migrazione usa le credenziali **owner** (con password) anche in prod — l'IAM auth è per l'utente app runtime, non per le migration.

#### Step 6 — Deploy Cloud Run

```bash
gcloud run deploy "backend-${APP_NAME}-prod" \
  --image="${IMAGE_NAME}:${GIT_SHA}" \
  --allow-unauthenticated \
  --service-account="$(gcloud secrets versions access latest --secret=prod-cloudrun-sa-email)" \
  --network="projects/${PROJECT_ID}/global/networks/${VPC_NAME}" \
  --subnet="projects/${PROJECT_ID}/regions/${REGION}/subnetworks/${SUBNET_NAME}" \
  --vpc-egress=private-ranges-only \
  --ingress=all \
  --set-env-vars=ENVIRONMENT=production \
  --set-secrets=\
PROJECT_ID=prod-project-id:latest,\
INSTANCE_CONNECTION_NAME=prod-instance-connection:latest,\
DB_NAME=prod-db-name:latest,\
DB_USER=prod-db-user-iam:latest \
  --memory=1Gi --cpu=1 \
  --min-instances=1 --max-instances=10 \
  --timeout=300 --port=8080 --concurrency=80
```

**Punti chiave:**
- `--vpc-egress=private-ranges-only`: il traffico verso Cloud SQL (IP privato) passa dalla VPC; il traffico verso internet esce normalmente
- `--ingress=all`: il servizio è raggiungibile da internet — necessario per chiamate dirette da browser (webapp su Firebase Hosting). La sicurezza è gestita a livello applicativo tramite verifica del Firebase JWT nel middleware FastAPI
- `DB_USER=prod-db-user-iam:latest`: il nome utente IAM viene letto dal secret, ma non c'è password — l'autenticazione avviene tramite token IAM generato automaticamente dal Cloud SQL Python Connector
- `--min-instances=1`: un'istanza sempre attiva, nessun cold start per il primo request

### Rollback

Per rollbackare a un deploy precedente, re-eseguire il deploy con il SHA del commit target:

```bash
# Trova il SHA del commit da ripristinare
git log --oneline

# Fa puntare il servizio all'immagine del commit precedente
gcloud run services update-traffic "backend-${APP_NAME}-prod" \
  --to-revisions=REVISION_NAME=100 \
  --region="${REGION}" \
  --project="${PROJECT_ID}"
```

Oppure, più semplicemente:

```bash
gcloud run deploy "backend-${APP_NAME}-prod" \
  --image="${AR_URL}/backend-${APP_NAME}-prod:${OLD_GIT_SHA}" \
  --region="${REGION}" \
  --project="${PROJECT_ID}"
```

---

## 6. Flusso completo — primo setup

### Setup dev

```bash
# 1. Configura terraform.tfvars
nano terraform/environments/dev/terraform.tfvars
# Imposta: project_id, app_name, db_name

# 2. Crea bucket tfstate (con versioning) e configura backend.hcl
cd terraform && bash bootstrap_state.sh your-project-id europe-west1 && cd -
cp terraform/environments/dev/backend.hcl.example terraform/environments/dev/backend.hcl
# Imposta bucket = "your-project-id-tfstate" in backend.hcl

# 3. Inizializza e applica Terraform
terraform -chdir=terraform/environments/dev init -backend-config=backend.hcl
terraform -chdir=terraform/environments/dev plan
terraform -chdir=terraform/environments/dev apply

# 4. Setup iniziale secret e utenti DB (una tantum)
ENVIRONMENT=dev bash scripts/init_secrets.sh

# 5. Primo deploy
bash scripts/deploy_dev.sh
```

### Setup prod

```bash
# 1. Configura terraform.tfvars
nano terraform/environments/prod/terraform.tfvars
# Imposta: project_id, app_name, db_name, subnet_range

# 2. Crea bucket tfstate (obbligatorio per prod, con versioning) e configura backend.hcl
cd terraform && bash bootstrap_state.sh your-project-id-prod europe-west1 && cd -
cp terraform/environments/prod/backend.hcl.example terraform/environments/prod/backend.hcl
# Imposta bucket = "your-project-id-prod-tfstate" in backend.hcl

# 3. Inizializza e applica Terraform
terraform -chdir=terraform/environments/prod init -backend-config=backend.hcl
terraform -chdir=terraform/environments/prod plan
terraform -chdir=terraform/environments/prod apply

# 4. Setup iniziale secret e utenti DB (una tantum)
ENVIRONMENT=prod bash scripts/init_secrets.sh

# 5. Primo deploy
bash scripts/deploy_prod.sh
```

### Sequenza obbligatoria

```
terraform apply  →  init_secrets.sh  →  deploy_{env}.sh
```

**Non saltare init_secrets.sh**: i deploy script leggono i secret da Secret Manager. Se i secret sono vuoti (non popolati da `init_secrets.sh`), il Cloud Run Job e il servizio falliscono all'avvio.

---

## 7. Troubleshooting

### `❌ Output Terraform non disponibili`

```
Esegui prima: terraform -chdir=terraform/environments/dev apply
```

Terraform apply non è stato completato, oppure si sta eseguendo lo script dalla directory sbagliata. Verificare di essere nella root del repository.

---

### `❌ Timeout: il proxy non risponde`

```
Verifica le credenziali: gcloud auth login
```

Cloud SQL Auth Proxy usa le credenziali gcloud per autenticarsi. Cause comuni:
1. Token scaduto → `gcloud auth login && gcloud auth application-default login`
2. L'account non ha `roles/cloudsql.client` sul progetto
3. L'istanza Cloud SQL non è ancora attiva (attendere qualche minuto dopo `terraform apply`)

---

### `❌ Connessione PostgreSQL fallita`

```
Verifica le credenziali gcloud: gcloud auth login
```

Il proxy risponde TCP ma l'autenticazione psql fallisce. Cause:
1. Password postgres inserita sbagliata durante `init_secrets.sh` → rieseguire lo script
2. Il database specificato in `DB_NAME` non esiste ancora (Terraform non l'ha creato)

---

### `Cloud Run Job migrazione fallisce`

Vedere i log dell'esecuzione:

```bash
# Lista esecuzioni del job
gcloud run jobs executions list --job=migration-job-dev --region=REGION --project=PROJECT_ID

# Log dell'ultima esecuzione
gcloud run jobs executions describe EXECUTION_NAME \
  --region=REGION --project=PROJECT_ID

# Log in streaming
gcloud logging read "resource.type=cloud_run_job AND resource.labels.job_name=migration-job-dev" \
  --limit=50 --project=PROJECT_ID
```

Cause comuni:
- Script Alembic con errore di sintassi nella migration
- Conflitto di schema (migration già applicata parzialmente)
- Credenziali DB errate nel secret `{env}-db-password-owner`

---

### `Secret già ha una versione`

Non è un errore. `gcloud secrets versions add` aggiunge sempre una **nuova versione** — non sovrascrive. La versione più recente è quella letta da `versions access latest`. Le versioni precedenti restano per audit.

---

### `lifecycle precondition failed — office_ip obbligatorio`

```
Error: Resource precondition failed
In prod, office_ip è obbligatorio quando enable_public_ip = true.
```

In `terraform/environments/prod/terraform.tfvars`, `enable_public_ip = true` con `office_ip = ""`. Soluzioni:
1. Impostare `office_ip = "tuo-ip-pubblico"` (preferibile)
2. Lasciare `enable_public_ip = false` e usare Cloud SQL Auth Proxy (raccomandato in prod)

---

### `Cloud Run Service Agent non trovato` (solo prod)

```
❌ Cloud Run Service Agent non trovato.
Attesi: service-PROJECT_NUMBER@serverless-robot-prod.iam.gserviceaccount.com
     o: service-PROJECT_NUMBER@gcp-sa-cloud-run.iam.gserviceaccount.com
```

Il Service Agent viene creato da GCP automaticamente quando Cloud Run API viene abilitata per la prima volta. Se lo script fallisce qui, attendere qualche minuto dopo `terraform apply` (che abilita `run.googleapis.com`) e rieseguire.

---

### Verificare lo stato del deploy

```bash
# Stato servizio Cloud Run
gcloud run services describe backend-{app}-dev \
  --region=REGION --project=PROJECT_ID

# URL servizio
gcloud run services describe backend-{app}-dev \
  --region=REGION --project=PROJECT_ID \
  --format='value(status.url)'

# Log in tempo reale
gcloud logging read "resource.type=cloud_run_revision AND resource.labels.service_name=backend-{app}-dev" \
  --limit=50 --project=PROJECT_ID --freshness=10m
```
