"""Copy the agreed shapes: `uv run poe new-module`, `new-endpoint`, `new-job`, `new-spec`
and `new-adr`.

    uv run poe new-module circles --prefix CIR
    uv run poe new-endpoint circles create_invitation --method POST --path "/circles/{circle_id}/invitations" --req CIR-04
    uv run poe new-job expire_invitations --schedule "*/15 * * * *" --purpose invitation_mark_expired
    uv run poe new-spec CIR-04 --title "Invite a caregiver by email"
    uv run poe new-adr "Keep transactions short"

The shapes are in tools/templates/. A scaffold checks everything before it writes anything,
adds to existing files without replacing them, and puts the Python files it touches
through ruff.
"""

import argparse
import ast
import json
import keyword
import re
import subprocess
import sys
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path
from string import Template
from typing import Final

from tools.adrs import ADR_DIR, load_adrs
from tools.common import (
    ROOT,
    ToolError,
    ascii_fold,
    md_cell,
    read_text,
    rel,
    setup_output,
    shorten,
    slugify,
    today,
    write_text,
    yaml_text,
)
from tools.specs import (
    INDEX_FILE,
    SPECS_DIR,
    SUBFEATURE_ID,
    Prefix,
    Spec,
    load_index,
    load_specs,
    specs_by_id,
)
from tools.trace import scan_tests

TEMPLATES: Final = ROOT / "tools" / "templates"
MODULES_DIR: Final = ROOT / "src" / "giv" / "modules"
ROUTERS_FILE: Final = ROOT / "src" / "giv" / "api" / "routers.py"
JOBS_DIR: Final = ROOT / "src" / "giv" / "worker" / "jobs"
REGISTRY_FILE: Final = JOBS_DIR / "registry.py"
JOBS_RUNBOOK: Final = ROOT / "docs" / "runbooks" / "jobs.md"
TESTS_DIR: Final = ROOT / "tests"
SPECS_README: Final = SPECS_DIR / "README.md"
ADR_TEMPLATE: Final = ADR_DIR / "template.md"

SNAKE_NAME: Final = re.compile(r"[a-z][a-z0-9]*(?:_[a-z0-9]+)*")
PATH_SEGMENT: Final = re.compile(r"[a-z0-9]+(?:[-_][a-z0-9]+)*|\{[a-z][a-z0-9_]*_id\}")
PATH_PARAM: Final = re.compile(r"\{([a-z][a-z0-9_]*)\}")
CRON_FIELD: Final = re.compile(r"[0-9A-Za-z*/,-]+")
METHODS: Final = ("GET", "POST", "PUT", "PATCH", "DELETE")
EDIT_METHODS: Final = frozenset({"PUT", "PATCH", "DELETE"})
BODY_METHODS: Final = frozenset({"POST", "PUT", "PATCH"})
SUCCESS_STATUSES: Final = (200, 201, 202, 204)
AUTH_TYPES: Final = {
    "user": "CurrentUser",
    "optional": "OptionalUser",
    "claims": "VerifiedClaims",
}
"""--auth -> the giv.core.auth dependency the route asks for."""
API_TESTS_DOC: Final = "API tests: calls through the app, one folder per module."
WORKER_TESTS_DOC: Final = "Tests of the outbox relay and the scheduled jobs."

type Changes = dict[Path, str]
"""File -> its whole new text. Nothing is written until every change is ready."""


# ---------------------------------------------------------------- helpers


def warn(message: str) -> None:
    print(f"warning: {message}", file=sys.stderr)


def render(template: str, /, **values: str) -> str:
    """tools/templates/<template> with its ${...} placeholders filled."""
    path = TEMPLATES / template
    try:
        text = read_text(path)
    except OSError as exc:
        msg = f"{rel(path)}: cannot read the template ({exc.__class__.__name__})"
        raise ToolError(msg) from exc
    try:
        return Template(text).substitute(values)
    except (KeyError, ValueError) as exc:
        msg = f"{rel(path)}: a placeholder is unknown or malformed ({exc})"
        raise ToolError(msg) from exc


def doc_text(text: str, limit: int = 90) -> str:
    """Text safe inside a one-line docstring or string: ASCII, no backslash or double quote."""
    flat = shorten(ascii_fold(text), limit).replace("\\", "/").replace('"', "'")
    return flat or "TODO"


