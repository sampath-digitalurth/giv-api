"""The identity lookup is cached, so most requests skip it (ADR-0006).

Who may sign in is proven on a real database in tests/api/test_auth.py; this file only
counts lookups.
"""

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from dataclasses import dataclass, field
from typing import Any, Final, Self
from uuid import UUID

from giv.core.auth.identity import IdentityResolver
from giv.core.auth.tokens import TokenClaims
from giv.core.db import ServicePurpose
from tests.support.families import CARER_A1, CARER_A2, STAND_IN_ISSUER, STAND_IN_TENANT

CACHE_SECONDS: Final = 300


def claims_of(object_id: str) -> TokenClaims:
    return TokenClaims(
        issuer=STAND_IN_ISSUER,
        tenant_id=STAND_IN_TENANT,
        object_id=object_id,
        subject=f"sub-{object_id}",
        email=None,
        identity_provider=None,
    )


@dataclass
class _Result:
    value: UUID | None

    def scalar_one_or_none(self) -> UUID | None:
        return self.value


@dataclass
class CountingDatabase:
    """Answers the identity lookup from a dict, and counts the lookups."""

    accounts: dict[str, UUID]
    purposes: list[ServicePurpose] = field(default_factory=list)
    lookups: list[dict[str, Any]] = field(default_factory=list)

    @asynccontextmanager
    async def service(
        self, purpose: ServicePurpose, *, acting_user_id: UUID | None = None
    ) -> AsyncIterator[Self]:
        self.purposes.append(purpose)
        yield self

    async def execute(self, statement: object, parameters: dict[str, Any]) -> _Result:
        self.lookups.append(parameters)
        return _Result(self.accounts.get(parameters["object_id"]))


class Clock:
    def __init__(self) -> None:
        self.now = 50.0

    def __call__(self) -> float:
        return self.now


def resolver_on(
    database: CountingDatabase, clock: Clock, *, cache_seconds: int
) -> IdentityResolver:
    fake: Any = database
    return IdentityResolver(fake, cache_seconds=cache_seconds, clock=clock)


async def test_an_account_is_looked_up_once_then_cached() -> None:
    database = CountingDatabase({CARER_A1.object_id: CARER_A1.user_id})
    resolver = resolver_on(database, Clock(), cache_seconds=CACHE_SECONDS)
    assert await resolver.resolve(claims_of(CARER_A1.object_id)) == CARER_A1.user_id
    assert await resolver.resolve(claims_of(CARER_A1.object_id)) == CARER_A1.user_id
    assert database.purposes == [ServicePurpose.IDENTITY_LOOKUP]
    assert database.lookups == [
        {
            "issuer": STAND_IN_ISSUER,
            "tenant_id": STAND_IN_TENANT,
            "object_id": CARER_A1.object_id,
            "statuses": ["active", "deletion_pending"],
        }
    ]


async def test_the_cache_ends_after_its_time() -> None:
    database, clock = CountingDatabase({CARER_A1.object_id: CARER_A1.user_id}), Clock()
    resolver = resolver_on(database, clock, cache_seconds=CACHE_SECONDS)
    await resolver.resolve(claims_of(CARER_A1.object_id))
    clock.now += CACHE_SECONDS - 1
    await resolver.resolve(claims_of(CARER_A1.object_id))
    assert len(database.lookups) == 1
    clock.now += 1
    await resolver.resolve(claims_of(CARER_A1.object_id))
    assert len(database.lookups) == 2


async def test_a_zero_cache_looks_up_every_time() -> None:
    database = CountingDatabase({CARER_A1.object_id: CARER_A1.user_id})
    resolver = resolver_on(database, Clock(), cache_seconds=0)
    for _ in range(3):
        await resolver.resolve(claims_of(CARER_A1.object_id))
    assert len(database.lookups) == 3


async def test_a_missing_account_is_not_cached() -> None:
    database = CountingDatabase({})
    resolver = resolver_on(database, Clock(), cache_seconds=CACHE_SECONDS)
    assert await resolver.resolve(claims_of(CARER_A2.object_id)) is None
    database.accounts[CARER_A2.object_id] = CARER_A2.user_id
    assert await resolver.resolve(claims_of(CARER_A2.object_id)) == CARER_A2.user_id


async def test_each_identity_has_its_own_entry() -> None:
    database = CountingDatabase(
        {CARER_A1.object_id: CARER_A1.user_id, CARER_A2.object_id: CARER_A2.user_id}
    )
    resolver = resolver_on(database, Clock(), cache_seconds=CACHE_SECONDS)
    assert await resolver.resolve(claims_of(CARER_A1.object_id)) == CARER_A1.user_id
    assert await resolver.resolve(claims_of(CARER_A2.object_id)) == CARER_A2.user_id


async def test_forget_drops_a_user_from_the_cache() -> None:
    database = CountingDatabase({CARER_A1.object_id: CARER_A1.user_id})
    resolver = resolver_on(database, Clock(), cache_seconds=CACHE_SECONDS)
    await resolver.resolve(claims_of(CARER_A1.object_id))
    resolver.forget(CARER_A1.user_id)
    del database.accounts[CARER_A1.object_id]
    assert await resolver.resolve(claims_of(CARER_A1.object_id)) is None
    assert len(database.lookups) == 2
