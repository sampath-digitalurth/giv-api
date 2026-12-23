"""Arrange and read rows as the superuser, which row-level security does not limit.

Tests arrange their own rows here and never through the code under test. The SQL is
static with $n parameters; emails are passed as text and stored as citext by PostgreSQL.
"""

import secrets
from collections.abc import Sequence
from datetime import datetime, timedelta
from typing import Any
from uuid import UUID

_ADD_CONFIG = """
    INSERT INTO giv.app_config_entries (config_key, version, value, effective_from, effective_to)
    SELECT $1::text, COALESCE(MAX(version), 0) + 1, $2::jsonb,
           now() + $3::interval, now() + $4::interval
      FROM giv.app_config_entries
     WHERE config_key = $1::text
    RETURNING version
"""

_END_CONFIG = """
    UPDATE giv.app_config_entries
       SET effective_to = now() - interval '1 second'
     WHERE config_key = $1::text
"""

_SET_FLAG = """
    INSERT INTO giv.feature_flags (flag_key, enabled, platforms, min_app_version)
    VALUES ($1, $2, $3::text[], $4)
    ON CONFLICT (flag_key) DO UPDATE
       SET enabled = EXCLUDED.enabled,
           platforms = EXCLUDED.platforms,
           min_app_version = EXCLUDED.min_app_version
"""

_KEEP_FLAG = """
    INSERT INTO giv.feature_flags (flag_key, enabled, platforms, min_app_version)
    VALUES ($1, $2, $3::text[], $4)
    ON CONFLICT (flag_key) DO NOTHING
"""

_ADD_OVERRIDE = """
    INSERT INTO giv.feature_flag_overrides (flag_key, user_id, circle_id, enabled, created_at)
    VALUES ($1, $2, $3, $4, now() - $5::interval)
"""

_ADD_TEMPLATE = """
    INSERT INTO giv.notification_templates
      (code, channel, locale, version, subject, body, is_active)
    VALUES ($1, $2, $3, $4, $5, $6, $7)
"""

_ADD_OUTBOX_EMAIL = """
    INSERT INTO giv.notification_outbox
      (circle_id, recipient_user_id, recipient_email, channel, category, template_code,
       payload, dedupe_key, priority, scheduled_for, status, attempts, locked_by, locked_at)
    VALUES
      ($1, $2, CAST($3 AS text), 'email', 'test', $4,
       $5::jsonb, $6, $7, now() + $8::interval, $9, $10, $11, now() - $12::interval)
    RETURNING id
"""

_OUTBOX_ROW = """
    SELECT status, attempts, payload, last_error, next_attempt_at, scheduled_for,
           locked_by, locked_at, sent_at, recipient_email::text AS recipient_email
      FROM giv.notification_outbox
     WHERE id = $1
"""

_DELIVERIES = """
    SELECT channel, provider, provider_message_id, status, response_code, error_detail
      FROM giv.notification_deliveries
     WHERE outbox_id = $1
     ORDER BY attempted_at, id
"""

_DUE_NOW = """
    UPDATE giv.notification_outbox
       SET next_attempt_at = now() - interval '1 second'
     WHERE id = $1 AND next_attempt_at IS NOT NULL
"""

_AUDIT_ROWS = """
    SELECT actor_user_id, actor_kind, circle_id, care_recipient_id, action, entity_table,
           entity_id, contains_phi, changed_fields, reason, request_id
      FROM giv.audit_log
     WHERE request_id = $1
     ORDER BY occurred_at
"""


async def add_config_version(
    conn: Any,
    key: str,
    value: Any,
    *,
    starts: timedelta = timedelta(minutes=-1),
    ends: timedelta | None = None,
) -> int:
    """Add the next version of a configuration entry. starts and ends are offsets from now."""
    version: int = await conn.fetchval(_ADD_CONFIG, key, value, starts, ends)
    return version


async def end_config(conn: Any, key: str) -> None:
    """Take every version of a configuration entry out of effect."""
    await conn.execute(_END_CONFIG, key)


async def add_flag(
    conn: Any,
    key: str,
    *,
    enabled: bool = False,
    platforms: Sequence[str] = ("ios", "android"),
    min_app_version: str | None = None,
    keep_existing: bool = False,
) -> None:
    """Create or reset a feature flag. keep_existing leaves a flag the seed already made."""
    sql = _KEEP_FLAG if keep_existing else _SET_FLAG
    await conn.execute(sql, key, enabled, list(platforms), min_app_version)


async def add_override(
    conn: Any,
    key: str,
    *,
    enabled: bool,
    user_id: UUID | None = None,
    circle_id: UUID | None = None,
    age: timedelta = timedelta(0),
) -> None:
    """A flag override for one user or one circle, made `age` ago."""
    await conn.execute(_ADD_OVERRIDE, key, user_id, circle_id, enabled, age)


async def add_template(
    conn: Any,
    code: str,
    *,
    body: str,
    subject: str | None = None,
    version: int = 1,
    locale: str = "en-US",
    is_active: bool = True,
    channel: str = "email",
) -> None:
    await conn.execute(_ADD_TEMPLATE, code, channel, locale, version, subject, body, is_active)


async def add_outbox_email(
    conn: Any,
    *,
    template_code: str,
    recipient_email: str | None = None,
    recipient_user_id: UUID | None = None,
    circle_id: UUID | None = None,
    payload: dict[str, Any] | None = None,
    priority: int = 5,
    scheduled_in: timedelta = timedelta(0),
    status: str = "pending",
    attempts: int = 0,
    locked_by: str | None = None,
    locked_age: timedelta | None = None,
) -> UUID:
    """Queue one email row directly, in any state a test needs."""
    outbox_id: UUID = await conn.fetchval(
        _ADD_OUTBOX_EMAIL,
        circle_id,
        recipient_user_id,
        recipient_email,
        template_code,
        payload or {},
        f"test:{secrets.token_hex(8)}",
        priority,
        scheduled_in,
        status,
        attempts,
        locked_by,
        locked_age,
    )
    return outbox_id


async def outbox_row(conn: Any, outbox_id: UUID) -> dict[str, Any]:
    row = await conn.fetchrow(_OUTBOX_ROW, outbox_id)
    return dict(row)


async def deliveries(conn: Any, outbox_id: UUID) -> list[dict[str, Any]]:
    return [dict(row) for row in await conn.fetch(_DELIVERIES, outbox_id)]


async def make_due(conn: Any, outbox_id: UUID) -> None:
    """Move a failed row's next attempt into the past, instead of waiting for it."""
    await conn.execute(_DUE_NOW, outbox_id)


async def audit_rows(conn: Any, request_id: str) -> list[dict[str, Any]]:
    return [dict(row) for row in await conn.fetch(_AUDIT_ROWS, request_id)]


async def db_now(conn: Any) -> datetime:
    """The database clock, which stamps every stored time."""
    value: datetime = await conn.fetchval("SELECT clock_timestamp()")
    return value
