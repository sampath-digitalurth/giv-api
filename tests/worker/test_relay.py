"""The outbox relay (ADR-0007): each queued email is sent once; failures wait 1, 5 and 30
minutes and the fourth is final; links travel encrypted and are blanked once sent (A9);
nothing personal reaches the logs.
"""

import asyncio
from dataclasses import dataclass, field
from datetime import timedelta
from typing import Any, Final
from uuid import UUID

import pytest

from giv.adapters.email import EmailMessage, FakeEmailSender, SendResult
from giv.core.crypto import LinkCipher, new_link_key
from giv.core.db import Database
from giv.worker.relay import OutboxRelay
from tests.support.families import CARER_A1
from tests.support.logs import LogCapture
from tests.support.rows import (
    add_outbox_email,
    add_template,
    db_now,
    deliveries,
    make_due,
    outbox_row,
)

pytestmark = [pytest.mark.db, pytest.mark.usefixtures("invite_template")]

TEMPLATE: Final = "sample_invite"
SUBJECT: Final = "Your giv invitation"
BODY: Final = "Hello $first_name, open $link to join."
ADDRESS: Final = "invitee.relay@example.test"
FIRST_NAME: Final = "Samplename"
LINK: Final = "https://giv.test/invite/sample-token-7f3a"
CIPHER: Final = LinkCipher.from_setting(f"k1:{new_link_key()}")
OTHER_CIPHER: Final = LinkCipher.from_setting(f"k2:{new_link_key()}")
DELETE_ACCOUNT: Final = "UPDATE giv.users SET status = 'deleted', deleted_at = now() WHERE id = $1"


@pytest.fixture
async def invite_template(superuser: Any) -> None:
    await add_template(superuser, TEMPLATE, subject=SUBJECT, body=BODY)


def invite_payload() -> dict[str, str]:
    """What the API queues for an invite: the link only in encrypted form."""
    return {"first_name": FIRST_NAME, "link_enc": CIPHER.encrypt(LINK)}


async def queue_invite(conn: Any, **options: Any) -> UUID:
    values: dict[str, Any] = {
        "template_code": TEMPLATE,
        "recipient_email": ADDRESS,
        "payload": invite_payload(),
    }
    return await add_outbox_email(conn, **{**values, **options})


def relay_on(database: Database, sender: Any, **options: Any) -> OutboxRelay:
    values: dict[str, Any] = {"worker_id": "relay-test", "cipher": CIPHER, "poll_seconds": 0.01}
    return OutboxRelay(database, sender, **{**values, **options})


@dataclass
class StopAfterSending:
    """A sender that asks the relay to stop once it has sent one email."""

    stop: asyncio.Event
    inner: FakeEmailSender = field(default_factory=FakeEmailSender)

    async def send(self, message: EmailMessage) -> SendResult:
        result = await self.inner.send(message)
        self.stop.set()
        return result

    async def close(self) -> None:
        await self.inner.close()


# ---------------------------------------------------------------- sending


async def test_a_queued_email_is_sent_once(database: Database, superuser: Any) -> None:
    outbox_id = await queue_invite(superuser)
    sender = FakeEmailSender()
    relay = relay_on(database, sender)

    claimed = [await relay.run_once(), await relay.run_once()]

    (message,) = sender.sent
    assert claimed == [1, 0]
    assert message.to.reveal() == ADDRESS
    assert message.subject.reveal() == SUBJECT
    assert message.text.reveal() == f"Hello {FIRST_NAME}, open {LINK} to join."
    assert message.idempotency_key == f"outbox:{outbox_id}"


async def test_a_sent_email_is_recorded_and_its_link_blanked(
    database: Database, superuser: Any
) -> None:
    outbox_id = await queue_invite(superuser)
    await relay_on(database, FakeEmailSender()).run_once()
    row = await outbox_row(superuser, outbox_id)
    assert row["status"] == "sent"
    assert row["sent_at"] is not None
    assert row["attempts"] == 1
    assert row["locked_by"] is None
    assert row["payload"] == {"first_name": FIRST_NAME}
    assert await deliveries(superuser, outbox_id) == [
        {
            "channel": "email",
            "provider": "acs_email",
            "provider_message_id": "fake-1",
            "status": "accepted",
            "response_code": "fake-accepted",
            "error_detail": None,
        }
    ]


