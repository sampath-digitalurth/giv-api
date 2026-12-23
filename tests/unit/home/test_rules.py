"""Rules of GET /v1/config, without a database (docs/specs/HOME-06-bottom-tabs/design.md)."""

from typing import Any, Final

import pytest

from giv.core.errors import FieldProblem, ValidationFailed
from giv.core.types import Platform
from giv.modules.home.repository import FlagState
from giv.modules.home.service import (
    flag_is_on,
    get_app_config,
    parse_tab_list,
    parse_version,
    resolve_flags,
)
from tests.support.property import given, st

TILE: Final = FlagState(
    key="home_tile_sam", enabled=True, platforms=("ios", "android"), min_app_version=None
)
VERSION_PART: Final = st.integers(min_value=0, max_value=9999)


def flag(**changes: Any) -> FlagState:
    values: dict[str, Any] = {
        "key": TILE.key,
        "enabled": TILE.enabled,
        "platforms": TILE.platforms,
        "min_app_version": TILE.min_app_version,
    }
    values.update(changes)
    return FlagState(**values)


# ---------------------------------------------------------------- bottom_tabs


@pytest.mark.req("HOME-06.2")
def test_parse_tab_list_keeps_a_list_of_text() -> None:
    assert parse_tab_list(["home", "calendar"]) == ["home", "calendar"]


@pytest.mark.req("HOME-06.2")
def test_parse_tab_list_keeps_an_empty_list() -> None:
    assert parse_tab_list([]) == []


@pytest.mark.req("HOME-06.2")
@pytest.mark.parametrize(
    "value",
    [None, "home", {"tabs": ["home"]}, ["home", 1], [["home"]], ["home", None], 7, True],
    ids=["null", "text", "object", "mixed-list", "nested-list", "null-item", "number", "boolean"],
)
def test_parse_tab_list_treats_other_shapes_as_missing(value: Any) -> None:
    assert parse_tab_list(value) is None


@pytest.mark.req("HOME-06.2")
def test_parse_tab_list_returns_a_copy() -> None:
    stored = ["home"]
    tabs = parse_tab_list(stored)
    assert tabs is not None
    tabs.append("calendar")
    assert stored == ["home"]


@pytest.mark.req("HOME-06.2", "AC-HOME-06.3")
def test_parse_tab_list_keeps_the_order() -> None:
    assert parse_tab_list(["home", "messages", "calendar"]) == ["home", "messages", "calendar"]


@pytest.mark.req("HOME-06.11")
def test_unknown_tab_names_pass_through() -> None:
    assert parse_tab_list(["home", "calendar", "explore"]) == ["home", "calendar", "explore"]


@pytest.mark.req("HOME-06.2")
@given(st.lists(st.text()))
def test_parse_tab_list_accepts_any_list_of_text(value: list[str]) -> None:
    assert parse_tab_list(value) == value


@pytest.mark.req("HOME-06.2")
@given(st.lists(st.text()), st.one_of(st.integers(), st.none(), st.booleans(), st.lists(st.text())))
def test_parse_tab_list_refuses_a_list_with_anything_but_text(
    value: list[str], stray: object
) -> None:
    assert parse_tab_list([*value, stray]) is None


# ---------------------------------------------------------------- app versions


@pytest.mark.req("HOME-01.8")
@pytest.mark.parametrize(
    ("text", "version"),
    [("1", (1, 0, 0)), ("1.4", (1, 4, 0)), ("1.4.2", (1, 4, 2)), (" 1.4 ", (1, 4, 0))],
)
def test_parse_version_reads_one_to_three_numbers(text: str, version: tuple[int, int, int]) -> None:
    assert parse_version(text) == version


@pytest.mark.req("HOME-01.8")
@pytest.mark.parametrize(
    "text",
    ["", "1.", ".1", "1..2", "1.2.3.4", "v1", "1.x", "12345", "-1", "1 .2", "\uff11.\uff12"],
)
def test_parse_version_refuses_anything_else(text: str) -> None:
    assert parse_version(text) is None


@pytest.mark.req("HOME-01.8")
def test_versions_compare_as_numbers_not_text() -> None:
    newer = parse_version("1.10")
    older = parse_version("1.9")
    assert newer is not None
    assert older is not None
    assert newer > older


@pytest.mark.req("HOME-01.8")
@given(st.lists(VERSION_PART, min_size=1, max_size=3))
def test_parse_version_reads_what_it_is_given(parts: list[int]) -> None:
    text = ".".join(str(part) for part in parts)
    assert parse_version(text) == tuple([*parts, 0, 0][:3])


# ---------------------------------------------------------------- flags


@pytest.mark.req("HOME-01.8")
@pytest.mark.parametrize(
    ("state", "override", "platform", "app_version", "expected"),
    [
        (flag(), None, Platform.IOS, (1, 0, 0), True),
        (flag(enabled=False), None, Platform.IOS, (1, 0, 0), False),
        (flag(), None, Platform.WEB, (1, 0, 0), False),
        (flag(enabled=False), True, Platform.IOS, (1, 0, 0), True),
        (flag(), False, Platform.IOS, (1, 0, 0), False),
        (flag(enabled=False), True, Platform.WEB, (1, 0, 0), False),
        (flag(min_app_version="1.4"), None, Platform.ANDROID, (1, 3, 9), False),
        (flag(min_app_version="1.4"), None, Platform.ANDROID, (1, 4, 0), True),
        (flag(min_app_version="1.4"), None, Platform.ANDROID, (2, 0, 0), True),
        (flag(min_app_version="beta"), None, Platform.IOS, (9, 9, 9), False),
    ],
    ids=[
        "on",
        "off",
        "platform-not-listed",
        "user-override-on",
        "user-override-off",
        "override-cannot-add-a-platform",
        "app-older-than-minimum",
        "app-at-minimum",
        "app-newer-than-minimum",
        "unreadable-minimum",
    ],
)
def test_flag_is_on(
    state: FlagState,
    override: bool | None,
    platform: Platform,
    app_version: tuple[int, int, int],
    expected: bool,
) -> None:
    on = flag_is_on(state, override=override, platform=platform, app_version=app_version)
    assert on is expected


@pytest.mark.req("HOME-01.8")
def test_resolve_flags_answers_every_flag_in_key_order() -> None:
    flags = {
        "home_tile_wellbeing": flag(key="home_tile_wellbeing", enabled=False),
        "home_tile_sam": flag(),
    }
    resolved = resolve_flags(flags, {}, platform=Platform.IOS, app_version=(1, 0, 0))
    assert list(resolved.items()) == [("home_tile_sam", True), ("home_tile_wellbeing", False)]


@pytest.mark.req("HOME-01.8")
def test_resolve_flags_ignores_overrides_of_unknown_flags() -> None:
    flags = {"home_tile_sam": flag(enabled=False)}
    overrides = {"home_tile_sam": True, "no_such_flag": True}
    resolved = resolve_flags(flags, overrides, platform=Platform.IOS, app_version=(1, 0, 0))
    assert resolved == {"home_tile_sam": True}


# ---------------------------------------------------------------- the use case


@pytest.mark.req("HOME-06.2")
async def test_a_bad_app_version_is_refused_before_any_query() -> None:
    not_a_database: Any = object()
    with pytest.raises(ValidationFailed) as caught:
        await get_app_config(not_a_database, user_id=None, platform=Platform.IOS, app_version="1.x")
    assert caught.value.errors == [
        FieldProblem(field="query.appVersion", message="Use numbers, such as 1.4.0")
    ]
