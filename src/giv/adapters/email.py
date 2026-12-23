"""Email sending (ADR-0015). Only the worker sends; everything else queues to the outbox.

EmailSendError carries a short code (never the provider's message, which can quote the
address) and whether a retry may help.
"""

from dataclasses import dataclass, field
from typing import Any, Protocol

from giv.core.logging import get_logger
from giv.core.privacy import Sensitive

log = get_logger(__name__)


@dataclass(frozen=True, slots=True)
class EmailMessage:
    to: Sensitive[str]
    subject: Sensitive[str]
    text: Sensitive[str]
    idempotency_key: str


@dataclass(frozen=True, slots=True)
class SendResult:
    provider_message_id: str | None
    response_code: str


class EmailSendError(Exception):
    def __init__(self, code: str, *, retryable: bool) -> None:
        super().__init__(code)
        self.code = code
        self.retryable = retryable


class EmailSender(Protocol):
    async def send(self, message: EmailMessage) -> SendResult: ...

    async def close(self) -> None: ...


@dataclass
class FakeEmailSender:
    """Keeps messages in memory. fail_times makes the next sends fail, for retry tests."""

    fail_times: int = 0
    retryable: bool = True
    sent: list[EmailMessage] = field(default_factory=list)

    async def send(self, message: EmailMessage) -> SendResult:
        if self.fail_times > 0:
            self.fail_times -= 1
            raise EmailSendError("fake-failure", retryable=self.retryable)
        self.sent.append(message)
        log.info("email_kept_in_memory", count=len(self.sent))
        return SendResult(
            provider_message_id=f"fake-{len(self.sent)}", response_code="fake-accepted"
        )

    async def close(self) -> None:
        return None


class AcsEmailSender:
    """Azure Communication Services email, signed in with the managed identity.

    Unchecked against a live resource: run the CIR-04 test plan on staging before relying on it.
    """

    def __init__(self, *, endpoint: str, sender_address: str, credential: Any) -> None:
        from azure.communication.email.aio import EmailClient

        self._client = EmailClient(endpoint, credential)
        self._sender_address = sender_address

    async def send(self, message: EmailMessage) -> SendResult:
        from azure.core.exceptions import AzureError, HttpResponseError

        content = {
            "senderAddress": self._sender_address,
            "recipients": {"to": [{"address": message.to.reveal()}]},
            "content": {"subject": message.subject.reveal(), "plainText": message.text.reveal()},
        }
        try:
            poller = await self._client.begin_send(content)
            result = await poller.result()
        except HttpResponseError as exc:
            status = exc.status_code or 0
            raise EmailSendError(
                f"acs-http-{status}", retryable=status in {408, 429} or status >= 500
            ) from None
        except AzureError as exc:
            raise EmailSendError(f"acs-{type(exc).__name__}", retryable=True) from None
        message_id = result.get("id") if isinstance(result, dict) else None
        status_text = result.get("status") if isinstance(result, dict) else None
        return SendResult(
            provider_message_id=str(message_id) if message_id else None,
            response_code=str(status_text or "accepted"),
        )

    async def close(self) -> None:
        await self._client.close()
