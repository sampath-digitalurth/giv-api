"""The requirement index and the spec folders under docs/specs/, read once for every tool.

Reading is lenient: a malformed spec still loads, and the `specs` check in tools/checks.py
says what is wrong with it.
"""

import re
from dataclasses import dataclass
from functools import cache
from pathlib import Path
from typing import Any, Final

import yaml

from tools.common import ROOT, ToolError, front_matter, outside_code, read_text, rel, sections

SPECS_DIR: Final = ROOT / "docs" / "specs"
INDEX_FILE: Final = SPECS_DIR / "requirements-index.yaml"

STATUSES: Final = ("Draft", "Ready", "In progress", "Done")
ACTIVE_STATUSES: Final = frozenset({"In progress", "Done"})
"""Specs being built or built: they need a design, a task list and a test per criterion."""

SPEC_HEADINGS: Final = (
    "Requirements covered",
    "Acceptance criteria",
    "Out of scope",
    "Open questions",
)
DESIGN_HEADINGS: Final = (
    "Calls",
    "Tables and keys",
    "Transactions and repeats",
    "Outbox and jobs",
    "Audit rows",
    "Health data and logging",
    "Decisions",
    "Test plan",
)
FRONT_MATTER_KEYS: Final = (
    "id",
    "title",
    "source",
    "source_version",
    "status",
    "depends_on",
    "adrs",
)

SUBFEATURE_ID: Final = re.compile(r"[A-Z]{2,5}-\d{2}")
STATEMENT_ID: Final = re.compile(r"(?P<sub>[A-Z]{2,5}-\d{2})\.\d+[a-z]?")
CRITERION_ID: Final = re.compile(r"AC-(?P<sub>[A-Z]{2,5}-\d{2})\.\d+[a-z]?")
QUESTION_ID: Final = re.compile(r"Q-(?P<sub>[A-Z]{2,5}-\d{2})-\d+")
VERSION_TEXT: Final = re.compile(r"\d+(?:\.\d+)*")


def subfeature_of(item_id: str) -> str | None:
    """'AC-HOME-06.1' and 'HOME-06.2' -> 'HOME-06'. None for anything else."""
    for pattern in (CRITERION_ID, STATEMENT_ID):
        match = pattern.fullmatch(item_id)
        if match:
            return match.group("sub")
    return None


def version_key(text: str) -> tuple[int, ...] | None:
    """'1.10' -> (1, 10), so versions compare as numbers. None when it is not a version."""
    if not VERSION_TEXT.fullmatch(text):
        return None
    return tuple(int(part) for part in text.split("."))


# ---------------------------------------------------------------- the index


@dataclass(frozen=True, slots=True)
class Prefix:
    """One requirement document: an ID prefix such as HOME, its version and its module."""

    name: str
    document: str
    version: str
    module: str
    subfeatures: dict[str, str]
    """Sub-feature ID -> title, as the document gives it."""


@dataclass(frozen=True, slots=True)
class Index:
    prefixes: dict[str, Prefix]

    def lookup(self, subfeature_id: str) -> Prefix | None:
        """The document that lists this sub-feature, or None."""
        prefix = self.prefixes.get(subfeature_id.split("-")[0])
        return prefix if prefix is not None and subfeature_id in prefix.subfeatures else None


@cache
def load_index() -> Index:
    """docs/specs/requirements-index.yaml. Raises ToolError when it is malformed."""
    where = rel(INDEX_FILE)
    try:
        loaded = yaml.safe_load(read_text(INDEX_FILE))
    except (OSError, yaml.YAMLError) as exc:
        msg = f"{where}: cannot read it ({exc.__class__.__name__})"
        raise ToolError(msg) from exc
    entries = loaded.get("prefixes") if isinstance(loaded, dict) else None
    if not isinstance(entries, dict):
        msg = f"{where}: needs a 'prefixes:' mapping"
        raise ToolError(msg)
    prefixes: dict[str, Prefix] = {}
    for name, entry in entries.items():
        prefixes[str(name)] = _prefix(where, str(name), entry)
    return Index(prefixes)


