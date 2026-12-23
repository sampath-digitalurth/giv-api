"""Audit what triggers cannot (A10).

The database's triggers record create, update and delete. The API adds:
- a `read` row for every call that shows health data (routes marked phi=True), and
- a `permission_change` row when someone's permissions change (CIR-03.12).

Call these inside the same transaction as the read or change. The actor comes from
app.user_id, exactly as in the triggers. giv_app may insert audit rows but never read them.
"""

from collections.abc import Sequence
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from giv.core.logging import current_request_id
from giv.core.types import ActorKind, AuditAction

_INSERT = text(
    """
    INSERT INTO giv.audit_log
      (actor_user_id, actor_kind, circle_id, care_recipient_id, action, entity_table,
       entity_id, contains_phi, changed_fields, reason, request_id)
    VALUES
      (giv.current_user_id(),
       CASE WHEN giv.current_user_id() IS NULL THEN CAST(:service_kind AS text)
            ELSE CAST(:user_kind AS text) END,
       :circle_id, :care_recipient_id, :action, :entity_table,
       :entity_id, :contains_phi, :changed_fields, :reason, :request_id)
    """
)


async def record_read(
    session: AsyncSession,
    *,
    entity_table: str,
    entity_id: UUID | None,
    circle_id: UUID | None = None,
    care_recipient_id: UUID | None = None,
    reason: str | None = None,
) -> None:
    await _insert(
        session,
        action=AuditAction.READ,
        entity_table=entity_table,
        entity_id=entity_id,
        circle_id=circle_id,
        care_recipient_id=care_recipient_id,
        changed_fields=None,
        reason=reason,
    )


async def record_permission_change(
    session: AsyncSession,
    *,
    entity_table: str,
    entity_id: UUID | None,
    circle_id: UUID,
    changed_fields: Sequence[str],
    reason: str | None = None,
) -> None:
    """changed_fields holds column or permission names only, never values."""
    await _insert(
        session,
        action=AuditAction.PERMISSION_CHANGE,
        entity_table=entity_table,
        entity_id=entity_id,
        circle_id=circle_id,
        care_recipient_id=None,
        changed_fields=list(changed_fields),
        reason=reason,
    )


async def _insert(
    session: AsyncSession,
    *,
    action: AuditAction,
    entity_table: str,
    entity_id: UUID | None,
    circle_id: UUID | None,
    care_recipient_id: UUID | None,
    changed_fields: list[str] | None,
    reason: str | None,
) -> None:
    await session.execute(
        _INSERT,
        {
            "service_kind": ActorKind.SERVICE.value,
            "user_kind": ActorKind.USER.value,
            "circle_id": circle_id,
            "care_recipient_id": care_recipient_id,
            "action": action.value,
            "entity_table": entity_table,
            "entity_id": entity_id,
            "contains_phi": True,
            "changed_fields": changed_fields,
            "reason": reason,
            "request_id": current_request_id(),
        },
    )
