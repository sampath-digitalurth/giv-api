"""SessionStart hook: tell Claude where the work stands.

Prints the branch and how many files are uncommitted, each spec in progress with its next
open task, and the specs that follow an older version of their requirement document. Claude
Code adds the text to the session's context. Standard library only; it never stops a session.
"""

import io
import re
import subprocess
import sys
from pathlib import Path
from typing import Final

ROOT: Final = Path(__file__).resolve().parents[2]
SPECS: Final = ROOT / "docs" / "specs"
INDEX: Final = SPECS / "requirements-index.yaml"
MAIN_BRANCHES: Final = frozenset({"main", "master"})
MAX_LISTED: Final = 5
CLOSING: Final = "Read AGENTS.md first. Before you stop, uv run poe verify-fast must pass."

_FRONT_MATTER: Final = re.compile(r"\A---[ \t]*\r?\n(.*?)^---", re.DOTALL | re.MULTILINE)
_FIELD: Final = re.compile(r"^([a-z_]+):[ \t]*(.*?)[ \t]*$", re.MULTILINE)
_PREFIX: Final = re.compile(r"  ([A-Z]+):[ \t]*")
_VERSION: Final = re.compile(r"    version:[ \t]*(.+)")
_OPEN_TASK: Final = re.compile(r"^[ \t]*[-*] \[ \][ \t]+(.+?)[ \t]*$", re.MULTILINE)


def git(*args: str) -> str | None:
    """What a git command prints; None when git or the repository is missing."""
    try:
        done = subprocess.run(
            ["git", *args],
            cwd=ROOT,
            capture_output=True,
            encoding="utf-8",
            errors="replace",
            check=False,
            timeout=10,
        )
    except OSError, subprocess.TimeoutExpired:
        return None
    return done.stdout if done.returncode == 0 else None


def scalar(value: str) -> str:
    """A one-line YAML value without its quotes or a trailing comment: enough for these files."""
    text = value.strip()
    if text[:1] in ("'", '"') and text[0] in text[1:]:
        return text[1 : text.index(text[0], 1)]
    return text.split(" #", 1)[0].strip()


def front_matter(path: Path) -> dict[str, str]:
    """The key: value lines between the --- fences at the top of a Markdown file."""
    try:
        text = path.read_text(encoding="utf-8")
    except OSError, UnicodeDecodeError:
        return {}
    block = _FRONT_MATTER.match(text)
    if block is None:
        return {}
    return {key: scalar(value) for key, value in _FIELD.findall(block.group(1))}


def index_versions() -> dict[str, str]:
    """The version of each prefix's requirement document, from requirements-index.yaml."""
    try:
        lines = INDEX.read_text(encoding="utf-8").splitlines()
    except OSError, UnicodeDecodeError:
        return {}
    versions: dict[str, str] = {}
    prefix = ""
    for line in lines:
        if found := _PREFIX.fullmatch(line):
            prefix = found.group(1)
        elif prefix and (found := _VERSION.fullmatch(line)):
            versions[prefix] = scalar(found.group(1))
    return versions


def next_task(folder: Path) -> str:
    """The first unticked task in the folder's tasks.md."""
    try:
        text = (folder / "tasks.md").read_text(encoding="utf-8")
    except OSError, UnicodeDecodeError:
        return "It has no tasks.md yet."
    found = _OPEN_TASK.search(text)
    return f"Next task: {found.group(1)}" if found else "Every task is ticked."


def capped(items: list[str]) -> list[str]:
    """The first few items, then a count of the rest."""
    if len(items) <= MAX_LISTED:
        return items
    return [*items[:MAX_LISTED], f"- and {len(items) - MAX_LISTED} more"]


def branch_lines() -> list[str]:
    """The branch and how many files are uncommitted, with a warning on main."""
    branch = git("branch", "--show-current")
    if branch is None:
        return ["This is not a git repository yet, or git is missing."]
    name = branch.strip() or "a detached HEAD"
    changed = len((git("status", "--porcelain") or "").splitlines())
    noun = "file" if changed == 1 else "files"
    lines = [f"Branch: {name}, with {changed} uncommitted {noun}."]
    if name in MAIN_BRANCHES:
        lines.append(f"This is {name}: start a feature branch, such as feat/<ID>-slug, first.")
    return lines


def spec_lines() -> list[str]:
    """The specs in progress with their next task, and the specs behind their documents."""
    if not SPECS.is_dir():
        return []
    versions = index_versions()
    working: list[str] = []
    behind: list[str] = []
    for folder in sorted(path for path in SPECS.iterdir() if path.is_dir()):
        meta = front_matter(folder / "spec.md")
        spec_id = meta.get("id") or folder.name
        name = f"{spec_id} {meta.get('title', '')}".rstrip()
        if meta.get("status", "").lower() == "in progress":
            working.append(f"- {name}, in docs/specs/{folder.name}/. {next_task(folder)}")
        wanted = versions.get(spec_id.split("-", 1)[0], "")
        have = meta.get("source_version", "")
        if wanted and have and have != wanted:
            behind.append(f"- {name} follows version {have}; the index lists {wanted}.")
    lines = ["Specs in progress:", *capped(working)]
    if not working:
        lines = ["No spec is in progress."]
    if behind:
        lines.append("Specs behind their requirement document (docs/agents/sync-spec.md):")
        lines += capped(behind)
    return lines


def main() -> int:
    if isinstance(sys.stdout, io.TextIOWrapper):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    try:
        lines = [*branch_lines(), *spec_lines()]
    except Exception as exc:
        lines = [f"The orient hook failed ({exc.__class__.__name__})."]
    print("\n".join(["Where the work stands:", *lines, CLOSING]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
