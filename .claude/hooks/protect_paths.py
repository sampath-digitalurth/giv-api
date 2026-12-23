"""PreToolUse hook: stop edits and shell commands that touch the guardrails.

Edits are blocked under db/schema/, .claude/, .github/ and .git/hooks/, and to
.pre-commit-config.yaml, every AGENTS.md and CLAUDE.md, accepted or superseded decision
records, the generated contract and pages, and .env files. Shell commands are blocked when
they write to those paths, name a .env file, force-push, push to main, skip the git hooks,
reset hard, clean, tag, merge a pull request or delete folders.

Exit 2 blocks the call and tells Claude why. This guards against mistakes; it is not a
security boundary. What it cannot parse goes through, and pre-commit, CI and review hold the
same rules (docs/adr/0013-coding-agents.md). Standard library only.
"""

import io
import json
import os
import re
import shlex
import subprocess
import sys
from pathlib import Path
from typing import Any, Final

ROOT: Final = Path(__file__).resolve().parents[2]
FILE_TOOLS: Final = frozenset({"Edit", "MultiEdit", "NotebookEdit", "Write"})
SHELL_TOOLS: Final = frozenset({"Bash", "PowerShell"})
GUARDRAILS: Final = (".claude", ".git/hooks", ".github")
MAIN_BRANCHES: Final = frozenset({"main", "master"})
WRAPPERS: Final = frozenset({"command", "env", "exec", "nohup", "sudo", "time"})
CD_COMMANDS: Final = frozenset({"cd", "chdir", "pushd", "set-location", "sl"})
SHELLS: Final = frozenset({"bash", "cmd", "powershell", "pwsh", "sh", "zsh"})
SCRIPT_RUNNERS: Final = frozenset({"node", "perl", "py", "python", "python3", "ruby"})
MESSAGE_OPTIONS: Final = frozenset({"--body", "--message", "--title", "-b", "-m", "-t"})
UV_VALUE_OPTIONS: Final = frozenset(
    {"--directory", "--env-file", "--extra", "--group", "--project", "--python", "--with", "-p"}
)
COPY_COMMANDS: Final = frozenset(
    {"copy", "copy-item", "cp", "cpi", "install", "ln", "robocopy", "rsync", "xcopy"}
)
WRITE_COMMANDS: Final = frozenset(
    {
        "ac",
        "add-content",
        "chmod",
        "chown",
        "clc",
        "clear-content",
        "dd",
        "del",
        "erase",
        "md",
        "mi",
        "mkdir",
        "move",
        "move-item",
        "mv",
        "new-item",
        "ni",
        "out-file",
        "patch",
        "rd",
        "remove-item",
        "ren",
        "rename-item",
        "ri",
        "rm",
        "rmdir",
        "rni",
        "sc",
        "set-content",
        "tee",
        "tee-object",
        "touch",
        "truncate",
        "unlink",
    }
)
GIT_WRITES: Final = frozenset({"am", "apply", "checkout", "mv", "restore", "rm"})
FOLDER_DELETERS: Final = frozenset({"del", "erase", "remove-item", "ri", "rm"})
WRITE_MARKERS: Final = (
    ".write(",
    ".write_text(",
    ".write_bytes(",
    ".unlink(",
    ".rename(",
    ".mkdir(",
    ".touch(",
    "os.remove(",
    "os.replace(",
    "shutil.",
    "writealltext",
    "writealllines",
    "writeallbytes",
    "appendalltext",
    "::delete(",
    "::move(",
    "::copy(",
)
AFTER: Final = (
    "Do not work around this hook: say what you needed and why, and leave the change for a person."
)
SCHEMA_RULE: Final = "db/schema/ is the team's SQL and is read-only (AGENTS.md, golden rule 9). Ask for a change with a file in db/proposed/; new versions arrive through uv run poe sync-schema."
NO_PUSH_TO_MAIN: Final = "Nobody pushes to main: push a feature branch and open a pull request."
NO_HOOK_SKIPPING: Final = "Skipping the git hooks skips the checks they run."
NO_FOLDER_DELETES: Final = "Deleting folders is left to people."
NO_ENV_FILES: Final = "Agents never read or write .env files: they hold secrets."
MAX_DEPTH: Final = 3

