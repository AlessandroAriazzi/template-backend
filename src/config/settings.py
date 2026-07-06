import os
from functools import lru_cache
from typing import Literal

from pydantic import model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

CloudProvider = Literal["gcp", "aws", "azure", "local"]


class Settings(BaseSettings):
    # --- Selettore cloud ---
    # Guida la scelta dell'auth provider e della strategia di connessione DB.
    # Il backend è svincolato dal cloud: "local" gira ovunque (dev/on-prem).
    CLOUD_PROVIDER: CloudProvider = "local"

    # --- Database (comune) ---
    # Connection string standard asyncpg, usata da tutti i provider tranne il
    # path Cloud SQL Connector di GCP (che la costruisce dal Connector).
    # Es. postgresql+asyncpg://user:pass@host:5432/dbname
    DATABASE_URL: str | None = None

    # Alias retro-compatibile: se impostato viene usato come DATABASE_URL.
    LOCAL_DB_URL: str | None = None

    # >>> provider:gcp
    # --- GCP (opzionali: richiesti solo se CLOUD_PROVIDER=gcp) ---
    PROJECT_ID: str | None = None
    INSTANCE_CONNECTION_NAME: str | None = None  # es. project:region:sqldb-app-dev
    DB_USER: str | None = None
    DB_PASS: str | None = None  # Non richiesto in prod con IAM DB Auth
    DB_NAME: str | None = None
    # Path al JSON del service account Firebase (solo locale). Su Cloud Run: ADC.
    FIREBASE_CREDENTIALS_JSON: str | None = None
    # <<< provider:gcp

    # >>> provider:aws
    # --- AWS (richiesti se CLOUD_PROVIDER=aws) ---
    AWS_REGION: str | None = None
    COGNITO_USER_POOL_ID: str | None = None
    COGNITO_CLIENT_ID: str | None = None  # audience atteso nel token
    # <<< provider:aws

    # >>> provider:azure
    # --- Azure (richiesti se CLOUD_PROVIDER=azure) ---
    # Entra External ID (CIAM). AZURE_TENANT_ID può essere il GUID del tenant
    # oppure il nome del tenant External ID (es. "contoso").
    AZURE_TENANT_ID: str | None = None
    AZURE_CLIENT_ID: str | None = None  # audience atteso nel token
    # Override opzionale dell'issuer/authority OIDC (per External ID / B2C custom).
    AZURE_AUTHORITY: str | None = None
    # <<< provider:azure

    # >>> provider:local
    # --- Local / on-prem (richiesti se CLOUD_PROVIDER=local) ---
    # Segreto per firmare/verificare i JWT di sviluppo (HS256).
    LOCAL_JWT_SECRET: str | None = None
    LOCAL_JWT_ALGORITHM: str = "HS256"
    LOCAL_JWT_ISSUER: str = "local-dev"
    LOCAL_JWT_AUDIENCE: str = "local-dev"
    # <<< provider:local

    # --- App ---
    ENVIRONMENT: Literal["development", "production"] = "development"
    ALLOWED_ORIGINS: list[str] = [
        "http://localhost:5173",
        "http://localhost:3000",
        "http://localhost:8080",
    ]

    model_config = SettingsConfigDict(
        env_file=os.getenv("ENV_FILE", ".env.development"),
        case_sensitive=True,
        extra="ignore",
    )

    def is_production(self) -> bool:
        return self.ENVIRONMENT.lower() == "production"

    def is_development(self) -> bool:
        return self.ENVIRONMENT.lower() == "development"

    @property
    def database_url(self) -> str | None:
        """URL DB effettivo, con fallback all'alias retro-compatibile LOCAL_DB_URL."""
        return self.DATABASE_URL or self.LOCAL_DB_URL

    @model_validator(mode="after")
    def _validate_provider_requirements(self) -> "Settings":
        """Verifica che le env richieste dal provider selezionato siano presenti.

        Fail-fast a import-time: un fork che sbaglia configurazione lo scopre subito.
        """
        provider = self.CLOUD_PROVIDER
        missing: list[str] = []

        # Rami provider indipendenti (standalone `if`, non `elif`) così l'eject
        # può rimuoverne uno qualsiasi senza rompere la catena.
        # >>> provider:gcp
        if provider == "gcp":
            # DB: o Cloud SQL Connector (INSTANCE_CONNECTION_NAME + DB_*) o DATABASE_URL.
            if not self.database_url:
                if not self.INSTANCE_CONNECTION_NAME:
                    missing.append("INSTANCE_CONNECTION_NAME (o DATABASE_URL)")
                if not self.DB_USER:
                    missing.append("DB_USER (o DATABASE_URL)")
                if not self.DB_NAME:
                    missing.append("DB_NAME (o DATABASE_URL)")
            if not self.PROJECT_ID:
                missing.append("PROJECT_ID")
        # <<< provider:gcp
        # >>> provider:aws
        if provider == "aws":
            if not self.database_url:
                missing.append("DATABASE_URL")
            if not self.AWS_REGION:
                missing.append("AWS_REGION")
            if not self.COGNITO_USER_POOL_ID:
                missing.append("COGNITO_USER_POOL_ID")
            if not self.COGNITO_CLIENT_ID:
                missing.append("COGNITO_CLIENT_ID")
        # <<< provider:aws
        # >>> provider:azure
        if provider == "azure":
            if not self.database_url:
                missing.append("DATABASE_URL")
            if not self.AZURE_TENANT_ID:
                missing.append("AZURE_TENANT_ID")
            if not self.AZURE_CLIENT_ID:
                missing.append("AZURE_CLIENT_ID")
        # <<< provider:azure
        # >>> provider:local
        if provider == "local":
            if not self.database_url:
                missing.append("DATABASE_URL")
            if not self.LOCAL_JWT_SECRET:
                missing.append("LOCAL_JWT_SECRET")
        # <<< provider:local

        if missing:
            raise ValueError(
                f"CLOUD_PROVIDER='{provider}' richiede le env var mancanti: {', '.join(missing)}."
            )
        return self


@lru_cache
def get_settings() -> Settings:
    return Settings()


settings = get_settings()
