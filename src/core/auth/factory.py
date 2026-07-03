from functools import lru_cache

from src.config.settings import settings
from src.core.auth.base import AuthProvider


@lru_cache
def get_auth_provider() -> AuthProvider:
    """Restituisce il provider di auth per CLOUD_PROVIDER selezionato.

    Import lazy dei moduli provider: solo quello attivo (e le sue dipendenze
    cloud) viene importato. Un fork "local" non richiede firebase-admin ecc.
    """
    provider = settings.CLOUD_PROVIDER

    # >>> provider:gcp
    if provider == "gcp":
        from src.core.auth.firebase import FirebaseProvider

        return FirebaseProvider()
    # <<< provider:gcp
    # >>> provider:aws
    if provider == "aws":
        from src.core.auth.cognito import CognitoProvider

        return CognitoProvider()
    # <<< provider:aws
    # >>> provider:azure
    if provider == "azure":
        from src.core.auth.entra import EntraProvider

        return EntraProvider()
    # <<< provider:azure
    # >>> provider:local
    if provider == "local":
        from src.core.auth.local import LocalProvider

        return LocalProvider()
    # <<< provider:local

    raise RuntimeError(f"Unsupported CLOUD_PROVIDER: {provider}")
