#!/bin/bash
# ==============================================
# INIT SECRETS & DATABASE USERS
# ==============================================
# Eseguire UNA SOLA VOLTA per ambiente, dopo:
#   terraform -chdir=configurations/terraform/environments/${ENVIRONMENT} apply
#
# Cosa fa:
#   1. Legge instance_name e SA email dagli output Terraform
#   2. Raccoglie password DB (input silenzioso)
#   3. Crea utenti PostgreSQL (postgres, owner, app)
#   4. Applica permessi SQL via gcloud sql connect
#      [se IP privato] abilita IP pubblico temporaneo → esegue SQL → ripristina IP privato
#   5. Salva tutte le credenziali in Secret Manager
#   6. [solo prod] Assegna roles/compute.networkUser al Cloud Run Service Agent
#
# Prerequisiti:
#   - terraform apply completato per l'ambiente target
#   - gcloud auth login (utente con ruoli: Cloud SQL Admin, Secret Manager Admin, IAM Admin)
#   - psql installato: brew install libpq (macOS) o apt install postgresql-client (Linux)
#
# Uso:
#   ENVIRONMENT=dev  bash configurations/init_secrets.sh
#   ENVIRONMENT=prod bash configurations/init_secrets.sh
# ==============================================
set -euo pipefail

# ================================================================
# CONFIGURAZIONE
# ================================================================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENVIRONMENT="${ENVIRONMENT:-}"
REGION="europe-west1"

# ================================================================
# VALIDAZIONE
# ================================================================
if [ -z "${ENVIRONMENT}" ]; then
  echo "❌ Specifica l'ambiente: ENVIRONMENT=dev bash configurations/init_secrets.sh"
  exit 1
fi

if [[ "${ENVIRONMENT}" != "dev" && "${ENVIRONMENT}" != "prod" ]]; then
  echo "❌ ENVIRONMENT deve essere 'dev' o 'prod', ricevuto: '${ENVIRONMENT}'"
  exit 1
fi

if ! command -v terraform &>/dev/null; then
  echo "❌ terraform non trovato. Installalo da: https://developer.hashicorp.com/terraform/install"
  exit 1
fi

if ! command -v psql &>/dev/null; then
  echo "❌ psql non trovato."
  echo "   macOS: brew install libpq && brew link --force libpq"
  echo "   Linux: apt install postgresql-client"
  exit 1
fi

echo "🚀 Init Secrets & Database — ambiente: ${ENVIRONMENT}"
echo ""

# ================================================================
# LEGGI OUTPUT TERRAFORM
# ================================================================
TERRAFORM_DIR="${SCRIPT_DIR}/terraform/environments/${ENVIRONMENT}"

echo "📋 Lettura output Terraform da ${TERRAFORM_DIR}..."

if ! terraform -chdir="${TERRAFORM_DIR}" output -raw instance_name &>/dev/null; then
  echo "❌ Output Terraform non disponibili."
  echo "   Esegui prima: terraform -chdir=${TERRAFORM_DIR} apply"
  exit 1
fi

PROJECT_ID=$(terraform -chdir="${TERRAFORM_DIR}" output -raw project_id)
DB_NAME=$(terraform -chdir="${TERRAFORM_DIR}" output -raw db_name)
INSTANCE_NAME=$(terraform -chdir="${TERRAFORM_DIR}" output -raw instance_name)
INSTANCE_CONNECTION_NAME=$(terraform -chdir="${TERRAFORM_DIR}" output -raw instance_connection_name)
SA_EMAIL=$(terraform -chdir="${TERRAFORM_DIR}" output -raw service_account_email)

# Rileva se l'istanza usa solo IP privato (VPC abilitata, enable_public_ip=false)
# terraform output -json restituisce "null" (stringa JSON) se il valore è null
VPC_NAME_JSON=$(terraform -chdir="${TERRAFORM_DIR}" output -json vpc_name 2>/dev/null || echo "null")
VPC_NAME_CLEAN=$(echo "${VPC_NAME_JSON}" | tr -d '"')
if [ "${VPC_NAME_CLEAN}" != "null" ] && [ -n "${VPC_NAME_CLEAN}" ]; then
  USE_PRIVATE_IP=true
else
  USE_PRIVATE_IP=false
fi

echo "   Project: ${PROJECT_ID}"
echo "   DB:      ${DB_NAME}"

echo "   ✓ Instance: ${INSTANCE_NAME}"
echo "   ✓ Connection: ${INSTANCE_CONNECTION_NAME}"
echo "   ✓ SA: ${SA_EMAIL}"
if [ "${USE_PRIVATE_IP}" = "true" ]; then
  echo "   ✓ VPC: ${VPC_NAME_CLEAN} (IP privato, nessun IP pubblico)"
fi
echo ""

