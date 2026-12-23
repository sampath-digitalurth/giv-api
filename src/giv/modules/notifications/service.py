"""Rules of the notifications module: turning a template and values into an email.

Templates are plain text with $placeholders (string.Template). A missing value fails the
message rather than sending a half-filled email. The text holds names and the invite
link, so it stays wrapped in Sensitive until the email adapter sends it.
"""

import string
from collections.abc import Mapping
from dataclasses import dataclass
from typing import Final

from sqlalchemy.ext.asyncio import AsyncSession

from giv.core.privacy import Sensitive
from giv.core.types import NotificationChannel
from giv.modules.notifications import repository
from giv.modules.notifications.errors import TemplateNotFound, TemplateRenderFailed

DEFAULT_LOCALE: Final = "en-US"


@dataclass(frozen=True, slots=True)
class RenderedEmail:
    subject: Sensitive[str]
    text: Sensitive[str]


async def render_email(
    session: AsyncSession,
    *,
    template_code: str,
    values: Mapping[str, str],
    locale: str = DEFAULT_LOCALE,
) -> RenderedEmail:
    template = await repository.active_template(
        session, code=template_code, channel=NotificationChannel.EMAIL, locale=locale
    )
    if template is None:
        raise TemplateNotFound(template_code)
    try:
        subject = string.Template(template.subject or "").substitute(values)
        body = string.Template(template.body).substitute(values)
    except KeyError, ValueError:
        # The KeyError names the missing placeholder only; still, keep values out of the chain.
        raise TemplateRenderFailed(template_code) from None
    return RenderedEmail(subject=Sensitive(subject), text=Sensitive(body))
