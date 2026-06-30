# ==============================================
# MULTI-STAGE BUILD — python:3.12-slim
# Stage 1 (builder): installa dipendenze
# Stage 2 (runner):  copia solo il necessario
# ==============================================

FROM python:3.12-slim AS builder

# Binario uv pinnato (riproducibile)
COPY --from=ghcr.io/astral-sh/uv:0.11.23 /uv /uvx /bin/

WORKDIR /app

# Bytecode compilato + copia file (no symlink fuori dal layer)
ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy

# 1) Layer dipendenze (cache-friendly): cambia solo se pyproject/uv.lock cambiano.
#    --frozen: usa esattamente uv.lock, fallisce se non sincronizzato.
#    --no-dev: esclude il gruppo dev (pytest, ruff, mypy...).
COPY pyproject.toml uv.lock ./
RUN uv sync --frozen --no-dev --no-install-project

# 2) Installa il progetto
COPY . .
RUN uv sync --frozen --no-dev

# --- Runner ---
FROM python:3.12-slim AS runner

WORKDIR /app

# Dipendenze runtime minime (libpq non necessaria — usiamo asyncpg/pg8000)
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl \
    && rm -rf /var/lib/apt/lists/*

# Copia il venv + codice già pronti dal builder
COPY --from=builder /app /app

# Eseguibili del venv in PATH (gunicorn, uvicorn...)
ENV PATH="/app/.venv/bin:$PATH"

# Cloud Run inietta PORT — default 8080
ENV PORT=8080

EXPOSE 8080

# 1 worker Uvicorn per container — Cloud Run scala orizzontalmente
CMD exec gunicorn main:app \
    -w 1 \
    -k uvicorn.workers.UvicornWorker \
    --bind "0.0.0.0:${PORT}" \
    --timeout 0 \
    --access-logfile -