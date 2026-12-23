"""The two doors into the database (A1, ADR-0005): giv.core.db.Database.

- db.app(user_id) runs as giv_app with app.user_id set for that transaction only.
- db.service(purpose) runs as giv_service and names its purpose in application_name.
- Each block is one transaction: it commits when it ends and rolls back on an error.
- get_visible_or_404 answers 404 for a hidden row and a missing one alike (A3).
"""

from typing import Any, Final
from uuid import UUID

import pytest
from sqlalchemy import MetaData, text
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column

from giv.core.db import Database, ServicePurpose
from giv.core.db.helpers import get_visible_or_404
from giv.core.errors import NotFound
from tests.support.families import CARER_A1, CIRCLE_A, OUTSIDER

pytestmark = pytest.mark.db

NOWHERE: Final = UUID("00000000-0000-4000-8000-000000000404")
WHO: Final = text(
    "SELECT giv.current_user_id() AS user_id, pg_backend_pid() AS pid,"
    " current_setting('application_name') AS purpose,"
    " pg_has_role(current_user, 'giv_app', 'member') AS app_key,"
    " pg_has_role(current_user, 'giv_service', 'member') AS service_key"
)
SET_PROFILE: Final = text(
    "UPDATE giv.user_settings SET last_viewed_profile = :profile WHERE user_id = :user_id"
)
READ_PROFILE: Final = "SELECT last_viewed_profile FROM giv.user_settings WHERE user_id = $1"


class _Base(DeclarativeBase):
    metadata = MetaData(schema="giv")


class CircleRow(_Base):
    """A test-only mapping of two columns of giv.care_circles."""

    __tablename__ = "care_circles"

    id: Mapped[UUID] = mapped_column(primary_key=True)
    name: Mapped[str]


async def who_am_i(database: Database, user_id: UUID | None) -> dict[str, Any]:
    async with database.app(user_id) as session:
        return dict((await session.execute(WHO)).mappings().one())


async def test_the_app_key_runs_as_the_signed_in_person(database: Database) -> None:
    seen = await who_am_i(database, CARER_A1.user_id)
    assert str(seen["user_id"]) == str(CARER_A1.user_id)
    assert seen["app_key"] is True
    assert seen["service_key"] is False


async def test_a_signed_out_caller_runs_as_nobody(database: Database) -> None:
    seen = await who_am_i(database, None)
    assert seen["user_id"] is None


async def test_the_person_does_not_leak_into_the_next_use_of_a_connection(
    database: Database,
) -> None:
    first = await who_am_i(database, CARER_A1.user_id)
    second = await who_am_i(database, None)
    assert second["pid"] == first["pid"]
    assert second["user_id"] is None


async def test_the_service_key_names_its_purpose(database: Database) -> None:
    async with database.service(ServicePurpose.SIGN_UP) as session:
        seen = dict((await session.execute(WHO)).mappings().one())
    assert seen["purpose"] == "giv:sign_up"
    assert seen["service_key"] is True
    assert seen["app_key"] is False
    assert seen["user_id"] is None


async def test_the_service_key_can_name_the_person_it_acts_for(database: Database) -> None:
    async with database.service(ServicePurpose.SIGN_UP, acting_user_id=CARER_A1.user_id) as session:
        seen = dict((await session.execute(WHO)).mappings().one())
    assert str(seen["user_id"]) == str(CARER_A1.user_id)


def _other_profile(current: str) -> str:
    return "recipient" if current == "self" else "self"


async def test_a_block_commits_when_it_ends(database: Database, superuser: Any) -> None:
    before = await superuser.fetchval(READ_PROFILE, CARER_A1.user_id)
    async with database.app(CARER_A1.user_id) as session:
        await session.execute(
            SET_PROFILE, {"profile": _other_profile(before), "user_id": CARER_A1.user_id}
        )
    assert await superuser.fetchval(READ_PROFILE, CARER_A1.user_id) == _other_profile(before)


class _PlannedFailure(Exception):
    pass


async def _change_then_fail(database: Database, profile: str) -> None:
    async with database.app(CARER_A1.user_id) as session:
        await session.execute(SET_PROFILE, {"profile": profile, "user_id": CARER_A1.user_id})
        raise _PlannedFailure


async def test_an_error_rolls_the_block_back(database: Database, superuser: Any) -> None:
    before = await superuser.fetchval(READ_PROFILE, CARER_A1.user_id)
    with pytest.raises(_PlannedFailure):
        await _change_then_fail(database, _other_profile(before))
    assert await superuser.fetchval(READ_PROFILE, CARER_A1.user_id) == before


async def test_a_visible_row_is_found(database: Database) -> None:
    async with database.app(CARER_A1.user_id) as session:
        circle = await get_visible_or_404(session, CircleRow, CIRCLE_A)
        assert circle.id == CIRCLE_A


async def _look_up(database: Database, user_id: UUID, row_id: UUID) -> None:
    async with database.app(user_id) as session:
        await get_visible_or_404(session, CircleRow, row_id)


@pytest.mark.parametrize(
    ("viewer", "row_id"),
    [(OUTSIDER.user_id, CIRCLE_A), (CARER_A1.user_id, NOWHERE)],
    ids=["hidden", "missing"],
)
async def test_a_hidden_row_and_a_missing_row_are_both_not_found(
    database: Database, viewer: UUID, row_id: UUID
) -> None:
    with pytest.raises(NotFound):
        await _look_up(database, viewer, row_id)
