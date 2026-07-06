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

    if provider == "gcp":
        from src.core.auth.firebase import FirebaseProvider

        return FirebaseProvider()
    if provider == "aws":
        from src.core.auth.cognito import CognitoProvider

        return CognitoProvider()
    if provider == "azure":
        from src.core.auth.entra import EntraProvider

        return EntraProvider()

    from src.core.auth.local import LocalProvider

    return LocalProvider()
