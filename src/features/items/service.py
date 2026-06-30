import structlog

from src.core.exceptions import ForbiddenError, NotFoundError
from src.features.items.repository import ItemRepository
from src.features.items.schemas import ItemCreate, ItemResponse, ItemUpdate

logger = structlog.get_logger()


class ItemService:
    def __init__(self, repo: ItemRepository) -> None:
        self.repo = repo

    async def get_item(self, item_id: int, uid: str) -> ItemResponse:
        item = await self.repo.get_by_id(item_id)
        if not item:
            raise NotFoundError(message=f"Item {item_id} non trovato", code="ITEM_NOT_FOUND")
        if item.owner_uid != uid:
            raise ForbiddenError(message="Accesso negato", code="ITEM_FORBIDDEN")
        return ItemResponse.model_validate(item)

    async def list_items(self, uid: str) -> list[ItemResponse]:
        items = await self.repo.list_by_owner(uid)
        return [ItemResponse.model_validate(i) for i in items]

    async def create_item(self, data: ItemCreate, uid: str) -> ItemResponse:
        logger.info("item.create.start", uid=uid)
        item = await self.repo.create(data, uid)
        logger.info("item.create.ok", item_id=item.id)
        return ItemResponse.model_validate(item)

    async def update_item(self, item_id: int, data: ItemUpdate, uid: str) -> ItemResponse:
        item = await self.repo.get_by_id(item_id)
        if not item:
            raise NotFoundError(message=f"Item {item_id} non trovato", code="ITEM_NOT_FOUND")
        if item.owner_uid != uid:
            raise ForbiddenError(message="Accesso negato", code="ITEM_FORBIDDEN")
        item = await self.repo.update(item, data)
        logger.info("item.update.ok", item_id=item_id)
        return ItemResponse.model_validate(item)

    async def delete_item(self, item_id: int, uid: str) -> None:
        item = await self.repo.get_by_id(item_id)
        if not item:
            raise NotFoundError(message=f"Item {item_id} non trovato", code="ITEM_NOT_FOUND")
        if item.owner_uid != uid:
            raise ForbiddenError(message="Accesso negato", code="ITEM_FORBIDDEN")
        await self.repo.delete(item)
        logger.info("item.delete.ok", item_id=item_id)