def check_name(name: str, what: str) -> None:
    if not SNAKE_NAME.fullmatch(name) or keyword.iskeyword(name):
        msg = f"{what} name {name!r} must be snake_case, such as create_invitation"
        raise ToolError(msg)


def parse_python(path: Path, text: str) -> ast.Module:
    try:
        return ast.parse(text, filename=rel(path))
    except SyntaxError as exc:
        msg = f"{rel(path)}:{exc.lineno or 0}: the code does not parse ({exc.msg}); fix it first"
        raise ToolError(msg) from exc


def top_level_names(path: Path) -> set[str]:
    """Functions, classes and assigned names at the top level of a file; empty if missing."""
    if not path.is_file():
        return set()
    names: set[str] = set()
    for node in parse_python(path, read_text(path)).body:
        if isinstance(node, ast.FunctionDef | ast.AsyncFunctionDef | ast.ClassDef):
            names.add(node.name)
        elif isinstance(node, ast.Assign):
            names.update(target.id for target in node.targets if isinstance(target, ast.Name))
        elif isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name):
            names.add(node.target.id)
    return names


def _is_docstring(node: ast.stmt) -> bool:
    return (
        isinstance(node, ast.Expr)
        and isinstance(node.value, ast.Constant)
        and isinstance(node.value.value, str)
    )


def add_imports(path: Path, text: str, wanted: Sequence[tuple[str, str]]) -> str:
    """The text with `from <module> import <name>` for each pair it does not import yet.

    The lines go after the last top-level import; ruff then sorts them into place.
    """
    have: set[tuple[str, str]] = set()
    after = 0
    imports_seen = False
    for node in parse_python(path, text).body:
        if isinstance(node, ast.ImportFrom) and node.module and not node.level:
            have.update((node.module, alias.asname or alias.name) for alias in node.names)
            after, imports_seen = node.end_lineno or node.lineno, True
        elif isinstance(node, ast.Import):
            after, imports_seen = node.end_lineno or node.lineno, True
        elif not imports_seen and _is_docstring(node):
            after = node.end_lineno or node.lineno
    missing: dict[str, list[str]] = {}
    for module, name in wanted:
        names = missing.setdefault(module, [])
        if (module, name) not in have and name not in names:
            names.append(name)
    block = [
        f"from {module} import {', '.join(sorted(names))}"
        for module, names in missing.items()
        if names
    ]
    if not block:
        return text
    lines = text.split("\n")
    if after == 0:
        lines[0:0] = [*block, ""]
    elif imports_seen:
        lines[after:after] = block
    else:
        lines[after:after] = ["", *block]
    return "\n".join(lines)


def append_block(text: str, block: str) -> str:
    """The text with the block after it, two blank lines apart, as ruff spaces top-level code."""
    return text.rstrip("\n") + "\n\n\n" + block.strip("\n") + "\n"


def insert_after_marker(path: Path, text: str, marker: str, line: str) -> str:
    """The text with the line after the marker comment, indented as the marker is."""
    lines = text.split("\n")
    for number, current in enumerate(lines):
        if current.strip() == marker:
            indent = current[: len(current) - len(current.lstrip())]
            lines.insert(number + 1, indent + line)
            return "\n".join(lines)
    msg = f"{rel(path)} has lost its '{marker}' line. Put it back, or add by hand: {line}"
    raise ToolError(msg)


def apply(changes: Changes) -> list[Path]:
    """Write the changes once every Python file among them parses. Returns the Python files."""
    for path, text in changes.items():
        if path.suffix == ".py":
            try:
                ast.parse(text, filename=rel(path))
            except SyntaxError as exc:
                msg = f"{rel(path)}: the scaffold made code that does not parse ({exc.msg}); nothing was written"
                raise ToolError(msg) from exc
    for path, text in changes.items():
        existed = path.exists()
        write_text(path, text)
        print(f"  {'updated' if existed else 'created'}: {rel(path)}")
    return [path for path in changes if path.suffix == ".py"]


def tidy(paths: Sequence[Path]) -> None:
    """Sort the imports and format the files, as `ruff check --fix` and `uv run poe fmt` do."""
    if not paths:
        return
    names = [rel(path) for path in paths]
    for args in (("check", "--fix", "--quiet"), ("format", "--quiet")):
        try:
            done = subprocess.run(
                [sys.executable, "-m", "ruff", *args, *names],
                cwd=ROOT,
                check=False,
            )
        except OSError:
            failed = True
        else:
            failed = done.returncode != 0
        if failed:
            warn(f"ruff {args[0]} did not finish cleanly; run uv run poe fmt and uv run poe lint")


