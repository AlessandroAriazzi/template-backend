from fastapi import Depends
from sqlalchemy.ext.asyncio import AsyncSession

from src.config.database import get_db
from src.features.items.repository import ItemRepository
from src.features.items.service import ItemService


def get_item_service(db: AsyncSession = Depends(get_db)) -> ItemService:
    repo = ItemRepository(db)
    return ItemService(repo)
