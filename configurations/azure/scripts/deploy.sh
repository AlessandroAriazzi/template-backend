#!/usr/bin/env bash
# Deploy manuale su Container Apps: build immagine, push su ACR, aggiorna la
# revisione del Container App. Legge la configurazione dagli output Terraform.
#
# Uso: ENVIRONMENT=dev bash configurations/azure/scripts/deploy.sh
set -euo pipefail

ENVIRONMENT="${ENVIRONMENT:-dev}"
TF_DIR="configurations/azure/terraform/environments/${ENVIRONMENT}"

RG=$(terraform -chdir="$TF_DIR" output -raw resource_group_name)
ACR_LOGIN=$(terraform -chdir="$TF_DIR" output -raw acr_login_server)
ACR_NAME=$(terraform -chdir="$TF_DIR" output -raw acr_name)
APP_NAME=$(terraform -chdir="$TF_DIR" output -raw app_name)
CONTAINER_APP=$(terraform -chdir="$TF_DIR" output -raw container_app_name)
GIT_SHA=$(git rev-parse --short HEAD)
IMAGE="${ACR_LOGIN}/${APP_NAME}:${GIT_SHA}"

echo "==> Test locali"
uv sync --frozen --extra azure
uv run pytest -q

echo "==> Build & push $IMAGE (ACR build)"
az acr build --registry "$ACR_NAME" --image "${APP_NAME}:${GIT_SHA}" --image "${APP_NAME}:latest" .

echo "==> Aggiornamento Container App"
az containerapp update \
  --name "$CONTAINER_APP" \
  --resource-group "$RG" \
  --image "$IMAGE" \
  --output none

echo "==> Deploy completato."
