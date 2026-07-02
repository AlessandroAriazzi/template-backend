# Operazioni AWS — Guida Operativa

Runbook per configurare, inizializzare e gestire il backend su AWS.
Copre l'intera catena: Terraform → `run_migration.sh` → `deploy.sh` (dev) / pipeline CI/CD (prod).

---

## Indice

1. [Prerequisiti](#1-prerequisiti)
2. [Terraform — struttura e configurazione](#2-terraform--struttura-e-configurazione)
3. [Segreti — Secrets Manager](#3-segreti--secrets-manager)
4. [Migrazioni database](#4-migrazioni-database)
5. [Deploy](#5-deploy)
6. [Log, scaling, diagnostica](#6-log-scaling-diagnostica)
7. [Rollback](#7-rollback)
8. [Troubleshooting](#8-troubleshooting)

---

## 1. Prerequisiti

| Tool | Versione | Note |
|---|---|---|
| AWS CLI | v2 | `aws configure` con credenziali admin |
| Terraform | >= 1.5 | provider `hashicorp/aws ~> 5.0` |
| uv | qualsiasi | test locali prima del deploy |

Docker **non** richiesto: la build immagine è server-side su CodeBuild.

Permessi IAM operatore: amministrativi (o combinazione con accesso a VPC/RDS/ECS/ALB/ECR/
CodeBuild/Cognito/Secrets Manager/IAM/CloudWatch/S3/DynamoDB).

---

## 2. Terraform — struttura e configurazione

```
configurations/aws/terraform/
├── modules/
│   └── backend-infra/          # Modulo riusabile — non modificare direttamente
│       ├── main.tf             # VPC, RDS, Cognito, ECR, CodeBuild, ECS, ALB, IAM, CloudWatch
│       ├── variables.tf        # Variabili con default e validazioni
│       └── outputs.tf          # Output esposti a script/pipeline
└── environments/
    ├── dev/                    # Caller dev (subnet pubblica, single-AZ)
    └── prod/                   # Caller prod (subnet private+NAT, Multi-AZ, HTTPS)
```

**Pattern modulo + caller**: il modulo contiene la logica; gli ambienti lo chiamano con flag
diversi. Configurare solo i `terraform.tfvars` degli ambienti.

### Naming risorse

Tutte le risorse seguono `{app_name}-{environment}` (es. `myapp-dev`). Task family ECS =
`{app_name}-{env}`; log group = `/ecs/{app_name}-{env}`.

### Variabili chiave del modulo

| Variabile | Default | Prod tipico | Scopo |
|---|---|---|---|
| `region` | `eu-west-1` | — | Regione AWS |
| `app_name` | — | — | Naming risorse |
| `db_name` | — | — | Database applicativo |
| `db_instance_class` | `db.t4g.micro` | `db.m6g.large` | Classe RDS |
| `enable_multi_az` | `false` | `true` | Failover RDS |
| `enable_deletion_protection` | `false` | `true` | Protezione RDS |
| `backup_retention_days` | `1` | `7` | Retention backup |
| `enable_nat_gateway` | `false` | `true` | Egress subnet private |
| `desired_count` | `1` | `2` | Task ECS |
| `task_cpu` / `task_memory` | `256` / `512` | `512` / `1024` | Dimensione task |
| `certificate_arn` | `""` | ARN ACM | HTTPS su ALB |
| `cognito_callback_urls` / `cognito_logout_urls` | localhost | URL prod | OAuth2 Cognito |

### Output esposti

| Output | Usato da | Contenuto |
|---|---|---|
| `region`, `app_name` | script/pipeline | Config base |
| `alb_dns_name` | verifica / DNS | DNS pubblico ALB |
| `ecr_repository_url` | build | Repo ECR |
| `codebuild_project_name` | `deploy.sh`, pipeline | Progetto CodeBuild |
| `codebuild_source_bucket` | `deploy.sh`, pipeline | Bucket S3 sorgente |
| `ecs_cluster_name` / `ecs_service_name` | `deploy.sh`, pipeline | Cluster/service ECS |
| `cognito_user_pool_id` / `cognito_client_id` | env app | Auth Cognito |
| `rds_endpoint` | diagnostica | Endpoint RDS |
| `database_url_secret_arn` | task ECS | Secret `DATABASE_URL` |
| `log_group_name` | log | CloudWatch group |

### Backend remoto (S3 + DynamoDB)

Lo stato è su S3 con lock DynamoDB. Il `bucket`/`dynamodb_table` variano per account → si
passano all'`init` via `backend.hcl` (config parziale). `backend.hcl` è gitignorato, si committa
solo `.example`. Setup una tantum con `scripts/bootstrap_state.sh`.

---

## 3. Segreti — Secrets Manager

La **password RDS** non è mai nel tfvars né nello state in chiaro:

1. Terraform genera `random_password`.
2. Compone la connection string e la salva nel secret `DATABASE_URL` (Secrets Manager).
3. Il task ECS riceve `DATABASE_URL` via `secrets` (riferimento all'ARN), non in plaintext.

Env plaintext del task: `CLOUD_PROVIDER=aws`, `AWS_REGION`, `COGNITO_USER_POOL_ID`,
`COGNITO_CLIENT_ID`.

### Rotazione password DB

```bash
# Aggiorna la master password su RDS, poi il secret
aws rds modify-db-instance --db-instance-identifier <id> --master-user-password '<nuova>' --apply-immediately --region eu-west-1
aws secretsmanager put-secret-value --secret-id <database_url_secret_arn> --secret-string 'postgresql+asyncpg://...' --region eu-west-1
# Forza nuovo deployment per rileggere il secret
aws ecs update-service --cluster <cluster> --service <service> --force-new-deployment --region eu-west-1
```

---

## 4. Migrazioni database

`alembic upgrade head` gira come **task ECS one-off** (RunTask) con command override, riusando
l'immagine dell'app:

```bash
export SUBNETS=subnet-aaa,subnet-bbb        # private in prod, pubbliche in dev
export SECURITY_GROUP=sg-xxxx               # SG con accesso a RDS
ENVIRONMENT=dev bash configurations/aws/scripts/run_migration.sh
```

Lo script (`scripts/run_migration.sh`) legge cluster/task-family dagli output e lancia:

```bash
aws ecs run-task --cluster <cluster> --task-definition <app>-<env> --launch-type FARGATE \
  --overrides '{"containerOverrides":[{"name":"app","command":["uv","run","alembic","upgrade","head"]}]}'
```

Log del task su CloudWatch `/ecs/{app}-{env}`.

---

## 5. Deploy

### Dev — `deploy.sh` (manuale, build server-side)

```bash
ENVIRONMENT=dev bash configurations/aws/scripts/deploy.sh
```

Passi:
1. `uv sync --frozen --extra aws` + `pytest` (blocca se rosso).
2. `git archive HEAD` → `source.zip` → `s3://<codebuild_source_bucket>/source.zip`.
   L'archivio è già ripulito da `.gitattributes` (export-ignore di tests/docs/configurations/...).
3. `aws codebuild start-build` con `IMAGE_TAG=<git-sha>` → CodeBuild builda e pusha su ECR.
4. Polling stato build (`batch-get-builds`) fino a `SUCCEEDED`.
5. `aws ecs update-service --force-new-deployment` → rollout della nuova immagine.

> Il buildspec è **inline** nel modulo Terraform (`aws_codebuild_project.source.buildspec`):
> login ECR, `docker build`, push `IMAGE_TAG` + `latest`. `privileged_mode = true` abilita
> `docker build` nel container CodeBuild.

### Prod — pipeline CI/CD

Nessuno script: il deploy prod è la pipeline su merge in `main`. Vedi [CICD_PIPELINE.md](CICD_PIPELINE.md).

---

## 6. Log, scaling, diagnostica

```bash
# Log applicativi in streaming
aws logs tail "/ecs/<app>-<env>" --follow --region <region>

# Stato service + task
aws ecs describe-services --cluster <cluster> --services <service> --region <region>
aws ecs list-tasks --cluster <cluster> --service-name <service> --region <region>

# Scaling manuale (numero di task)
aws ecs update-service --cluster <cluster> --service <service> --desired-count 4 --region <region>

# Stato RDS
aws rds describe-db-instances --db-instance-identifier <id> --region <region>

# Attendi stabilità dopo un deploy
aws ecs wait services-stable --cluster <cluster> --services <service> --region <region>
```

---

## 7. Rollback

CodeBuild tagga ogni immagine con lo `IMAGE_TAG` (git SHA). Per rollbackare, rideploya il task
puntando al tag precedente:

```bash
# Registra una nuova revision della task definition con l'immagine <ecr>:<old-sha>
# poi update-service alla revision, oppure ridistribuisci la build del commit target:
aws codebuild start-build --project-name <codebuild_project> \
  --environment-variables-override "name=IMAGE_TAG,value=<old-sha>,type=PLAINTEXT" --region <region>
aws ecs update-service --cluster <cluster> --service <service> --force-new-deployment --region <region>
```

In alternativa, ECS mantiene le revision precedenti della task definition: `update-service
--task-definition <family>:<revision-precedente>`.

---

## 8. Troubleshooting

### Task ECS non parte / crash loop
Log su CloudWatch `/ecs/<app>-<env>`. Cause comuni: `DATABASE_URL` non leggibile (permessi
execution role su Secrets Manager), RDS non raggiungibile (SG), immagine assente su ECR (build
non eseguita).

### `403 / token non valido` sull'app
Verifica `COGNITO_USER_POOL_ID` e `COGNITO_CLIENT_ID` iniettati nel task e che il client invii un
**ID token** (non access token) con `aud = COGNITO_CLIENT_ID`.

### CodeBuild fallisce
Controlla i log CloudWatch `/codebuild/<app>-<env>`. Cause: `privileged_mode` disattivo (serve a
`docker build`), permessi ECR mancanti sul role CodeBuild, `source.zip` non caricato su S3.

### RDS non raggiungibile dai task
Il SG dei task deve essere ammesso nel SG di RDS sulla porta 5432. In prod i task sono in subnet
private: serve il NAT Gateway per l'egress (immagini/segreti) — `enable_nat_gateway = true`.

### `terraform apply` lento o timeout su RDS
RDS Multi-AZ e NAT impiegano minuti. Rilancia `apply` se un timeout interrompe: Terraform è
idempotente.

---

## Risorse utili

- [SETUP_DEV.md](SETUP_DEV.md) · [SETUP_PROD.md](SETUP_PROD.md) · [CICD_PIPELINE.md](CICD_PIPELINE.md)
- [../ARCHITECTURE.md](../ARCHITECTURE.md) — architettura e convenzioni codice
