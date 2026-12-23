"""Read the PostgreSQL error code (SQLSTATE) behind a SQLAlchemy error.

giv.api.errors maps these codes to problem replies; services may also catch a specific
code, for example a unique clash that means "already invited".
"""

from typing import Final

UNIQUE_VIOLATION: Final = "23505"
FOREIGN_KEY_VIOLATION: Final = "23503"
NOT_NULL_VIOLATION: Final = "23502"
CHECK_VIOLATION: Final = "23514"
INSUFFICIENT_PRIVILEGE: Final = "42501"


def sqlstate(exc: BaseException) -> str | None:
    """The five-character SQLSTATE of the first database error in the chain, if any."""
    seen: set[int] = set()
    current: BaseException | None = exc
    while current is not None and id(current) not in seen:
        seen.add(id(current))
        for attribute in ("sqlstate", "pgcode"):
            value = getattr(current, attribute, None)
            if isinstance(value, str) and value:
                return value
        orig = getattr(current, "orig", None)
        current = orig if isinstance(orig, BaseException) else current.__cause__
    return None
