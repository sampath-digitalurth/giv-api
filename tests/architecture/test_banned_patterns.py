"""Patterns banned from src/giv (AGENTS.md golden rules 3 and 8, docs/conventions/code.md).

- The database makes ids and times: no uuid1/4/6/7 and no clock reads (giv.core.time aside).
- No DELETE of user data outside the purge job's allow-list (C6).
- SQL takes bound parameters: text() gets a string literal, and no SQL is built with
  f-strings, %, + or .format().
- No print(): log through giv.core.logging.get_logger.
- Only giv.core.db opens database sessions or sets app.user_id.
- No `# noqa` or `# type: ignore` without a reason on the same line
  (.claude/rules/python-code.md).

Each check runs on src/giv, and on planted snippets that break the rule and keep it, so a
check that finds nothing is known to look.
"""

import ast
import io
import re
import tokenize
from collections.abc import Callable
from typing import Final

import pytest

from tests.support.source import (
    SourceFile,
    calls,
    dotted,
    imports,
    parse_source,
    source_files,
    within,
)

type Check = Callable[[SourceFile], list[str]]

CLOCK_MODULE: Final = "giv.core.time"
DB_PACKAGE: Final = "giv.core.db"
PURGE_JOB_FILES: Final[frozenset[str]] = frozenset()
"""Files under src/ that may DELETE: the purge job's, once it exists (C6). None yet."""

ID_MAKERS: Final = frozenset({"uuid1", "uuid4", "uuid6", "uuid7"})
CLOCK_READS: Final = frozenset(
    {
        ("datetime", "now"),
        ("datetime", "utcnow"),
        ("datetime", "today"),
        ("date", "today"),
        ("time", "time"),
        ("time", "time_ns"),
    }
)
CLOCK_IMPORTS: Final = frozenset({"time.time", "time.time_ns"})
DELETE_SQL: Final = re.compile(r"\bDELETE\s+FROM\b", re.IGNORECASE)
DELETE_CALLS: Final = frozenset({"delete", "sa.delete", "sqlalchemy.delete"})
SQL_START: Final = re.compile(
    r"\s*(?:SELECT|INSERT|UPDATE|DELETE|WITH|SET|CREATE|ALTER|DROP|TRUNCATE|GRANT|REVOKE"
    r"|CALL|COPY|LOCK)\b"
)
EXECUTORS: Final = frozenset(
    {"execute", "exec_driver_sql", "executemany", "fetch", "fetchrow", "fetchval", "scalar"}
)
PRINTERS: Final = frozenset({"print", "pprint", "pprint.pprint", "pprint.pp"})
SESSION_MAKERS: Final = frozenset(
    {
        "create_engine",
        "create_async_engine",
        "sessionmaker",
        "async_sessionmaker",
        "Session",
        "AsyncSession",
    }
)
DRIVER_CALLS: Final = frozenset({"asyncpg.connect", "asyncpg.create_pool"})
SET_USER_SQL: Final = re.compile(
    r"set_config\(\s*'app\.user_id'|\bSET\s+(?:LOCAL\s+)?app\.user_id\b", re.IGNORECASE
)
IGNORE_DIRECTIVE: Final = re.compile(
    r"#\s*(?:noqa|type:\s*ignore)(?:\[[^\]]*\]|:\s*[A-Z]+[0-9]+(?:\s*,\s*[A-Z]+[0-9]+)*)?"
)


def _at(source: SourceFile, node: ast.expr | ast.stmt) -> str:
    return f"{source.relative}:{node.lineno}"


def code_strings(tree: ast.AST) -> list[ast.Constant]:
    """String literals in code. Docstrings and other bare strings are notes for people."""
    notes = {
        id(node.value)
        for node in ast.walk(tree)
        if isinstance(node, ast.Expr) and isinstance(node.value, ast.Constant)
    }
    return [
        node
        for node in ast.walk(tree)
        if isinstance(node, ast.Constant) and isinstance(node.value, str) and id(node) not in notes
    ]