async def test_the_address_of_a_user_comes_from_their_account(
    database: Database, superuser: Any
) -> None:
    await queue_invite(superuser, recipient_email=None, recipient_user_id=CARER_A1.user_id)
    sender = FakeEmailSender()
    await relay_on(database, sender).run_once()
    (message,) = sender.sent
    assert message.to.reveal() == CARER_A1.email


async def test_a_deleted_account_is_not_emailed(database: Database, superuser: Any) -> None:
    await superuser.execute(DELETE_ACCOUNT, CARER_A1.user_id)
    outbox_id = await queue_invite(
        superuser, recipient_email=None, recipient_user_id=CARER_A1.user_id
    )
    sender = FakeEmailSender()
    await relay_on(database, sender).run_once()
    row = await outbox_row(superuser, outbox_id)
    assert sender.sent == []
    assert row["status"] == "suppressed"
    assert row["last_error"] == "no-recipient"
    assert row["next_attempt_at"] is None


# ---------------------------------------------------------------- failures and retries


async def test_a_failed_send_is_retried_a_minute_later(database: Database, superuser: Any) -> None:
    outbox_id = await queue_invite(superuser)
    sender = FakeEmailSender(fail_times=1)
    relay = relay_on(database, sender)

    before = await db_now(superuser)
    await relay.run_once()
    failed = await outbox_row(superuser, outbox_id)
    too_early = await relay.run_once()
    await make_due(superuser, outbox_id)
    await relay.run_once()

    assert failed["status"] == "failed"
    assert failed["attempts"] == 1
    assert failed["last_error"] == "fake-failure"
    assert timedelta(minutes=1) <= failed["next_attempt_at"] - before < timedelta(minutes=2)
    assert too_early == 0
    assert (await outbox_row(superuser, outbox_id))["status"] == "sent"
    assert len(sender.sent) == 1
    statuses = [item["status"] for item in await deliveries(superuser, outbox_id)]
    assert statuses == ["error", "accepted"]


async def test_retries_wait_one_five_and_thirty_minutes_then_stop(
    database: Database, superuser: Any
) -> None:
    outbox_id = await queue_invite(superuser)
    relay = relay_on(database, FakeEmailSender(fail_times=10))
    waits: list[int | None] = []
    for _ in range(4):
        before = await db_now(superuser)
        await relay.run_once()
        due = (await outbox_row(superuser, outbox_id))["next_attempt_at"]
        waits.append(None if due is None else round((due - before).total_seconds() / 60))
        await make_due(superuser, outbox_id)

    final = await outbox_row(superuser, outbox_id)
    assert waits == [1, 5, 30, None]
    assert final["status"] == "failed"
    assert final["attempts"] == 4
    assert await relay.run_once() == 0
    assert len(await deliveries(superuser, outbox_id)) == 4


async def test_a_permanent_send_error_is_not_retried(database: Database, superuser: Any) -> None:
    outbox_id = await queue_invite(superuser)
    await relay_on(database, FakeEmailSender(fail_times=1, retryable=False)).run_once()
    row = await outbox_row(superuser, outbox_id)
    assert row["status"] == "failed"
    assert row["last_error"] == "fake-failure"
    assert row["next_attempt_at"] is None


async def test_a_missing_template_is_retried(database: Database, superuser: Any) -> None:
    outbox_id = await queue_invite(superuser, template_code="no_such_template")
    sender = FakeEmailSender()
    await relay_on(database, sender).run_once()
    row = await outbox_row(superuser, outbox_id)
    assert sender.sent == []
    assert row["status"] == "failed"
    assert row["last_error"] == "TemplateNotFound"
    assert row["next_attempt_at"] is not None


async def test_a_missing_template_value_sends_nothing(database: Database, superuser: Any) -> None:
    outbox_id = await queue_invite(superuser, payload={"link_enc": CIPHER.encrypt(LINK)})
    sender = FakeEmailSender()
    await relay_on(database, sender).run_once()
    row = await outbox_row(superuser, outbox_id)
    assert sender.sent == []
    assert row["status"] == "failed"
    assert row["last_error"] == "TemplateRenderFailed"


