from collections.abc import AsyncGenerator

import asyncpg
from google.cloud.sql.connector import Connector, IPTypes
from sqlalchemy.ext.asyncio import (
    AsyncEngine,
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)

from src.config.settings import settings


def _build_engine() -> AsyncEngine:
    if settings.LOCAL_DB_URL:
        # Modalità opzionale: PostgreSQL locale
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
        if settings.is_production() and not settings.DB_PASS:
            # IAM DB Auth: il token IAM viene gestito automaticamente dal Connector.
            # DB_USER = email SA troncata (es. sa-name@project-id.iam), nessuna password.
            # Usato dal Cloud Run service in prod.
            return await connector.connect_async(
                settings.INSTANCE_CONNECTION_NAME,
                "asyncpg",
                user=settings.DB_USER,
                db=settings.DB_NAME,
                ip_type=ip_type,
                enable_iam_auth=True,
            )
        # Dev oppure prod con password (es. migration job con db_owner).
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
