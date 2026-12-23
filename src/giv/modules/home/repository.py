"""SQL of the home module. Returns plain records, never ORM objects.

"Now" is the database clock (now()), so every API instance agrees on which version is in
effect.
"""

from collections.abc import Sequence
from dataclasses import dataclass
from typing import Any
from uuid import UUID

from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from giv.modules.home.models import AppConfigEntry, FeatureFlag, FeatureFlagOverride


@dataclass(frozen=True, slots=True)
class ConfigEntry:
    key: str
    version: int
    value: Any


@dataclass(frozen=True, slots=True)
class FlagState:
    key: str
    enabled: bool
    platforms: tuple[str, ...]
    min_app_version: str | None


async def current_config(session: AsyncSession, keys: Sequence[str]) -> dict[str, ConfigEntry]:
    """For each key, the highest version in effect now. Keys with none in effect are left out."""
    statement = (
        select(AppConfigEntry.config_key, AppConfigEntry.version, AppConfigEntry.value)
        .where(AppConfigEntry.config_key.in_(list(keys)))
        .where(AppConfigEntry.effective_from <= func.now())
        .where(or_(AppConfigEntry.effective_to.is_(None), AppConfigEntry.effective_to > func.now()))
        .distinct(AppConfigEntry.config_key)
        .order_by(AppConfigEntry.config_key, AppConfigEntry.version.desc())
    )
    rows = (await session.execute(statement)).all()
    return {
        row.config_key: ConfigEntry(key=row.config_key, version=row.version, value=row.value)
        for row in rows
    }


async def all_flags(session: AsyncSession) -> dict[str, FlagState]:
    statement = select(
        FeatureFlag.flag_key,
        FeatureFlag.enabled,
        FeatureFlag.platforms,
        FeatureFlag.min_app_version,
    ).order_by(FeatureFlag.flag_key)
    rows = (await session.execute(statement)).all()
    return {
        row.flag_key: FlagState(
            key=row.flag_key,
            enabled=row.enabled,
            platforms=tuple(row.platforms),
            min_app_version=row.min_app_version,
        )
        for row in rows
    }


async def user_overrides(session: AsyncSession, user_id: UUID) -> dict[str, bool]:
    """The newest override per flag set for this user. Row-level security shows only the caller's own."""
    statement = (
        select(FeatureFlagOverride.flag_key, FeatureFlagOverride.enabled)
        .where(FeatureFlagOverride.user_id == user_id)
        .distinct(FeatureFlagOverride.flag_key)
        .order_by(FeatureFlagOverride.flag_key, FeatureFlagOverride.created_at.desc())
    )
    rows = (await session.execute(statement)).all()
    return {row.flag_key: row.enabled for row in rows}
