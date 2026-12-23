"""Turn the notes in changes/ into a section of CHANGELOG.md: `uv run poe release-notes`.

    uv run poe release-notes --version 0.2.0 --date 2027-01-15   write it, delete the notes
    uv run poe release-notes --version 0.2.0 --dry-run           print it, change nothing
    uv run poe release-notes --version 0.2.0 --keep              write it, keep the notes

The newest release comes first. Breaking changes lead, so the mobile lanes see them.
"""

import argparse
import re
import sys
from collections.abc import Sequence
from typing import Final

from tools.common import ROOT, ToolError, read_text, setup_output, today, write_text
from tools.notes import Note, is_iso_date, note_files, read_note

CHANGELOG_FILE: Final = ROOT / "CHANGELOG.md"
RELEASE_VERSION: Final = re.compile(r"\d+\.\d+\.\d+")
GROUPS: Final = (
    ("breaking", "Breaking changes"),
    ("security", "Security"),
    ("feature", "Features"),
    ("fix", "Fixes"),
    ("internal", "Internal"),
)


def render_section(version: str, day: str, notes: Sequence[Note]) -> str:
    """'## 0.2.0 - 2027-01-15', then one group per note type, in the order of GROUPS."""
    lines = [f"## {version} - {day}"]
    for note_type, heading in GROUPS:
        chosen = [note for note in notes if note.type == note_type]
        if not chosen:
            continue
        lines += ["", f"### {heading}", ""]
        for note in chosen:
            refs = f" ({', '.join(note.refs)})" if note.refs else ""
            lines.append(f"- {' '.join(note.body.split())}{refs}")
    return "\n".join(lines) + "\n"


def insert_section(changelog: str, section: str, version: str) -> str:
    """The changelog with the section above the newest release, or at the end if none."""
    if re.search(rf"^## {re.escape(version)}\b", changelog, re.MULTILINE):
        msg = f"CHANGELOG.md already has a section for {version}"
        raise ToolError(msg)
    newest = re.search(r"^## ", changelog, re.MULTILINE)
    if newest is None:
        return changelog.rstrip("\n") + "\n\n" + section
    return changelog[: newest.start()] + section + "\n" + changelog[newest.start() :]


def release(version: str, day: str | None, *, dry_run: bool, keep: bool) -> int:
    if not RELEASE_VERSION.fullmatch(version):
        msg = f"--version {version!r} is not a release number such as 0.2.0"
        raise ToolError(msg)
    if day is not None and not is_iso_date(day):
        msg = f"--date {day!r} is not a date written YYYY-MM-DD"
        raise ToolError(msg)
    paths = note_files()
    if not paths:
        msg = "changes/ holds no notes, so there is nothing to release"
        raise ToolError(msg)
    notes = [read_note(path) for path in paths]
    section = render_section(version, day or today().isoformat(), notes)
    updated = insert_section(read_text(CHANGELOG_FILE), section, version)
    if dry_run:
        print(section, end="")
        return 0
    write_text(CHANGELOG_FILE, updated)
    if not keep:
        for path in paths:
            path.unlink()
    kept = "kept the notes" if keep else "removed the notes from changes/"
    print(f"CHANGELOG.md: added {version} from {len(notes)} notes; {kept}")
    return 0


def main(argv: Sequence[str] | None = None) -> int:
    setup_output()
    parser = argparse.ArgumentParser(
        prog="uv run poe release-notes",
        description="Build the CHANGELOG.md section for a release from the notes in changes/.",
    )
    parser.add_argument("--version", required=True, help="the release, such as 0.2.0")
    parser.add_argument(
        "--date",
        help="the release date, YYYY-MM-DD (default: today, in UTC)",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="print the section and change nothing",
    )
    parser.add_argument("--keep", action="store_true", help="keep the notes after writing")
    args = parser.parse_args(argv)
    try:
        return release(args.version, args.date, dry_run=args.dry_run, keep=args.keep)
    except ToolError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
