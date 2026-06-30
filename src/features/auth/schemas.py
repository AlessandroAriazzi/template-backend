from pydantic import BaseModel, ConfigDict


class TokenClaims(BaseModel):
    uid: str
    email: str | None = None
    name: str | None = None
    email_verified: bool = False

    model_config = ConfigDict(from_attributes=True)


class UserProfile(BaseModel):
    uid: str
    email: str | None = None
    display_name: str | None = None

    model_config = ConfigDict(from_attributes=True)
