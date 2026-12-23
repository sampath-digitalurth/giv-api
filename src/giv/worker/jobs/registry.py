"""Every scheduled job. `uv run poe new-job` adds lines after the scaffold markers.

`uv run poe docs` lists them in docs/generated/jobs.md, with schedule and purpose.
"""

# scaffold:imports
from giv.worker.jobs.audit_partitions import JOB as AUDIT_PARTITIONS
from giv.worker.jobs.base import JobSpec

ALL_JOBS: tuple[JobSpec, ...] = (
    # scaffold:jobs
    AUDIT_PARTITIONS,
)

JOBS: dict[str, JobSpec] = {job.name: job for job in ALL_JOBS}
