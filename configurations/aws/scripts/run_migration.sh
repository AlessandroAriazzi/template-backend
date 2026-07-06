#!/usr/bin/env bash
# Esegue `alembic upgrade head` come task ECS one-off (RunTask), riusando la
# stessa immagine dell'app. Richiede una task definition dedicata alle migrazioni
# oppure un override del comando. Qui usiamo la task definition dell'app con
# command override.
#
# Uso: ENVIRONMENT=dev bash configurations/aws/scripts/run_migration.sh
set -euo pipefail

ENVIRONMENT="${ENVIRONMENT:-dev}"
TF_DIR="configurations/aws/terraform/environments/${ENVIRONMENT}"

REGION=$(terraform -chdir="$TF_DIR" output -raw region)
CLUSTER=$(terraform -chdir="$TF_DIR" output -raw ecs_cluster_name)
APP_NAME=$(terraform -chdir="$TF_DIR" output -raw app_name)
TASK_FAMILY="${APP_NAME}-${ENVIRONMENT}"

# Subnet/security group vanno recuperati; in questo template li si passa via env
# per semplicità. Adatta secondo la tua rete (vedi output VPC).
: "${SUBNETS:?Esporta SUBNETS=subnet-aaa,subnet-bbb}"
: "${SECURITY_GROUP:?Esporta SECURITY_GROUP=sg-xxxx}"

echo "==> RunTask migrazione (alembic upgrade head)"
aws ecs run-task \
  --cluster "$CLUSTER" \
  --task-definition "$TASK_FAMILY" \
  --launch-type FARGATE \
  --region "$REGION" \
  --network-configuration "awsvpcConfiguration={subnets=[${SUBNETS}],securityGroups=[${SECURITY_GROUP}],assignPublicIp=ENABLED}" \
  --overrides '{"containerOverrides":[{"name":"app","command":["uv","run","alembic","upgrade","head"]}]}'

echo "==> Task avviato. Controlla i log su CloudWatch (/ecs/${TASK_FAMILY})."
