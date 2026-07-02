---
name: add-feature
description: >
  Scaffold a new vertical feature (domain) in this FastAPI backend — the 6-file pattern
  (models, schemas, repository, service, router, dependencies) plus tests, following the
  src/features/items/ reference. Use when asked to add or create a new feature, domain,
  entity, resource, or CRUD endpoint set under src/features/.
---

# Add a feature

Recipe per scaffoldare una feature verticale completa + test, coerente con `src/features/items/`.
Sostituire `<name>` (singolare snake_case, es. `note`) e `<Name>` (PascalCase, es. `Note`);
tabella = plurale snake_case (es. `notes`).

Leggi sempre prima `src/features/items/*` come esempio vivente e `CLAUDE.md` per le convenzioni.

## 1. Crea `src/features/<name>/` con 6 file

### `__init__.py`
Vuoto.

### `models.py`
```python
from sqlalchemy import Index, String, Text
from sqlalchemy.orm import Mapped, mapped_column

from src.shared.models.base import Base, SoftDeleteMixin, TimestampMixin


class <Name>(Base, TimestampMixin, SoftDeleteMixin):
    __tablename__ = "<name>s"

    id: Mapped[int] = mapped_column(primary_key=True)
    title: Mapped[str] = mapped_column(String(255), nullable=False)
    description: Mapped[str | None] = mapped_column(Text, nullable=True)
    owner_uid: Mapped[str] = mapped_column(String(128), nullable=False, index=True)


# Ottimizza la query di list: filtro per owner + ordinamento per created_at desc.
Index("ix_<name>s_owner_created", <Name>.owner_uid, <Name>.created_at.desc())
```
Ometti `SoftDeleteMixin` e il filtro `deleted_at` se la feature non richiede soft delete.

### `schemas.py`
```python
from datetime import datetime

from pydantic import BaseModel, ConfigDict, Field


class <Name>Create(BaseModel):
    title: str = Field(..., min_length=1, max_length=255)
    description: str | None = None


class <Name>Update(BaseModel):
    title: str | None = Field(None, min_length=1, max_length=255)
    description: str | None = None


class <Name>Response(BaseModel):
    id: int
    title: str
    description: str | None
    owner_uid: str
    created_at: datetime
    updated_at: datetime

    model_config = ConfigDict(from_attributes=True)
```

### `repository.py`
```python
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.sql import Select

from src.features.<name>.models import <Name>
from src.features.<name>.schemas import <Name>Create, <Name>Update


class <Name>Repository:
    def __init__(self, db: AsyncSession) -> None:
        self.db = db

    def _active(self) -> Select[tuple[<Name>]]:
        return select(<Name>).where(<Name>.deleted_at.is_(None))

    async def get_by_id(self, item_id: int) -> <Name> | None:
        result = await self.db.execute(self._active().where(<Name>.id == item_id))
        return result.scalar_one_or_none()

    async def list_by_owner(
        self, owner_uid: str, page: int, page_size: int
    ) -> tuple[list[<Name>], int]:
        base = self._active().where(<Name>.owner_uid == owner_uid)
        total = await self.db.scalar(select(func.count()).select_from(base.subquery()))
        result = await self.db.execute(
            base.order_by(<Name>.created_at.desc()).limit(page_size).offset((page - 1) * page_size)
        )
        return list(result.scalars().all()), total or 0

    async def create(self, data: <Name>Create, owner_uid: str) -> <Name>:
        obj = <Name>(title=data.title, description=data.description, owner_uid=owner_uid)
        self.db.add(obj)
        await self.db.commit()
        await self.db.refresh(obj)
        return obj

    async def update(self, obj: <Name>, data: <Name>Update) -> <Name>:
        if data.title is not None:
            obj.title = data.title
        if data.description is not None:
            obj.description = data.description
        await self.db.commit()
        await self.db.refresh(obj)
        return obj

    async def delete(self, obj: <Name>) -> None:
        obj.deleted_at = func.now()   # soft delete
        await self.db.commit()
```

### `service.py`
```python
import math

import structlog

from src.core.exceptions import ForbiddenError, NotFoundError
from src.features.<name>.repository import <Name>Repository
from src.features.<name>.schemas import <Name>Create, <Name>Response, <Name>Update
from src.shared.schemas.pagination import PaginatedResponse

logger = structlog.get_logger()


class <Name>Service:
    def __init__(self, repo: <Name>Repository) -> None:
        self.repo = repo

    async def get_<name>(self, item_id: int, uid: str) -> <Name>Response:
        obj = await self.repo.get_by_id(item_id)
        if not obj:
            raise NotFoundError(f"<Name> {item_id} non trovato", code="<NAME>_NOT_FOUND")
        if obj.owner_uid != uid:
            raise ForbiddenError("Accesso negato", code="<NAME>_FORBIDDEN")
        return <Name>Response.model_validate(obj)

    async def list_<name>s(
        self, uid: str, page: int, page_size: int
    ) -> PaginatedResponse[<Name>Response]:
        items, total = await self.repo.list_by_owner(uid, page, page_size)
        return PaginatedResponse(
            items=[<Name>Response.model_validate(i) for i in items],
            total=total, page=page, page_size=page_size,
            pages=math.ceil(total / page_size) if page_size else 0,
        )

    async def create_<name>(self, data: <Name>Create, uid: str) -> <Name>Response:
        obj = await self.repo.create(data, uid)
        logger.info("<name>.create.ok", id=obj.id)
        return <Name>Response.model_validate(obj)

    async def update_<name>(self, item_id: int, data: <Name>Update, uid: str) -> <Name>Response:
        obj = await self.repo.get_by_id(item_id)
        if not obj:
            raise NotFoundError(f"<Name> {item_id} non trovato", code="<NAME>_NOT_FOUND")
        if obj.owner_uid != uid:
            raise ForbiddenError("Accesso negato", code="<NAME>_FORBIDDEN")
        obj = await self.repo.update(obj, data)
        return <Name>Response.model_validate(obj)

    async def delete_<name>(self, item_id: int, uid: str) -> None:
        obj = await self.repo.get_by_id(item_id)
        if not obj:
            raise NotFoundError(f"<Name> {item_id} non trovato", code="<NAME>_NOT_FOUND")
        if obj.owner_uid != uid:
            raise ForbiddenError("Accesso negato", code="<NAME>_FORBIDDEN")
        await self.repo.delete(obj)
```