# ================================================================
# DERIVAZIONE NOMI UTENTI DB
# ================================================================
DB_USER_OWNER="${DB_NAME}_owner"
DB_USER_APP="${DB_NAME}_app"
# Nome utente PostgreSQL IAM (prod): rimuove .gserviceaccount.com dall'email SA
DB_USER_IAM="${SA_EMAIL%.gserviceaccount.com}"

# ================================================================
# RACCOLTA PASSWORD (input silenzioso)
# ================================================================
collect_password() {
  local USER_LABEL=$1
  local VAR_NAME=$2

  while true; do
    read -rsp "   Password per ${USER_LABEL}: " password
    echo ""
    read -rsp "   Conferma password: " confirm
    echo ""

    if [ -z "${password}" ]; then
      echo "   ❌ La password non può essere vuota, riprova."
    elif [ "${password}" != "${confirm}" ]; then
      echo "   ❌ Le password non corrispondono, riprova."
    else
      printf -v "${VAR_NAME}" '%s' "${password}"
      break
    fi
  done
}

echo "🔑 Inserimento password..."
echo ""
echo "📝 Utente POSTGRES — setup iniziale e emergenze:"
collect_password "postgres" "DB_PASSWORD_POSTGRES"

echo ""
echo "📝 Utente OWNER (${DB_USER_OWNER}) — schema e migration:"
collect_password "${DB_USER_OWNER}" "DB_PASSWORD_OWNER"

if [ "${ENVIRONMENT}" = "dev" ]; then
  echo ""
  echo "📝 Utente APP (${DB_USER_APP}) — backend applicativo:"
  collect_password "${DB_USER_APP}" "DB_PASSWORD_APP"
fi

echo ""
echo "✅ Password acquisite"
echo ""

# ================================================================
# CREA UTENTI DATABASE
# ================================================================
echo "🔐 Creazione utenti database..."

# Imposta password postgres (utente pre-esistente su Cloud SQL)
echo "   Configurazione utente postgres..."
gcloud sql users set-password postgres \
  --instance="${INSTANCE_NAME}" \
  --password="${DB_PASSWORD_POSTGRES}" \
  --project="${PROJECT_ID}"
echo "   ✓ postgres"

# Crea o aggiorna db_owner
if gcloud sql users list --instance="${INSTANCE_NAME}" --project="${PROJECT_ID}" \
    | grep -q "^${DB_USER_OWNER}"; then
  echo "   ⚠️  Utente ${DB_USER_OWNER} esiste già, aggiorno password..."
  gcloud sql users set-password "${DB_USER_OWNER}" \
    --instance="${INSTANCE_NAME}" \
    --password="${DB_PASSWORD_OWNER}" \
    --project="${PROJECT_ID}"
else
  gcloud sql users create "${DB_USER_OWNER}" \
    --instance="${INSTANCE_NAME}" \
    --password="${DB_PASSWORD_OWNER}" \
    --project="${PROJECT_ID}"
fi
echo "   ✓ ${DB_USER_OWNER}"

if [ "${ENVIRONMENT}" = "dev" ]; then
  # Crea o aggiorna db_app (solo dev — in prod usa IAM, creato da Terraform)
  if gcloud sql users list --instance="${INSTANCE_NAME}" --project="${PROJECT_ID}" \
      | grep -q "^${DB_USER_APP}"; then
    echo "   ⚠️  Utente ${DB_USER_APP} esiste già, aggiorno password..."
    gcloud sql users set-password "${DB_USER_APP}" \
      --instance="${INSTANCE_NAME}" \
      --password="${DB_PASSWORD_APP}" \
      --project="${PROJECT_ID}"
  else
    gcloud sql users create "${DB_USER_APP}" \
      --instance="${INSTANCE_NAME}" \
      --password="${DB_PASSWORD_APP}" \
      --project="${PROJECT_ID}"
  fi
  echo "   ✓ ${DB_USER_APP}"
fi

echo "✅ Utenti database configurati"
echo ""

# ================================================================
# APPLICA PERMESSI SQL VIA CLOUD SQL AUTH PROXY
# ================================================================
echo "🔒 Applicazione permessi SQL..."

# Script SQL temporanei — mktemp garantisce nome casuale e permessi 600
SQL_OWNERSHIP=$(mktemp)
SQL_PERMISSIONS=$(mktemp)
chmod 600 "${SQL_OWNERSHIP}" "${SQL_PERMISSIONS}"

# Script ownership — eseguito come postgres
cat > "${SQL_OWNERSHIP}" << EOF
ALTER DATABASE ${DB_NAME} OWNER TO ${DB_USER_OWNER};
ALTER SCHEMA public OWNER TO ${DB_USER_OWNER};
EOF

