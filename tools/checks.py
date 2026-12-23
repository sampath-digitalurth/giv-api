"""Repository checks that no linter or test covers: `uv run poe checks`.

    uv run poe checks                      every check
    uv run poe checks --only links,adrs    some of them (comma-separated, or repeat --only)
    uv run poe checks --list               the checks, and what each one holds

spec-versions and changes compare this branch with its base: --base, else GIV_BASE_REF (CI
sets it), else origin/main, else main. Without git or a base they warn instead of failing.
Documents name a check as `poe checks: <name>`; the links check fails a name that is not here.
"""

import argparse
import re
import sys
import tomllib
import traceback
from collections import Counter
from collections.abc import Callable, Sequence
from dataclasses import dataclass, field
from functools import cache
from hashlib import sha256
from pathlib import Path
from typing import Any, Final
from urllib.parse import unquote

from tools.adrs import ADR_STATUSES, adr_ids, load_adrs
from tools.common import (
    ROOT,
    BranchChanges,
    ToolError,
    branch_changes,
    first_table,
    headings,
    outside_code,
    poe_tasks,
    read_text,
    rel,
    repo_files,
    sections,
    setup_output,
    shorten,
)
from tools.notes import is_iso_date, note_files, note_problems
from tools.specs import (
    CRITERION_ID,
    DESIGN_HEADINGS,
    FRONT_MATTER_KEYS,
    INDEX_FILE,
    QUESTION_ID,
    SPEC_HEADINGS,
    STATEMENT_ID,
    STATUSES,
    SUBFEATURE_ID,
    Index,
    Spec,
    load_index,
    load_specs,
    parse_item,
    specs_by_id,
    subfeature_of,
    version_key,
)
from tools.trace import api_routes, scan_tests

DEPENDENCIES_DOC: Final = ROOT / "docs" / "architecture" / "dependencies.md"
CONVENTIONS_DIR: Final = ROOT / "docs" / "conventions"
MODULES_DIR: Final = ROOT / "src" / "giv" / "modules"
SCHEMA_DIR: Final = ROOT / "db" / "schema"
AGENT_FILES: Final = ("AGENTS.md", "CLAUDE.md")
AGENT_FILE_MAX_LINES: Final = 200
PACKAGE_HEADER: Final = ["package", "why", "licence", "owner"]

_POE_TASK: Final = re.compile(r"\buv run poe ([A-Za-z0-9][A-Za-z0-9_-]*)")
_CHECK_MENTION: Final = re.compile(r"\bpoe checks: ([a-z][a-z0-9-]*)")
_CODE_SPAN: Final = re.compile(r"`([^`\n]+)`")
_PATH_TEXT: Final = re.compile(r"[\w./-]+")
_FILE_SUFFIXES: Final = (".md", ".py", ".toml", ".yaml", ".yml", ".json", ".sql", ".txt")
_PACKAGE_CELL: Final = re.compile(r"`([^`]+)`")
_REQUIREMENT_NAME: Final = re.compile(r"\s*([A-Za-z0-9][A-Za-z0-9._-]*)")
_INLINE_LINK: Final = re.compile(r"\[[^\]\n]*\]\(\s*<?([^)\s>]+)>?[^)]*\)")
_REFERENCE_LINK: Final = re.compile(r"^ {0,3}\[[^\]\n]+\]:\s*<?([^\s>]+)>?")
_URL_SCHEME: Final = re.compile(r"[A-Za-z][A-Za-z0-9+.-]*:")
_CHECK_CELL: Final = re.compile(r"poe checks: ([\w-]+)")
_POE_CELL: Final = re.compile(r"poe ([\w-]+)")


@dataclass(frozen=True, slots=True)
class Options:
    base: str | None
    """The git ref to compare the branch with; None to use the default."""


@dataclass(slots=True)
class Report:
    failures: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)

    def fail(self, message: str) -> None:
        self.failures.append(message)

    def warn(self, message: str) -> None:
        self.warnings.append(message)


type CheckRun = Callable[[Options, Report], None]


