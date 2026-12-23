"""The outbox (habit): a message is a row written in the same transaction as the change
that causes it. The worker sends it later (giv.worker.relay); the API never sends.

The dedupe key makes a repeat harmless: the same key is queued once. Build it from what
makes the message unique, for example f"invite:{invitation_id}:{send_count}".
Payload values must not name the person cared for (NOT-05). Put a link only in encrypted
form, under "link_enc" (giv.core.crypto.LinkCipher, A9).
"""

from collections.abc import Mapping
from typing import Any
from uuid import UUID

from sqlalchemy import CursorResult, bindparam, text
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.ext.asyncio import AsyncSession

from giv.core.privacy import Sensitive
from giv.core.types import NotificationChannel

_INSERT_EMAIL = text(
    """
    INSERT INTO giv.notification_outbox
      (circle_id, recipient_user_id, recipient_email, channel, category, template_code,
       payload, source_table, source_id, dedupe_key, priority)
    VALUES
      (:circle_id, :recipient_user_id, CAST(:recipient_email AS text), :channel, :category,
       :template_code, :payload, :source_table, :source_id, :dedupe_key, :priority)
    ON CONFLICT (dedupe_key) DO NOTHING
    """
).bindparams(bindparam("payload", type_=JSONB))


async def enqueue_email(
    session: AsyncSession,
    *,
    template_code: str,
    category: str,
    dedupe_key: str,
    recipient_email: Sensitive[str] | None = None,
    recipient_user_id: UUID | None = None,
    payload: Mapping[str, Any] | None = None,
    circle_id: UUID | None = None,
    source_table: str | None = None,
    source_id: UUID | None = None,
    priority: int = 5,
) -> bool:
    """Queue one email in the caller's transaction. False means the dedupe key was already queued."""
    if recipient_email is None and recipient_user_id is None:
        msg = "An email needs a recipient address or a recipient user"
        raise ValueError(msg)
    result = await session.execute(
        _INSERT_EMAIL,
        {
            "circle_id": circle_id,
            "recipient_user_id": recipient_user_id,
            "recipient_email": recipient_email.reveal() if recipient_email else None,
            "channel": NotificationChannel.EMAIL.value,
            "category": category,
            "template_code": template_code,
            "payload": dict(payload or {}),
            "source_table": source_table,
            "source_id": source_id,
            "dedupe_key": dedupe_key,
            "priority": priority,
        },
    )
    # No RETURNING: the app key may not read an invitee's outbox row back under row-level security.
    return cursor_rowcount(result) == 1


def cursor_rowcount(result: object) -> int:
    """Rows changed by an INSERT, UPDATE or DELETE run through session.execute()."""
    if isinstance(result, CursorResult):
        return int(result.rowcount)
    msg = "Expected a CursorResult from a data-changing statement"
    raise TypeError(msg)
