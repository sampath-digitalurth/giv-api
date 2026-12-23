"""Rules of the home module: what GET /v1/config answers.

bottom_tabs (HOME-06.2, HOME-06.3):
- The highest version of bottom_tabs that is in effect.
- The value must be a list of text values; anything else counts as missing (HOME-06 field
  rule). Missing is sent as null, and the app then uses the value bundled with it
  (HOME-06.10, AC-HOME-06.8).
- Tab names the app does not know are passed through unchanged; the app ignores them
  (HOME-06.11, AC-HOME-06.4). The order is kept (AC-HOME-06.3).

flags (HOME-01.8):
- Every flag in feature_flags. A user's own override (the newest) beats the global value.
- A flag that is on still counts as off unless it lists the caller's platform and the app
  is at least min_app_version. A min_app_version the server cannot read also counts as off.
"""

import re
from collections.abc import Mapping
from dataclasses import dataclass
from typing import Any, Final
from uuid import UUID

from giv.core.db import Database
from giv.core.errors import FieldProblem, ValidationFailed
from giv.core.types import Platform
from giv.modules.home import repository
from giv.modules.home.repository import FlagState

BOTTOM_TABS_KEY: Final = "bottom_tabs"
_VERSION: Final = re.compile(r"[0-9]{1,4}(?:\.[0-9]{1,4}){0,2}")

type Version = tuple[int, int, int]


@dataclass(frozen=True, slots=True)
class AppConfig:
    bottom_tabs: list[str] | None
    flags: dict[str, bool]


def parse_tab_list(value: Any) -> list[str] | None:
    """The tab list, or None when the value is not a list of text values."""
    if not isinstance(value, list) or not all(isinstance(item, str) for item in value):
        return None
    return list(value)


def parse_version(text: str) -> Version | None:
    """'1.4' -> (1, 4, 0). None when the text is not one to three dot-separated numbers."""
    cleaned = text.strip()
    if not _VERSION.fullmatch(cleaned):
        return None
    parts = [int(part) for part in cleaned.split(".")]
    parts += [0] * (3 - len(parts))
    return (parts[0], parts[1], parts[2])


def flag_is_on(
    flag: FlagState, *, override: bool | None, platform: Platform, app_version: Version
) -> bool:
    enabled = flag.enabled if override is None else override
    if not enabled or platform.value not in flag.platforms:
        return False
    if flag.min_app_version is None:
        return True
    minimum = parse_version(flag.min_app_version)
    return minimum is not None and app_version >= minimum


def resolve_flags(
    flags: Mapping[str, FlagState],
    overrides: Mapping[str, bool],
    *,
    platform: Platform,
    app_version: Version,
) -> dict[str, bool]:
    return {
        key: flag_is_on(
            flag, override=overrides.get(key), platform=platform, app_version=app_version
        )
        for key, flag in sorted(flags.items())
    }


async def get_app_config(
    db: Database, *, user_id: UUID | None, platform: Platform, app_version: str
) -> AppConfig:
    version = parse_version(app_version)
    if version is None:
        raise ValidationFailed(
            errors=[FieldProblem(field="query.appVersion", message="Use numbers, such as 1.4.0")]
        )
    async with db.app(user_id) as session:
        entries = await repository.current_config(session, [BOTTOM_TABS_KEY])
        flags = await repository.all_flags(session)
        overrides = await repository.user_overrides(session, user_id) if user_id else {}
    tabs = entries.get(BOTTOM_TABS_KEY)
    return AppConfig(
        bottom_tabs=parse_tab_list(tabs.value) if tabs is not None else None,
        flags=resolve_flags(flags, overrides, platform=platform, app_version=version),
    )
