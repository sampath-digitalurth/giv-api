"""Retries of a failed email wait 1, 5 and 30 minutes; the fourth failure is final (ADR-0007)."""

import pytest

from giv.worker.relay import retry_delay


@pytest.mark.parametrize(("attempts", "minutes"), [(1, 1), (2, 5), (3, 30)])
def test_each_failed_try_waits_longer(attempts: int, minutes: int) -> None:
    assert retry_delay(attempts) == minutes


@pytest.mark.parametrize("attempts", [4, 5, 0, -1])
def test_there_is_no_retry_after_the_fourth_try(attempts: int) -> None:
    assert retry_delay(attempts) is None
