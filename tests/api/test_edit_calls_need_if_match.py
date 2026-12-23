"""Every PUT, PATCH and DELETE takes the ETag back in If-Match: 428 when it is missing and
412 when it names another version (A5, AGENTS.md golden rule 7).

The tests run for every edit call under /v1, with family A's ids and the call's example
body, signed in as Carer A1, who may change everything in family A.
"""

from typing import Final

import httpx
import pytest
from fastapi.routing import RouteContext

from giv.core.auth.stand_in import StandInIssuer
from tests.support.auth import signed_in
from tests.support.families import CARER_A1
from tests.support.routes import call_route, edit_routes, header_aliases, route_params

EDIT_CALLS: Final = route_params(
    edit_routes(),
    none_yet="No edit call exists yet (first expected: HOME-01.13, see Q-HOME-01-1)",
)
STALE_VERSION: Final = '"0"'


@pytest.mark.parametrize("route", EDIT_CALLS)
def test_an_edit_call_reads_if_match(route: RouteContext) -> None:
    assert "if-match" in header_aliases(route.dependant)


@pytest.mark.db
@pytest.mark.parametrize("route", EDIT_CALLS)
async def test_an_edit_without_if_match_is_428(
    db_client: httpx.AsyncClient, stand_in: StandInIssuer, route: RouteContext
) -> None:
    response = await call_route(db_client, route, headers=signed_in(stand_in, CARER_A1))
    assert response.status_code == 428
    assert response.json()["code"] == "precondition-required"


@pytest.mark.db
@pytest.mark.parametrize("route", EDIT_CALLS)
async def test_an_edit_of_another_version_is_412(
    db_client: httpx.AsyncClient, stand_in: StandInIssuer, route: RouteContext
) -> None:
    headers = {**signed_in(stand_in, CARER_A1), "If-Match": STALE_VERSION}
    response = await call_route(db_client, route, headers=headers)
    assert response.status_code == 412
    assert response.json()["code"] == "precondition-failed"
