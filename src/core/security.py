import structlog
from firebase_admin import auth
from firebase_admin.auth import ExpiredIdTokenError, InvalidIdTokenError, RevokedIdTokenError

from src.core.exceptions import UnauthorizedError

logger = structlog.get_logger()


def verify_firebase_token(token: str) -> dict:
    try:
        decoded = auth.verify_id_token(token, check_revoked=True)
        return decoded
    except (InvalidIdTokenError, ExpiredIdTokenError, RevokedIdTokenError) as e:
        logger.warning("auth.token.invalid", error=str(e))
        raise UnauthorizedError(message="Token non valido o scaduto", code="AUTH_TOKEN_INVALID")
    except Exception as e:
        logger.error("auth.token.error", error=str(e))
        raise UnauthorizedError(message="Errore verifica token", code="AUTH_ERROR")
