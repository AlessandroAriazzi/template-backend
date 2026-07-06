"""Test offline dell'EntraProvider (Azure). Discovery/verify mockati.

File provider-specific: l'eject verso un provider != azure lo rimuove per intero.
"""

from unittest.mock import MagicMock, patch

import pytest

from src.core.auth.entra import EntraProvider
from src.core.exceptions import UnauthorizedError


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
