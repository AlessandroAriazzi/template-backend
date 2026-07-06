from typing import Any

from fastapi import Depends
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from src.core.auth import get_auth_provider

bearer_scheme = HTTPBearer()


def get_current_user(
    credentials: HTTPAuthorizationCredentials = Depends(bearer_scheme),
) -> dict[str, Any]:
    """Verifica il bearer token col provider attivo e ritorna i claims normalizzati."""
    return get_auth_provider().verify(credentials.credentials)
