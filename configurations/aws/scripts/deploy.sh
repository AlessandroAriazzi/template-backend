#!/usr/bin/env bash
# Deploy manuale su ECS Fargate — build server-side via CodeBuild (NO docker
# locale, come Cloud Build su GCP / ACR Tasks su Azure). Carica il sorgente su
# S3, avvia CodeBuild (build + push ECR), poi aggiorna il service ECS.
# Legge la configurazione dagli output Terraform.
#
# Uso: ENVIRONMENT=dev bash configurations/aws/scripts/deploy.sh
set -euo pipefail

ENVIRONMENT="${ENVIRONMENT:-dev}"
TF_DIR="configurations/aws/terraform/environments/${ENVIRONMENT}"

REGION=$(terraform -chdir="$TF_DIR" output -raw region)
CLUSTER=$(terraform -chdir="$TF_DIR" output -raw ecs_cluster_name)
SERVICE=$(terraform -chdir="$TF_DIR" output -raw ecs_service_name)
PROJECT=$(terraform -chdir="$TF_DIR" output -raw codebuild_project_name)
SRC_BUCKET=$(terraform -chdir="$TF_DIR" output -raw codebuild_source_bucket)
GIT_SHA=$(git rev-parse --short HEAD)

echo "==> Test locali"
uv sync --frozen --extra aws
uv run pytest -q

echo "==> Pacchetto sorgente → s3://${SRC_BUCKET}/source.zip"
TMP_ZIP=$(mktemp -t source-XXXX).zip
git archive --format=zip -o "$TMP_ZIP" HEAD
aws s3 cp "$TMP_ZIP" "s3://${SRC_BUCKET}/source.zip" --region "$REGION"
rm -f "$TMP_ZIP"

echo "==> Avvio CodeBuild ${PROJECT} (build + push ECR, server-side)"
BUILD_ID=$(aws codebuild start-build \
  --project-name "$PROJECT" \
  --environment-variables-override "name=IMAGE_TAG,value=${GIT_SHA},type=PLAINTEXT" \
  --region "$REGION" \
  --query 'build.id' --output text)

echo "==> Attesa completamento build ($BUILD_ID)"
while true; do
  STATUS=$(aws codebuild batch-get-builds --ids "$BUILD_ID" --region "$REGION" \
    --query 'builds[0].buildStatus' --output text)
  case "$STATUS" in
    SUCCEEDED) echo "  build OK"; break ;;
    IN_PROGRESS) sleep 10 ;;
    *) echo "  build fallita: $STATUS"; exit 1 ;;
  esac
done

echo "==> Aggiornamento service ECS (force new deployment)"
aws ecs update-service --cluster "$CLUSTER" --service "$SERVICE" \
  --force-new-deployment --region "$REGION" >/dev/null

echo "==> Deploy avviato. Rollout: aws ecs wait services-stable --cluster $CLUSTER --services $SERVICE"
