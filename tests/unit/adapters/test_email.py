"""The fake email and push senders behave like the real ones, and hide what they carry."""

import pytest

from giv.adapters.email import EmailMessage, EmailSendError, FakeEmailSender, SendResult
from giv.adapters.push import FakePushSender, PushMessage, PushResult
from giv.core.config import Settings
from giv.core.privacy import Sensitive
from tests.support.logs import capture_logs
from tests.support.planted import PLANTED_EMAIL, PLANTED_LINK, PLANTED_NAME

SUBJECT = "Your giv invitation"


def message(number: int = 1) -> EmailMessage:
    return EmailMessage(
        to=Sensitive(PLANTED_EMAIL),
        subject=Sensitive(SUBJECT),
        text=Sensitive(f"Hello {PLANTED_NAME}, open {PLANTED_LINK}"),
        idempotency_key=f"outbox:{number}",
    )


async def test_the_fake_sender_keeps_each_message() -> None:
    sender = FakeEmailSender()
    first = await sender.send(message(1))
    second = await sender.send(message(2))
    assert first == SendResult(provider_message_id="fake-1", response_code="fake-accepted")
    assert second.provider_message_id == "fake-2"
    assert [item.idempotency_key for item in sender.sent] == ["outbox:1", "outbox:2"]


async def test_the_fake_sender_fails_as_often_as_asked() -> None:
    sender = FakeEmailSender(fail_times=2)
    for _ in range(2):
        with pytest.raises(EmailSendError) as caught:
            await sender.send(message())
        assert caught.value.code == "fake-failure"
        assert caught.value.retryable is True
    await sender.send(message())
    assert len(sender.sent) == 1


async def test_a_failure_can_be_permanent() -> None:
    sender = FakeEmailSender(fail_times=1, retryable=False)
    with pytest.raises(EmailSendError) as caught:
        await sender.send(message())
    assert caught.value.retryable is False


def test_a_message_hides_its_address_and_text() -> None:
    shown = f"{message()!r} {message()}"
    assert PLANTED_EMAIL not in shown
    assert PLANTED_NAME not in shown
    assert PLANTED_LINK not in shown


async def test_the_fake_sender_logs_a_count_only(settings: Settings) -> None:
    logs = capture_logs(settings)
    await FakeEmailSender().send(message())
    assert [item["count"] for item in logs.named("email_kept_in_memory")] == [1]
    assert PLANTED_EMAIL not in logs.text
    assert PLANTED_LINK not in logs.text


async def test_the_fake_push_sender_keeps_each_message() -> None:
    sender = FakePushSender()
    push = PushMessage(
        device_token=Sensitive("planted-device-token"),
        title="giv",
        body="You have a new message",
        idempotency_key="push:1",
    )
    result = await sender.send(push)
    assert result == PushResult(provider_message_id="fake-push-1")
    assert sender.sent == [push]
    assert "planted-device-token" not in repr(push)
