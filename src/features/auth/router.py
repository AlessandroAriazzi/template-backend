from fastapi import APIRouter, Depends

from src.core.dependencies import get_current_user
from src.features.auth.schemas import UserProfile
from src.features.auth.service import AuthService

router = APIRouter(prefix="/auth", tags=["auth"])

_service = AuthService()


@router.get("/me", response_model=UserProfile)
async def get_me(current_user: dict = Depends(get_current_user)) -> UserProfile:
    return _service.get_profile(current_user)
