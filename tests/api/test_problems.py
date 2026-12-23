"""Requests no call handles still get a problem reply, and the interactive docs stay off
unless a developer turns them on (ADR-0008)."""

import io

import httpx

from giv.api.middleware import REQUEST_ID_HEADER
from giv.core.auth.stand_in import StandInIssuer
from giv.core.web import PROBLEM_JSON
from tests.support.app import build_app, make_settings, serve


async def test_an_unknown_path_is_a_problem_404(client: httpx.AsyncClient) -> None:
    response = await client.get("/v1/no-such-call")
    assert response.status_code == 404
    assert response.headers["content-type"] == PROBLEM_JSON
    assert response.json() == {
        "type": "urn:giv:problem:not-found",
        "title": "Not found",
        "status": 404,
        "code": "not-found",
        "instance": f"urn:giv:request:{response.headers[REQUEST_ID_HEADER]}",
    }


async def test_a_wrong_method_is_a_problem_405_that_names_the_allowed_ones(
    client: httpx.AsyncClient,
) -> None:
    response = await client.post("/v1/config", json={})
    assert response.status_code == 405
    assert response.json()["code"] == "method-not-allowed"
    assert "GET" in response.headers["allow"]


async def test_field_errors_carry_the_field_and_message_only(client: httpx.AsyncClient) -> None:
    response = await client.get("/v1/config", params={"platform": "pager"})
    body = response.json()
    assert response.status_code == 422
    assert body["code"] == "validation-failed"
    assert {tuple(sorted(item)) for item in body["errors"]} == {("field", "message")}


async def test_the_interactive_docs_are_off_by_default(client: httpx.AsyncClient) -> None:
    for path in ("/docs", "/openapi.json", "/redoc"):
        response = await client.get(path)
        assert response.status_code == 404, path


async def test_the_interactive_docs_can_be_turned_on_for_a_developer(
    stand_in: StandInIssuer,
) -> None:
    settings = make_settings(api_docs_enabled=True)
    app = build_app(settings, stand_in, log_stream=io.StringIO())
    async with serve(app) as client:
        contract = await client.get("/openapi.json")
        docs = await client.get("/docs")
    assert contract.status_code == 200
    assert "/v1/config" in contract.json()["paths"]
    assert docs.status_code == 200
