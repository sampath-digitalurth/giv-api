"""Edit conflicts (A5): updated_at is the version.

Reads of an editable thing send `ETag: etag_for(updated_at)`. Edits must send it back in
If-Match: a missing header is 428, a different version is 412. Check it inside the same
transaction that makes the change.
"""

from datetime import UTC, datetime, timedelta
from typing import Annotated, Final

from fastapi import Header

from giv.core.errors import PreconditionFailed, PreconditionRequired

_EPOCH: Final = datetime(1970, 1, 1, tzinfo=UTC)


def etag_for(updated_at: datetime) -> str:
    """A strong ETag made from the row's updated_at, to the microsecond."""
    micros = (updated_at - _EPOCH) // timedelta(microseconds=1)
    return f'"{micros}"'


def require_if_match(if_match: str | None, current_updated_at: datetime) -> None:
    """Raise 428 when If-Match is missing and 412 when it names another version."""
    if if_match is None or not if_match.strip():
        raise PreconditionRequired
    if if_match.strip() != etag_for(current_updated_at):
        raise PreconditionFailed


IfMatch = Annotated[
    str | None,
    Header(alias="If-Match", description="The ETag of the version being changed (A5)."),
]
