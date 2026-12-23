"""Fuzzing: odd input never breaks a call. No reply is a 5xx, and every refusal is a problem
document. Long runs: `uv run poe test-fuzz` (marked fuzz, so `uv run poe test` leaves it out).

Hypothesis drives the calls through the real app on a fresh copy of the database.
"""

import string
from typing import Any, Final

import httpx
import pytest

from giv.core.web import PROBLEM_JSON
from tests.support.property import hypothesis, st

pytestmark = [pytest.mark.fuzz, pytest.mark.db]

FUZZ: Final = hypothesis.settings(
    max_examples=200,
    deadline=None,
    suppress_health_check=[hypothesis.HealthCheck.function_scoped_fixture],
)
VALID: Final = {"platform": "ios", "appVersion": "1.0.0"}
NEAR_MISSES: Final = [
    "ios",
    "android",
    "web",
    "IOS",
    "",
    " ",
    "1.0.0",
    "1.10",
    "0",
    "9999.9999.9999",
    "10000",
    "1.0.0.0",
    "01.2",
    " 1.0",
    "1..0",
    "\x00",
]
VALUES: Final = st.one_of(st.sampled_from(NEAR_MISSES), st.text(max_size=40))
QUERIES: Final = st.dictionaries(
    st.sampled_from(["platform", "appVersion", "app_version", "page"]), VALUES, max_size=4
)
TOKENS: Final = st.text(alphabet=string.ascii_letters + string.digits + "-_.~+/=", max_size=300)


def assert_well_formed(response: httpx.Response) -> None:
    assert response.status_code < 500, response.text
    if response.status_code >= 400:
        body: dict[str, Any] = response.json()
        assert response.headers["content-type"] == PROBLEM_JSON
        assert body["status"] == response.status_code
        assert body["code"]
    else:
        assert set(response.json()) == {"bottomTabs", "flags"}


@FUZZ
@hypothesis.given(query=QUERIES)
async def test_odd_config_queries_never_break_the_call(
    db_client: httpx.AsyncClient, query: dict[str, str]
) -> None:
    assert_well_formed(await db_client.get("/v1/config", params=query))


@FUZZ
@hypothesis.given(token=TOKENS)
async def test_odd_tokens_never_break_the_call(db_client: httpx.AsyncClient, token: str) -> None:
    headers = {"Authorization": f"Bearer {token}"}
    assert_well_formed(await db_client.get("/v1/config", params=VALID, headers=headers))
