# 🐍 Backend Template — Stack Tecnologico & Struttura Repository

> Documento di riferimento per i developer del team. Descrive tecnologie, scopo e struttura
> della repository Python/FastAPI con architettura a **domini verticali**. Tutti gli esempi
> usano le feature reali del template: `items` (feature di riferimento completa) e `auth`.

---

## ☁️ Backend multi-cloud (svincolato dal provider)

Il backend è **cloud-agnostic**: il codice di dominio (`core`, `shared`, `features`) non
dipende da alcun provider. Una sola env var, **`CLOUD_PROVIDER`** (`gcp` | `aws` | `azure` |
`local`), seleziona a runtime due sole strategie:

| Concern | `local` / on-prem | `gcp` | `aws` | `azure` |
|---|---|---|---|---|
| **Auth** (`src/core/auth/`) | JWT HS256 dev | Firebase | Cognito | Entra External ID |
| **DB** (`src/config/database.py`) | `DATABASE_URL` | Cloud SQL Connector | RDS (`DATABASE_URL`) | Postgres Flexible (`DATABASE_URL`) |
| **IaC** | docker-compose | Terraform | Terraform | Terraform |
| **Compute** | Uvicorn/Docker | Cloud Run | ECS Fargate + ALB | Container Apps |

Tutti i provider auth normalizzano i claims in `{uid, email, name, email_verified}`, quindi
`src/features/auth/` è identico ovunque. Un fork può girare **puramente locale/on-prem** senza
alcun cloud.

- Setup per provider: `documentation/{local,gcp,aws,azure}/`.
- Indice e scelta del provider: `documentation/README.md`.
- Aggiungere una feature: skill `/add-feature`.

Le sezioni seguenti descrivono l'architettura comune; i riferimenti a Firebase/Cloud SQL
valgono per il provider **GCP** e hanno l'equivalente negli altri provider (vedi tabella).

---

## 📋 Indice

