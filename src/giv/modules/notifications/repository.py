"""SQL of the notifications module. Returns plain records."""

from dataclasses import dataclass

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from giv.core.types import NotificationChannel
from giv.modules.notifications.models import NotificationTemplate


@dataclass(frozen=True, slots=True)
class TemplateText:
    code: str
    version: int
    subject: str | None
    body: str


async def active_template(
    session: AsyncSession, *, code: str, channel: NotificationChannel, locale: str
) -> TemplateText | None:
    """The highest active version of a template for this channel and locale."""
    statement = (
        select(
            NotificationTemplate.code,
            NotificationTemplate.version,
            NotificationTemplate.subject,
            NotificationTemplate.body,
        )
        .where(
            NotificationTemplate.code == code,
            NotificationTemplate.channel == channel.value,
            NotificationTemplate.locale == locale,
            NotificationTemplate.is_active.is_(True),
        )
        .order_by(NotificationTemplate.version.desc())
        .limit(1)
    )
    row = (await session.execute(statement)).first()
    if row is None:
        return None
    return TemplateText(code=row.code, version=row.version, subject=row.subject, body=row.body)
