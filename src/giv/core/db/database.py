"""The two doors into the database (A1, ADR-0005).

- db.app(user_id): the app key, a login in role giv_app. Row-level security limits every
  query to rows this user may see. Use it for everything a person asks for. Pass None
  for a signed-out caller: giv_app then sees only rows meant for everyone.
- db.service(ServicePurpose.X): the service key, a login in role giv_service, which the
  policies let through. Only for the purposes listed in docs/architecture/data-access.md;
  tests/architecture/test_service_purposes.py keeps that table and ServicePurpose equal.

Each block is one transaction. The user id is set with set_config(..., true), so it ends
with the transaction and never leaks to the next use of a pooled connection. The block
commits when it ends normally and rolls back on any error.
"""

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from enum import StrEnum
from typing import Final
from uuid import UUID

from sqlalchemy import text
from sqlalchemy.ext.asyncio import (
    AsyncEngine,
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)

from giv.core.config import Settings


class ServicePurpose(StrEnum):
    """Every reason the service key may be used. Add one only with a row in data-access.md."""

    SIGN_UP = "sign_up"
    IDENTITY_LOOKUP = "identity_lookup"
    INVITATION_LOOKUP = "invitation_lookup"
    INVITATION_ACCEPT = "invitation_accept"
    INVITATION_MARK_EXPIRED = "invitation_mark_expired"
    ACCOUNT_DELETION_JOB = "account_deletion_job"
    OUTBOX_RELAY = "outbox_relay"
    AUDIT_PARTITION_JOB = "audit_partition_job"


_SET_USER: Final = text("SELECT set_config('app.user_id', :user_id, true)")
_SET_PURPOSE: Final = text("SELECT set_config('application_name', :name, true)")


async def set_acting_user(session: AsyncSession, user_id: UUID | None) -> None:
    """Set who is acting for the rest of this transaction.

    The audit triggers record this id as the actor. Needed inside a service block once
    the acting user is known, for example right after sign-up creates the user row.
    """
    await session.execute(_SET_USER, {"user_id": str(user_id) if user_id else ""})


def _require_purpose(purpose: object) -> ServicePurpose:
    """Typed callers always pass a member; this also stops untyped ones passing a plain str."""
    if not isinstance(purpose, ServicePurpose):
        msg = "db.service() needs a ServicePurpose member"
        raise TypeError(msg)
    return purpose


class Database:
    def __init__(self, settings: Settings) -> None:
        self._app_engine = _engine(settings.database_url_app.get_secret_value(), settings)
        self._service_engine = _engine(settings.database_url_service.get_secret_value(), settings)
        self._app_sessions = async_sessionmaker(self._app_engine, expire_on_commit=False)
        self._service_sessions = async_sessionmaker(self._service_engine, expire_on_commit=False)

    @property
    def app_engine(self) -> AsyncEngine:
        """For tests that inspect pooled connections. Application code uses app()."""
        return self._app_engine

    @asynccontextmanager
    async def app(self, user_id: UUID | None) -> AsyncIterator[AsyncSession]:
        """One transaction with the app key, as this user (None when signed out)."""
        async with self._app_sessions() as session, session.begin():
            await set_acting_user(session, user_id)
            yield session

    @asynccontextmanager
    async def service(
        self, purpose: ServicePurpose, *, acting_user_id: UUID | None = None
    ) -> AsyncIterator[AsyncSession]:
        """One transaction with the service key, for one named purpose.

        The purpose shows in pg_stat_activity as application_name giv:<purpose>.
        acting_user_id, when known, becomes the actor in audit rows.
        """
        purpose = _require_purpose(purpose)
        async with self._service_sessions() as session, session.begin():
            await session.execute(_SET_PURPOSE, {"name": f"giv:{purpose.value}"})
            await set_acting_user(session, acting_user_id)
            yield session

    async def dispose(self) -> None:
        await self._app_engine.dispose()
        await self._service_engine.dispose()


def _engine(url: str, settings: Settings) -> AsyncEngine:
    return create_async_engine(
        url,
        pool_size=settings.database_pool_size,
        max_overflow=0,
        pool_pre_ping=True,
    )