# ---------------------------------------------------------------- module


def module_prefix(name: str, prefix_name: str | None) -> Prefix:
    """The index entry that names this module."""
    index = load_index()
    if prefix_name is not None:
        prefix = index.prefixes.get(prefix_name)
        if prefix is None:
            msg = f"--prefix {prefix_name} is not in {rel(INDEX_FILE)}; add it there first"
            raise ToolError(msg)
        if prefix.module != name:
            msg = f"{rel(INDEX_FILE)} gives {prefix_name} to the module {prefix.module}, not {name}"
            raise ToolError(msg)
        return prefix
    owned = [prefix for prefix in index.prefixes.values() if prefix.module == name]
    if len(owned) != 1:
        msg = f"say which prefix of {rel(INDEX_FILE)} is the {name} module's: --prefix <PREFIX> (its entry needs module: {name})"
        raise ToolError(msg)
    return owned[0]


def scaffold_module(name: str, prefix_name: str | None) -> Changes:
    check_name(name, "module")
    folder = MODULES_DIR / name
    if folder.exists():
        msg = f"{rel(folder)} already exists"
        raise ToolError(msg)
    prefix = module_prefix(name, prefix_name)
    subfeatures = sorted(prefix.subfeatures.items())
    if not subfeatures:
        msg = f"{rel(INDEX_FILE)} lists no sub-features for {prefix.name}"
        raise ToolError(msg)
    values = {
        "module": name,
        "titles": doc_text(", ".join(title for _, title in subfeatures), limit=400),
        "ids": ", ".join(sub_id for sub_id, _ in subfeatures),
        "first_id": subfeatures[0][0],
        "subfeature_rows": "\n".join(
            f"| {sub_id} {md_cell(title)} | TODO |" for sub_id, title in subfeatures
        ),
    }
    files = ("__init__.py", "errors.py", "public.py", "AGENTS.md", "CLAUDE.md")
    return {folder / file: render(f"module/{file}.tmpl", **values) for file in files}


# ---------------------------------------------------------------- endpoint


@dataclass(frozen=True, slots=True)
class Endpoint:
    module: str
    name: str
    method: str
    path: str
    """Under /v1, such as /circles/{circle_id}/invitations."""
    requirements: tuple[str, ...]
    phi: bool
    auth: str
    status: int

    @property
    def path_ids(self) -> list[str]:
        return PATH_PARAM.findall(self.path)

    @property
    def edit(self) -> bool:
        return self.method in EDIT_METHODS

    @property
    def stem(self) -> str:
        """create_invitation -> CreateInvitation."""
        return "".join(part.capitalize() for part in self.name.split("_"))

    @property
    def request_class(self) -> str | None:
        return f"{self.stem}Request" if self.method in BODY_METHODS else None

    @property
    def response_class(self) -> str | None:
        return None if self.status == 204 else f"{self.stem}Response"

    @property
    def error_statuses(self) -> list[int]:
        """401 for a bad token; 403 for no account yet; 404 for a row out of reach; If-Match."""
        statuses = {401}
        if self.auth == "user":
            statuses.add(403)
        if self.path_ids:
            statuses.add(404)
        if self.edit:
            statuses.update({412, 428})
        return sorted(statuses)

    @property
    def id_list(self) -> str:
        return ", ".join(self.requirements)


def check_path(path: str) -> None:
    if path == "/v1" or path.startswith("/v1/"):
        msg = f"--path {path}: leave out /v1; every router is mounted under it"
        raise ToolError(msg)
    if not path.startswith("/") or path.endswith("/"):
        msg = f"--path {path}: start with / and end without one, such as /circles/{{circle_id}}"
        raise ToolError(msg)
    for segment in path[1:].split("/"):
        if not PATH_SEGMENT.fullmatch(segment):
            msg = f"--path {path}: {segment!r} is neither a lower-case noun nor an id such as {{circle_id}}; paths carry no names, emails or tokens"
            raise ToolError(msg)
    params = PATH_PARAM.findall(path)
    if len(params) != len(set(params)):
        msg = f"--path {path}: each path parameter appears once"
        raise ToolError(msg)


