from typing import Any

import structlog

from src.config.settings import settings
from src.core.auth.jwks import JWKSCache, verify_jwks_token
from src.core.exceptions import UnauthorizedError

logger = structlog.get_logger()


class CognitoProvider:
    """Auth provider AWS basato su Amazon Cognito.

    Verifica gli ID token (JWT RS256) contro il JWKS del user pool. Nessun SDK
    AWS richiesto: la verifica è pura crittografia su chiavi pubbliche.
    """

    def __init__(self) -> None:
        region = settings.AWS_REGION
        pool_id = settings.COGNITO_USER_POOL_ID
        self._issuer = f"https://cognito-idp.{region}.amazonaws.com/{pool_id}"
        self._audience = settings.COGNITO_CLIENT_ID or ""
        self._jwks = JWKSCache(f"{self._issuer}/.well-known/jwks.json")

    def initialize(self) -> None:
        return None

    def verify(self, token: str) -> dict[str, Any]:
        claims = verify_jwks_token(
            token,
            self._jwks,
            issuer=self._issuer,
            audience=self._audience,
        )

        # Gli ID token hanno token_use="id"; gli access token ("access") non
        # contengono i claim di profilo e non vanno accettati qui.
        if claims.get("token_use") != "id":
            logger.warning("auth.token.invalid", provider="cognito", reason="token_use")
            raise UnauthorizedError(message="Tipo di token non valido", code="AUTH_TOKEN_INVALID")

        return {
            "uid": claims["sub"],
            "email": claims.get("email"),
            "name": claims.get("name") or claims.get("cognito:username"),
            "email_verified": bool(claims.get("email_verified", False)),
            **claims,
        }
