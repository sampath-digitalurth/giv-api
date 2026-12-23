"""Create the next two months' audit_log partitions before rows arrive for them (A10).

A month's partition cannot be added once rows for that month sit in the default
partition, so the job always works ahead and never on the current month.

Needs db/proposed/0002_partition_function_for_service.sql: until the team adopts it,
giv_service may not create tables and the job fails with a permission error.

ensure_month_partition checks, then creates, so two copies at the same moment could race.
The job holds an advisory lock for its transaction: a second copy waits, then finds the
partitions there.
"""

from typing import Final

from sqlalchemy import BigInteger, Integer, bindparam, text

from giv.core.db import ServicePurpose
from giv.core.logging import get_logger
from giv.worker.jobs.base import JobContext, JobSpec

MONTHS_AHEAD: Final = (1, 2)
LOCK_KEY: Final = 7_410_001
"""Advisory lock number for this job. Each job that takes a lock uses its own number."""

_ONE_AT_A_TIME = text("SELECT pg_advisory_xact_lock(CAST(:lock_key AS bigint))").bindparams(
    bindparam("lock_key", type_=BigInteger())
)

_ENSURE = text(
    """
    SELECT giv.ensure_month_partition(
             CAST('giv.audit_log' AS regclass),
             CAST(date_trunc('month', now()) + CAST(:months AS integer) * interval '1 month' AS date))
    """
).bindparams(bindparam("months", type_=Integer()))

log = get_logger(__name__)


async def run(context: JobContext) -> None:
    async with context.db.service(ServicePurpose.AUDIT_PARTITION_JOB) as session:
        await session.execute(_ONE_AT_A_TIME, {"lock_key": LOCK_KEY})
        for months in MONTHS_AHEAD:
            await session.execute(_ENSURE, {"months": months})
    log.info("audit_partitions_ensured", months_ahead=len(MONTHS_AHEAD))


JOB = JobSpec(
    name="audit_partitions",
    schedule="0 3 20 * *",
    purpose=ServicePurpose.AUDIT_PARTITION_JOB,
    repeat_safety=(
        "ensure_month_partition skips a month whose partition already exists; "
        "an advisory lock makes a second copy wait."
    ),
    description="Adds next month's and the following month's audit_log partitions.",
    run=run,
)