# ---------------------------------------------------------------- the checks


def made_ids_and_times(source: SourceFile) -> list[str]:
    if source.module == CLOCK_MODULE:
        return []
    found = [
        f"{source.relative}:{item.line} imports {target}"
        for item in imports(source)
        for target in item.targets()
        if target in CLOCK_IMPORTS
    ]
    for call in calls(source.tree):
        name = dotted(call.func)
        parts = tuple(name.split("."))
        if parts[-1] in ID_MAKERS:
            found.append(f"{_at(source, call)} makes an id with {name}")
        elif parts[-2:] in CLOCK_READS:
            found.append(f"{_at(source, call)} reads the clock with {name}")
    return found


def deletes(source: SourceFile, *, allowed: frozenset[str] = PURGE_JOB_FILES) -> list[str]:
    if source.relative in allowed:
        return []
    found = [
        f"{_at(source, node)} holds DELETE FROM"
        for node in code_strings(source.tree)
        if DELETE_SQL.search(node.value)
    ]
    for call in calls(source.tree):
        name = dotted(call.func)
        if name in DELETE_CALLS or name.endswith("session.delete"):
            found.append(f"{_at(source, call)} calls {name}")
    return found


def _starts_like_sql(node: ast.expr) -> bool:
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return SQL_START.match(node.value) is not None
    if isinstance(node, ast.JoinedStr) and node.values:
        return _starts_like_sql(node.values[0])
    return False


def _is_built(node: ast.expr | None) -> bool:
    if isinstance(node, ast.JoinedStr | ast.BinOp):
        return True
    return (
        isinstance(node, ast.Call)
        and isinstance(node.func, ast.Attribute)
        and node.func.attr == "format"
    )


def built_sql(source: SourceFile) -> list[str]:
    found: list[str] = []
    for node in ast.walk(source.tree):
        if isinstance(node, ast.JoinedStr) and _starts_like_sql(node):
            found.append(f"{_at(source, node)} builds SQL with an f-string")
        elif (
            isinstance(node, ast.BinOp)
            and isinstance(node.op, ast.Mod | ast.Add)
            and _starts_like_sql(node.left)
        ):
            sign = "%" if isinstance(node.op, ast.Mod) else "+"
            found.append(f"{_at(source, node)} builds SQL with {sign}")
        elif (
            isinstance(node, ast.Call)
            and isinstance(node.func, ast.Attribute)
            and node.func.attr == "format"
            and _starts_like_sql(node.func.value)
        ):
            found.append(f"{_at(source, node)} builds SQL with .format()")
    for call in calls(source.tree):
        first = call.args[0] if call.args else None
        literal = isinstance(first, ast.Constant) and isinstance(first.value, str)
        if dotted(call.func).split(".")[-1] == "text" and not literal:
            found.append(f"{_at(source, call)} passes text() something other than a string literal")
        elif (
            isinstance(call.func, ast.Attribute)
            and call.func.attr in EXECUTORS
            and _is_built(first)
        ):
            found.append(f"{_at(source, call)} passes built SQL to {call.func.attr}")
    return found


def prints(source: SourceFile) -> list[str]:
    return [
        f"{_at(source, call)} calls {dotted(call.func)}"
        for call in calls(source.tree)
        if dotted(call.func) in PRINTERS
    ]


def own_sessions(source: SourceFile) -> list[str]:
    if within(source.module, DB_PACKAGE):
        return []
    found = [
        f"{source.relative}:{item.line} imports {item.module}"
        for item in imports(source)
        if within(item.module, "asyncpg")
    ]
    for call in calls(source.tree):
        name = dotted(call.func)
        if name.split(".")[-1] in SESSION_MAKERS or name in DRIVER_CALLS:
            found.append(f"{_at(source, call)} opens a session with {name}")
    found.extend(
        f"{_at(source, node)} sets app.user_id"
        for node in code_strings(source.tree)
        if SET_USER_SQL.search(node.value)
    )
    return found


