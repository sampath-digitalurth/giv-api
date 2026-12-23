"""Take a new version of the team's SQL into db/schema/: `uv run poe sync-schema`.

    uv run poe sync-schema --from <folder> --version 1.1 --date 2027-01-15

Copies every *.sql file byte for byte, rewrites manifest.toml (sums, run order, pending
files) and the Version and Copied rows of SOURCE.md, then lists what changed. Files that
the new version no longer holds stay unless --prune. Next steps: docs/agents/sync-schema.md.
"""

import argparse
import json
import re
import sys
import tomllib
from collections.abc import Sequence
from dataclasses import dataclass, replace
from datetime import date
from hashlib import sha256
from pathlib import Path
from typing import Any, Final

from tools.common import ROOT, ToolError, read_text, rel, setup_output, today, write_text
from tools.notes import is_iso_date
from tools.specs import VERSION_TEXT

SCHEMA_DIR: Final = ROOT / "db" / "schema"
MANIFEST_FILE: Final = SCHEMA_DIR / "manifest.toml"
SOURCE_NOTE: Final = SCHEMA_DIR / "SOURCE.md"


@dataclass(frozen=True, slots=True)
class Manifest:
    source: str
    version: str
    synced: str
    run: tuple[str, ...]
    run_as_superuser: tuple[str, ...]
    pending: tuple[str, ...]
    sums: dict[str, str]
    """File name -> SHA-256, in hex."""


@dataclass(frozen=True, slots=True)
class Request:
    source_dir: Path
    version: str
    version_date: str | None
    source: str | None
    run: tuple[str, ...] | None
    superuser: tuple[str, ...] | None
    pending: tuple[str, ...] | None
    prune: bool


def _strings(data: dict[str, Any], key: str) -> tuple[str, ...]:
    value = data.get(key, [])
    return tuple(str(item) for item in value) if isinstance(value, list) else ()


def read_manifest() -> Manifest:
    try:
        data = tomllib.loads(read_text(MANIFEST_FILE))
    except (OSError, tomllib.TOMLDecodeError) as exc:
        msg = f"{rel(MANIFEST_FILE)}: cannot read it ({exc.__class__.__name__})"
        raise ToolError(msg) from exc
    entries = data.get("files", [])
    sums: dict[str, str] = {}
    for entry in entries if isinstance(entries, list) else []:
        if isinstance(entry, dict):
            sums[str(entry.get("name"))] = str(entry.get("sha256"))
    return Manifest(
        source=str(data.get("source", "the team's db_schema folder")),
        version=str(data.get("version", "")),
        synced=str(data.get("synced", "")),
        run=_strings(data, "run"),
        run_as_superuser=_strings(data, "run_as_superuser"),
        pending=_strings(data, "pending"),
        sums=sums,
    )


def _toml_list(names: Sequence[str]) -> str:
    return "[" + ", ".join(json.dumps(name) for name in names) + "]"


def render_manifest(manifest: Manifest) -> str:
    """The manifest, in the one layout this tool writes."""
    lines = [
        "# Written by `uv run poe sync-schema`. Do not edit by hand.",
        "# `uv run poe checks` (schema checksums) fails when a file here differs from its sum.",
        "",
        f"source = {json.dumps(manifest.source)}",
        f"version = {json.dumps(manifest.version)}",
        f"synced = {json.dumps(manifest.synced)}",
        "",
        "# Files that build a database, in order (tools/dbload.py and the test harness).",
        f"run = {_toml_list(manifest.run)}",
        "",
        "# Run as the database superuser (extensions, roles, schema). Every other file runs as giv_migrator.",
        f"run_as_superuser = {_toml_list(manifest.run_as_superuser)}",
        "",
        "# Named in `run` but not received yet. The loader skips them, and tests insert the rows they need.",
        f"pending = {_toml_list(manifest.pending)}",
    ]
    for name, digest in sorted(manifest.sums.items()):
        entry = [f"name = {json.dumps(name)}", f"sha256 = {json.dumps(digest)}"]
        lines += ["", "[[files]]", *entry]
    return "\n".join(lines) + "\n"


def human_date(day: date) -> str:
    """2026-12-21 -> '21 Dec 2026', the way SOURCE.md writes dates."""
    return f"{day.day} {day:%b} {day.year}"


def _set_row(text: str, label: str, value: str) -> str:
    """Replace the value in the `| label | value |` row of SOURCE.md's table."""
    pattern = re.compile(rf"^\| {re.escape(label)} \|.*\|[ \t]*$", re.MULTILINE)
    updated, count = pattern.subn(lambda _: f"| {label} | {value} |", text, count=1)
    if count == 0:
        msg = f"{rel(SOURCE_NOTE)}: has no '| {label} |' row to update"
        raise ToolError(msg)
    return updated


def _check_request(request: Request) -> list[Path]:
    """The .sql files to copy. Raises ToolError when the request cannot be carried out."""
    folder = request.source_dir
    if not folder.is_dir():
        msg = f"--from {folder} is not a folder"
        raise ToolError(msg)
    if folder.resolve() == SCHEMA_DIR.resolve():
        msg = "--from must be the team's folder, not db/schema/ itself"
        raise ToolError(msg)
    if not VERSION_TEXT.fullmatch(request.version):
        msg = f"--version {request.version!r} is not a version number such as 1.1"
        raise ToolError(msg)
    if request.version_date is not None and not is_iso_date(request.version_date):
        msg = f"--date {request.version_date!r} is not a date written YYYY-MM-DD"
        raise ToolError(msg)
    files = sorted(path for path in folder.glob("*.sql") if path.is_file())
    if not files:
        msg = f"--from {folder} holds no .sql files"
        raise ToolError(msg)
    return files