def check_requirements(ids: Sequence[str], module: str) -> dict[str, Spec]:
    """Sub-feature ID -> its spec, for each --req of a call."""
    index = load_index()
    specs = specs_by_id()
    found: dict[str, Spec] = {}
    for sub_id in ids:
        if not SUBFEATURE_ID.fullmatch(sub_id):
            msg = f"--req {sub_id}: give a sub-feature ID, such as CIR-04"
            raise ToolError(msg)
        prefix = index.lookup(sub_id)
        if prefix is None:
            msg = f"--req {sub_id} is not in {rel(INDEX_FILE)}"
            raise ToolError(msg)
        spec = specs.get(sub_id)
        if spec is None:
            msg = f"--req {sub_id} has no spec yet. Start it: uv run poe new-spec {sub_id}"
            raise ToolError(msg)
        if prefix.module != module:
            warn(f"{sub_id} belongs to the {prefix.module} module, not {module}")
        if spec.status == "Draft":
            warn(f"{sub_id} is Draft: the test stubs follow the criteria it has today")
        found[sub_id] = spec
    return found


def route_code(endpoint: Endpoint) -> str:
    options: list[str] = []
    if endpoint.status != 200:
        options.append(f"    status_code={endpoint.status},")
    if endpoint.response_class:
        options.append(f"    response_model={endpoint.response_class},")
    statuses = ", ".join(str(status) for status in endpoint.error_statuses)
    options.append(f"    responses=problem_responses({statuses}),")
    ids = ", ".join(json.dumps(sub_id) for sub_id in endpoint.requirements)
    extra = f"requirements=[{ids}], phi={endpoint.phi}"
    if endpoint.auth == "optional":
        extra += ", optional_auth=True"
    parameters = ["    db: Db,"]
    arguments = ["        db,"]
    if endpoint.auth == "claims":
        parameters.append("    claims: VerifiedClaims,")
        arguments.append("        claims=claims,")
    elif endpoint.auth == "optional":
        parameters.append("    user: OptionalUser,")
        arguments.append("        user_id=user.user_id if user else None,")
    else:
        parameters.append("    user: CurrentUser,")
        arguments.append("        user_id=user.user_id,")
    for name in endpoint.path_ids:
        parameters.append(f"    {name}: UUID,")
        arguments.append(f"        {name}={name},")
    if endpoint.request_class:
        parameters.append(f"    body: {endpoint.request_class},")
    if endpoint.edit:
        parameters.append("    if_match: IfMatch = None,")
        arguments.append("        if_match=if_match,")
    body = [f"    await service.{endpoint.name}(", *arguments, "    )"]
    if endpoint.response_class:
        body.append(f"    return {endpoint.response_class}()")
    return render(
        "endpoint/route.py.tmpl",
        verb=endpoint.method.lower(),
        path=endpoint.path,
        options="\n".join(options),
        meta=extra,
        name=endpoint.name,
        parameters="\n".join(parameters),
        returns=endpoint.response_class or "None",
        requirements=endpoint.id_list,
        body="\n".join(body),
    )


def router_imports(endpoint: Endpoint) -> list[tuple[str, str]]:
    schemas = f"giv.modules.{endpoint.module}.schemas"
    wanted = [
        ("fastapi", "APIRouter"),
        ("giv.core.auth", AUTH_TYPES[endpoint.auth]),
        ("giv.core.db", "Db"),
        ("giv.core.web", "meta"),
        ("giv.core.web", "problem_responses"),
        (f"giv.modules.{endpoint.module}", "service"),
    ]
    wanted += [(schemas, cls) for cls in (endpoint.request_class, endpoint.response_class) if cls]
    if endpoint.path_ids:
        wanted.append(("uuid", "UUID"))
    if endpoint.edit:
        wanted.append(("giv.core.concurrency", "IfMatch"))
    return wanted


def service_code(endpoint: Endpoint) -> str:
    if endpoint.auth == "claims":
        parameters = ["    claims: TokenClaims,"]
        hints = ["Sign-up runs on the service key: db.service(ServicePurpose.SIGN_UP) (A1)."]
    else:
        user_type = "UUID | None" if endpoint.auth == "optional" else "UUID"
        parameters = [f"    user_id: {user_type},"]
        hints = ["One transaction for the whole use case: async with db.app(user_id) as session:"]
    parameters += [f"    {name}: UUID," for name in endpoint.path_ids]
    if endpoint.path_ids:
        hints.append("A row the caller may not see is NotFound (404), never 403.")
    if endpoint.edit:
        parameters.append("    if_match: str | None,")
        hints.append("In that transaction: require_if_match(if_match, row.updated_at) (A5).")
    if endpoint.phi:
        hints.append("It shows health data: write the read audit row with record_read (A10).")
    return render(
        "endpoint/service_function.py.tmpl",
        name=endpoint.name,
        parameters="\n".join(parameters),
        requirements=endpoint.id_list,
        hints="\n".join(f"    {hint}" for hint in hints),
    )


