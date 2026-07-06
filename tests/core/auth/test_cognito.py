"""Test offline del CognitoProvider (AWS). JWKS/verify mockati.

File provider-specific: l'eject verso un provider != aws lo rimuove per intero.
"""

from unittest.mock import patch

import pytest

from src.core.auth.cognito import CognitoProvider
from src.core.exceptions import UnauthorizedError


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