def _prefix(where: str, name: str, entry: Any) -> Prefix:
    fields = entry if isinstance(entry, dict) else {}
    document = fields.get("document")
    version = fields.get("version")
    module = fields.get("module")
    subfeatures = fields.get("subfeatures")
    if not (
        isinstance(document, str)
        and isinstance(version, str)
        and isinstance(module, str)
        and isinstance(subfeatures, dict)
    ):
        msg = f"{where}: {name} needs document, version (in quotes), module and subfeatures"
        raise ToolError(msg)
    if version_key(version) is None:
        msg = f"{where}: {name} version {version!r} is not a version number such as 1.1"
        raise ToolError(msg)
    titles = {str(key): str(value) for key, value in subfeatures.items()}
    bad = [key for key in titles if not SUBFEATURE_ID.fullmatch(key) or key.split("-")[0] != name]
    if bad:
        msg = f"{where}: {name} lists IDs that are not {name}-NN: {', '.join(bad)}"
        raise ToolError(msg)
    return Prefix(name, document, version, module, titles)


# ---------------------------------------------------------------- specs


@dataclass(frozen=True, slots=True)
class Bullet:
    line: int
    text: str
    """The bullet's text without its marker; wrapped lines are joined with a space."""


@dataclass(frozen=True, slots=True)
class Item:
    """A statement (HOME-06.2) or an acceptance criterion (AC-HOME-06.1) of a spec."""

    id: str
    text: str
    line: int
    mobile: bool
    withdrawn_in: str | None

    @property
    def needs_test(self) -> bool:
        """The server must prove it: not only the app's to meet, and not withdrawn."""
        return not self.mobile and self.withdrawn_in is None


@dataclass(slots=True)
class Spec:
    folder: Path
    meta: dict[str, Any]
    text: str
    """The whole of spec.md."""
    problems: list[str]
    """What stopped the files being read; the specs check reports these."""
    headings: list[tuple[int, str]]
    bullets: dict[str, list[Bullet]]
    """Section title -> its top-level bullets."""
    statements: list[Item]
    criteria: list[Item]

    @property
    def spec_file(self) -> Path:
        return self.folder / "spec.md"

    @property
    def design_file(self) -> Path:
        return self.folder / "design.md"

    @property
    def tasks_file(self) -> Path:
        return self.folder / "tasks.md"

    def field(self, key: str) -> str:
        """A text field of the front matter; empty when it is missing or not text."""
        value = self.meta.get(key)
        return value if isinstance(value, str) else ""

    def id_list(self, key: str) -> list[str]:
        """A list field of the front matter, such as adrs; empty when it is not a list."""
        value = self.meta.get(key)
        return [str(item) for item in value] if isinstance(value, list) else []

    @property
    def id(self) -> str:
        return self.field("id") or "-".join(self.folder.name.split("-")[:2])

    @property
    def title(self) -> str:
        return self.field("title")

    @property
    def status(self) -> str:
        return self.field("status")

    @property
    def active(self) -> bool:
        return self.status in ACTIVE_STATUSES

    def open_tasks(self) -> list[tuple[int, str]]:
        """(line, text) of each unticked `- [ ]` line in tasks.md."""
        if not self.tasks_file.is_file():
            return []
        lines = read_text(self.tasks_file).splitlines()
        return [
            (number, match.group(1).strip())
            for number, line in outside_code(lines)
            if (match := _OPEN_TASK.match(line))
        ]


_OPEN_TASK: Final = re.compile(r"^\s*[-*] \[ \]\s*(.*)$")
_BULLET: Final = re.compile(r"^[-*][ \t]+(?P<text>.*)$")
_CONTINUATION: Final = re.compile(r"^[ \t]+\S")
_MARKER: Final = re.compile(r"\s*\[(?P<marker>[^\[\]]+)\]\s*$")
_WITHDRAWN: Final = re.compile(r"withdrawn in v?(?P<version>\d+(?:\.\d+)*)", re.IGNORECASE)
_WITHDRAWN_TAIL: Final = re.compile(
    r"[(]?\bwithdrawn in v?(?P<version>\d+(?:\.\d+)*)[)]?\.?\s*$", re.IGNORECASE
)


