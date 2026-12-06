import os
from urllib.parse import quote_plus

POSTGRES_USER = os.getenv("POSTGRES_USER", "watchdog")
POSTGRES_PASSWORD = os.getenv("POSTGRES_PASSWORD", "watchdog")
POSTGRES_DB = os.getenv("POSTGRES_DB", "watchdog")

DATABASE_URL = os.getenv(
    "DATABASE_URL",
    f"postgresql+psycopg://{quote_plus(POSTGRES_USER)}:"
    f"{quote_plus(POSTGRES_PASSWORD)}@db:5432/{POSTGRES_DB}",
)

REDIS_URL = os.getenv("REDIS_URL", "redis://redis:6379/0")
WEBHOOK_URL = os.getenv("WEBHOOK_URL", "")