@cache
def _branch(base: str | None) -> BranchChanges | None:
    return branch_changes(base)


# ---------------------------------------------------------------- traceability


def check_traceability(options: Options, report: Report) -> None:
    """Test tags name spec items; active specs test every criterion; routes name sub-features."""
    specs = load_specs()
    items = {item.id: item for spec in specs for item in (*spec.statements, *spec.criteria)}
    scan = scan_tests()
    for problem in scan.problems:
        report.fail(problem)
    for tag in scan.tags:
        item = items.get(tag.req)
        where = f"{tag.file}:{tag.line}: {tag.req}"
        if item is None:
            report.fail(f"{where} is not a statement or criterion in any spec")
        elif item.withdrawn_in:
            msg = f"{where} was withdrawn in {item.withdrawn_in}: retag the test or remove it"
            report.fail(msg)
    tagged = {tag.req for tag in scan.tags}
    for spec in specs:
        if not spec.active:
            continue
        for criterion in spec.criteria:
            if criterion.needs_test and criterion.id not in tagged:
                msg = f"{rel(spec.spec_file)}:{criterion.line}: no test is tagged {criterion.id}"
                report.fail(msg)
    _check_routes(load_index(), set(specs_by_id()), report)


def _check_routes(index: Index, spec_ids: set[str], report: Report) -> None:
    for route in api_routes():
        if route.phi is None or not route.requirements:
            msg = f"{route.label}: add openapi_extra=meta(requirements=[...], phi=...)"
            report.fail(msg)
        for sub_id in route.requirements:
            if index.lookup(sub_id) is None:
                report.fail(f"{route.label}: {sub_id} is not in {rel(INDEX_FILE)}")
            elif sub_id not in spec_ids:
                msg = f"{route.label}: {sub_id} has no spec (uv run poe new-spec {sub_id})"
                report.fail(msg)


# ---------------------------------------------------------------- specs


def check_specs(options: Options, report: Report) -> None:
    """Spec folders follow docs/specs/README.md: front matter, headings, IDs and questions."""
    index = load_index()
    adrs = adr_ids()
    specs = load_specs()
    for spec_id, count in sorted(Counter(spec.id for spec in specs).items()):
        if count > 1:
            report.fail(f"docs/specs/: {count} folders claim {spec_id}; keep one")
    seen: dict[str, str] = {}
    for spec in specs:
        for problem in spec.problems:
            report.fail(problem)
        if spec.problems:
            continue
        _check_front_matter(spec, index, adrs, report)
        _check_spec_body(spec, seen, report)
        _check_questions(spec, report)
        _check_design(spec, report)


def _check_front_matter(spec: Spec, index: Index, adrs: set[str], report: Report) -> None:
    where = rel(spec.spec_file)
    missing = [key for key in FRONT_MATTER_KEYS if key not in spec.meta]
    if missing:
        report.fail(f"{where}: the front matter lacks {', '.join(missing)}")
    spec_id = spec.field("id")
    prefix = index.lookup(spec_id)
    if not SUBFEATURE_ID.fullmatch(spec_id):
        report.fail(f"{where}: id must be a sub-feature ID, such as HOME-06")
    elif not spec.folder.name.startswith(f"{spec_id}-"):
        report.fail(f"{where}: name the folder {spec_id}-<slug>")
    if prefix is None:
        report.fail(f"{where}: {spec_id or 'its id'} is not in {rel(INDEX_FILE)}")
    elif spec.field("source") != prefix.document:
        report.fail(f"{where}: source must be the document's name: {prefix.document}")
    version = spec.meta.get("source_version")
    if not isinstance(version, str):
        report.fail(f'{where}: write source_version in quotes, such as "1.1"')
    elif version_key(version) is None:
        report.fail(f"{where}: source_version {version!r} is not a version number")
    if spec.status not in STATUSES:
        report.fail(f"{where}: status must be one of {', '.join(STATUSES)}")
    for key in ("depends_on", "adrs"):
        if not isinstance(spec.meta.get(key, []), list):
            report.fail(f"{where}: {key} must be a list, such as [] or [{spec_id}]")
    for sub_id in spec.id_list("depends_on"):
        if index.lookup(sub_id) is None:
            msg = f"{where}: depends_on names {sub_id}, which the index does not list"
            report.fail(msg)
    for adr in spec.id_list("adrs"):
        if adr not in adrs:
            report.fail(f"{where}: adrs names {adr}, which docs/adr/ does not hold")