# Script permessi — eseguito come owner
if [ "${ENVIRONMENT}" = "dev" ]; then
  # Dev: permessi a utente con password
  cat > "${SQL_PERMISSIONS}" << EOF
GRANT CONNECT ON DATABASE ${DB_NAME} TO ${DB_USER_APP};
GRANT USAGE ON SCHEMA public TO ${DB_USER_APP};
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO ${DB_USER_APP};
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO ${DB_USER_APP};
ALTER DEFAULT PRIVILEGES FOR ROLE ${DB_USER_OWNER} IN SCHEMA public
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO ${DB_USER_APP};
ALTER DEFAULT PRIVILEGES FOR ROLE ${DB_USER_OWNER} IN SCHEMA public
    GRANT USAGE, SELECT ON SEQUENCES TO ${DB_USER_APP};
EOF
else
  # Prod: permessi a utente IAM (richiede doppi apici per caratteri speciali)
  cat > "${SQL_PERMISSIONS}" << EOF
GRANT CONNECT ON DATABASE ${DB_NAME} TO "${DB_USER_IAM}";
GRANT USAGE ON SCHEMA public TO "${DB_USER_IAM}";
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO "${DB_USER_IAM}";
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO "${DB_USER_IAM}";
ALTER DEFAULT PRIVILEGES FOR ROLE ${DB_USER_OWNER} IN SCHEMA public
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO "${DB_USER_IAM}";
ALTER DEFAULT PRIVILEGES FOR ROLE ${DB_USER_OWNER} IN SCHEMA public
    GRANT USAGE, SELECT ON SEQUENCES TO "${DB_USER_IAM}";
EOF
fi

# Avviso IP privato — gcloud sql connect usa il proxy interno, ma serve accesso VPC.
# Soluzione automatica: abilita IP pubblico temporaneo con whitelist sul tuo IP,
# esegue le operazioni SQL, poi ripristina IP privato con terraform apply.
if [ "${USE_PRIVATE_IP}" = "true" ]; then
  echo ""
  echo "   ⚠️  L'istanza usa solo IP privato. Abilito IP pubblico temporaneo per le operazioni SQL..."

  MY_IP=$(curl -s --max-time 10 ifconfig.me)
  if [ -z "${MY_IP}" ]; then
    echo "❌ Impossibile rilevare l'IP pubblico corrente (curl ifconfig.me fallito)."
    echo "   Verifica la connessione a internet e riprova."
    exit 1
  fi
  echo "   IP corrente: ${MY_IP}"

  terraform -chdir="${TERRAFORM_DIR}" apply \
    -var="enable_public_ip=true" \
    -var="office_ip=${MY_IP}" \
    -auto-approve
  echo "   ✓ IP pubblico temporaneo abilitato (whitelist: ${MY_IP}/32)"
  echo ""

  # Ripristino IP privato garantito all'uscita dello script (successo o errore)
  trap "echo ''; echo '   Ripristino IP privato...'; terraform -chdir=\"${TERRAFORM_DIR}\" apply -auto-approve; rm -f ${SQL_OWNERSHIP} ${SQL_PERMISSIONS}" EXIT
else
  trap "rm -f ${SQL_OWNERSHIP} ${SQL_PERMISSIONS}" EXIT
fi

# Verifica connessione
echo "   Verifica connessione al database..."
if ! echo "SELECT 1;" | PGPASSWORD="${DB_PASSWORD_POSTGRES}" gcloud sql connect "${INSTANCE_NAME}" \
    --user=postgres \
    --database="${DB_NAME}" \
    --project="${PROJECT_ID}" \
    --quiet \
    -- --no-password --quiet > /dev/null 2>&1; then
  echo "❌ Connessione al database fallita."
  echo "   Verifica: gcloud auth login && gcloud auth application-default login"
  if [ "${USE_PRIVATE_IP}" = "true" ]; then
    echo "   L'istanza usa solo IP privato: abilita temporaneamente IP pubblico o verifica che terraform apply sia andato a buon fine."
  fi
  exit 1
fi
echo "   ✓ Connessione verificata"

# Applica ownership come postgres
echo "   Applicazione ownership come postgres..."
PGPASSWORD="${DB_PASSWORD_POSTGRES}" gcloud sql connect "${INSTANCE_NAME}" \
  --user=postgres \
  --database="${DB_NAME}" \
  --project="${PROJECT_ID}" \
  --quiet \
  -- --no-password --quiet < "${SQL_OWNERSHIP}"
echo "   ✓ Ownership trasferito a ${DB_USER_OWNER}"

# Applica permessi come owner
echo "   Applicazione permessi come ${DB_USER_OWNER}..."
PGPASSWORD="${DB_PASSWORD_OWNER}" gcloud sql connect "${INSTANCE_NAME}" \
  --user="${DB_USER_OWNER}" \
  --database="${DB_NAME}" \
  --project="${PROJECT_ID}" \
  --quiet \
  -- --no-password --quiet < "${SQL_PERMISSIONS}"
