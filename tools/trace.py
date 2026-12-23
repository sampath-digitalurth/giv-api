"""Who proves what: the requirement tags on tests, and the requirement IDs on routes.

Tests are read as source (ast), never imported, so a broken test still shows its tags.
The app is built with Settings.for_tooling(), which connects to nothing.
"""

import ast
from dataclasses import dataclass, field
from functools import cache
from typing import Final

from fastapi import FastAPI
from fastapi.routing import APIRoute, iter_route_contexts
from pydantic import ValidationError

from tools.common import ROOT, ToolError, read_text, rel, repo_files

TESTS_DIR: Final = ROOT / "tests"
API_PREFIX: Final = "/v1"
REQ_MARKS: Final = frozenset({"pytest.mark.req", "mark.req"})


@dataclass(frozen=True, slots=True, order=True)
class Tag:
    """One requirement ID on one test."""

    req: str
    test: str
    """pytest's node ID, such as tests/api/home/test_get_config.py::test_tab_order_is_kept."""
    file: str
    line: int


@dataclass(frozen=True, slots=True)
class TagScan:
    tags: tuple[Tag, ...]
    problems: tuple[str, ...]

    def by_req(self) -> dict[str, list[str]]:
        """Requirement ID -> the tests tagged with it, sorted."""
        found: dict[str, set[str]] = {}
        for tag in self.tags:
            found.setdefault(tag.req, set()).add(tag.test)
        return {req: sorted(tests) for req, tests in sorted(found.items())}


@dataclass(slots=True)
class _Found:
    tests: list[tuple[str, ...]] = field(default_factory=list)
    marks: list[tuple[tuple[str, ...], ast.Call]] = field(default_factory=list)


def _is_req_mark(func: ast.expr) -> bool:
    """pytest.mark.req, or mark.req after `from pytest import mark`."""
    return isinstance(func, ast.Attribute) and ast.unparse(func) in REQ_MARKS


def _walk(node: ast.AST, scope: tuple[str, ...], collected: bool, found: _Found) -> None:
    """Record tests (as pytest collects them) and req marks (with the scope they sit in)."""
    for child in ast.iter_child_nodes(node):
        if isinstance(child, ast.FunctionDef | ast.AsyncFunctionDef):
            inner = (*scope, child.name)
            if collected and child.name.startswith("test"):
                found.tests.append(inner)
            _walk(child, inner, False, found)
        elif isinstance(child, ast.ClassDef):
            inner = (*scope, child.name)
            _walk(child, inner, collected and child.name.startswith("Test"), found)
        else:
            if isinstance(child, ast.Call) and _is_req_mark(child.func):
                found.marks.append((scope, child))
            _walk(child, scope, collected, found)


def scan_file(path_text: str, source: str) -> tuple[list[Tag], list[str]]:
    """The tags in one test file. A mark on a test tags that test; on a class, every test in
    it; at module level (pytestmark), every test in the file."""
    try:
        tree = ast.parse(source, filename=path_text)
    except SyntaxError as exc:
        return [], [f"{path_text}:{exc.lineno or 0}: cannot parse the file: {exc.msg}"]
    found = _Found()
    _walk(tree, (), True, found)
    tags: list[Tag] = []
    problems: list[str] = []
    for scope, call in found.marks:
        ids = [arg.value for arg in call.args if isinstance(arg, ast.Constant)]
        texts = [value for value in ids if isinstance(value, str)]
        if call.keywords or not texts or len(texts) != len(call.args):
            problems.append(
                f"{path_text}:{call.lineno}: write pytest.mark.req with plain text IDs, "
                'such as pytest.mark.req("AC-HOME-06.1")'
            )
            continue
        targets = [test for test in found.tests if test[: len(scope)] == scope] or [scope]
        for value in texts:
            for target in targets:
                node_id = "::".join((path_text, *target))
                tags.append(Tag(value, node_id, path_text, call.lineno))
    return tags, problems


@cache
def scan_tests() -> TagScan:
    """Every req tag under tests/."""
    tags: set[Tag] = set()
    problems: list[str] = []
    paths = repo_files(".py", under=TESTS_DIR) if TESTS_DIR.is_dir() else []
    for path in paths:
        found, trouble = scan_file(rel(path), read_text(path))
        tags.update(found)
        problems.extend(trouble)
    return TagScan(tuple(sorted(tags)), tuple(problems))


# ---------------------------------------------------------------- routes


@dataclass(frozen=True, slots=True)
class Route:
    methods: tuple[str, ...]
    path: str
    name: str
    requirements: tuple[str, ...]
    phi: bool | None
    """None when the route carries no x-phi: it was not given meta(...)."""

    @property
    def label(self) -> str:
        return f"{' '.join(self.methods)} {self.path} ({self.name})"


@cache
def build_app() -> FastAPI:
    """The app as the contract sees it. Raises ToolError when it cannot be built.

    giv is imported here, not at the top, so a broken app fails only the checks that need it.
    """
    try:
        from giv.api.app import create_app
        from giv.core.config import Settings

        return create_app(Settings.for_tooling())
    except ValidationError as exc:
        fields = ", ".join(
            ".".join(str(part) for part in error["loc"]) or "settings"
            for error in exc.errors(include_input=False)
        )
        msg = f"cannot build the app: settings not valid ({fields})"
        raise ToolError(msg) from exc
    except Exception as exc:
        msg = f"cannot build the app: {exc.__class__.__name__}: {exc}"
        raise ToolError(msg) from exc


def api_routes() -> list[Route]:
    """Every route under /v1, sorted by path, then method.

    FastAPI keeps an included route as declared, without its routers' prefixes, so the
    routes are walked with iter_route_contexts, which gives the path the app serves.
    """
    routes: list[Route] = []
    for context in iter_route_contexts(build_app().routes):
        route, path = context.route, context.path
        if not isinstance(route, APIRoute) or path is None or not path.startswith(API_PREFIX):
            continue
        extra = route.openapi_extra or {}
        requirements = extra.get("x-requirements")
        phi = extra.get("x-phi")
        ids = tuple(str(item) for item in requirements) if isinstance(requirements, list) else ()
        routes.append(
            Route(
                methods=tuple(sorted(context.methods or ())),
                path=path,
                name=route.name,
                requirements=ids,
                phi=phi if isinstance(phi, bool) else None,
            )
        )
    return sorted(routes, key=lambda item: (item.path, item.methods))