def _check_spec_body(spec: Spec, seen: dict[str, str], report: Report) -> None:
    where = rel(spec.spec_file)
    if [title for _, title in spec.headings] != list(SPEC_HEADINGS):
        msg = f"{where}: the ## headings must be, in this order: {'; '.join(SPEC_HEADINGS)}"
        report.fail(msg)
    for item in (*spec.statements, *spec.criteria):
        if subfeature_of(item.id) != spec.id:
            report.fail(f"{where}:{item.line}: {item.id} does not belong to {spec.id}")
        elif item.id in seen:
            report.fail(f"{where}:{item.line}: {item.id} is also at {seen[item.id]}")
        else:
            seen[item.id] = f"{where}:{item.line}"
    if spec.status == "Draft":
        return
    for number, line in outside_code(spec.text.splitlines()):
        if "TODO" in line:
            report.fail(f"{where}:{number}: a spec past Draft has no TODO left")
    expected = {"Requirements covered": STATEMENT_ID, "Acceptance criteria": CRITERION_ID}
    for title, pattern in expected.items():
        for bullet in spec.bullets.get(title, []):
            if parse_item(bullet, pattern) is None:
                msg = f"{where}:{bullet.line}: start each bullet under {title} with its ID"
                report.fail(msg)


def _check_questions(spec: Spec, report: Report) -> None:
    """Past Draft, each open question has its ID and the default we build to meanwhile."""
    if spec.status == "Draft":
        return
    where = rel(spec.spec_file)
    seen: set[str] = set()
    for bullet in spec.bullets.get("Open questions", []):
        if bullet.text.rstrip(".").strip().lower() == "none":
            continue
        head = bullet.text.split(" ", 1)[0].rstrip(":")
        match = QUESTION_ID.fullmatch(head)
        if match is None or match.group("sub") != spec.id:
            msg = f"{where}:{bullet.line}: start each open question with its ID, Q-{spec.id}-<n>"
            report.fail(msg)
        elif head in seen:
            report.fail(f"{where}:{bullet.line}: {head} is used twice")
        elif "Default" not in bullet.text:
            msg = f"{where}:{bullet.line}: {head} needs the default we build to: 'Default: ...'"
            report.fail(msg)
        seen.add(head)


def _check_design(spec: Spec, report: Report) -> None:
    if not spec.design_file.is_file():
        if spec.active:
            report.fail(f"{rel(spec.folder)}: a spec {spec.status} needs design.md")
        return
    found = [title for _, title in headings(read_text(spec.design_file), level=2)]
    if found != list(DESIGN_HEADINGS):
        msg = f"{rel(spec.design_file)}: the ## headings must be, in this order: {'; '.join(DESIGN_HEADINGS)}"
        report.fail(msg)


def check_spec_versions(options: Options, report: Report) -> None:
    """Each spec follows the document version in the index, or its module's code stays put."""
    index = load_index()
    branch = _branch(options.base)
    for spec in load_specs():
        prefix = index.lookup(spec.id)
        version = spec.meta.get("source_version")
        if prefix is None or not isinstance(version, str) or version == prefix.version:
            continue
        mine, current = version_key(version), version_key(prefix.version)
        if mine is None or current is None:
            continue
        where = rel(spec.spec_file)
        if mine > current:
            msg = f"{where}: source_version {version} is ahead of the index ({prefix.version}); update the index first"
            report.fail(msg)
            continue
        module = f"src/giv/modules/{prefix.module}/"
        stale = f"{where}: written from version {version}; the document is at {prefix.version}"
        if branch is None:
            msg = f"{stale}. Sync it (docs/agents/sync-spec.md); no git base to compare with"
            report.warn(msg)
        elif branch.under(module):
            msg = f"{stale}, and this branch changes {module}: sync the spec first (docs/agents/sync-spec.md)"
            report.fail(msg)
        else:
            msg = f"{stale}. Sync it before changing {module} (docs/agents/sync-spec.md)"
            report.warn(msg)


