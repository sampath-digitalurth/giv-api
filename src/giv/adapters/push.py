"""Push sending (APNs and FCM). Not used yet: push arrives with a later sprint.

The shape matches the email adapter so the relay can grow a push branch without changes
to callers. Push text must never hold health details (lock screens show it).
"""

from dataclasses import dataclass, field
from typing import Protocol

from giv.core.privacy import Sensitive


@dataclass(frozen=True, slots=True)
class PushMessage:
    device_token: Sensitive[str]
    title: str
    body: str
    idempotency_key: str


@dataclass(frozen=True, slots=True)
class PushResult:
    provider_message_id: str | None
    token_invalid: bool = False


class PushSender(Protocol):
    async def send(self, message: PushMessage) -> PushResult: ...


@dataclass
class FakePushSender:
    sent: list[PushMessage] = field(default_factory=list)

    async def send(self, message: PushMessage) -> PushResult:
        self.sent.append(message)
        return PushResult(provider_message_id=f"fake-push-{len(self.sent)}")
