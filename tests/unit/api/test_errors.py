"""Every error leaves the API in one problem shape (ADR-0008, docs/conventions/errors.md)."""

import re
from typing import Final

import httpx
import pytest

from giv.api.errors import all_error_types, error_response, problem_body
from giv.core.errors import (
    AccountNotRegistered,
    Conflict,
    FieldProblem,
    GivError,
    NotFound,
    PreconditionFailed,
    PreconditionRequired,
    ServiceUnavailable,
    Unauthenticated,
    ValidationFailed,
)
from giv.core.logging import bind_request_context
from giv.core.web import PROBLEM_JSON
from tests.support.logs import LogCapture
from tests.support.planted import PLANTED_DETAIL, PLANTED_EMAIL

CORE_ERRORS: Final = (
    GivError,
    Unauthenticated,
    AccountNotRegistered,
    NotFound,
    Conflict,
    PreconditionFailed,
    ValidationFailed,
    PreconditionRequired,
    ServiceUnavailable,
)
ERROR_CODE: Final = re.compile(r"[a-z]+(?:-[a-z]+)*")


def core_type_of(error_type: type[GivError]) -> type[GivError]:
    """The nearest core error type a module error extends."""
    for base in error_type.__mro__:
        if base in CORE_ERRORS:
            return base
    pytest.fail(f"{error_type.__qualname__} extends no type of giv.core.errors")


# ---------------------------------------------------------------- the body


def test_a_problem_body_has_the_agreed_fields() -> None:
    assert problem_body(status=404, code="not-found", title="Not found") == {
        "type": "urn:giv:problem:not-found",
        "title": "Not found",
        "status": 404,
        "code": "not-found",
    }


def test_a_problem_body_names_the_request() -> None:
    bind_request_context("request-0001")
    body = problem_body(status=404, code="not-found", title="Not found")
    assert body["instance"] == "urn:giv:request:request-0001"


def test_field_problems_carry_the_field_and_message_only() -> None:
    problem = FieldProblem(field="query.appVersion", message="Use numbers, such as 1.4.0")
    body = problem_body(
        status=422, code="validation-failed", title="Some values are not valid", errors=[problem]
    )
    assert body["errors"] == [
        {"field": "query.appVersion", "message": "Use numbers, such as 1.4.0"}
    ]


def test_an_empty_detail_is_left_out() -> None:
    body = problem_body(status=409, code="conflict", title="Already there", detail="")
    assert "detail" not in body


def test_a_401_asks_for_a_bearer_token() -> None:
    response = error_response(Unauthenticated())
    assert response.status_code == 401
    assert response.headers["www-authenticate"] == "Bearer"
    assert response.media_type == PROBLEM_JSON


# ---------------------------------------------------------------- database refusals


@pytest.mark.parametrize(
    ("state", "status", "code"),
    [
        ("23505", 409, "conflict"),
        ("23503", 409, "conflict"),
        ("23514", 422, "validation-failed"),
        ("23502", 422, "validation-failed"),
        ("42501", 404, "not-found"),
    ],
    ids=["unique", "foreign-key", "check", "not-null", "privilege"],
)
async def test_database_refusals_become_problems(
    client: httpx.AsyncClient, log_output: LogCapture, state: str, status: int, code: str
) -> None:
    response = await client.get("/test/database-error", params={"state": state})
    assert response.status_code == status
    assert response.headers["content-type"] == PROBLEM_JSON
    assert response.json()["code"] == code
    assert "detail" not in response.json()
    mapped = log_output.named("database_error_mapped")
    assert [(item["sqlstate"], item["status"]) for item in mapped] == [(state, status)]
    for planted in (PLANTED_EMAIL, PLANTED_DETAIL):
        assert planted not in response.text
        assert planted not in log_output.text


async def test_other_database_errors_are_a_bare_500(
    client: httpx.AsyncClient, log_output: LogCapture
) -> None:
    response = await client.get("/test/database-error", params={"state": "40001"})
    assert response.status_code == 500
    assert response.json()["code"] == "internal-error"
    assert "detail" not in response.json()
    assert [item["exc_type"] for item in log_output.named("unhandled_error")] == ["DBAPIError"]
    for planted in (PLANTED_EMAIL, PLANTED_DETAIL):
        assert planted not in response.text
        assert planted not in log_output.text


# ---------------------------------------------------------------- the catalogue


def test_error_types_are_listed_by_status_then_code() -> None:
    error_types = all_error_types()
    keys = [(error_type.status, error_type.code) for error_type in error_types]
    assert keys == sorted(keys)
    assert set(CORE_ERRORS) <= set(error_types)


def test_error_codes_are_unique_lower_case_words_with_hyphens() -> None:
    codes = [error_type.code for error_type in all_error_types()]
    assert len(codes) == len(set(codes))
    assert [code for code in codes if not ERROR_CODE.fullmatch(code)] == []


def test_module_errors_keep_the_status_of_the_core_type_they_extend() -> None:
    changed = [
        error_type.__qualname__
        for error_type in all_error_types()
        if error_type.status != core_type_of(error_type).status
    ]
    assert changed == []
