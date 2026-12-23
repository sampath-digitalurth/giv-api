"""HTTP building blocks every module router uses (ADR-0008).

- ApiModel: base of every request and response body (camelCase JSON, unknown fields refused).
- meta(): the OpenAPI extras every route carries: its requirement IDs and whether it shows
  health data. The traceability check fails a route without them.
- problem_responses(): documents the RFC 9457 error replies of a route.
"""

import re
from collections.abc import Sequence
from http import HTTPStatus
from typing import Any, Final

from fastapi import Request
from pydantic import BaseModel, ConfigDict
from pydantic.alias_generators import to_camel

SUBFEATURE_ID: Final = re.compile(r"[A-Z]{2,5}-\d{2}")


def app_state[T](request: Request, name: str, kind: type[T]) -> T:
    """A typed read of something giv.api.app put on app.state at start-up."""
    value = getattr(request.app.state, name, None)
    if not isinstance(value, kind):
        msg = f"app.state.{name} is not set up"
        raise RuntimeError(msg)
    return value


class ApiModel(BaseModel):
    """Base of every request and response body."""

    model_config = ConfigDict(
        alias_generator=to_camel,
        validate_by_name=True,
        validate_by_alias=True,
        serialize_by_alias=True,
        extra="forbid",
        frozen=True,
    )


class FieldProblemBody(BaseModel):
    field: str
    message: str


class ProblemDetails(BaseModel):
    """RFC 9457 problem body. `code` is giv's machine-readable reason; `type` is urn:giv:problem:<code>."""

    type: str
    title: str
    status: int
    code: str
    detail: str | None = None
    instance: str | None = None
    errors: list[FieldProblemBody] | None = None


def meta(
    *, requirements: Sequence[str], phi: bool = False, optional_auth: bool = False
) -> dict[str, Any]:
    """OpenAPI extras for a route: `openapi_extra=meta(requirements=["HOME-06"], phi=False)`.

    phi=True marks a call that shows health data: it must write a read audit row (A10).
    optional_auth=True marks a call that also answers signed-out callers (OptionalUser).
    """
    ids = list(requirements)
    if not ids:
        msg = "Every call names at least one sub-feature ID, such as HOME-06."
        raise ValueError(msg)
    bad = [item for item in ids if not SUBFEATURE_ID.fullmatch(item)]
    if bad:
        msg = f"Not sub-feature IDs: {bad}"
        raise ValueError(msg)
    extra: dict[str, Any] = {"x-requirements": ids, "x-phi": phi}
    if optional_auth:
        # FastAPI appends this to the route's own security list: "{}" means no token is also fine.
        extra["security"] = [{}]
    return extra


PROBLEM_JSON: Final = "application/problem+json"


def problem_responses(*statuses: int) -> dict[int | str, dict[str, Any]]:
    """Document the error replies of a route, for example problem_responses(401, 404, 422)."""
    return {
        status: {
            "model": ProblemDetails,
            "description": HTTPStatus(status).phrase,
            "content": {PROBLEM_JSON: {"schema": {"$ref": "#/components/schemas/ProblemDetails"}}},
        }
        for status in statuses
    }
