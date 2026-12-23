# Jobs runbook

One section per background job in `src/giv/worker/jobs/registry.py`. The registry test fails if a job has no section here, so every new job (`uv run poe new-job <name>`) adds one. How jobs work: [architecture/worker.md](../architecture/worker.md).

## audit_partitions

**What it does.** Creates the monthly partitions of `giv.audit_log` for the coming months, by calling the team's function `giv.ensure_month_partition`.

**Schedule.** `0 3 20 * *`: 03:00 UTC on the 20th of each month, so next month's partition exists well before the month starts.

**Service purpose.** `audit_partition_job`.

**Repeat-safe.** Yes. The database function creates a partition only if it is missing, so a second run, or a run after a failure, does no harm. The job holds an advisory lock while it works, so a second copy started at the same moment waits for the first.

**Needs.** [db/proposed/0002_partition_function_for_service.sql](../../db/proposed/0002_partition_function_for_service.sql). `giv_service` has no CREATE right on schema `giv`, so the job fails with a permission error under the service key until the database owner accepts that proposal.

**When it fails.**

1. Find the job's run in Application Insights by its name, and read the error class.
2. **Permission denied:** the proposal is not merged yet. Ask the database owner to create the coming months' partitions as `giv_migrator`, and chase the proposal.
3. **"updated partition constraint for default partition would be violated":** rows for that month already sit in `giv.audit_log_default`, because the partition was missing when the month began. Never delete audit rows. Ask the database owner to move them into a new partition in a planned window.
4. **Anything else:** run it again with `uv run poe job audit_partitions` from a shell that holds the service login, or start the job again from the portal. It is repeat-safe.
5. If a month starts with its partition still missing, its rows go to the default partition. That is safe but harder to archive, so fix it before the next month.
