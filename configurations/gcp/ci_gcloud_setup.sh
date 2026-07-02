#!/bin/bash
# Installa gcloud CLI e autentica il SA CI/CD.
# Usato dagli step Bitbucket che necessitano di gcloud.
# Richiede variabile GCLOUD_SA_KEY (base64 JSON key) nel workspace Bitbucket.
# Richiede che PROJECT_ID sia già esportato nello step chiamante.
set -euo pipefail

apt-get update -qq
apt-get install -y -qq curl apt-transport-https gnupg ca-certificates

curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg \
  | gpg --dearmor -o /usr/share/keyrings/cloud.google.gpg

echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" \
  > /etc/apt/sources.list.d/google-cloud-sdk.list

apt-get update -qq
apt-get install -y -qq google-cloud-cli

echo "${GCLOUD_SA_KEY}" | base64 -d > /tmp/sa-key.json
gcloud auth activate-service-account --key-file=/tmp/sa-key.json --quiet
gcloud config set project "${PROJECT_ID}" --quiet
