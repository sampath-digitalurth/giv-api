"""Shared helpers for the project tools: repository paths, text files, front matter,
markdown sections and tables, poe task names and git."""

import io
import json
import os
import re
import subprocess
import sys
import tomllib
import unicodedata
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import UTC, date, datetime
from functools import cache
from pathlib import Path
from typing import Any, Final

import yaml

ROOT: Final = Path(__file__).resolve().parents[1]

SKIPPED_DIRS: Final = frozenset(
    {
        ".git",
        ".hypothesis",
        ".local",
        ".mypy_cache",
        ".pytest_cache",
        ".ruff_cache",
        ".venv",
        "__pycache__",
        "build",
        "dist",
        "htmlcov",
        "node_modules",
        "venv",
    }
)


class ToolError(Exception):
    """Something the person running the tool must fix. Printed without a traceback."""


def setup_output() -> None:
    """Print any character, even on a Windows console or pipe that cannot show it."""
    for stream in (sys.stdout, sys.stderr):
        if isinstance(stream, io.TextIOWrapper):
            stream.reconfigure(errors="backslashreplace")


def rel(path: Path) -> str:
    """The path relative to the repository root, with forward slashes."""
    try:
        return path.resolve().relative_to(ROOT).as_posix()
    except ValueError:
        return path.as_posix()


def read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def write_text(path: Path, text: str) -> bool:
    """Write the text with LF line endings, only when it differs. True when the file changed."""
    if path.is_file() and read_text(path) == text:
        return False
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\n")
    return True


def _skipped(name: str) -> bool:
    return name in SKIPPED_DIRS or name.endswith(".egg-info")


def repo_files(*suffixes: str, under: Path = ROOT) -> list[Path]:
    """Files ending in any of the suffixes, skipping git, caches and virtual environments."""
    found: list[Path] = []
    for folder, dirnames, filenames in under.walk():
        dirnames[:] = sorted(name for name in dirnames if not _skipped(name))
        found.extend(folder / name for name in filenames if name.endswith(suffixes))
    return sorted(found)


def today() -> date:
    """Today's date in UTC, for file names and records."""
    return datetime.now(tz=UTC).date()


# ---------------------------------------------------------------- text

_ASCII_FOLD: Final = str.maketrans(
    {
        "\u00a0": " ",
        "\u2013": "-",
        "\u2014": "-",
        "\u2018": "'",
        "\u2019": "'",
        "\u201c": '"',
        "\u201d": '"',
        "\u2026": "...",
    }
)
_PLAIN_SCALAR: Final = re.compile(r"[A-Za-z0-9][A-Za-z0-9 ,.()'/+-]*")


def ascii_fold(text: str) -> str:
    """The text in plain ASCII: curly quotes and dashes straightened, accents dropped."""
    folded = unicodedata.normalize("NFKD", text.translate(_ASCII_FOLD))
    return folded.encode("ascii", "ignore").decode("ascii")


def slugify(text: str, limit: int = 60) -> str:
    """'Invite a caregiver by email' -> 'invite-a-caregiver-by-email'."""
    slug = re.sub(r"[^a-z0-9]+", "-", ascii_fold(text).lower()).strip("-")
    if len(slug) > limit:
        slug = slug[:limit].rsplit("-", 1)[0]
    return slug or "untitled"


def first_line(text: str) -> str:
    stripped = text.strip()
    return stripped.splitlines()[0] if stripped else ""


def shorten(text: str, limit: int = 70) -> str:
    flat = " ".join(text.split())
    return flat if len(flat) <= limit else flat[: limit - 3].rstrip() + "..."


def md_cell(text: str) -> str:
    """Text safe for one markdown table cell: one line, pipes escaped."""
    return " ".join(text.split()).replace("|", "\\|")


def yaml_text(value: str) -> str:
    """A YAML scalar for a title: plain when YAML reads it back unchanged, quoted otherwise."""
    if _PLAIN_SCALAR.fullmatch(value) and yaml.safe_load(value) == value:
        return value
    return json.dumps(value, ensure_ascii=False)


# ---------------------------------------------------------------- front matter


@dataclass(frozen=True, slots=True)
class FrontMatter:
    data: dict[str, Any]
    body: str
    body_line: int
    """Line number, in the file, of the first line of body."""


_FRONT_MATTER: Final = re.compile(r"\A---[ \t]*\n(.*?)^---[ \t]*$\n?", re.DOTALL | re.MULTILINE)


def front_matter(text: str, where: str) -> FrontMatter | None:
    """The YAML block between the first two --- lines, or None when the text has none."""
    match = _FRONT_MATTER.match(text)
    if match is None:
        return None
    try:
        loaded = yaml.safe_load(match.group(1))
    except yaml.YAMLError as exc:
        msg = f"{where}: the front matter is not valid YAML ({exc.__class__.__name__})"
        raise ToolError(msg) from exc
    if loaded is None:
        loaded = {}
    if not isinstance(loaded, dict):
        msg = f"{where}: the front matter must hold key: value lines"
        raise ToolError(msg)
    data = {str(key): plain(value) for key, value in loaded.items()}
    body_line = text.count("\n", 0, match.end()) + 1
    return FrontMatter(data=data, body=text[match.end() :], body_line=body_line)


