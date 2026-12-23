"""Catch the log lines the app writes, through the real redacting pipeline."""

import io
import json
from dataclasses import dataclass, field
from typing import Any

from giv.core.config import Settings
from giv.core.logging import configure_logging


@dataclass
class LogCapture:
    """Everything written to the log stream, as text and as parsed JSON lines."""

    stream: io.StringIO = field(default_factory=io.StringIO)

    @property
    def text(self) -> str:
        return self.stream.getvalue()

    def events(self) -> list[dict[str, Any]]:
        return [json.loads(line) for line in self.text.splitlines() if line.strip()]

    def named(self, event: str) -> list[dict[str, Any]]:
        return [item for item in self.events() if item.get("event") == event]


def capture_logs(settings: Settings) -> LogCapture:
    """Configure logging as the app does, writing to a buffer the test can read."""
    capture = LogCapture()
    configure_logging(settings, stream=capture.stream)
    return capture
