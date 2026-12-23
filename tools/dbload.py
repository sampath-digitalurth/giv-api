"""Build a giv database from db/schema, plus the made-up sample families if asked.

Used by `uv run poe db-reset` (the local compose database) and by the test harness
(tests/support/db.py), so local runs and tests build the same database:

1. As the superuser: the files in the manifest's `run_as_superuser` (extensions, roles, schema).
2. As giv_migrator: the other files in `run`, in order. `pending` files not received yet
   are skipped.
3. Login roles for the API (member of giv_app) and the worker (member of giv_service).
4. Optionally db/fixtures/sample_families.sql, as the superuser.

Usage: uv run poe db-reset   (reads GIV_ADMIN_DATABASE_URL; defaults to the compose database)
"""

import argparse
import asyncio
import os
import re
import secrets
import sys
import tomllib
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Final
from urllib.parse import urlsplit, urlunsplit

import asyncpg

ROOT: Final = Path(__file__).resolve().parents[1]
SCHEMA_DIR: Final = ROOT / "db" / "schema"
FIXTURES_FILE: Final = ROOT / "db" / "fixtures" / "sample_families.sql"
MIGRATOR_ROLE: Final = "giv_migrator"
DEFAULT_ADMIN_URL: Final = "postgresql://postgres:postgres@127.0.0.1:5432/postgres"
LOCAL_DATABASE: Final = "giv"

_NAME: Final = re.compile(r"[a-z_][a-z0-9_]{0,62}")
_PASSWORD: Final = re.compile(r"[A-Za-z0-9_-]{8,64}")


@dataclass(frozen=True, slots=True)
class SchemaFile:
    path: Path
    as_superuser: bool


@dataclass(frozen=True, slots=True)
class LoginRole:
    name: str
    password: str
    member_of: str


def local_roles() -> tuple[LoginRole, LoginRole]:
    """Fixed, local-only logins for the compose database. Never used anywhere else."""
    return (
        LoginRole("giv_api_local", "giv_api_local_pw", "giv_app"),
        LoginRole("giv_worker_local", "giv_worker_local_pw", "giv_service"),
    )


def roles_for_tests() -> tuple[LoginRole, LoginRole]:
    """Logins for a test run, with fresh passwords each time."""
    return (
        LoginRole("giv_api_test", secrets.token_urlsafe(18), "giv_app"),
        LoginRole("giv_worker_test", secrets.token_urlsafe(18), "giv_service"),
    )


def schema_files() -> list[SchemaFile]:
    """The files to run, in order, from db/schema/manifest.toml."""
    manifest = tomllib.loads((SCHEMA_DIR / "manifest.toml").read_text(encoding="utf-8"))
    superuser = set(manifest.get("run_as_superuser", []))
    pending = set(manifest.get("pending", []))
    files: list[SchemaFile] = []
    for name in manifest["run"]:
        path = SCHEMA_DIR / name
        if not path.exists():
            if name in pending:
                continue
            msg = f"db/schema/{name} is listed in manifest.toml but missing"
            raise FileNotFoundError(msg)
        files.append(SchemaFile(path=path, as_superuser=name in superuser))
    return files


def to_asyncpg_dsn(url: str) -> str:
    """Accept postgresql+asyncpg:// URLs too; asyncpg wants postgresql://."""
    return url.replace("postgresql+asyncpg://", "postgresql://", 1)


def with_database(url: str, database: str) -> str:
    _check_name(database)
    parts = urlsplit(url)
    return urlunsplit((parts.scheme, parts.netloc, f"/{database}", parts.query, parts.fragment))


def app_url(admin_url: str, role: LoginRole, database: str) -> str:
    """A SQLAlchemy URL for a login role on the same server as admin_url."""
    parts = urlsplit(to_asyncpg_dsn(admin_url))
    host = parts.hostname or "127.0.0.1"
    port = f":{parts.port}" if parts.port else ""
    netloc = f"{role.name}:{role.password}@{host}{port}"
    return urlunsplit(("postgresql+asyncpg", netloc, f"/{database}", "", ""))


async def recreate_database(admin_url: str, name: str, *, template: str | None = None) -> None:
    """Drop the database if it exists (closing its connections), then create it."""
    _check_name(name)
    if template is not None:
        _check_name(template)
    conn = await asyncpg.connect(to_asyncpg_dsn(admin_url))
    try:
        await conn.execute(f'DROP DATABASE IF EXISTS "{name}" WITH (FORCE)')
        suffix = f' TEMPLATE "{template}"' if template else ""
        await conn.execute(f'CREATE DATABASE "{name}"{suffix}')
    finally:
        await conn.close()


