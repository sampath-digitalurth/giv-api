"""PostToolUse hook: format and lint the Python file Claude just changed.

Runs ruff format, ruff check --fix and ruff format again on that one file. When problems are
left, exit 2 hands ruff's report back to Claude to fix. Unused imports and names are left to
verify-fast, so an import is not removed before the edit that uses it. Files outside the
repository, and files that ruff's settings exclude, are left alone.
"""

import importlib.util
import io
import json
import subprocess
import sys
from pathlib import Path
from typing import Any, Final

ROOT: Final = Path(__file__).resolve().parents[2]
SUFFIXES: Final = frozenset({".py", ".pyi"})
LINT: Final = (
    "check",
    "--fix",
    "--ignore=F401,F841",
    "--force-exclude",
    "--output-format=concise",
)
"""Unused imports and names wait for verify-fast: mid-edit, they are often about to be used."""
MAX_REPORT: Final = 4000
TIMEOUT: Final = 60


def read_input() -> dict[str, Any]:
    try:
        data = json.loads(sys.stdin.buffer.read().decode("utf-8", errors="replace"))
    except ValueError:
        return {}
    return data if isinstance(data, dict) else {}


def changed_file(data: dict[str, Any]) -> Path | None:
    """The Python file in the repository that the tool call wrote; None for anything else."""
    tool_input = data.get("tool_input")
    raw = tool_input.get("file_path") if isinstance(tool_input, dict) else None
    if not isinstance(raw, str) or not raw:
        return None
    cwd = data.get("cwd")
    path = Path(raw)
    if not path.is_absolute():
        path = (Path(cwd) if isinstance(cwd, str) and cwd else ROOT) / path
    try:
        path = path.resolve()
        path.relative_to(ROOT)
    except OSError, RuntimeError, ValueError:
        return None
    return path if path.suffix.lower() in SUFFIXES and path.is_file() else None


def ruff(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, "-m", "ruff", *args],
        cwd=ROOT,
        capture_output=True,
        encoding="utf-8",
        errors="replace",
        check=False,
        timeout=TIMEOUT,
    )


def report(name: str, problem: str, output: str) -> int:
    """Hand ruff's words back to Claude: exit 2 shows them to it."""
    text = output.strip()[:MAX_REPORT]
    print(f"{name}: {problem}\n{text}", file=sys.stderr)
    return 2


def main() -> int:
    for stream in (sys.stdout, sys.stderr):
        if isinstance(stream, io.TextIOWrapper):
            stream.reconfigure(encoding="utf-8", errors="backslashreplace")
    path = changed_file(read_input())
    if path is None:
        return 0
    if importlib.util.find_spec("ruff") is None:
        print("format_and_lint: ruff is missing; run uv sync.", file=sys.stderr)
        return 1
    name = path.relative_to(ROOT).as_posix()
    target = str(path)
    try:
        formatted = ruff("format", "--force-exclude", target)
        if formatted.returncode != 0:
            return report(name, "ruff could not format it.", formatted.stderr + formatted.stdout)
        linted = ruff(*LINT, target)
        ruff("format", "--force-exclude", target)
    except (OSError, subprocess.TimeoutExpired) as exc:
        print(f"format_and_lint: ruff did not finish on {name} ({exc}).", file=sys.stderr)
        return 1
    if linted.returncode == 0:
        return 0
    return report(name, "ruff found problems it cannot fix.", linted.stdout + linted.stderr)


if __name__ == "__main__":
    sys.exit(main())
