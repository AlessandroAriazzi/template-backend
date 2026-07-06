# Setup ambiente Development — AWS

Questa guida porta da zero a un ambiente dev funzionante su AWS.
Da seguire **una volta sola** per ogni nuovo progetto.

Compute **ECS Fargate + ALB**, DB su **RDS PostgreSQL**, auth con **Cognito**, immagini su
**ECR** (build server-side con **CodeBuild**), segreti in **Secrets Manager**, log su
**CloudWatch**. Infrastruttura via **Terraform** (`configurations/aws/terraform`), pattern
modulo unico flag-driven + ambienti `dev`/`prod`.

Riferimento tecnico dettagliato: [OPERAZIONI_AWS.md](OPERAZIONI_AWS.md) · Pipeline: [CICD_PIPELINE.md](CICD_PIPELINE.md)

---

## Architettura provisionata (dev)

```
Internet ── ALB (HTTP:80) ── ECS Fargate (task app, CLOUD_PROVIDER=aws)
                                  │  subnet pubblica (dev, no NAT)
                                  ├── RDS PostgreSQL (subnet private, SG dedicato)
                                  ├── Secrets Manager (DATABASE_URL) → iniettato come 'secrets'
                                  └── Cognito User Pool (verifica JWT via JWKS)
Immagini: ECR · Build: CodeBuild · Log: CloudWatch · Identità: IAM task/execution role
```

---

## Prerequisiti

Strumenti nel PATH:

```bash
aws --version            # AWS CLI v2, configurato con `aws configure`
terraform version        # >= 1.5
uv --version             # gestione deps Python
```

- Account AWS con permessi amministrativi (`aws configure` con access key + secret).
- Docker **non** richiesto in locale: l'immagine si builda su CodeBuild (server-side).

---

## Checklist setup dev

### 1. Backend remoto dello state (una tantum)

Lo stato Terraform va su **S3** con lock via **DynamoDB**. Crea bucket + tabella una tantum:

```bash
bash configurations/aws/scripts/bootstrap_state.sh my-account-tfstate eu-west-1
```

Poi configura `backend.hcl` per l'ambiente dev:

```bash
cp configurations/aws/terraform/environments/dev/backend.hcl.example \
   configurations/aws/terraform/environments/dev/backend.hcl
# imposta: bucket = "my-account-tfstate", dynamodb_table = "terraform-locks"
```

> `backend.hcl` (col bucket reale) è gitignorato; si committa solo `backend.hcl.example`.

---

### 2. Configura terraform.tfvars

`configurations/aws/terraform/environments/dev/terraform.tfvars`:

| Variabile | Esempio | Note |
|---|---|---|
| `region` | `"eu-west-1"` | Regione AWS |
| `app_name` | `"myapp"` | Naming di tutte le risorse (`{app}-dev`) |
| `db_name` | `"app"` | Nome database applicativo |
| `cognito_callback_urls` | `["http://localhost:3000/callback"]` | Redirect OAuth2 del client Cognito |
| `cognito_logout_urls` | `["http://localhost:3000"]` | Logout autorizzati |

> **Nessun segreto** nel tfvars: la password RDS è generata da Terraform (`random_password`) e
> salvata in Secrets Manager come `DATABASE_URL`.

---

### 3. Applica Terraform

```bash
export TF=configurations/aws/terraform/environments/dev
terraform -chdir=$TF init -backend-config=backend.hcl
terraform -chdir=$TF plan     # verifica prima
terraform -chdir=$TF apply
```

Terraform crea: VPC + subnet (pubbliche/private) + Security Group, RDS PostgreSQL, Secrets
Manager (`DATABASE_URL`), Cognito User Pool + client, ECR, CodeBuild + bucket S3 sorgente,
CloudWatch log group, ECS cluster + service + task definition, ALB + listener HTTP:80, IAM
task/execution role.

> L'apply richiede ~10-15 minuti — RDS impiega tempo.

Output principali:

```bash
terraform -chdir=$TF output
# alb_dns_name, ecr_repository_url, codebuild_project_name, codebuild_source_bucket,
# ecs_cluster_name, ecs_service_name, cognito_user_pool_id, cognito_client_id,
# rds_endpoint, database_url_secret_arn, log_group_name
```

