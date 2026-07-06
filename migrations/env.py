import importlib
import importlib.util
import pkgutil
from logging.config import fileConfig

from alembic import context
from sqlalchemy import engine_from_config, pool

import src.features
from src.config.settings import settings
from src.shared.models.base import Base


def _import_feature_models() -> None:
    """Importa ogni src/features/*/models.py così l'autogenerate vede tutte le tabelle.

    Evita l'import manuale per ogni feature: aggiungere una feature con un models.py è
    sufficiente. Le feature senza models.py (es. auth) sono semplicemente saltate.
    """
    for mod in pkgutil.iter_modules(src.features.__path__, "src.features."):
        if mod.ispkg:
            models_mod = f"{mod.name}.models"
            if importlib.util.find_spec(models_mod) is not None:
                importlib.import_module(models_mod)


_import_feature_models()

config = context.config
fileConfig(config.config_file_name)

target_metadata = Base.metadata


def _get_sync_url() -> str:
    if settings.database_url:
        # Migrazioni sincrone: psycopg2 al posto di asyncpg (local/aws/azure/on-prem)
        return settings.database_url.replace(
            "postgresql+asyncpg://", "postgresql+psycopg2://"
        )

    # GCP: Cloud SQL Connector sincrono con pg8000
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
            compare_type=True,
            compare_server_default=True,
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
            context.configure(
                connection=connection,
                target_metadata=target_metadata,
                compare_type=True,
                compare_server_default=True,
            )
            with context.begin_transaction():
                context.run_migrations()
    else:
        # Cloud SQL Connector sincrono
        _, getconn = sync_url
        from sqlalchemy import create_engine

        engine = create_engine("postgresql+pg8000://", creator=getconn, poolclass=pool.NullPool)
        with engine.connect() as connection:
            context.configure(
                connection=connection,
                target_metadata=target_metadata,
                compare_type=True,
                compare_server_default=True,
            )
            with context.begin_transaction():
                context.run_migrations()


if context.is_offline_mode():
    run_migrations_offline()
else:
    run_migrations_online()