_TOKEN: Final = re.compile(r"[^\s'\"`=(),<>|;&]+")
_SHORT_FLAGS: Final = re.compile(r"-[A-Za-z]+")
_ASSIGNMENT: Final = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=.*", re.DOTALL)
_OPERATOR: Final = re.compile(r"[;&|()<>]+")
_SEPARATOR: Final = re.compile(r"[;&|()]*[;&|][;&|()]*")
_MSYS_PATH: Final = re.compile(r"/([A-Za-z])(/.*)?")
_ADR_FILE: Final = re.compile(r"docs/adr/\d{4}-[^/]+\.md")
_FRONT_MATTER: Final = re.compile(r"\A---[ \t]*\r?\n(.*?)^---", re.DOTALL | re.MULTILINE)
_STATUS: Final = re.compile(r"^status:[ \t]*[\"']?([A-Za-z]+)", re.MULTILINE)
_FROZEN_LINE: Final = re.compile(
    r"^status:[ \t]*[\"']?(accepted|superseded)\b", re.IGNORECASE | re.MULTILINE
)
_OPEN_FOR_WRITE: Final = re.compile(r"open\([^)]*,\s*(?:mode\s*=\s*)?[\"'][^\"']*[wax+]")


def read_input() -> dict[str, Any]:
    try:
        data = json.loads(sys.stdin.buffer.read().decode("utf-8", errors="replace"))
    except ValueError:
        return {}
    return data if isinstance(data, dict) else {}


def is_env_file(name: str) -> bool:
    """.env, .env.<anything> and patterns such as .env*, but not .env.example."""
    lower = name.lower()
    if lower == ".env.example" or not lower.startswith(".env"):
        return False
    return len(lower) == 4 or lower[4] in ".*?["


def under(path: str, folder: str) -> bool:
    """True when the path is the folder or lies inside it."""
    return path == folder or path.startswith(f"{folder}/")


def native(text: str) -> str:
    """A Git Bash path such as /d/work/x as Windows reads it, D:/work/x; others unchanged."""
    drive = _MSYS_PATH.fullmatch(text) if os.name == "nt" else None
    return f"{drive.group(1)}:{drive.group(2) or '/'}" if drive else text


def repo_path(text: str, cwd: Path) -> str | None:
    """The path as POSIX text relative to the repository root; None when it lies outside."""
    cleaned = text.strip().strip("'\"")
    if not cleaned or "://" in cleaned or cleaned.startswith("-"):
        return None
    try:
        path = Path(native(cleaned)).expanduser()
        if not path.is_absolute():
            path = cwd / path
        relative = path.resolve().relative_to(ROOT).as_posix()
    except OSError, RuntimeError, ValueError:
        return None
    return "" if relative == "." else relative


def adr_status(path: Path) -> str:
    """The status in a decision record's front matter, lower-case; empty if none."""
    try:
        text = path.read_text(encoding="utf-8")
    except OSError, UnicodeDecodeError:
        return ""
    block = _FRONT_MATTER.match(text)
    status = _STATUS.search(block.group(1)) if block else None
    return status.group(1).lower() if status else ""


def protected_reason(path: str) -> str | None:
    """Why agents may not change this repository path; None when they may."""
    lower = path.lower()
    name = lower.rsplit("/", 1)[-1]
    if under(lower, "db/schema"):
        return SCHEMA_RULE
    if lower == ".pre-commit-config.yaml" or any(under(lower, top) for top in GUARDRAILS):
        return f"{path} is a guardrail: only people change it."
    if name in ("agents.md", "claude.md"):
        return f"{path} holds agent instructions, which only people change. Put the lines you propose in the pull request instead."
    generated = under(lower, "docs/generated") and name != "readme.md"
    if generated or lower == "contracts/openapi.json":
        return f"{path} is generated: run uv run poe docs instead of editing it."
    if is_env_file(name):
        return NO_ENV_FILES
    if _ADR_FILE.fullmatch(lower):
        status = adr_status(ROOT / path)
        if status in ("accepted", "superseded"):
            return f"{path} is marked {status.title()}, so it never changes. Supersede it with a new record: uv run poe new-adr."
    return None


# ---------------------------------------------------------------- Edit, Write


def new_texts(tool_input: dict[str, Any]) -> list[str]:
    """The text an edit would write: Write's content, Edit's new_string, MultiEdit's edits."""
    texts = [tool_input.get(key) for key in ("content", "new_string", "new_source")]
    edits = tool_input.get("edits")
    if isinstance(edits, list):
        texts += [edit.get("new_string") for edit in edits if isinstance(edit, dict)]
    return [text for text in texts if isinstance(text, str)]


