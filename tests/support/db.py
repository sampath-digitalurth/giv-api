"""PostgreSQL for the database tests (ADR-0011).

One server per test run: the superuser URL in GIV_TEST_DATABASE_URL (a PostgreSQL 16 with
pgvector), or else a Testcontainers container, which needs Docker. tools/dbload.py builds a
template database once: the team's schema, the login roles of the two keys and the sample
families. Each test gets a fresh copy of the template, so no test sees another's rows.

Without a server the database tests are skipped. With GIV_REQUIRE_DB=1 (as in CI) they
fail instead, so a broken Docker set-up can never pass as green.
"""

import asyncio
import itertools
import json
import os
import secrets
import time
from collections.abc import AsyncIterator, Iterator
from contextlib import asynccontextmanager, contextmanager
from dataclasses import dataclass
from typing import Any, Final, NoReturn

import asyncpg
import pytest

from tools.dbload import (
    LoginRole,
    app_url,
    build_database,
    drop_database,
    recreate_database,
    roles_for_tests,
    to_asyncpg_dsn,
    with_database,
)

ADMIN_ENV: Final = "GIV_TEST_DATABASE_URL"
REQUIRE_ENV: Final = "GIV_REQUIRE_DB"
IMAGE: Final = "pgvector/pgvector:pg16"
TEMPLATE: Final = "giv_test_template"
READY_SECONDS: Final = 60.0

_numbers = itertools.count(1)


@dataclass(frozen=True, slots=True)
class DatabaseServer:
    admin_url: str
    api_role: LoginRole
    worker_role: LoginRole


@dataclass(frozen=True, slots=True)
class ScratchDatabase:
    """One test's copy of the template."""

    name: str
    admin_url: str
    """Superuser URL of this database (asyncpg form)."""
    app_url: str
    """The app key: a login in giv_app."""
    service_url: str
    """The service key: a login in giv_service."""


def unavailable(reason: str) -> NoReturn:
    """Skip the database tests, or fail them when the run requires a database."""
    if os.environ.get(REQUIRE_ENV) == "1":
        pytest.fail(f"{reason}. {REQUIRE_ENV}=1, so database tests may not be skipped.")
    pytest.skip(f"{reason}. Start Docker, or set {ADMIN_ENV}.")


@contextmanager
def start_server() -> Iterator[str]:
    """The superuser URL of a PostgreSQL server for this run."""
    given = os.environ.get(ADMIN_ENV, "").strip()
    if given:
        yield given
        return
    try:
        from testcontainers.core.container import DockerContainer
    except ImportError:
        unavailable("testcontainers is not installed")
    try:
        container = (
            DockerContainer(IMAGE)
            .with_env("POSTGRES_USER", "postgres")
            .with_env("POSTGRES_PASSWORD", "postgres")
            .with_env("POSTGRES_DB", "postgres")
            .with_exposed_ports(5432)
        )
        container.start()
    except Exception as exc:  # Docker missing, not running or not reachable
        unavailable(f"Cannot start PostgreSQL in Docker ({type(exc).__name__})")
    try:
        host = container.get_container_host_ip()
        port = container.get_exposed_port(5432)
        yield f"postgresql://postgres:postgres@{host}:{port}/postgres"
    finally:
        container.stop()


async def _ping(url: str) -> None:
    conn = await asyncpg.connect(to_asyncpg_dsn(url), timeout=5)
    try:
        await conn.fetchval("SELECT 1")
    finally:
        await conn.close()


def wait_until_ready(url: str) -> None:
    """Poll until the server answers. Harness start-up only: tests themselves never wait."""
    deadline = time.monotonic() + READY_SECONDS
    while True:
        try:
            asyncio.run(_ping(url))
        except (OSError, asyncpg.PostgresError, asyncpg.InterfaceError) as exc:
            if time.monotonic() > deadline:
                unavailable(f"PostgreSQL did not answer in time ({type(exc).__name__})")
            time.sleep(0.5)
        else:
            return


@contextmanager
def database_server() -> Iterator[DatabaseServer]:
    """A server with the template database built, for the whole run."""
    with start_server() as admin:
        wait_until_ready(admin)
        api_role, worker_role = roles_for_tests()
        asyncio.run(build_database(admin, TEMPLATE, roles=(api_role, worker_role), fixtures=True))
        try:
            yield DatabaseServer(admin_url=admin, api_role=api_role, worker_role=worker_role)
        finally:
            asyncio.run(drop_database(admin, TEMPLATE))


def scratch_name() -> str:
    return f"giv_t{os.getpid()}_{next(_numbers)}_{secrets.token_hex(3)}"


@asynccontextmanager
async def scratch_database(server: DatabaseServer) -> AsyncIterator[ScratchDatabase]:
    """A fresh copy of the template, dropped afterwards."""
    name = scratch_name()
    await recreate_database(server.admin_url, name, template=TEMPLATE)
    try:
        yield ScratchDatabase(
            name=name,
            admin_url=with_database(to_asyncpg_dsn(server.admin_url), name),
            app_url=app_url(server.admin_url, server.api_role, name),
            service_url=app_url(server.admin_url, server.worker_role, name),
        )
    finally:
        await drop_database(server.admin_url, name)


async def admin_connection(scratch: ScratchDatabase) -> Any:
    """A superuser connection to the scratch database, for arranging rows and checking them.

    json and jsonb arrive as Python values. Row-level security does not apply to it.
    """
    conn = await asyncpg.connect(scratch.admin_url)
    for type_name in ("json", "jsonb"):
        await conn.set_type_codec(
            type_name, encoder=json.dumps, decoder=json.loads, schema="pg_catalog"
        )
    return conn
