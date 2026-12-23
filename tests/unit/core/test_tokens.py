"""What a good token gives, and the clock leeway (ADR-0006).

Bad tokens are refused through HTTP in tests/api/test_auth.py.
"""

from datetime import timedelta
from typing import Any, Final

import pytest

from giv.core.auth.jwks import StaticJwks
from giv.core.auth.stand_in import STAND_IN_TENANT, StandInIssuer
from giv.core.auth.tokens import TokenClaims, TokenVerifier
from giv.core.errors import Unauthenticated
from giv.core.time import now_utc
from tests.support.auth import AUDIENCE
from tests.support.families import CARER_A1, STAND_IN_ISSUER

LEEWAY_SECONDS: Final = 60


def verifier_for(issuer: StandInIssuer) -> TokenVerifier:
    return TokenVerifier(
        issuer=STAND_IN_ISSUER,
        audience=AUDIENCE,
        keys=StaticJwks(issuer.jwks()),
        leeway_seconds=LEEWAY_SECONDS,
    )


async def test_a_good_token_says_who_signed_in(stand_in: StandInIssuer) -> None:
    token = stand_in.mint(CARER_A1.object_id, email=CARER_A1.email, extra={"idp": "google.com"})
    claims = await verifier_for(stand_in).verify(token)
    assert claims == TokenClaims(
        issuer=STAND_IN_ISSUER,
        tenant_id=STAND_IN_TENANT,
        object_id=CARER_A1.object_id,
        subject=CARER_A1.subject,
        email=CARER_A1.email,
        identity_provider="google.com",
    )


@pytest.mark.parametrize(
    "extra",
    [{}, {"email": ""}, {"email": 7}, {"idp": ""}, {"idp": ["google.com"]}],
    ids=["absent", "empty-email", "number-email", "empty-idp", "list-idp"],
)
async def test_optional_claims_that_are_empty_or_odd_count_as_missing(
    stand_in: StandInIssuer, extra: dict[str, Any]
) -> None:
    claims = await verifier_for(stand_in).verify(stand_in.mint(CARER_A1.object_id, extra=extra))
    assert claims.email is None
    assert claims.identity_provider is None


@pytest.mark.parametrize(
    "shift",
    [timedelta(hours=-1, seconds=-30), timedelta(seconds=30)],
    ids=["expired-30-seconds-ago", "issued-30-seconds-ahead"],
)
async def test_clock_skew_within_the_leeway_is_allowed(
    stand_in: StandInIssuer, shift: timedelta
) -> None:
    token = stand_in.mint(CARER_A1.object_id, issued_at=now_utc() + shift)
    assert (await verifier_for(stand_in).verify(token)).object_id == CARER_A1.object_id


@pytest.mark.parametrize(
    "shift",
    [timedelta(hours=-1, minutes=-2), timedelta(minutes=2)],
    ids=["expired-2-minutes-ago", "issued-2-minutes-ahead"],
)
async def test_clock_skew_beyond_the_leeway_is_refused(
    stand_in: StandInIssuer, shift: timedelta
) -> None:
    token = stand_in.mint(CARER_A1.object_id, issued_at=now_utc() + shift)
    with pytest.raises(Unauthenticated):
        await verifier_for(stand_in).verify(token)
