"""The audit_partitions job (A10): it adds next month's and the following month's audit_log
partitions. Cases from docs/agents/add-job.md, step 3.

The service key may create the partitions only once db/proposed/0002 is adopted, so the
tests that need the job to work run that proposal first, as giv_migrator.

"Two copies at once" is not tested, because the outcome depends on timing. The job takes
an advisory lock for its transaction, so a second copy waits and then finds the partitions.
"""

from typing import Any, Final

import pytest
from sqlalchemy.exc import DBAPIError

from giv.core.config import Settings
from giv.core.db import Database
from giv.worker.jobs.audit_partitions import JOB
from giv.worker.jobs.base import JobContext
from giv.worker.main import _run_job
from tests.support.logs import LogCapture
from tests.support.paths import ROOT

pytestmark = pytest.mark.db

PROPOSAL: Final = ROOT / "db" / "proposed" / "0002_partition_function_for_service.sql"

PARTITIONS: Final = """
    SELECT c.relname
      FROM pg_inherits AS i
      JOIN pg_class AS c ON c.oid = i.inhrelid
     WHERE i.inhparent = CAST('giv.audit_log' AS regclass)
     ORDER BY c.relname
"""
NEXT_TWO_MONTHS: Final = """
    SELECT 'audit_log_' || to_char(date_trunc('month', now()) + n * interval '1 month', 'YYYY_MM')
      FROM unnest(ARRAY[1, 2]) AS n
     ORDER BY n
"""
MAY_CALL: Final = """
    SELECT has_function_privilege($1, 'giv.ensure_month_partition(regclass, date)', 'EXECUTE')
"""
LOCK_THE_SERVICE_OUT: Final = """
    REVOKE EXECUTE ON FUNCTION giv.ensure_month_partition(regclass, date)
      FROM PUBLIC, giv_service
"""


async def adopt_proposal(superuser: Any) -> None:
    """Run db/proposed/0002 as the schema owner, as the team would."""
    await superuser.execute("SET ROLE giv_migrator")
    try:
        await superuser.execute(PROPOSAL.read_text(encoding="utf-8"))
    finally:
        await superuser.execute("RESET ROLE")


async def run_job(database: Database, settings: Settings) -> None:
    await JOB.run(JobContext(db=database, settings=settings))


async def partitions(superuser: Any) -> list[str]:
    return [row["relname"] for row in await superuser.fetch(PARTITIONS)]


@pytest.mark.xfail(
    strict=True,
    raises=DBAPIError,
    reason=(
        "giv_service may not create audit_log partitions until "
        "db/proposed/0002_partition_function_for_service.sql is adopted"
    ),
)
async def test_the_job_works_on_the_schema_as_it_stands(
    database: Database, db_settings: Settings
) -> None:
    await run_job(database, db_settings)


async def test_one_run_does_the_work(
    database: Database, db_settings: Settings, superuser: Any
) -> None:
    await adopt_proposal(superuser)
    await run_job(database, db_settings)
    expected = [row[0] for row in await superuser.fetch(NEXT_TWO_MONTHS)]
    assert set(expected) <= set(await partitions(superuser))


async def test_a_second_run_changes_nothing_more(
    database: Database, db_settings: Settings, superuser: Any
) -> None:
    await adopt_proposal(superuser)
    await run_job(database, db_settings)
    after_first = await partitions(superuser)
    await run_job(database, db_settings)
    assert await partitions(superuser) == after_first


async def test_a_failure_is_recorded_without_health_data(
    db_settings: Settings, superuser: Any, log_output: LogCapture
) -> None:
    await adopt_proposal(superuser)
    await superuser.execute(LOCK_THE_SERVICE_OUT)
    before = await partitions(superuser)

    exit_code = await _run_job(JOB, db_settings)

    (failure,) = log_output.named("job_failed")
    assert exit_code == 1
    assert failure["job"] == JOB.name
    assert failure["request_id"].startswith(f"job-{JOB.name}-")
    assert failure["exc_type"]
    assert "permission denied" not in log_output.text
    assert await partitions(superuser) == before


async def test_only_the_service_key_may_call_the_partition_function(superuser: Any) -> None:
    await adopt_proposal(superuser)
    may_call = {
        role: await superuser.fetchval(MAY_CALL, role) for role in ("giv_service", "giv_app")
    }
    assert may_call == {"giv_service": True, "giv_app": False}
