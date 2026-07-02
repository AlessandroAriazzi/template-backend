# CI/CD Pipeline — Azure (Bitbucket Pipelines)

## Panoramica

Il deploy in produzione è automatizzato tramite **Bitbucket Pipelines**. La build dell'immagine
è **server-side con ACR Tasks** (`az acr build`) — nessun Docker nella pipeline.

```
feature branch → PR verso main → merge → quality gate → az acr build → az containerapp update
```

Template: `configurations/azure/bitbucket-pipelines.example.yml`. Per abilitarlo:

```bash
cp configurations/azure/bitbucket-pipelines.example.yml bitbucket-pipelines.yml
```

> La root del progetto ha una `bitbucket-pipelines.yml` **neutra** (solo quality gate). Il file
> Azure lo sovrascrive con build+deploy quando adotti Azure.

---

## Flusso

### Pipeline A — Su ogni PR verso `main`

```
Step: Lint, Typecheck & Tests   (image: python:3.12-slim)
      uv sync --frozen --extra azure
      ruff check → ruff format --check → mypy src/ → pytest
```

### Pipeline B — Su ogni merge in `main`

```
Step 1: Lint, Typecheck & Tests
Step 2: Build (ACR) & Deploy Container App   (image: mcr.microsoft.com/azure-cli)
        GIT_SHA = primi 7 char del commit
        az login --service-principal -u $AZ_CLIENT_ID -p $AZ_CLIENT_SECRET --tenant $AZ_TENANT_ID
        az acr build --registry $ACR_NAME --image $APP_NAME:$GIT_SHA --image $APP_NAME:latest .
        az containerapp update --name $CONTAINER_APP --resource-group $RESOURCE_GROUP \
          --image $ACR_LOGIN_SERVER/$APP_NAME:$GIT_SHA
```

Se uno step fallisce, i successivi non partono.

> La migrazione DB (Container Apps Job `{app}-{env}-migrate`) va avviata tra build e update se lo
> schema cambia — vedi `scripts/run_migration.sh` e OPERAZIONI_AZURE.md §4.

---

## Variabili repo Bitbucket

*Repository settings → Repository variables*:

| Variabile | Tipo | Valore |
|---|---|---|
| `AZ_CLIENT_ID` | Secured | `appId` del Service Principal CI/CD |
| `AZ_CLIENT_SECRET` | Secured | `password` del Service Principal |
| `AZ_TENANT_ID` | Plain | tenant del SP |
| `ACR_NAME` | Plain | output `acr_name` |
| `ACR_LOGIN_SERVER` | Plain | output `acr_login_server` |
| `RESOURCE_GROUP` | Plain | output `resource_group_name` |
| `CONTAINER_APP` | Plain | output `container_app_name` |
| `APP_NAME` | Plain | output `app_name` |

Lettura output:

```bash
export TF=configurations/azure/terraform/environments/prod
for o in acr_name acr_login_server resource_group_name container_app_name app_name; do
  echo "$o = $(terraform -chdir=$TF output -raw $o)"
done
```

---

## Service Principal CI/CD (least privilege)

```bash
az ad sp create-for-rbac --name "cicd-<app>-prod" \
  --role Contributor \
  --scopes /subscriptions/<SUB_ID>/resourceGroups/<RESOURCE_GROUP>
```

Il SP deve poter:

| Azione | Ruolo/scope | Motivo |
|---|---|---|
| `az acr build` | `AcrPush` sull'ACR | Build + push immagine |
| `az containerapp update` | `Contributor` sul RG | Nuova revision del Container App |

Restringi lo scope al **Resource Group** dell'app (non l'intera subscription).

---

## Build server-side — ACR Tasks

- `az acr build` impacchetta il contesto (rispettando `.dockerignore`), lo carica su ACR e builda
  server-side: **nessun Docker** nella pipeline, nessun `privileged_mode` da gestire.
- L'ignore del contesto è `.dockerignore` a root (equivalente Azure di `.gcloudignore`): esclude
  già `.env*`, tests/, configurations/, docs, cache.

---

## Branch protection — `main`

*Repository settings → Branch restrictions*: nessun push diretto, min **1** approvazione + min
**1** build verde.

---

## Quality gate

```bash
uv run ruff check src/ tests/
uv run ruff format --check src/ tests/
uv run mypy src/
uv run pytest -v --tb=short
```

Il provider di default in CI è `local` (nessun SDK cloud richiesto per il gate). Gli integration
test (`test_router.py`) richiedono un Postgres raggiungibile: usarne uno di servizio o marcarli
per il solo locale.

---

## Risorse utili

- [SETUP_PROD.md](SETUP_PROD.md) — setup completo prod + variabili
- [OPERAZIONI_AZURE.md](OPERAZIONI_AZURE.md) — deploy, rollback, diagnostica
