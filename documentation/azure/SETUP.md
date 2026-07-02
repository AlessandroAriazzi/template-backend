# ☁️ Setup Azure

Deploy del backend su **Container Apps**, DB su **PostgreSQL Flexible Server**, auth con
**Entra External ID (CIAM)**, immagini su **ACR**, segreti in **Key Vault**, log su
**Log Analytics**. Infrastruttura via **Terraform** (`configurations/azure/terraform`), pattern
modulo unico + ambienti `dev`/`prod`.

## Architettura provisionata

```
Internet ── Container App (ingress, CLOUD_PROVIDER=azure)
                 │  identità gestita (user-assigned)
                 ├── ACR (pull immagini via AcrPull)
                 ├── Key Vault (secret database-url via Key Vault Secrets User)
                 ├── PostgreSQL Flexible Server (public access + firewall Azure)
                 └── Entra External ID (app registration → verifica JWT via JWKS)
Log: Log Analytics · Registry: ACR
```

## Prerequisiti

- Azure CLI (`az login`) con permessi Owner/Contributor + User Access Administrator sulla subscription
- Un **tenant Entra External ID** già creato (CIAM); serve il suo Tenant ID
- Terraform ≥ 1.5, Docker, `uv`

## 1. Backend remoto dello state (una tantum)

```bash
bash configurations/azure/scripts/bootstrap_state.sh yourtfstate rg-tfstate westeurope
cp configurations/azure/terraform/environments/dev/backend.hcl.example \
   configurations/azure/terraform/environments/dev/backend.hcl
# modifica storage_account_name/resource_group_name in backend.hcl
```

## 2. Configura le variabili

In `configurations/azure/terraform/environments/dev/terraform.tfvars` imposta `app_name`,
`db_name`, `location`, `entra_tenant_id` (il tuo tenant CIAM) e i redirect URI. La password del
DB è generata da Terraform e salvata in Key Vault come `database-url`.

## 3. Provisiona

```bash
export TF=configurations/azure/terraform/environments/dev
terraform -chdir=$TF init -backend-config=backend.hcl
terraform -chdir=$TF plan
terraform -chdir=$TF apply
```

Output principali: `acr_login_server`, `container_app_fqdn`, `entra_client_id`,
`resource_group_name`, `key_vault_name`.

## 4. Env dell'applicazione

Il Container App riceve già (da Terraform):

```env
CLOUD_PROVIDER=azure
AZURE_TENANT_ID=<entra_tenant_id>
AZURE_CLIENT_ID=<entra_client_id, audience del token>
DATABASE_URL=<secret Key Vault, riferito via secret_name>
```

## 5. Migrazioni

Crea (una tantum) un Container Apps Job che esegue `alembic upgrade head` con la stessa
immagine, poi:

```bash
ENVIRONMENT=dev bash configurations/azure/scripts/run_migration.sh
```

## 6. Build & Deploy

```bash
ENVIRONMENT=dev bash configurations/azure/scripts/deploy.sh
# az acr build → az containerapp update --image ...
```

L'app risponde su `https://<container_app_fqdn>/health`.

## CI/CD

Template pipeline: `configurations/azure/bitbucket-pipelines.example.yml`. Variabili repo:
`AZ_CLIENT_ID`, `AZ_CLIENT_SECRET`, `AZ_TENANT_ID`, `ACR_NAME`, `ACR_LOGIN_SERVER`,
`RESOURCE_GROUP`, `CONTAINER_APP`, `APP_NAME`.

## Differenze prod

`environments/prod`: Flexible Server `GP_*` + HA zone-redundant + backup 14gg + geo-redundant,
`min_replicas = 1` (niente scale-to-zero), ACR Standard, Key Vault purge protection. Vedi
`prod/main.tf`.

## Note sull'auth Entra

`EntraProvider` (`src/core/auth/entra.py`) fa **OIDC discovery** sull'authority del tenant e
verifica i JWT contro le JWKS pubblicate, validando `iss` e `aud` (= `AZURE_CLIENT_ID`).
Normalizza `uid` da `oid`/`sub`. Nessun SDK Azure necessario per la verifica.