def unexplained_ignores(source: SourceFile) -> list[str]:
    found: list[str] = []
    for token in tokenize.generate_tokens(io.StringIO(source.text).readline):
        if token.type != tokenize.COMMENT:
            continue
        directive = IGNORE_DIRECTIVE.search(token.string)
        if directive is None:
            continue
        rest = token.string[: directive.start()] + token.string[directive.end() :]
        if not rest.strip(" \t#:-"):
            found.append(
                f"{source.relative}:{token.start[0]} has {directive.group()} without a reason"
            )
    return found


CHECKS: Final[dict[str, Check]] = {
    "ids-and-times": made_ids_and_times,
    "deletes": deletes,
    "built-sql": built_sql,
    "prints": prints,
    "own-sessions": own_sessions,
    "unexplained-ignores": unexplained_ignores,
}


@pytest.mark.parametrize("check", list(CHECKS.values()), ids=list(CHECKS))
def test_src_has_none_of_the_banned_patterns(check: Check) -> None:
    assert [problem for source in source_files() for problem in check(source)] == []


# ---------------------------------------------------------------- planted code that breaks the rules

IDS_AND_TIMES: Final = """
import time
import uuid
from datetime import UTC, date, datetime
from time import time_ns

row_id = uuid.uuid4()
made_at = datetime.now(UTC)
day = date.today()
stamp = time.time()
"""

DELETES: Final = """
from sqlalchemy import delete, text

PURGE = text("DELETE FROM giv.users WHERE id = :user_id")
QUIET = text("delete from giv.users")


async def remove(session, thing):
    await session.execute(delete(Thing))
    await session.delete(thing)
"""

BUILT_SQL: Final = """
from sqlalchemy import text


async def find(session, table, name):
    await session.execute(text(f"SELECT * FROM giv.{table}"))
    await session.execute(text("SELECT * FROM giv.%s" % table))
    await session.execute(text("SELECT * FROM giv.{}".format(table)))
    query = "UPDATE giv.things SET name = '" + name + "'"
    await session.execute(text(query))
    await session.exec_driver_sql(f"SELECT 1 FROM giv.{table}")
"""

PRINTS: Final = """
import pprint

print("hello")
pprint.pprint({"a": 1})
"""

OWN_SESSIONS: Final = """
import asyncpg
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

engine = create_async_engine("postgresql+asyncpg://nowhere.test/giv")
sessions = async_sessionmaker(engine)
session = AsyncSession(engine)
SET_USER = text("SELECT set_config('app.user_id', :user_id, true)")
SET_LOCAL = text("SET LOCAL app.user_id = :user_id")
"""

UNEXPLAINED_IGNORES: Final = """
first = compute()  # noqa
second = compute()  # noqa: S608
third = compute()  # type: ignore[arg-type]
fourth = compute()  # type: ignore
"""

FINDS: Final = [
    pytest.param(
        "ids-and-times",
        IDS_AND_TIMES,
        {
            "imports time.time_ns": 1,
            "with uuid.uuid4": 1,
            "with datetime.now": 1,
            "with date.today": 1,
            "with time.time": 1,
        },
        id="ids-and-times",
    ),
    pytest.param(
        "deletes",
        DELETES,
        {"holds DELETE FROM": 2, "calls delete": 1, "calls session.delete": 1},
        id="deletes",
    ),
    pytest.param(
        "built-sql",
        BUILT_SQL,
        {
            "with an f-string": 2,
            "with %": 1,
            "with +": 1,
            "with .format()": 1,
            "passes text()": 4,
            "to exec_driver_sql": 1,
        },
        id="built-sql",
    ),
    pytest.param("prints", PRINTS, {"calls print": 1, "calls pprint.pprint": 1}, id="prints"),
    pytest.param(
        "own-sessions",
        OWN_SESSIONS,
        {
            "imports asyncpg": 1,
            "with create_async_engine": 1,
            "with async_sessionmaker": 1,
            "with AsyncSession": 1,
            "sets app.user_id": 2,
        },
        id="own-sessions",
    ),
    pytest.param("unexplained-ignores", UNEXPLAINED_IGNORES, {"without a reason": 4}, id="ignores"),
]


