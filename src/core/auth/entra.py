from typing import Any

import httpx
import structlog

from src.config.settings import settings
from src.core.auth.jwks import JWKSCache, verify_jwks_token
from src.core.exceptions import UnauthorizedError

logger = structlog.get_logger()


class EntraProvider:
    """Auth provider Azure basato su Microsoft Entra External ID (CIAM).

    Verifica i JWT via JWKS ricavate dall'OIDC discovery document. Nessun SDK
    Azure richiesto.
    """

    def __init__(self) -> None:
        self._authority = self._build_authority()
        self._audience = settings.AZURE_CLIENT_ID or ""
        # Discovery lazy: la rete parte alla prima verifica, non a import-time.
        self._issuer: str | None = None
        self._jwks: JWKSCache | None = None

    def _build_authority(self) -> str:
        if settings.AZURE_AUTHORITY:
            return settings.AZURE_AUTHORITY.rstrip("/")
        tenant = settings.AZURE_TENANT_ID or ""
        # Entra External ID: tenant come "<name>.ciamlogin.com"; il GUID funziona
        # con l'endpoint v2.0 standard.
        if "." in tenant:
            return f"https://{tenant}/{tenant}/v2.0"
        return f"https://login.microsoftonline.com/{tenant}/v2.0"

    def _ensure_discovered(self) -> tuple[str, JWKSCache]:
        if self._issuer is None or self._jwks is None:
            url = f"{self._authority}/.well-known/openid-configuration"
            resp = httpx.get(url, timeout=10.0)
            resp.raise_for_status()
            doc = resp.json()
            self._issuer = doc["issuer"]
            self._jwks = JWKSCache(doc["jwks_uri"])
        return self._issuer, self._jwks

    def initialize(self) -> None:
        return None

    def verify(self, token: str) -> dict[str, Any]:
        issuer, jwks = self._ensure_discovered()
        claims = verify_jwks_token(
            token,
            jwks,
            issuer=issuer,
            audience=self._audience,
        )

        uid = claims.get("oid") or claims.get("sub")
        if not uid:
            logger.warning("auth.token.invalid", provider="entra", reason="no_subject")
            raise UnauthorizedError(message="Token privo di subject", code="AUTH_TOKEN_INVALID")

        return {
            "uid": uid,
            "email": claims.get("email") or claims.get("preferred_username"),
            "name": claims.get("name"),
            "email_verified": bool(claims.get("email_verified", False)),
            **claims,
        }
