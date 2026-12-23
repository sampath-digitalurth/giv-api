"""Made-up values that tests plant in requests, errors and log calls (ADR-0009).

Each looks like the real thing on purpose. A test plants one, then shows that it never
reaches a reply or a log line.
"""

from typing import Final

PLANTED_EMAIL: Final = "planted.person@example.test"
PLANTED_NAME: Final = "Planted Sample Person"
PLANTED_DETAIL: Final = "planted-diagnosis-7c1e"
PLANTED_NOTE: Final = "planted-note-4f9a"
PLANTED_LINK: Final = "https://giv.example.test/invite/planted-link-2d8b"
