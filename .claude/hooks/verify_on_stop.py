"""Stop hook: Claude stops only when uv run poe verify-fast passes.

It runs the tasks of verify-fast one by one. When any fails, Claude gets the failing tasks and
the end of their output, and keeps working. If they still fail when Claude next tries to stop,
it may stop, and the person sees which checks fail. A pass is remembered in
.local/verify_fast.ok against the state of the working tree, so stopping again with no change
does not run the checks again. Standard library only.
"""

import contextlib
import hashlib
import io
import json
import os
import shutil
import subprocess
import sys
import time
import tomllib
from pathlib import Path
from typing import Any, Final

ROOT: Final = Path(__file__).resolve().parents[2]
STAMP: Final = ROOT / ".local" / "verify_fast.ok"
TASK: Final = "verify-fast"
BUDGET: Final = 840.0
"""Seconds for all the tasks together: the hook's timeout in .claude/settings.json is 900."""
MAX_REASON: Final = 8000
MAX_TAIL: Final = 3000


def read_input() -> dict[str, Any]:
    try:
        data = json.loads(sys.stdin.buffer.read().decode("utf-8", errors="replace"))
    except ValueError:
        return {}
    return data if isinstance(data, dict) else {}


def git_output(*args: str) -> bytes | None:
    try:
        done = subprocess.run(
            ["git", *args],
            cwd=ROOT,
            capture_output=True,
            check=False,
            timeout=30,
        )
    except OSError, subprocess.TimeoutExpired:
        return None
    return done.stdout if done.returncode == 0 else None


def fingerprint() -> str | None:
    """A digest of HEAD and of each uncommitted file's size and time; None without git."""
    status = git_output("status", "--porcelain=v1", "-z", "--untracked-files=all")
    if status is None:
        return None
    digest = hashlib.sha256(git_output("rev-parse", "--verify", "--quiet", "HEAD") or b"")
    digest.update(status)
    for entry in status.split(b"\0"):
        if len(entry) <= 3:
            continue
        try:
            info = (ROOT / entry[3:].decode("utf-8", errors="replace")).stat()
        except OSError:
            continue
        digest.update(f"{info.st_size}:{info.st_mtime_ns};".encode())
    return digest.hexdigest()


def read_stamp() -> str:
    try:
        return STAMP.read_text(encoding="utf-8").strip()
    except OSError, UnicodeDecodeError:
        return ""


def write_stamp(state: str | None) -> None:
    if state is None:
        return
    with contextlib.suppress(OSError):
        STAMP.parent.mkdir(exist_ok=True)
        STAMP.write_text(f"{state}\n", encoding="utf-8")


def verify_tasks() -> list[str]:
    """The tasks of pyproject's verify-fast sequence; [verify-fast] when they cannot be read."""
    try:
        with (ROOT / "pyproject.toml").open("rb") as file:
            tasks = tomllib.load(file)["tool"]["poe"]["tasks"]
    except OSError, KeyError, TypeError, tomllib.TOMLDecodeError:
        return [TASK]
    entry = tasks.get(TASK) if isinstance(tasks, dict) else None
    sequence = entry.get("sequence") if isinstance(entry, dict) else None
    if isinstance(sequence, list) and sequence and all(isinstance(item, str) for item in sequence):
        return sequence
    return [TASK]


def poe(task: str) -> list[str]:
    """The command that runs one poe task, through uv when uv can be found."""
    uv = os.environ.get("UV") or shutil.which("uv")
    if uv:
        return [uv, "run", "--quiet", "poe", task]
    return [sys.executable, "-m", "poethepoet", task]


def as_text(output: object) -> str:
    if isinstance(output, bytes):
        return output.decode("utf-8", errors="replace")
    return output if isinstance(output, str) else ""


def run_task(task: str, timeout: float) -> tuple[int, str]:
    """The exit code and output of one task; 124 when it ran out of time."""
    env = {**os.environ, "NO_COLOR": "1", "PY_COLORS": "0"}
    env.pop("FORCE_COLOR", None)
    try:
        done = subprocess.run(
            poe(task),
            cwd=ROOT,
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            encoding="utf-8",
            errors="replace",
            check=False,
            timeout=timeout,
        )
    except subprocess.TimeoutExpired as exc:
        return 124, f"{as_text(exc.output)}\n(stopped after {timeout:.0f} seconds)"
    except OSError as exc:
        return 127, f"could not start the task: {exc}"
    return done.returncode, done.stdout


def tail(text: str, limit: int) -> str:
    """The end of a long output, where most tools print their summary."""
    text = text.strip()
    return text if len(text) <= limit else f"...{text[-limit:]}"


def main() -> int:
    for stream in (sys.stdout, sys.stderr):
        if isinstance(stream, io.TextIOWrapper):
            stream.reconfigure(encoding="utf-8", errors="backslashreplace")
    second_try = read_input().get("stop_hook_active") is True
    state = fingerprint()
    if state is not None and read_stamp() == state:
        return 0
    deadline = time.monotonic() + BUDGET
    failures: list[tuple[str, int, str]] = []
    for task in verify_tasks():
        left = deadline - time.monotonic()
        if left < 5:
            failures.append((task, 124, "Not run: verify-fast ran out of time."))
            continue
        code, output = run_task(task, left)
        if code != 0:
            failures.append((task, code, output))
    if not failures:
        write_stamp(fingerprint())
        return 0
    names = ", ".join(task for task, _, _ in failures)
    if second_try:
        message = f"verify-fast still fails ({names}). Run uv run poe verify-fast to see why."
        print(json.dumps({"systemMessage": message}, ensure_ascii=False))
        return 0
    share = max(500, min(MAX_TAIL, MAX_REASON // len(failures)))
    parts = [f"verify-fast failed: {names}. Fix the causes before you stop; never weaken a check."]
    for task, code, output in failures:
        parts.append(f"--- {task} (exit {code}) ---\n{tail(output, share)}")
    reason = "\n\n".join(parts)
    print(json.dumps({"decision": "block", "reason": reason}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
