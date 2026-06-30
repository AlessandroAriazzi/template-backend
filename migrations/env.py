import os
from logging.config import fileConfig

from alembic import context
from sqlalchemy import engine_from_config, pool

from src.config.settings import settings
from src.shared.models.base import Base

# Import tutti i modelli per l'autogenerate
from src.features.items.models import Item  # noqa: F401

config = context.config
fileConfig(config.config_file_name)

target_metadata = Base.metadata


def _get_sync_url() -> str:
    if settings.LOCAL_DB_URL:
        # Sostituisce asyncpg con psycopg2 per le migrazioni sincrone
        return settings.LOCAL_DB_URL.replace(
            "postgresql+asyncpg://", "postgresql+psycopg2://"
        )

    # Cloud SQL Connector sincrono con pg8000
    from google.cloud.sql.connector import Connector, IPTypes

    connector = Connector()

    def getconn():
        ip_type = IPTypes.PRIVATE if settings.is_production() else IPTypes.PUBLIC
        return connector.connect(
            settings.INSTANCE_CONNECTION_NAME,
            "pg8000",
            user=settings.DB_USER,
            password=settings.DB_PASS,
            db=settings.DB_NAME,
            ip_type=ip_type,
        )

    return None, getconn  # type: ignore[return-value]


def run_migrations_offline() -> None:
    url = _get_sync_url()
    if isinstance(url, str):
        context.configure(
            url=url,
            target_metadata=target_metadata,
            literal_binds=True,
            dialect_opts={"paramstyle": "named"},
        )
        with context.begin_transaction():
            context.run_migrations()
    else:
        raise RuntimeError("Offline mode non supportato con Cloud SQL Connector")


def run_migrations_online() -> None:
    sync_url = _get_sync_url()

    if isinstance(sync_url, str):
        connectable = engine_from_config(
            {"sqlalchemy.url": sync_url},
            prefix="sqlalchemy.",
            poolclass=pool.NullPool,
        )
        with connectable.connect() as connection:
            context.configure(connection=connection, target_metadata=target_metadata)
            with context.begin_transaction():
                context.run_migrations()
    else:
        # Cloud SQL Connector sincrono
        _, getconn = sync_url
        from sqlalchemy import create_engine

        engine = create_engine("postgresql+pg8000://", creator=getconn, poolclass=pool.NullPool)
        with engine.connect() as connection:
            context.configure(connection=connection, target_metadata=target_metadata)
            with context.begin_transaction():
                context.run_migrations()


if context.is_offline_mode():
    run_migrations_offline()
else:
    run_migrations_online()