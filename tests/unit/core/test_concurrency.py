"""Edits name the version they change: 428 without If-Match, 412 when it is stale (A5)."""

from datetime import UTC, datetime, timedelta, timezone

import pytest

from giv.core.concurrency import etag_for, require_if_match
from giv.core.errors import PreconditionFailed, PreconditionRequired

UPDATED_AT = datetime(2026, 1, 1, tzinfo=UTC)


def test_the_etag_is_the_update_time_in_microseconds() -> None:
    assert etag_for(datetime(1970, 1, 1, tzinfo=UTC)) == '"0"'
    assert etag_for(UPDATED_AT) == '"1767225600000000"'


def test_one_microsecond_makes_another_version() -> None:
    assert etag_for(UPDATED_AT + timedelta(microseconds=1)) != etag_for(UPDATED_AT)


def test_the_same_instant_in_another_zone_has_the_same_etag() -> None:
    elsewhere = UPDATED_AT.astimezone(timezone(timedelta(hours=5, minutes=30)))
    assert etag_for(elsewhere) == etag_for(UPDATED_AT)


@pytest.mark.parametrize("if_match", [None, "", "   "])
def test_a_missing_if_match_is_428(if_match: str | None) -> None:
    with pytest.raises(PreconditionRequired):
        require_if_match(if_match, UPDATED_AT)


@pytest.mark.parametrize(
    "if_match",
    ['"1767225599999999"', '"0"', "1767225600000000"],
    ids=["one-microsecond-older", "much-older", "without-quotes"],
)
def test_another_version_is_412(if_match: str) -> None:
    with pytest.raises(PreconditionFailed):
        require_if_match(if_match, UPDATED_AT)


def test_the_current_version_passes() -> None:
    require_if_match(f" {etag_for(UPDATED_AT)} ", UPDATED_AT)
