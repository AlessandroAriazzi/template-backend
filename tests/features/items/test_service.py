import pytest
from unittest.mock import AsyncMock

from src.core.exceptions import ForbiddenError, NotFoundError
from src.features.items.service import ItemService
from src.features.items.schemas import ItemCreate


@pytest.mark.asyncio
async def test_get_item_not_found():
    mock_repo = AsyncMock()
    mock_repo.get_by_id.return_value = None
    service = ItemService(repo=mock_repo)

    with pytest.raises(NotFoundError):
        await service.get_item(99, "uid-123")


@pytest.mark.asyncio
async def test_get_item_forbidden():
    mock_repo = AsyncMock()
    mock_item = AsyncMock()
    mock_item.owner_uid = "other-uid"
    mock_repo.get_by_id.return_value = mock_item
    service = ItemService(repo=mock_repo)

    with pytest.raises(ForbiddenError):
        await service.get_item(1, "uid-123")