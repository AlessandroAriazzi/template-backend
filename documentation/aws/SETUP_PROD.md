# Setup ambiente Production — AWS

Questa guida porta da zero a un ambiente prod funzionante su AWS con CI/CD Bitbucket.
Da seguire **una volta sola** per ogni nuovo progetto.

Prerequisiti generali, architettura e note auth: vedi [SETUP_DEV.md](SETUP_DEV.md).
Riferimento tecnico: [OPERAZIONI_AWS.md](OPERAZIONI_AWS.md) · Pipeline: [CICD_PIPELINE.md](CICD_PIPELINE.md)

---

## Differenze architetturali dev vs prod

| Aspetto | Dev | Prod |
|---|---|---|
| Account AWS | Separato consigliato | Separato consigliato |
| Task Fargate in subnet | Pubblica (no NAT) | **Privata** + NAT Gateway (`enable_nat_gateway = true`) |
| RDS Multi-AZ | No | **Sì** (`enable_multi_az = true`, failover automatico) |
| RDS deletion protection | No | **Sì** (`enable_deletion_protection = true`) |
| Backup RDS | 1 giorno | **7 giorni** (`backup_retention_days = 7`) |
| Task ECS (`desired_count`) | 1 | 2 |
| CPU / memoria task | 256 / 512 | 512 / 1024 |
| Listener ALB | HTTP:80 | **HTTPS** via ACM (`certificate_arn`) |
| Container Insights | No | Sì |
| Deploy | Manuale (`deploy.sh`) | Automatico via pipeline CI/CD |
| `db_instance_class` | `db.t4g.micro` | `db.m6g.large` |

Questi flag sono già impostati in `configurations/aws/terraform/environments/prod/main.tf`.

---

## Checklist setup prod

### 1. Backend remoto dello state

Come in dev, ma con `backend.hcl` nell'ambiente prod. Consigliato bucket/account separato:

```bash
bash configurations/aws/scripts/bootstrap_state.sh my-account-tfstate-prod eu-west-1
cp configurations/aws/terraform/environments/prod/backend.hcl.example \
   configurations/aws/terraform/environments/prod/backend.hcl
# imposta bucket + dynamodb_table
```

Lo stato prod **non deve essere locale**.

---

### 2. Configura terraform.tfvars

`configurations/aws/terraform/environments/prod/terraform.tfvars`:

| Variabile | Esempio | Note |
|---|---|---|
| `region` | `"eu-west-1"` | Regione AWS |
| `app_name` | `"myapp"` | Stesso valore di dev |
| `db_name` | `"app"` | Stesso nome database |
| `db_instance_class` | `"db.m6g.large"` | Classe RDS per carichi reali |
| `certificate_arn` | `"arn:aws:acm:..."` | **Obbligatorio per HTTPS**. Vuoto = solo HTTP:80 |
| `cognito_callback_urls` | `["https://myapp.example.com/callback"]` | URL reali di prod |
| `cognito_logout_urls` | `["https://myapp.example.com"]` | URL reali di prod |

> Il certificato ACM va richiesto/validato **prima** (`aws acm request-certificate` + validazione
> DNS) e il suo ARN incollato in `certificate_arn`.

---

### 3. Applica Terraform

```bash
export TF=configurations/aws/terraform/environments/prod
terraform -chdir=$TF init -backend-config=backend.hcl
terraform -chdir=$TF plan
terraform -chdir=$TF apply
terraform -chdir=$TF output
```

> L'apply prod richiede ~15-20 minuti — RDS Multi-AZ e NAT Gateway impiegano tempo.

---

### 4. Prima migrazione database

Come in dev ma con `ENVIRONMENT=prod`. In prod i task girano in subnet private: usa le subnet
private e il SG dei task.

```bash
export SUBNETS=subnet-priv-a,subnet-priv-b
export SECURITY_GROUP=sg-tasks
ENVIRONMENT=prod bash configurations/aws/scripts/run_migration.sh
```

