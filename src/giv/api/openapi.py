"""The API contract (ADR-0008).

contracts/openapi.json is built from the code by `uv run poe docs`, and
tests/contract/test_openapi_snapshot.py fails when the two differ. The mobile lanes build
their clients from that file, so a change to it is a change to the contract.
"""

import json

from fastapi import FastAPI
from fastapi.routing import APIRoute


def operation_id(route: APIRoute) -> str:
    """The operationId of a route is its function name, such as get_config."""
    return route.name


def render_openapi(app: FastAPI) -> str:
    """The OpenAPI document as stable text: sorted keys, two-space indent, final newline."""
    return json.dumps(app.openapi(), indent=2, sort_keys=True, ensure_ascii=False) + "\n"
