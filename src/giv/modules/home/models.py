"""Mappings of the tables the home module reads. The team's SQL owns them (db/schema).

Columns the database fills (ids, timestamps) carry FetchedValue, so SQLAlchemy never sends
a value for them and reads them back after an insert or update.
"""

from datetime import datetime
from typing import Any
from uuid import UUID

from sqlalchemy import FetchedValue, Text
from sqlalchemy.dialects.postgresql import ARRAY, JSONB
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column

from giv.core.db.base import TYPE_ANNOTATION_MAP, new_metadata


class Base(DeclarativeBase):
    metadata = new_metadata()
    type_annotation_map = TYPE_ANNOTATION_MAP


class AppConfigEntry(Base):
    """Versioned configuration values, such as bottom_tabs (HOME-06.2)."""

    __tablename__ = "app_config_entries"

    id: Mapped[UUID] = mapped_column(primary_key=True, server_default=FetchedValue())
    config_key: Mapped[str]
    version: Mapped[int]
    value: Mapped[Any] = mapped_column(JSONB)
    description: Mapped[str | None]
    effective_from: Mapped[datetime] = mapped_column(server_default=FetchedValue())
    effective_to: Mapped[datetime | None]
    created_at: Mapped[datetime] = mapped_column(server_default=FetchedValue())


class FeatureFlag(Base):
    """One switch, such as home_tile_sam (HOME-01.8)."""

    __tablename__ = "feature_flags"

    flag_key: Mapped[str] = mapped_column(primary_key=True)
    description: Mapped[str | None]
    enabled: Mapped[bool]
    platforms: Mapped[list[str]] = mapped_column(ARRAY(Text()))
    min_app_version: Mapped[str | None]
    rollout: Mapped[dict[str, Any]]
    updated_at: Mapped[datetime] = mapped_column(
        server_default=FetchedValue(), server_onupdate=FetchedValue()
    )


class FeatureFlagOverride(Base):
    """A switch set for one user or one circle, so testers can turn a tile on for one account."""

    __tablename__ = "feature_flag_overrides"

    id: Mapped[UUID] = mapped_column(primary_key=True, server_default=FetchedValue())
    flag_key: Mapped[str]
    user_id: Mapped[UUID | None]
    circle_id: Mapped[UUID | None]
    enabled: Mapped[bool]
    created_at: Mapped[datetime] = mapped_column(server_default=FetchedValue())
