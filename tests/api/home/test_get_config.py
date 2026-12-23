"""GET /v1/config: bottom tabs (HOME-06) and the Home tile flags (HOME-01.8).

Design and test plan: docs/specs/HOME-06-bottom-tabs/design.md. The team's seed file is
not received yet, so each test arranges the configuration rows it needs as the superuser.
"""

from datetime import timedelta
from typing import Any, Final

import httpx
import pytest

from giv.core.auth.stand_in import StandInIssuer
from tests.support.auth import bearer, signed_in
from tests.support.families import CARER_A1, CARER_A2
from tests.support.rows import add_config_version, add_flag, add_override, end_config

TABS: Final = "bottom_tabs"
TILE_FLAGS: Final = (
    "home_tile_sam",
    "home_tile_my_day",
    "home_tile_wellbeing",
    "home_tile_me_time",
)
QUERY: Final = {"platform": "ios", "appVersion": "1.0.0"}


async def get_config(
    client: httpx.AsyncClient, headers: dict[str, str] | None = None, **query: str
) -> httpx.Response:
    return await client.get("/v1/config", params={**QUERY, **query}, headers=headers or {})


async def tabs_of(client: httpx.AsyncClient) -> Any:
    response = await get_config(client)
    assert response.status_code == 200
    return response.json()["bottomTabs"]


async def flag_of(
    client: httpx.AsyncClient, key: str, headers: dict[str, str] | None = None, **query: str
) -> Any:
    response = await get_config(client, headers, **query)
    assert response.status_code == 200
    return response.json()["flags"][key]


# ---------------------------------------------------------------- bottom tabs


@pytest.mark.db
@pytest.mark.req("AC-HOME-06.1")
async def test_sprint_one_value_is_home_only(db_client: httpx.AsyncClient, superuser: Any) -> None:
    await add_config_version(superuser, TABS, ["home"])
    assert await tabs_of(db_client) == ["home"]


@pytest.mark.db
@pytest.mark.req("AC-HOME-06.2")
async def test_highest_version_in_effect_wins(db_client: httpx.AsyncClient, superuser: Any) -> None:
    await add_config_version(superuser, TABS, ["home"])
    await add_config_version(superuser, TABS, ["home", "calendar"])
    assert await tabs_of(db_client) == ["home", "calendar"]


@pytest.mark.db
@pytest.mark.req("AC-HOME-06.3")
async def test_tab_order_is_kept(db_client: httpx.AsyncClient, superuser: Any) -> None:
    await add_config_version(superuser, TABS, ["home", "messages", "calendar"])
    assert await tabs_of(db_client) == ["home", "messages", "calendar"]


@pytest.mark.db
@pytest.mark.req("AC-HOME-06.8")
async def test_no_value_in_effect_returns_null(
    db_client: httpx.AsyncClient, superuser: Any
) -> None:
    assert await tabs_of(db_client) is None
    await add_config_version(superuser, TABS, ["home"])
    await end_config(superuser, TABS)
    assert await tabs_of(db_client) is None


@pytest.mark.db
@pytest.mark.req("HOME-06.2")
async def test_versions_outside_their_time_are_ignored(
    db_client: httpx.AsyncClient, superuser: Any
) -> None:
    await add_config_version(superuser, TABS, ["home"])
    await add_config_version(
        superuser, TABS, ["home", "sam"], starts=timedelta(hours=-2), ends=timedelta(hours=-1)
    )
    await add_config_version(superuser, TABS, ["home", "calendar"], starts=timedelta(hours=1))
    assert await tabs_of(db_client) == ["home"]


@pytest.mark.db
@pytest.mark.req("HOME-06.2")
@pytest.mark.parametrize(
    "value",
    ["home", {"tabs": ["home"]}, ["home", 1], [["home"]], 7, True],
    ids=["text", "object", "mixed-list", "nested-list", "number", "boolean"],
)
async def test_malformed_value_returns_null(
    db_client: httpx.AsyncClient, superuser: Any, value: Any
) -> None:
    await add_config_version(superuser, TABS, ["home", "calendar"])
    await add_config_version(superuser, TABS, value)
    assert await tabs_of(db_client) is None


