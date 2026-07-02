from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.sql import Select

from src.features.items.models import Item
from src.features.items.schemas import ItemCreate, ItemUpdate


class ItemRepository:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db

    def _active(self) -> Select[tuple[Item]]:
        # Base query: esclude i record soft-deleted.
        return select(Item).where(Item.deleted_at.is_(None))

    async def get_by_id(self, item_id: int) -> Item | None:
        result = await self.db.execute(self._active().where(Item.id == item_id))
        return result.scalar_one_or_none()

    async def list_by_owner(
        self, owner_uid: str, page: int, page_size: int
    ) -> tuple[list[Item], int]:
        base = self._active().where(Item.owner_uid == owner_uid)

        total = await self.db.scalar(select(func.count()).select_from(base.subquery()))

        result = await self.db.execute(
            base.order_by(Item.created_at.desc()).limit(page_size).offset((page - 1) * page_size)
        )
        return list(result.scalars().all()), total or 0

    async def create(self, data: ItemCreate, owner_uid: str) -> Item:
        item = Item(
            title=data.title,
            description=data.description,
            owner_uid=owner_uid,
        )
        self.db.add(item)
        await self.db.commit()
        await self.db.refresh(item)
        return item

    async def update(self, item: Item, data: ItemUpdate) -> Item:
        if data.title is not None:
            item.title = data.title
        if data.description is not None:
            item.description = data.description
        await self.db.commit()
        await self.db.refresh(item)
        return item

    async def delete(self, item: Item) -> None:
        # Soft delete: marca deleted_at invece di rimuovere la riga.
        item.deleted_at = func.now()
        await self.db.commit()
