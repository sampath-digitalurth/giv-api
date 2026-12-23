"""src/giv read as source (ast), for the architecture tests. Nothing here imports giv."""

import ast
from dataclasses import dataclass
from functools import cache
from pathlib import Path

from tests.support.paths import SRC


@dataclass(frozen=True, slots=True)
class SourceFile:
    path: Path
    module: str
    tree: ast.Module
    text: str

    @property
    def relative(self) -> str:
        """The path under src/, such as giv/core/time.py."""
        return self.path.relative_to(SRC).as_posix()


@dataclass(frozen=True, slots=True)
class Import:
    """One imported name. `from giv.x import sub` is module giv.x.sub when sub is a module."""

    module: str
    name: str | None
    line: int

    def targets(self) -> list[str]:
        """The module, and module.name for a from-import of a name."""
        if self.name is None:
            return [self.module]
        return [self.module, f"{self.module}.{self.name}"]


def module_name(relative: Path) -> str:
    parts = list(relative.with_suffix("").parts)
    if parts[-1] == "__init__":
        parts.pop()
    return ".".join(parts)


def parse_source(relative: str, text: str) -> SourceFile:
    """A source file from text, such as a planted snippet that breaks a rule."""
    path = SRC / relative
    return SourceFile(path, module_name(Path(relative)), ast.parse(text, filename=relative), text)


@cache
def source_files() -> tuple[SourceFile, ...]:
    """Every Python file under src/giv."""
    files: list[SourceFile] = []
    for path in sorted((SRC / "giv").rglob("*.py")):
        relative = path.relative_to(SRC).as_posix()
        files.append(parse_source(relative, path.read_text(encoding="utf-8")))
    return tuple(files)


def is_module(name: str) -> bool:
    base = SRC.joinpath(*name.split("."))
    return base.with_suffix(".py").is_file() or (base / "__init__.py").is_file()


def within(module: str, package: str) -> bool:
    return module == package or module.startswith(f"{package}.")


def _from_base(source: SourceFile, node: ast.ImportFrom) -> str:
    if node.level == 0:
        return node.module or ""
    package = source.module.split(".")
    if source.path.name != "__init__.py":
        package = package[:-1]
    if node.level > 1:
        package = package[: len(package) - (node.level - 1)]
    if node.module:
        package = [*package, node.module]
    return ".".join(package)


def imports(source: SourceFile) -> list[Import]:
    """Every import in the file, type-checking imports included, with relative ones resolved."""
    found: list[Import] = []
    for node in ast.walk(source.tree):
        if isinstance(node, ast.Import):
            found.extend(Import(alias.name, None, node.lineno) for alias in node.names)
        elif isinstance(node, ast.ImportFrom):
            base = _from_base(source, node)
            for alias in node.names:
                full = f"{base}.{alias.name}"
                if is_module(full):
                    found.append(Import(full, None, node.lineno))
                else:
                    found.append(Import(base, alias.name, node.lineno))
    return found


def dotted(node: ast.expr) -> str:
    """a.b.c for a Name or an Attribute chain; empty for anything else."""
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        inner = dotted(node.value)
        return f"{inner}.{node.attr}" if inner else ""
    return ""


def calls(tree: ast.AST) -> list[ast.Call]:
    return [node for node in ast.walk(tree) if isinstance(node, ast.Call)]
