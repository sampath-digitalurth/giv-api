"""contracts/openapi.json is the contract the mobile lanes build against (ADR-0008, AGENTS.md
golden rule 10). It must be exactly what the code produces: after changing a call, run
`uv run poe docs`; never edit the file by hand.

The other tests here check the rules every call in the contract keeps.
"""

import json
from functools import cache
from typing import Any, Final

import pytest

from giv.api.app import create_app
from giv.api.openapi import render_openapi
from giv.core.config import Settings
from giv.core.web import PROBLEM_JSON
from tests.support.paths import ROOT

CONTRACT: Final = ROOT / "contracts" / "openapi.json"
HTTP_METHODS: Final = frozenset({"get", "put", "post", "delete", "patch", "head", "options"})
PROBLEM_SCHEMA: Final = {"$ref": "#/components/schemas/ProblemDetails"}
SCHEME: Final = "EntraExternalId"


@cache
def rendered() -> str:
    """The contract as `uv run poe docs` writes it."""
    return render_openapi(create_app(Settings.for_tooling()))


def document() -> dict[str, Any]:
    loaded: dict[str, Any] = json.loads(rendered())
    return loaded


def operations() -> list[tuple[str, dict[str, Any]]]:
    """('GET /v1/config', operation) for every call in the contract."""
    return [
        (f"{method.upper()} {path}", operation)
        for path, item in document()["paths"].items()
        for method, operation in item.items()
        if method in HTTP_METHODS
    ]


def test_the_contract_file_is_what_the_code_produces() -> None:
    if not CONTRACT.is_file():
        pytest.fail("contracts/openapi.json is missing: run `uv run poe docs`")
    if CONTRACT.read_text(encoding="utf-8") != rendered():
        pytest.fail("contracts/openapi.json differs from the code: run `uv run poe docs`")


def test_every_call_is_under_v1() -> None:
    calls = [name for name, _ in operations()]
    assert calls != []
    assert [name for name in calls if not name.split(" ")[1].startswith("/v1/")] == []


def test_operation_ids_are_unique() -> None:
    ids = [operation["operationId"] for _, operation in operations()]
    assert len(ids) == len(set(ids))


def test_every_call_names_its_requirements_and_whether_it_shows_health_data() -> None:
    for name, operation in operations():
        assert operation.get("x-requirements"), name
        assert isinstance(operation.get("x-phi"), bool), name


def test_every_error_reply_is_a_problem_details_document() -> None:
    assert "ProblemDetails" in document()["components"]["schemas"]
    for name, operation in operations():
        errors = {
            status: response
            for status, response in operation["responses"].items()
            if status.startswith(("4", "5"))
        }
        assert {"422", "500"} <= set(errors), name
        for status, response in errors.items():
            assert response["content"][PROBLEM_JSON]["schema"] == PROBLEM_SCHEMA, f"{name} {status}"


def test_the_sign_in_token_is_an_entra_bearer_token() -> None:
    scheme = document()["components"]["securitySchemes"][SCHEME]
    assert (scheme["type"], scheme["scheme"]) == ("http", "bearer")


def test_the_config_call_takes_a_token_or_none() -> None:
    (security,) = [
        operation.get("security", [])
        for name, operation in operations()
        if name == "GET /v1/config"
    ]
    assert {SCHEME: []} in security
    assert {} in security
