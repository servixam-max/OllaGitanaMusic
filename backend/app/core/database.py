from typing import AsyncGenerator
from sqlalchemy import event, text
from sqlalchemy.ext.asyncio import AsyncSession, create_async_engine, async_sessionmaker
from sqlalchemy.orm import declarative_base
from app.core.config import settings

engine = create_async_engine(
    settings.DATABASE_URL,
    echo=False,
    future=True,
    connect_args={"check_same_thread": False} if "sqlite" in settings.DATABASE_URL else {}
)

if "sqlite" in settings.DATABASE_URL:
    @event.listens_for(engine.sync_engine, "connect")
    def _set_sqlite_pragmas(dbapi_connection, connection_record):
        """WAL para concurrencia de lectura + espera de 5s en bloqueos de escritura."""
        cursor = dbapi_connection.cursor()
        try:
            cursor.execute("PRAGMA journal_mode=WAL")
            cursor.execute("PRAGMA busy_timeout=5000")
        finally:
            cursor.close()

AsyncSessionLocal = async_sessionmaker(
    bind=engine,
    class_=AsyncSession,
    expire_on_commit=False,
    autocommit=False,
    autoflush=False
)

Base = declarative_base()

# Migraciones ligeras para bases de datos SQLite ya existentes.
# Formato: tabla -> {columna: definición SQL}
LIGHTWEIGHT_MIGRATIONS = {
    "stem_tasks": {
        "preset": "VARCHAR(50)",
    },
    "song_votes": {
        "liked": "BOOLEAN",  # v1.2.2: sistema de votos Sí/No binario
    },
    "analyzed_songs": {
        "transpose_semitones": "INTEGER DEFAULT 0",  # v1.4.0: opción de bajar tono
        "transposed_audio_url": "VARCHAR(1024)",     # v1.4.0: audio transpuesto
    },
    "band_events": {
        "ticket_url": "VARCHAR(1024)",   # v1.5.0: entradas
        "merch_url": "VARCHAR(1024)",    # v1.5.0: merchandising
        "tip_url": "VARCHAR(1024)",      # v1.5.0: propinas / bizum
        "fee": "VARCHAR(100)",           # v1.5.0: caché / precio
        "contact": "VARCHAR(255)",       # v1.5.0: contacto del bolo
    },
}


async def _apply_lightweight_migrations(conn):
    """Añade columnas nuevas a bases de datos existentes sin perder datos."""
    if "sqlite" not in settings.DATABASE_URL:
        return
    for table, columns in LIGHTWEIGHT_MIGRATIONS.items():
        try:
            result = await conn.execute(text(f"PRAGMA table_info({table})"))
            existing = {row[1] for row in result.fetchall()}
            if not existing:
                continue
            for column, definition in columns.items():
                if column not in existing:
                    await conn.execute(text(f"ALTER TABLE {table} ADD COLUMN {column} {definition}"))
                    print(f"[DB] Columna añadida: {table}.{column}")
        except Exception as e:
            print(f"[DB] Aviso en migración de {table}: {e}")

    # v1.2.3: en bases de datos antiguas 'song_votes.rating' era NOT NULL y rompía
    # el sistema de votos Sí/No (que usa la columna 'liked'). Lo hacemos opcional.
    try:
        result = await conn.execute(text("PRAGMA table_info(song_votes)"))
        columns_info = result.fetchall()
        rating_col = next((row for row in columns_info if row[1] == "rating"), None)
        if rating_col and rating_col[3] == 1:  # notnull = 1
            await conn.execute(text(
                "CREATE TABLE IF NOT EXISTS song_votes_migrated ("
                "id INTEGER PRIMARY KEY, "
                "song_id INTEGER NOT NULL, "
                "user_name VARCHAR(100) NOT NULL, "
                "liked BOOLEAN, "
                "rating INTEGER, "
                "created_at DATETIME, "
                "FOREIGN KEY(song_id) REFERENCES song_proposals (id) ON DELETE CASCADE)"
            ))
            await conn.execute(text(
                "INSERT INTO song_votes_migrated (id, song_id, user_name, liked, rating, created_at) "
                "SELECT id, song_id, user_name, liked, rating, created_at FROM song_votes"
            ))
            await conn.execute(text("DROP TABLE song_votes"))
            await conn.execute(text("ALTER TABLE song_votes_migrated RENAME TO song_votes"))
            print("[DB] song_votes.rating ahora es opcional (migración votos Sí/No)")
    except Exception as e:
        print(f"[DB] Aviso migrando song_votes: {e}")


async def get_db() -> AsyncGenerator[AsyncSession, None]:
    async with AsyncSessionLocal() as session:
        try:
            yield session
        except Exception:
            await session.rollback()
            raise
        finally:
            await session.close()

async def init_db():
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
        await _apply_lightweight_migrations(conn)
