#!/usr/bin/env bash
# Esegue `alembic upgrade head` come Container Apps Job one-off, riusando
# l'immagine dell'app. Il job va creato una tantum (vedi documentazione azure/).
#
# Uso: ENVIRONMENT=dev bash configurations/azure/scripts/run_migration.sh
set -euo pipefail

ENVIRONMENT="${ENVIRONMENT:-dev}"
TF_DIR="configurations/azure/terraform/environments/${ENVIRONMENT}"

RG=$(terraform -chdir="$TF_DIR" output -raw resource_group_name)
APP_NAME=$(terraform -chdir="$TF_DIR" output -raw app_name)
JOB_NAME="${APP_NAME}-${ENVIRONMENT}-migrate"

echo "==> Avvio job migrazione $JOB_NAME"
az containerapp job start --name "$JOB_NAME" --resource-group "$RG" --output none

echo "==> Job avviato. Controlla lo stato con: az containerapp job execution list --name $JOB_NAME --resource-group $RG"
