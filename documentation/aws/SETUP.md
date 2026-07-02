# ☁️ Setup AWS

Deploy del backend su **ECS Fargate + ALB**, DB su **RDS PostgreSQL**, auth con **Cognito**,
immagini su **ECR**, segreti in **Secrets Manager**. Infrastruttura via **Terraform**
(`configurations/aws/terraform`), pattern modulo unico flag-driven + ambienti `dev`/`prod`.

## Architettura provisionata

```
Internet ── ALB (HTTP/HTTPS) ── ECS Fargate (task app, CLOUD_PROVIDER=aws)
                                     │
                                     ├── RDS PostgreSQL (subnet private, SG dedicato)
                                     ├── Secrets Manager (DATABASE_URL) → iniettato nel container
                                     └── Cognito User Pool (verifica JWT via JWKS)
Immagini: ECR · Log: CloudWatch · Identità: IAM task/execution role
```

## Prerequisiti

- AWS CLI configurato (`aws configure`) con permessi amministrativi sull'account
- Terraform ≥ 1.5, `uv` (Docker **non** richiesto: l'immagine si builda su CodeBuild)
- (prod) Certificato ACM per HTTPS sull'ALB

## 1. Backend remoto dello state (una tantum)

```bash
bash configurations/aws/scripts/bootstrap_state.sh my-account-tfstate eu-west-1
cp configurations/aws/terraform/environments/dev/backend.hcl.example \
   configurations/aws/terraform/environments/dev/backend.hcl
# modifica bucket/dynamodb_table in backend.hcl
```

## 2. Configura le variabili

Modifica `configurations/aws/terraform/environments/dev/terraform.tfvars`
(`app_name`, `db_name`, `region`, URL Cognito). Nessun segreto va qui: la password RDS è
generata da Terraform (`random_password`) e salvata in Secrets Manager come `DATABASE_URL`.

## 3. Provisiona

```bash
export TF=configurations/aws/terraform/environments/dev
terraform -chdir=$TF init -backend-config=backend.hcl
terraform -chdir=$TF plan
terraform -chdir=$TF apply
```

Output principali: `ecr_repository_url`, `alb_dns_name`, `cognito_user_pool_id`,
`cognito_client_id`, `database_url_secret_arn`.

## 4. Env dell'applicazione

Il task ECS riceve già (da Terraform, vedi `container_definitions`):

```env
CLOUD_PROVIDER=aws
AWS_REGION=<region>
COGNITO_USER_POOL_ID=<output>
COGNITO_CLIENT_ID=<output>
DATABASE_URL=<da Secrets Manager, iniettato come 'secrets'>
```

## 5. Migrazioni

Esegui `alembic upgrade head` come task one-off (RunTask) prima del primo deploy:

```bash
export SUBNETS=subnet-aaa,subnet-bbb SECURITY_GROUP=sg-xxxx
ENVIRONMENT=dev bash configurations/aws/scripts/run_migration.sh
```

## 6. Build & Deploy

L'immagine viene costruita **server-side con CodeBuild** (nessun Docker locale, come Cloud Build
su GCP e ACR Tasks su Azure). `deploy.sh` carica il sorgente su S3, avvia CodeBuild (build +
push ECR via `buildspec.yml`), poi aggiorna il service ECS:

```bash
ENVIRONMENT=dev bash configurations/aws/scripts/deploy.sh
# git archive → s3://<source-bucket> → codebuild start-build → ecs update-service
```

L'app risponde su `http://<alb_dns_name>/health`. In prod imposta `certificate_arn` per HTTPS.

> CodeBuild è provisionato da Terraform (`aws_codebuild_project` + IAM role + bucket S3
> sorgente). `privileged_mode = true` abilita `docker build` nel container di build.

## CI/CD

Template pipeline: `configurations/aws/bitbucket-pipelines.example.yml` (copia in
`bitbucket-pipelines.yml` alla radice). Variabili repo richieste: `AWS_ACCESS_KEY_ID`,
`AWS_SECRET_ACCESS_KEY`, `AWS_REGION`, `ECR_URL`, `ECS_CLUSTER`, `ECS_SERVICE`.

## Differenze prod

`environments/prod`: RDS Multi-AZ + deletion protection + backup 7gg, NAT Gateway (task in
subnet private), 2 task Fargate, `containerInsights` attivo, HTTPS via ACM. Vedi
`prod/main.tf`.

## Note sull'auth Cognito

`CognitoProvider` (`src/core/auth/cognito.py`) verifica gli **ID token** (RS256) contro il JWKS
del user pool, validando `iss`, `aud` (= `COGNITO_CLIENT_ID`) e `token_use == "id"`. Nessun SDK
AWS necessario per la verifica.