def service_imports(endpoint: Endpoint) -> list[tuple[str, str]]:
    wanted = [("giv.core.db", "Database")]
    if endpoint.auth == "claims":
        wanted.append(("giv.core.auth", "TokenClaims"))
    if endpoint.auth != "claims" or endpoint.path_ids:
        wanted.append(("uuid", "UUID"))
    return wanted


def stub_tests(endpoint: Endpoint, specs: dict[str, Spec]) -> list[str]:
    """One failing stub per server criterion of the call's specs that no test is tagged with."""
    tagged = set(scan_tests().by_req())
    stubs: list[str] = []
    for sub_id in endpoint.requirements:
        spec = specs[sub_id]
        for criterion in spec.criteria:
            if not criterion.needs_test or criterion.id in tagged:
                continue
            tagged.add(criterion.id)
            stubs.append(
                render(
                    "endpoint/test_stub.py.tmpl",
                    marks=f"@pytest.mark.req({json.dumps(criterion.id)})\n",
                    test_name="test_" + re.sub(r"[^a-z0-9]+", "_", criterion.id.lower()),
                    summary=doc_text(criterion.text),
                    what=f"{criterion.id}, in {rel(spec.spec_file)}",
                )
            )
    if not stubs:
        stubs.append(
            render(
                "endpoint/test_stub.py.tmpl",
                marks="",
                test_name=f"test_{endpoint.name}",
                summary="TODO: what this proves. Tag it with the criterion, or delete it.",
                what="tag this test with the criterion it proves",
            )
        )
    return stubs


def package_init(folder: Path, docstring: str, changes: Changes) -> None:
    """Add an __init__.py to a test folder that has none, so test file names may repeat."""
    init = folder / "__init__.py"
    if not init.exists():
        changes[init] = f'"""{docstring}"""\n'


def scaffold_endpoint(endpoint: Endpoint) -> Changes:
    folder = MODULES_DIR / endpoint.module
    if not (folder / "__init__.py").is_file():
        msg = f"no module {endpoint.module}: start it with uv run poe new-module {endpoint.module}"
        raise ToolError(msg)
    check_name(endpoint.name, "call")
    check_path(endpoint.path)
    specs = check_requirements(endpoint.requirements, endpoint.module)
    router_file = folder / "router.py"
    schemas_file = folder / "schemas.py"
    service_file = folder / "service.py"
    if endpoint.name in top_level_names(router_file) | top_level_names(service_file):
        msg = f"{endpoint.module} already has something named {endpoint.name}"
        raise ToolError(msg)
    classes = [cls for cls in (endpoint.request_class, endpoint.response_class) if cls]
    taken = top_level_names(schemas_file).intersection(classes)
    if taken:
        msg = f"{rel(schemas_file)} already defines {', '.join(sorted(taken))}"
        raise ToolError(msg)
    values = {"module": endpoint.module}
    changes: Changes = {}

    def start(path: Path, template: str) -> str:
        return read_text(path) if path.is_file() else render(template, **values)

    router = start(router_file, "endpoint/router.py.tmpl")
    router = add_imports(router_file, router, router_imports(endpoint))
    changes[router_file] = append_block(router, route_code(endpoint))

    schemas = start(schemas_file, "endpoint/schemas.py.tmpl")
    schemas = add_imports(schemas_file, schemas, [("giv.core.web", "ApiModel")])
    for cls, role in ((endpoint.request_class, "takes"), (endpoint.response_class, "returns")):
        if cls:
            body = render(
                "endpoint/body.py.tmpl",
                cls=cls,
                role=role,
                requirements=endpoint.id_list,
            )
            schemas = append_block(schemas, body)
    changes[schemas_file] = schemas

    service = start(service_file, "endpoint/service.py.tmpl")
    service = add_imports(service_file, service, service_imports(endpoint))
    changes[service_file] = append_block(service, service_code(endpoint))

    for file in ("repository.py", "models.py"):
        if not (folder / file).is_file():
            changes[folder / file] = render(f"endpoint/{file}.tmpl", **values)

    routers = read_text(ROUTERS_FILE)
    module = endpoint.module
    import_line = f"from giv.modules.{module}.router import router as {module}_router"
    if import_line not in routers:
        include_line = f"api_router.include_router({module}_router)"
        for marker, line in (
            ("# scaffold:router-imports", import_line),
            ("# scaffold:routers", include_line),
        ):
            routers = insert_after_marker(ROUTERS_FILE, routers, marker, line)
        changes[ROUTERS_FILE] = routers

    tests_folder = TESTS_DIR / "api" / endpoint.module
    test_file = tests_folder / f"test_{endpoint.name}.py"
    if test_file.exists():
        warn(f"{rel(test_file)} exists already, so it is left alone: add the test stubs by hand")
        return changes
    package_init(tests_folder.parent, API_TESTS_DOC, changes)
    package_init(tests_folder, f"API tests of the {endpoint.module} module.", changes)
    tests = render(
        "endpoint/test_file.py.tmpl",
        method=endpoint.method,
        path=endpoint.path,
        name=endpoint.name,
        requirements=endpoint.id_list,
    )
    for stub in stub_tests(endpoint, specs):
        tests = append_block(tests, stub)
    changes[test_file] = tests
    return changes


