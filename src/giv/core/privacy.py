"""Health data never leaves through URLs, logs, analytics, push text or email.

- Wrap a value in Sensitive to keep it out of logs and reprs; call reveal() only where
  the value is needed, such as the email adapter.
- Mark an API field with sensitive_field(); the route test refuses such fields, and any
  sensitive-looking name, in a path or query.
- The log redactor (giv.core.logging) removes values under SENSITIVE_KEYS.
"""

import re
from typing import Any, Final

from pydantic import Field

REDACTED: Final = "[redacted]"
SENSITIVE_MARKER: Final = "x-sensitive"

SENSITIVE_KEYS: Final = frozenset(
    {
        "authorization",
        "token",
        "access_token",
        "id_token",
        "refresh_token",
        "invite_token",
        "password",
        "secret",
        "email",
        "recipient_email",
        "phone",
        "display_name",
        "given_name",
        "family_name",
        "preferred_name",
        "invited_name",
        "date_of_birth",
        "notes",
        "condition",
        "conditions",
        "other_text",
        "diagnosis",
        "message",
        "body",
        "link",
        "link_enc",
        "payload",
        "ip_address",
    }
)

SENSITIVE_NAME = re.compile(
    r"token|secret|password|email|phone|name|birth|dob|condition|diagnos|medic|health|note|address|link",
    re.IGNORECASE,
)


class Sensitive[T]:
    """A value that must never be logged or shown. str() and repr() hide it."""

    __slots__ = ("_value",)

    def __init__(self, value: T) -> None:
        self._value = value

    def reveal(self) -> T:
        return self._value

    def __repr__(self) -> str:
        return f"Sensitive({REDACTED!r})"

    def __str__(self) -> str:
        return REDACTED


def is_sensitive_key(key: str) -> bool:
    return key.lower() in SENSITIVE_KEYS


def sensitive_field(**kwargs: Any) -> Any:
    """A Pydantic Field marked as sensitive: allowed in request and response bodies only."""
    return Field(json_schema_extra={SENSITIVE_MARKER: True}, **kwargs)
