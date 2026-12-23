"""Audit rows the API writes (giv.core.audit, A10): who read or changed what, under the
request's id. The app key may write audit rows but never read them.
"""

from typing import Any, Final

import pytest
from sqlalchemy import text
from sqlalchemy.exc import DBAPIError

from giv.core.audit import record_permission_change, record_read
from giv.core.db import Database, ServicePurpose
from giv.core.db.errors import INSUFFICIENT_PRIVILEGE, sqlstate
from giv.core.logging import bind_request_context
from tests.support.families import CARER_A1, CIRCLE_A, MEMBERSHIP_A2, RECIPIENT_A
from tests.support.rows import audit_rows

pytestmark = pytest.mark.db

REQUEST: Final = "audit-test-request"
READ_AUDIT: Final = text("SELECT count(*) FROM giv.audit_log")


async def test_a_read_is_recorded_with_the_reader(database: Database, superuser: Any) -> None:
    bind_request_context(REQUEST)
    async with database.app(CARER_A1.user_id) as session:
        await record_read(
            session,
            entity_table="care_recipients",
            entity_id=RECIPIENT_A,
            circle_id=CIRCLE_A,
            care_recipient_id=RECIPIENT_A,
        )
    (row,) = await audit_rows(superuser, REQUEST)
    assert row["action"] == "read"
    assert row["actor_kind"] == "user"
    assert str(row["actor_user_id"]) == str(CARER_A1.user_id)
    assert row["entity_table"] == "care_recipients"
    assert str(row["entity_id"]) == str(RECIPIENT_A)
    assert str(row["circle_id"]) == str(CIRCLE_A)
    assert row["contains_phi"] is True


async def test_a_permission_change_names_the_fields_only(
    database: Database, superuser: Any
) -> None:
    bind_request_context(REQUEST)
    async with database.app(CARER_A1.user_id) as session:
        await record_permission_change(
            session,
            entity_table="membership_permissions",
            entity_id=MEMBERSHIP_A2,
            circle_id=CIRCLE_A,
            changed_fields=["effect"],
        )
    (row,) = await audit_rows(superuser, REQUEST)
    assert row["action"] == "permission_change"
    assert list(row["changed_fields"]) == ["effect"]
    assert str(row["actor_user_id"]) == str(CARER_A1.user_id)


@pytest.mark.parametrize(
    ("acting_user_id", "kind"),
    [(None, "service"), (CARER_A1.user_id, "user")],
    ids=["for-nobody", "for-a-person"],
)
async def test_the_service_key_is_recorded_as_the_service_or_the_person(
    database: Database, superuser: Any, acting_user_id: Any, kind: str
) -> None:
    bind_request_context(REQUEST)
    async with database.service(ServicePurpose.SIGN_UP, acting_user_id=acting_user_id) as session:
        await record_read(session, entity_table="users", entity_id=CARER_A1.user_id)
    (row,) = await audit_rows(superuser, REQUEST)
    assert row["actor_kind"] == kind
    assert (row["actor_user_id"] is None) == (acting_user_id is None)


async def _read_the_audit_log(database: Database) -> None:
    async with database.app(CARER_A1.user_id) as session:
        await session.execute(READ_AUDIT)


async def test_the_app_key_cannot_read_the_audit_log(database: Database) -> None:
    with pytest.raises(DBAPIError) as caught:
        await _read_the_audit_log(database)
    assert sqlstate(caught.value) == INSUFFICIENT_PRIVILEGE
