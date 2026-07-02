from typing import Any

from fastapi import APIRouter, Depends, Query, status

from src.core.dependencies import get_current_user
from src.features.items.dependencies import get_item_service
from src.features.items.schemas import ItemCreate, ItemResponse, ItemUpdate
from src.features.items.service import ItemService
from src.shared.schemas.pagination import PaginatedResponse

router = APIRouter(prefix="/items", tags=["items"])


@router.get("/", response_model=PaginatedResponse[ItemResponse])
async def list_items(
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    current_user: dict[str, Any] = Depends(get_current_user),
    service: ItemService = Depends(get_item_service),
) -> PaginatedResponse[ItemResponse]:
    return await service.list_items(current_user["uid"], page, page_size)


@router.get("/{item_id}", response_model=ItemResponse)
async def get_item(
    item_id: int,
    current_user: dict[str, Any] = Depends(get_current_user),
    service: ItemService = Depends(get_item_service),
) -> ItemResponse:
    return await service.get_item(item_id, current_user["uid"])


@router.post("/", response_model=ItemResponse, status_code=status.HTTP_201_CREATED)
async def create_item(
    data: ItemCreate,
    current_user: dict[str, Any] = Depends(get_current_user),
    service: ItemService = Depends(get_item_service),
) -> ItemResponse:
    return await service.create_item(data, current_user["uid"])


@router.patch("/{item_id}", response_model=ItemResponse)
async def update_item(
    item_id: int,
    data: ItemUpdate,
    current_user: dict[str, Any] = Depends(get_current_user),
    service: ItemService = Depends(get_item_service),
) -> ItemResponse:
    return await service.update_item(item_id, data, current_user["uid"])


@router.delete("/{item_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_item(
    item_id: int,
    current_user: dict[str, Any] = Depends(get_current_user),
    service: ItemService = Depends(get_item_service),
) -> None:
    await service.delete_item(item_id, current_user["uid"])