In alternativa la migrazione è eseguibile come step della pipeline (vedi CICD_PIPELINE.md).

---

### 5. Configura Bitbucket Pipelines

Il deploy prod è **solo** la pipeline su merge in `main`.

#### 5a. Copia il template pipeline

```bash
cp configurations/aws/bitbucket-pipelines.example.yml bitbucket-pipelines.yml
```

#### 5b. Crea un utente IAM CI/CD con permessi minimi

Serve un utente (o role assumibile) che possa: caricare su S3 il sorgente, avviare CodeBuild,
aggiornare il service ECS. Genera access key e secret.

#### 5c. Aggiungi le variabili repo su Bitbucket

*Repository settings → Repository variables*:

| Variabile | Tipo | Valore |
|---|---|---|
| `AWS_ACCESS_KEY_ID` | Secured | Access key utente CI/CD |
| `AWS_SECRET_ACCESS_KEY` | Secured | Secret utente CI/CD |
| `AWS_REGION` | Plain | Regione (es. `eu-west-1`) |
| `CODEBUILD_PROJECT` | Plain | output `codebuild_project_name` |
| `CODEBUILD_SOURCE_BUCKET` | Plain | output `codebuild_source_bucket` |
| `ECS_CLUSTER` | Plain | output `ecs_cluster_name` |
| `ECS_SERVICE` | Plain | output `ecs_service_name` |

Leggi gli output:

```bash
terraform -chdir=$TF output -raw codebuild_project_name
terraform -chdir=$TF output -raw codebuild_source_bucket
terraform -chdir=$TF output -raw ecs_cluster_name
terraform -chdir=$TF output -raw ecs_service_name
```

#### 5d. Abilita Pipelines + branch protection

*Repository settings → Pipelines → Enable* → ON.
*Branch restrictions* su `main`: nessun push diretto, min 1 approvazione + 1 build verde.

---

### 6. Primo deploy

Merge su `main` → la pipeline esegue: quality gate → `git archive` → S3 → CodeBuild → ECS
`update-service`. Vedi [CICD_PIPELINE.md](CICD_PIPELINE.md).

---

### 7. Verifica

```bash
ALB=$(terraform -chdir=$TF output -raw alb_dns_name)
curl "https://${ALB}/health"     # HTTPS in prod (via ACM)

aws ecs wait services-stable --cluster "$(terraform -chdir=$TF output -raw ecs_cluster_name)" \
  --services "$(terraform -chdir=$TF output -raw ecs_service_name)" --region eu-west-1
```

---

## Riepilogo sequenza

```
1. bootstrap_state.sh (bucket prod)
2. terraform.tfvars (+ certificate_arn ACM)
3. terraform apply            ← RDS Multi-AZ, NAT, HTTPS
4. run_migration.sh           ← prima migrazione (subnet private)
5. copia pipeline + variabili repo + branch protection
6. merge su main              ← primo deploy automatico
7. curl https://.../health
```

---

## Checklist go-live

- [ ] Certificato ACM validato e `certificate_arn` impostato (HTTPS attivo)
- [ ] RDS Multi-AZ + deletion protection + backup 7gg attivi
- [ ] Task in subnet private con NAT Gateway
- [ ] Variabili CI/CD su Bitbucket (Secured per le chiavi)
- [ ] Branch protection su `main` (1 approvazione + build verde)
- [ ] Migrazione applicata, `/health` e `/health/db` verdi
- [ ] Record DNS applicativo → `alb_dns_name`

---

## Risorse utili

- [OPERAZIONI_AWS.md](OPERAZIONI_AWS.md) — runbook operativo (log, scaling, segreti, rollback)
- [SETUP_DEV.md](SETUP_DEV.md) — guida equivalente per dev
- [CICD_PIPELINE.md](CICD_PIPELINE.md) — pipeline CI/CD dettagliata