def file_problem(tool_input: dict[str, Any], cwd: Path) -> str | None:
    raw = tool_input.get("file_path") or tool_input.get("notebook_path")
    if not isinstance(raw, str):
        return None
    path = repo_path(raw, cwd)
    if not path:
        return None
    reason = protected_reason(path)
    accepts = any(_FROZEN_LINE.search(text) for text in new_texts(tool_input))
    if reason is None and accepts and _ADR_FILE.fullmatch(path.lower()):
        return "Only people accept or supersede a decision record; agents draft them as Proposed."
    return reason


# ---------------------------------------------------------------- Bash, PowerShell


def lex(command: str) -> list[str]:
    """The words and operators of a command line: quotes removed, slashes made forward."""
    text = command
    for continuation in ("\\\r\n", "\\\n", "`\r\n", "`\n"):
        text = text.replace(continuation, " ")
    text = text.replace("\\", "/").replace("\r", " ").replace("\n", " ; ")
    lexer = shlex.shlex(text, posix=True, punctuation_chars=True)
    lexer.whitespace_split = True
    lexer.commenters = ""
    try:
        return list(lexer)
    except ValueError:
        return re.findall(r"[;&|()<>]+|[^\s;&|()<>]+", text)


def split_segments(words: list[str]) -> list[list[str]]:
    """The simple commands of a command line, split at ; && || | and &."""
    found: list[list[str]] = [[]]
    for word in words:
        if _SEPARATOR.fullmatch(word):
            found.append([])
        else:
            found[-1].append(word)
    return [segment for segment in found if segment]


def bracket_parts(words: list[str]) -> list[list[str]]:
    """The commands inside brackets, as in echo $(git push), each on its own; [] if none."""
    parts: list[list[str]] = [[]]
    for word in words:
        if _OPERATOR.fullmatch(word) and ("(" in word or ")" in word):
            parts.append([])
        else:
            parts[-1].append(word)
    return [part for part in parts if part] if len(parts) > 1 else []


def command_name(word: str) -> str:
    name = word.rsplit("/", 1)[-1].lower()
    for suffix in (".exe", ".cmd", ".bat"):
        name = name.removesuffix(suffix)
    return name


def unwrap(words: list[str], env: set[str]) -> list[str]:
    """The command inside wrappers such as `uv run --quiet`, `sudo` or `env NAME=value`."""
    rest = list(words)
    while rest:
        head = command_name(rest[0])
        if head in WRAPPERS:
            rest.pop(0)
            while rest and (rest[0].startswith("-") or _ASSIGNMENT.fullmatch(rest[0])):
                word = rest.pop(0)
                if not word.startswith("-"):
                    env.add(word.split("=", 1)[0].upper())
        elif head == "uv" and len(rest) > 1 and rest[1] == "run":
            del rest[:2]
            while rest and rest[0].startswith("-"):
                option = rest.pop(0)
                if option in UV_VALUE_OPTIONS and rest:
                    rest.pop(0)
        else:
            break
    return rest


def parse_segment(words: list[str]) -> tuple[set[str], list[str], list[str]]:
    """(variables set for the command, the command's words, the files it redirects into).

    Brackets and a lone $ are dropped, so $(git push) reads as git push.
    """
    env: set[str] = set()
    plain: list[str] = []
    targets: list[str] = []
    expect_target = False
    for word in words:
        if expect_target:
            targets.append(word)
            expect_target = False
        elif _OPERATOR.fullmatch(word):
            expect_target = ">" in word and not word.endswith("&")
        elif word != "$":
            plain.append(word)
    while plain and _ASSIGNMENT.fullmatch(plain[0]):
        env.add(plain.pop(0).split("=", 1)[0].upper())
    if len(plain) > 2 and plain[0].startswith("$") and plain[1] == "=":
        del plain[:2]
    return env, unwrap(plain, env), targets


def has_short_flag(words: list[str], letter: str) -> bool:
    """True when a short-option cluster such as -fu holds the letter."""
    return any(_SHORT_FLAGS.fullmatch(word) and letter in word[1:] for word in words)


def without_messages(words: list[str]) -> list[str]:
    """The words of a commit, tag or gh command, less the message text after -m and the like."""
    kept: list[str] = []
    skip = False
    for word in words:
        cluster = _SHORT_FLAGS.fullmatch(word) is not None and word[-1] in "mtb"
        if skip:
            skip = False
        elif cluster or word.split("=", 1)[0] in MESSAGE_OPTIONS:
            skip = "=" not in word
        else:
            kept.append(word)
    return kept


