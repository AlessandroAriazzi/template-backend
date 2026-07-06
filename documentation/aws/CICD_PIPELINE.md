# CI/CD Pipeline — AWS (Bitbucket Pipelines)

## Panoramica

Il deploy in produzione è automatizzato tramite **Bitbucket Pipelines**. La build dell'immagine
è **server-side su CodeBuild** — nessun Docker nella pipeline.

```
feature branch → PR verso main → merge → quality gate → build CodeBuild → deploy ECS
```

Template: `configurations/aws/bitbucket-pipelines.example.yml`. Per abilitarlo:

```bash
cp configurations/aws/bitbucket-pipelines.example.yml bitbucket-pipelines.yml
```

> La root del progetto ha una `bitbucket-pipelines.yml` **neutra** (solo quality gate). Il file
> AWS lo sovrascrive con build+deploy quando adotti AWS.

---

## Flusso

### Pipeline A — Su ogni PR verso `main`

```
Step: Lint, Typecheck & Tests
      uv sync --frozen --extra aws
      ruff check → ruff format --check → mypy src/ → pytest
```

Se un controllo fallisce, Bitbucket blocca il merge.

### Pipeline B — Su ogni merge in `main`

```
Step 1: Lint, Typecheck & Tests
Step 2: Build (CodeBuild) & Deploy ECS
        GIT_SHA = primi 7 char del commit
        git archive HEAD → source.zip → s3://$CODEBUILD_SOURCE_BUCKET/source.zip
        aws codebuild start-build (IMAGE_TAG=$GIT_SHA) → polling fino a SUCCEEDED
        aws ecs update-service --force-new-deployment
```

Se uno step fallisce, i successivi non partono.

> La migrazione DB (RunTask one-off) va inserita tra build e `update-service` se lo schema
> cambia — vedi `scripts/run_migration.sh` e OPERAZIONI_AWS.md §4.

---

## Variabili repo Bitbucket

*Repository settings → Repository variables*:

| Variabile | Tipo | Valore |
|---|---|---|
| `AWS_ACCESS_KEY_ID` | Secured | Access key utente/role CI/CD |
| `AWS_SECRET_ACCESS_KEY` | Secured | Secret utente/role CI/CD |
| `AWS_REGION` | Plain | Regione (es. `eu-west-1`) |
| `CODEBUILD_PROJECT` | Plain | output `codebuild_project_name` |
| `CODEBUILD_SOURCE_BUCKET` | Plain | output `codebuild_source_bucket` |
| `ECS_CLUSTER` | Plain | output `ecs_cluster_name` |
| `ECS_SERVICE` | Plain | output `ecs_service_name` |

Lettura output:

```bash
export TF=configurations/aws/terraform/environments/prod
for o in codebuild_project_name codebuild_source_bucket ecs_cluster_name ecs_service_name; do
  echo "$o = $(terraform -chdir=$TF output -raw $o)"
done
```

---

## Permessi IAM CI/CD (least privilege)

L'utente/role CI/CD deve poter:

| Azione | Risorsa | Motivo |
|---|---|---|
| `s3:PutObject` | `<codebuild_source_bucket>/*` | Caricare `source.zip` |
| `codebuild:StartBuild`, `codebuild:BatchGetBuilds` | progetto CodeBuild | Avviare e monitorare la build |
| `ecs:UpdateService`, `ecs:DescribeServices` | service ECS | Rollout nuova immagine |
| `ecs:RunTask` (opzionale) | task definition | Migrazione one-off in pipeline |
| `iam:PassRole` | execution/task role ECS | Necessario per RunTask/deploy |

La build (login ECR, push, `docker build`) usa il **role CodeBuild** (creato da Terraform), non
le credenziali della pipeline: la pipeline si limita ad avviare il build e aggiornare ECS.

---

## Build server-side — CodeBuild

- Provisionato da Terraform: `aws_codebuild_project` + IAM role + policy + bucket S3 sorgente.
- Immagine build: `aws/codebuild/amazonlinux2-x86_64-standard:5.0`, `privileged_mode = true`
  (necessario per `docker build`).
- **Buildspec inline** nel modulo (`source.buildspec` heredoc): login ECR → `docker build` →
  push `IMAGE_TAG` + `latest`. Nessun `buildspec.yml` nel repo (root neutra).
- Sorgente: `source.zip` da S3, caricato con `git archive` (ripulito da `.gitattributes`).

Diagnostica build: log CloudWatch `/codebuild/<app>-<env>`.

---

## Branch protection — `main`

*Repository settings → Branch restrictions*:
- Write access: nessuno (blocca push diretti).
- Merge checks: min **1** approvazione + min **1** build verde.

---

## Quality gate

```bash
uv run ruff check src/ tests/
uv run ruff format --check src/ tests/
uv run mypy src/
uv run pytest -v --tb=short
```

Gli **unit test** (`*_service.py`, auth providers) girano offline (mock/JWKS mockato). Gli
**integration test** (`test_router.py`) richiedono un Postgres raggiungibile: in CI o si usa un
Postgres di servizio, o si marcano per girare solo in locale. Il provider di default in CI è
`local` (nessun SDK cloud richiesto per il gate).

---

## Risorse utili

- [SETUP_PROD.md](SETUP_PROD.md) — setup completo prod + variabili
- [OPERAZIONI_AWS.md](OPERAZIONI_AWS.md) — deploy, rollback, diagnostica
