"""The code's copies of the schema match the team's SQL (AGENTS.md golden rule 9, ADR-0004).

- Every mapped table and column exists in schema giv, with the same nullability and a
  matching type (models map only what exists).
- Every StrEnum in giv.core.types.CHECK_SOURCES holds exactly its CHECK list's values.
- Every StrEnum in REFERENCE_ROWS holds exactly the keys of its reference table.

The database is a fresh copy of the template that tools/dbload.py builds from db/schema/.
"""

import importlib
import re
from enum import StrEnum
from typing import Any, Final

import pytest
from sqlalchemy import (
    ARRAY,
    JSON,
    BigInteger,
    Boolean,
    Date,
    DateTime,
    Integer,
    LargeBinary,
    Numeric,
    SmallInteger,
    String,
    Table,
    Uuid,
    column,
    select,
    table,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import DeclarativeBase
from sqlalchemy.types import TypeEngine

import giv.core.types
from giv.core.db import Database
from giv.core.types import CHECK_SOURCES, REFERENCE_ROWS
from tests.support.source import source_files

SCHEMA: Final = "giv"

COLUMNS: Final = """
    SELECT table_name, column_name, is_nullable = 'YES' AS nullable, udt_name
      FROM information_schema.columns
     WHERE table_schema = 'giv'
"""

SINGLE_COLUMN_CHECKS: Final = """
    SELECT pg_get_constraintdef(c.oid) AS definition
      FROM pg_constraint AS c
      JOIN pg_class AS t ON t.oid = c.conrelid
      JOIN pg_namespace AS n ON n.oid = t.relnamespace
      JOIN pg_attribute AS a ON a.attrelid = t.oid AND a.attnum = c.conkey[1]
     WHERE n.nspname = 'giv'
       AND t.relname = $1
       AND a.attname = $2
       AND c.contype = 'c'
       AND cardinality(c.conkey) = 1
"""

QUOTED: Final = re.compile(r"'((?:[^']|'')*)'")

FAMILIES: Final[list[tuple[type[TypeEngine[Any]], frozenset[str]]]] = [
    (JSONB, frozenset({"jsonb"})),
    (JSON, frozenset({"json", "jsonb"})),
    (BigInteger, frozenset({"int8"})),
    (SmallInteger, frozenset({"int2"})),
    (Integer, frozenset({"int2", "int4", "int8"})),
    (Boolean, frozenset({"bool"})),
    (Date, frozenset({"date"})),
    (Uuid, frozenset({"uuid"})),
    (Numeric, frozenset({"numeric"})),
    (LargeBinary, frozenset({"bytea"})),
    (String, frozenset({"text", "varchar", "citext", "bpchar"})),
]
"""Mapped type -> the PostgreSQL types (udt_name) it may stand for. Order matters: subclasses
come before the types they extend."""


def mapped_tables() -> list[Table]:
    """Every table a module maps, from each models.py under src/giv."""
    tables: dict[str, Table] = {}
    for source in source_files():
        if source.path.name != "models.py":
            continue
        module = importlib.import_module(source.module)
        for value in vars(module).values():
            if (
                isinstance(value, type)
                and issubclass(value, DeclarativeBase)
                and value is not DeclarativeBase
            ):
                tables.update(value.metadata.tables)
    return sorted(tables.values(), key=lambda item: item.fullname)


def udt_names(kind: TypeEngine[Any]) -> frozenset[str]:
    """The PostgreSQL type names a mapped type may stand for."""
    if isinstance(kind, ARRAY):
        return frozenset(f"_{name}" for name in udt_names(kind.item_type))
    if isinstance(kind, DateTime):
        return frozenset({"timestamptz" if kind.timezone else "timestamp"})
    for family, names in FAMILIES:
        if isinstance(kind, family):
            return names
    pytest.fail(f"No PostgreSQL type known for {kind!r}: add it to FAMILIES")


MAPPED: Final = [pytest.param(item, id=item.name) for item in mapped_tables()]
CHECKED: Final = [
    pytest.param(enum, table_name, column_name, id=f"{enum.__name__}-{table_name}.{column_name}")
    for enum, places in CHECK_SOURCES.items()
    for table_name, column_name in places
]
REFERENCED: Final = [
    pytest.param(enum, place, id=enum.__name__) for enum, place in REFERENCE_ROWS.items()
]


def test_models_exist() -> None:
    assert MAPPED != []
    assert {item.schema for item in mapped_tables()} == {SCHEMA}


def test_every_enum_in_types_is_compared_with_the_database() -> None:
    enums = {
        value
        for value in vars(giv.core.types).values()
        if isinstance(value, type) and issubclass(value, StrEnum) and value is not StrEnum
    }
    assert enums == set(CHECK_SOURCES) | set(REFERENCE_ROWS)


@pytest.mark.db
@pytest.mark.parametrize("mapped", MAPPED)
async def test_mapped_columns_match_the_database(mapped: Table, superuser: Any) -> None:
    found = {
        (row["table_name"], row["column_name"]): (row["nullable"], row["udt_name"])
        for row in await superuser.fetch(COLUMNS)
    }
    problems: list[str] = []
    for item in mapped.columns:
        actual = found.get((mapped.name, item.name))
        if actual is None:
            problems.append(f"{mapped.name}.{item.name} does not exist")
            continue
        nullable, udt_name = actual
        if nullable != item.nullable:
            problems.append(f"{mapped.name}.{item.name}: nullable is {nullable} in the database")
        if udt_name not in udt_names(item.type):
            problems.append(f"{mapped.name}.{item.name}: the database type is {udt_name}")
    assert problems == []


@pytest.mark.db
@pytest.mark.parametrize(("enum", "table_name", "column_name"), CHECKED)
async def test_each_enum_copies_its_check_list(
    enum: type[StrEnum], table_name: str, column_name: str, superuser: Any
) -> None:
    definitions = [
        row["definition"]
        for row in await superuser.fetch(SINGLE_COLUMN_CHECKS, table_name, column_name)
    ]
    allowed = {
        value.replace("''", "'")
        for definition in definitions
        for value in QUOTED.findall(definition)
    }
    assert definitions != []
    assert allowed == {member.value for member in enum}


@pytest.mark.db
@pytest.mark.parametrize(("enum", "place"), REFERENCED)
async def test_each_enum_copies_its_reference_rows(
    enum: type[StrEnum], place: tuple[str, str], database: Database
) -> None:
    table_name, key = place
    rows = table(table_name, column(key), schema=SCHEMA)
    async with database.app(None) as session:
        keys = set((await session.execute(select(rows.c[key]))).scalars())
    assert keys == {member.value for member in enum}
