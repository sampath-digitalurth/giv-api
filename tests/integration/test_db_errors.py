"""giv.core.db.errors.sqlstate reads the code from real refusals by PostgreSQL, so the API
maps them to the right problem reply (docs/conventions/errors.md). The mapping itself is
tested in tests/unit/api/test_errors.py.
"""

from typing import Any, Final
from uuid import UUID

import pytest
from sqlalchemy import TextClause, text
from sqlalchemy.exc import DBAPIError

from giv.core.db import Database
from giv.core.db.errors import (
    CHECK_VIOLATION,
    FOREIGN_KEY_VIOLATION,
    INSUFFICIENT_PRIVILEGE,
    NOT_NULL_VIOLATION,
    UNIQUE_VIOLATION,
    sqlstate,
)
from tests.support.families import CARER_A1

pytestmark = pytest.mark.db

NOWHERE: Final = UUID("00000000-0000-4000-8000-000000000404")
ME: Final = {"user_id": CARER_A1.user_id}

REFUSALS: Final = [
    pytest.param(
        text("INSERT INTO giv.user_settings (user_id) VALUES (:user_id)"),
        ME,
        UNIQUE_VIOLATION,
        id="unique",
    ),
    pytest.param(
        text(
            "UPDATE giv.user_settings SET last_viewed_profile = 'nobody' WHERE user_id = :user_id"
        ),
        ME,
        CHECK_VIOLATION,
        id="check",
    ),
    pytest.param(
        text("UPDATE giv.users SET display_name = NULL WHERE id = :user_id"),
        ME,
        NOT_NULL_VIOLATION,
        id="not-null",
    ),
    pytest.param(
        text(
            "UPDATE giv.user_settings SET default_circle_id = :circle_id WHERE user_id = :user_id"
        ),
        {**ME, "circle_id": NOWHERE},
        FOREIGN_KEY_VIOLATION,
        id="foreign-key",
    ),
    pytest.param(
        text("SELECT count(*) FROM giv.notification_templates"),
        {},
        INSUFFICIENT_PRIVILEGE,
        id="no-privilege",
    ),
]


async def _run_as_carer_a1(database: Database, statement: TextClause, values: Any) -> None:
    async with database.app(CARER_A1.user_id) as session:
        await session.execute(statement, values)


@pytest.mark.parametrize(("statement", "values", "expected"), REFUSALS)
async def test_the_refusal_code_is_read_from_a_real_error(
    database: Database, statement: TextClause, values: Any, expected: str
) -> None:
    with pytest.raises(DBAPIError) as caught:
        await _run_as_carer_a1(database, statement, values)
    assert sqlstate(caught.value) == expected
