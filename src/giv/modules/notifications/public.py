"""What other packages may use from notifications. The worker renders emails with these."""

from giv.modules.notifications.errors import TemplateError, TemplateNotFound, TemplateRenderFailed
from giv.modules.notifications.service import DEFAULT_LOCALE, RenderedEmail, render_email

__all__ = [
    "DEFAULT_LOCALE",
    "RenderedEmail",
    "TemplateError",
    "TemplateNotFound",
    "TemplateRenderFailed",
    "render_email",
]