echo "   ✓ Permessi applicati"

echo "✅ Permessi SQL configurati"
echo ""

# ================================================================
# SALVA CREDENZIALI IN SECRET MANAGER
# ================================================================
echo "🔐 Salvataggio credenziali in Secret Manager..."

save_secret() {
  local SECRET_NAME=$1
  local SECRET_VALUE=$2

  # Il secret è già stato creato da Terraform come struttura vuota — aggiunge la versione
  echo -n "${SECRET_VALUE}" | gcloud secrets versions add "${SECRET_NAME}" \
    --data-file=- \
    --project="${PROJECT_ID}"
  echo "   ✓ ${SECRET_NAME}"
}

save_secret "${ENVIRONMENT}-project-id"           "${PROJECT_ID}"
save_secret "${ENVIRONMENT}-instance-connection"  "${INSTANCE_CONNECTION_NAME}"
save_secret "${ENVIRONMENT}-db-name"              "${DB_NAME}"
save_secret "${ENVIRONMENT}-db-user-postgres"     "postgres"
save_secret "${ENVIRONMENT}-db-password-postgres" "${DB_PASSWORD_POSTGRES}"
save_secret "${ENVIRONMENT}-db-user-owner"        "${DB_USER_OWNER}"
save_secret "${ENVIRONMENT}-db-password-owner"    "${DB_PASSWORD_OWNER}"
save_secret "${ENVIRONMENT}-cloudrun-sa-email"    "${SA_EMAIL}"

if [ "${ENVIRONMENT}" = "dev" ]; then
  save_secret "${ENVIRONMENT}-db-user-app"        "${DB_USER_APP}"
  save_secret "${ENVIRONMENT}-db-password-app"    "${DB_PASSWORD_APP}"
else
  save_secret "${ENVIRONMENT}-db-user-iam"        "${DB_USER_IAM}"
fi

echo ""
echo "✅ Credenziali salvate in Secret Manager"
echo ""

# ================================================================
# [SOLO PROD] roles/compute.networkUser per Cloud Run Service Agent
# Necessario per Direct VPC Egress verso Cloud SQL con IP privato
# ================================================================
if [ "${ENVIRONMENT}" = "prod" ]; then
  echo "🌐 Configurazione IAM Cloud Run Service Agent (Direct VPC Egress)..."

  PROJECT_NUMBER=$(gcloud projects describe "${PROJECT_ID}" --format='value(projectNumber)')
  CLOUDRUN_AGENT_V1="service-${PROJECT_NUMBER}@serverless-robot-prod.iam.gserviceaccount.com"
  CLOUDRUN_AGENT_V2="service-${PROJECT_NUMBER}@gcp-sa-cloud-run.iam.gserviceaccount.com"

  # Google-managed SA: gcloud iam service-accounts describe non funziona su di essi.
  # add-iam-policy-binding è idempotente — assegna entrambi, ignora errori su quello non attivo.
  for CLOUDRUN_AGENT in "${CLOUDRUN_AGENT_V1}" "${CLOUDRUN_AGENT_V2}"; do
    if gcloud projects add-iam-policy-binding "${PROJECT_ID}" \
        --member="serviceAccount:${CLOUDRUN_AGENT}" \
        --role="roles/compute.networkUser" \
        --condition=None \
        --quiet 2>/dev/null; then
      echo "   ✓ roles/compute.networkUser → ${CLOUDRUN_AGENT}"
    else
      echo "   ⚠️  Skip (SA non attivo): ${CLOUDRUN_AGENT}"
    fi
  done
  echo ""
fi

# ================================================================
# RIEPILOGO
# ================================================================
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "✅ INIT COMPLETATO — ambiente: ${ENVIRONMENT}"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""
echo "📋 Risorse configurate:"
echo "   Instance:   ${INSTANCE_NAME}"
echo "   Connection: ${INSTANCE_CONNECTION_NAME}"
echo "   SA:         ${SA_EMAIL}"
echo ""
echo "👥 Utenti database:"
echo "   postgres         → setup iniziale e emergenze"
echo "   ${DB_USER_OWNER}  → schema, migration"
if [ "${ENVIRONMENT}" = "dev" ]; then
  echo "   ${DB_USER_APP}   → backend applicativo (password)"
else
  echo "   ${DB_USER_IAM}  → backend applicativo (IAM DB Auth, nessuna password)"
fi
echo ""
echo "📝 PROSSIMI PASSI"
echo ""
echo "1️⃣  Prima migrazione Alembic:"
echo "    alembic upgrade head"
echo ""
echo "2️⃣  Deploy su Cloud Run:"
echo "    bash configurations/deploy_${ENVIRONMENT}.sh"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
