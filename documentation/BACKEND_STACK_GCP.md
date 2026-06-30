# 🐍 Backend Template — Stack Tecnologico & Struttura Repository

> Documento di riferimento per i developer del team. Descrive le tecnologie adottate, il loro scopo, e la struttura della repository Python/FastAPI con architettura a **domini verticali**.

---

## 📋 Indice

1. [Stack Tecnologico](#-stack-tecnologico)
   - [Core](#core)
   - [Database & ORM](#database--orm)
   - [Autenticazione](#autenticazione)
   - [Validazione & Serializzazione](#validazione--serializzazione)
   - [Infrastruttura & Deploy](#infrastruttura--deploy)
     - Docker, Cloud Run, Terraform, Secret Manager
   - [Task Asincroni](#task-asincroni)
   - [Qualità del Codice](#qualità-del-codice)
   - [Testing](#testing)
   - [Logging & Observability](#logging--observability)
2. [Architettura a Layer](#-architettura-a-layer)
3. [Struttura della Repository](#-struttura-della-repository)
4. [Descrizione delle Cartelle](#-descrizione-delle-cartelle)
   - [src/app.py](#srcapppy)
   - [src/config/](#srcconfig)
   - [src/core/](#srccore)
   - [src/shared/](#srcshared)
   - [src/features/](#srcfeatures)
   - [src/api/](#srcapi)
   - [migrations/](#migrations)
   - [tests/](#tests)
5. [Relazioni Cross-Feature](#-relazioni-cross-feature)
6. [Flusso di una Request](#-flusso-di-una-request)
7. [Regole e Convenzioni](#-regole-e-convenzioni)

---

## 🛠️ Stack Tecnologico

### Core

#### Python 3.12+
**Linguaggio principale del backend.**

Python 3.12 introduce miglioramenti significativi alle performance dell'interprete rispetto alle versioni precedenti, messaggi di errore più chiari, e miglioramenti al sistema di typing. Tutto il codice è tipizzato staticamente — i type hint non sono opzionali ma obbligatori per tutti i moduli.

---

#### FastAPI 0.111+
**Framework web asincrono ad alte performance.**

FastAPI è costruito su **Starlette** (ASGI framework) e **Pydantic** (validazione). Genera automaticamente documentazione interattiva (Swagger UI su `/docs`, ReDoc su `/redoc`) a partire dalle type annotations e dagli schemi Pydantic. Supporta operazioni asincrone native con `async/await`, fondamentale per gestire chiamate I/O intensive (database, servizi esterni) senza bloccare il thread.

**Tutti gli endpoint usano `async def`.** Poiché SQLAlchemy è configurato in modalità asincrona (vedi sezione Database), ogni endpoint che interagisce con il DB deve essere `async` e fare `await` sulle chiamate al service. Non usare `def` sincrono per endpoint che toccano il database — causerebbe il blocco dell'event loop.

```python
# ✅ Corretto — async endpoint con await
@router.get("/{operaio_id}", response_model=OperaioResponse)
async def get_operaio(operaio_id: int, service: OperaioService = Depends(...)):
    return await service.get_operaio(operaio_id)

# ❌ Sbagliato — def sincrono blocca l'event loop
@router.get("/{operaio_id}", response_model=OperaioResponse)
def get_operaio(operaio_id: int, service: OperaioService = Depends(...)):
    return service.get_operaio(operaio_id)
```

Quando usarlo: ogni endpoint HTTP è definito tramite FastAPI. Non usare Flask, Django, o altri framework in parallelo.

---

#### Uvicorn
**ASGI server per eseguire FastAPI.**

Uvicorn è il server che esegue l'applicazione FastAPI. In sviluppo si usa con `--reload` per il ricaricamento automatico al cambio dei file. In produzione su Cloud Run viene avviato da Gunicorn con **1 worker Uvicorn per container** — Cloud Run scala orizzontalmente aggiungendo nuove istanze, non verticalmente con più worker per istanza. Questo rende il comportamento più prevedibile e il monitoring più semplice.

```bash
# Sviluppo
uvicorn main:app --reload --port 8000

# Produzione (nel Dockerfile)
gunicorn main:app -w 1 -k uvicorn.workers.UvicornWorker
```

---

### Database & ORM

#### PostgreSQL (Cloud SQL)
**Database relazionale principale.**

PostgreSQL è il database di produzione ospitato su Google Cloud SQL. Scelto per la solidità transazionale, il supporto nativo a JSON (utile per dati semi-strutturati), e la piena compatibilità con SQLAlchemy. In sviluppo locale si usa un'istanza PostgreSQL via Docker Compose — non SQLite, per evitare divergenze tra ambiente di sviluppo e produzione (tipi nativi, constraint, comportamento delle query).

---

#### SQLAlchemy 2.0 (modalità asincrona) + Cloud SQL Connector
**ORM per l'accesso al database.**

SQLAlchemy 2.0 viene usato in **modalità asincrona**. La connessione a PostgreSQL non avviene tramite una stringa con host e password in chiaro, ma tramite il **Cloud SQL Python Connector** — la libreria ufficiale Google che gestisce autenticazione e tunnel sicuro verso Cloud SQL in entrambi gli ambienti (locale e Cloud Run).

Questo approccio risolve due problemi contemporaneamente: non serve mai scrivere una password in una variabile d'ambiente o in un file di configurazione, e non serve un'istanza PostgreSQL locale — sia in sviluppo che in produzione il backend parla direttamente con Cloud SQL.

```
Locale (default) → Cloud SQL Connector (service account JSON o gcloud ADC) → Cloud SQL Dev
Locale (opz.)    → Connessione diretta                                      → PostgreSQL locale
Cloud Run Prod   → Cloud SQL Connector (ADC automatico)                     → Cloud SQL Prod
```

`database.py` supporta entrambe le modalità locali: se nel `.env.development` è presente `LOCAL_DB_URL`, usa una connessione diretta al PostgreSQL locale; altrimenti usa il Cloud SQL Connector. Su Cloud Run `LOCAL_DB_URL` non è mai impostata, quindi il Connector è sempre usato.

```python
# config/database.py
from google.cloud.sql.connector import Connector, IPTypes
from sqlalchemy.ext.asyncio import create_async_engine, AsyncSession, async_sessionmaker
from typing import AsyncGenerator
import asyncpg

from src.config.settings import settings

def _build_engine():
    if settings.LOCAL_DB_URL:
        # Modalità opzionale: PostgreSQL locale creato dal developer
        return create_async_engine(
            settings.LOCAL_DB_URL,
            pool_size=5,
            max_overflow=2,
            pool_pre_ping=True,
        )

    # Modalità default: Cloud SQL Connector (locale dev o Cloud Run prod)
    connector = Connector()

    async def getconn() -> asyncpg.Connection:
        ip_type = IPTypes.PRIVATE if settings.is_production() else IPTypes.PUBLIC
        return await connector.connect_async(
            settings.INSTANCE_CONNECTION_NAME,
            "asyncpg",
            user=settings.DB_USER,
            password=settings.DB_PASS,
            db=settings.DB_NAME,
            ip_type=ip_type,
        )

    return create_async_engine(
        "postgresql+asyncpg://",
        async_creator=getconn,
        pool_size=5,
        max_overflow=2,
        pool_timeout=30,
        pool_recycle=1800,
        pool_pre_ping=True,
    )

engine = _build_engine()

AsyncSessionLocal = async_sessionmaker(
    engine,
    class_=AsyncSession,
    expire_on_commit=False,
)

async def get_db() -> AsyncGenerator[AsyncSession, None]:
    async with AsyncSessionLocal() as session:
        yield session
```

I modelli SQLAlchemy vivono nei file `models.py` di ogni feature. Non si usano mai direttamente nei service o nei router — passano sempre attraverso il repository.

**Credenziali in locale (modalità default):** il developer deve avere il file JSON del service account del progetto dev e impostare il path in `.env.development`. In alternativa si può usare `gcloud auth application-default login` senza nessun file. Su Cloud Run non serve nessuna configurazione — le ADC sono automatiche.

---

#### Alembic
**Versioning e migrazione dello schema database.**

Alembic è il tool ufficiale per le migrazioni con SQLAlchemy. Genera automaticamente i file di migrazione confrontando lo stato attuale dei modelli con lo stato del database, e li applica in modo incrementale e versionato.

> ⚠️ Alembic usa ancora una connessione **sincrona** per generare e applicare le migrazioni. La configurazione in `migrations/env.py` usa la stessa logica condizionale di `database.py`: se `LOCAL_DB_URL` è impostata usa una connessione diretta con `psycopg2`, altrimenti usa il Cloud SQL Connector sincrono con `pg8000`. Questo è normale e atteso: le migrazioni girano come script standalone, non nel contesto dell'app async.

```bash
# Generare una nuova migrazione dopo aver modificato un modello
alembic revision --autogenerate -m "add colonna telefono a operai"

# Applicare le migrazioni pending
alembic upgrade head

# Rollback all'ultima migrazione
alembic downgrade -1
```

Non usare `Base.metadata.create_all()` in produzione — è accettabile solo per test. Tutto lo schema in produzione passa da Alembic.

---

### Autenticazione

#### Firebase Authentication
**Gestione identità e autenticazione utenti.**

Firebase Auth gestisce la creazione account, login, refresh token e revoca sessioni. Il backend non gestisce password — riceve solo il **JWT token Firebase** dall'header `Authorization: Bearer <token>` e lo verifica tramite l'SDK Admin di Firebase.

Il flusso è:
1. Il client (frontend/mobile) esegue il login su Firebase e ottiene un ID token JWT
2. Il client invia il token in ogni request al backend
3. Il backend verifica la firma del token con l'SDK Admin Firebase
4. Se valido, estrae l'`uid` e le `claims` custom (ruoli) dal token

L'SDK Admin Firebase supporta due modalità di autenticazione, gestite automaticamente in `src/config/firebase.py`:

```python
# config/firebase.py
import firebase_admin
from firebase_admin import credentials
from src.config.settings import settings
import os, json

def initialize_firebase() -> None:
    if firebase_admin._apps:
        return

    # Locale: usa il file JSON del service account del progetto Firebase dev
    # Cloud Run: usa Application Default Credentials (ADC) automatiche
    use_adc = (
        settings.FIREBASE_CREDENTIALS_JSON is None or
        not os.path.exists(settings.FIREBASE_CREDENTIALS_JSON)
    )

    if use_adc:
        firebase_admin.initialize_app()
    else:
        cred = credentials.Certificate(settings.FIREBASE_CREDENTIALS_JSON)
        firebase_admin.initialize_app(cred)
```

In locale il developer punta a un file JSON del service account del **progetto Firebase dev** tramite `FIREBASE_CREDENTIALS_JSON` nel `.env.development`. Su Cloud Run le credenziali sono automatiche tramite ADC — nessun file da gestire.

---

### Validazione & Serializzazione

#### Pydantic 2.x
**Validazione dati e serializzazione con type safety.**

Pydantic 2 (riscritta in Rust) è significativamente più veloce della versione 1.x. Viene usato per:
- Definire gli **schemi di input** (request body, query params) — validazione automatica con errori chiari
- Definire gli **schemi di output** (response) — serializzazione e filtraggio dei campi
- Gestire le **impostazioni** dell'applicazione tramite `BaseSettings`

In Pydantic 2 la configurazione si definisce con `model_config = ConfigDict(...)` invece della classe `Config` interna.

```python
class OperaioResponse(BaseModel):
    id: int
    nome: str
    cognome: str

    # Permette di creare il modello da un oggetto SQLAlchemy (ORM mode)
    model_config = ConfigDict(from_attributes=True)
```

**Schema con relazione nested** — quando una response deve includere dati di un'entità correlata, si definisce uno schema composto. Il service recupera i dati dalle due sorgenti e li compone prima di restituirli:

```python
# features/turni/schemas.py
class CantiereMinimal(BaseModel):
    """Schema minimale importato dalla feature turni — non da cantieri/schemas.py."""
    id: int
    nome: str
    model_config = ConfigDict(from_attributes=True)

class OperaioMinimal(BaseModel):
    id: int
    nome: str
    cognome: str
    model_config = ConfigDict(from_attributes=True)

class TurnoResponse(BaseModel):
    id: int
    data: date
    ore_lavorate: float
    operaio: OperaioMinimal      # nested — popolato dal service
    cantiere: CantiereMinimal    # nested — popolato dal service
    model_config = ConfigDict(from_attributes=True)
```

> Gli schemi `OperaioMinimal` e `CantiereMinimal` sono **locali alla feature `turni`** — non importano da `operai/schemas.py` o `cantieri/schemas.py`. Questo mantiene l'isolamento tra feature anche a livello di schemi di risposta. Vedi la sezione [Relazioni Cross-Feature](#-relazioni-cross-feature) per i dettagli.

---

#### Pydantic Settings
**Gestione configurazione e variabili d'ambiente.**

`pydantic-settings` permette di definire tutte le variabili d'ambiente come un modello Pydantic tipizzato. Legge automaticamente dal file `.env.development` (locale) o dalle variabili iniettate da Secret Manager (Cloud Run). Se una variabile obbligatoria manca, l'app non parte con un errore esplicito.

Il file da caricare è controllato dalla variabile d'ambiente `ENV_FILE` — in sviluppo punta a `.env.development`, su Cloud Run non esiste un file e le variabili sono iniettate direttamente.

```python
# src/config/settings.py
from pydantic_settings import BaseSettings
from functools import lru_cache
from typing import Optional
import os

class Settings(BaseSettings):
    # Google Cloud
    PROJECT_ID: str
    INSTANCE_CONNECTION_NAME: str   # es. my-project:europe-west1:my-db-dev

    # Database — credenziali separate, mai in una stringa con password
    DB_USER: str
    DB_PASS: str
    DB_NAME: str

    # Database locale opzionale — se impostato bypassa il Cloud SQL Connector
    # Usare solo in sviluppo locale. Non impostare mai su Cloud Run.
    LOCAL_DB_URL: Optional[str] = None  # es. postgresql+asyncpg://postgres:postgres@localhost:5432/mydb_local

    # Redis
    REDIS_URL: str = "redis://localhost:6379/0"

    # Firebase — path al JSON del service account (solo locale)
    # Su Cloud Run omettere: viene usato ADC automatico
    FIREBASE_CREDENTIALS_JSON: Optional[str] = None

    # App
    ENVIRONMENT: str = "development"
    ALLOWED_ORIGINS: list[str] = ["http://localhost:5173"]

    class Config:
        env_file = os.getenv("ENV_FILE", ".env.development")
        case_sensitive = True

    def is_production(self) -> bool:
        return self.ENVIRONMENT.lower() == "production"

    def is_development(self) -> bool:
        return self.ENVIRONMENT.lower() == "development"

@lru_cache()
def get_settings() -> Settings:
    return Settings()

settings = get_settings()
```

---

### Infrastruttura & Deploy

#### Docker
**Containerizzazione dell'applicazione.**

Il `Dockerfile` produce un'immagine ottimizzata per la produzione su Cloud Run. Usa un **multi-stage build** per separare le dipendenze di build da quelle di runtime, riducendo la dimensione finale dell'immagine. L'immagine base è `python:3.12-slim`.

In sviluppo non è necessario Docker — il backend gira direttamente con `uvicorn main:app --reload`. Il database è raggiunto direttamente tramite Cloud SQL Connector, autenticato con `gcloud auth application-default login`.

---

#### Google Cloud Run
**Hosting serverless per i container.**

Cloud Run esegue il container Docker in un ambiente serverless: scala automaticamente da zero a N istanze in base al traffico e addebita solo il tempo di esecuzione effettivo. È la scelta ideale per API REST che non necessitano di stato in memoria persistente tra le request.

Le variabili d'ambiente sensibili (connection string DB, credenziali Firebase, URL Redis) sono gestite tramite **Google Secret Manager** e iniettate nel container al runtime — non vanno mai nel `Dockerfile` o nel repository.

---

#### Terraform
**Infrastructure as Code — provisioning GCP dichiarativo e riproducibile.**

Terraform gestisce tutto il provisioning dell'infrastruttura GCP necessaria all'applicazione. Invece di script bash imperativi da eseguire manualmente, ogni risorsa è descritta in HCL (HashiCorp Configuration Language): Terraform calcola il delta tra lo stato desiderato e quello attuale e applica solo le modifiche necessarie.

L'infrastruttura è organizzata in un **modulo riusabile** (`terraform/modules/backend-infra/`) chiamato da due **ambienti separati** (`terraform/environments/dev/` e `terraform/environments/prod/`). Per inizializzare un nuovo progetto da questo template basta compilare i placeholder in `terraform.tfvars` e lanciare `terraform apply`.

**Cosa gestisce Terraform:**

| Risorsa | Terraform resource |
|---|---|
| API GCP | `google_project_service` |
| VPC + subnet + Private Service Connection | `google_compute_network/subnetwork`, `google_service_networking_connection` |
| Cloud SQL instance + database | `google_sql_database_instance`, `google_sql_database` |
| Utente IAM PostgreSQL (solo prod) | `google_sql_user` (type `CLOUD_IAM_SERVICE_ACCOUNT`) |
| Service Account + IAM bindings | `google_service_account`, `google_project_iam_member` |
| Artifact Registry | `google_artifact_registry_repository` |
| GCS bucket Cloud Build | `google_storage_bucket` |
| Secret Manager (struttura vuota) | `google_secret_manager_secret` |

**Cosa NON gestisce Terraform (rimane in `scripts/`):**

- **Valori dei secret** — Terraform crea la struttura vuota; `init_secrets.sh` inserisce i valori reali in modo interattivo. I valori non finiscono nello state file.
- **Utenti PostgreSQL con password** — `init_secrets.sh` li crea tramite `gcloud sql users create` e imposta le password interattivamente.
- **Permessi SQL** (`GRANT`, `ALTER DEFAULT PRIVILEGES`) — richiedono connettività diretta al DB via proxy; gestiti da `init_secrets.sh`.
- **Cloud Run service deploy** — `deploy_dev.sh` / `deploy_prod.sh` aggiornano solo il tag immagine ad ogni deploy.
- **Cloud Run Job (migrazione)** — creato on-the-fly dai deploy script con l'immagine del commit corrente.
- **Cloud Run Service Agent IAM** (`compute.networkUser` per Direct VPC Egress) — richiede rilevamento dinamico dell'email del Service Agent; gestito da `init_secrets.sh`.

```bash
# Flusso di setup completo per un nuovo progetto

# 0. (Una tantum) Crea il bucket state (con versioning) e configura backend.hcl:
#    cd terraform && bash bootstrap_state.sh your-project-id europe-west1
#    cp environments/dev/backend.hcl.example environments/dev/backend.hcl  # imposta il bucket
#    Il blocco "backend gcs" è già attivo (prefix fisso); il bucket arriva da backend.hcl.

# 1. Compila terraform/environments/dev/terraform.tfvars
terraform -chdir=terraform/environments/dev init -backend-config=backend.hcl
terraform -chdir=terraform/environments/dev apply

# 2. Crea utenti DB, applica permessi, salva credenziali
ENVIRONMENT=dev bash scripts/init_secrets.sh

# 3. Deploy (legge automaticamente la config da terraform output)
bash scripts/deploy_dev.sh
```

> ⚠️ **Backend Terraform remoto obbligatorio per uso in team.** Con lo state locale due developer che eseguono `terraform apply` in parallelo corrompono lo state. Vedere il commento nel blocco `terraform {}` in `terraform/environments/dev/main.tf` e `prod/main.tf` per le istruzioni di setup.

---

### Task Asincroni

Per operazioni che non devono bloccare la response HTTP (generazione report, invio email, elaborazioni batch), si usa una task queue. La scelta dipende dal trade-off tra semplicità operativa e portabilità.

#### Opzione A — Google Cloud Tasks (consigliata se su GCP)

Cloud Tasks è il servizio managed di Google per la gestione di code di task. Non richiede infrastruttura aggiuntiva: si mette il job in coda via API, Google lo esegue chiamando un endpoint HTTP del backend. Ha retry automatico, deduplication, e rate limiting configurabili.

```python
# Esempio: accodare un task da FastAPI
from google.cloud import tasks_v2

async def accoda_generazione_report(report_id: int):
    client = tasks_v2.CloudTasksAsyncClient()
    task = {
        "http_request": {
            "http_method": tasks_v2.HttpMethod.POST,
            "url": f"{settings.base_url}/internal/tasks/genera-report",
            "body": json.dumps({"report_id": report_id}).encode(),
            "headers": {"Content-Type": "application/json"},
        }
    }
    await client.create_task(parent=settings.cloud_tasks_queue, task=task)
```

Il worker è un endpoint FastAPI normale, protetto da un header di autenticazione interno:

```python
@router.post("/internal/tasks/genera-report")
async def worker_genera_report(payload: ReportTaskPayload, ...):
    await report_service.genera(payload.report_id)
```

**Vantaggi:** zero infrastruttura da gestire, retry built-in, integrazione nativa con Cloud IAM.
**Svantaggi:** vendor lock-in GCP, non funziona in locale senza emulatore.

---

#### Opzione B — ARQ (cloud-agnostic, consigliata per portabilità)

ARQ è una task queue asincrona Python basata su Redis — lo stesso Redis già in stack per il caching. Non aggiunge dipendenze infrastrutturali, è completamente indipendente dal cloud provider, e ha supporto nativo per `async/await`.

```python
# src/workers/tasks.py
async def genera_report(ctx: dict, report_id: int):
    """Worker ARQ — eseguito da un processo separato."""
    db = ctx["db"]
    redis = ctx["redis"]
    await report_service.genera(report_id, db, redis)

class WorkerSettings:
    functions = [genera_report]
    redis_settings = RedisSettings.from_dsn(settings.redis_url)
```

```python
# Accodare il task dal router
from arq import create_pool

@router.post("/reports/{report_id}/genera")
async def avvia_generazione(report_id: int, ...):
    pool = await create_pool(RedisSettings.from_dsn(settings.redis_url))
    await pool.enqueue_job("genera_report", report_id)
    return {"status": "in_coda"}
```

**Vantaggi:** cloud-agnostic, usa Redis già presente, async nativo, semplice da testare in locale.
**Svantaggi:** richiede un processo worker separato da deployare.

---

#### Quando usare `BackgroundTasks` di FastAPI

Per operazioni **leggere e veloci** (< 1-2 secondi) che non necessitano di retry o persistenza — ad esempio inviare una notifica push o loggare un evento — si può usare `BackgroundTasks` nativo di FastAPI senza aggiungere infrastruttura:

```python
@router.post("/operai/", response_model=OperaioResponse, status_code=201)
async def crea_operaio(
    data: OperaioCreate,
    background_tasks: BackgroundTasks,
    service: OperaioService = Depends(...),
):
    operaio = await service.crea_operaio(data)
    background_tasks.add_task(invia_email_benvenuto, operaio.email)
    return operaio
```

> `BackgroundTasks` non sopravvive a un crash del container e non ha retry. Non usarlo per operazioni critiche o lunghe.

---

### Qualità del Codice

#### Ruff
**Linter e formatter ultra-veloce (sostituisce Flake8 + Black + isort).**

Ruff è scritto in Rust ed è decine di volte più veloce di Flake8. In un unico tool gestisce linting (controllo stile, errori comuni, import non usati), formatting (equivalente a Black), e ordinamento degli import (equivalente a isort). Configurato in `pyproject.toml`.

```toml
# pyproject.toml
[tool.ruff]
line-length = 88
select = ["E", "F", "I", "UP"]  # errori, flake8, import sort, upgrade syntax
```

---

#### Mypy
**Type checker statico per Python.**

Mypy verifica che i type hint siano consistenti in tutto il codice, rilevando errori di tipo prima dell'esecuzione. Configurato in modalità strict per i moduli core.

---

### Testing

#### pytest + pytest-asyncio
**Framework di testing principale con supporto async nativo.**

pytest è lo standard de facto per il testing Python. `pytest-asyncio` permette di scrivere test `async` nativi — necessario perché tutto il layer repository e service è asincrono.

```ini
# pytest.ini (o sezione [tool.pytest.ini_options] in pyproject.toml)
[pytest]
asyncio_mode = auto
```

---

#### Strategia a due livelli

**Test unitari** — repository mockato, nessun DB. Testano la business logic del service in isolamento tramite `AsyncMock`. Veloci, girano sempre senza dipendenze esterne.

```python
# tests/features/operai/test_service.py
async def test_get_operaio_not_found():
    mock_repo = AsyncMock()
    mock_repo.get_by_id.return_value = None
    service = OperaioService(repo=mock_repo)

    with pytest.raises(NotFoundError):
        await service.get_operaio(99)
```

**Test di integrazione** — database Cloud SQL dev reale. Testano le query reali e il contratto HTTP degli endpoint. Richiedono connettività a Cloud SQL (locale con credenziali dev, o Cloud Build con service account).

```python
# tests/conftest.py
@pytest.fixture(scope="session")
async def db_engine():
    # Usa lo stesso engine dell'app — punta a Cloud SQL dev
    yield engine
    await engine.dispose()

@pytest.fixture
async def db(db_engine):
    async with db_engine.connect() as conn:
        transaction = await conn.begin()
        session = AsyncSession(bind=conn)
        yield session
        await session.close()
        await transaction.rollback()   # ogni test parte con DB pulito

@pytest.fixture
async def client(db):
    app.dependency_overrides[get_db] = lambda: db
    app.dependency_overrides[get_current_user] = lambda: {"uid": "test-uid", "role": "admin"}
    async with AsyncClient(app=app, base_url="http://test") as ac:
        yield ac
    app.dependency_overrides.clear()
```

> I test di integrazione usano lo stesso Cloud SQL dev dell'ambiente di sviluppo. Ogni test fa rollback della transazione — nessun dato viene scritto permanentemente. Nel CI (Cloud Build) il service account della pipeline ha accesso a Cloud SQL dev.

---

#### httpx AsyncClient
**Client HTTP asincrono per i test di integrazione.**

Con endpoint `async`, il `TestClient` sincrono di FastAPI non è più sufficiente. Si usa `httpx.AsyncClient` con l'app montata in memoria:

```python
async def test_get_operaio(client: AsyncClient, operaio_fixture):
    response = await client.get(f"/api/v1/operai/{operaio_fixture.id}")
    assert response.status_code == 200
    assert response.json()["nome"] == operaio_fixture.nome
```

---

### Logging & Observability

#### Logging strutturato (JSON)

Su Cloud Run, i log devono essere emessi come **JSON su stdout** per essere indicizzati correttamente da Cloud Logging. Un log testuale su più righe viene trattato come righe separate e perde il contesto.

Si usa `structlog` per il logging strutturato — produce JSON con campi consistenti e si integra con il sistema di logging standard di Python.

```python
# config/logging.py
import structlog
import logging

def configure_logging(environment: str):
    shared_processors = [
        structlog.contextvars.merge_contextvars,
        structlog.processors.add_log_level,
        structlog.processors.TimeStamper(fmt="iso"),
    ]

    if environment == "production":
        # JSON per Cloud Logging
        processors = shared_processors + [structlog.processors.JSONRenderer()]
    else:
        # Output leggibile in sviluppo
        processors = shared_processors + [structlog.dev.ConsoleRenderer()]

    structlog.configure(
        processors=processors,
        wrapper_class=structlog.make_filtering_bound_logger(logging.INFO),
        context_class=dict,
        logger_factory=structlog.PrintLoggerFactory(),
    )
```

---

#### Request ID e context logging

Ogni request riceve un `request_id` univoco generato dal middleware. Il middleware lo inietta nel contesto di structlog — tutti i log emessi durante quella request lo includono automaticamente, permettendo di correlare tutti gli eventi di una singola chiamata in Cloud Logging.

```python
# core/middleware.py
import structlog
from starlette.middleware.base import BaseHTTPMiddleware

logger = structlog.get_logger()

class RequestLoggingMiddleware(BaseHTTPMiddleware):
    async def dispatch(self, request: Request, call_next):
        request_id = str(uuid.uuid4())
        structlog.contextvars.clear_contextvars()
        structlog.contextvars.bind_contextvars(
            request_id=request_id,
            method=request.method,
            path=request.url.path,
        )

        start = time.perf_counter()
        response = await call_next(request)
        duration_ms = round((time.perf_counter() - start) * 1000, 2)

        logger.info(
            "request_completed",
            status_code=response.status_code,
            duration_ms=duration_ms,
        )

        response.headers["X-Request-ID"] = request_id
        return response
```

---

#### Logging nel codice applicativo

```python
# Nei service e repository — usa sempre structlog
import structlog
logger = structlog.get_logger()

class OperaioService:
    async def crea_operaio(self, data: OperaioCreate, uid: str) -> Operaio:
        logger.info("operaio.crea.start", firebase_uid=uid)
        operaio = await self.repo.create(data)
        logger.info("operaio.crea.ok", operaio_id=operaio.id)
        return operaio
```

**Convenzione per i nomi degli eventi:** `{entità}.{azione}.{esito}` — es. `operaio.crea.ok`, `cantiere.fetch.not_found`, `auth.token.invalid`. Questo rende le query in Cloud Logging immediate.

**Non loggare mai:** password, token, dati personali completi (usa solo ID), payload di request interi.

---

## 🏛️ Architettura a Layer

Ogni feature segue una separazione rigorosa in 4 layer. La dipendenza va sempre verso il basso — nessun layer importa da uno superiore.

```
┌─────────────────────────────────────────┐
│           Router (router.py)            │  HTTP: riceve request, restituisce response
│         FastAPI endpoints               │  Sa di: HTTP, status codes, schemi Pydantic
├─────────────────────────────────────────┤
│           Service (service.py)          │  Business logic e regole di dominio
│         Logica applicativa              │  Sa di: entità di dominio, eccezioni custom
├─────────────────────────────────────────┤
│        Repository (repository.py)       │  Data Access Layer
│         Query al database              │  Sa di: SQLAlchemy, modelli ORM
├─────────────────────────────────────────┤
│           Model (models.py)             │  Struttura dati persistente
│         SQLAlchemy ORM                  │  Sa di: tabelle, colonne, relazioni
├─────────────────────────────────────────┤
│         Database (PostgreSQL)           │
└─────────────────────────────────────────┘
```

**Regola fondamentale:** il Router non parla mai con il Repository. Il Service non sa nulla di HTTP. Il Repository non conosce la business logic.

---

## 📁 Struttura della Repository

```
backend/
│
├── main.py                          # Entry point — avvia uvicorn, carica create_app()
├── pyproject.toml                   # Dipendenze e configurazione tool (prod + dev)
├── Dockerfile                       # Multi-stage build per produzione
├── alembic.ini                      # Configurazione Alembic
├── .env.example                     # Template variabili d'ambiente
├── .gitignore
├── .dockerignore
│
├── src/
│   ├── __init__.py
│   │
│   ├── app.py                       # Factory create_app(): registra router, middleware, events
│   │
│   ├── config/                      # Configurazione globale
│   │   ├── __init__.py
│   │   ├── settings.py              # Pydantic BaseSettings — variabili d'ambiente tipizzate
│   │   ├── database.py              # Engine SQLAlchemy async, AsyncSessionLocal, get_db()
│   │   └── firebase.py              # Inizializzazione Firebase Admin SDK
│   │
│   ├── core/                        # Infrastruttura HTTP trasversale — nessun concetto di business
│   │   ├── __init__.py
│   │   ├── dependencies.py          # get_current_user() — dependency injection auth globale
│   │   ├── security.py              # Verifica token Firebase, estrazione claims e ruoli
│   │   ├── exceptions.py            # Gerarchia eccezioni custom (NotFoundError, ForbiddenError…)
│   │   ├── exception_handlers.py    # Mapping eccezioni → HTTP responses
│   │   └── middleware.py            # CORS, logging strutturato, request ID
│   │
│   ├── shared/                      # Dominio condiviso — usato da più feature, non infrastruttura
│   │   ├── __init__.py
│   │   ├── models/                  # Modelli SQLAlchemy condivisi tra feature
│   │   │   ├── __init__.py
│   │   │   └── base.py              # Base declarativa, TimestampMixin, SoftDeleteMixin
│   │   ├── schemas/                 # Schemi Pydantic condivisi
│   │   │   ├── __init__.py
│   │   │   └── pagination.py        # PaginatedResponse[T]
│   │   └── utils/                   # Funzioni di utilità pure condivise
│   │       ├── __init__.py
│   │       └── formatters.py        # Formattazione date, stringhe, ecc.
│   │
│   ├── features/                    # ← Domini verticali — ogni feature è autocontenuta
│   │   │
│   │   ├── operai/
│   │   │   ├── __init__.py
│   │   │   ├── models.py            # Modello SQLAlchemy — tabella DB
│   │   │   ├── schemas.py           # Schemi Pydantic — request/response contracts
│   │   │   ├── repository.py        # Query SQLAlchemy async — unico layer che tocca il DB
│   │   │   ├── service.py           # Business logic — regole, validazioni, orchestrazione
│   │   │   ├── router.py            # FastAPI endpoints — gestione HTTP
│   │   │   └── dependencies.py      # get_operaio_service() — DI locale della feature
│   │   │
│   │   ├── cantieri/                # Stesso pattern di operai/
│   │   │   ├── __init__.py
│   │   │   ├── models.py
│   │   │   ├── schemas.py
│   │   │   ├── repository.py
│   │   │   ├── service.py
│   │   │   ├── router.py
│   │   │   └── dependencies.py
│   │   │
│   │   ├── turni/                   # Esempio feature con FK verso operai e cantieri
│   │   │   ├── __init__.py
│   │   │   ├── models.py            # FK a operai.id e cantieri.id
│   │   │   ├── schemas.py           # Include schemi minimal locali per le entità correlate
│   │   │   ├── repository.py
│   │   │   ├── service.py           # Chiama OperaioRepository e CantiereRepository
│   │   │   ├── router.py
│   │   │   └── dependencies.py
│   │   │
│   │   └── auth/                    # Gestione profilo utente autenticato
│   │       ├── __init__.py
│   │       ├── schemas.py           # UserProfile, TokenClaims
│   │       ├── service.py           # Sync profilo Firebase → DB locale
│   │       └── router.py            # /auth/me, /auth/profile
│   │
│   └── api/
│       ├── __init__.py
│       └── router.py                # Router principale — aggrega tutti i feature router
│
├── migrations/                      # Alembic — versioning schema DB
│   ├── env.py                       # Configurazione ambiente Alembic (Cloud SQL Connector sincrono con pg8000)
│   ├── script.py.mako               # Template per i file di migrazione
│   └── versions/                    # Ogni file è una migrazione incrementale versionata
│       ├── 001_create_operai.py
│       └── 002_create_cantieri.py
│
├── scripts/
│   ├── seed_data.py                 # Popolamento dati di test/sviluppo
│   └── check_db.py                  # Verifica connessione DB (utile nel CI)
│
└── tests/
    ├── conftest.py                  # Fixture globali: AsyncClient, Cloud SQL dev, utente mock
    ├── features/                    # Test organizzati per feature — specchio di src/features/
    │   ├── operai/
    │   │   ├── test_router.py       # Test HTTP end-to-end con AsyncClient
    │   │   ├── test_service.py      # Test business logic con repository mockato
    │   │   └── test_repository.py   # Test query con DB PostgreSQL reale
    │   └── cantieri/
    │       ├── test_router.py
    │       └── test_service.py
    └── core/
        └── test_security.py        # Test verifica token e gestione ruoli
```

---

## 📂 Descrizione delle Cartelle

### `src/app.py`

Contiene la **factory function** `create_app()` che costruisce e configura l'istanza FastAPI. Separare la creazione dell'app da `main.py` permette di istanziare l'app anche nei test senza avviare il server.

Il ciclo di vita dell'applicazione (startup/shutdown) è gestito con il **lifespan context manager** — il pattern raccomandato nelle versioni recenti di FastAPI, che sostituisce i deprecati `@app.on_event("startup")` e `@app.on_event("shutdown")`.

```python
# src/app.py
from contextlib import asynccontextmanager
from fastapi import FastAPI

@asynccontextmanager
async def lifespan(app: FastAPI):
    # --- Startup ---
    logger.info("app.startup", environment=settings.environment)
    # Verifica connessione DB all'avvio
    async with engine.connect() as conn:
        await conn.execute(text("SELECT 1"))
    logger.info("app.startup.db_ok")
    yield
    # --- Shutdown ---
    await engine.dispose()
    await redis_client.close()
    logger.info("app.shutdown")

def create_app() -> FastAPI:
    app = FastAPI(
        title="Backend API",
        version="1.0.0",
        docs_url="/docs" if settings.environment != "production" else None,
        lifespan=lifespan,
    )

    # Middleware
    app.add_middleware(CORSMiddleware, allow_origins=settings.allowed_origins, ...)
    app.add_middleware(RequestLoggingMiddleware)

    # Exception handlers globali
    app.add_exception_handler(NotFoundError, not_found_handler)
    app.add_exception_handler(ForbiddenError, forbidden_handler)

    # Router principale
    app.include_router(api_router)

    return app
```

`main.py` si limita a chiamare `create_app()` e passarla a uvicorn — non contiene altra logica.

---

### `src/config/`

Configurazione globale dell'applicazione. Nessun altro modulo dovrebbe leggere direttamente `os.environ` — tutto passa da qui.

```
config/
├── settings.py    # Pydantic BaseSettings — unica fonte di verità per la configurazione
├── database.py    # Engine SQLAlchemy async, AsyncSessionLocal, dependency get_db()
└── firebase.py    # Inizializzazione Firebase Admin SDK (eseguita una sola volta al boot)
```

**`settings.py`** — definisce tutte le variabili d'ambiente come attributi tipizzati. Al boot valida che tutte le variabili obbligatorie siano presenti. Le credenziali DB sono campi separati (`DB_USER`, `DB_PASS`, `DB_NAME`) — non c'è mai una stringa di connessione con password in chiaro. Il campo opzionale `LOCAL_DB_URL` permette di bypassare il Cloud SQL Connector in sviluppo locale. L'istanza `settings` è un singleton restituito da `get_settings()`.

```python
class Settings(BaseSettings):
    # Google Cloud
    PROJECT_ID: str
    INSTANCE_CONNECTION_NAME: str     # es. my-project:europe-west1:my-db-dev

    # Database
    DB_USER: str
    DB_PASS: str
    DB_NAME: str

    # Firebase
    FIREBASE_CREDENTIALS_JSON: Optional[str] = None  # solo locale

    # App
    ENVIRONMENT: str = "development"
    ALLOWED_ORIGINS: list[str] = ["http://localhost:5173"]

    class Config:
        env_file = os.getenv("ENV_FILE", ".env.development")
        case_sensitive = True
```

**`database.py`** — crea l'engine SQLAlchemy asincrono tramite Cloud SQL Connector e la dependency `get_db()`.

**`firebase.py`** — inizializza Firebase Admin SDK con service account JSON (locale) o ADC (Cloud Run).

---

### `src/core/`

Infrastruttura **HTTP** trasversale. Contiene tutto ciò che riguarda il funzionamento dell'applicazione come sistema web — pipeline delle request, autenticazione, gestione degli errori. Non contiene nulla di specifico del dominio applicativo: nessun modello di business, nessuno schema di entità.

Il criterio è: questo codice esisterebbe identico in qualsiasi progetto FastAPI, indipendentemente dal dominio (operai, e-commerce, sanità). Se la risposta è sì, appartiene a `core/`. Se dipende dal dominio, appartiene a `shared/` o a una feature.

```
core/
├── dependencies.py       # get_current_user() — dependency injection auth globale
├── security.py           # Verifica token Firebase, estrazione claims e ruoli
├── exceptions.py         # Gerarchia eccezioni custom
├── exception_handlers.py # Mapping eccezioni → HTTP responses
└── middleware.py         # CORS, logging strutturato con request ID
```

**`dependencies.py`** — espone `get_current_user()`, la dependency FastAPI che verifica il token e restituisce l'utente autenticato. Usata come `Depends(get_current_user)` in ogni endpoint protetto.

**`exceptions.py`** — gerarchia di eccezioni custom che il service layer lancia. I router non gestiscono mai queste eccezioni direttamente — ci pensano gli handler globali in `exception_handlers.py`.

```python
class AppError(Exception):
    """Base exception per tutti gli errori applicativi."""
    def __init__(self, message: str, code: str):
        self.message = message
        self.code = code

class NotFoundError(AppError): ...
class ForbiddenError(AppError): ...
class ConflictError(AppError): ...
class ValidationError(AppError): ...
```

**`middleware.py`** — definisce i middleware Starlette registrati in `app.py`: CORS (origini permesse), logging strutturato JSON di ogni request/response con `structlog`, e generazione di un `request-id` univoco per il tracciamento in Cloud Logging.

---

### `src/shared/`

Codice di **dominio condiviso** tra più feature. A differenza di `core/`, qui il contenuto è legato al dominio applicativo — cambierebbe se cambiasse il tipo di applicazione. Non è infrastruttura HTTP: è logica e struttura dati che più feature hanno in comune.

```
shared/
├── models/
│   └── base.py         # Base declarativa SQLAlchemy, mixin condivisi
├── schemas/
│   └── pagination.py   # PaginatedResponse[T] — usato da tutti gli endpoint lista
└── utils/
    └── formatters.py   # Funzioni pure condivise (date, stringhe, ecc.)
```

**`shared/models/base.py`** — definisce la `Base` declarativa di SQLAlchemy da cui ereditano tutti i modelli delle feature. Contiene anche i **mixin** riutilizzabili: `TimestampMixin` (aggiunge `created_at` e `updated_at` automatici), `SoftDeleteMixin` (aggiunge `deleted_at` per la cancellazione logica).

```python
# shared/models/base.py
from sqlalchemy.orm import DeclarativeBase
from sqlalchemy import Column, DateTime
from sqlalchemy.sql import func

class Base(DeclarativeBase):
    pass

class TimestampMixin:
    created_at = Column(DateTime(timezone=True), server_default=func.now(), nullable=False)
    updated_at = Column(DateTime(timezone=True), onupdate=func.now(), nullable=True)

class SoftDeleteMixin:
    deleted_at = Column(DateTime(timezone=True), nullable=True)

    @property
    def is_deleted(self) -> bool:
        return self.deleted_at is not None
```

I modelli delle feature usano i mixin per evitare di ridefinire le stesse colonne ovunque:

```python
# features/operai/models.py
from src.shared.models.base import Base, TimestampMixin

class Operaio(TimestampMixin, Base):
    __tablename__ = "operai"
    # ... colonne specifiche dell'operaio
```

**`shared/schemas/pagination.py`** — schema Pydantic generico per le response paginate. Usato da tutte le feature che restituiscono liste, evita di ridefinire la struttura di paginazione in ogni feature.

```python
# shared/schemas/pagination.py
class PaginatedResponse(BaseModel, Generic[T]):
    items: list[T]
    total: int
    page: int
    page_size: int
    has_next: bool
```

**`shared/utils/`** — funzioni pure (nessun side effect, nessuna dipendenza da DB o HTTP) riutilizzabili in più feature. Se una utility è usata solo da una feature, va nella feature stessa.

---

#### ⚠️ Cosa NON mettere in `shared/`

`shared/` contiene **infrastruttura pura e tipi generici** — non business logic. Con il tempo tende a diventare un contenitore generico per tutto ciò che è trasversale: è importante mantenere il confine netto.

| ✅ Appartiene a `shared/` | ❌ Non appartiene a `shared/` |
|---|---|
| `TimestampMixin`, `SoftDeleteMixin` | Regole di business condivise tra feature |
| `PaginatedResponse[T]` | Schemi Pydantic specifici di un dominio |
| Funzioni pure di formattazione | Service o repository condivisi |
| Tipi generici (`ID = int`) | Logica che dipende dal contesto dell'utente |

Se due feature condividono **logica di dominio**, valuta se stai descrivendo un **terzo dominio** che merita la propria feature in `features/`. Il segnale è: se per capire il codice in `shared/` devi conoscere il dominio applicativo, probabilmente non appartiene lì.

---

#### Criterio di distinzione `core/` vs `shared/`

| Domanda | `core/` | `shared/` |
|---|---|---|
| Riguarda il funzionamento HTTP dell'app? | ✅ | ❌ |
| Esisterebbe identico in qualsiasi progetto FastAPI? | ✅ | ❌ |
| Contiene concetti del dominio applicativo? | ❌ | ✅ |
| È usato da più feature ma cambia col dominio? | ❌ | ✅ |

Esempi concreti: `get_current_user()` → `core/` (è auth HTTP, non business). `PaginatedResponse` → `shared/` (è uno schema di risposta, cambia se cambia il contratto API). `TimestampMixin` → `shared/` (è un pattern di modello, dipende da come modelliamo il dominio).

---

### `src/features/`

Il cuore dell'architettura. Ogni sottocartella è un **dominio funzionale** autocontenuto. La regola è che ogni feature può importare da `core/`, `shared/`, e `config/`, ma non da un'altra feature — con l'eccezione esplicita descritta nella sezione [Relazioni Cross-Feature](#-relazioni-cross-feature).

```
features/
└── [nome-feature]/
    ├── models.py        # Struttura dati persistente (SQLAlchemy)
    ├── schemas.py       # Contratti HTTP (Pydantic)
    ├── repository.py    # Accesso al database (async)
    ├── service.py       # Business logic (async)
    ├── router.py        # Endpoints HTTP (async)
    └── dependencies.py  # Dependency injection locale
```

---

#### `features/[nome]/models.py`

Definisce la tabella del database tramite SQLAlchemy ORM. Solo struttura — nessuna logica, nessuna query. Eredita da `Base` e dai mixin definiti in `shared/models/base.py` per evitare ridondanza.

```python
# features/operai/models.py
from sqlalchemy import Boolean, Column, Integer, String
from src.shared.models.base import Base, TimestampMixin

class Operaio(TimestampMixin, Base):
    __tablename__ = "operai"

    id             = Column(Integer, primary_key=True, index=True)
    nome           = Column(String(100), nullable=False)
    cognome        = Column(String(100), nullable=False)
    codice_fiscale = Column(String(16), unique=True, nullable=True)
    telefono       = Column(String(20), nullable=True)
    firebase_uid   = Column(String(128), unique=True, nullable=True)
    attivo         = Column(Boolean, default=True, nullable=False)
    # created_at e updated_at sono ereditati da TimestampMixin
```

---

#### `features/[nome]/schemas.py`

Definisce i contratti di input e output dell'API tramite Pydantic. Separare gli schemi dai modelli ORM è fondamentale: il modello ORM è il dominio interno, lo schema Pydantic è il contratto pubblico con i client.

Convenzione di naming: `<Entità>Create`, `<Entità>Update`, `<Entità>Response`, `<Entità>ListResponse`.

```python
# features/operai/schemas.py
from pydantic import BaseModel, ConfigDict, field_validator

class OperaioBase(BaseModel):
    nome: str
    cognome: str
    telefono: str | None = None

class OperaioCreate(OperaioBase):
    codice_fiscale: str | None = None

    @field_validator("codice_fiscale")
    @classmethod
    def validate_cf(cls, v: str | None) -> str | None:
        if v and len(v) != 16:
            raise ValueError("Codice fiscale non valido")
        return v.upper() if v else None

class OperaioUpdate(BaseModel):
    nome: str | None = None
    cognome: str | None = None
    telefono: str | None = None
    attivo: bool | None = None

class OperaioResponse(OperaioBase):
    id: int
    attivo: bool
    created_at: datetime

    model_config = ConfigDict(from_attributes=True)
```

---

#### `features/[nome]/repository.py`

L'unico layer che conosce SQLAlchemy e scrive query. Il service non sa come i dati sono memorizzati — sa solo chiedere al repository. Tutti i metodi sono `async`.

```python
# features/operai/repository.py
class OperaioRepository:
    def __init__(self, db: AsyncSession):
        self.db = db

    async def get_by_id(self, operaio_id: int) -> Operaio | None:
        return await self.db.get(Operaio, operaio_id)

    async def get_all(self, skip: int = 0, limit: int = 100, attivo: bool | None = None) -> tuple[list[Operaio], int]:
        query = select(Operaio)
        if attivo is not None:
            query = query.where(Operaio.attivo == attivo)
        total_result = await self.db.execute(select(func.count()).select_from(query.subquery()))
        total = total_result.scalar()
        items_result = await self.db.execute(query.offset(skip).limit(limit))
        items = items_result.scalars().all()
        return list(items), total

    async def create(self, data: OperaioCreate) -> Operaio:
        operaio = Operaio(**data.model_dump(exclude_none=True))
        self.db.add(operaio)
        await self.db.commit()
        await self.db.refresh(operaio)
        return operaio

    async def update(self, operaio: Operaio, data: OperaioUpdate) -> Operaio:
        for field, value in data.model_dump(exclude_none=True).items():
            setattr(operaio, field, value)
        await self.db.commit()
        await self.db.refresh(operaio)
        return operaio

    async def delete(self, operaio: Operaio) -> None:
        await self.db.delete(operaio)
        await self.db.commit()
```

---

#### `features/[nome]/service.py`

Contiene le regole di business del dominio. Riceve il repository e il client Redis via dependency injection. Non conosce nulla di HTTP. Tutti i metodi sono `async`.

```python
# features/operai/service.py
class OperaioService:
    def __init__(self, repo: OperaioRepository):
        self.repo = repo

    async def get_operaio(self, operaio_id: int) -> Operaio:
        operaio = await self.repo.get_by_id(operaio_id)
        if not operaio:
            raise NotFoundError(f"Operaio {operaio_id} non trovato", code="OPERAIO_NOT_FOUND")
        return operaio

    async def crea_operaio(self, data: OperaioCreate, current_user_uid: str) -> Operaio:
        if data.codice_fiscale:
            existing = await self.repo.get_by_codice_fiscale(data.codice_fiscale)
            if existing:
                raise ConflictError("Codice fiscale già registrato", code="CF_DUPLICATE")
        return await self.repo.create(data)

    async def aggiorna_operaio(self, operaio_id: int, data: OperaioUpdate) -> Operaio:
        operaio = await self.get_operaio(operaio_id)
        return await self.repo.update(operaio, data)
```

---

#### `features/[nome]/router.py`

Gestisce esclusivamente il layer HTTP. Tutti gli endpoint sono `async def` e fanno `await` sul service.

```python
# features/operai/router.py
router = APIRouter(prefix="/operai", tags=["Operai"])

@router.get("/", response_model=PaginatedResponse[OperaioResponse])
async def lista_operai(
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    attivo: bool | None = Query(None),
    service: OperaioService = Depends(get_operaio_service),
    _: dict = Depends(get_current_user),
):
    items, total = await service.lista_operai(page, page_size, attivo)
    return PaginatedResponse(
        items=items, total=total, page=page,
        page_size=page_size, has_next=(page * page_size) < total
    )

@router.post("/", response_model=OperaioResponse, status_code=201)
async def crea_operaio(
    data: OperaioCreate,
    service: OperaioService = Depends(get_operaio_service),
    current_user: dict = Depends(get_current_user),
):
    return await service.crea_operaio(data, current_user["uid"])

@router.get("/{operaio_id}", response_model=OperaioResponse)
async def get_operaio(
    operaio_id: int,
    service: OperaioService = Depends(get_operaio_service),
    _: dict = Depends(get_current_user),
):
    return await service.get_operaio(operaio_id)
```

---

#### `features/[nome]/dependencies.py`

Definisce le dependency FastAPI locali alla feature. Il pattern principale è la factory del service, che inietta il repository con la sessione DB e il client Redis.

```python
# features/operai/dependencies.py
def get_operaio_service(db: AsyncSession = Depends(get_db)) -> OperaioService:
    repo = OperaioRepository(db)
    return OperaioService(repo)
```

Questo pattern rende l'intera catena mockabile nei test: basta fare l'override della dependency `get_operaio_service` per iniettare un service o un repository finto.

---

### `src/api/router.py`

Router aggregatore — l'unico file che conosce tutti i feature router. Imposta il prefisso globale `/api/v1` e include ogni router di feature.

```python
# src/api/router.py
from src.features.operai.router import router as operai_router
from src.features.cantieri.router import router as cantieri_router
from src.features.auth.router import router as auth_router

api_router = APIRouter(prefix="/api/v1")

api_router.include_router(auth_router)
api_router.include_router(operai_router)
api_router.include_router(cantieri_router)
```

Aggiungere una nuova feature richiede solo di aggiungere una riga qui.

---

### `migrations/`

File di migrazione Alembic generati automaticamente. Ogni file rappresenta una modifica incrementale allo schema del database, con le funzioni `upgrade()` e `downgrade()`.

```
migrations/
├── env.py               # Legge i modelli SQLAlchemy e la connection string (usa psycopg2)
├── script.py.mako       # Template per i nuovi file di migrazione
└── versions/
    ├── 001_abc123_create_operai_table.py
    ├── 002_def456_add_telefono_to_operai.py
    └── 003_ghi789_create_cantieri_table.py
```

I file in `versions/` vengono **committati nel repository** — sono la storia versionata dello schema del database. Non modificare mai un file di migrazione già applicato in produzione: creare sempre una nuova migrazione.

---

### `tests/`

I test seguono la stessa struttura di `src/features/` per simmetria — è immediato trovare i test di una feature.

```
tests/
├── conftest.py              # Fixture globali condivise da tutti i test
└── features/
    └── operai/
        ├── test_router.py       # Test HTTP — AsyncClient contro DB PostgreSQL reale
        ├── test_service.py      # Test business logic — repository mockato con AsyncMock
        └── test_repository.py   # Test query — DB PostgreSQL reale
```

**`conftest.py`** — configura le fixture condivise: l'`AsyncClient` con l'app FastAPI, la sessione al database Cloud SQL dev con rollback per test, il mock dell'utente autenticato. Vedere la sezione [Testing](#testing) per i dettagli.

---

## 🔗 Relazioni Cross-Feature

### Il problema

In un'architettura a domini verticali, la regola "nessuna feature importa da un'altra feature" funziona perfettamente finché le tabelle sono indipendenti. Ma una tabella come `turni_lavoro` ha naturalmente FK verso `operai.id` e `cantieri.id` — cioè verso tabelle che appartengono ad altre feature. Come gestire questo senza violare l'isolamento?

### La regola

> **Le FK a livello di DB sono sempre permesse.** Sono vincoli di integrità relazionale, non dipendenze tra moduli. Il divieto riguarda gli **import Python** tra feature, non le relazioni nel database.

La feature `turni` dichiara le FK come semplici colonne intere. Può importare i **modelli** (solo `models.py`) delle feature da cui dipende — ma non i loro service, repository, o schemi. La composizione dei dati cross-feature avviene nel **service layer**, non tramite SQLAlchemy `relationship()`.

### Esempio concreto

```python
# features/turni/models.py
from sqlalchemy import Column, Integer, Date, Float, ForeignKey
from src.shared.models.base import Base, TimestampMixin
# ✅ Importare SOLO i modelli è permesso
from src.features.operai.models import Operaio
from src.features.cantieri.models import Cantiere

class Turno(TimestampMixin, Base):
    __tablename__ = "turni"

    id           = Column(Integer, primary_key=True)
    operaio_id   = Column(Integer, ForeignKey("operai.id"), nullable=False)
    cantiere_id  = Column(Integer, ForeignKey("cantieri.id"), nullable=False)
    data         = Column(Date, nullable=False)
    ore_lavorate = Column(Float, nullable=False)

    # ✅ relationship() permessa nel models.py della feature che possiede la FK
    operaio  = relationship(Operaio, lazy="noload")
    cantiere = relationship(Cantiere, lazy="noload")
```

```python
# features/turni/service.py
# ✅ Il service di turni può usare i repository delle feature correlate
class TurnoService:
    def __init__(
        self,
        turno_repo: TurnoRepository,
        operaio_repo: OperaioRepository,   # ← repository di un'altra feature
        cantiere_repo: CantiereRepository, # ← repository di un'altra feature
        redis: Redis,
    ):
        self.turno_repo = turno_repo
        self.operaio_repo = operaio_repo
        self.cantiere_repo = cantiere_repo
        self.redis = redis

    async def get_turno(self, turno_id: int) -> TurnoResponse:
        turno = await self.turno_repo.get_by_id(turno_id)
        if not turno:
            raise NotFoundError(f"Turno {turno_id} non trovato", code="TURNO_NOT_FOUND")

        # Composizione cross-feature avviene qui, nel service — non in SQLAlchemy
        operaio = await self.operaio_repo.get_by_id(turno.operaio_id)
        cantiere = await self.cantiere_repo.get_by_id(turno.cantiere_id)

        return TurnoResponse(
            id=turno.id,
            data=turno.data,
            ore_lavorate=turno.ore_lavorate,
            operaio=OperaioMinimal.model_validate(operaio),
            cantiere=CantiereMinimal.model_validate(cantiere),
        )
```

```python
# features/turni/schemas.py
# ✅ Schemi minimal locali alla feature — non importati da operai/schemas.py
class OperaioMinimal(BaseModel):
    id: int
    nome: str
    cognome: str
    model_config = ConfigDict(from_attributes=True)

class CantiereMinimal(BaseModel):
    id: int
    nome: str
    model_config = ConfigDict(from_attributes=True)

class TurnoResponse(BaseModel):
    id: int
    data: date
    ore_lavorate: float
    operaio: OperaioMinimal
    cantiere: CantiereMinimal
    model_config = ConfigDict(from_attributes=True)
```

### Riepilogo delle regole

| Cosa | Permesso? | Note |
|---|---|---|
| FK a livello DB verso tabelle di altre feature | ✅ | Sempre permesso |
| `import` di `models.py` di un'altra feature | ✅ | Solo per FK e relationship |
| `import` di `repository.py` di un'altra feature | ✅ | Solo nel service layer |
| `import` di `schemas.py` di un'altra feature | ❌ | Definire schemi minimal locali |
| `import` di `service.py` di un'altra feature | ❌ | Mai — usare il repository direttamente |
| `relationship()` con `lazy="noload"` in `models.py` | ✅ | Caricamento esplicito nel service |
| `relationship()` con lazy loading automatico | ❌ | Causa query N+1 e dipendenze implicite |

> **Perché non importare gli schemi da un'altra feature?** Se `TurnoResponse` importa `OperaioResponse` da `operai/schemas.py`, qualsiasi modifica a `OperaioResponse` (aggiungere un campo, cambiare un tipo) ha effetti inattesi su `turni`. Gli schemi minimal locali sono intenzionalmente minimali — espongono solo i campi che `turni` effettivamente usa.

---

## 🔄 Flusso di una Request

Esempio: `GET /api/v1/operai/42`

```
Client
  │
  ▼
main.py → create_app()
  │
  ▼
Middleware (logging strutturato, CORS, request ID)
  │
  ▼
src/api/router.py  →  include_router(operai_router)
  │
  ▼
features/operai/router.py  →  async get_operaio(operaio_id=42)
  │  Depends(get_current_user) → verifica token Firebase
  │  Depends(get_operaio_service) → inietta OperaioService + Redis
  │
  ▼
features/operai/service.py  →  await get_operaio(42)
  │  lancia NotFoundError se non esiste
  │
  ▼
features/operai/repository.py  →  await get_by_id(42)
  │  esegue query SQLAlchemy async
  │
  ▼
PostgreSQL  →  SELECT * FROM operai WHERE id = 42
  │
  ▼  (risposta risale i layer)
  │
OperaioResponse (serializzazione Pydantic)
  │
  ▼
Client  ←  HTTP 200 { "id": 42, "nome": "...", ... }
```

Se il service lancia `NotFoundError`, l'exception handler globale intercetta e risponde con `HTTP 404` — il router non gestisce mai l'eccezione direttamente.

---

## 📏 Regole e Convenzioni

### Regola delle dipendenze (Import Rule)

```
router.py → service.py → repository.py → models.py
               ↓               ↓               ↓
           core/           shared/         shared/models/
           shared/         config/
```

- Il **router** importa solo service, schemas della feature, dependencies, `core/`, e `shared/schemas/`
- Il **service** importa solo repository, models, schemas della feature, `core/exceptions`, `shared/`, e (solo se necessario) repository di altre feature
- Il **repository** importa solo models della feature, `config/database`, e `shared/models/`
- **Nessuna feature** importa schemi o service da un'altra feature
- Se serve logica di dominio condivisa tra feature → va in `shared/`
- Se serve infrastruttura HTTP condivisa → va in `core/`
- Per relazioni cross-feature → vedi sezione dedicata

### Naming Conventions

| Tipo | Convention | Esempio |
|---|---|---|
| File Python | snake_case | `operaio_service.py` |
| Classi | PascalCase | `OperaioService`, `OperaioRepository` |
| Funzioni / metodi | snake_case | `get_operaio`, `crea_operaio` |
| Schemi Pydantic | `<Entità><Azione>` | `OperaioCreate`, `OperaioResponse` |
| Eccezioni custom | PascalCase + `Error` | `NotFoundError`, `ConflictError` |
| Tabelle DB | snake_case plurale | `operai`, `cantieri`, `turni_lavoro` |
| Variabili d'ambiente | SCREAMING_SNAKE_CASE | `DATABASE_URL`, `FIREBASE_PROJECT_ID` |
| Endpoint URL | kebab-case plurale | `/operai`, `/cantieri`, `/turni-lavoro` |
| Cache key | `{entità}:{id}` | `operaio:42`, `cantiere:7` |
| Log event | `{entità}.{azione}.{esito}` | `operaio.crea.ok`, `auth.token.invalid` |

### Gestione degli errori

Il backend usa una gerarchia di eccezioni custom definita in `core/exceptions.py` invece di lanciare `HTTPException` nei service. Il mapping da eccezione ad HTTP status code è centralizzato in `core/exception_handlers.py`.

| Eccezione | HTTP Status |
|---|---|
| `NotFoundError` | 404 Not Found |
| `ForbiddenError` | 403 Forbidden |
| `ConflictError` | 409 Conflict |
| `ValidationError` | 422 Unprocessable Entity |
| `AppError` (base) | 500 Internal Server Error |

### Variabili d'Ambiente

Tutte le variabili sono definite in `src/config/settings.py`. Non accedere mai direttamente a `os.environ` fuori da questo file. Non esiste una `DATABASE_URL` con password in chiaro — le credenziali DB sono variabili separate usate dal Cloud SQL Connector.

```bash
# .env.development — committare SOLO .env.example, mai questo file

# ── Google Cloud ────────────────────────────────────────────────
PROJECT_ID=my-project-dev
INSTANCE_CONNECTION_NAME=my-project-dev:europe-west1:my-db-dev

# ── Database (Cloud SQL dev — modalità default) ──────────────────
DB_USER=backend_user
DB_PASS=la_password_del_db_dev
DB_NAME=mydb_dev

# ── Database locale (opzionale) ──────────────────────────────────
# Decommentare per usare un PostgreSQL locale invece di Cloud SQL dev.
# Creare prima il DB: createdb mydb_local
# Applicare le migrazioni: alembic upgrade head
# Commentare di nuovo per tornare a Cloud SQL dev.
# LOCAL_DB_URL=postgresql+asyncpg://postgres:postgres@localhost:5432/mydb_local

# ── Firebase ─────────────────────────────────────────────────────
FIREBASE_CREDENTIALS_JSON=/path/to/firebase-dev-service-account.json

# ── App ──────────────────────────────────────────────────────────
ENVIRONMENT=development
ALLOWED_ORIGINS=["http://localhost:5173"]
```

Su Cloud Run le stesse variabili sono iniettate da **Google Secret Manager** al runtime. `LOCAL_DB_URL` non va mai impostata su Cloud Run — il Connector è l'unica strategia di connessione ammessa fuori dallo sviluppo locale.

### Quando creare una nuova Feature

Creare una nuova cartella in `src/features/` quando si aggiunge un nuovo dominio funzionale con almeno una tabella nel DB e un set di endpoint dedicati. La struttura dei 6 file (`models`, `schemas`, `repository`, `service`, `router`, `dependencies`) è sempre la stessa.

Se un'entità è strettamente accessoria a una feature esistente (es. `TelefonoOperaio` che esiste solo in funzione di `Operaio`), può stare dentro la stessa feature come modello aggiuntivo invece di diventare una feature separata.

Se un modello, uno schema o una funzione serve a **due o più feature**, va in `shared/` — ma solo se è infrastruttura pura senza business logic. Se è logica di dominio condivisa, valuta se creare una terza feature.
