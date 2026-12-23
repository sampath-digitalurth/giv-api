"""No health data, names, email addresses or tokens in the logs (AGENTS.md golden rule 4,
ADR-0009).

Requests carry planted values through the real app and its real log pipeline; none of
them may reach a log line. The redactor itself is tested in tests/unit/core/test_logging.py.
"""

from collections.abc import Awaitable, Callable
from typing import Final

import httpx
import pytest

from giv.core.auth.stand_in import StandInIssuer
from tests.support.auth import bearer, signed_in, token_for
from tests.support.families import CARER_A1
from tests.support.logs import LogCapture
from tests.support.planted import (
    PLANTED_DETAIL,
    PLANTED_EMAIL,
    PLANTED_LINK,
    PLANTED_NAME,
    PLANTED_NOTE,
)

PLANTED: Final = (PLANTED_EMAIL, PLANTED_NAME, PLANTED_DETAIL, PLANTED_NOTE, PLANTED_LINK)

type Sender = Callable[[httpx.AsyncClient], Awaitable[httpx.Response]]


async def _unhandled_error(client: httpx.AsyncClient) -> httpx.Response:
    return await client.get("/test/boom")


async def _database_refusal(client: httpx.AsyncClient) -> httpx.Response:
    return await client.get("/test/database-error", params={"state": "23505"})


async def _unmapped_database_error(client: httpx.AsyncClient) -> httpx.Response:
    return await client.get("/test/database-error", params={"state": "40001"})


async def _values_in_the_query(client: httpx.AsyncClient) -> httpx.Response:
    query = {"platform": PLANTED_NAME, "appVersion": PLANTED_DETAIL, "email": PLANTED_EMAIL}
    return await client.get("/v1/config", params=query)


async def _values_in_the_path(client: httpx.AsyncClient) -> httpx.Response:
    return await client.get(f"/test/items/{PLANTED_NOTE}")


async def _values_in_an_unknown_path(client: httpx.AsyncClient) -> httpx.Response:
    return await client.get(f"/v1/people/{PLANTED_EMAIL}", params={"link": PLANTED_LINK})


async def _values_in_a_body(client: httpx.AsyncClient) -> httpx.Response:
    body = {"email": PLANTED_EMAIL, "displayName": PLANTED_NAME, "notes": PLANTED_NOTE}
    return await client.post("/v1/config", json=body)


async def _values_in_headers(client: httpx.AsyncClient) -> httpx.Response:
    headers = {"User-Agent": PLANTED_NAME, "From": PLANTED_EMAIL, "Referer": PLANTED_LINK}
    return await client.get("/health/live", headers=headers)


REQUESTS: Final[dict[str, Sender]] = {
    "unhandled-error": _unhandled_error,
    "database-refusal": _database_refusal,
    "unmapped-database-error": _unmapped_database_error,
    "values-in-the-query": _values_in_the_query,
    "values-in-the-path": _values_in_the_path,
    "values-in-an-unknown-path": _values_in_an_unknown_path,
    "values-in-a-body": _values_in_a_body,
    "values-in-headers": _values_in_headers,
}


@pytest.mark.parametrize("send", list(REQUESTS.values()), ids=list(REQUESTS))
async def test_planted_values_never_reach_the_logs(
    client: httpx.AsyncClient, log_output: LogCapture, send: Sender
) -> None:
    await send(client)
    assert log_output.named("request") != []
    assert [value for value in PLANTED if value in log_output.text] == []


async def test_a_bad_token_never_reaches_the_logs(
    client: httpx.AsyncClient, log_output: LogCapture, stand_in: StandInIssuer
) -> None:
    broken = f"{token_for(stand_in, CARER_A1)}x"
    response = await client.get("/test/me", headers=bearer(broken))
    assert response.status_code == 401
    assert broken not in log_output.text
    assert CARER_A1.email not in log_output.text


@pytest.mark.db
async def test_a_signed_in_persons_details_never_reach_the_logs(
    db_client: httpx.AsyncClient, log_output: LogCapture, stand_in: StandInIssuer
) -> None:
    token = token_for(stand_in, CARER_A1)
    for path in ("/test/me", "/v1/config?platform=ios&appVersion=1.0.0"):
        response = await db_client.get(path, headers=bearer(token))
        assert response.status_code == 200, path
    lines = log_output.named("request")
    assert [line["user_id"] for line in lines] == [str(CARER_A1.user_id)] * 2
    for value in (token, CARER_A1.email, CARER_A1.display_name):
        assert value not in log_output.text


@pytest.mark.db
async def test_signing_in_logs_ids_only(
    db_client: httpx.AsyncClient, log_output: LogCapture, stand_in: StandInIssuer
) -> None:
    await db_client.get("/test/me", headers=signed_in(stand_in, CARER_A1))
    (line,) = log_output.named("request")
    assert set(line) <= {
        "event",
        "level",
        "logger",
        "timestamp",
        "request_id",
        "user_id",
        "method",
        "route",
        "status",
        "duration_ms",
    }
