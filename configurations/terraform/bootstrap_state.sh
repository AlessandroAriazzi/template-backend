#!/usr/bin/env bash
# =============================================================================
# bootstrap_state.sh — crea il bucket GCS per lo state Terraform (una tantum).
#
# Lo state remoto NON può creare il bucket che lo contiene (problema chicken-egg),
# quindi questo bucket si crea fuori da Terraform, prima del primo `init`.
#
# Abilita:
#   - versioning  → recupero di state corrotti / rollback
#   - uniform bucket-level access → ACL coerenti (no ACL per-oggetto)
#   - public access prevention → bucket mai esposto pubblicamente
#
# Uso:
#   bash bootstrap_state.sh <PROJECT_ID> [REGION]
#   bash bootstrap_state.sh my-project-dev europe-west1
# =============================================================================
set -euo pipefail

PROJECT_ID="${1:?Uso: bootstrap_state.sh <PROJECT_ID> [REGION]}"
REGION="${2:-europe-west1}"
BUCKET="gs://${PROJECT_ID}-tfstate"

echo "→ Bucket state: ${BUCKET} (project=${PROJECT_ID}, region=${REGION})"

if gcloud storage buckets describe "${BUCKET}" --project="${PROJECT_ID}" >/dev/null 2>&1; then
  echo "  Bucket già esistente — salto la creazione."
else
  gcloud storage buckets create "${BUCKET}" \
    --project="${PROJECT_ID}" \
    --location="${REGION}" \
    --uniform-bucket-level-access \
    --public-access-prevention
  echo "  Bucket creato."
fi

# Versioning ON — indispensabile per recuperare uno state corrotto.
gcloud storage buckets update "${BUCKET}" --versioning
echo "  Versioning abilitato."

echo "✓ Pronto. Ora:"
echo "    cp backend.hcl.example backend.hcl   # imposta bucket = \"${PROJECT_ID}-tfstate\""
echo "    terraform init -backend-config=backend.hcl"
