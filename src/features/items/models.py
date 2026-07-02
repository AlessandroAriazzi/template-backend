from sqlalchemy import Index, String, Text
from sqlalchemy.orm import Mapped, mapped_column

from src.shared.models.base import Base, SoftDeleteMixin, TimestampMixin


class Item(Base, TimestampMixin, SoftDeleteMixin):
    __tablename__ = "items"

    id: Mapped[int] = mapped_column(primary_key=True)
    title: Mapped[str] = mapped_column(String(255), nullable=False)
    description: Mapped[str | None] = mapped_column(Text, nullable=True)
    owner_uid: Mapped[str] = mapped_column(String(128), nullable=False, index=True)


# Ottimizza la query di list: filtro per owner + ordinamento per created_at desc.
Index("ix_items_owner_created", Item.owner_uid, Item.created_at.desc())