1. [Stack Tecnologico](#-stack-tecnologico)
2. [Architettura a Layer](#-architettura-a-layer)
3. [Struttura della Repository](#-struttura-della-repository)
4. [Descrizione delle Cartelle](#-descrizione-delle-cartelle)
5. [Flusso di una Request](#-flusso-di-una-request)
6. [Regole e Convenzioni](#-regole-e-convenzioni)

---

## 🛠️ Stack Tecnologico

### Core

#### Python 3.12+
**Linguaggio principale del backend.**

Tutto il codice è tipizzato staticamente — i type hint sono obbligatori. Mypy gira in
modalità **strict** (`pyproject.toml`), con il plugin `pydantic.mypy` per la validazione dei
modelli. Si sfrutta la sintassi moderna: union con `X | None`, generics PEP 695
(`class PaginatedResponse[T]`).

---

#### FastAPI 0.111+
**Framework web asincrono ad alte performance.**

Costruito su **Starlette** (ASGI) e **Pydantic** (validazione). Genera Swagger UI (`/docs`) e
ReDoc (`/redoc`) automaticamente — disabilitati in produzione (`docs_url=None`).

**Tutti gli endpoint usano `async def`.** SQLAlchemy è configurato async: ogni endpoint che
tocca il DB deve essere `async` e fare `await` sul service. Un `def` sincrono su una rotta
che tocca il DB bloccherebbe l'event loop.

```python
# ✅ Corretto — async endpoint con await
@router.get("/{item_id}", response_model=ItemResponse)
async def get_item(item_id: int, service: ItemService = Depends(get_item_service)):
    return await service.get_item(item_id, current_user["uid"])
```

---

#### Uvicorn / Gunicorn
**ASGI server per eseguire FastAPI.**

In sviluppo: `uvicorn main:app --reload`. In produzione su Cloud Run l'avvio è via Gunicorn
con **1 worker Uvicorn per container** — Cloud Run scala orizzontalmente aggiungendo istanze,
non verticalmente. Questo rende comportamento e monitoring più prevedibili.

```bash
# Sviluppo
uvicorn main:app --reload --port 8000

# Produzione (Dockerfile)
gunicorn main:app -w 1 -k uvicorn.workers.UvicornWorker --bind "0.0.0.0:${PORT}" --timeout 0
```

---

### Database & ORM

#### PostgreSQL (Cloud SQL)
**Database relazionale principale.**

PostgreSQL su Google Cloud SQL. Scelto per solidità transazionale, supporto JSON nativo e
piena compatibilità con SQLAlchemy. In sviluppo si usa Cloud SQL dev via Connector; è
possibile — opzionale — puntare a un PostgreSQL locale con `LOCAL_DB_URL` per lavoro offline.

---

#### SQLAlchemy 2.0 (async) + Cloud SQL Connector
**ORM per l'accesso al database.**

SQLAlchemy 2.0 in **modalità asincrona**. La connessione non usa una stringa con password in
chiaro ma il **Cloud SQL Python Connector** — la libreria Google che gestisce autenticazione
e tunnel sicuro. In produzione si usa **IAM Database Authentication** (nessuna password: il
token IAM è gestito dal Connector).

```
Locale (default) → Cloud SQL Connector (service account JSON o gcloud ADC) → Cloud SQL Dev
Locale (opz.)    → Connessione diretta (LOCAL_DB_URL)                       → PostgreSQL locale
Cloud Run Prod   → Cloud SQL Connector + IAM Auth (ADC automatico)          → Cloud SQL Prod
```

```python
# src/config/database.py
def _build_engine() -> AsyncEngine:
    if settings.LOCAL_DB_URL:
        # Modalità opzionale: PostgreSQL locale
        return create_async_engine(
            settings.LOCAL_DB_URL, pool_size=5, max_overflow=2, pool_pre_ping=True
        )

    connector = Connector()

    async def getconn() -> asyncpg.Connection:
        ip_type = IPTypes.PRIVATE if settings.is_production() else IPTypes.PUBLIC
        if settings.is_production() and not settings.DB_PASS:
            # IAM DB Auth: nessuna password, token gestito dal Connector.
            return await connector.connect_async(
                settings.INSTANCE_CONNECTION_NAME, "asyncpg",
                user=settings.DB_USER, db=settings.DB_NAME,
                ip_type=ip_type, enable_iam_auth=True,
            )
        # Dev oppure prod con password (es. migration job con db_owner).
        return await connector.connect_async(
            settings.INSTANCE_CONNECTION_NAME, "asyncpg",
            user=settings.DB_USER, password=settings.DB_PASS,
            db=settings.DB_NAME, ip_type=ip_type,
        )

    return create_async_engine(
        "postgresql+asyncpg://", async_creator=getconn,
        pool_size=5, max_overflow=2, pool_timeout=30,
        pool_recycle=1800, pool_pre_ping=True,
    )


async def get_db() -> AsyncGenerator[AsyncSession, None]:
    async with AsyncSessionLocal() as session:
        yield session
```

I modelli SQLAlchemy vivono nei `models.py` di ogni feature. Non si usano mai direttamente
nei service o router — passano sempre dal repository.

---

#### Alembic
**Versioning e migrazione dello schema database.**

Alembic genera i file di migrazione confrontando i modelli con lo stato del DB, e li applica
in modo incrementale e versionato.

> ⚠️ Alembic usa una connessione **sincrona**. `migrations/env.py` replica la logica
> condizionale di `database.py`: con `LOCAL_DB_URL` usa `psycopg2`, altrimenti il Cloud SQL
> Connector sincrono con `pg8000`. Le migrazioni girano come script standalone, fuori dal
> contesto async dell'app.

**Tre accorgimenti attivi nel template** (`migrations/env.py`, `src/shared/models/base.py`):

- **Naming convention** su `Base.metadata` (`MetaData(naming_convention=...)`): nomi
  deterministici per indici/vincoli (`ix_`, `uq_`, `fk_`, `ck_`, `pk_`) → autogenerate
  coerente e downgrade affidabili anche per constraint non nominati.
- **Auto-discovery dei modelli**: `env.py` importa automaticamente ogni
  `src/features/*/models.py`. Aggiungere una feature con un `models.py` è sufficiente —
  nessun import manuale da mantenere.
- **`compare_type` + `compare_server_default`**: l'autogenerate rileva anche cambi di tipo
  colonna e di default server-side.

```bash
alembic revision --autogenerate -m "create items table"   # genera dai modelli
alembic upgrade head                                       # applica le pending
alembic downgrade -1                                       # rollback ultima
```

> Il template **non contiene una migrazione baseline** (`migrations/versions/` è vuota): il
> primo `alembic revision --autogenerate` nel progetto derivato genera lo schema iniziale.
> Non usare `Base.metadata.create_all()` in produzione — solo per test.

---

### Autenticazione

#### Firebase Authentication
**Gestione identità e autenticazione utenti.**

Il backend non gestisce password: riceve il **JWT Firebase** dall'header
`Authorization: Bearer <token>` e lo verifica con l'SDK Admin (`check_revoked=True`).

```python
# src/core/security.py
def verify_firebase_token(token: str) -> dict[str, Any]:
    try:
        decoded: dict[str, Any] = auth.verify_id_token(token, check_revoked=True)
        return decoded
    except (InvalidIdTokenError, ExpiredIdTokenError, RevokedIdTokenError) as e:
        logger.warning("auth.token.invalid", error=str(e))
        raise UnauthorizedError("Token non valido o scaduto", code="AUTH_TOKEN_INVALID") from e
```

La dependency `get_current_user` (in `src/core/dependencies.py`) estrae e verifica il token,
restituendo le claims. Su Cloud Run le credenziali dell'SDK sono ADC automatiche; in locale
si punta al JSON del service account Firebase dev via `FIREBASE_CREDENTIALS_JSON`.

---

### Validazione & Serializzazione

#### Pydantic 2.x
**Validazione e serializzazione con type safety.**

Pydantic 2 (core in Rust) è usato per schemi di input/output e per le impostazioni
(`BaseSettings`). La config del modello si definisce con `model_config = ConfigDict(...)`.

```python
# src/features/items/schemas.py
class ItemCreate(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    description: str | None = None


class ItemResponse(BaseModel):
    id: int
    title: str
    description: str | None
    owner_uid: str
    created_at: datetime
    updated_at: datetime

    model_config = ConfigDict(from_attributes=True)  # crea da oggetto ORM
```

**Paginazione condivisa** — `src/shared/schemas/pagination.py` definisce lo schema generico
usato da tutti gli endpoint lista (sintassi generics PEP 695):

```python
class PaginatedResponse[T](BaseModel):
    items: list[T]
    total: int
    page: int
    page_size: int
    pages: int
```

---

#### Pydantic Settings
**Configurazione e variabili d'ambiente tipizzate.**

`pydantic-settings` legge il file `.env.development` (locale) o le variabili iniettate da
Secret Manager (Cloud Run). Se una variabile obbligatoria manca, l'app non parte. Il file è
scelto da `ENV_FILE`. In Pydantic 2 la config si dichiara con `SettingsConfigDict`.

```python
# src/config/settings.py
from typing import Literal
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    # Google Cloud
    PROJECT_ID: str
    INSTANCE_CONNECTION_NAME: str          # es. my-project:europe-west1:sqldb-my-app-dev

    # Database — credenziali separate, mai una stringa con password
    DB_USER: str
    DB_PASS: str | None = None             # assente in prod (IAM DB Auth)
    DB_NAME: str

    # Database locale opzionale — bypassa il Cloud SQL Connector (solo dev offline)
    LOCAL_DB_URL: str | None = None

    # Firebase — path JSON service account (solo locale); su Cloud Run ADC
    FIREBASE_CREDENTIALS_JSON: str | None = None

    # App
    ENVIRONMENT: Literal["development", "production"] = "development"
    ALLOWED_ORIGINS: list[str] = ["http://localhost:5173", "http://localhost:3000"]

    model_config = SettingsConfigDict(
        env_file=os.getenv("ENV_FILE", ".env.development"),
        case_sensitive=True,
    )

    def is_production(self) -> bool:
        return self.ENVIRONMENT.lower() == "production"


@lru_cache
def get_settings() -> Settings:
    return Settings()


settings = get_settings()
```

---

### Infrastruttura & Deploy

#### Docker
Il `Dockerfile` è un **multi-stage build** basato su `python:3.12-slim` che usa `uv` per
installare le dipendenze da `uv.lock`. In sviluppo Docker non serve — il backend gira con
`uvicorn main:app --reload` e raggiunge Cloud SQL via Connector (autenticato con
`gcloud auth application-default login`).

#### Google Cloud Run
Hosting serverless: scala da zero a N istanze in base al traffico. Le variabili sensibili
sono gestite da **Google Secret Manager** e iniettate al runtime — mai nel `Dockerfile` o nel
repository.

#### Terraform
Tutto il provisioning GCP (VPC, Cloud SQL, Service Account, Artifact Registry, Secret Manager)
è **Infrastructure as Code** in un modulo riusabile (`configurations/<provider>/terraform/modules/backend-infra/`)
chiamato da due ambienti (`environments/dev/`, `environments/prod/`). Dettagli in
`SETUP_DEV.md` / `SETUP_PROD.md` / `OPERAZIONI_GCP.md`.

---

### Qualità del Codice

#### Ruff — linter + formatter
Un unico tool (Rust) per linting, formatting e ordinamento import. Configurato in
`pyproject.toml`:

```toml
[tool.ruff]
line-length = 100

[tool.ruff.lint]
select = ["E", "F", "I", "UP", "B", "SIM", "ASYNC", "PERF", "RUF", "PT"]
# B008: Depends()/Query() nei default degli argomenti è idiomatico FastAPI
ignore = ["E501", "B008"]
```

`ASYNC` è incluso perché la codebase è interamente async (rileva antipattern async).

#### Mypy — type checker statico
Modalità **strict** con plugin Pydantic:

```toml
[tool.mypy]
python_version = "3.12"
strict = true
ignore_missing_imports = true
plugins = ["pydantic.mypy"]
```

---

### Testing

#### pytest + pytest-asyncio
`asyncio_mode = "auto"` in `pyproject.toml` — i test `async` non richiedono decoratori
espliciti. Strategia a due livelli:

**Test unitari** — repository mockato con `AsyncMock`, nessun DB. Testano la business logic
del service in isolamento. Veloci, girano ovunque senza dipendenze.

```python
# tests/features/items/test_service.py
async def test_get_item_not_found():
    mock_repo = AsyncMock()
    mock_repo.get_by_id.return_value = None
    service = ItemService(repo=mock_repo)
    with pytest.raises(NotFoundError):
        await service.get_item(99, "uid-123")
```

**Test di integrazione** — usano la fixture `client` che monta l'app con `httpx.AsyncClient`
e un DB **Cloud SQL dev reale** (transazione con rollback per test). Testano query reali e
contratto HTTP.

```python
# tests/conftest.py (estratto)
@pytest.fixture
async def client(db):
    app.dependency_overrides[get_db] = lambda: db
    app.dependency_overrides[get_current_user] = lambda: MOCK_USER
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        yield ac
    app.dependency_overrides.clear()
```

> Gli integration test richiedono connettività a Cloud SQL dev (credenziali locali o service
> account nella pipeline). `conftest.py` espone anche fixture `mock_db`/`client_ci` basate su
> `MagicMock(spec=AsyncSession)` per test che non devono toccare il DB.

---

### Logging & Observability

#### Logging strutturato (JSON) — structlog
Su Cloud Run i log vanno emessi come **JSON su stdout** per l'indicizzazione di Cloud Logging.
In sviluppo si usa un renderer console leggibile.

```python
# src/app.py (estratto)
if settings.is_production():
    processors = [*shared_processors, structlog.processors.JSONRenderer()]
else:
    processors = [*shared_processors, structlog.dev.ConsoleRenderer()]
```

#### Request ID — middleware pure-ASGI
Ogni request riceve un `request_id` univoco iniettato nel contesto structlog (tutti i log
della request lo includono) e restituito nell'header `X-Request-ID`. Il middleware è scritto
come **pure-ASGI** (non `BaseHTTPMiddleware`) per evitare overhead e problemi con
streaming/background task, e logga anche il path d'errore.

```python
# src/core/middleware.py
class RequestLoggingMiddleware:
    def __init__(self, app: ASGIApp) -> None:
        self.app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        request_id = str(uuid.uuid4())
        structlog.contextvars.clear_contextvars()
        structlog.contextvars.bind_contextvars(
            request_id=request_id, method=scope["method"], path=scope["path"]
        )
        start = time.perf_counter()
        status_code = 500

        async def send_wrapper(message: Message) -> None:
            nonlocal status_code
            if message["type"] == "http.response.start":
                status_code = message["status"]
                message.setdefault("headers", []).append(
                    (b"x-request-id", request_id.encode())
                )
            await send(message)

        try:
            await self.app(scope, receive, send_wrapper)
        except Exception:
            logger.exception("request_failed", duration_ms=_ms(start))
            raise
        else:
            logger.info("request_completed", status_code=status_code, duration_ms=_ms(start))
```

**Convenzione nomi eventi:** `{entità}.{azione}.{esito}` — es. `item.create.ok`,
`auth.token.invalid`. **Non loggare mai:** password, token, dati personali completi, payload
interi.

---

## 🏛️ Architettura a Layer

Ogni feature separa 4 layer. La dipendenza va sempre verso il basso — nessun layer importa da
uno superiore.

```
┌─────────────────────────────────────────┐
│           Router (router.py)            │  HTTP: request/response, status, schemi Pydantic
├─────────────────────────────────────────┤
│           Service (service.py)          │  Business logic, regole di dominio, eccezioni
├─────────────────────────────────────────┤
│        Repository (repository.py)       │  Data Access Layer — query SQLAlchemy async
├─────────────────────────────────────────┤
│           Model (models.py)             │  Struttura dati persistente (ORM)
├─────────────────────────────────────────┤
│         Database (PostgreSQL)           │
└─────────────────────────────────────────┘
```

**Regola fondamentale:** il Router non parla mai col Repository. Il Service non sa nulla di
HTTP. Il Repository non conosce la business logic.

---

## 📁 Struttura della Repository

```
template-backend/
│
├── main.py                     # Entry point — espone l'app a Gunicorn/Uvicorn
├── pyproject.toml              # Dipendenze + config tool (ruff, mypy, pytest)
├── uv.lock                     # Lock versioni esatte (committato)
├── Dockerfile                  # Multi-stage build (uv) per Cloud Run
├── alembic.ini                 # Configurazione Alembic
├── bitbucket-pipelines.yml     # CI/CD
├── .env.example                # Template variabili d'ambiente
│
├── src/
│   ├── app.py                  # Factory create_app() + lifespan + middleware + handlers
│   ├── config/                 # settings, database (engine async), firebase
│   ├── core/                   # Infrastruttura HTTP: security, dependencies, exceptions,
│   │                           #   exception_handlers, middleware
│   ├── shared/                 # Dominio condiviso
│   │   ├── models/base.py      # Base declarativa (naming convention), TimestampMixin, SoftDeleteMixin
│   │   ├── schemas/pagination.py   # PaginatedResponse[T]
│   │   └── utils/formatters.py
│   ├── features/               # Domini verticali
│   │   ├── auth/               # models assente; schemas, service, router, dependencies
│   │   └── items/              # feature di riferimento completa (6 file)
│   └── api/router.py           # Router aggregatore /api/v1
│
├── migrations/                 # Alembic — env.py (auto-discovery) + versions/
├── tests/                      # pytest — features/ + core/
├── scripts/                    # check_db.py, seed_data.py
└── configurations/             # deploy_dev.sh, init_secrets.sh, terraform/
```

---

## 📂 Descrizione delle Cartelle

### `src/app.py`
Factory `create_app()` + **lifespan** context manager (pattern raccomandato, sostituisce
`@app.on_event`). Registra CORS, il middleware di logging, i tre exception handler e il router.

```python
@asynccontextmanager
async def lifespan(app: FastAPI) -> AsyncGenerator[None, None]:
    _configure_logging()
    initialize_firebase()
    async with engine.connect() as conn:      # verifica DB all'avvio
        await conn.execute(text("SELECT 1"))
    yield
    await engine.dispose()


def create_app() -> FastAPI:
    app = FastAPI(
        title="Backend API", version="1.0.0",
        docs_url="/docs" if not settings.is_production() else None,
        lifespan=lifespan,
    )
    app.add_middleware(CORSMiddleware, allow_origins=settings.ALLOWED_ORIGINS, ...)
    app.add_middleware(RequestLoggingMiddleware)

    app.add_exception_handler(AppError, app_error_handler)
    app.add_exception_handler(RequestValidationError, validation_error_handler)
    app.add_exception_handler(Exception, unhandled_error_handler)

    app.include_router(api_router)

    @app.get("/health")
    async def health() -> dict[str, str]:
        return {"status": "ok", "environment": settings.ENVIRONMENT}

    return app
```

### `src/config/`
Configurazione globale. Nessun altro modulo legge `os.environ` direttamente.
- **`settings.py`** — `BaseSettings` tipizzato, singleton via `get_settings()`.
- **`database.py`** — engine async (Cloud SQL Connector o `LOCAL_DB_URL`), `get_db()`.
- **`firebase.py`** — init Firebase Admin (JSON locale o ADC su Cloud Run).

### `src/core/`
Infrastruttura **HTTP** trasversale — nessun concetto di business. Esisterebbe identica in
qualsiasi progetto FastAPI.

```
core/
├── dependencies.py        # get_current_user() — DI auth globale
├── security.py            # verifica token Firebase, estrazione claims
├── exceptions.py          # gerarchia AppError (NotFoundError, ForbiddenError, ...)
├── exception_handlers.py  # AppError → status; envelope errori unificato
└── middleware.py          # logging strutturato pure-ASGI + request ID
```

**Envelope errori unificato** — tutte le risposte d'errore hanno la stessa forma
`{"error", "message", ["details"]}`:

```python
# src/core/exception_handlers.py
async def app_error_handler(request, exc: AppError) -> JSONResponse:
    status_map = {NotFoundError: 404, ForbiddenError: 403, ConflictError: 409,
                  ValidationError: 422, UnauthorizedError: 401}
    return JSONResponse(status_map.get(type(exc), 500),
                        content={"error": exc.code, "message": exc.message})

async def validation_error_handler(request, exc: RequestValidationError) -> JSONResponse:
    # Rimappa il 422 Pydantic nello stesso envelope degli AppError
    return JSONResponse(422, content={"error": "VALIDATION_ERROR",
                                      "message": "Richiesta non valida",
                                      "details": exc.errors()})

async def unhandled_error_handler(request, exc: Exception) -> JSONResponse:
    logger.exception("unhandled_exception")   # nessun leak di dettagli
    return JSONResponse(500, content={"error": "INTERNAL_ERROR",
                                      "message": "Errore interno del server"})
```

### `src/shared/`
Dominio **condiviso** tra feature (a differenza di `core/`, dipende dal dominio applicativo).

**`shared/models/base.py`** — `Base` declarativa con **naming convention** su `MetaData`, più i
mixin riutilizzabili `TimestampMixin` (`created_at`/`updated_at`) e `SoftDeleteMixin`
(`deleted_at`).

```python
class TimestampMixin:
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), nullable=False)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), onupdate=func.now(), nullable=False)


class SoftDeleteMixin:
    deleted_at: Mapped[datetime | None] = mapped_column(
        DateTime(timezone=True), nullable=True, default=None)
```

**`shared/schemas/pagination.py`** — `PaginatedResponse[T]`, usato da ogni endpoint lista.

#### Criterio `core/` vs `shared/`

| Domanda | `core/` | `shared/` |
|---|---|---|
| Riguarda il funzionamento HTTP dell'app? | ✅ | ❌ |
| Esisterebbe identico in qualsiasi progetto FastAPI? | ✅ | ❌ |
| Contiene concetti del dominio applicativo? | ❌ | ✅ |

`get_current_user()` → `core/`. `PaginatedResponse`, `TimestampMixin` → `shared/`.

### `src/features/`
Cuore dell'architettura. Ogni feature è un dominio autocontenuto. Può importare da `core/`,
`shared/`, `config/`, ma **non** schemi o service di un'altra feature.

`items/` è la feature di riferimento con i 6 file del pattern:

**`models.py`** — tabella ORM (SQLAlchemy 2.0 `Mapped`/`mapped_column`), mixin, indice composto.

```python
class Item(Base, TimestampMixin, SoftDeleteMixin):
    __tablename__ = "items"

    id: Mapped[int] = mapped_column(primary_key=True)
    title: Mapped[str] = mapped_column(String(255), nullable=False)
    description: Mapped[str | None] = mapped_column(Text, nullable=True)
    owner_uid: Mapped[str] = mapped_column(String(128), nullable=False, index=True)


# Ottimizza la query di list: filtro per owner + ordinamento per created_at desc.
Index("ix_items_owner_created", Item.owner_uid, Item.created_at.desc())
```

**`repository.py`** — unico layer che tocca il DB. Implementa **paginazione** e **soft delete**
(le query escludono i record con `deleted_at` valorizzato).

```python
class ItemRepository:
    def _active(self) -> Select[tuple[Item]]:
        return select(Item).where(Item.deleted_at.is_(None))   # esclude soft-deleted

    async def list_by_owner(self, owner_uid: str, page: int, page_size: int
                            ) -> tuple[list[Item], int]:
        base = self._active().where(Item.owner_uid == owner_uid)
        total = await self.db.scalar(select(func.count()).select_from(base.subquery()))
        result = await self.db.execute(
            base.order_by(Item.created_at.desc())
                .limit(page_size).offset((page - 1) * page_size)
        )
        return list(result.scalars().all()), total or 0

    async def delete(self, item: Item) -> None:
        item.deleted_at = func.now()      # soft delete
        await self.db.commit()
```

**`service.py`** — business logic (ownership check, composizione envelope paginato). Nessun
concetto HTTP.

```python
class ItemService:
    async def get_item(self, item_id: int, uid: str) -> ItemResponse:
        item = await self.repo.get_by_id(item_id)
        if not item:
            raise NotFoundError(f"Item {item_id} non trovato", code="ITEM_NOT_FOUND")
        if item.owner_uid != uid:
            raise ForbiddenError("Accesso negato", code="ITEM_FORBIDDEN")
        return ItemResponse.model_validate(item)

    async def list_items(self, uid: str, page: int, page_size: int
                         ) -> PaginatedResponse[ItemResponse]:
        items, total = await self.repo.list_by_owner(uid, page, page_size)
        return PaginatedResponse(
            items=[ItemResponse.model_validate(i) for i in items],
            total=total, page=page, page_size=page_size,
            pages=math.ceil(total / page_size) if page_size else 0,
        )
```

**`router.py`** — solo layer HTTP. Endpoint `async`, `Depends` per auth e service.

```python
@router.get("/", response_model=PaginatedResponse[ItemResponse])
async def list_items(
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    current_user: dict[str, Any] = Depends(get_current_user),
    service: ItemService = Depends(get_item_service),
) -> PaginatedResponse[ItemResponse]:
    return await service.list_items(current_user["uid"], page, page_size)
```

**`dependencies.py`** — factory del service (rende l'intera catena mockabile nei test).

```python
def get_item_service(db: AsyncSession = Depends(get_db)) -> ItemService:
    return ItemService(ItemRepository(db))
```

> La feature `auth` segue lo stesso pattern di DI (`get_auth_service` in
> `auth/dependencies.py`), ma non ha `models.py`/`repository.py`: legge solo le claims del
> token Firebase, non persiste nulla.

### `src/api/router.py`
Router aggregatore — imposta il prefisso `/api/v1` e include ogni feature router. Aggiungere
una feature = una riga.

```python
api_router = APIRouter(prefix="/api/v1")
api_router.include_router(auth_router)
api_router.include_router(items_router)
```

### `migrations/`
File Alembic committati (storia versionata dello schema). `env.py` fa auto-discovery dei
modelli e usa `compare_type`. Non modificare mai una migrazione già applicata in produzione —
crearne sempre una nuova.

### `tests/`
Struttura speculare a `src/features/`. `conftest.py` espone le fixture (`client` con DB reale,
`mock_db`/`client_ci` senza DB, utente mock).

---

## 🔄 Flusso di una Request

Esempio: `GET /api/v1/items/42`

```
Client
  │ Authorization: Bearer <firebase-jwt>
  ▼
RequestLoggingMiddleware (request_id, structlog, X-Request-ID)
  ▼
src/api/router.py  →  include_router(items_router)
  ▼
features/items/router.py  →  get_item(item_id=42)
  │  Depends(get_current_user)  → verifica token Firebase → claims
  │  Depends(get_item_service)  → inietta ItemService(ItemRepository(db))
  ▼
features/items/service.py  →  get_item(42, uid)
  │  NotFoundError se assente / ForbiddenError se owner_uid ≠ uid
  ▼
features/items/repository.py  →  get_by_id(42)   (esclude soft-deleted)
  ▼
PostgreSQL  →  SELECT ... FROM items WHERE id=42 AND deleted_at IS NULL
  ▼  (risale i layer, serializzato in ItemResponse)
Client  ←  HTTP 200 { "id": 42, "title": "...", ... }
```

Se il service lancia un `AppError`, l'exception handler globale risponde con lo status e
l'envelope corretti — il router non gestisce mai l'eccezione.

---

## 📏 Regole e Convenzioni

### Regola delle dipendenze (Import Rule)

```
router.py → service.py → repository.py → models.py
     ↓            ↓             ↓
   core/       shared/       shared/models/
   shared/     config/
```

- Il **router** importa service, schemas della feature, dependencies, `core/`, `shared/schemas/`.
- Il **service** importa repository, models, schemas della feature, `core/exceptions`, `shared/`.
- Il **repository** importa models della feature, `config/database`, `shared/models/`.
- **Nessuna feature** importa `schemas.py` o `service.py` di un'altra feature. Le FK a livello
  DB tra tabelle di feature diverse sono permesse (sono vincoli, non dipendenze tra moduli);
  la composizione cross-feature avviene nel service layer, non con `relationship()` a lazy load.

### Naming Conventions

| Tipo | Convention | Esempio |
|---|---|---|
| File Python | snake_case | `item_service.py` |
| Classi | PascalCase | `ItemService`, `ItemRepository` |
| Funzioni / metodi | snake_case | `get_item`, `list_items` |
| Schemi Pydantic | `<Entità><Azione>` | `ItemCreate`, `ItemResponse` |
| Eccezioni custom | PascalCase + `Error` | `NotFoundError`, `ConflictError` |
| Tabelle DB | snake_case plurale | `items` |
| Variabili d'ambiente | SCREAMING_SNAKE_CASE | `DB_USER`, `INSTANCE_CONNECTION_NAME` |
| Endpoint URL | kebab-case plurale | `/items` |
| Log event | `{entità}.{azione}.{esito}` | `item.create.ok`, `auth.token.invalid` |

### Gestione degli errori

I service lanciano eccezioni custom (`core/exceptions.py`), mai `HTTPException`. Il mapping a
status + envelope è centralizzato in `core/exception_handlers.py`.

| Eccezione / caso | HTTP Status | `error` nell'envelope |
|---|---|---|
| `UnauthorizedError` | 401 | codice custom |
| `ForbiddenError` | 403 | codice custom |
| `NotFoundError` | 404 | codice custom |
| `ConflictError` | 409 | codice custom |
| `ValidationError` / `RequestValidationError` | 422 | `VALIDATION_ERROR` (con `details`) |
| `AppError` (base) / eccezione non gestita | 500 | `INTERNAL_ERROR` |

### Variabili d'Ambiente

Tutte definite in `src/config/settings.py`. Mai accedere a `os.environ` fuori da lì. Non
esiste una connection string con password: le credenziali DB sono variabili separate usate dal
Cloud SQL Connector (in prod, IAM Auth senza password).

```bash
# .env.development — committare SOLO .env.example
PROJECT_ID=your-project-id
INSTANCE_CONNECTION_NAME=your-project-id:europe-west1:sqldb-your-app-dev
DB_USER=your_database_app
DB_PASS=your-password-here
DB_NAME=your_database
# LOCAL_DB_URL=postgresql+asyncpg://postgres:postgres@localhost:5432/localdb   # opzionale
FIREBASE_CREDENTIALS_JSON=/path/to/firebase-dev-service-account.json
ENVIRONMENT=development
ALLOWED_ORIGINS=["http://localhost:5173","http://localhost:3000"]
```

Su Cloud Run le stesse variabili sono iniettate da **Secret Manager**. `LOCAL_DB_URL` non va
mai impostata su Cloud Run.

### Quando creare una nuova Feature

Creare una cartella in `src/features/` per ogni nuovo dominio con almeno una tabella e un set
di endpoint dedicati. La struttura dei 6 file (`models`, `schemas`, `repository`, `service`,
`router`, `dependencies`) è sempre la stessa — usa `items/` come riferimento. Se un modello o
uno schema serve a due o più feature, va in `shared/` — ma solo se è infrastruttura pura senza
business logic.