async def drop_database(admin_url: str, name: str) -> None:
    _check_name(name)
    conn = await asyncpg.connect(to_asyncpg_dsn(admin_url))
    try:
        await conn.execute(f'DROP DATABASE IF EXISTS "{name}" WITH (FORCE)')
    finally:
        await conn.close()


async def load_schema(database_url: str) -> None:
    """Run the schema files on an empty database. database_url must be a superuser's."""
    conn = await asyncpg.connect(to_asyncpg_dsn(database_url))
    try:
        for item in schema_files():
            sql = item.path.read_text(encoding="utf-8")
            if item.as_superuser:
                await conn.execute(sql)
            else:
                await conn.execute(f"SET ROLE {MIGRATOR_ROLE}")
                try:
                    await conn.execute(sql)
                finally:
                    await conn.execute("RESET ROLE")
    finally:
        await conn.close()


async def ensure_login_roles(admin_url: str, roles: Sequence[LoginRole]) -> None:
    """Create each login role, or reset its password. Roles belong to the whole server."""
    conn = await asyncpg.connect(to_asyncpg_dsn(admin_url))
    try:
        for role in roles:
            _check_name(role.name)
            _check_name(role.member_of)
            if not _PASSWORD.fullmatch(role.password):
                msg = "Login role passwords are 8 to 64 letters, digits, '-' or '_'"
                raise ValueError(msg)
            exists = await conn.fetchval("SELECT 1 FROM pg_roles WHERE rolname = $1", role.name)
            verb = "ALTER" if exists else "CREATE"
            await conn.execute(f"{verb} ROLE {role.name} LOGIN PASSWORD '{role.password}'")
            await conn.execute(f"GRANT {role.member_of} TO {role.name}")
    finally:
        await conn.close()


async def load_fixtures(database_url: str) -> None:
    conn = await asyncpg.connect(to_asyncpg_dsn(database_url))
    try:
        await conn.execute(FIXTURES_FILE.read_text(encoding="utf-8"))
    finally:
        await conn.close()


async def build_database(
    admin_url: str, name: str, *, roles: Sequence[LoginRole], fixtures: bool
) -> None:
    """A fresh database with the schema, the login roles and, if asked, the sample families."""
    await recreate_database(admin_url, name)
    target = with_database(to_asyncpg_dsn(admin_url), name)
    await load_schema(target)
    await ensure_login_roles(admin_url, roles)
    if fixtures:
        await load_fixtures(target)


def admin_url() -> str:
    """GIV_ADMIN_DATABASE_URL from the environment, else from .env, else the compose database."""
    value = os.environ.get("GIV_ADMIN_DATABASE_URL", "").strip()
    env_file = ROOT / ".env"
    if not value and env_file.exists():
        for line in env_file.read_text(encoding="utf-8").splitlines():
            key, sep, raw = line.partition("=")
            if sep and key.strip() == "GIV_ADMIN_DATABASE_URL":
                value = raw.strip().strip("'\"")
    return value or DEFAULT_ADMIN_URL


def _check_name(name: str) -> None:
    if not _NAME.fullmatch(name):
        msg = f"Not a safe PostgreSQL name: {name!r}"
        raise ValueError(msg)


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="dbload", description="Build a giv database from db/schema and the sample families."
    )
    parser.add_argument("--reset", action="store_true", help="drop and rebuild the local database")
    parser.add_argument("--database", default=LOCAL_DATABASE, help="database name (default: giv)")
    parser.add_argument("--no-fixtures", action="store_true", help="skip the sample families")
    args = parser.parse_args(argv)
    if not args.reset:
        parser.print_help()
        return 2
    admin = admin_url()
    roles = local_roles()
    asyncio.run(build_database(admin, args.database, roles=roles, fixtures=not args.no_fixtures))
    api, worker = roles
    print(f"Rebuilt database {args.database!r}. For .env on this machine only:")
    print(f"GIV_DATABASE_URL_APP={app_url(admin, api, args.database)}")
    print(f"GIV_DATABASE_URL_SERVICE={app_url(admin, worker, args.database)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