# ---------------------------------------------------------------- job


def service_purpose(text: str) -> tuple[str, str]:
    """(member name, value) of the ServicePurpose that the text names, by value or by name."""
    from giv.core.db import ServicePurpose

    for purpose in ServicePurpose:
        if text in (purpose.value, purpose.name):
            return purpose.name, purpose.value
    known = ", ".join(purpose.value for purpose in ServicePurpose)
    msg = f"--purpose {text!r} is not a ServicePurpose ({known}). A new purpose needs the API lead first (docs/architecture/data-access.md)"
    raise ToolError(msg)


def check_items(ids: Sequence[str]) -> list[str]:
    """The --req IDs of a job: statements or criteria that a spec holds and has not withdrawn."""
    items = {item.id: item for spec in load_specs() for item in (*spec.statements, *spec.criteria)}
    for item_id in ids:
        item = items.get(item_id)
        if item is None:
            msg = f"--req {item_id} is not a statement or criterion in any spec"
            raise ToolError(msg)
        if item.withdrawn_in:
            msg = f"--req {item_id} was withdrawn in {item.withdrawn_in}"
            raise ToolError(msg)
    return list(dict.fromkeys(ids))


def scaffold_job(name: str, schedule: str, purpose_text: str, reqs: Sequence[str]) -> Changes:
    check_name(name, "job")
    job_file = JOBS_DIR / f"{name}.py"
    if job_file.exists():
        msg = f"{rel(job_file)} already exists"
        raise ToolError(msg)
    fields = schedule.split()
    if len(fields) != 5 or not all(CRON_FIELD.fullmatch(field) for field in fields):
        msg = f"--schedule {schedule!r} must be a cron line of five fields in UTC, such as '0 3 * * *'"
        raise ToolError(msg)
    member, purpose = service_purpose(purpose_text)
    item_ids = check_items(reqs)
    constant = name.upper()
    registry = read_text(REGISTRY_FILE)
    import_line = f"from giv.worker.jobs.{name} import JOB as {constant}"
    if import_line in registry:
        msg = f"{rel(REGISTRY_FILE)} already lists {name}"
        raise ToolError(msg)
    registry = insert_after_marker(REGISTRY_FILE, registry, "# scaffold:imports", import_line)
    registry = insert_after_marker(REGISTRY_FILE, registry, "# scaffold:jobs", f"{constant},")
    cron = " ".join(fields)
    changes: Changes = {
        job_file: render("job/job.py.tmpl", name=name, schedule=cron, member=member),
        REGISTRY_FILE: registry,
    }
    test_file = TESTS_DIR / "worker" / f"test_{name}.py"
    if test_file.exists():
        warn(f"{rel(test_file)} exists already, so it is left alone")
    else:
        package_init(test_file.parent, WORKER_TESTS_DOC, changes)
        ids = ", ".join(json.dumps(item_id) for item_id in item_ids)
        marks = f"@pytest.mark.req({ids})\n" if item_ids else ""
        changes[test_file] = render("job/test_job.py.tmpl", name=name, marks=marks)
    runbook = read_text(JOBS_RUNBOOK)
    if re.search(rf"^## {re.escape(name)}[ \t]*$", runbook, re.MULTILINE):
        warn(f"{rel(JOBS_RUNBOOK)} already has a section for {name}")
    else:
        section = render("job/runbook.md.tmpl", name=name, schedule=cron, purpose=purpose)
        changes[JOBS_RUNBOOK] = runbook.rstrip("\n") + "\n\n" + section
    return changes


