"""From a checked token to users.id (ADR-0006).

The lookup uses the service key with the identity_lookup purpose: before we know who
the caller is, the app key can see nothing. It also stamps last_login_at. Results are
kept for identity_cache_seconds, so most requests skip the lookup.
"""

import time
from collections.abc import Callable
from typing import Final
from uuid import UUID

from sqlalchemy import bindparam, text
from sqlalchemy.dialects.postgresql import ARRAY
from sqlalchemy.types import Text

from giv.core.auth.tokens import TokenClaims
from giv.core.db.database import Database, ServicePurpose
from giv.core.types import UserStatus

SIGN_IN_STATUSES: Final = (UserStatus.ACTIVE, UserStatus.DELETION_PENDING)
_MAX_ENTRIES: Final = 10_000

_LOOKUP = text(
    """
    UPDATE giv.user_identities AS ui
       SET last_login_at = now()
      FROM giv.users AS u
     WHERE ui.issuer = :issuer
       AND ui.tenant_id = :tenant_id
       AND ui.object_id = :object_id
       AND u.id = ui.user_id
       AND u.deleted_at IS NULL
       AND u.status = ANY(:statuses)
    RETURNING ui.user_id
    """
).bindparams(bindparam("statuses", type_=ARRAY(Text())))

type IdentityKey = tuple[str, str, str]


class IdentityResolver:
    def __init__(
        self,
        database: Database,
        *,
        cache_seconds: int,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self._database = database
        self._cache_seconds = cache_seconds
        self._clock = clock
        self._cache: dict[IdentityKey, tuple[UUID, float]] = {}

    async def resolve(self, claims: TokenClaims) -> UUID | None:
        """The users.id behind this token, or None when no usable account exists yet."""
        key: IdentityKey = (claims.issuer, claims.tenant_id, claims.object_id)
        now = self._clock()
        cached = self._cache.get(key)
        if cached is not None and cached[1] > now:
            return cached[0]
        async with self._database.service(ServicePurpose.IDENTITY_LOOKUP) as session:
            result = await session.execute(
                _LOOKUP,
                {
                    "issuer": claims.issuer,
                    "tenant_id": claims.tenant_id,
                    "object_id": claims.object_id,
                    "statuses": [status.value for status in SIGN_IN_STATUSES],
                },
            )
            user_id = result.scalar_one_or_none()
        if user_id is not None and self._cache_seconds > 0:
            if len(self._cache) >= _MAX_ENTRIES:
                self._cache.clear()
            self._cache[key] = (user_id, now + self._cache_seconds)
        return user_id

    def forget(self, user_id: UUID) -> None:
        """Drop cached entries for a user, for example after sign-out or a deletion request."""
        for key, (cached_id, _) in list(self._cache.items()):
            if cached_id == user_id:
                del self._cache[key]
