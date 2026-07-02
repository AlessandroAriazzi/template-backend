# Gestione dipendenze — uv + pyproject.toml

Questo progetto usa **[uv](https://docs.astral.sh/uv/)** come gestore di pacchetti e
ambienti Python, con `pyproject.toml` (sorgente delle dipendenze) e `uv.lock`
(versioni esatte, riproducibili).

---

## 1. Perché uv

- **Lock riproducibile**: `uv.lock` blocca versioni esatte + hash di ogni pacchetto
  (dirette e transitive). Stesse versioni in locale, CI e produzione.
- **Veloce**: risoluzione e install ~10-100× più veloci di pip.
- **Gestisce anche l'interprete**: scarica il Python giusto se manca.
- **Lock universale**: un solo `uv.lock` valido per tutte le piattaforme/versioni
  compatibili con `requires-python` (qui `>=3.12`).

### Installazione (una tantum)

```bash
curl -LsSf https://astral.sh/uv/install.sh | sh
# verifica
uv --version
```

---

## 2. Struttura di `pyproject.toml`

```toml
[build-system]
requires = ["setuptools>=71"]
build-backend = "setuptools.build_meta"   # backend standard

[project]
name = "be-gcp-fastapi"
version = "0.1.0"
requires-python = ">=3.12"
dependencies = [          # dipendenze RUNTIME (finiscono nell'immagine)
    "fastapi>=0.111.0",
    "sqlalchemy[asyncio]>=2.0.0",
    # ...
]

[dependency-groups]       # dipendenze SOLO sviluppo (NON in produzione)
dev = [
    "pytest>=8.0.0",
    "ruff>=0.4.0",
    "mypy>=1.10.0",
    # ...
]

[tool.ruff]               # config tooling (ruff, mypy, pytest)
# ...
```

### `dependencies` vs `[dependency-groups]`

| Sezione | Cosa contiene | Installato in prod? |
|---|---|---|
| `[project].dependencies` | librerie runtime (FastAPI, SQLAlchemy...) | **Sì** |
| `[dependency-groups].dev` | test/lint/type-check (pytest, ruff, mypy) | **No** (`--no-dev`) |

> `[dependency-groups]` è lo standard moderno (PEP 735) gestito nativamente da uv.
> Il gruppo `dev` è installato di default da `uv sync`, ed escluso con `--no-dev`.

---

## 3. `uv.lock` — regole

- **VA committato.** Garantisce build identiche ovunque. È in git, non in `.gitignore`.
- **Non si modifica a mano.** Lo rigenera uv quando cambi `pyproject.toml`.
- `--frozen` = usa esattamente `uv.lock`, **fallisce** se non è sincronizzato con
  `pyproject.toml`. Usato in CI/Docker per evitare drift silenziosi.

---

## 4. Comandi quotidiani

```bash
# Installa tutto (runtime + dev) nel venv .venv, da uv.lock
uv sync

# Solo runtime (come in produzione)
uv sync --no-dev

# Esatto da lock, fallisce se lock disallineato (CI/Docker)
uv sync --frozen

# Esegui un comando dentro il venv (no activate necessario)
uv run pytest -v
uv run ruff check .
uv run alembic upgrade head
```

### Aggiungere / rimuovere / aggiornare dipendenze

```bash
# Aggiungi una dipendenza runtime (aggiorna pyproject.toml + uv.lock)
uv add httpx

# Aggiungi una dipendenza di sviluppo (gruppo dev)
uv add --dev pytest-mock

# Rimuovi
uv remove httpx

# Aggiorna una sola dipendenza al massimo compatibile
uv lock --upgrade-package fastapi

# Aggiorna tutte
uv lock --upgrade

# Verifica che uv.lock sia in sync con pyproject (no modifiche)
uv lock --check
```

> Dopo `uv add/remove/lock`, committa **sia** `pyproject.toml` **sia** `uv.lock`.

---

## 5. Integrazione Docker

`Dockerfile` (multi-stage) copia il binario `uv` pinnato e installa da lock:

```dockerfile
COPY --from=ghcr.io/astral-sh/uv:0.11.23 /uv /uvx /bin/

# 1) layer dipendenze (cache se pyproject/uv.lock invariati)
COPY pyproject.toml uv.lock ./
RUN uv sync --frozen --no-dev --no-install-project

# 2) installa il progetto
COPY . .
RUN uv sync --frozen --no-dev
```

- `--no-dev`: l'immagine prod NON contiene pytest/ruff/mypy.
- `--no-install-project` al primo step → layer deps separato dal codice → build cache
  efficace (cambi al codice non reinstallano le deps).
- Il venv finisce in `/app/.venv`; il runner lo mette in `PATH`.

---

## 6. Integrazione CI (Bitbucket Pipelines)

```yaml
- step: &run-tests
    name: Lint, Typecheck & Tests
    caches:
      - uv
    script:
      - pip install --quiet uv
      - uv sync --frozen        # installa anche il gruppo dev
      - uv run ruff check src/ tests/
      - uv run ruff format --check src/ tests/
      - uv run mypy src/
      - uv run pytest -v --tb=short
```

---

## 7. Troubleshooting

| Sintomo | Causa | Fix |
|---|---|---|
| `uv sync --frozen` fallisce: "lockfile out of date" | `pyproject.toml` cambiato senza rigenerare lock | `uv lock`, poi committa `uv.lock` |
| Manca pytest/ruff in CI | sync con `--no-dev` | togliere `--no-dev` (CI deve avere il gruppo dev) |
| Build Docker installa pacchetti ad ogni cambio codice | `COPY . .` prima del sync deps | copiare prima `pyproject.toml`+`uv.lock` (vedi §5) |
| `ModuleNotFoundError: setuptools.backends` | `build-backend` errato | usare `setuptools.build_meta` |

---

## 8. `.venv` e file generati

- `.venv/` è creato da `uv sync` ed è **gitignorato** (artefatto locale).
- `*.egg-info/`, `.pytest_cache/`, `.ruff_cache/`, `.mypy_cache/` → gitignorati.
- `uv.lock` → **tracciato** (committato).