@pytest.mark.db
@pytest.mark.req("HOME-06.11")
async def test_unknown_tab_names_reach_the_app(
    db_client: httpx.AsyncClient, superuser: Any
) -> None:
    await add_config_version(superuser, TABS, ["home", "calendar", "explore"])
    assert await tabs_of(db_client) == ["home", "calendar", "explore"]


@pytest.mark.db
@pytest.mark.req("HOME-06.2")
async def test_signed_in_and_signed_out_callers_get_the_same_tabs(
    db_client: httpx.AsyncClient, superuser: Any, stand_in: StandInIssuer
) -> None:
    await add_config_version(superuser, TABS, ["home", "messages"])
    signed_out = await get_config(db_client)
    as_a1 = await get_config(db_client, signed_in(stand_in, CARER_A1))
    assert signed_out.json()["bottomTabs"] == ["home", "messages"]
    assert as_a1.json()["bottomTabs"] == ["home", "messages"]


# ---------------------------------------------------------------- tile flags


@pytest.mark.db
@pytest.mark.req("AC-HOME-01.5", "HOME-01.8")
async def test_tile_flags_are_off_in_sprint_one(
    db_client: httpx.AsyncClient, superuser: Any, stand_in: StandInIssuer
) -> None:
    for key in TILE_FLAGS:
        await add_flag(superuser, key, keep_existing=True)
    response = await get_config(db_client, signed_in(stand_in, CARER_A1))
    flags = response.json()["flags"]
    assert {key: flags[key] for key in TILE_FLAGS} == dict.fromkeys(TILE_FLAGS, False)


@pytest.mark.db
@pytest.mark.req("HOME-01.8")
async def test_a_users_override_beats_the_global_flag(
    db_client: httpx.AsyncClient, superuser: Any, stand_in: StandInIssuer
) -> None:
    await add_flag(superuser, "home_tile_sam", enabled=False)
    await add_override(superuser, "home_tile_sam", enabled=True, user_id=CARER_A1.user_id)
    assert await flag_of(db_client, "home_tile_sam", signed_in(stand_in, CARER_A1)) is True
    assert await flag_of(db_client, "home_tile_sam", signed_in(stand_in, CARER_A2)) is False
    assert await flag_of(db_client, "home_tile_sam") is False


@pytest.mark.db
@pytest.mark.req("HOME-01.8")
@pytest.mark.parametrize("newest", [True, False])
async def test_the_newest_override_wins(
    db_client: httpx.AsyncClient, superuser: Any, stand_in: StandInIssuer, newest: bool
) -> None:
    await add_flag(superuser, "home_tile_sam", enabled=False)
    older = timedelta(hours=1)
    await add_override(
        superuser, "home_tile_sam", enabled=not newest, user_id=CARER_A1.user_id, age=older
    )
    await add_override(superuser, "home_tile_sam", enabled=newest, user_id=CARER_A1.user_id)
    assert await flag_of(db_client, "home_tile_sam", signed_in(stand_in, CARER_A1)) is newest


@pytest.mark.db
@pytest.mark.req("HOME-01.8")
async def test_a_flag_is_off_on_a_platform_it_does_not_list(
    db_client: httpx.AsyncClient, superuser: Any
) -> None:
    await add_flag(superuser, "home_tile_my_day", enabled=True, platforms=("ios",))
    assert await flag_of(db_client, "home_tile_my_day", platform="ios") is True
    assert await flag_of(db_client, "home_tile_my_day", platform="android") is False
    assert await flag_of(db_client, "home_tile_my_day", platform="web") is False


