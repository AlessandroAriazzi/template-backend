import pytest
from unittest.mock import patch

from src.core.exceptions import UnauthorizedError
from src.core.security import verify_firebase_token


def test_verify_firebase_token_invalid():
    with patch("src.core.security.auth.verify_id_token", side_effect=Exception("invalid")):
        with pytest.raises(UnauthorizedError):
            verify_firebase_token("bad-token")