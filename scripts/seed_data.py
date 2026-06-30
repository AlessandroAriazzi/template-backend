"""Popola il database con dati di sviluppo/test.
Uso: python scripts/seed_data.py
"""
import asyncio

from src.config.database import AsyncSessionLocal
from src.features.items.models import Item


async def main() -> None:
    print("Seeding database...")
    async with AsyncSessionLocal() as db:
        items = [
            Item(title="Item di esempio 1", description="Descrizione item 1", owner_uid="seed-uid"),
            Item(title="Item di esempio 2", description="Descrizione item 2", owner_uid="seed-uid"),
        ]
        db.add_all(items)
        await db.commit()
        print(f"Creati {len(items)} item di esempio.")


if __name__ == "__main__":
    asyncio.run(main())