---

### 4. Env dell'applicazione

Il task ECS riceve già (da Terraform, `container_definitions`):

```env
CLOUD_PROVIDER=aws
AWS_REGION=<region>
COGNITO_USER_POOL_ID=<output cognito_user_pool_id>
COGNITO_CLIENT_ID=<output cognito_client_id>
DATABASE_URL=<da Secrets Manager, iniettato come 'secrets'>
```

Nessuna gestione manuale: `AWS_REGION`/`COGNITO_*` sono env plaintext, `DATABASE_URL` è iniettato
dal secret ARN.

---

### 5. Prima migrazione database

Esegui `alembic upgrade head` come task ECS one-off (RunTask), riusando l'immagine dell'app con
command override:

```bash
# Subnet + SG dalla VPC creata (vedi console o `terraform output`)
export SUBNETS=subnet-aaa,subnet-bbb
export SECURITY_GROUP=sg-xxxx
ENVIRONMENT=dev bash configurations/aws/scripts/run_migration.sh
```

Controlla i log su CloudWatch (`/ecs/{app_name}-dev`). Va eseguita **prima** del primo deploy
applicativo (o subito dopo, prima di servire traffico).

---

### 6. Build & Deploy

L'immagine si costruisce **server-side con CodeBuild** (nessun Docker locale). `deploy.sh`:
impacchetta il sorgente con `git archive` → carica su S3 → avvia CodeBuild (build + push ECR) →
aggiorna il service ECS.

```bash
ENVIRONMENT=dev bash configurations/aws/scripts/deploy.sh
# pytest → git archive → s3://<source-bucket>/source.zip → codebuild start-build → ecs update-service
```

> Il buildspec è **inline** nel modulo Terraform (`aws_codebuild_project.source.buildspec`): la
> root del progetto resta neutra, nessun `buildspec.yml` nel repo.

---

### 7. Verifica

```bash
ALB=$(terraform -chdir=$TF output -raw alb_dns_name)
curl "http://${ALB}/health"        # liveness
curl "http://${ALB}/health/db"     # connessione DB
```

Log in tempo reale:

```bash
aws logs tail "/ecs/$(terraform -chdir=$TF output -raw app_name)-dev" --follow --region eu-west-1
```

---

## Riepilogo sequenza

```
1. bootstrap_state.sh        ← S3 + DynamoDB lock (una tantum)
2. terraform.tfvars          ← region, app_name, db_name, cognito URLs
3. terraform apply           ← VPC/RDS/Cognito/ECR/CodeBuild/ECS/ALB
4. env app                   ← già iniettato dal task ECS
5. run_migration.sh          ← prima migrazione (RunTask one-off)
6. deploy.sh                 ← build CodeBuild + deploy ECS
7. curl /health              ← verifica
```

---

## Sviluppo quotidiano

```bash
# Nuova versione (esegue pytest, poi build+deploy server-side)
ENVIRONMENT=dev bash configurations/aws/scripts/deploy.sh

# Nuove migration
export SUBNETS=... SECURITY_GROUP=...
ENVIRONMENT=dev bash configurations/aws/scripts/run_migration.sh
```

---

## Note sull'auth Cognito

`CognitoProvider` (`src/core/auth/cognito.py`) verifica gli **ID token** (RS256) contro il JWKS
del user pool (`https://cognito-idp.{region}.amazonaws.com/{pool}/.well-known/jwks.json`),
validando `iss`, `aud` (= `COGNITO_CLIENT_ID`) e `token_use == "id"`. Normalizza `uid = sub`.
Nessun SDK AWS necessario per la verifica (pura JWKS).

---

## Risorse utili

- [OPERAZIONI_AWS.md](OPERAZIONI_AWS.md) — runbook operativo (log, scaling, segreti, rollback)
- [SETUP_PROD.md](SETUP_PROD.md) — ambiente production
- [CICD_PIPELINE.md](CICD_PIPELINE.md) — pipeline CI/CD Bitbucket
- [../ARCHITECTURE.md](../ARCHITECTURE.md) — architettura e convenzioni (comune a tutti i provider)