def _bullets(lines: list[tuple[int, str]]) -> list[Bullet]:
    found: list[Bullet] = []
    start = 0
    parts: list[str] = []
    for number, line in lines:
        match = _BULLET.match(line)
        if match:
            if parts:
                found.append(Bullet(start, " ".join(parts)))
            start, parts = number, [match.group("text").strip()]
        elif parts and _CONTINUATION.match(line):
            parts.append(line.strip())
        elif parts:
            found.append(Bullet(start, " ".join(parts)))
            parts = []
    if parts:
        found.append(Bullet(start, " ".join(parts)))
    return found


def parse_item(bullet: Bullet, pattern: re.Pattern[str]) -> Item | None:
    """The bullet as an item when it starts with an ID that matches the pattern.

    A trailing [mobile] marks an item only the app can meet; a trailing
    [withdrawn in 1.2] (or "Withdrawn in 1.2.") marks one a later document dropped.
    """
    head, _, rest = bullet.text.partition(" ")
    item_id = head.rstrip(":")
    if not pattern.fullmatch(item_id):
        return None
    text = rest.strip()
    mobile = False
    withdrawn_in: str | None = None
    while marker := _MARKER.search(text):
        label = marker.group("marker").strip()
        withdrawn = _WITHDRAWN.fullmatch(label)
        if label.lower() == "mobile":
            mobile = True
        elif withdrawn:
            withdrawn_in = withdrawn.group("version")
        else:
            break
        text = text[: marker.start()]
    tail = _WITHDRAWN_TAIL.search(text)
    if withdrawn_in is None and tail:
        withdrawn_in = tail.group("version")
    return Item(item_id, text.strip(), bullet.line, mobile, withdrawn_in)


def read_spec(folder: Path) -> Spec:
    spec = Spec(
        folder=folder,
        meta={},
        text="",
        problems=[],
        headings=[],
        bullets={},
        statements=[],
        criteria=[],
    )
    if not spec.spec_file.is_file():
        spec.problems.append(f"{rel(folder)}: has no spec.md")
        return spec
    spec.text = read_text(spec.spec_file)
    where = rel(spec.spec_file)
    try:
        parsed = front_matter(spec.text, where)
    except ToolError as exc:
        spec.problems.append(str(exc))
        parsed = None
    if parsed is None:
        if not spec.problems:
            spec.problems.append(f"{where}: starts without front matter (--- lines)")
        body, first = spec.text, 1
    else:
        spec.meta = parsed.data
        body, first = parsed.body, parsed.body_line
    for section in sections(body, level=2, first=first):
        spec.headings.append((section.line, section.title))
        spec.bullets[section.title] = _bullets(section.lines)
    for bullet in spec.bullets.get("Requirements covered", []):
        if statement := parse_item(bullet, STATEMENT_ID):
            spec.statements.append(statement)
    for bullet in spec.bullets.get("Acceptance criteria", []):
        if criterion := parse_item(bullet, CRITERION_ID):
            spec.criteria.append(criterion)
    return spec


@cache
def load_specs() -> tuple[Spec, ...]:
    """Every folder under docs/specs/, sorted by name."""
    if not SPECS_DIR.is_dir():
        return ()
    return tuple(read_spec(folder) for folder in sorted(SPECS_DIR.iterdir()) if folder.is_dir())


def specs_by_id() -> dict[str, Spec]:
    """Sub-feature ID -> its spec. When two folders claim one ID the first wins here, and the
    specs check fails."""
    found: dict[str, Spec] = {}
    for spec in load_specs():
        found.setdefault(spec.id, spec)
    return found
