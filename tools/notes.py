"""The change notes in changes/: one per change that touches src/ (changes/README.md)."""

import re
from dataclasses import dataclass
from datetime import date
from pathlib import Path
from typing import Final

from tools.common import ROOT, ToolError, front_matter, read_text, rel

CHANGES_DIR: Final = ROOT / "changes"
NOTE_TYPES: Final = ("feature", "fix", "breaking", "security", "internal")
NOTE_NAME: Final = re.compile(r"(?P<date>\d{4}-\d{2}-\d{2})-[a-z0-9]+(?:-[a-z0-9]+)*\.md")
_ISO_DATE: Final = re.compile(r"\d{4}-\d{2}-\d{2}")


@dataclass(frozen=True, slots=True)
class Note:
    path: Path
    type: str
    refs: tuple[str, ...]
    body: str


def is_iso_date(text: str) -> bool:
    """True for a real date written YYYY-MM-DD."""
    if not _ISO_DATE.fullmatch(text):
        return False
    try:
        date.fromisoformat(text)
    except ValueError:
        return False
    return True


def note_files() -> list[Path]:
    """Every note, oldest first by file name. README.md explains the notes; it is not one."""
    return sorted(path for path in CHANGES_DIR.glob("*.md") if path.name != "README.md")


def note_problems(path: Path) -> list[str]:
    """What is wrong with one note; empty when it is fine."""
    where = rel(path)
    problems: list[str] = []
    match = NOTE_NAME.fullmatch(path.name)
    if match is None:
        problems.append(f"{where}: name it YYYY-MM-DD-short-slug.md")
    elif not is_iso_date(match.group("date")):
        problems.append(f"{where}: {match.group('date')} is not a date")
    try:
        parsed = front_matter(read_text(path), where)
    except ToolError as exc:
        return [*problems, str(exc)]
    if parsed is None:
        msg = f"{where}: start with front matter: type and refs between --- lines"
        return [*problems, msg]
    if parsed.data.get("type") not in NOTE_TYPES:
        problems.append(f"{where}: type must be one of {', '.join(NOTE_TYPES)}")
    if not isinstance(parsed.data.get("refs"), list):
        problems.append(f"{where}: refs must be a list, such as [HOME-06, AC-HOME-06.2]")
    if not parsed.body.strip():
        problems.append(f"{where}: say what changed in a sentence or two after the front matter")
    return problems


def read_note(path: Path) -> Note:
    """One note. Raises ToolError when it is malformed."""
    problems = note_problems(path)
    parsed = None if problems else front_matter(read_text(path), rel(path))
    if parsed is None:
        raise ToolError("; ".join(problems) or f"{rel(path)}: has no front matter")
    refs = parsed.data.get("refs")
    return Note(
        path=path,
        type=str(parsed.data.get("type")),
        refs=tuple(str(ref) for ref in refs) if isinstance(refs, list) else (),
        body=parsed.body.strip(),
    )
