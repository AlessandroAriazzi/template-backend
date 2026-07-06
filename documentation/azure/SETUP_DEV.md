# Setup ambiente Development — Azure

Questa guida porta da zero a un ambiente dev funzionante su Azure.
Da seguire **una volta sola** per ogni nuovo progetto.

Compute **Container Apps**, DB su **PostgreSQL Flexible Server**, auth con **Entra External ID
(CIAM)**, immagini su **ACR** (build server-side con **ACR Tasks**), segreti in **Key Vault**,
log su **Log Analytics**. Infrastruttura via **Terraform** (`configurations/azure/terraform`),
pattern modulo unico flag-driven + ambienti `dev`/`prod`.

Riferimento tecnico: [OPERAZIONI_AZURE.md](OPERAZIONI_AZURE.md) · Pipeline: [CICD_PIPELINE.md](CICD_PIPELINE.md)

---

## Architettura provisionata

```
Internet ── Container App (ingress, CLOUD_PROVIDER=azure)
                 │  identità gestita (user-assigned)
                 ├── ACR (pull immagini via AcrPull)
                 ├── Key Vault (secret database-url via Key Vault Secrets User)
                 ├── PostgreSQL Flexible Server (public access + firewall Azure)
                 └── Entra External ID (app registration → verifica JWT via JWKS)
Log: Log Analytics · Registry: ACR · Build: ACR Tasks (az acr build)
```

---

## Prerequisiti

Strumenti nel PATH:

```bash
az --version             # Azure CLI, `az login`
terraform version        # >= 1.5
uv --version
```

- Subscription Azure con ruoli **Owner/Contributor + User Access Administrator**.
- Un **tenant Entra External ID** (CIAM) già creato — serve il suo **Tenant ID**.
- Docker **non** richiesto: l'immagine si builda con `az acr build` (server-side).

---

## Checklist setup dev

### 1. Backend remoto dello state (una tantum)

Lo stato Terraform va su **Azure Storage** (lock nativo via blob lease):

```bash
bash configurations/azure/scripts/bootstrap_state.sh yourtfstate rg-tfstate westeurope
cp configurations/azure/terraform/environments/dev/backend.hcl.example \
   configurations/azure/terraform/environments/dev/backend.hcl
# imposta storage_account_name / resource_group_name / container_name in backend.hcl
```

> `backend.hcl` è gitignorato; si committa solo `.example`.

---

### 2. Configura terraform.tfvars

`configurations/azure/terraform/environments/dev/terraform.tfvars`:

| Variabile | Esempio | Note |
|---|---|---|
| `location` | `"westeurope"` | Regione Azure |
| `app_name` | `"myapp"` | Naming di tutte le risorse |
| `db_name` | `"app"` | Nome database applicativo |
| `entra_tenant_id` | `"<tenant CIAM>"` | Tenant ID Entra External ID (pre-esistente) |
| `app_redirect_uris` | `["http://localhost:3000/callback"]` | Redirect URI SPA autorizzati |

> La password del DB è generata da Terraform e salvata in Key Vault come secret `database-url`.

---

### 3. Provisiona

```bash
export TF=configurations/azure/terraform/environments/dev
terraform -chdir=$TF init -backend-config=backend.hcl
terraform -chdir=$TF plan
terraform -chdir=$TF apply
terraform -chdir=$TF output
```

Terraform crea: Resource Group, Log Analytics, identità user-assigned, ACR (+ AcrPull),
PostgreSQL Flexible Server + DB + firewall, Key Vault + secret `database-url` + role assignment,
`azuread_application`/`service_principal` (Entra), Container App Environment + Container App.

Output principali: `acr_login_server`, `acr_name`, `container_app_name`, `container_app_fqdn`,
`entra_client_id`, `resource_group_name`, `postgres_fqdn`, `key_vault_name`.

> L'apply richiede ~10 minuti — PostgreSQL Flexible Server impiega tempo.

---

### 4. Env dell'applicazione

Il Container App riceve già (da Terraform):

```env
CLOUD_PROVIDER=azure
AZURE_TENANT_ID=<entra_tenant_id>
AZURE_CLIENT_ID=<entra_client_id, audience del token>
DATABASE_URL=<secret Key Vault, riferito via secret_name + managed identity>
```

---

### 5. Prima migrazione database

`alembic upgrade head` gira come **Container Apps Job** one-off (`{app}-{env}-migrate`), da creare
una tantum con la stessa immagine dell'app. Poi:

```bash
ENVIRONMENT=dev bash configurations/azure/scripts/run_migration.sh
# az containerapp job start --name <app>-dev-migrate ...
```

Stato: `az containerapp job execution list --name <app>-dev-migrate --resource-group <rg>`.

---

### 6. Build & Deploy

Build **server-side con ACR Tasks** (nessun Docker locale). `deploy.sh`: pytest → `az acr build`
(build + push su ACR) → `az containerapp update` con la nuova immagine.

```bash
ENVIRONMENT=dev bash configurations/azure/scripts/deploy.sh
# uv run pytest → az acr build → az containerapp update --image ...
```

---

### 7. Verifica

```bash
FQDN=$(terraform -chdir=$TF output -raw container_app_fqdn)
curl "https://${FQDN}/health"
curl "https://${FQDN}/health/db"
```

Log:

```bash
az containerapp logs show --name "$(terraform -chdir=$TF output -raw container_app_name)" \
  --resource-group "$(terraform -chdir=$TF output -raw resource_group_name)" --follow
```

---

## Riepilogo sequenza

```
1. bootstrap_state.sh        ← Azure Storage state (una tantum)
2. terraform.tfvars          ← location, app_name, db_name, entra_tenant_id
3. terraform apply           ← RG/PostgreSQL/ACR/KeyVault/Entra/Container App
4. env app                   ← già iniettato dal Container App
5. run_migration.sh          ← prima migrazione (Container Apps Job)
6. deploy.sh                 ← az acr build + containerapp update
7. curl /health
```

---

## Note sull'auth Entra

`EntraProvider` (`src/core/auth/entra.py`) fa **OIDC discovery** sull'authority del tenant e
verifica i JWT contro le JWKS pubblicate, validando `iss` e `aud` (= `AZURE_CLIENT_ID`).
Normalizza `uid` da `oid`/`sub`. Nessun SDK Azure necessario per la verifica (pura JWKS).

---

## Risorse utili

- [OPERAZIONI_AZURE.md](OPERAZIONI_AZURE.md) — runbook operativo
- [SETUP_PROD.md](SETUP_PROD.md) — ambiente production
- [CICD_PIPELINE.md](CICD_PIPELINE.md) — pipeline CI/CD Bitbucket
- [../ARCHITECTURE.md](../ARCHITECTURE.md) — architettura e convenzioni
