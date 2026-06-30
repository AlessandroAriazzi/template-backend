import structlog

from src.features.auth.schemas import TokenClaims, UserProfile

logger = structlog.get_logger()


class AuthService:
    def get_profile(self, claims: dict) -> UserProfile:
        logger.info("auth.profile.get", uid=claims.get("uid"))
        return UserProfile(
            uid=claims["uid"],
            email=claims.get("email"),
            display_name=claims.get("name"),
        )

    def get_claims(self, claims: dict) -> TokenClaims:
        return TokenClaims(
            uid=claims["uid"],
            email=claims.get("email"),
            name=claims.get("name"),
            email_verified=claims.get("email_verified", False),
        )