def env_mention(text: str) -> bool:
    """True when a word names .env or .env.<anything>, other than .env.example."""
    names = (token.rsplit("/", 1)[-1].rsplit(":", 1)[-1] for token in _TOKEN.findall(text))
    return any(is_env_file(name) for name in names)


def current_branch() -> str:
    try:
        done = subprocess.run(
            ["git", "branch", "--show-current"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False,
            timeout=10,
        )
    except OSError, subprocess.TimeoutExpired:
        return ""
    return done.stdout.strip().lower() if done.returncode == 0 else ""


def git_subcommand(args: list[str]) -> tuple[str, list[str]]:
    """('push', [its words]) from the words after `git`, past options such as -C <dir>."""
    index = 0
    while index < len(args) and args[index].startswith("-"):
        index += 2 if args[index] in ("-C", "-c") else 1
    if index >= len(args):
        return "", []
    return args[index].lower(), args[index + 1 :]


def push_problem(rest: list[str], flags: list[str], long_flags: set[str]) -> str | None:
    words = [word for word in rest if not word.startswith("-")]
    forced = any(flag.startswith("--force") for flag in long_flags) or has_short_flag(flags, "f")
    if forced or any(word.startswith("+") for word in words[1:]):
        return "Force pushes rewrite shared history."
    if long_flags & {"--all", "--mirror"}:
        return "That pushes every branch, main included."
    targets = [word.rsplit(":", 1)[-1].lower().removeprefix("refs/heads/") for word in words[1:]]
    if not targets or "head" in targets:
        targets.append(current_branch())
    if any(target in MAIN_BRANCHES for target in targets):
        return NO_PUSH_TO_MAIN
    return None


def git_problem(sub: str, rest: list[str], env: set[str], text: str) -> str | None:
    flags = [word for word in rest if word.startswith("-")]
    long_flags = {flag.lower().split("=", 1)[0] for flag in flags if flag.startswith("--")}
    skips_hooks = "--no-verify" in long_flags or "core.hookspath" in text
    if sub == "commit" and (has_short_flag(flags, "n") or "SKIP" in env):
        skips_hooks = True
    if skips_hooks:
        return NO_HOOK_SKIPPING
    if sub == "push":
        return push_problem(rest, flags, long_flags)
    if sub == "reset" and "--hard" in long_flags:
        return "git reset --hard throws away uncommitted work."
    if sub == "clean" and ("--force" in long_flags or has_short_flag(flags, "f")):
        return "git clean -f deletes untracked files for good."
    if sub == "rm" and has_short_flag(flags, "r") and "--cached" not in long_flags:
        return NO_FOLDER_DELETES
    listing = "--list" in long_flags or has_short_flag(flags, "l")
    if sub == "tag" and not listing and any(not word.startswith("-") for word in rest):
        return "Only people tag releases."
    return None


def deletes_folders(verb: str, args: list[str]) -> bool:
    if verb in ("rd", "rmdir"):
        return True
    if verb not in FOLDER_DELETERS:
        return False
    for arg in args:
        lower = arg.lower()
        if lower in ("--recursive", "/s"):
            return True
        if not lower.startswith("-") or lower.startswith("--"):
            continue
        name = lower[1:].split(":", 1)[0]
        recursive = "recurse".startswith(name) or (verb == "rm" and len(name) <= 4 and "r" in name)
        if name and recursive:
            return True
    return False


def edits_in_place(verb: str, args: list[str]) -> bool:
    """True for sed -i and perl -i, which rewrite the files they read."""
    if verb not in ("perl", "sed"):
        return False
    return has_short_flag(args, "i") or any(arg.startswith(("-i", "--in-place")) for arg in args)


def inner_command(verb: str, args: list[str]) -> str | None:
    """The command a shell is told to run, as in bash -c "..." or cmd /c ...; else None."""
    if verb not in SHELLS:
        return None
    for index, arg in enumerate(args):
        flag = arg.lower()
        short = _SHORT_FLAGS.fullmatch(flag) is not None and flag.endswith("c")
        if short or flag in ("/c", "/k", "-command"):
            return " ".join(args[index + 1 :])
    return None


def changed_paths(verb: str, args: list[str]) -> list[str]:
    """The words a write command may change: a copy changes only where it copies to."""
    if verb not in COPY_COMMANDS:
        return args
    positional = [arg for arg in args if not arg.startswith("-")]
    found = positional[1:2] if verb == "robocopy" else positional[-1:]
    for option, value in zip(args, [*args[1:], ""], strict=True):
        name = re.split(r"[=:]", option.lower(), maxsplit=1)[0]
        named = len(name) > 3 and "-destination".startswith(name)
        if named or name in ("-t", "--target-directory"):
            found += [option, value]
    return found


def path_problem(words: list[str], cwd: Path) -> str | None:
    """Why a command that writes may not touch one of these words, read as paths."""
    for word in words:
        for token in _TOKEN.findall(word):
            candidate = token.partition(":")[2] if token.startswith("-") else token
            path = repo_path(candidate, cwd)
            reason = protected_reason(path) if path else None
            if reason:
                return reason
    return None


def segment_problem(words: list[str], cwd: Path, depth: int) -> str | None:
    """Why one simple command must not run; None when it may."""
    env, plain, targets = parse_segment(words)
    verb = command_name(plain[0]) if plain else ""
    args = plain[1:]
    lower = " ".join(plain + targets).lower()
    inner = inner_command(verb, args)
    if inner is not None and depth < MAX_DEPTH:
        return shell_problem(inner, cwd, depth + 1) or path_problem(targets, cwd)
    sub, rest = git_subcommand(args) if verb == "git" else ("", args)
    message_only = verb == "gh" or (verb == "git" and sub in ("commit", "tag"))
    checked = without_messages(plain) if message_only else plain
    if env_mention(" ".join(checked + targets)):
        return NO_ENV_FILES
    if verb == "git":
        changed = rest if sub in GIT_WRITES else []
        return git_problem(sub, rest, env, lower) or path_problem(targets + changed, cwd)
    if verb == "gh" and [word.lower() for word in args[:2]] == ["pr", "merge"]:
        return "People merge pull requests; agents open them."
    if verb == "pre-commit" and "uninstall" in args:
        return NO_HOOK_SKIPPING
    script = verb in SCRIPT_RUNNERS or "::" in lower
    if deletes_folders(verb, args) or (script and "rmtree" in lower):
        return NO_FOLDER_DELETES
    marked = any(marker in lower for marker in WRITE_MARKERS)
    scripted = script and (marked or _OPEN_FOR_WRITE.search(lower) is not None)
    finds = verb == "find" and not {"-delete", "-exec", "-execdir"}.isdisjoint(args)
    writes = verb in WRITE_COMMANDS or verb in COPY_COMMANDS or edits_in_place(verb, args)
    if writes or scripted or finds:
        targets = targets + changed_paths(verb, args)
    return path_problem(targets, cwd)


def next_cwd(plain: list[str], cwd: Path) -> Path:
    """The working folder after cd, pushd or Set-Location; unchanged after anything else."""
    if len(plain) < 2 or command_name(plain[0]) not in CD_COMMANDS:
        return cwd
    try:
        target = Path(native(plain[-1])).expanduser()
    except RuntimeError:
        return cwd
    return target if target.is_absolute() else cwd / target


def shell_problem(command: str, cwd: Path, depth: int = 0) -> str | None:
    """Why a command line must not run; None when it may."""
    for words in split_segments(lex(command)):
        for part in [words, *bracket_parts(words)]:
            reason = segment_problem(part, cwd, depth)
            if reason:
                return reason
        cwd = next_cwd(parse_segment(words)[1], cwd)
    return None


# ---------------------------------------------------------------- main


def check(data: dict[str, Any]) -> str | None:
    """Why the tool call in the hook's input must not run; None when it may."""
    tool = data.get("tool_name")
    tool_input = data.get("tool_input")
    if not isinstance(tool_input, dict):
        return None
    cwd_text = data.get("cwd")
    cwd = Path(cwd_text) if isinstance(cwd_text, str) and cwd_text else ROOT
    if tool in FILE_TOOLS:
        return file_problem(tool_input, cwd)
    command = tool_input.get("command")
    if tool in SHELL_TOOLS and isinstance(command, str):
        return shell_problem(command, cwd)
    return None


def main() -> int:
    for stream in (sys.stdout, sys.stderr):
        if isinstance(stream, io.TextIOWrapper):
            stream.reconfigure(encoding="utf-8", errors="backslashreplace")
    try:
        reason = check(read_input())
    except Exception as exc:
        msg = f"protect_paths: could not check this call ({exc.__class__.__name__})"
        print(msg, file=sys.stderr)
        return 0
    if reason is None:
        return 0
    print(f"Blocked by .claude/hooks/protect_paths.py. {reason}\n{AFTER}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
