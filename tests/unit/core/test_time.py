"""Times are UTC; time zones are IANA names (code.md, Ids and time)."""

from datetime import UTC, timedelta

import pytest
from pydantic import BaseModel, ValidationError

from giv.core.time import TimeZoneName, now_utc, validate_time_zone


class Place(BaseModel):
    time_zone: TimeZoneName


def test_now_is_aware_utc() -> None:
    now = now_utc()
    assert now.tzinfo is UTC
    assert now.utcoffset() == timedelta(0)


@pytest.mark.parametrize("name", ["Europe/London", "America/Chicago", "UTC", "Asia/Kolkata"])
def test_known_zones_are_accepted(name: str) -> None:
    assert validate_time_zone(name) == name


@pytest.mark.parametrize("name", ["Mars/Olympus_Mons", "", "../../etc/passwd", "Europe/"])
def test_unknown_zones_are_refused(name: str) -> None:
    with pytest.raises(ValueError, match="Unknown time zone"):
        validate_time_zone(name)


def test_a_model_field_refuses_an_unknown_zone() -> None:
    assert Place(time_zone="Europe/London").time_zone == "Europe/London"
    with pytest.raises(ValidationError, match="Unknown time zone"):
        Place(time_zone="Nowhere/Special")
