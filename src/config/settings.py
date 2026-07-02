import os
from functools import lru_cache
from typing import Literal

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    # --- Google Cloud ---
    PROJECT_ID: str
    INSTANCE_CONNECTION_NAME: str  # es. my-project:europe-west1:sqldb-my-app-dev

    # --- Database ---
    DB_USER: str
    DB_PASS: str | None = None  # Non richiesto in produzione (IAM DB Auth)
    DB_NAME: str

    # --- Database locale opzionale ---
    # Se impostato bypassa il Cloud SQL Connector (solo sviluppo offline).
    # Non impostare mai su Cloud Run.
    LOCAL_DB_URL: str | None = None

    # --- Firebase ---
    # Path al JSON del service account Firebase (solo locale).
    # Su Cloud Run omettere: ADC automatiche.
    FIREBASE_CREDENTIALS_JSON: str | None = None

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
    )

    def is_production(self) -> bool:
        return self.ENVIRONMENT.lower() == "production"

    def is_development(self) -> bool:
        return self.ENVIRONMENT.lower() == "development"


@lru_cache
def get_settings() -> Settings:
    return Settings()


settings = get_settings()
