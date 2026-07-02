from typing import Any

import structlog
from jose import jwt
from jose.exceptions import ExpiredSignatureError, JWTError

from src.config.settings import settings
from src.core.exceptions import UnauthorizedError

logger = structlog.get_logger()


class LocalProvider:
    """Auth provider per sviluppo locale / on-prem senza IdP cloud.

    Verifica JWT simmetrici (HS256) firmati con LOCAL_JWT_SECRET. I token di
    test si generano con `scripts/make_dev_token.py`. Non usare in produzione
    cloud: è pensato per ambienti self-hosted dove l'IdP è esterno o assente.
    """

    def __init__(self) -> None:
        self._secret = settings.LOCAL_JWT_SECRET or ""
        self._algorithm = settings.LOCAL_JWT_ALGORITHM
        self._issuer = settings.LOCAL_JWT_ISSUER
        self._audience = settings.LOCAL_JWT_AUDIENCE

    def initialize(self) -> None:
        return None

    def verify(self, token: str) -> dict[str, Any]:
        try:
            claims: dict[str, Any] = jwt.decode(
                token,
                self._secret,
                algorithms=[self._algorithm],
                issuer=self._issuer,
                audience=self._audience,
            )
        except ExpiredSignatureError as e:
            raise UnauthorizedError(message="Token scaduto", code="AUTH_TOKEN_INVALID") from e
        except JWTError as e:
            logger.warning("auth.token.invalid", provider="local", error=str(e))
            raise UnauthorizedError(message="Token non valido", code="AUTH_TOKEN_INVALID") from e

        uid = claims.get("sub") or claims.get("uid")
        if not uid:
            raise UnauthorizedError(message="Token privo di subject", code="AUTH_TOKEN_INVALID")

        return {
            "uid": uid,
            "email": claims.get("email"),
            "name": claims.get("name"),
            "email_verified": bool(claims.get("email_verified", False)),
            **claims,
        }
