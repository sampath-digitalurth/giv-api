"""Scheduled jobs. Each is a JobSpec in its own file, listed in registry.JOBS.

Run one with `uv run poe job <name>`; in the cloud, a Container Apps job runs
`giv-job <name>` on the spec's cron schedule (docs/runbooks/jobs.md).
"""
