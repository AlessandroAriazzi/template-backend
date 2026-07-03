from collections.abc import AsyncGenerator

from sqlalchemy.ext.asyncio import (
    AsyncEngine,
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)

from src.config.settings import settings


# >>> provider:gcp
def _build_gcp_engine() -> AsyncEngine:
    """Engine GCP via Cloud SQL Connector (import lazy: solo con provider=gcp)."""
    import asyncpg
    from google.cloud.sql.connector import Connector, IPTypes

    # Garantiti presenti dalla validazione settings per provider=gcp senza DATABASE_URL.
    instance = settings.INSTANCE_CONNECTION_NAME
    db_user = settings.DB_USER
    db_name = settings.DB_NAME
    if not (instance and db_user and db_name):
        raise RuntimeError(
            "GCP Cloud SQL Connector richiede INSTANCE_CONNECTION_NAME, DB_USER, DB_NAME."
        )

    connector = Connector()

    async def getconn() -> "asyncpg.Connection":
        ip_type = IPTypes.PRIVATE if settings.is_production() else IPTypes.PUBLIC
        if settings.is_production() and not settings.DB_PASS:
            # IAM DB Auth: token gestito dal Connector. DB_USER = email SA troncata.
            return await connector.connect_async(
                instance,
                "asyncpg",
                user=db_user,
                db=db_name,
                ip_type=ip_type,
                enable_iam_auth=True,
            )
        return await connector.connect_async(
            instance,
            "asyncpg",
            user=db_user,
            password=settings.DB_PASS,
            db=db_name,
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


# <<< provider:gcp


def _build_engine() -> AsyncEngine:
    """Costruisce l'engine async in base al provider.

    - DATABASE_URL impostato → connection string standard (local/aws/azure/on-prem).
    - provider gcp senza DATABASE_URL → Cloud SQL Connector.
    """
    db_url = settings.database_url
    if db_url:
        return create_async_engine(
            db_url,
            pool_size=5,
            max_overflow=2,
            pool_pre_ping=True,
        )

    # >>> provider:gcp
    if settings.CLOUD_PROVIDER == "gcp":
        return _build_gcp_engine()
    # <<< provider:gcp

    raise RuntimeError(
        f"DATABASE_URL non impostato e CLOUD_PROVIDER='{settings.CLOUD_PROVIDER}' "
        "non supporta una connessione senza URL."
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
