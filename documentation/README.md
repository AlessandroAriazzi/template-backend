# 📚 Documentazione — Backend Template multi-cloud

Backend FastAPI (modular monolith) **svincolato dal cloud provider**. Forkalo e usalo su GCP,
AWS, Azure o **puramente locale/on-prem**. Una env var — `CLOUD_PROVIDER` — seleziona auth e
connessione DB; il codice di dominio non cambia mai.

## Scegli il tuo provider

| Provider | `CLOUD_PROVIDER` | Auth | Compute | DB | Guida setup |
|---|---|---|---|---|---|
| **Locale / on-prem** | `local` | JWT HS256 (dev) | Uvicorn / Docker | Postgres (qualsiasi) | [local/SETUP_LOCAL.md](local/SETUP_LOCAL.md) |
| **Google Cloud** | `gcp` | Firebase Auth | Cloud Run | Cloud SQL | [gcp/SETUP_DEV.md](gcp/SETUP_DEV.md) · [gcp/SETUP_PROD.md](gcp/SETUP_PROD.md) |
| **AWS** | `aws` | Cognito | ECS Fargate + ALB | RDS PostgreSQL | [aws/SETUP_DEV.md](aws/SETUP_DEV.md) · [aws/SETUP_PROD.md](aws/SETUP_PROD.md) |
| **Azure** | `azure` | Entra External ID | Container Apps | PostgreSQL Flexible | [azure/SETUP_DEV.md](azure/SETUP_DEV.md) · [azure/SETUP_PROD.md](azure/SETUP_PROD.md) |

Ogni provider cloud ha guide interne con la stessa struttura: `SETUP_DEV`, `SETUP_PROD`,
`OPERAZIONI_<cloud>` (runbook), `CICD_PIPELINE`. In più, `ARCHITETTURA_CLOUD.md` è un documento
tecnico **client-facing** che descrive in dettaglio l'architettura cloud del provider (componenti,
flussi, sicurezza, HA/DR, costi) — pensato come deliverable per il cliente finale:
[gcp](gcp/ARCHITETTURA_CLOUD.md) · [aws](aws/ARCHITETTURA_CLOUD.md) · [azure](azure/ARCHITETTURA_CLOUD.md).

## Documenti trasversali

- [ARCHITECTURE.md](ARCHITECTURE.md) — stack, architettura a layer, struttura repo, convenzioni (comune a tutti i provider).
- [UV_PYPROJECT.md](UV_PYPROJECT.md) — gestione dipendenze con `uv` ed extra per-provider.

## Come funziona l'astrazione

- **Auth** — `src/core/auth/`: un `AuthProvider` per provider (Firebase / Cognito / Entra / Local),
  selezionato da `get_auth_provider()`. Tutti restituiscono claims normalizzati
  `{uid, email, name, email_verified}`.
- **DB** — `src/config/database.py`: `DATABASE_URL` standard per local/aws/azure/on-prem;
  Cloud SQL Connector per GCP. Stessa logica in `migrations/env.py`.
- **Dipendenze** — core provider-agnostiche; SDK cloud negli extra `[gcp|aws|azure]` di
  `pyproject.toml`, importati lazy solo dal provider attivo.

## Root neutra & build context per provider

La **root del progetto è neutra** rispetto a ogni cloud (default `local`/on-prem): un fork appena
clonato non contiene artefatti di provider a vista. La `bitbucket-pipelines.yml` a root è solo il
**quality gate** (lint/format/type/test); per il deploy si copia il template del provider
(`configurations/<cloud>/bitbucket-pipelines.example.yml`).

Ogni cloud builda l'immagine **server-side** (nessun Docker locale) e usa il proprio meccanismo
nativo per escludere file dal contesto caricato — non esistono `.awsignore`/`.acrignore`:

| Provider | Tool build/upload | Ignore file |
|---|---|---|
| **local** | build Docker locale (opzionale) | `.dockerignore` |
| **gcp** | `gcloud builds submit` (Cloud Build) | `.gcloudignore` — copiare da `configurations/gcp/` a root |
| **aws** | `git archive` → S3 → CodeBuild | `.gitattributes` (`export-ignore`) a root |
| **azure** | `az acr build` (ACR Tasks) | `.dockerignore` a root |

`.env*` è sempre escluso (git-ignored, mai versionato). Dettagli in `.gitattributes` e
`configurations/gcp/.gcloudignore`.

## Config per-provider (`configurations/`)

```
configurations/
  local/   docker-compose + .env.local + scripts (make_dev_token)
  gcp/     terraform + script gcloud (Cloud Run, Cloud SQL, Secret Manager)
  aws/     terraform + script (ECS Fargate, RDS, Cognito, ECR, Secrets Manager)
  azure/   terraform + script (Container Apps, Postgres Flexible, ACR, Entra, Key Vault)
```