def check_spec_tasks(options: Options, report: Report) -> None:
    """Specs In progress or Done have tasks.md, and a Done spec has no open task."""
    for spec in load_specs():
        if not spec.active:
            continue
        if not spec.tasks_file.is_file():
            report.fail(f"{rel(spec.folder)}: a spec {spec.status} needs tasks.md")
            continue
        if spec.status == "Done":
            for number, text in spec.open_tasks():
                msg = f"{rel(spec.tasks_file)}:{number}: open task in a Done spec: {shorten(text)}"
                report.fail(msg)


# ---------------------------------------------------------------- dependencies


def _package(text: str) -> str:
    """'uvicorn[standard]>=0.34' -> 'uvicorn'. Names compare as PEP 503 normalises them."""
    match = _REQUIREMENT_NAME.match(text)
    name = match.group(1) if match else text
    return re.sub(r"[-_.]+", "-", name).lower()


def _declared_packages() -> dict[str, set[str]]:
    """Section of dependencies.md -> the packages pyproject.toml declares for it."""
    data = tomllib.loads(read_text(ROOT / "pyproject.toml"))
    runtime = data.get("project", {}).get("dependencies", [])
    groups = data.get("dependency-groups", {})
    development = [item for group in groups.values() for item in group if isinstance(item, str)]
    return {
        "Runtime": {_package(item) for item in runtime if isinstance(item, str)},
        "Development": {_package(item) for item in development},
    }


def _package_rows(where: str, lines: list[tuple[int, str]], report: Report) -> dict[str, int]:
    """Package -> line, from the first table among these lines."""
    rows = first_table(lines)
    header = [cell.lower() for cell in rows[0][1][:4]] if rows else []
    if header != PACKAGE_HEADER:
        msg = f"{where}: each section needs a | Package | Why | Licence | Owner | table"
        report.fail(msg)
        return {}
    found: dict[str, int] = {}
    for number, cells in rows[1:]:
        match = _PACKAGE_CELL.fullmatch(cells[0])
        if match is None:
            report.fail(f"{where}:{number}: put the package name in backticks")
            continue
        if len(cells) < len(PACKAGE_HEADER) or not all(cells[: len(PACKAGE_HEADER)]):
            report.fail(f"{where}:{number}: fill in Package, Why, Licence and Owner")
        found[_package(match.group(1))] = number
    return found


def check_dependencies(options: Options, report: Report) -> None:
    """Every library in pyproject.toml has a row in docs/architecture/dependencies.md."""
    where = rel(DEPENDENCIES_DOC)
    declared = _declared_packages()
    listed: dict[str, dict[str, int]] = {}
    for section in sections(read_text(DEPENDENCIES_DOC), level=2):
        if section.title in declared:
            listed[section.title] = _package_rows(where, section.lines, report)
    for title, wanted in declared.items():
        rows = listed.get(title)
        if rows is None:
            report.fail(f"{where}: needs a '## {title}' section with a table of packages")
            continue
        for name in sorted(wanted - rows.keys()):
            elsewhere = [other for other, names in listed.items() if name in names]
            if elsewhere:
                msg = f"{where}: {name} is under {elsewhere[0]}; pyproject.toml has it in {title}"
            else:
                msg = f"{where}: no row for {name} ({title}): say why we need it, its licence and owner"
            report.fail(msg)
        for name, number in sorted(rows.items()):
            if not any(name in names for names in declared.values()):
                msg = f"{where}:{number}: {name} is not in pyproject.toml any more; remove its row"
                report.fail(msg)


# ---------------------------------------------------------------- changes


