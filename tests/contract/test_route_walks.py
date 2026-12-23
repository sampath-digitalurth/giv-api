"""The generic tests and the traceability check see every call in the contract.

Both walk the app's routes: tests/support/routes.py for the generic security tests, and
tools/trace.py for `poe checks` and the traceability page. If a walk found no calls, every
generic test would skip as "No call exists yet" and the check would pass with nothing
checked. This happened once already: FastAPI 0.168 stopped copying included routes into
app.routes. So each walk is compared with the OpenAPI document, which FastAPI builds itself.
"""

from typing import Final

from giv.api.app import create_app
from giv.core.config import Settings
from tests.support.routes import api_routes
from tools import trace

HTTP_METHODS: Final = frozenset({"get", "put", "post", "delete", "patch", "head", "options"})


def contract_calls() -> set[tuple[str, str]]:
    """(method, path) for each call under /v1 in the OpenAPI document."""
    document = create_app(Settings.for_tooling()).openapi()
    return {
        (method.upper(), path)
        for path, item in document["paths"].items()
        if path.startswith("/v1/")
        for method in item
        if method in HTTP_METHODS
    }


def test_the_generic_tests_see_every_call_in_the_contract() -> None:
    walked = {(method, str(route.path)) for route in api_routes() for method in route.methods or ()}
    assert walked == contract_calls()


def test_the_traceability_check_sees_every_call_in_the_contract() -> None:
    walked = {(method, route.path) for route in trace.api_routes() for method in route.methods}
    assert walked == contract_calls()
