"""The outbox relay (ADR-0007): send queued emails, at least once, without doubles.

One round:
1. Claim up to batch_size due rows in one short transaction: pending and due, failed and
   due for a retry, or stuck in processing past the lock timeout. FOR UPDATE SKIP LOCKED
   lets several relays run side by side without claiming the same row.
2. Render and send each row outside any transaction: no lock is held during a send.
3. Record the result in its own transaction: sent (the encrypted link blanked), or failed
   with the next retry time. A notification_deliveries row is written either way.

Retries wait 1, 5 and 30 minutes; the fourth failure is final. last_error and the logs
hold error codes and ids only.
"""

import asyncio
import contextlib
from dataclasses import dataclass
from typing import Any, Final
from uuid import UUID

from sqlalchemy import Integer, Text, bindparam, text
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.types import Uuid

from giv.adapters.email import EmailMessage, EmailSender, EmailSendError, SendResult
from giv.core.crypto import LinkCipher, LinkCipherError
from giv.core.db import Database, ServicePurpose
from giv.core.logging import get_logger
from giv.core.privacy import Sensitive
from giv.core.types import DeliveryProvider, DeliveryStatus, NotificationChannel, OutboxStatus
from giv.modules.notifications.public import TemplateError, render_email

RETRY_MINUTES: Final = (1, 5, 30)
LINK_FIELD: Final = "link_enc"

log = get_logger(__name__)


def retry_delay(attempts: int) -> int | None:
    """Minutes to wait after the attempts-th failed try, or None when that was the last."""
    if 1 <= attempts <= len(RETRY_MINUTES):
        return RETRY_MINUTES[attempts - 1]
    return None


_CLAIM = (
    text(
        """
        UPDATE giv.notification_outbox AS o
           SET status = :processing,
               attempts = o.attempts + 1,
               locked_by = :worker,
               locked_at = now()
         WHERE o.id IN (
               SELECT c.id
                 FROM giv.notification_outbox AS c
                WHERE c.channel = :channel
                  AND (   (c.status = :pending AND c.scheduled_for <= now())
                       OR (c.status = :failed AND c.next_attempt_at <= now())
                       OR (c.status = :processing
                           AND c.locked_at < now() - CAST(:lock_minutes AS integer) * interval '1 minute'))
                ORDER BY c.priority, c.scheduled_for
                LIMIT :batch
                FOR UPDATE SKIP LOCKED)
        RETURNING o.id, o.template_code, o.payload, o.attempts,
                  COALESCE(o.recipient_email::text,
                           (SELECT u.email::text FROM giv.users AS u
                             WHERE u.id = o.recipient_user_id AND u.deleted_at IS NULL)) AS recipient_email
        """
    )
    .bindparams(
        bindparam("lock_minutes", type_=Integer()),
        bindparam("batch", type_=Integer()),
    )
    .columns(
        id=Uuid(), template_code=Text(), payload=JSONB(), attempts=Integer(), recipient_email=Text()
    )
)

_MARK_SENT = text(
    """
    UPDATE giv.notification_outbox
       SET status = :sent, sent_at = now(), payload = payload - CAST(:link_field AS text),
           locked_by = NULL, locked_at = NULL, next_attempt_at = NULL, last_error = NULL
     WHERE id = :id AND locked_by = :worker
    """
)

_MARK_FAILED = text(
    """
    UPDATE giv.notification_outbox
       SET status = :status, last_error = :error,
           next_attempt_at = now() + CAST(:retry_minutes AS integer) * interval '1 minute',
           locked_by = NULL, locked_at = NULL
     WHERE id = :id AND locked_by = :worker
    """
).bindparams(bindparam("retry_minutes", type_=Integer()))

_INSERT_DELIVERY = text(
    """
    INSERT INTO giv.notification_deliveries
      (outbox_id, channel, provider, provider_message_id, status, response_code, error_detail)
    VALUES
      (:outbox_id, :channel, :provider, :provider_message_id, :status, :response_code, :error_detail)
    """
)


@dataclass(frozen=True, slots=True)
class ClaimedEmail:
    id: UUID
    template_code: str
    payload: dict[str, Any]
    attempts: int
    recipient_email: Sensitive[str] | None


class _NoRecipient(Exception):
    """The row names a user who has no usable address any more."""


