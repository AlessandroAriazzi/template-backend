#!/bin/bash
# ==============================================
# DEPLOY — DEVELOPMENT ENVIRONMENT
# ==============================================
# Deploy su Cloud Run (ambiente dev).
# I secret vengono letti da Secret Manager (creati da init_secrets.sh).
# La configurazione è letta automaticamente da terraform output (nessun placeholder da modificare).
#
# Prerequisiti:
#   - gcloud auth login
#   - terraform -chdir=configurations/terraform/environments/dev apply completato
#   - ENVIRONMENT=dev bash configurations/init_secrets.sh completato
#
# Uso: bash configurations/deploy_dev.sh
# ==============================================
set -euo pipefail

# === CONFIGURAZIONE ===
# I valori vengono letti direttamente dagli output Terraform dell'ambiente dev.
# Prerequisito: terraform -chdir=configurations/terraform/environments/dev apply completato.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TERRAFORM_DIR="${SCRIPT_DIR}/terraform/environments/dev"

if ! terraform -chdir="${TERRAFORM_DIR}" output -raw project_id &>/dev/null; then
  echo "❌ Output Terraform non disponibili."
  echo "   Esegui prima: terraform -chdir=${TERRAFORM_DIR} apply"
  exit 1
fi

PROJECT_ID=$(terraform -chdir="${TERRAFORM_DIR}" output -raw project_id)
REGION=$(terraform -chdir="${TERRAFORM_DIR}" output -raw region)
APP_NAME=$(terraform -chdir="${TERRAFORM_DIR}" output -raw app_name)
INSTANCE_CONNECTION_NAME=$(terraform -chdir="${TERRAFORM_DIR}" output -raw instance_connection_name)
AR_URL=$(terraform -chdir="${TERRAFORM_DIR}" output -raw artifact_registry_url)

SERVICE_NAME="backend-${APP_NAME}-dev"
# AR_URL formato: REGION-docker.pkg.dev/PROJECT/REPO  → estraiamo solo REPO
AR_REPO="${AR_URL##*/}"
IMAGE_NAME="${AR_URL}/${SERVICE_NAME}"
CLOUDBUILD_BUCKET="gs://${PROJECT_ID}-cloudbuild-dev"

echo "🚀 Deploy DEVELOPMENT"
echo "   Project: ${PROJECT_ID}"
echo "   Service: ${SERVICE_NAME}"
echo "   Region:  ${REGION}"
echo ""

# Verifica gcloud
if ! command -v gcloud &>/dev/null; then
  echo "❌ gcloud CLI non trovato."
  exit 1
fi

# === Step 1: Esecuzione test ===
echo "🧪 Esecuzione test..."
if ! command -v uv &>/dev/null; then
  echo "❌ uv non trovato. Installa: curl -LsSf https://astral.sh/uv/install.sh | sh"
  exit 1
fi
uv sync --frozen
uv run pytest -v --tb=short
echo "✅ Test superati"
echo ""

# === Step 2: Abilita API necessarie ===
echo "🔧 Abilitazione API..."
gcloud services enable \
  run.googleapis.com \
  cloudbuild.googleapis.com \
  artifactregistry.googleapis.com \
  sqladmin.googleapis.com \
  secretmanager.googleapis.com \
  --project="${PROJECT_ID}" \
  --quiet

# === Step 3: Crea bucket Cloud Build regionale (se non esiste) ===
echo "🪣 Verifica bucket Cloud Build (${REGION})..."
gsutil ls "${CLOUDBUILD_BUCKET}" &>/dev/null || \
  gsutil mb -p "${PROJECT_ID}" -l "${REGION}" "${CLOUDBUILD_BUCKET}"

# === Step 4: Crea repository Artifact Registry (se non esiste) ===
echo "📦 Verifica Artifact Registry..."
gcloud artifacts repositories describe "${AR_REPO}" \
  --location="${REGION}" \
  --project="${PROJECT_ID}" \
  --quiet 2>/dev/null || \
gcloud artifacts repositories create "${AR_REPO}" \
  --repository-format=docker \
  --location="${REGION}" \
  --description="Docker images — ${SERVICE_NAME}" \
  --project="${PROJECT_ID}" \
  --quiet

# === Step 5: Build immagine con Cloud Build (regionale) ===
echo "🐳 Build immagine Docker (regione: ${REGION})..."
gcloud builds submit \
  --tag="${IMAGE_NAME}:latest" \
  --region="${REGION}" \
  --gcs-source-staging-dir="${CLOUDBUILD_BUCKET}/_cloudbuild/source" \
  --gcs-log-dir="${CLOUDBUILD_BUCKET}/log" \
  --project="${PROJECT_ID}"

# === Step 6: Deploy su Cloud Run ===
echo "🚢 Deploy Cloud Run (Development)..."
gcloud run deploy "${SERVICE_NAME}" \
  --image="${IMAGE_NAME}:latest" \
  --platform=managed \
  --region="${REGION}" \
  --allow-unauthenticated \
  --service-account="$(gcloud secrets versions access latest --secret=dev-cloudrun-sa-email --project="${PROJECT_ID}")" \
  --add-cloudsql-instances="${INSTANCE_CONNECTION_NAME}" \
  --set-env-vars=ENVIRONMENT=development \
  --set-secrets=\
PROJECT_ID=dev-project-id:latest,\
INSTANCE_CONNECTION_NAME=dev-instance-connection:latest,\
DB_NAME=dev-db-name:latest,\
DB_USER=dev-db-user-app:latest,\
DB_PASS=dev-db-password-app:latest \
  --memory=512Mi \
  --cpu=1 \
  --min-instances=0 \
  --max-instances=5 \
  --timeout=300 \
  --port=8080 \
  --concurrency=80 \
  --project="${PROJECT_ID}"

# === Riepilogo ===
SERVICE_URL=$(gcloud run services describe "${SERVICE_NAME}" \
  --region="${REGION}" \
  --project="${PROJECT_ID}" \
  --format='value(status.url)')

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "✅ Deploy DEVELOPMENT completato!"
echo "   URL:    ${SERVICE_URL}"
echo "   Docs:   ${SERVICE_URL}/docs"
echo "   Health: ${SERVICE_URL}/health"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"