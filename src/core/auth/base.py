from typing import Any, Protocol, runtime_checkable


@runtime_checkable
class AuthProvider(Protocol):
    """Interfaccia comune a tutti i provider di autenticazione.

    Un provider verifica un bearer token e restituisce i claims **normalizzati**
    nella forma attesa dal dominio (`src/features/auth`):

        {"uid": str, "email": str | None, "name": str | None,
         "email_verified": bool, ...}

    Chiavi extra provider-specifiche possono essere incluse ma il dominio usa
    solo quelle normalizzate.
    """

    def initialize(self) -> None:
        """Init opzionale eseguito all'avvio (es. SDK). Default: no-op."""
        ...

    def verify(self, token: str) -> dict[str, Any]:
        """Verifica il token e ritorna i claims normalizzati.

        Solleva `UnauthorizedError` se il token è invalido/scaduto.
        """
        ...
