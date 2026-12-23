"""Reading the PostgreSQL error code (SQLSTATE) behind a database error.

Real errors from PostgreSQL are read in tests/integration/test_db_errors.py.
"""

import pytest
from sqlalchemy.exc import IntegrityError

from giv.core.db.errors import UNIQUE_VIOLATION, sqlstate


class DriverError(Exception):
    """An error as a database driver raises it, with its code under the given attribute."""

    def __init__(self, code: object = None, *, attribute: str = "sqlstate") -> None:
        super().__init__("driver error")
        if code is not None:
            setattr(self, attribute, code)


def wrapped(driver_error: Exception) -> IntegrityError:
    return IntegrityError("INSERT INTO giv.users", None, driver_error)


@pytest.mark.parametrize("attribute", ["sqlstate", "pgcode"])
def test_the_code_is_read_from_the_driver_error(attribute: str) -> None:
    assert sqlstate(DriverError(UNIQUE_VIOLATION, attribute=attribute)) == UNIQUE_VIOLATION


def test_the_code_is_read_through_sqlalchemy() -> None:
    assert sqlstate(wrapped(DriverError(UNIQUE_VIOLATION))) == UNIQUE_VIOLATION


def test_the_code_is_read_through_a_raised_from_chain() -> None:
    try:
        try:
            raise wrapped(DriverError(UNIQUE_VIOLATION))
        except IntegrityError as exc:
            raise RuntimeError("already invited") from exc
    except RuntimeError as outer:
        found = sqlstate(outer)
    assert found == UNIQUE_VIOLATION


@pytest.mark.parametrize(
    "error",
    [ValueError("no database here"), DriverError(""), DriverError(23505), wrapped(DriverError())],
    ids=["not-a-database-error", "empty-code", "number-code", "driver-without-code"],
)
def test_no_usable_code_gives_none(error: Exception) -> None:
    assert sqlstate(error) is None


def test_a_cycle_in_the_chain_ends() -> None:
    first, second = ValueError("first"), ValueError("second")
    first.__cause__ = second
    second.__cause__ = first
    assert sqlstate(first) is None