def plain(value: Any) -> Any:
    """YAML reads 2026-12-23 as a date; the tools compare text."""
    if isinstance(value, date):
        return value.isoformat()
    if isinstance(value, list):
        return [plain(item) for item in value]
    if isinstance(value, dict):
        return {str(key): plain(item) for key, item in value.items()}
    return value


# ---------------------------------------------------------------- markdown

_FENCE: Final = re.compile(r"^\s*(`{3,}|~{3,})")
_HEADING: Final = re.compile(r"^(#{1,6})[ \t]+(.+?)[ \t]*$")


def outside_code(lines: Sequence[str], first: int = 1) -> list[tuple[int, str]]:
    """(line number, line) for each line outside fenced code blocks."""
    kept: list[tuple[int, str]] = []
    fence = ""
    for number, line in enumerate(lines, start=first):
        match = _FENCE.match(line)
        if match:
            marker = match.group(1)
            if not fence:
                fence = marker
            elif marker[0] == fence[0] and len(marker) >= len(fence):
                fence = ""
            continue
        if not fence:
            kept.append((number, line))
    return kept


@dataclass(frozen=True, slots=True)
class Section:
    title: str
    line: int
    lines: list[tuple[int, str]]


def headings(text: str, level: int, first: int = 1) -> list[tuple[int, str]]:
    """(line number, title) of each heading at exactly this level."""
    found: list[tuple[int, str]] = []
    for number, line in outside_code(text.splitlines(), first):
        match = _HEADING.match(line)
        if match and len(match.group(1)) == level:
            found.append((number, match.group(2)))
    return found


def sections(text: str, level: int = 2, first: int = 1) -> list[Section]:
    """Each section at this level, with its lines up to the next heading at or above it."""
    found: list[Section] = []
    current: Section | None = None
    for number, line in outside_code(text.splitlines(), first):
        match = _HEADING.match(line)
        depth = len(match.group(1)) if match else 0
        if match and depth == level:
            current = Section(match.group(2), number, [])
            found.append(current)
        elif match and depth < level:
            current = None
        elif current is not None:
            current.lines.append((number, line))
    return found


_SEPARATOR_CELL: Final = re.compile(r":?-{3,}:?")
_UNESCAPED_PIPE: Final = re.compile(r"(?<!\\)\|")


def table_cells(line: str) -> list[str]:
    inner = line.strip().removeprefix("|")
    if inner.endswith("|") and not inner.endswith("\\|"):
        inner = inner[:-1]
    return [cell.strip().replace("\\|", "|") for cell in _UNESCAPED_PIPE.split(inner)]


def first_table(lines: Sequence[tuple[int, str]]) -> list[tuple[int, list[str]]]:
    """Rows of the first table among these lines, header first, without the separator row."""
    rows: list[tuple[int, list[str]]] = []
    for number, line in lines:
        if line.lstrip().startswith("|"):
            cells = table_cells(line)
            filled = [cell for cell in cells if cell]
            if filled and all(_SEPARATOR_CELL.fullmatch(cell) for cell in filled):
                continue
            rows.append((number, cells))
        elif rows:
            break
    return rows


# ---------------------------------------------------------------- poe and git


@cache
def poe_tasks() -> frozenset[str]:
    """The task names in pyproject.toml, as `uv run poe <task>` takes them."""
    data = tomllib.loads(read_text(ROOT / "pyproject.toml"))
    tasks = data.get("tool", {}).get("poe", {}).get("tasks", {})
    return frozenset(str(name) for name in tasks) if isinstance(tasks, dict) else frozenset()


@dataclass(frozen=True, slots=True)
class BranchChanges:
    """Files this branch changed since it left the base, plus uncommitted and untracked ones."""

    base: str
    statuses: dict[str, str]
    """Path -> A (added), M (modified), D (deleted), T (type changed) or ? (untracked)."""

    def under(self, prefix: str) -> list[str]:
        return sorted(path for path in self.statuses if path.startswith(prefix))


def git(*args: str) -> str | None:
    """A git command's output, run in the repository root. None when it fails."""
    try:
        done = subprocess.run(
            ["git", *args],
            cwd=ROOT,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            check=False,
        )
    except OSError:
        return None
    return done.stdout if done.returncode == 0 else None


def branch_changes(base: str | None = None) -> BranchChanges | None:
    """None when there is no git, no repository or no base to compare with.

    The base is the one given, else GIV_BASE_REF (CI sets it), else origin/main, else main.
    """
    chosen = base or os.environ.get("GIV_BASE_REF")
    for ref in [chosen] if chosen else ["origin/main", "main"]:
        merge_base = git("merge-base", ref, "HEAD")
        if merge_base is None:
            continue
        diff = git("diff", "--relative", "--name-status", "--no-renames", "-z", merge_base.strip())
        untracked = git("ls-files", "--others", "--exclude-standard", "-z")
        if diff is None or untracked is None:
            return None
        fields = diff.split("\0")
        statuses = {
            path: status[:1]
            for status, path in zip(fields[0::2], fields[1::2], strict=False)
            if status and path
        }
        statuses.update({path: "?" for path in untracked.split("\0") if path})
        return BranchChanges(base=ref, statuses=statuses)
    return None
