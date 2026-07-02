from fastapi import APIRouter

from src.features.auth.router import router as auth_router
from src.features.items.router import router as items_router

api_router = APIRouter(prefix="/api/v1")

api_router.include_router(auth_router)
api_router.include_router(items_router)
