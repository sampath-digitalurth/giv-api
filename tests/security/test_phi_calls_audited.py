"""A call that shows health data is marked phi=True and writes a read audit row
(AGENTS.md golden rule 5, A10).

Every call must say whether it shows health data, so none is forgotten. Each GET call
marked phi=True is then made as Carer A1 on family A's ids, and must leave a read row in
giv.audit_log with A1 as the actor and the request's id. Edit calls that return health
data are checked in their own tests, because they need a current ETag.
"""

from typing import Any, Final

import httpx
import pytest
from fastapi.routing import RouteContext

from giv.api.middleware import REQUEST_ID_HEADER
from giv.core.auth.stand_in import StandInIssuer
from tests.support.auth import signed_in
from tests.support.families import CARER_A1
from tests.support.routes import api_routes, call_route, method_of, phi_routes, route_params
from tests.support.rows import audit_rows

ALL_CALLS: Final = route_params(api_routes(), none_yet="No call exists yet")
PHI_READS: Final = route_params(
    [route for route in phi_routes() if method_of(route) == "GET"],
    none_yet="No call shows health data yet (first expected: CIR-02)",
)


@pytest.mark.parametrize("route", ALL_CALLS)
def test_every_call_says_whether_it_shows_health_data(route: RouteContext) -> None:
    extra: dict[str, Any] = route.openapi_extra or {}
    assert isinstance(extra.get("x-phi"), bool)
    assert extra.get("x-requirements")


@pytest.mark.db
@pytest.mark.parametrize("route", PHI_READS)
async def test_a_health_data_read_is_audited(
    db_client: httpx.AsyncClient, superuser: Any, stand_in: StandInIssuer, route: RouteContext
) -> None:
    response = await call_route(db_client, route, headers=signed_in(stand_in, CARER_A1))
    assert response.status_code == 200
    rows = await audit_rows(superuser, response.headers[REQUEST_ID_HEADER])
    reads = [row for row in rows if row["action"] == "read"]
    assert reads != []
    assert {str(row["actor_user_id"]) for row in reads} == {str(CARER_A1.user_id)}
    assert {row["actor_kind"] for row in reads} == {"user"}
    assert all(row["contains_phi"] for row in reads)
