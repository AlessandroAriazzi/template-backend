from typing import Any

from fastapi import APIRouter, Depends

from src.core.dependencies import get_current_user
from src.features.auth.dependencies import get_auth_service
from src.features.auth.schemas import UserProfile
from src.features.auth.service import AuthService

router = APIRouter(prefix="/auth", tags=["auth"])


@router.get("/me", response_model=UserProfile)
async def get_me(
    current_user: dict[str, Any] = Depends(get_current_user),
    service: AuthService = Depends(get_auth_service),
) -> UserProfile:
    return service.get_profile(current_user)
