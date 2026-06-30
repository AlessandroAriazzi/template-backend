from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from src.features.items.models import Item
from src.features.items.schemas import ItemCreate, ItemUpdate


class ItemRepository:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db

    async def get_by_id(self, item_id: int) -> Item | None:
        result = await self.db.execute(select(Item).where(Item.id == item_id))
        return result.scalar_one_or_none()

    async def list_by_owner(self, owner_uid: str) -> list[Item]:
        result = await self.db.execute(
            select(Item).where(Item.owner_uid == owner_uid).order_by(Item.created_at.desc())
        )
        return list(result.scalars().all())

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
        await self.db.delete(item)
        await self.db.commit()