@pytest.mark.parametrize(("check", "snippet", "expected"), FINDS)
def test_each_check_finds_what_it_bans(check: str, snippet: str, expected: dict[str, int]) -> None:
    problems = CHECKS[check](parse_source("giv/modules/sample/service.py", snippet))
    counts = {text: sum(text in problem for problem in problems) for text in expected}
    assert counts == expected
    assert len(problems) == sum(expected.values())


# ---------------------------------------------------------------- planted code that keeps them

CLOCK_MODULE_TEXT: Final = """
from datetime import UTC, datetime


def now_utc() -> datetime:
    return datetime.now(UTC)
"""

DATABASE_CLOCK: Final = """
import time
from uuid import UUID

from sqlalchemy import func, select

statement = select(func.now())
started = time.monotonic()
parsed = UUID("00000000-0000-4000-8000-000000000001")
"""

SOFT_DELETE_ROUTE: Final = '''
"""Never DELETE FROM a table here: soft delete instead (C6)."""

from fastapi import APIRouter

router = APIRouter()


@router.delete("/things/{thing_id}")
async def remove_thing(thing_id: str) -> None:
    await service.remove_thing(thing_id)
'''

BOUND_SQL: Final = """
from sqlalchemy import text

FIND = text("SELECT id FROM giv.things WHERE name = :name")
COUNT = text("SELECT count(*) " "FROM giv.things")


async def find(session, name):
    note = f"Selected {name}"
    await session.execute(FIND, {"name": name})
    return note
"""

CLI_OUTPUT: Final = """
import sys

sys.stdout.write("audit_partitions\\n")
log.info("job_finished")
"""

SESSION_USER: Final = '''
"""Reads rows through the policies; never SET app.user_id here."""

from sqlalchemy.ext.asyncio import AsyncSession


async def find(session: AsyncSession) -> None:
    return None
'''

EXPLAINED_IGNORES: Final = """
first = compute()  # noqa: S608 - the SQL is a constant
second = compute()  # type: ignore[arg-type]  # the stub lacks this overload
third = "# noqa"  # a string, not a comment
"""

KEEPS: Final = [
    pytest.param("ids-and-times", "giv/core/time.py", CLOCK_MODULE_TEXT, id="the-clock-module"),
    pytest.param(
        "ids-and-times", "giv/modules/sample/repository.py", DATABASE_CLOCK, id="database-clock"
    ),
    pytest.param("deletes", "giv/modules/sample/router.py", SOFT_DELETE_ROUTE, id="soft-delete"),
    pytest.param("built-sql", "giv/modules/sample/repository.py", BOUND_SQL, id="bound-sql"),
    pytest.param("prints", "giv/worker/main.py", CLI_OUTPUT, id="cli-output"),
    pytest.param("own-sessions", "giv/core/db/database.py", OWN_SESSIONS, id="inside-core-db"),
    pytest.param(
        "own-sessions", "giv/modules/sample/repository.py", SESSION_USER, id="session-user"
    ),
    pytest.param(
        "unexplained-ignores",
        "giv/modules/sample/service.py",
        EXPLAINED_IGNORES,
        id="explained-ignores",
    ),
]


@pytest.mark.parametrize(("check", "relative", "snippet"), KEEPS)
def test_each_check_lets_allowed_code_through(check: str, relative: str, snippet: str) -> None:
    assert CHECKS[check](parse_source(relative, snippet)) == []


def test_only_an_allow_listed_purge_job_may_delete() -> None:
    purge = parse_source("giv/worker/jobs/purge.py", DELETES)
    assert deletes(purge) != []
    assert deletes(purge, allowed=frozenset({"giv/worker/jobs/purge.py"})) == []
