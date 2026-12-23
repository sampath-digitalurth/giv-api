"""Queueing email in the caller's transaction (giv.core.outbox, ADR-0007): a repeat of the
dedupe key is harmless, only circle members queue for a circle, and a rolled-back change
queues nothing.
"""

from typing import Any, Final
from uuid import UUID

import pytest
from sqlalchemy.exc import DBAPIError

from giv.core.db import Database
from giv.core.db.errors import INSUFFICIENT_PRIVILEGE, sqlstate
from giv.core.outbox import enqueue_email
from giv.core.privacy import Sensitive
from tests.support.families import CARER_A1, CIRCLE_A, OUTSIDER

pytestmark = pytest.mark.db

KEY: Final = "test:outbox-1"
COUNT_FOR_KEY: Final = "SELECT count(*) FROM giv.notification_outbox WHERE dedupe_key = $1"


async def queue(database: Database, user_id: UUID, **options: Any) -> bool:
    values: dict[str, Any] = {
        "template_code": "sample_invite",
        "category": "test",
        "dedupe_key": KEY,
        "recipient_email": Sensitive("invitee.outbox@example.test"),
        "circle_id": CIRCLE_A,
    }
    async with database.app(user_id) as session:
        return await enqueue_email(session, **{**values, **options})


async def test_a_dedupe_key_is_queued_once(database: Database, superuser: Any) -> None:
    first = await queue(database, CARER_A1.user_id)
    second = await queue(database, CARER_A1.user_id)
    assert (first, second) == (True, False)
    assert await superuser.fetchval(COUNT_FOR_KEY, KEY) == 1


async def test_an_outsider_may_not_queue_for_a_circle(database: Database) -> None:
    with pytest.raises(DBAPIError) as caught:
        await queue(database, OUTSIDER.user_id)
    assert sqlstate(caught.value) == INSUFFICIENT_PRIVILEGE


async def test_a_message_outside_any_circle_may_be_queued(
    database: Database, superuser: Any
) -> None:
    assert await queue(database, OUTSIDER.user_id, circle_id=None) is True
    assert await superuser.fetchval(COUNT_FOR_KEY, KEY) == 1


class _PlannedFailure(Exception):
    pass


async def _queue_then_fail(database: Database) -> None:
    async with database.app(CARER_A1.user_id) as session:
        await enqueue_email(
            session,
            template_code="sample_invite",
            category="test",
            dedupe_key=KEY,
            recipient_user_id=CARER_A1.user_id,
            circle_id=CIRCLE_A,
        )
        raise _PlannedFailure


async def test_a_rolled_back_change_queues_nothing(database: Database, superuser: Any) -> None:
    with pytest.raises(_PlannedFailure):
        await _queue_then_fail(database)
    assert await superuser.fetchval(COUNT_FOR_KEY, KEY) == 0
