# Setup ambiente Production — Azure

Questa guida porta da zero a un ambiente prod funzionante su Azure con CI/CD Bitbucket.
Da seguire **una volta sola** per ogni nuovo progetto.

Prerequisiti generali, architettura e note auth: vedi [SETUP_DEV.md](SETUP_DEV.md).
Riferimento tecnico: [OPERAZIONI_AZURE.md](OPERAZIONI_AZURE.md) · Pipeline: [CICD_PIPELINE.md](CICD_PIPELINE.md)

---

## Differenze architetturali dev vs prod

| Aspetto | Dev | Prod |
|---|---|---|
| PostgreSQL SKU | `B_Standard_B1ms` (burstable) | `GP_Standard_D2ds_v5` (general purpose) |
| Storage DB | 32 GB | 64 GB (`db_storage_mb = 65536`) |
| Backup | 7 giorni | **14 giorni** |
| High Availability | No | **Sì** zone-redundant (`enable_high_availability = true`) |
| Container App repliche | `min_replicas = 0` (scale-to-zero) | `min_replicas = 1` (no cold start), max 5 |
| CPU / memoria replica | 0.5 / 1Gi | 1.0 / 2Gi |
| ACR SKU | `Basic` | `Standard` |
| Deploy | Manuale (`deploy.sh`) | Automatico via pipeline CI/CD |

Questi flag sono già impostati in `configurations/azure/terraform/environments/prod/main.tf`.

---

## Checklist setup prod

### 1. Backend remoto dello state

Come in dev, con `backend.hcl` nell'ambiente prod (storage account/container dedicati consigliati):

```bash
bash configurations/azure/scripts/bootstrap_state.sh yourtfstateprod rg-tfstate westeurope
cp configurations/azure/terraform/environments/prod/backend.hcl.example \
   configurations/azure/terraform/environments/prod/backend.hcl
# imposta storage_account_name / resource_group_name / container_name
```

---

### 2. Configura terraform.tfvars

`configurations/azure/terraform/environments/prod/terraform.tfvars`:

| Variabile | Esempio | Note |
|---|---|---|
| `location` | `"westeurope"` | Regione Azure |
| `app_name` | `"myapp"` | Stesso valore di dev |
| `db_name` | `"app"` | Stesso nome database |
| `db_sku_name` | `"GP_Standard_D2ds_v5"` | SKU prod general purpose |
| `entra_tenant_id` | `"<tenant CIAM>"` | Tenant ID Entra External ID |
| `app_redirect_uris` | `["https://myapp.example.com/callback"]` | URL reali di prod |

---

### 3. Provisiona

```bash
export TF=configurations/azure/terraform/environments/prod
terraform -chdir=$TF init -backend-config=backend.hcl
terraform -chdir=$TF plan
terraform -chdir=$TF apply
terraform -chdir=$TF output
```

> L'apply prod richiede ~15 minuti — PostgreSQL con HA zone-redundant impiega più tempo.

---

### 4. Prima migrazione database

Come in dev con `ENVIRONMENT=prod` (Container Apps Job `{app}-prod-migrate`):

```bash
ENVIRONMENT=prod bash configurations/azure/scripts/run_migration.sh
```

---

### 5. Configura Bitbucket Pipelines

Il deploy prod è **solo** la pipeline su merge in `main`.

#### 5a. Copia il template pipeline

```bash
cp configurations/azure/bitbucket-pipelines.example.yml bitbucket-pipelines.yml
```

#### 5b. Crea un Service Principal CI/CD

```bash
az ad sp create-for-rbac --name "cicd-myapp-prod" \
  --role Contributor \
  --scopes /subscriptions/<SUB_ID>/resourceGroups/<RESOURCE_GROUP>
# annota appId (client id), password (client secret), tenant
```

Il SP deve poter fare `az acr build` (ruolo su ACR, es. `AcrPush`) e `az containerapp update`
(Contributor sul RG). Restringi lo scope al Resource Group dell'app.

#### 5c. Aggiungi le variabili repo su Bitbucket

*Repository settings → Repository variables*:

| Variabile | Tipo | Valore |
|---|---|---|
| `AZ_CLIENT_ID` | Secured | `appId` del SP |
| `AZ_CLIENT_SECRET` | Secured | `password` del SP |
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

#### 5d. Abilita Pipelines + branch protection

*Repository settings → Pipelines → Enable* → ON.
*Branch restrictions* su `main`: nessun push diretto, min 1 approvazione + 1 build verde.

---

### 6. Primo deploy

Merge su `main` → la pipeline esegue: quality gate → `az acr build` → `az containerapp update`.
Vedi [CICD_PIPELINE.md](CICD_PIPELINE.md).

---

### 7. Verifica

```bash
FQDN=$(terraform -chdir=$TF output -raw container_app_fqdn)
curl "https://${FQDN}/health"
```

---

## Checklist go-live

- [ ] PostgreSQL SKU prod + HA zone-redundant + backup 14gg
- [ ] Container App `min_replicas = 1` (no cold start)
- [ ] ACR Standard
- [ ] Service Principal CI/CD con scope ristretto al RG
- [ ] Variabili CI/CD su Bitbucket (Secured per client id/secret)
- [ ] Branch protection su `main`
- [ ] Migrazione applicata, `/health` e `/health/db` verdi
- [ ] (opz.) Custom domain + certificato sul Container App ingress

---

## Risorse utili

- [OPERAZIONI_AZURE.md](OPERAZIONI_AZURE.md) — runbook operativo
- [SETUP_DEV.md](SETUP_DEV.md) — guida equivalente per dev
- [CICD_PIPELINE.md](CICD_PIPELINE.md) — pipeline CI/CD dettagliata
