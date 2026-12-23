"""Problem replies (RFC 9457, ADR-0008). Every error leaves the API in one shape:

    {"type": "urn:giv:problem:not-found", "title": "Not found", "status": 404,
     "code": "not-found", "instance": "urn:giv:request:<id>"}

Field errors list the field path and a message, never the value that was sent.
Database errors are mapped by SQLSTATE: unique and foreign-key clashes are 409, check and
not-null failures are 422, and a refused privilege is 404 (the caller may not see it).
"""

import importlib
import pkgutil
from collections.abc import Mapping, Sequence
from typing import Any, Final

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from sqlalchemy.exc import DBAPIError
from starlette.exceptions import HTTPException as StarletteHTTPException

import giv.modules
from giv.core.db.errors import (
    CHECK_VIOLATION,
    FOREIGN_KEY_VIOLATION,
    INSUFFICIENT_PRIVILEGE,
    NOT_NULL_VIOLATION,
    UNIQUE_VIOLATION,
    sqlstate,
)
from giv.core.errors import (
    Conflict,
    FieldProblem,
    GivError,
    NotFound,
    Unauthenticated,
    ValidationFailed,
)
from giv.core.logging import current_request_id, get_logger
from giv.core.web import PROBLEM_JSON

PROBLEM_MEDIA_TYPE: Final = PROBLEM_JSON

HTTP_PROBLEMS: Final[dict[int, tuple[str, str]]] = {
    404: ("not-found", "Not found"),
    405: ("method-not-allowed", "This method is not allowed here"),
    406: ("not-acceptable", "This response type is not available"),
    415: ("unsupported-media-type", "Send JSON"),
}

log = get_logger(__name__)


def problem_body(
    *,
    status: int,
    code: str,
    title: str,
    detail: str | None = None,
    errors: Sequence[FieldProblem] | None = None,
) -> dict[str, Any]:
    body: dict[str, Any] = {
        "type": f"urn:giv:problem:{code}",
        "title": title,
        "status": status,
        "code": code,
    }
    if detail:
        body["detail"] = detail
    request_id = current_request_id()
    if request_id:
        body["instance"] = f"urn:giv:request:{request_id}"
    if errors:
        body["errors"] = [{"field": item.field, "message": item.message} for item in errors]
    return body


def problem_response(
    *,
    status: int,
    code: str,
    title: str,
    detail: str | None = None,
    errors: Sequence[FieldProblem] | None = None,
    headers: Mapping[str, str] | None = None,
) -> JSONResponse:
    return JSONResponse(
        problem_body(status=status, code=code, title=title, detail=detail, errors=errors),
        status_code=status,
        media_type=PROBLEM_MEDIA_TYPE,
        headers=dict(headers) if headers else None,
    )


def error_response(error: GivError) -> JSONResponse:
    return problem_response(
        status=error.status,
        code=error.code,
        title=error.title,
        detail=error.detail,
        errors=error.errors if isinstance(error, ValidationFailed) else None,
        headers={"WWW-Authenticate": "Bearer"} if isinstance(error, Unauthenticated) else None,
    )


def internal_error_response() -> JSONResponse:
    return error_response(GivError())


async def _on_giv_error(_request: Request, exc: Exception) -> JSONResponse:
    if not isinstance(exc, GivError):
        raise exc
    return error_response(exc)


async def _on_validation_error(_request: Request, exc: Exception) -> JSONResponse:
    if not isinstance(exc, RequestValidationError):
        raise exc
    problems = [
        FieldProblem(
            field=".".join(str(part) for part in item.get("loc", ())),
            message=str(item.get("msg", "Invalid value")),
        )
        for item in exc.errors()
    ]
    return error_response(ValidationFailed(errors=problems))


async def _on_http_error(_request: Request, exc: Exception) -> JSONResponse:
    if not isinstance(exc, StarletteHTTPException):
        raise exc
    code, title = HTTP_PROBLEMS.get(exc.status_code, (f"http-{exc.status_code}", "Request failed"))
    return problem_response(status=exc.status_code, code=code, title=title, headers=exc.headers)


async def _on_database_error(_request: Request, exc: Exception) -> JSONResponse:
    if not isinstance(exc, DBAPIError):
        raise exc
    state = sqlstate(exc)
    error: GivError
    if state in {UNIQUE_VIOLATION, FOREIGN_KEY_VIOLATION}:
        error = Conflict()
    elif state in {CHECK_VIOLATION, NOT_NULL_VIOLATION}:
        error = ValidationFailed()
    elif state == INSUFFICIENT_PRIVILEGE:
        error = NotFound()
    else:
        raise exc
    log.info("database_error_mapped", sqlstate=state, status=error.status)
    return error_response(error)


def install_error_handlers(app: FastAPI) -> None:
    app.add_exception_handler(GivError, _on_giv_error)
    app.add_exception_handler(RequestValidationError, _on_validation_error)
    app.add_exception_handler(StarletteHTTPException, _on_http_error)
    app.add_exception_handler(DBAPIError, _on_database_error)


def all_error_types() -> list[type[GivError]]:
    """Every error type, after importing each module's errors.py. Sorted by status, then code."""
    for info in pkgutil.iter_modules(giv.modules.__path__):
        importlib.import_module(f"giv.modules.{info.name}.errors")
    found: dict[str, type[GivError]] = {}
    pending: list[type[GivError]] = [GivError]
    while pending:
        cls = pending.pop()
        found.setdefault(f"{cls.__module__}.{cls.__qualname__}", cls)
        pending.extend(cls.__subclasses__())
    return sorted(found.values(), key=lambda cls: (cls.status, cls.code, cls.__qualname__))
