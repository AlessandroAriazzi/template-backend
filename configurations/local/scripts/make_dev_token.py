#!/usr/bin/env python
"""Conia un JWT HS256 di sviluppo per LocalProvider (CLOUD_PROVIDER=local).

Uso:
    ENV_FILE=configurations/local/.env.local \\
        uv run python configurations/local/scripts/make_dev_token.py \\
        --uid user-1 --email dev@example.com --name "Dev User"

Il token è firmato con LOCAL_JWT_SECRET e usa issuer/audience dai settings, così
è accettato da `get_current_user`. Passalo come: Authorization: Bearer <token>.
"""

import argparse
import time

from jose import jwt

from src.config.settings import settings


def main() -> None:
    parser = argparse.ArgumentParser(description="Genera un dev JWT (HS256).")
    parser.add_argument("--uid", default="user-1", help="subject/uid")
    parser.add_argument("--email", default="dev@example.com")
    parser.add_argument("--name", default="Dev User")
    parser.add_argument("--ttl", type=int, default=3600, help="scadenza in secondi")
    args = parser.parse_args()

    if settings.CLOUD_PROVIDER != "local" or not settings.LOCAL_JWT_SECRET:
        raise SystemExit(
            "Richiede CLOUD_PROVIDER=local e LOCAL_JWT_SECRET impostati "
            "(usa ENV_FILE=configurations/local/.env.local)."
        )

    now = int(time.time())
    payload = {
        "sub": args.uid,
        "email": args.email,
        "name": args.name,
        "email_verified": True,
        "iss": settings.LOCAL_JWT_ISSUER,
        "aud": settings.LOCAL_JWT_AUDIENCE,
        "iat": now,
        "exp": now + args.ttl,
    }
    token = jwt.encode(
        payload, settings.LOCAL_JWT_SECRET, algorithm=settings.LOCAL_JWT_ALGORITHM
    )
    print(token)


if __name__ == "__main__":
    main()
