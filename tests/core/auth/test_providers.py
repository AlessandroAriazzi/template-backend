"""Test offline dei provider di autenticazione.

Nessuna rete: JWKS/discovery mockati, firebase-admin mockato, HS256 in-process.
"""

import time
from unittest.mock import MagicMock, patch

import pytest
from jose import jwt

from src.core.auth.cognito import CognitoProvider
from src.core.auth.entra import EntraProvider
from src.core.auth.local import LocalProvider
from src.core.exceptions import UnauthorizedError

# --- LocalProvider (HS256 round-trip) ---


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


# --- CognitoProvider (JWKS + verify_jwks_token mockati) ---


def test_cognito_normalizes_and_checks_token_use() -> None:
    provider = CognitoProvider()
    fake_claims = {
        "sub": "cognito-sub",
        "email": "a@b.com",
        "email_verified": True,
        "token_use": "id",
        "name": "Alice",
    }
    with patch("src.core.auth.cognito.verify_jwks_token", return_value=fake_claims):
        claims = provider.verify("token")
    assert claims["uid"] == "cognito-sub"
    assert claims["email"] == "a@b.com"
    assert claims["name"] == "Alice"


def test_cognito_rejects_access_token() -> None:
    provider = CognitoProvider()
    with (
        patch(
            "src.core.auth.cognito.verify_jwks_token",
            return_value={"sub": "x", "token_use": "access"},
        ),
        pytest.raises(UnauthorizedError),
    ):
        provider.verify("token")


# --- EntraProvider (discovery + verify mockati) ---


def test_entra_normalizes_oid() -> None:
    provider = EntraProvider()
    fake_jwks = MagicMock()
    with (
        patch.object(provider, "_ensure_discovered", return_value=("issuer", fake_jwks)),
        patch(
            "src.core.auth.entra.verify_jwks_token",
            return_value={"oid": "entra-oid", "email": "c@d.com", "name": "Carol"},
        ),
    ):
        claims = provider.verify("token")
    assert claims["uid"] == "entra-oid"
    assert claims["email"] == "c@d.com"


def test_entra_missing_subject() -> None:
    provider = EntraProvider()
    fake_jwks = MagicMock()
    with (
        patch.object(provider, "_ensure_discovered", return_value=("issuer", fake_jwks)),
        patch("src.core.auth.entra.verify_jwks_token", return_value={"email": "c@d.com"}),
        pytest.raises(UnauthorizedError),
    ):
        provider.verify("token")
