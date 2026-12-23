"""The service key is used only for the purposes in docs/architecture/data-access.md, and
always names one (AGENTS.md golden rule 3, ADR-0005)."""

import ast
import re
from typing import Final

import pytest

from giv.core.db import Database, ServicePurpose
from giv.worker.jobs.base import JobSpec
from giv.worker.jobs.registry import ALL_JOBS
from tests.support.app import make_settings
from tests.support.paths import DOCS
from tests.support.source import SourceFile, calls, dotted, parse_source, source_files

DATA_ACCESS: Final = DOCS / "architecture" / "data-access.md"
SECTION: Final = "## Service purposes"
NEXT_SECTION: Final = "## Rules that go with the keys"
PURPOSE_ROW: Final = re.compile(r"\|\s*`([a-z_]+)`\s*\|")


def documented_purposes() -> list[str]:
    """The first column of the table under 'Service purposes'."""
    lines = DATA_ACCESS.read_text(encoding="utf-8").splitlines()
    section = lines[lines.index(SECTION) : lines.index(NEXT_SECTION)]
    return [found.group(1) for line in section if (found := PURPOSE_ROW.match(line))]


def service_calls(source: SourceFile) -> list[ast.Call]:
    return [
        call
        for call in calls(source.tree)
        if isinstance(call.func, ast.Attribute) and call.func.attr == "service"
    ]


def named_purpose(call: ast.Call) -> str | None:
    """X for db.service(ServicePurpose.X, ...); None when the first argument is anything else."""
    if not call.args:
        return None
    prefix, _, member = dotted(call.args[0]).partition(".")
    if prefix == "ServicePurpose" and member in ServicePurpose.__members__:
        return member
    return None


def unnamed_purposes(source: SourceFile) -> list[str]:
    return [
        f"{source.relative}:{call.lineno}"
        for call in service_calls(source)
        if named_purpose(call) is None
    ]


def test_the_purposes_are_the_documented_ones() -> None:
    documented = documented_purposes()
    assert len(documented) == len(set(documented))
    assert sorted(documented) == sorted(purpose.value for purpose in ServicePurpose)


def test_every_use_of_the_service_key_names_a_purpose() -> None:
    assert [problem for source in source_files() for problem in unnamed_purposes(source)] == []


def test_the_purpose_check_finds_unnamed_uses() -> None:
    planted = parse_source(
        "giv/modules/sample/service.py",
        """
async def sign_up(db, purpose):
    async with db.service("sign_up") as session:
        pass
    async with db.service(purpose) as session:
        pass
    async with db.service(ServicePurpose.NOT_A_PURPOSE) as session:
        pass
    async with db.service() as session:
        pass
    async with db.service(ServicePurpose.SIGN_UP) as session:
        pass
""",
    )
    assert len(unnamed_purposes(planted)) == 4


@pytest.mark.parametrize("job", [pytest.param(job, id=job.name) for job in ALL_JOBS])
def test_each_job_uses_only_its_own_purpose(job: JobSpec) -> None:
    (source,) = [item for item in source_files() if item.module == job.run.__module__]
    used = {named_purpose(call) for call in service_calls(source)}
    assert used <= {job.purpose.name}


async def _open_with_a_string(database: Database) -> None:
    async with database.service("sign_up"):  # a str on purpose: the check under test
        pass


async def test_a_purpose_given_as_text_is_refused() -> None:
    database = Database(make_settings())
    try:
        with pytest.raises(TypeError, match="needs a ServicePurpose member"):
            await _open_with_a_string(database)
    finally:
        await database.dispose()
