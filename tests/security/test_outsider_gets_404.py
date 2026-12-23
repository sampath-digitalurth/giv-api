"""A caller outside the circle gets 404, never 403, and no hint that the row exists
(AGENTS.md golden rule 6, A3).

The tests run for every call under /v1 whose path names something inside a care circle,
with family A's ids, signed in as the outsider, who has an account and no circle.
"""

from typing import Any, Final
from uuid import UUID

import httpx
import pytest
from fastapi.routing import RouteContext

from giv.core.auth.stand_in import StandInIssuer
from tests.support.auth import signed_in
from tests.support.families import FAMILY_A_IDS, OUTSIDER, PATH_IDS
from tests.support.routes import call_route, circle_routes, route_params

CIRCLE_CALLS: Final = route_params(
    circle_routes(), none_yet="No circle call exists yet (first expected: CIR-01)"
)
NOWHERE_ID: Final = UUID("00000000-0000-4000-8000-000000000404")
"""An id that names no row at all."""


def outsider_headers(issuer: StandInIssuer) -> dict[str, str]:
    """Signed in as the outsider, with an If-Match so edit calls get past the 428."""
    return {**signed_in(issuer, OUTSIDER), "If-Match": '"0"'}


def without_instance(body: dict[str, Any]) -> dict[str, Any]:
    return {key: value for key, value in body.items() if key != "instance"}


@pytest.mark.db
@pytest.mark.parametrize("route", CIRCLE_CALLS)
async def test_an_outsider_gets_404(
    db_client: httpx.AsyncClient, stand_in: StandInIssuer, route: RouteContext
) -> None:
    response = await call_route(db_client, route, headers=outsider_headers(stand_in))
    assert response.status_code == 404
    assert response.json()["code"] == "not-found"
    assert [item for item in FAMILY_A_IDS if str(item) in response.text] == []


@pytest.mark.db
@pytest.mark.parametrize("route", CIRCLE_CALLS)
async def test_a_hidden_row_looks_exactly_like_a_missing_one(
    db_client: httpx.AsyncClient, stand_in: StandInIssuer, route: RouteContext
) -> None:
    headers = outsider_headers(stand_in)
    hidden = await call_route(db_client, route, headers=headers)
    missing = await call_route(
        db_client, route, headers=headers, ids=dict.fromkeys(PATH_IDS, NOWHERE_ID)
    )
    assert hidden.status_code == missing.status_code
    assert without_instance(hidden.json()) == without_instance(missing.json())
