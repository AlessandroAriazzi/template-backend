from unittest.mock import AsyncMock

import pytest

from src.core.exceptions import ForbiddenError, NotFoundError
from src.features.items.service import ItemService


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


@pytest.mark.asyncio
async def test_delete_item_calls_soft_delete():
    mock_repo = AsyncMock()
    mock_item = AsyncMock()
    mock_item.owner_uid = "uid-123"
    mock_repo.get_by_id.return_value = mock_item
    service = ItemService(repo=mock_repo)

    await service.delete_item(1, "uid-123")
    mock_repo.delete.assert_awaited_once_with(mock_item)


@pytest.mark.asyncio
async def test_list_items_pagination_envelope():
    mock_repo = AsyncMock()
    mock_repo.list_by_owner.return_value = ([], 0)
    service = ItemService(repo=mock_repo)

    result = await service.list_items("uid-123", page=1, page_size=20)
    assert result.total == 0
    assert result.pages == 0
    assert result.items == []
    mock_repo.list_by_owner.assert_awaited_once_with("uid-123", 1, 20)