def check_changes(options: Options, report: Report) -> None:
    """Notes in changes/ are well formed, and a branch that changes src/ adds one."""
    for path in note_files():
        for problem in note_problems(path):
            report.fail(problem)
    branch = _branch(options.base)
    if branch is None:
        report.warn("no git base to compare with, so the need for a note was not checked")
        return
    if not branch.under("src/"):
        return
    notes = [
        path
        for path in branch.under("changes/")
        if path != "changes/README.md" and branch.statuses[path] != "D"
    ]
    if not notes:
        msg = f"this branch changes src/ (against {branch.base}) but adds no note in changes/; see changes/README.md"
        report.fail(msg)


# ---------------------------------------------------------------- agents-md


def _path_like(token: str) -> bool:
    """A backticked token that names a file or folder, such as docs/specs/ or pyproject.toml."""
    if token.startswith("/") or not _PATH_TEXT.fullmatch(token):
        return False
    return "/" in token or Path(token).suffix in _FILE_SUFFIXES


def _exists(folder: Path, token: str) -> bool:
    """Relative to the file's own folder first, then to the repository root."""
    return (folder / token).exists() or (ROOT / token).exists()


def check_agents_md(options: Options, report: Report) -> None:
    """AGENTS.md and CLAUDE.md files stay short and name only tasks and paths that exist."""
    tasks = poe_tasks()
    for path in repo_files(".md"):
        if path.name not in AGENT_FILES:
            continue
        where = rel(path)
        lines = read_text(path).splitlines()
        if len(lines) > AGENT_FILE_MAX_LINES:
            report.fail(f"{where}: {len(lines)} lines; keep it to {AGENT_FILE_MAX_LINES}")
        if path.name == "CLAUDE.md" and "@AGENTS.md" not in [line.strip() for line in lines]:
            report.fail(f"{where}: needs the line @AGENTS.md")
        for number, line in enumerate(lines, start=1):
            for task in _POE_TASK.findall(line):
                if task not in tasks:
                    report.fail(f"{where}:{number}: {task} is not a task in pyproject.toml")
            for token in _CODE_SPAN.findall(line):
                if _path_like(token) and not _exists(path.parent, token):
                    report.fail(f"{where}:{number}: {token} does not exist")
    modules = sorted(MODULES_DIR.iterdir()) if MODULES_DIR.is_dir() else []
    for module in modules:
        if not (module / "__init__.py").is_file():
            continue
        for name in AGENT_FILES:
            if not (module / name).is_file():
                report.fail(f"{rel(module)}: every module has its own {name}")


# ---------------------------------------------------------------- conventions


def _reference_problem(text: str, tasks: frozenset[str]) -> str | None:
    """Why a Check cell names something that does not exist, or None."""
    if match := _CHECK_CELL.fullmatch(text):
        return None if match.group(1) in CHECKS else f"{text}: no such check"
    if match := _POE_CELL.fullmatch(text):
        return None if match.group(1) in tasks else f"{text}: no such poe task"
    if text.startswith("tests/"):
        test_file = text.split("::")[0]
        return None if (ROOT / test_file).is_file() else f"{test_file} does not exist"
    return None


def check_conventions(options: Options, report: Report) -> None:
    """Each docs/conventions/ page has a Rules table; each rule names a check that exists."""
    tasks = poe_tasks()
    for path in sorted(CONVENTIONS_DIR.glob("*.md")):
        if path.name == "README.md":
            continue
        where = rel(path)
        rules = [section for section in sections(read_text(path)) if section.title == "Rules"]
        rows = first_table(rules[0].lines) if rules else []
        header = [cell.lower() for cell in rows[0][1][:2]] if rows else []
        if header != ["rule", "check"]:
            report.fail(f"{where}: needs a '## Rules' section with a | Rule | Check | table")
            continue
        for number, cells in rows[1:]:
            rule, check = [*cells, "", ""][:2]
            if not rule or not check.strip("` "):
                report.fail(f"{where}:{number}: every rule names its check, or `Review item`")
                continue
            for token in _CODE_SPAN.findall(check) or [check]:
                problem = _reference_problem(token.strip(), tasks)
                if problem:
                    report.fail(f"{where}:{number}: {problem}")


# ---------------------------------------------------------------- schema-checksums