# ---------------------------------------------------------------- spec


def add_spec_row(text: str, row: str) -> str | None:
    """README.md with the row at the end of the table under '## The specs'; None if none."""
    lines = text.split("\n")
    start = next((n for n, line in enumerate(lines) if line.strip() == "## The specs"), None)
    if start is None:
        return None
    last: int | None = None
    for number in range(start + 1, len(lines)):
        stripped = lines[number].strip()
        if stripped.startswith("|"):
            last = number
        elif last is not None or stripped.startswith("#"):
            break
    if last is None:
        return None
    lines.insert(last + 1, row)
    return "\n".join(lines)


def scaffold_spec(spec_id: str, title: str | None) -> Changes:
    if not SUBFEATURE_ID.fullmatch(spec_id):
        msg = f"{spec_id!r} is not a sub-feature ID, such as CIR-04"
        raise ToolError(msg)
    prefix = load_index().lookup(spec_id)
    if prefix is None:
        msg = f"{spec_id} is not in {rel(INDEX_FILE)}. Add it there first, from the requirement document"
        raise ToolError(msg)
    existing = specs_by_id().get(spec_id)
    if existing is not None:
        msg = f"{spec_id} already has a spec: {rel(existing.folder)}"
        raise ToolError(msg)
    chosen = " ".join((title or prefix.subfeatures[spec_id]).split())
    if not chosen:
        msg = "--title is empty"
        raise ToolError(msg)
    if title and chosen != prefix.subfeatures[spec_id]:
        warn(f"the index calls {spec_id} '{prefix.subfeatures[spec_id]}'")
    folder = SPECS_DIR / f"{spec_id}-{slugify(chosen)}"
    if folder.exists():
        msg = f"{rel(folder)} already exists"
        raise ToolError(msg)
    values = {
        "id": spec_id,
        "title": chosen,
        "title_yaml": yaml_text(chosen),
        "source_yaml": yaml_text(prefix.document),
        "version": prefix.version,
    }
    changes: Changes = {
        folder / file: render(f"spec/{file}.tmpl", **values)
        for file in ("spec.md", "design.md", "tasks.md")
    }
    row = f"| [{spec_id} {md_cell(chosen)}]({folder.name}/spec.md) | Draft |"
    readme = add_spec_row(read_text(SPECS_README), row)
    if readme is None:
        warn(f"{rel(SPECS_README)}: no table under '## The specs'; add by hand: {row}")
    else:
        changes[SPECS_README] = readme
    return changes


# ---------------------------------------------------------------- adr


def scaffold_adr(title: str) -> Changes:
    chosen = " ".join(title.split())
    if not chosen:
        msg = "give the decision a title, such as 'Keep transactions short'"
        raise ToolError(msg)
    numbers = [int(adr.number) for adr in load_adrs() if adr.number]
    number = f"{max(numbers, default=0) + 1:04d}"
    path = ADR_DIR / f"{number}-{slugify(chosen, limit=50)}.md"
    text = read_text(ADR_TEMPLATE)
    replacements = (
        ("id: ADR-NNNN", f"id: ADR-{number}"),
        ("title: Short title of the decision", f"title: {yaml_text(chosen)}"),
        ("date: YYYY-MM-DD", f"date: {today().isoformat()}"),
        ("# ADR-NNNN: Short title of the decision", f"# ADR-{number}: {chosen}"),
    )
    for old, new in replacements:
        if text.count(old) != 1:
            msg = f"{rel(ADR_TEMPLATE)} has no single line '{old}'; if the template changed, change tools/scaffold.py to match"
            raise ToolError(msg)
        text = text.replace(old, new)
    return {path: text}


