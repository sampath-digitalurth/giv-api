"""The API's routes, for the generic tests that check every call the same way.

The routes come from giv.api.routers.api_router, so each new call is checked as soon as
it is mounted. While no call of a kind exists yet, its generic test shows one skipped
placeholder that says which call is expected first.

FastAPI keeps an included route as declared, without the prefixes, path parameters and
dependencies its routers add. So the routes are walked with iter_route_contexts: each
RouteContext gives the call as the app serves it, with path, path_format, methods,
param_convertors, dependant, body_field and openapi_extra.
"""

from collections.abc import Mapping, Sequence
from typing import Any, Final

import httpx
import pytest
from fastapi.dependencies.models import Dependant
from fastapi.routing import APIRoute, RouteContext, iter_route_contexts
from pydantic import BaseModel

from giv.api.routers import api_router
from tests.support.families import PATH_IDS

EDIT_METHODS: Final = frozenset({"PUT", "PATCH", "DELETE"})
CIRCLE_PARAMS: Final = frozenset(
    {"circle_id", "care_recipient_id", "recipient_id", "membership_id", "invitation_id"}
)
"""Path parameters that name something inside a care circle."""


def api_routes() -> list[RouteContext]:
    """Every call under /v1, as the app serves it."""
    return [
        context
        for context in iter_route_contexts(api_router.routes)
        if isinstance(context.route, APIRoute)
    ]


def route_id(route: RouteContext) -> str:
    return str(route.name)


def route_params(routes: Sequence[RouteContext], *, none_yet: str) -> list[Any]:
    """pytest parameters, one per route; a skipped placeholder while there is none."""
    if not routes:
        return [pytest.param(None, marks=pytest.mark.skip(reason=none_yet), id="none-yet")]
    return [pytest.param(route, id=route_id(route)) for route in routes]


def edit_routes() -> list[RouteContext]:
    return [route for route in api_routes() if (route.methods or set()) & EDIT_METHODS]


def circle_routes() -> list[RouteContext]:
    return [route for route in api_routes() if CIRCLE_PARAMS & set(route.param_convertors)]


def phi_routes() -> list[RouteContext]:
    return [route for route in api_routes() if (route.openapi_extra or {}).get("x-phi") is True]


def method_of(route: RouteContext) -> str:
    return sorted(route.methods or ())[0]


def fill_path(route: RouteContext, ids: Mapping[str, object] = PATH_IDS) -> str:
    """The route's path with a real id of family A in each parameter."""
    names = sorted(route.param_convertors)
    missing = [name for name in names if name not in ids]
    if missing:
        pytest.fail(
            f"{route.path}: add {missing} to PATH_IDS in tests/support/families.py", pytrace=False
        )
    return str(route.path_format).format(**{name: str(ids[name]) for name in names})


def example_body(route: RouteContext) -> Any:
    """The first example of the route's request body, or None when it takes no body."""
    if route.body_field is None:
        return None
    model = route.body_field.field_info.annotation
    examples: list[Any] = []
    if isinstance(model, type) and issubclass(model, BaseModel):
        examples = model.model_json_schema(by_alias=True).get("examples") or []
    if not examples:
        pytest.fail(
            f"{route.path}: give the request model an example, "
            'model_config = ConfigDict(json_schema_extra={"examples": [...]})',
            pytrace=False,
        )
    return examples[0]


async def call_route(
    client: httpx.AsyncClient,
    route: RouteContext,
    *,
    headers: Mapping[str, str],
    ids: Mapping[str, object] = PATH_IDS,
) -> httpx.Response:
    """Call a route with family A's ids in the path and its example body."""
    body = example_body(route)
    path = fill_path(route, ids)
    if body is None:
        return await client.request(method_of(route), path, headers=dict(headers))
    return await client.request(method_of(route), path, headers=dict(headers), json=body)


def header_aliases(dependant: Dependant) -> set[str]:
    """Every header a route reads, lower case, its dependencies included."""
    names = {field.alias.lower() for field in dependant.header_params}
    for child in dependant.dependencies:
        names |= header_aliases(child)
    return names


def query_and_path_fields(dependant: Dependant) -> list[tuple[str, Any]]:
    """(where, field) for every path and query parameter, dependencies included."""
    found = [("path", field) for field in dependant.path_params]
    found += [("query", field) for field in dependant.query_params]
    for child in dependant.dependencies:
        found += query_and_path_fields(child)
    return found
