#!/usr/bin/env bash
# Crea (una tantum) il backend remoto Terraform: bucket S3 versionato + tabella
# DynamoDB per il lock dello state. Risolve il problema dell'uovo e gallina.
#
# Uso: bash bootstrap_state.sh <BUCKET_NAME> [REGION] [LOCK_TABLE]
set -euo pipefail

BUCKET="${1:?Uso: bootstrap_state.sh <BUCKET_NAME> [REGION] [LOCK_TABLE]}"
REGION="${2:-eu-west-1}"
LOCK_TABLE="${3:-terraform-locks}"

echo "==> Creazione bucket S3 $BUCKET ($REGION)"
if [ "$REGION" = "us-east-1" ]; then
  aws s3api create-bucket --bucket "$BUCKET" --region "$REGION"
else
  aws s3api create-bucket --bucket "$BUCKET" --region "$REGION" \
    --create-bucket-configuration LocationConstraint="$REGION"
fi

aws s3api put-bucket-versioning --bucket "$BUCKET" \
  --versioning-configuration Status=Enabled
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

echo "==> Creazione tabella DynamoDB $LOCK_TABLE per il lock"
aws dynamodb create-table \
  --table-name "$LOCK_TABLE" \
  --attribute-definitions AttributeName=LockID,AttributeType=S \
  --key-schema AttributeName=LockID,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST \
  --region "$REGION" 2>/dev/null || echo "  (tabella già esistente, ok)"

echo "==> Fatto. Compila backend.hcl con bucket=$BUCKET, dynamodb_table=$LOCK_TABLE."