# ---------------------------------------------------------------- command line


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="python -m tools.scaffold",
        description="Copy the agreed shapes for a module, call, job, spec or decision record.",
    )
    commands = parser.add_subparsers(dest="command", required=True)

    module = commands.add_parser(
        "module",
        prog="uv run poe new-module",
        help="a module folder",
        description="Add a module folder in the agreed shape (docs/conventions/code.md).",
    )
    module.add_argument("name", help="the folder name, such as circles")
    module.add_argument(
        "--prefix",
        help="its ID prefix in docs/specs/requirements-index.yaml, such as CIR",
    )

    endpoint = commands.add_parser(
        "endpoint",
        prog="uv run poe new-endpoint",
        help="a call, with failing test stubs",
        description="Add one call to a module, with failing test stubs (docs/agents/add-endpoint.md).",
    )
    endpoint.add_argument("module", help="the module, such as circles")
    endpoint.add_argument("name", help="the call's name in snake_case, such as create_invitation")
    endpoint.add_argument("--method", required=True, type=str.upper, choices=METHODS)
    endpoint.add_argument(
        "--path",
        required=True,
        help="the path under /v1, such as /circles/{circle_id}/invitations",
    )
    endpoint.add_argument(
        "--req",
        action="append",
        required=True,
        help="a sub-feature ID the call serves, such as CIR-04; repeat for more",
    )
    endpoint.add_argument(
        "--phi",
        action="store_true",
        help="the reply shows health data, so the call writes a read audit row",
    )
    endpoint.add_argument(
        "--auth",
        choices=sorted(AUTH_TYPES),
        default="user",
        help="user: signed in with an account (default); optional: signed out too; claims: a valid token before sign-up",
    )
    endpoint.add_argument(
        "--status",
        type=int,
        choices=SUCCESS_STATUSES,
        help="the success status (default: 201 for POST, 204 for DELETE, else 200)",
    )

    job = commands.add_parser(
        "job",
        prog="uv run poe new-job",
        help="a scheduled job, its test stubs and its runbook section",
        description="Add a scheduled job (docs/agents/add-job.md).",
    )
    job.add_argument("name", help="the job's name in snake_case, such as expire_invitations")
    job.add_argument("--schedule", required=True, help="a cron line in UTC, such as '0 3 * * *'")
    job.add_argument(
        "--purpose",
        required=True,
        help="its service-key purpose, such as invitation_mark_expired",
    )
    job.add_argument(
        "--req",
        action="append",
        default=[],
        help="a criterion or statement the job proves, to tag its first test; repeat for more",
    )

    spec = commands.add_parser(
        "spec",
        prog="uv run poe new-spec",
        help="a spec folder",
        description="Start a spec folder: spec.md, design.md and tasks.md (docs/specs/README.md).",
    )
    spec.add_argument("id", help="the sub-feature ID, such as CIR-04")
    spec.add_argument("--title", help="its title (default: the title in the requirement index)")

    adr = commands.add_parser(
        "adr",
        prog="uv run poe new-adr",
        help="a decision record",
        description="Draft a decision record with the next free number (docs/adr/README.md).",
    )
    adr.add_argument("title", help="the decision, in a few words")
    return parser


NEXT_STEPS: Final = {
    "module": "Next: write its specs with uv run poe new-spec, then add calls with uv run poe new-endpoint.",
    "endpoint": "Next: write the tests and watch them fail, then fill in each TODO. Steps: docs/agents/add-endpoint.md.",
    "job": "Next: write the tests and watch them fail, then fill in the job and its runbook section. Steps: docs/agents/add-job.md.",
    "spec": "Next: fill in spec.md from the requirement document, then design.md. Steps: docs/agents/implement-feature.md.",
    "adr": "Next: fill in every section, then open a pull request. People accept records; agents only draft them.",
}


def run(args: argparse.Namespace) -> Changes:
    command = str(args.command)
    if command == "module":
        prefix = str(args.prefix).upper() if args.prefix else None
        return scaffold_module(args.name, prefix)
    if command == "endpoint":
        method = str(args.method)
        default_status = {"POST": 201, "DELETE": 204}.get(method, 200)
        endpoint = Endpoint(
            module=args.module,
            name=args.name,
            method=method,
            path=args.path,
            requirements=tuple(dict.fromkeys(str(item).upper() for item in args.req)),
            phi=args.phi,
            auth=args.auth,
            status=args.status or default_status,
        )
        return scaffold_endpoint(endpoint)
    if command == "job":
        return scaffold_job(args.name, args.schedule, args.purpose, args.req)
    if command == "spec":
        return scaffold_spec(str(args.id).upper(), args.title)
    return scaffold_adr(args.title)


def main(argv: Sequence[str] | None = None) -> int:
    setup_output()
    args = build_parser().parse_args(argv)
    try:
        changes = run(args)
        python_files = apply(changes)
    except ToolError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    tidy(python_files)
    print(NEXT_STEPS[str(args.command)])
    return 0


if __name__ == "__main__":
    sys.exit(main())