def _recorded_sums(manifest: dict[str, Any], where: str, report: Report) -> dict[str, str]:
    entries = manifest.get("files", [])
    sums: dict[str, str] = {}
    for entry in entries if isinstance(entries, list) else []:
        name = entry.get("name") if isinstance(entry, dict) else None
        digest = entry.get("sha256") if isinstance(entry, dict) else None
        if isinstance(name, str) and isinstance(digest, str):
            sums[name] = digest
        else:
            report.fail(f"{where}: every [[files]] entry needs a name and a sha256")
    return sums


def _names(manifest: dict[str, Any], key: str) -> list[str]:
    value = manifest.get(key, [])
    return [str(item) for item in value] if isinstance(value, list) else []


def check_schema_checksums(options: Options, report: Report) -> None:
    """db/schema/ holds the team's files byte for byte, as manifest.toml records them."""
    manifest_path = SCHEMA_DIR / "manifest.toml"
    where = rel(manifest_path)
    try:
        manifest = tomllib.loads(read_text(manifest_path))
    except (OSError, tomllib.TOMLDecodeError) as exc:
        report.fail(f"{where}: cannot read it ({exc.__class__.__name__})")
        return
    sums = _recorded_sums(manifest, where, report)
    for name, recorded in sorted(sums.items()):
        path = SCHEMA_DIR / name
        if not path.is_file():
            report.fail(f"{where}: lists {name}, which db/schema/ does not hold")
        elif sha256(path.read_bytes()).hexdigest() != recorded:
            msg = f"db/schema/{name}: differs from its sum in manifest.toml. Never edit db/schema/; take new files with uv run poe sync-schema"
            report.fail(msg)
    for path in sorted(SCHEMA_DIR.glob("*.sql")):
        if path.name not in sums:
            msg = f"db/schema/{path.name}: not in manifest.toml; add files only with uv run poe sync-schema"
            report.fail(msg)
    run = _names(manifest, "run")
    pending = _names(manifest, "pending")
    for name in run:
        if name not in sums and name not in pending:
            report.fail(f"{where}: run names {name}, which is neither a file nor pending")
    for name in pending:
        if name not in run:
            report.fail(f"{where}: pending names {name}, which run does not")
        if (SCHEMA_DIR / name).exists():
            msg = f"{where}: {name} has arrived; take it off pending with uv run poe sync-schema"
            report.fail(msg)
    for name in _names(manifest, "run_as_superuser"):
        if name not in run:
            report.fail(f"{where}: run_as_superuser names {name}, which run does not")


# ---------------------------------------------------------------- links


def _link_targets(lines: list[str]) -> list[tuple[int, str]]:
    """(line, target) of each relative link outside code."""
    found: list[tuple[int, str]] = []
    for number, line in outside_code(lines):
        text = re.sub(r"`[^`]*`", "", line)
        for target in [*_INLINE_LINK.findall(text), *_REFERENCE_LINK.findall(text)]:
            if not target.startswith("#") and not _URL_SCHEME.match(target):
                found.append((number, target))
    return found


def _resolves(source: Path, target: str) -> bool:
    path_text = unquote(target.split("#", 1)[0].split("?", 1)[0])
    if not path_text:
        return True
    if path_text.startswith("/"):
        return (ROOT / path_text.lstrip("/")).exists()
    return (source.parent / path_text).exists()


def check_links(options: Options, report: Report) -> None:
    """Relative links resolve, and every `uv run poe <task>` and `poe checks: <name>` exists."""
    tasks = poe_tasks()
    for path in repo_files(".md", ".py", ".tmpl", ".yml", ".yaml", ".toml"):
        where = rel(path)
        lines = read_text(path).splitlines()
        for number, line in enumerate(lines, start=1):
            for task in _POE_TASK.findall(line):
                if task not in tasks:
                    report.fail(f"{where}:{number}: {task} is not a task in pyproject.toml")
            for name in _CHECK_MENTION.findall(line):
                if name not in CHECKS:
                    report.fail(f"{where}:{number}: {name} is not one of the checks")
        if path.suffix == ".md":
            for number, target in _link_targets(lines):
                if not _resolves(path, target):
                    report.fail(f"{where}:{number}: the link to {target} leads nowhere")


