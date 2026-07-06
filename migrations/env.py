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


def _sync_url_from_database_url() -> str:
    # Migrazioni sincrone: psycopg2 al posto di asyncpg (local/aws/azure/on-prem)
    assert settings.database_url is not None
    return settings.database_url.replace("postgresql+asyncpg://", "postgresql+psycopg2://")


def _configure_and_run(connection) -> None:
    context.configure(
        connection=connection,
        target_metadata=target_metadata,
        compare_type=True,
        compare_server_default=True,
    )
    with context.begin_transaction():
        context.run_migrations()


def run_migrations_offline() -> None:
    if settings.database_url:
        context.configure(
            url=_sync_url_from_database_url(),
            target_metadata=target_metadata,
            literal_binds=True,
            dialect_opts={"paramstyle": "named"},
            compare_type=True,
            compare_server_default=True,
        )
        with context.begin_transaction():
            context.run_migrations()
        return
    # >>> provider:gcp
    raise RuntimeError("Offline mode non supportato con Cloud SQL Connector (GCP)")
    # <<< provider:gcp


def run_migrations_online() -> None:
    if settings.database_url:
        connectable = engine_from_config(
            {"sqlalchemy.url": _sync_url_from_database_url()},
            prefix="sqlalchemy.",
            poolclass=pool.NullPool,
        )
        with connectable.connect() as connection:
            _configure_and_run(connection)
        return
    # >>> provider:gcp
    # GCP: Cloud SQL Connector sincrono con pg8000
    from google.cloud.sql.connector import Connector, IPTypes
    from sqlalchemy import create_engine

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

    engine = create_engine("postgresql+pg8000://", creator=getconn, poolclass=pool.NullPool)
    with engine.connect() as connection:
        _configure_and_run(connection)
    # <<< provider:gcp


if context.is_offline_mode():
    run_migrations_offline()
else:
    run_migrations_online()