# Add a background job

Use this to add a scheduled or background job to the worker. Claude Code skill: `/add-job`.

## Steps

1. **Design it first.** Under Outbox and jobs in the spec's `design.md`, write:
   - what the job reads and writes, and how often it runs, as a cron schedule;
   - its service-key purpose;
   - what happens if it runs twice, or if two copies run at once (it must be repeat-safe);
   - what happens if it fails halfway.

2. **Check the purpose.** It must be listed in `docs/architecture/data-access.md`. Stop and ask the API lead before adding a new purpose, because the list is the A1 rule.

3. **Write the tests first** in `tests/worker/test_<name>.py`, marked `@pytest.mark.db`, and tagged `@pytest.mark.req(...)` where a requirement covers the job. Cover these cases:
   - one run does the work;
   - a second run changes nothing more;
   - two copies at once do not do the work twice, where several copies can run;
   - a failure is recorded without health data, then retried or reported as designed.

   Run them and see them fail.

4. **Scaffold:** `uv run poe new-job <name> --schedule "<cron>" --purpose <service_purpose>`. It creates `src/giv/worker/jobs/<name>.py` and its entry in `src/giv/worker/jobs/registry.py`, writes `tests/worker/test_<name>.py` with failing stubs if step 3 has not made it yet, and adds a section skeleton for the job to `docs/runbooks/jobs.md`.

5. **Fill in the job.**
   - Open sessions only through `db.service(ServicePurpose.<PURPOSE>)`.
   - Work in short transactions. When several copies may run, claim rows with `FOR UPDATE SKIP LOCKED`, and never hold a lock while calling an outside service.
   - The database makes timestamps: use `now()` in SQL, never the Python clock.
   - When the job acts for one person, the session must carry that person's id, so the audit row names them (A1). `docs/architecture/data-access.md` shows how.
   - Never DELETE user data: scrub it or mark it deleted (C6).
   - Log ids and counts only.

6. **Fill in the runbook section** `## <name>` that the scaffold added to `docs/runbooks/jobs.md`: what the job does, its schedule and purpose, how to run it by hand (`uv run poe job <name>`), whether a re-run is safe, and what to do when it fails.

7. **Verify.** Run `uv run poe verify-fast`, then `uv run poe docs` (it rebuilds the jobs list in `docs/generated/`), then `uv run poe verify`.

8. **Close.** Tick `tasks.md`, add a `changes/` note, and say in the pull request that the hosting set-up needs the new schedule.

## Stop and ask

- The job needs a purpose that is not on the list.
- The job would delete user data.
- You cannot make it repeat-safe.
