import os
from typing import Any

import structlog

from src.config.settings import settings
from src.core.exceptions import UnauthorizedError

logger = structlog.get_logger()


class FirebaseProvider:
    """Auth provider GCP basato su Firebase Authentication.

    Usa `firebase-admin` (importato lazy: richiesto solo con CLOUD_PROVIDER=gcp).
    I claims Firebase (uid/email/name/email_verified) sono già nel formato
    normalizzato atteso dal dominio.
    """

    def initialize(self) -> None:
        import firebase_admin
        from firebase_admin import credentials

        if firebase_admin._apps:
            return

        # Locale: file JSON service account. Cloud Run: ADC automatiche.
        cred_path = settings.FIREBASE_CREDENTIALS_JSON
        use_adc = cred_path is None or not os.path.exists(cred_path)
        if use_adc:
            firebase_admin.initialize_app()
        else:
            firebase_admin.initialize_app(credentials.Certificate(cred_path))

    def verify(self, token: str) -> dict[str, Any]:
        from firebase_admin import auth
        from firebase_admin.auth import (
            ExpiredIdTokenError,
            InvalidIdTokenError,
            RevokedIdTokenError,
        )

        try:
            decoded: dict[str, Any] = auth.verify_id_token(token, check_revoked=True)
        except (InvalidIdTokenError, ExpiredIdTokenError, RevokedIdTokenError) as e:
            logger.warning("auth.token.invalid", provider="firebase", error=str(e))
            raise UnauthorizedError(
                message="Token non valido o scaduto", code="AUTH_TOKEN_INVALID"
            ) from e
        except Exception as e:
            logger.error("auth.token.error", provider="firebase", error=str(e))
            raise UnauthorizedError(message="Errore verifica token", code="AUTH_ERROR") from e

        return {
            "uid": decoded["uid"],
            "email": decoded.get("email"),
            "name": decoded.get("name"),
            "email_verified": decoded.get("email_verified", False),
            **decoded,
        }
