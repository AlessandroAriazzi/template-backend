# 🖥️ Setup Locale / On-Prem

Esegui il backend **senza alcun cloud**: PostgreSQL in Docker, auth JWT HS256 di sviluppo,
migrazioni Alembic locali. Stessa configurazione utile per deploy **on-premise** (basta puntare
`DATABASE_URL` al tuo Postgres e firmare i token con il tuo IdP o con `LOCAL_JWT_SECRET`).

## Prerequisiti

- Python 3.12+ e [`uv`](https://docs.astral.sh/uv/)
- Docker + Docker Compose (per il Postgres locale; in alternativa un Postgres già disponibile)

## 1. Installa le dipendenze

```bash
uv sync            # core: nessun SDK cloud richiesto per 'local'
```

## 2. Avvia PostgreSQL

```bash
docker compose -f configurations/local/docker-compose.yml up -d
# Postgres su localhost:5432 (db 'app', user/pass postgres/postgres)
# Adminer opzionale su http://localhost:8081
```

## 3. Configura l'ambiente

Il file `configurations/local/.env.local` è già pronto:

```env
CLOUD_PROVIDER=local
DATABASE_URL=postgresql+asyncpg://postgres:postgres@localhost:5432/app
LOCAL_JWT_SECRET=dev-only-change-me-0123456789abcdef
```

> ⚠️ Genera un segreto vero con `openssl rand -hex 32`. Non usare quello di default oltre il dev.

Tutti i comandi seguenti usano quel file via `ENV_FILE`.

## 4. Applica le migrazioni

La prima volta genera lo schema iniziale dai modelli, poi applicalo:

```bash
ENV_FILE=configurations/local/.env.local uv run alembic revision --autogenerate -m "initial schema"
ENV_FILE=configurations/local/.env.local uv run alembic upgrade head
```

## 5. Avvia il server

```bash
ENV_FILE=configurations/local/.env.local uv run uvicorn main:app --reload
# API su http://localhost:8000 — docs su /docs
```

Verifica: `curl http://localhost:8000/health` → `{"status":"ok",...}`.

## 6. Autenticazione in locale

`LocalProvider` verifica JWT HS256 firmati con `LOCAL_JWT_SECRET`. Genera un token di test:

```bash
ENV_FILE=configurations/local/.env.local \
  uv run python configurations/local/scripts/make_dev_token.py \
  --uid user-1 --email dev@example.com --name "Dev User"
```

Usalo nelle chiamate:

```bash
TOKEN=$(ENV_FILE=configurations/local/.env.local uv run python configurations/local/scripts/make_dev_token.py)
curl -H "Authorization: Bearer $TOKEN" http://localhost:8000/api/v1/auth/me
```

## Deploy on-premise

Per un server self-hosted:

1. Costruisci l'immagine con il `Dockerfile` alla radice (`docker build -t backend .`).
2. Fornisci `CLOUD_PROVIDER=local`, `DATABASE_URL` verso il tuo Postgres, e `LOCAL_JWT_SECRET`
   (oppure integra il tuo IdP aggiungendo un provider in `src/core/auth/`).
3. Esegui le migrazioni (`alembic upgrade head`) prima di avviare l'app.

## Quality gate

```bash
uv run ruff check src/ tests/
uv run ruff format --check src/ tests/
uv run mypy src/
uv run pytest
```