class OutboxRelay:
    def __init__(
        self,
        database: Database,
        sender: EmailSender,
        *,
        worker_id: str,
        cipher: LinkCipher | None = None,
        batch_size: int = 20,
        lock_timeout_minutes: int = 10,
        poll_seconds: float = 2.0,
    ) -> None:
        self._db = database
        self._sender = sender
        self._worker_id = worker_id
        self._cipher = cipher
        self._batch_size = batch_size
        self._lock_timeout_minutes = lock_timeout_minutes
        self._poll_seconds = poll_seconds

    async def run(self, stop: asyncio.Event) -> None:
        """Run rounds until stop is set. A round that fails is logged and retried after a pause."""
        log.info("relay_started", worker=self._worker_id)
        while not stop.is_set():
            try:
                handled = await self.run_once()
            except (SQLAlchemyError, OSError) as exc:
                log.error("relay_round_failed", exc_info=exc)
                handled = 0
            if handled == 0:
                with contextlib.suppress(TimeoutError):
                    await asyncio.wait_for(stop.wait(), timeout=self._poll_seconds)
        log.info("relay_stopped", worker=self._worker_id)

    async def run_once(self) -> int:
        """One round. Returns how many rows were claimed."""
        claimed = await self._claim()
        for message in claimed:
            await self._deliver(message)
        if claimed:
            log.info("relay_round", claimed=len(claimed))
        return len(claimed)

    async def _claim(self) -> list[ClaimedEmail]:
        async with self._db.service(ServicePurpose.OUTBOX_RELAY) as session:
            result = await session.execute(
                _CLAIM,
                {
                    "processing": OutboxStatus.PROCESSING.value,
                    "pending": OutboxStatus.PENDING.value,
                    "failed": OutboxStatus.FAILED.value,
                    "channel": NotificationChannel.EMAIL.value,
                    "worker": self._worker_id,
                    "lock_minutes": self._lock_timeout_minutes,
                    "batch": self._batch_size,
                },
            )
            rows = result.all()
        return [
            ClaimedEmail(
                id=row.id,
                template_code=row.template_code,
                payload=dict(row.payload or {}),
                attempts=int(row.attempts),
                recipient_email=Sensitive(row.recipient_email) if row.recipient_email else None,
            )
            for row in rows
        ]

    async def _deliver(self, message: ClaimedEmail) -> None:
        try:
            email = await self._build(message)
        except _NoRecipient:
            await self._record_failure(
                message, code="no-recipient", retryable=False, suppressed=True
            )
            return
        except (TemplateError, LinkCipherError) as exc:
            # Missing templates are configuration: retry, in case it is added in time.
            await self._record_failure(
                message, code=type(exc).__name__, retryable=isinstance(exc, TemplateError)
            )
            return
        try:
            result = await self._sender.send(email)
        except EmailSendError as exc:
            await self._record_failure(message, code=exc.code, retryable=exc.retryable)
            return
        await self._record_success(message, result)

    async def _build(self, message: ClaimedEmail) -> EmailMessage:
        if message.recipient_email is None:
            raise _NoRecipient
        values = {
            key: str(value)
            for key, value in message.payload.items()
            if key != LINK_FIELD and value is not None
        }
        encrypted = message.payload.get(LINK_FIELD)
        if isinstance(encrypted, str):
            if self._cipher is None:
                msg = "no-link-keys"
                raise LinkCipherError(msg)
            values["link"] = self._cipher.decrypt(encrypted)
        async with self._db.service(ServicePurpose.OUTBOX_RELAY) as session:
            rendered = await render_email(
                session, template_code=message.template_code, values=values
            )
        return EmailMessage(
            to=message.recipient_email,
            subject=rendered.subject,
            text=rendered.text,
            idempotency_key=f"outbox:{message.id}",
        )

    async def _record_success(self, message: ClaimedEmail, result: SendResult) -> None:
        async with self._db.service(ServicePurpose.OUTBOX_RELAY) as session:
            await session.execute(
                _MARK_SENT,
                {
                    "sent": OutboxStatus.SENT.value,
                    "link_field": LINK_FIELD,
                    "id": message.id,
                    "worker": self._worker_id,
                },
            )
            await self._insert_delivery(
                session,
                message,
                status=DeliveryStatus.ACCEPTED,
                provider_message_id=result.provider_message_id,
                response_code=result.response_code,
                error=None,
            )
        log.info("email_sent", outbox_id=str(message.id), attempt=message.attempts)

    async def _record_failure(
        self, message: ClaimedEmail, *, code: str, retryable: bool, suppressed: bool = False
    ) -> None:
        retry = retry_delay(message.attempts) if retryable else None
        status = OutboxStatus.SUPPRESSED if suppressed else OutboxStatus.FAILED
        async with self._db.service(ServicePurpose.OUTBOX_RELAY) as session:
            await session.execute(
                _MARK_FAILED,
                {
                    "status": status.value,
                    "error": code,
                    "retry_minutes": retry,
                    "id": message.id,
                    "worker": self._worker_id,
                },
            )
            await self._insert_delivery(
                session,
                message,
                status=DeliveryStatus.ERROR,
                provider_message_id=None,
                response_code=None,
                error=code,
            )
        log.warning(
            "email_failed",
            outbox_id=str(message.id),
            attempt=message.attempts,
            error_code=code,
            retry_in_minutes=retry,
        )

    @staticmethod
    async def _insert_delivery(
        session: AsyncSession,
        message: ClaimedEmail,
        *,
        status: DeliveryStatus,
        provider_message_id: str | None,
        response_code: str | None,
        error: str | None,
    ) -> None:
        await session.execute(
            _INSERT_DELIVERY,
            {
                "outbox_id": message.id,
                "channel": NotificationChannel.EMAIL.value,
                "provider": DeliveryProvider.ACS_EMAIL.value,
                "provider_message_id": provider_message_id,
                "status": status.value,
                "response_code": response_code,
                "error_detail": error,
            },
        )