@pytest.mark.db
@pytest.mark.req("HOME-01.8")
@pytest.mark.parametrize(
    ("app_version", "expected"),
    [("1.3.9", False), ("1.4", True), ("1.4.0", True), ("1.10.0", True), ("2", True)],
)
async def test_a_flag_is_off_below_its_minimum_app_version(
    db_client: httpx.AsyncClient, superuser: Any, app_version: str, expected: bool
) -> None:
    await add_flag(superuser, "home_tile_wellbeing", enabled=True, min_app_version="1.4")
    flag = await flag_of(db_client, "home_tile_wellbeing", appVersion=app_version)
    assert flag is expected


@pytest.mark.db
@pytest.mark.req("HOME-01.8")
async def test_an_unreadable_minimum_app_version_counts_as_off(
    db_client: httpx.AsyncClient, superuser: Any
) -> None:
    await add_flag(superuser, "home_tile_me_time", enabled=True, min_app_version="beta")
    assert await flag_of(db_client, "home_tile_me_time", appVersion="99.0.0") is False


@pytest.mark.db
@pytest.mark.req("HOME-01.8")
async def test_a_token_without_an_account_gets_the_signed_out_answer(
    db_client: httpx.AsyncClient, superuser: Any, stand_in: StandInIssuer
) -> None:
    await add_config_version(superuser, TABS, ["home"])
    await add_flag(superuser, "home_tile_sam", enabled=True)
    signed_out = await get_config(db_client)
    no_account = await get_config(db_client, bearer(stand_in.mint("oid-not-registered")))
    assert no_account.status_code == 200
    assert no_account.json() == signed_out.json()


# ---------------------------------------------------------------- the reply


@pytest.mark.db
async def test_the_reply_holds_configuration_only(
    db_client: httpx.AsyncClient, superuser: Any, stand_in: StandInIssuer
) -> None:
    await add_config_version(superuser, TABS, ["home"])
    response = await get_config(db_client, signed_in(stand_in, CARER_A1))
    assert sorted(response.json()) == ["bottomTabs", "flags"]
    assert CARER_A1.email not in response.text
    assert CARER_A1.display_name not in response.text


@pytest.mark.db
async def test_a_repeat_call_gives_the_same_answer_and_writes_nothing(
    db_client: httpx.AsyncClient, superuser: Any
) -> None:
    count = "SELECT (SELECT count(*) FROM giv.audit_log) + (SELECT count(*) FROM giv.notification_outbox)"
    await add_config_version(superuser, TABS, ["home"])
    await add_flag(superuser, "home_tile_sam", enabled=False)
    rows_before = await superuser.fetchval(count)
    first = await get_config(db_client)
    second = await get_config(db_client)
    assert first.json() == second.json()
    assert await superuser.fetchval(count) == rows_before


# ---------------------------------------------------------------- refusals, no database


async def test_platform_and_app_version_are_required(client: httpx.AsyncClient) -> None:
    response = await client.get("/v1/config")
    assert response.status_code == 422
    fields = sorted(item["field"] for item in response.json()["errors"])
    assert fields == ["query.appVersion", "query.platform"]


@pytest.mark.parametrize(
    ("query", "field"),
    [
        ({"platform": "planted-platform"}, "query.platform"),
        ({"appVersion": "planted-version-9.9"}, "query.appVersion"),
        ({"appVersion": "1.2.3.4"}, "query.appVersion"),
        ({"appVersion": "12345.0"}, "query.appVersion"),
    ],
    ids=["unknown-platform", "words-in-version", "four-numbers", "five-digits"],
)
async def test_a_malformed_query_is_422_and_never_echoed(
    client: httpx.AsyncClient, query: dict[str, str], field: str
) -> None:
    response = await get_config(client, **query)
    assert response.status_code == 422
    assert [item["field"] for item in response.json()["errors"]] == [field]
    for sent in query.values():
        assert sent not in response.text


async def test_a_bad_token_is_401_although_signing_in_is_optional(
    client: httpx.AsyncClient,
) -> None:
    response = await get_config(client, bearer("not-a-token"))
    assert response.status_code == 401
    assert response.headers["www-authenticate"] == "Bearer"