# ---------------------------------------------------------------- adrs


def check_adrs(options: Options, report: Report) -> None:
    """Decision records: numbered names, front matter, a known status and a matching heading."""
    records = load_adrs()
    known = adr_ids()
    used = Counter(adr.number for adr in records if adr.number)
    for adr in records:
        where = rel(adr.path)
        for problem in adr.problems:
            report.fail(problem)
        if adr.problems:
            continue
        if used[adr.number] > 1:
            report.fail(f"{where}: {used[adr.number]} records use the number {adr.number}")
        if adr.field("id") != adr.id:
            report.fail(f"{where}: id must be {adr.id}, as the file name says")
        if not adr.title:
            report.fail(f"{where}: needs a title")
        elif adr.title_line != f"{adr.id}: {adr.title}":
            report.fail(f"{where}: the first heading must be '# {adr.id}: {adr.title}'")
        if adr.status not in ADR_STATUSES:
            report.fail(f"{where}: status must be one of {', '.join(ADR_STATUSES)}")
        if not is_iso_date(adr.field("date")):
            report.fail(f"{where}: date must be YYYY-MM-DD")
        if adr.status == "Superseded" and adr.field("superseded_by") not in known:
            msg = f"{where}: a Superseded record names its successor: superseded_by: ADR-NNNN"
            report.fail(msg)


# ---------------------------------------------------------------- running

CHECKS: Final[dict[str, CheckRun]] = {
    "traceability": check_traceability,
    "specs": check_specs,
    "spec-versions": check_spec_versions,
    "spec-tasks": check_spec_tasks,
    "dependencies": check_dependencies,
    "changes": check_changes,
    "agents-md": check_agents_md,
    "conventions": check_conventions,
    "schema-checksums": check_schema_checksums,
    "links": check_links,
    "adrs": check_adrs,
}


def _about(run: CheckRun) -> str:
    """The first line of the check's docstring."""
    doc = run.__doc__ or ""
    return doc.strip().splitlines()[0] if doc.strip() else ""


def _run(run: CheckRun, options: Options) -> Report:
    report = Report()
    try:
        run(options, report)
    except ToolError as exc:
        report.fail(str(exc))
    except Exception as exc:
        traceback.print_exc()
        report.fail(f"the check crashed: {exc.__class__.__name__}: {exc}")
    return report


def _split_names(values: Sequence[str]) -> list[str]:
    return [name.strip() for value in values for name in value.split(",") if name.strip()]


def main(argv: Sequence[str] | None = None) -> int:
    setup_output()
    parser = argparse.ArgumentParser(
        prog="uv run poe checks",
        description="Repository checks that no linter or test covers.",
    )
    parser.add_argument(
        "--only",
        action="append",
        default=[],
        metavar="NAMES",
        help="run only these checks: comma-separated, or repeat --only",
    )
    parser.add_argument("--list", action="store_true", help="list the checks and stop")
    parser.add_argument(
        "--base",
        help="git ref to compare the branch with (default: GIV_BASE_REF, origin/main, main)",
    )
    args = parser.parse_args(argv)
    if args.list:
        for name, run in CHECKS.items():
            print(f"{name:<17} {_about(run)}")
        return 0
    chosen = _split_names(args.only) or list(CHECKS)
    unknown = [name for name in chosen if name not in CHECKS]
    if unknown:
        parser.error(f"no check named {', '.join(unknown)}; known: {', '.join(CHECKS)}")
    options = Options(base=args.base)
    failed: list[str] = []
    for name in chosen:
        report = _run(CHECKS[name], options)
        status = "FAIL" if report.failures else "warn" if report.warnings else "ok"
        print(f"{status:<5} {name}")
        for message in report.failures:
            print(f"      {message}")
        for message in report.warnings:
            print(f"      warning: {message}")
        if report.failures:
            failed.append(name)
    if failed:
        print(f"\n{len(failed)} of {len(chosen)} checks failed: {', '.join(failed)}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
