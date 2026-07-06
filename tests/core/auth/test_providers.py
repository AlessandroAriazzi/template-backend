"""Test offline del LocalProvider (HS256 round-trip). Sempre presente.

I test dei provider cloud stanno in file separati (test_cognito.py = aws,
test_entra.py = azure) così l'eject li rimuove per intero senza toccare questo.
"""

import time

import pytest
from jose import jwt

from src.core.auth.local import LocalProvider
from src.core.exceptions import UnauthorizedError


def _mint_local(**overrides: object) -> str:
    payload: dict[str, object] = {
        "sub": "user-1",
        "email": "dev@example.com",
        "name": "Dev User",
        "email_verified": True,
        "iss": "local-dev",
        "aud": "local-dev",
        "exp": int(time.time()) + 3600,
    }
    payload.update(overrides)
    return jwt.encode(payload, "test-secret-do-not-use-in-prod", algorithm="HS256")


def test_local_verify_ok() -> None:
    claims = LocalProvider().verify(_mint_local())
    assert claims["uid"] == "user-1"
    assert claims["email"] == "dev@example.com"
    assert claims["name"] == "Dev User"
    assert claims["email_verified"] is True


def test_local_verify_bad_signature() -> None:
    token = jwt.encode(
        {"sub": "x", "iss": "local-dev", "aud": "local-dev", "exp": int(time.time()) + 60},
        "wrong-secret",
        algorithm="HS256",
    )
    with pytest.raises(UnauthorizedError):
        LocalProvider().verify(token)


def test_local_verify_expired() -> None:
    with pytest.raises(UnauthorizedError):
        LocalProvider().verify(_mint_local(exp=int(time.time()) - 10))


def test_local_verify_wrong_audience() -> None:
    with pytest.raises(UnauthorizedError):
        LocalProvider().verify(_mint_local(aud="other"))
