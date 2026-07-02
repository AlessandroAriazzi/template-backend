import pytest
from httpx import AsyncClient


@pytest.mark.asyncio
async def test_list_items_empty(client: AsyncClient):
    response = await client.get("/api/v1/items/")
    assert response.status_code == 200
    data = response.json()
    assert data["items"] == []
    assert data["total"] == 0
    assert data["page"] == 1
    assert data["page_size"] == 20
    assert data["pages"] == 0


@pytest.mark.asyncio
async def test_list_items_invalid_page(client: AsyncClient):
    # page_size oltre il limite → envelope errore unificato.
    response = await client.get("/api/v1/items/?page_size=500")
    assert response.status_code == 422
    body = response.json()
    assert body["error"] == "VALIDATION_ERROR"
    assert "details" in body


@pytest.mark.asyncio
async def test_create_item(client: AsyncClient):
    response = await client.post(
        "/api/v1/items/",
        json={"title": "Test item", "description": "Descrizione test"},
    )
    assert response.status_code == 201
    data = response.json()
    assert data["title"] == "Test item"
    assert data["owner_uid"] == "test-uid-123"


@pytest.mark.asyncio
async def test_get_item_not_found(client: AsyncClient):
    response = await client.get("/api/v1/items/99999")
    assert response.status_code == 404
