"""Request ids, the access log and the last-resort 500 (ADR-0009)."""

import re
from typing import Final

import httpx
import pytest
from fastapi import APIRouter, FastAPI

from giv.api.middleware import REQUEST_ID_HEADER
from tests.support.app import serve
from tests.support.logs import LogCapture
from tests.support.planted import PLANTED_DETAIL, PLANTED_EMAIL

GENERATED_ID: Final = re.compile(r"[0-9a-f]{32}")


async def test_a_safe_request_id_from_the_caller_is_kept(client: httpx.AsyncClient) -> None:
    response = await client.get("/health/live", headers={REQUEST_ID_HEADER: "support-ticket-0042"})
    assert response.headers[REQUEST_ID_HEADER] == "support-ticket-0042"


@pytest.mark.parametrize(
    "incoming",
    [None, "short", "has spaces in it", "x" * 65, "<b>bold</b>", "id;drop-table"],
    ids=["none", "too-short", "spaces", "too-long", "markup", "punctuation"],
)
async def test_other_request_ids_are_replaced(
    client: httpx.AsyncClient, incoming: str | None
) -> None:
    headers = {} if incoming is None else {REQUEST_ID_HEADER: incoming}
    response = await client.get("/health/live", headers=headers)
    assert GENERATED_ID.fullmatch(response.headers[REQUEST_ID_HEADER])


async def test_each_request_gets_its_own_id(client: httpx.AsyncClient) -> None:
    first = await client.get("/health/live")
    second = await client.get("/health/live")
    assert first.headers[REQUEST_ID_HEADER] != second.headers[REQUEST_ID_HEADER]


async def test_the_access_line_names_the_route_template_not_the_path(
    client: httpx.AsyncClient, log_output: LogCapture
) -> None:
    await client.get("/test/items/planted-item-7781", params={"email": PLANTED_EMAIL})
    (line,) = log_output.named("request")
    assert line["method"] == "GET"
    assert line["route"] == "/test/items/{item_id}"
    assert line["status"] == 200
    assert isinstance(line["duration_ms"], int | float)
    assert "planted-item-7781" not in log_output.text
    assert PLANTED_EMAIL not in log_output.text


async def test_a_refused_call_is_logged_with_its_route(
    client: httpx.AsyncClient, log_output: LogCapture
) -> None:
    response = await client.get("/v1/config", params={"platform": "planted-platform"})
    assert response.status_code == 422
    (line,) = log_output.named("request")
    assert line["route"] == "/v1/config"
    assert line["status"] == 422
    assert "planted-platform" not in log_output.text


async def test_a_router_under_two_prefixes_logs_the_prefix_that_answered(
    app: FastAPI, log_output: LogCapture
) -> None:
    shared = APIRouter()

    @shared.get("/things/{thing_id}")
    async def get_thing(thing_id: str) -> None:
        return None

    app.include_router(shared, prefix="/first")
    app.include_router(shared, prefix="/second")
    async with serve(app) as client:
        response = await client.get("/second/things/planted-thing-3301")
    assert response.status_code == 200
    (line,) = log_output.named("request")
    assert line["route"] == "/second/things/{thing_id}"


async def test_an_unknown_path_is_logged_as_unmatched(
    client: httpx.AsyncClient, log_output: LogCapture
) -> None:
    response = await client.get("/no/such/path/planted-path-5521")
    assert response.status_code == 404
    (line,) = log_output.named("request")
    assert line["route"] == "unmatched"
    assert "planted-path-5521" not in log_output.text


async def test_an_unhandled_error_is_a_bare_500(
    client: httpx.AsyncClient, log_output: LogCapture
) -> None:
    response = await client.get("/test/boom")
    request_id = response.headers[REQUEST_ID_HEADER]
    assert response.status_code == 500
    assert response.json() == {
        "type": "urn:giv:problem:internal-error",
        "title": "Something went wrong",
        "status": 500,
        "code": "internal-error",
        "instance": f"urn:giv:request:{request_id}",
    }
    (error,) = log_output.named("unhandled_error")
    assert error["exc_type"] == "PlantedError"
    assert error["request_id"] == request_id
    assert [line["status"] for line in log_output.named("request")] == [500]
    for planted in (PLANTED_EMAIL, PLANTED_DETAIL):
        assert planted not in response.text
        assert planted not in log_output.text


async def test_every_line_of_a_request_carries_its_id(
    client: httpx.AsyncClient, log_output: LogCapture
) -> None:
    await client.get(
        "/test/database-error",
        params={"state": "23505"},
        headers={REQUEST_ID_HEADER: "trace-me-000001"},
    )
    lines = log_output.named("database_error_mapped") + log_output.named("request")
    assert [line["request_id"] for line in lines] == ["trace-me-000001", "trace-me-000001"]
