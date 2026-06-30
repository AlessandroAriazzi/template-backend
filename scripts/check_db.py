"""Verifica la connessione al database. Utile in CI e post-deploy."""
import asyncio

from sqlalchemy import text

from src.config.database import engine


async def main() -> None:
    print("Verifica connessione database...")
    async with engine.connect() as conn:
        result = await conn.execute(text("SELECT version()"))
        version = result.scalar()
        print(f"Connessione OK — PostgreSQL: {version}")
    await engine.dispose()


if __name__ == "__main__":
    asyncio.run(main())