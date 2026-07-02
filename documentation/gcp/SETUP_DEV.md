# Setup ambiente Development — Guida passo-passo

Questa guida porta da zero a un ambiente dev funzionante su GCP.
Da seguire **una volta sola** per ogni nuovo progetto.

Riferimento tecnico dettagliato: [OPERAZIONI_GCP.md](OPERAZIONI_GCP.md)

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

## Checklist setup dev

### 1. Crea progetto GCP

Crea un progetto GCP dedicato all'ambiente dev (es. `myapp-dev`) dalla console GCP o con:

```bash
gcloud projects create myapp-dev --name="MyApp Dev"
gcloud config set project myapp-dev
```

Abilita la fatturazione sul progetto dalla console GCP prima di continuare.

---

### 2. Configura terraform.tfvars

```bash
# Apri il file da configurare
nano configurations/gcp/terraform/environments/dev/terraform.tfvars
```

Valori obbligatori da impostare:

| Variabile | Esempio | Note |
|---|---|---|
| `project_id` | `"myapp-dev"` | ID progetto GCP dev |
| `app_name` | `"myapp"` | Usato per naming di tutte le risorse |
| `db_name` | `"myapp_db"` | Nome database PostgreSQL |

Valori opzionali (defaults buoni per dev):

| Variabile | Default | Quando cambiare |
|---|---|---|
| `region` | `"europe-west1"` | Se vuoi altra regione |
| `db_tier` | `"db-g1-small"` | Aumenta se serve più performance |
| `office_ip` | `""` | IP ufficio per whitelist diretta Cloud SQL |

---

### 3. Configura backend Terraform remoto (GCS)

Il backend GCS è già attivo nel blocco `terraform` (con `prefix = "backend-infra/dev"`).
Manca solo il bucket: crealo (con versioning) e passane il nome all'init.

```bash
# Crea il bucket state con versioning (una tantum per progetto)
cd configurations/gcp/terraform
bash bootstrap_state.sh myapp-dev europe-west1
```

Poi imposta il bucket in `backend.hcl` e inizializza:

```bash
cd environments/dev
cp backend.hcl.example backend.hcl   # imposta bucket = "myapp-dev-tfstate"
terraform init -backend-config=backend.hcl
```

---

### 4. Applica Terraform

```bash
# init già fatto al passo 3 (con -backend-config=backend.hcl)
terraform -chdir=configurations/gcp/terraform/environments/dev plan   # verifica prima
terraform -chdir=configurations/gcp/terraform/environments/dev apply
```

Terraform crea:
- Istanza Cloud SQL PostgreSQL (IP pubblico, accesso via Cloud SQL Auth Proxy)
- Service Account Cloud Run con permessi Cloud SQL + Secret Manager
- Repository Artifact Registry Docker
- Bucket GCS per Cloud Build
- Struttura Secret Manager (contenitori vuoti — i valori arrivano al passo successivo)

> L'apply richiede ~10 minuti — l'istanza Cloud SQL impiega tempo.

---

### 5. Esegui init_secrets.sh

Questo script crea gli utenti PostgreSQL e popola i secret su Secret Manager.
Va eseguito **una volta sola** per ogni nuovo ambiente.

```bash
ENVIRONMENT=dev bash configurations/gcp/init_secrets.sh
```

Lo script chiede interattivamente:
1. **Password utente `postgres`** — scegli una password forte, salvala in un gestore password
2. **Password utente `{db_name}_owner`** — usata dalle migration Alembic
3. **Password utente `{db_name}_app`** — usata dall'applicazione a runtime

> Usa password diverse per i tre utenti. Non riutilizzare password di altri ambienti.

Al termine lo script salva tutte le credenziali su Secret Manager.

---

### 6. Primo deploy dev

> **Root neutra**: `.gcloudignore` vive in `configurations/gcp/`. Copialo in root prima del
> primo build così `gcloud builds submit` esclude tests/config/docs dall'upload:
> ```bash
> cp configurations/gcp/.gcloudignore .gcloudignore
> ```
> Senza, gcloud fa fallback su `.gitignore` (funziona, upload più grande).

```bash
bash configurations/gcp/deploy_dev.sh
```

Lo script:
1. Esegue i test (`pytest`) — blocca se falliscono
2. Abilita le API GCP necessarie
3. Builda l'immagine Docker con Cloud Build
4. Deploya su Cloud Run

Al termine stampa l'URL del servizio.

---

### 7. Prima migrazione database

La migrazione non è inclusa in `deploy_dev.sh`. Va eseguita separatamente.

Avvia Cloud SQL Auth Proxy in background:

```bash
# Ottieni il connection name dall'output Terraform
CONN=$(terraform -chdir=configurations/gcp/terraform/environments/dev output -raw instance_connection_name)

cloud-sql-proxy "${CONN}" &
PROXY_PID=$!
```

Esegui la migrazione:

```bash
# Assicurati di avere le variabili d'ambiente configurate (vedi .env.example)
cp .env.example .env
# Compila .env con i valori dell'ambiente dev

alembic upgrade head
```

Ferma il proxy:

```bash
kill $PROXY_PID
```

---

### 8. Verifica

```bash
# Ottieni URL del servizio
gcloud run services describe backend-{app_name}-dev \
  --region=europe-west1 --project=myapp-dev \
  --format='value(status.url)'

# Test health endpoint
curl https://<SERVICE_URL>/health

# Test health DB
curl https://<SERVICE_URL>/health/db
```

---

## Riepilogo sequenza

```
1. Crea progetto GCP
2. Configura terraform.tfvars
3. [team] Backend GCS tfstate
4. terraform apply
5. init_secrets.sh         ← popola Secret Manager
6. deploy_dev.sh           ← primo deploy
7. alembic upgrade head    ← prima migrazione (manuale)
8. Verifica health endpoint
```

---

## Sviluppo quotidiano

Dopo il setup iniziale, per ogni nuova feature:

```bash
# Deploy nuova versione (esegue test automaticamente)
bash configurations/gcp/deploy_dev.sh

# Se ci sono migration nuove
cloud-sql-proxy "${CONN}" &
alembic upgrade head
kill %1
```

---

## Risorse utili

- [OPERAZIONI_GCP.md](OPERAZIONI_GCP.md) — dettaglio tecnico di ogni script
- [CICD_PIPELINE.md](CICD_PIPELINE.md) — pipeline CI/CD Bitbucket
- [BACKEND_STACK_GCP.md](BACKEND_STACK_GCP.md) — architettura e convenzioni
