import threading
import time
from typing import Any

import httpx
import structlog
from jose import jwt
from jose.exceptions import ExpiredSignatureError, JWTError

from src.core.exceptions import UnauthorizedError

logger = structlog.get_logger()

_JWKS_TTL_SECONDS = 3600


class JWKSCache:
    """Cache in-memory delle chiavi pubbliche JWKS con TTL e refresh on-miss.

    Thread-safe. Se un `kid` non è presente, forza un refresh (rotazione chiavi).
    """

    def __init__(self, jwks_uri: str, ttl_seconds: int = _JWKS_TTL_SECONDS) -> None:
        self._jwks_uri = jwks_uri
        self._ttl = ttl_seconds
        self._keys: dict[str, dict[str, Any]] = {}
        self._fetched_at: float = 0.0
        self._lock = threading.Lock()

    def _refresh(self) -> None:
        resp = httpx.get(self._jwks_uri, timeout=10.0)
        resp.raise_for_status()
        keys = resp.json().get("keys", [])
        self._keys = {k["kid"]: k for k in keys if "kid" in k}
        self._fetched_at = time.monotonic()

    def get_key(self, kid: str) -> dict[str, Any]:
        with self._lock:
            expired = (time.monotonic() - self._fetched_at) > self._ttl
            if kid not in self._keys or expired:
                self._refresh()
            key = self._keys.get(kid)
            if key is None:
                raise UnauthorizedError(
                    message="Chiave di firma del token sconosciuta",
                    code="AUTH_TOKEN_INVALID",
                )
            return key


def verify_jwks_token(
    token: str,
    jwks: JWKSCache,
    *,
    issuer: str,
    audience: str,
    algorithms: tuple[str, ...] = ("RS256",),
    access_token: bool = False,
) -> dict[str, Any]:
    """Verifica firma + claims standard (exp/iss/aud) di un JWT via JWKS.

    `access_token=True` salta la verifica dell'audience (gli access token OAuth2
    portano l'audience nel claim `aud` che può differire dal client_id; in quel
    caso l'audience va validato separatamente dal chiamante).
    """
    try:
        header = jwt.get_unverified_header(token)
    except JWTError as e:
        raise UnauthorizedError(message="Token malformato", code="AUTH_TOKEN_INVALID") from e

    kid = header.get("kid")
    if not kid:
        raise UnauthorizedError(message="Token privo di 'kid'", code="AUTH_TOKEN_INVALID")

    key = jwks.get_key(kid)
    options = {"verify_aud": not access_token}
    try:
        claims: dict[str, Any] = jwt.decode(
            token,
            key,
            algorithms=list(algorithms),
            issuer=issuer,
            audience=None if access_token else audience,
            options=options,
        )
    except ExpiredSignatureError as e:
        raise UnauthorizedError(message="Token scaduto", code="AUTH_TOKEN_INVALID") from e
    except JWTError as e:
        logger.warning("auth.token.invalid", error=str(e))
        raise UnauthorizedError(message="Token non valido", code="AUTH_TOKEN_INVALID") from e

    return claims


__all__ = ["JWKSCache", "verify_jwks_token"]
