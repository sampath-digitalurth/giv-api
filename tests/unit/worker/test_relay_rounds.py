"""The relay loop keeps running when a round fails, and stops when asked (ADR-0007)."""

import asyncio
from dataclasses import dataclass, field
from typing import Any

from giv.adapters.email import FakeEmailSender
from giv.core.config import Settings
from giv.worker.relay import OutboxRelay
from tests.support.logs import capture_logs
from tests.support.planted import PLANTED_DETAIL

STOP_WITHIN_SECONDS = 10


class _FailingBlock:
    async def __aenter__(self) -> None:
        raise OSError(PLANTED_DETAIL)

    async def __aexit__(self, *exc_info: object) -> None:
        return None


@dataclass
class BrokenDatabase:
    """A database that cannot be reached. It asks the relay to stop after the first try."""

    stop: asyncio.Event
    tries: list[Any] = field(default_factory=list)

    def service(self, purpose: Any, *, acting_user_id: Any = None) -> _FailingBlock:
        self.tries.append(purpose)
        self.stop.set()
        return _FailingBlock()


def relay_on(database: BrokenDatabase) -> OutboxRelay:
    unreachable: Any = database
    return OutboxRelay(unreachable, FakeEmailSender(), worker_id="unit-relay", poll_seconds=0.01)


async def test_a_failed_round_is_logged_without_its_message(settings: Settings) -> None:
    logs = capture_logs(settings)
    stop = asyncio.Event()
    database = BrokenDatabase(stop)
    await asyncio.wait_for(relay_on(database).run(stop), timeout=STOP_WITHIN_SECONDS)
    failures = logs.named("relay_round_failed")
    assert len(database.tries) == 1
    assert [item["exc_type"] for item in failures] == ["OSError"]
    assert PLANTED_DETAIL not in logs.text


async def test_the_relay_stops_when_asked(settings: Settings) -> None:
    logs = capture_logs(settings)
    stop = asyncio.Event()
    stop.set()
    database = BrokenDatabase(stop)
    await asyncio.wait_for(relay_on(database).run(stop), timeout=STOP_WITHIN_SECONDS)
    assert database.tries == []
    assert [item["event"] for item in logs.events()] == ["relay_started", "relay_stopped"]
