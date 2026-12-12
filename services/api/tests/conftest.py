import os

import pytest

# Lokalisan Testcontainers, CI-ban a workflow service containerei (CI=true).
if not os.getenv("CI"):
    from testcontainers.postgres import PostgresContainer
    from testcontainers.redis import RedisContainer

    _pg = PostgresContainer("postgres:16.4", driver="psycopg").start()
    _rd = RedisContainer("redis:7.4").start()
    os.environ["DATABASE_URL"] = _pg.get_connection_url()
    os.environ["REDIS_URL"] = f"redis://{_rd.get_container_host_ip()}:{_rd.get_exposed_port(6379)}/0"

# FONTOS: a watchdog.* importok csak a fenti env-beallitas UTAN johetnek
import redis  # noqa: E402
from alembic import command  # noqa: E402
from alembic.config import Config  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from sqlalchemy import text  # noqa: E402

from watchdog.api import app  # noqa: E402
from watchdog.config import REDIS_URL  # noqa: E402
from watchdog.db import engine  # noqa: E402

from pathlib import Path


@pytest.fixture(scope="session", autouse=True)
def migrated():
    ALEMBIC_CONFIG = Path(__file__).resolve().parents[1] / "watchdog" / "alembic.ini"
    command.upgrade(Config(str(ALEMBIC_CONFIG)), "head")


@pytest.fixture(autouse=True)
def clean(redis_client):
    with engine.begin() as c:
        c.execute(text("TRUNCATE checks, targets RESTART IDENTITY CASCADE"))
    redis_client.flushdb()


@pytest.fixture
def redis_client():
    return redis.from_url(REDIS_URL)


@pytest.fixture
def client():
    return TestClient(app)
