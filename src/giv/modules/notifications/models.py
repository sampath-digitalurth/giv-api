"""Mappings of the tables the notifications module owns. The team's SQL creates them (db/schema)."""

from datetime import datetime
from uuid import UUID

from sqlalchemy import FetchedValue
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column

from giv.core.db.base import TYPE_ANNOTATION_MAP, new_metadata


class Base(DeclarativeBase):
    metadata = new_metadata()
    type_annotation_map = TYPE_ANNOTATION_MAP


class NotificationTemplate(Base):
    """Message text with $placeholders. Only the service key can read it (worker only)."""

    __tablename__ = "notification_templates"

    id: Mapped[UUID] = mapped_column(primary_key=True, server_default=FetchedValue())
    code: Mapped[str]
    channel: Mapped[str]
    locale: Mapped[str]
    version: Mapped[int]
    subject: Mapped[str | None]
    body: Mapped[str]
    is_active: Mapped[bool]
    created_at: Mapped[datetime] = mapped_column(server_default=FetchedValue())
