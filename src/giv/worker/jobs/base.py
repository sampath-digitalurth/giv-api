"""What a scheduled job is. `uv run poe new-job <name> ...` writes one from a template."""

from collections.abc import Awaitable, Callable
from dataclasses import dataclass

from giv.core.config import Settings
from giv.core.db import Database, ServicePurpose


@dataclass(frozen=True, slots=True)
class JobContext:
    db: Database
    settings: Settings


@dataclass(frozen=True, slots=True)
class JobSpec:
    name: str
    schedule: str
    """Cron expression in UTC, for the Container Apps job."""
    purpose: ServicePurpose
    """The one service-key purpose this job may use."""
    repeat_safety: str
    """Why running it twice, or after a crash, does no harm."""
    description: str
    run: Callable[[JobContext], Awaitable[None]]
