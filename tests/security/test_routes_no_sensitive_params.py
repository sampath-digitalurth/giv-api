"""No health data, names, email addresses or tokens in a URL (AGENTS.md golden rule 4).

URLs end up in proxy logs, browser history and analytics. A path or query parameter must
not be marked sensitive_field(), and must not have a name that sounds sensitive
(giv.core.privacy.SENSITIVE_NAME). Such values travel in request bodies instead.
"""

from typing import Annotated, Any, Final

import pytest
from fastapi import APIRouter, Query
from fastapi.dependencies.models import Dependant
from fastapi.routing import APIRoute, RouteContext, iter_route_contexts

from giv.api.app import create_app
from giv.core.config import Settings
from giv.core.privacy import SENSITIVE_MARKER, SENSITIVE_NAME
from tests.support.routes import api_routes, query_and_path_fields, route_params

ALL_CALLS: Final = route_params(api_routes(), none_yet="No call exists yet")
PARAMETER_PLACES: Final = frozenset({"path", "query"})


def _marked_sensitive(extra: Any) -> bool:
    return isinstance(extra, dict) and extra.get(SENSITIVE_MARKER) is True


def sensitive_parameters(dependant: Dependant) -> list[str]:
    """'path email', 'query careNote' ... for each path or query parameter that may carry
    sensitive values."""
    found: list[str] = []
    for where, field in query_and_path_fields(dependant):
        names = (field.alias, field.name)
        marked = _marked_sensitive(field.field_info.json_schema_extra)
        if marked or any(SENSITIVE_NAME.search(name) for name in names):
            found.append(f"{where} {field.alias}")
    return found


def sensitive_contract_parameters(document: dict[str, Any]) -> list[str]:
    """The same check on the OpenAPI document the mobile lanes build against."""
    found: list[str] = []
    for path, item in document.get("paths", {}).items():
        for method, operation in item.items():
            for parameter in operation.get("parameters", []):
                if parameter.get("in") not in PARAMETER_PLACES:
                    continue
                schema = parameter.get("schema", {})
                marked = _marked_sensitive(parameter) or _marked_sensitive(schema)
                if marked or SENSITIVE_NAME.search(parameter["name"]):
                    found.append(f"{method.upper()} {path}: {parameter['in']} {parameter['name']}")
    return found


@pytest.mark.parametrize("route", ALL_CALLS)
def test_no_call_takes_sensitive_values_in_its_url(route: RouteContext) -> None:
    assert sensitive_parameters(route.dependant) == []


def test_the_contract_has_no_sensitive_url_parameters() -> None:
    document = create_app(Settings.for_tooling()).openapi()
    assert sensitive_contract_parameters(document) == []


def test_the_check_finds_sensitive_parameters() -> None:
    planted = APIRouter(prefix="/v1")

    @planted.get("/people/{email}")
    async def find_person(
        email: str,
        care_note: str | None = None,
        q: Annotated[str | None, Query(json_schema_extra={SENSITIVE_MARKER: True})] = None,
        page: int = 1,
    ) -> None:
        return None

    (route,) = [
        item for item in iter_route_contexts(planted.routes) if isinstance(item.route, APIRoute)
    ]
    assert sorted(sensitive_parameters(route.dependant)) == [
        "path email",
        "query care_note",
        "query q",
    ]
