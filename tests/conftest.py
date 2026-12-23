"""Fixtures every test may use. How to write tests: docs/conventions/tests.md.

Without a database:
    settings, app, client          the app with test settings and the probe routes
    log_output                     the app's log lines, after redaction
    stand_in, stand_in_key         the stand-in issuer the app trusts, and its key

With PostgreSQL (mark the test @pytest.mark.db):
    db_client, db_app, db_settings the app on a fresh copy of the test database
    database                       a giv Database on that copy: database.app(user_id)
    superuser                      an asyncpg superuser connection to arrange and check rows
    scratch_db, pg_server          the copy and the server, for tests that need them directly
"""

import re
from collections.abc import AsyncIterator, Iterator
from typing import Any, Final

import httpx
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa
from fastapi import FastAPI

from giv.core.auth.stand_in import StandInIssuer
from giv.core.config import Settings
from giv.core.db import Database
from giv.core.logging import clear_log_context
from tests.support.app import build_app, make_settings, serve
from tests.support.auth import new_issuer, new_key
from tests.support.db import (
    DatabaseServer,
    ScratchDatabase,
    admin_connection,
    database_server,
    scratch_database,
)
from tests.support.logs import LogCapture, capture_logs

REQUIREMENT_ID: Final = re.compile(r"(AC-)?[A-Z]{2,5}-\d{2}(\.\d+)?")
DB_FIXTURES: Final = frozenset(
    {"pg_server", "scratch_db", "db_settings", "database", "superuser", "db_app", "db_client"}
)


def _mark_problems(item: pytest.Item) -> list[str]:
    problems: list[str] = []
    for mark in item.iter_markers("req"):
        if not mark.args or mark.kwargs:
            problems.append(f'{item.nodeid}: write @pytest.mark.req("AC-HOME-06.1"), with IDs only')
        problems.extend(
            f"{item.nodeid}: {value!r} is not a requirement ID"
            for value in mark.args
            if not (isinstance(value, str) and REQUIREMENT_ID.fullmatch(value))
        )
    for mark in item.iter_markers("bug"):
        if len(mark.args) != 1 or not isinstance(mark.args[0], str) or mark.kwargs:
            problems.append(f'{item.nodeid}: write @pytest.mark.bug("<issue>") with one issue')
    used = DB_FIXTURES.intersection(getattr(item, "fixturenames", ()))
    if used and item.get_closest_marker("db") is None:
        problems.append(f"{item.nodeid}: uses {sorted(used)}, so mark it @pytest.mark.db")
    return problems


def pytest_collection_modifyitems(items: list[pytest.Item]) -> None:
    """Refuse badly written marks before anything runs, so a typo never hides a test."""
    problems = [problem for item in items for problem in _mark_problems(item)]
    if problems:
        raise pytest.UsageError("\n".join(problems))


@pytest.fixture(scope="session", autouse=True)
def clean_settings_environment() -> Iterator[None]:
    """Hide the machine's GIV_* settings, so every run sees the same configuration."""
    with pytest.MonkeyPatch.context() as patch:
        for name in Settings.model_fields:
            patch.delenv(f"GIV_{name.upper()}", raising=False)
        yield


@pytest.fixture(autouse=True)
def fresh_log_context() -> Iterator[None]:
    clear_log_context()
    yield
    clear_log_context()


# ---------------------------------------------------------------- sign-in


@pytest.fixture(scope="session")
def stand_in_key() -> rsa.RSAPrivateKey:
    return new_key()


@pytest.fixture(scope="session")
def stand_in(stand_in_key: rsa.RSAPrivateKey) -> StandInIssuer:
    """The issuer the test app trusts: token_for(stand_in, CARER_A1) signs a person in."""
    return new_issuer(stand_in_key)


# ---------------------------------------------------------------- the app, no database


@pytest.fixture
def settings() -> Settings:
    return make_settings()


@pytest.fixture
def log_output(settings: Settings) -> LogCapture:
    return capture_logs(settings)


@pytest.fixture
def app(settings: Settings, stand_in: StandInIssuer, log_output: LogCapture) -> FastAPI:
    return build_app(settings, stand_in, log_stream=log_output.stream)


@pytest.fixture
async def client(app: FastAPI) -> AsyncIterator[httpx.AsyncClient]:
    async with serve(app) as http:
        yield http


# ---------------------------------------------------------------- PostgreSQL


@pytest.fixture(scope="session")
def pg_server() -> Iterator[DatabaseServer]:
    with database_server() as server:
        yield server


@pytest.fixture
async def scratch_db(pg_server: DatabaseServer) -> AsyncIterator[ScratchDatabase]:
    async with scratch_database(pg_server) as scratch:
        yield scratch


@pytest.fixture
def db_settings(scratch_db: ScratchDatabase) -> Settings:
    return make_settings(app_url=scratch_db.app_url, service_url=scratch_db.service_url)


@pytest.fixture
async def database(db_settings: Settings) -> AsyncIterator[Database]:
    db = Database(db_settings)
    try:
        yield db
    finally:
        await db.dispose()


@pytest.fixture
async def superuser(scratch_db: ScratchDatabase) -> AsyncIterator[Any]:
    conn = await admin_connection(scratch_db)
    try:
        yield conn
    finally:
        await conn.close()


@pytest.fixture
def db_app(db_settings: Settings, stand_in: StandInIssuer, log_output: LogCapture) -> FastAPI:
    return build_app(db_settings, stand_in, log_stream=log_output.stream)


@pytest.fixture
async def db_client(db_app: FastAPI) -> AsyncIterator[httpx.AsyncClient]:
    async with serve(db_app) as http:
        yield http