### `dependencies.py`
```python
from fastapi import Depends
from sqlalchemy.ext.asyncio import AsyncSession

from src.config.database import get_db
from src.features.<name>.repository import <Name>Repository
from src.features.<name>.service import <Name>Service


def get_<name>_service(db: AsyncSession = Depends(get_db)) -> <Name>Service:
    return <Name>Service(<Name>Repository(db))
```

### `router.py`
```python
from typing import Any

from fastapi import APIRouter, Depends, Query, status

from src.core.dependencies import get_current_user
from src.features.<name>.dependencies import get_<name>_service
from src.features.<name>.schemas import <Name>Create, <Name>Response, <Name>Update
from src.features.<name>.service import <Name>Service
from src.shared.schemas.pagination import PaginatedResponse

router = APIRouter(prefix="/<name>s", tags=["<name>s"])


@router.get("/", response_model=PaginatedResponse[<Name>Response])
async def list_<name>s(
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    current_user: dict[str, Any] = Depends(get_current_user),
    service: <Name>Service = Depends(get_<name>_service),
) -> PaginatedResponse[<Name>Response]:
    return await service.list_<name>s(current_user["uid"], page, page_size)


@router.get("/{item_id}", response_model=<Name>Response)
async def get_<name>(
    item_id: int,
    current_user: dict[str, Any] = Depends(get_current_user),
    service: <Name>Service = Depends(get_<name>_service),
) -> <Name>Response:
    return await service.get_<name>(item_id, current_user["uid"])


@router.post("/", response_model=<Name>Response, status_code=status.HTTP_201_CREATED)
async def create_<name>(
    data: <Name>Create,
    current_user: dict[str, Any] = Depends(get_current_user),
    service: <Name>Service = Depends(get_<name>_service),
) -> <Name>Response:
    return await service.create_<name>(data, current_user["uid"])


@router.patch("/{item_id}", response_model=<Name>Response)
async def update_<name>(
    item_id: int,
    data: <Name>Update,
    current_user: dict[str, Any] = Depends(get_current_user),
    service: <Name>Service = Depends(get_<name>_service),
) -> <Name>Response:
    return await service.update_<name>(item_id, data, current_user["uid"])


@router.delete("/{item_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_<name>(
    item_id: int,
    current_user: dict[str, Any] = Depends(get_current_user),
    service: <Name>Service = Depends(get_<name>_service),
) -> None:
    await service.delete_<name>(item_id, current_user["uid"])
```

## 2. Registra il router in `src/api/router.py`
```python
from src.features.<name>.router import router as <name>s_router
# ...
api_router.include_router(<name>s_router)
```

## 3. Migrazione
```bash
uv run alembic revision --autogenerate -m "create <name>s table"
uv run alembic upgrade head
```
**Non** importare il modello a mano in `migrations/env.py`: c'è auto-discovery. (Serve un DB
raggiungibile: Cloud SQL dev o `LOCAL_DB_URL`.)

## 4. Test in `tests/features/<name>/`

### `test_service.py` (unit — gira offline, no DB)
```python
from unittest.mock import AsyncMock

import pytest

from src.core.exceptions import ForbiddenError, NotFoundError
from src.features.<name>.service import <Name>Service


@pytest.mark.asyncio
async def test_get_<name>_not_found():
    repo = AsyncMock()
    repo.get_by_id.return_value = None
    with pytest.raises(NotFoundError):
        await <Name>Service(repo).get_<name>(99, "uid-1")


@pytest.mark.asyncio
async def test_get_<name>_forbidden():
    repo = AsyncMock()
    obj = AsyncMock()
    obj.owner_uid = "other"
    repo.get_by_id.return_value = obj
    with pytest.raises(ForbiddenError):
        await <Name>Service(repo).get_<name>(1, "uid-1")


@pytest.mark.asyncio
async def test_delete_<name>_soft():
    repo = AsyncMock()
    obj = AsyncMock()
    obj.owner_uid = "uid-1"
    repo.get_by_id.return_value = obj
    await <Name>Service(repo).delete_<name>(1, "uid-1")
    repo.delete.assert_awaited_once_with(obj)


@pytest.mark.asyncio
async def test_list_<name>s_envelope():
    repo = AsyncMock()
    repo.list_by_owner.return_value = ([], 0)
    result = await <Name>Service(repo).list_<name>s("uid-1", page=1, page_size=20)
    assert result.total == 0 and result.pages == 0 and result.items == []
```

### `test_router.py` (integration — usa fixture `client`)
Mirror di `tests/features/items/test_router.py`. ⚠️ La fixture `client` richiede **Cloud SQL
dev**: senza connettività questi non girano. Se offline, verifica almeno gli unit test.

## 5. Verifica (obbligatoria prima di chiudere)
```bash
uv run ruff check src/ tests/
uv run ruff format src/ tests/
uv run mypy src/
uv run pytest
```
Tipi: `current_user: dict[str, Any]` (mai `dict` nudo → mypy strict fallisce). Annotare i
ritorni. Nessun `HTTPException` — solo sottoclassi di `AppError`.
