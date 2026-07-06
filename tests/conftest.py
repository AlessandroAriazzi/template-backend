import os

# Env di default per l'import offline (settings ha validazione per-provider).
# Impostato prima di qualsiasi import da `src`. I test di integrazione che
# aprono una connessione reale richiedono comunque un DB raggiungibile.
os.environ.setdefault("CLOUD_PROVIDER", "local")
os.environ.setdefault(
    "DATABASE_URL", "postgresql+asyncpg://postgres:postgres@localhost:5432/app_test"
)
os.environ.setdefault("LOCAL_JWT_SECRET", "test-secret-do-not-use-in-prod")

from unittest.mock import AsyncMock, MagicMock

import pytest
import pytest_asyncio
from httpx import ASGITransport, AsyncClient
from sqlalchemy.ext.asyncio import AsyncSession

from src.app import create_app
from src.config.database import engine, get_db
from src.core.dependencies import get_current_user

app = create_app()

MOCK_USER = {"uid": "test-uid-123", "email": "test@example.com", "email_verified": True}


@pytest_asyncio.fixture(scope="session")
async def db_engine():
    yield engine
    await engine.dispose()


@pytest_asyncio.fixture
async def db(db_engine):
    async with db_engine.connect() as conn:
        transaction = await conn.begin()
        session = AsyncSession(bind=conn)
        yield session
        await session.close()
        await transaction.rollback()


@pytest_asyncio.fixture
async def client(db):
    app.dependency_overrides[get_db] = lambda: db
    app.dependency_overrides[get_current_user] = lambda: MOCK_USER
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        yield ac
    app.dependency_overrides.clear()


# --- CI fixtures (no Cloud SQL required) ---


@pytest.fixture
def mock_db():
    session = MagicMock(spec=AsyncSession)
    session.execute = AsyncMock()
    session.commit = AsyncMock()
    session.rollback = AsyncMock()
    session.close = AsyncMock()
    return session


@pytest_asyncio.fixture
async def client_ci(mock_db):
    app.dependency_overrides[get_db] = lambda: mock_db
    app.dependency_overrides[get_current_user] = lambda: MOCK_USER
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as ac:
        yield ac
    app.dependency_overrides.clear()
