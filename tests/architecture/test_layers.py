"""The layers (AGENTS.md golden rule 2, docs/conventions/code.md).

- Routers handle HTTP only: they never import repositories, models or SQL, and each route
  makes exactly one service call.
- Repositories and services know nothing of HTTP.
- Modules meet only through each other's public.py. giv.api.routers may mount a module's
  router.
- Only the worker sends: only giv.worker imports the email and push adapters.

Each rule is checked on src/giv, and on a planted snippet that breaks it, so a check that
finds nothing is known to look.
"""

import ast
from typing import Final

import pytest

from tests.support.source import (
    Import,
    SourceFile,
    calls,
    dotted,
    imports,
    parse_source,
    source_files,
    within,
)

ROUTE_VERBS: Final = frozenset({"get", "post", "put", "patch", "delete"})
SQL_PACKAGES: Final = ("sqlalchemy", "asyncpg")
HTTP_PACKAGES: Final = ("fastapi", "starlette", "httpx", "giv.api", "giv.core.web")
SENDING_ADAPTERS: Final = ("giv.adapters.email", "giv.adapters.push")
MODULES_PACKAGE: Final = "giv.modules"


def module_of(source: SourceFile) -> str | None:
    """The feature module a file belongs to, such as home, or None outside giv.modules."""
    parts = source.module.split(".")
    if parts[:2] == ["giv", "modules"] and len(parts) >= 3:
        return parts[2]
    return None


def layer_files(layer: str) -> list[SourceFile]:
    return [
        source
        for source in source_files()
        if module_of(source) is not None and source.path.name == f"{layer}.py"
    ]


def _imports_any(found: Import, packages: tuple[str, ...]) -> bool:
    return any(within(target, package) for target in found.targets() for package in packages)


def forbidden_imports(source: SourceFile, packages: tuple[str, ...]) -> list[str]:
    return [
        f"{source.relative}:{found.line} imports {found.module}"
        for found in imports(source)
        if _imports_any(found, packages)
    ]


# ---------------------------------------------------------------- routers


def router_problems(source: SourceFile) -> list[str]:
    """What breaks the router rules in one module's router.py."""
    own = f"{MODULES_PACKAGE}.{module_of(source)}"
    problems = forbidden_imports(source, (f"{own}.repository", f"{own}.models", *SQL_PACKAGES))
    for node in ast.walk(source.tree):
        if not isinstance(node, ast.FunctionDef | ast.AsyncFunctionDef):
            continue
        is_route = any(
            isinstance(decorator, ast.Call)
            and isinstance(decorator.func, ast.Attribute)
            and decorator.func.attr in ROUTE_VERBS
            for decorator in node.decorator_list
        )
        if not is_route:
            continue
        service_calls = [call for call in calls(node) if dotted(call.func).startswith("service.")]
        if len(service_calls) != 1:
            problems.append(
                f"{source.relative}:{node.lineno} {node.name} makes {len(service_calls)} service"
                " calls; a route makes exactly one"
            )
    return problems


ROUTERS: Final = [pytest.param(source, id=source.relative) for source in layer_files("router")]


@pytest.mark.parametrize("source", ROUTERS)
def test_routers_handle_http_only(source: SourceFile) -> None:
    assert router_problems(source) == []


def test_the_router_check_finds_problems() -> None:
    planted = parse_source(
        "giv/modules/sample/router.py",
        """
from fastapi import APIRouter
from sqlalchemy import select
from giv.modules.sample import repository, service
from giv.modules.sample.models import Thing

router = APIRouter()


@router.get("/things")
async def list_things() -> list[str]:
    first = await service.first_things()
    second = await service.more_things()
    return [first, second]


@router.post("/things")
async def add_thing() -> None:
    await repository.insert_thing(select(Thing))
""",
    )
    problems = router_problems(planted)
    assert len(problems) == 5
    assert any("imports sqlalchemy" in problem for problem in problems)
    assert any("list_things makes 2 service calls" in problem for problem in problems)
    assert any("add_thing makes 0 service calls" in problem for problem in problems)


# ---------------------------------------------------------------- services and repositories


SERVICES_AND_REPOSITORIES: Final = [
    pytest.param(source, id=source.relative)
    for source in layer_files("service") + layer_files("repository")
]


@pytest.mark.parametrize("source", SERVICES_AND_REPOSITORIES)
def test_services_and_repositories_know_nothing_of_http(source: SourceFile) -> None:
    assert forbidden_imports(source, HTTP_PACKAGES) == []


def test_the_http_check_finds_problems() -> None:
    planted = parse_source(
        "giv/modules/sample/repository.py",
        "from fastapi import HTTPException\nfrom giv.core.web import ApiModel\nimport httpx\n",
    )
    assert len(forbidden_imports(planted, HTTP_PACKAGES)) == 3


# ---------------------------------------------------------------- modules meet through public.py


def module_import_problems(source: SourceFile) -> list[str]:
    """Imports of another module's insides: anything but its public.py."""
    problems: list[str] = []
    own = module_of(source)
    for found in imports(source):
        for target in found.targets():
            parts = target.split(".")
            if parts[:2] != ["giv", "modules"] or len(parts) < 3 or parts[2] == own:
                continue
            entry = parts[3] if len(parts) > 3 else None
            mounts_router = source.module == "giv.api.routers" and entry == "router"
            if entry != "public" and not mounts_router:
                problems.append(f"{source.relative}:{found.line} imports {target}")
    return problems


ALL_SOURCES: Final = [pytest.param(source, id=source.relative) for source in source_files()]


@pytest.mark.parametrize("source", ALL_SOURCES)
def test_modules_meet_only_through_public(source: SourceFile) -> None:
    assert module_import_problems(source) == []


def test_the_module_check_finds_problems() -> None:
    planted = parse_source(
        "giv/modules/sample/service.py",
        "from giv.modules.home import service\n"
        "from giv.modules.home.repository import current_config\n"
        "from giv.modules.notifications.public import render_email\n"
        "from giv.modules.sample import repository\n",
    )
    problems = module_import_problems(planted)
    assert any("giv.modules.home.service" in problem for problem in problems)
    assert any("giv.modules.home.repository" in problem for problem in problems)
    assert not any("notifications" in problem for problem in problems)
    assert not any("sample" in problem.split(" imports ")[1] for problem in problems)


def test_only_the_api_router_list_may_mount_a_module_router() -> None:
    mounted = parse_source("giv/api/routers.py", "from giv.modules.home.router import router\n")
    elsewhere = parse_source("giv/api/app.py", "from giv.modules.home.router import router\n")
    assert module_import_problems(mounted) == []
    assert module_import_problems(elsewhere) != []


# ---------------------------------------------------------------- only the worker sends


def sending_problems(source: SourceFile) -> list[str]:
    if within(source.module, "giv.worker") or within(source.module, "giv.adapters"):
        return []
    return forbidden_imports(source, SENDING_ADAPTERS)


@pytest.mark.parametrize("source", ALL_SOURCES)
def test_only_the_worker_imports_the_sending_adapters(source: SourceFile) -> None:
    assert sending_problems(source) == []


def test_the_sending_check_finds_problems() -> None:
    planted = parse_source(
        "giv/modules/sample/service.py", "from giv.adapters.email import FakeEmailSender\n"
    )
    worker = parse_source(
        "giv/worker/sample.py", "from giv.adapters.email import FakeEmailSender\n"
    )
    assert sending_problems(planted) != []
    assert sending_problems(worker) == []
