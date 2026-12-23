"""The decision records under docs/adr/, read once for every tool."""

import re
from dataclasses import dataclass
from functools import cache
from pathlib import Path
from typing import Any, Final

from tools.common import ROOT, ToolError, front_matter, headings, read_text, rel

ADR_DIR: Final = ROOT / "docs" / "adr"
NOT_RECORDS: Final = frozenset({"README.md", "template.md"})
ADR_STATUSES: Final = ("Proposed", "Accepted", "Superseded")
FROZEN_STATUSES: Final = frozenset({"Accepted", "Superseded"})
"""Accepted records change only through a new record; agents may not edit them."""

FILE_NAME: Final = re.compile(r"(?P<number>\d{4})-[a-z0-9]+(?:-[a-z0-9]+)*\.md")
ADR_ID: Final = re.compile(r"ADR-\d{4}")


@dataclass(frozen=True, slots=True)
class Adr:
    path: Path
    number: str
    """The four digits of the file name, or empty when the name is malformed."""
    meta: dict[str, Any]
    title_line: str | None
    """The first level-1 heading, such as 'ADR-0005: Row-level security with two keys'."""
    problems: tuple[str, ...]

    @property
    def id(self) -> str:
        return f"ADR-{self.number}" if self.number else self.path.stem

    def field(self, key: str) -> str:
        value = self.meta.get(key)
        return value if isinstance(value, str) else ""

    @property
    def title(self) -> str:
        return self.field("title")

    @property
    def status(self) -> str:
        return self.field("status")


def read_adr(path: Path) -> Adr:
    match = FILE_NAME.fullmatch(path.name)
    problems: list[str] = []
    if match is None:
        problems.append(f"{rel(path)}: name it NNNN-short-slug.md, such as 0005-two-keys.md")
    text = read_text(path)
    try:
        parsed = front_matter(text, rel(path))
    except ToolError as exc:
        problems.append(str(exc))
        parsed = None
    if parsed is None and not problems:
        problems.append(f"{rel(path)}: starts without front matter (--- lines)")
    body, first = (parsed.body, parsed.body_line) if parsed else (text, 1)
    titles = headings(body, level=1, first=first)
    return Adr(
        path=path,
        number=match.group("number") if match else "",
        meta=parsed.data if parsed else {},
        title_line=titles[0][1] if titles else None,
        problems=tuple(problems),
    )


@cache
def load_adrs() -> tuple[Adr, ...]:
    """Every record in docs/adr/, sorted by file name."""
    if not ADR_DIR.is_dir():
        return ()
    paths = sorted(path for path in ADR_DIR.glob("*.md") if path.name not in NOT_RECORDS)
    return tuple(read_adr(path) for path in paths)


def adr_ids() -> set[str]:
    return {adr.id for adr in load_adrs()}