def _plan_order(request: Request, old: Manifest, present: set[str]) -> Manifest:
    """The run order, superuser files and pending files, checked against the files present."""
    run = request.run if request.run is not None else old.run
    superuser = request.superuser if request.superuser is not None else old.run_as_superuser
    if request.pending is not None:
        pending = request.pending
    else:
        pending = tuple(name for name in old.pending if name not in present)
    problems: list[str] = []
    for name in run:
        if name not in present and name not in pending:
            problems.append(f"run names {name}, which is neither copied nor pending")
    for name in pending:
        if name in present:
            problems.append(f"pending names {name}, which has arrived")
        if name not in run:
            problems.append(f"pending names {name}, which run does not")
    for name in superuser:
        if name not in run:
            problems.append(f"run_as_superuser names {name}, which run does not")
    if problems:
        msg = "; ".join(problems) + ". Pass --run, --superuser or --pending to set the order."
        raise ToolError(msg)
    return replace(old, run=run, run_as_superuser=superuser, pending=pending)


def sync(request: Request) -> int:
    files = _check_request(request)
    old = read_manifest()
    added: list[str] = []
    changed: list[str] = []
    for path in files:
        target = SCHEMA_DIR / path.name
        data = path.read_bytes()
        if target.is_file() and target.read_bytes() == data:
            continue
        if target.is_file():
            changed.append(path.name)
        else:
            added.append(path.name)
        target.write_bytes(data)
    copied = {path.name for path in files}
    gone = sorted(path for path in SCHEMA_DIR.glob("*.sql") if path.name not in copied)
    if request.prune:
        for path in gone:
            path.unlink()
    present = {path.name for path in SCHEMA_DIR.glob("*.sql")}
    sums = {name: sha256((SCHEMA_DIR / name).read_bytes()).hexdigest() for name in present}
    ordered = _plan_order(request, old, present)
    manifest = replace(
        ordered,
        source=request.source or old.source,
        version=request.version,
        synced=today().isoformat(),
        sums=sums,
    )
    write_text(MANIFEST_FILE, render_manifest(manifest))
    version_cell = request.version
    if request.version_date:
        version_cell += f" ({human_date(date.fromisoformat(request.version_date))})"
    note = _set_row(read_text(SOURCE_NOTE), "Version", version_cell)
    note = _set_row(note, "Copied", human_date(today()))
    if request.source:
        note = _set_row(note, "Source", request.source)
    write_text(SOURCE_NOTE, note)
    _report(old, manifest, added, changed, [path.name for path in gone], pruned=request.prune)
    return 0


def _report(
    old: Manifest,
    new: Manifest,
    added: list[str],
    changed: list[str],
    gone: list[str],
    *,
    pruned: bool,
) -> None:
    print(f"db/schema/: version {old.version or 'none'} -> {new.version}")
    for name in added:
        print(f"  added: {name}")
    for name in changed:
        print(f"  changed: {name}")
    for name in gone:
        print(f"  {'removed' if pruned else 'kept, not in the new version'}: {name}")
    if not (added or changed or gone):
        print("  no file changed")
    outside = sorted(name for name in new.sums if name not in new.run)
    if outside:
        print(f"Not in the run order, so the loader skips them: {', '.join(outside)}")
    print("Next: read the diff of db/schema/, then follow docs/agents/sync-schema.md.")


def _names(text: str | None) -> tuple[str, ...] | None:
    if text is None:
        return None
    return tuple(name.strip() for name in text.split(",") if name.strip())


def main(argv: Sequence[str] | None = None) -> int:
    setup_output()
    parser = argparse.ArgumentParser(
        prog="uv run poe sync-schema",
        description="Copy a new version of the team's SQL into db/schema/.",
    )
    parser.add_argument(
        "--from",
        dest="source_dir",
        type=Path,
        required=True,
        help="the folder holding the team's .sql files",
    )
    parser.add_argument("--version", required=True, help="the team's version, such as 1.1")
    parser.add_argument("--date", help="the date of that version, YYYY-MM-DD, for SOURCE.md")
    parser.add_argument(
        "--source",
        help="where the files came from, in words, never a personal path (default: as before)",
    )
    parser.add_argument(
        "--run",
        help="the run order, comma-separated (default: as before)",
    )
    parser.add_argument(
        "--superuser",
        help="the files to run as the superuser, comma-separated (default: as before)",
    )
    parser.add_argument(
        "--pending",
        help="files named in the run order but not received yet (default: those still missing)",
    )
    parser.add_argument(
        "--prune",
        action="store_true",
        help="delete files that the new version no longer holds",
    )
    args = parser.parse_args(argv)
    request = Request(
        source_dir=args.source_dir,
        version=args.version,
        version_date=args.date,
        source=args.source,
        run=_names(args.run),
        superuser=_names(args.superuser),
        pending=_names(args.pending),
        prune=args.prune,
    )
    try:
        return sync(request)
    except ToolError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
