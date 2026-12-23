"""Time rules (habit): store UTC timestamptz beside an IANA zone name.

Stored timestamps come from the database (now() and column defaults). now_utc() is the
one clock for values that are never stored: token times, timeouts and the like. The
banned-pattern test refuses any other clock read in src/.
"""

from datetime import UTC, datetime
from typing import Annotated
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from pydantic import AfterValidator


def now_utc() -> datetime:
    """The current time in UTC, for values that are never stored."""
    return datetime.now(UTC)


def validate_time_zone(name: str) -> str:
    """Return the name if it is a known IANA zone (for example Europe/London), else raise."""
    try:
        ZoneInfo(name)
    except (ZoneInfoNotFoundError, ValueError) as exc:
        msg = "Unknown time zone"
        raise ValueError(msg) from exc
    return name


TimeZoneName = Annotated[str, AfterValidator(validate_time_zone)]
"""Use for any field that holds a time zone."""
