#!/usr/bin/env bash
# Crea (una tantum) il backend remoto Terraform su Azure Storage: resource group,
# storage account e container per lo state (con lock nativo via blob lease).
#
# Uso: bash bootstrap_state.sh <STORAGE_ACCOUNT> [RESOURCE_GROUP] [LOCATION]
set -euo pipefail

STORAGE_ACCOUNT="${1:?Uso: bootstrap_state.sh <STORAGE_ACCOUNT> [RG] [LOCATION]}"
RESOURCE_GROUP="${2:-rg-tfstate}"
LOCATION="${3:-westeurope}"
CONTAINER="${4:-tfstate}"

echo "==> Resource group $RESOURCE_GROUP ($LOCATION)"
az group create --name "$RESOURCE_GROUP" --location "$LOCATION" --output none

echo "==> Storage account $STORAGE_ACCOUNT"
az storage account create \
  --name "$STORAGE_ACCOUNT" \
  --resource-group "$RESOURCE_GROUP" \
  --location "$LOCATION" \
  --sku Standard_LRS \
  --encryption-services blob \
  --min-tls-version TLS1_2 \
  --allow-blob-public-access false \
  --output none

echo "==> Container $CONTAINER"
az storage container create \
  --name "$CONTAINER" \
  --account-name "$STORAGE_ACCOUNT" \
  --auth-mode login \
  --output none

echo "==> Fatto. Compila backend.hcl con storage_account_name=$STORAGE_ACCOUNT."
