"""End-to-end della catena auth reale (nessun DB, nessun override).

Token dev HS256 → get_current_user → factory → LocalProvider → AuthService → /me.
Verifica che con CLOUD_PROVIDER=local il flusso completo funzioni senza cloud.
"""

import time

import pytest
from httpx import ASGITransport, AsyncClient
from jose import jwt

from src.app import create_app
from src.config.settings import settings

app = create_app()


def _dev_token() -> str:
    now = int(time.time())
    payload = {
        "sub": "local-user-9",
        "email": "local@example.com",
        "name": "Local User",
        "email_verified": True,
        "iss": settings.LOCAL_JWT_ISSUER,
        "aud": settings.LOCAL_JWT_AUDIENCE,
        "iat": now,
        "exp": now + 3600,
    }
    assert settings.LOCAL_JWT_SECRET is not None
    return jwt.encode(payload, settings.LOCAL_JWT_SECRET, algorithm="HS256")


@pytest.mark.asyncio
async def test_me_with_real_local_provider() -> None:
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        resp = await ac.get(
            "/api/v1/auth/me",
            headers={"Authorization": f"Bearer {_dev_token()}"},
        )
    assert resp.status_code == 200
    data = resp.json()
    assert data["uid"] == "local-user-9"
    assert data["email"] == "local@example.com"


@pytest.mark.asyncio
async def test_me_rejects_garbage_token() -> None:
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        resp = await ac.get("/api/v1/auth/me", headers={"Authorization": "Bearer not-a-jwt"})
    assert resp.status_code == 401
