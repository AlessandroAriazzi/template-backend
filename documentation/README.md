# 📚 Documentazione — Backend Template multi-cloud

Backend FastAPI (modular monolith) **svincolato dal cloud provider**. Forkalo e usalo su GCP,
AWS, Azure o **puramente locale/on-prem**. Una env var — `CLOUD_PROVIDER` — seleziona auth e
connessione DB; il codice di dominio non cambia mai.

## Scegli il tuo provider

| Provider | `CLOUD_PROVIDER` | Auth | Compute | DB | Guida setup |
|---|---|---|---|---|---|
| **Locale / on-prem** | `local` | JWT HS256 (dev) | Uvicorn / Docker | Postgres (qualsiasi) | [local/SETUP_LOCAL.md](local/SETUP_LOCAL.md) |
| **Google Cloud** | `gcp` | Firebase Auth | Cloud Run | Cloud SQL | [gcp/SETUP_DEV.md](gcp/SETUP_DEV.md) · [gcp/SETUP_PROD.md](gcp/SETUP_PROD.md) |
| **AWS** | `aws` | Cognito | ECS Fargate + ALB | RDS PostgreSQL | [aws/SETUP.md](aws/SETUP.md) |
| **Azure** | `azure` | Entra External ID | Container Apps | PostgreSQL Flexible | [azure/SETUP.md](azure/SETUP.md) |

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

## Config per-provider (`configurations/`)

```
configurations/
  local/   docker-compose + .env.local + scripts (make_dev_token)
  gcp/     terraform + script gcloud (Cloud Run, Cloud SQL, Secret Manager)
  aws/     terraform + script (ECS Fargate, RDS, Cognito, ECR, Secrets Manager)
  azure/   terraform + script (Container Apps, Postgres Flexible, ACR, Entra, Key Vault)
```