@pytest.mark.parametrize(
    ("cipher", "link_enc"),
    [
        (None, CIPHER.encrypt(LINK)),
        (OTHER_CIPHER, CIPHER.encrypt(LINK)),
        (CIPHER, "k1:not-a-sealed-link"),
    ],
    ids=["no-keys", "unknown-key", "damaged"],
)
async def test_a_link_that_cannot_be_opened_fails_for_good(
    database: Database, superuser: Any, cipher: LinkCipher | None, link_enc: str
) -> None:
    payload = {"first_name": FIRST_NAME, "link_enc": link_enc}
    outbox_id = await queue_invite(superuser, payload=payload)
    sender = FakeEmailSender()
    await relay_on(database, sender, cipher=cipher).run_once()
    row = await outbox_row(superuser, outbox_id)
    assert sender.sent == []
    assert row["status"] == "failed"
    assert row["last_error"] == "LinkCipherError"
    assert row["next_attempt_at"] is None


# ---------------------------------------------------------------- claiming


async def test_a_row_stuck_in_processing_is_claimed_again(
    database: Database, superuser: Any
) -> None:
    outbox_id = await queue_invite(
        superuser,
        status="processing",
        attempts=1,
        locked_by="gone-relay",
        locked_age=timedelta(minutes=11),
    )
    assert await relay_on(database, FakeEmailSender()).run_once() == 1
    row = await outbox_row(superuser, outbox_id)
    assert row["status"] == "sent"
    assert row["attempts"] == 2


async def test_a_row_another_relay_is_sending_is_left_alone(
    database: Database, superuser: Any
) -> None:
    outbox_id = await queue_invite(
        superuser,
        status="processing",
        attempts=1,
        locked_by="busy-relay",
        locked_age=timedelta(minutes=1),
    )
    sender = FakeEmailSender()
    assert await relay_on(database, sender).run_once() == 0
    assert sender.sent == []
    assert (await outbox_row(superuser, outbox_id))["locked_by"] == "busy-relay"


async def test_two_relays_send_each_email_once(database: Database, superuser: Any) -> None:
    queued = [
        await queue_invite(superuser, recipient_email=f"invitee.{number}@example.test")
        for number in range(5)
    ]
    first, second = FakeEmailSender(), FakeEmailSender()
    claimed = await asyncio.gather(
        relay_on(database, first, worker_id="relay-a").run_once(),
        relay_on(database, second, worker_id="relay-b").run_once(),
    )
    keys = [message.idempotency_key for message in [*first.sent, *second.sent]]
    assert sum(claimed) == 5
    assert sorted(keys) == sorted(f"outbox:{item}" for item in queued)


async def test_more_urgent_emails_go_first(database: Database, superuser: Any) -> None:
    await queue_invite(superuser, priority=5)
    urgent = await queue_invite(superuser, priority=1)
    sender = FakeEmailSender()
    await relay_on(database, sender, batch_size=1).run_once()
    assert [message.idempotency_key for message in sender.sent] == [f"outbox:{urgent}"]


async def test_an_email_scheduled_for_later_waits(database: Database, superuser: Any) -> None:
    await queue_invite(superuser, scheduled_in=timedelta(hours=1))
    assert await relay_on(database, FakeEmailSender()).run_once() == 0


# ---------------------------------------------------------------- running and logging


async def test_the_relay_runs_until_told_to_stop(
    database: Database, superuser: Any, log_output: LogCapture
) -> None:
    outbox_id = await queue_invite(superuser)
    stop = asyncio.Event()
    sender = StopAfterSending(stop)
    await asyncio.wait_for(relay_on(database, sender).run(stop), timeout=30)
    events = [
        line["event"] for line in log_output.events() if line.get("logger") == "giv.worker.relay"
    ]
    assert len(sender.inner.sent) == 1
    assert (await outbox_row(superuser, outbox_id))["status"] == "sent"
    assert events[0] == "relay_started"
    assert events[-1] == "relay_stopped"


async def test_the_relay_logs_ids_and_codes_only(
    database: Database, superuser: Any, log_output: LogCapture
) -> None:
    payload = invite_payload()
    sent = await queue_invite(superuser, payload=payload)
    failed = await queue_invite(
        superuser, recipient_email="invitee.two@example.test", template_code="no_such_template"
    )
    await relay_on(database, FakeEmailSender()).run_once()
    outcomes = {
        line["outbox_id"]: line["event"] for line in log_output.events() if "outbox_id" in line
    }
    assert outcomes == {str(sent): "email_sent", str(failed): "email_failed"}
    for value in (ADDRESS, "invitee.two@example.test", FIRST_NAME, LINK, payload["link_enc"]):
        assert value not in log_output.text
