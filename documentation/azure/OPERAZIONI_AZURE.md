# Operazioni Azure — Guida Operativa

Runbook per configurare, inizializzare e gestire il backend su Azure.
Copre l'intera catena: Terraform → `run_migration.sh` → `deploy.sh` (dev) / pipeline CI/CD (prod).

---

## Indice

1. [Prerequisiti](#1-prerequisiti)
2. [Terraform — struttura e configurazione](#2-terraform--struttura-e-configurazione)
3. [Segreti — Key Vault](#3-segreti--key-vault)
4. [Migrazioni database](#4-migrazioni-database)
5. [Deploy](#5-deploy)
6. [Log, scaling, diagnostica](#6-log-scaling-diagnostica)
7. [Rollback](#7-rollback)
8. [Troubleshooting](#8-troubleshooting)

---

## 1. Prerequisiti

| Tool | Versione | Note |
|---|---|---|
| Azure CLI | recente | `az login` |
| Terraform | >= 1.5 | provider `azurerm ~> 3.100`, `azuread ~> 2.47` |
| uv | qualsiasi | test locali |

Docker **non** richiesto: la build immagine è server-side con `az acr build`.

Permessi operatore: **Owner/Contributor + User Access Administrator** sulla subscription (i role
assignment su Key Vault/ACR richiedono User Access Administrator). Un **tenant Entra External ID**
deve pre-esistere.

---

## 2. Terraform — struttura e configurazione

```
configurations/azure/terraform/
├── modules/
│   └── backend-infra/          # Modulo riusabile — non modificare direttamente
│       ├── main.tf             # RG, Log Analytics, identità, ACR, PostgreSQL, Key Vault, Entra, Container App
│       ├── variables.tf        # Variabili con default e validazioni
│       └── outputs.tf          # Output esposti a script/pipeline
└── environments/
    ├── dev/                    # Caller dev (burstable, scale-to-zero)
    └── prod/                   # Caller prod (GP SKU, HA, min_replicas=1)
```

**Pattern modulo + caller**: configurare solo i `terraform.tfvars` degli ambienti.

### Variabili chiave del modulo

| Variabile | Default (dev) | Prod tipico | Scopo |
|---|---|---|---|
| `location` | `westeurope` | — | Regione Azure |
| `app_name` | — | — | Naming risorse |
| `db_name` | `app` | — | Database applicativo |
| `entra_tenant_id` | — | — | Tenant Entra External ID (pre-esistente) |
| `app_redirect_uris` | localhost | URL prod | Redirect SPA app registration |
| `db_sku_name` | `B_Standard_B1ms` | `GP_Standard_D2ds_v5` | SKU Flexible Server |
| `db_storage_mb` | `32768` | `65536` | Storage DB |
| `backup_retention_days` | `7` | `14` | Retention backup |
| `enable_high_availability` | `false` | `true` | HA zone-redundant |
| `min_replicas` / `max_replicas` | `0` / `3` | `1` / `5` | Repliche Container App |
| `cpu` / `memory` | `0.5` / `1Gi` | `1.0` / `2Gi` | Risorse per replica |
| `acr_sku` | `Basic` | `Standard` | SKU registry |

### Output esposti

| Output | Usato da | Contenuto |
|---|---|---|
| `location`, `app_name` | script/pipeline | Config base |
| `resource_group_name` | script/pipeline | Resource Group |
| `acr_login_server` / `acr_name` | build/deploy | Registry ACR |
| `container_app_name` | deploy | Container App |
| `container_app_fqdn` | verifica / DNS | FQDN pubblico |
| `entra_client_id` | env app | Audience token (`AZURE_CLIENT_ID`) |
| `postgres_fqdn` | diagnostica | Endpoint PostgreSQL |
| `key_vault_name` | segreti | Key Vault |
| `database_url_secret_id` | Container App | Secret `database-url` |

### Backend remoto (Azure Storage)

Lo stato è su Azure Storage (lock nativo via blob lease). `storage_account_name`/
`resource_group_name`/`container_name` variano → si passano all'`init` via `backend.hcl`
(gitignorato, solo `.example` committato). Setup una tantum con `scripts/bootstrap_state.sh`.

---

## 3. Segreti — Key Vault

La **password DB** non è mai nel tfvars né nello state in chiaro:

1. Terraform genera la password.
2. Compone la connection string e la salva nel secret `database-url` (Key Vault).
3. Il Container App legge il secret tramite **managed identity user-assigned** (ruolo *Key Vault
   Secrets User*) e lo espone come env `DATABASE_URL`.

Env dell'app: `CLOUD_PROVIDER=azure`, `AZURE_TENANT_ID`, `AZURE_CLIENT_ID` (plaintext),
`DATABASE_URL` (da Key Vault secret ref).

### Rotazione password DB

```bash
# Aggiorna la password admin sul Flexible Server, poi il secret Key Vault
az postgres flexible-server update --name <server> --resource-group <rg> --admin-password '<nuova>'
az keyvault secret set --vault-name <key_vault_name> --name database-url --value 'postgresql+asyncpg://...'
# Nuova revision del Container App per rileggere il secret
az containerapp update --name <container_app> --resource-group <rg> --revision-suffix rot$(date +%s)
```

---

## 4. Migrazioni database

`alembic upgrade head` gira come **Container Apps Job** one-off `{app}-{env}-migrate`, da creare
una tantum con l'immagine dell'app:

```bash
ENVIRONMENT=dev bash configurations/azure/scripts/run_migration.sh
# az containerapp job start --name <app>-dev-migrate --resource-group <rg>
```

Stato / log:

```bash
az containerapp job execution list --name <app>-<env>-migrate --resource-group <rg> -o table
```

---

## 5. Deploy

### Dev — `deploy.sh` (manuale, build server-side)

```bash
ENVIRONMENT=dev bash configurations/azure/scripts/deploy.sh
```

Passi:
1. `uv sync --frozen --extra azure` + `pytest` (blocca se rosso).
2. `az acr build --registry <acr> --image <app>:<git-sha> --image <app>:latest .`
   → build + push **server-side** su ACR (rispetta `.dockerignore`, nessun Docker locale).
3. `az containerapp update --image <acr_login_server>/<app>:<git-sha>` → nuova revision.

### Prod — pipeline CI/CD

Nessuno script: il deploy prod è la pipeline su merge in `main`. Vedi [CICD_PIPELINE.md](CICD_PIPELINE.md).

---

## 6. Log, scaling, diagnostica

```bash
# Log applicativi in streaming
az containerapp logs show --name <container_app> --resource-group <rg> --follow

# Revisions attive
az containerapp revision list --name <container_app> --resource-group <rg> -o table

# Scaling (aggiorna min/max repliche)
az containerapp update --name <container_app> --resource-group <rg> --min-replicas 2 --max-replicas 8

# Stato PostgreSQL
az postgres flexible-server show --name <server> --resource-group <rg>

# Query su Log Analytics (workspace collegato)
az monitor log-analytics query --workspace <workspace-id> \
  --analytics-query "ContainerAppConsoleLogs_CL | order by TimeGenerated desc | take 50"
```

---

## 7. Rollback

Container Apps mantiene le revision. Per rollbackare, riattiva una revision precedente:

```bash
az containerapp revision list --name <container_app> --resource-group <rg> -o table
az containerapp revision activate --revision <revision-precedente> \
  --name <container_app> --resource-group <rg>
# oppure rideploy l'immagine del commit target
az containerapp update --name <container_app> --resource-group <rg> \
  --image <acr_login_server>/<app>:<old-git-sha>
```

---

## 8. Troubleshooting

### Container App non parte / revision unhealthy
Log: `az containerapp logs show ... --follow`. Cause comuni: `DATABASE_URL` non risolto (managed
identity senza ruolo *Key Vault Secrets User*, o secret ref errato), PostgreSQL non raggiungibile
(firewall), immagine assente su ACR.

### `403 / token non valido` sull'app
Verifica `AZURE_TENANT_ID` e `AZURE_CLIENT_ID` iniettati e che il token abbia `aud =
entra_client_id`. `EntraProvider` fa OIDC discovery sull'authority del tenant: il tenant CIAM deve
essere raggiungibile.

### `az acr build` fallisce
Il SP/utente deve avere ruolo `AcrPush` sull'ACR. Verifica anche che il `.dockerignore` non
escluda file necessari al build (src/, Dockerfile, pyproject.toml, uv.lock, migrations/).

### Role assignment falliscono in `terraform apply`
Servono i permessi **User Access Administrator**: i binding su Key Vault (Secrets User) e ACR
(AcrPull) sono role assignment che l'operatore deve poter creare.

### PostgreSQL non raggiungibile
Il Flexible Server ha public access + firewall che consente i servizi Azure. Se il Container App
non si connette, verifica la regola firewall "Allow Azure services" e la connection string.

---

## Risorse utili

- [SETUP_DEV.md](SETUP_DEV.md) · [SETUP_PROD.md](SETUP_PROD.md) · [CICD_PIPELINE.md](CICD_PIPELINE.md)
- [../ARCHITECTURE.md](../ARCHITECTURE.md) — architettura e convenzioni codice
