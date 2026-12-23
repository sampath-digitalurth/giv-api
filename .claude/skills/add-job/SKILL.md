---
name: add-job
description: Add a background or scheduled job to the worker, with its registry entry, tests and runbook section. Use when asked for a job, a scheduled task or new worker processing.
argument-hint: "<name>"
---

# Add a background job

Job to add: $ARGUMENTS.

1. Read `docs/agents/add-job.md` and follow it step by step, in order.
2. The job must be repeat-safe and must use a service-key purpose already listed in `docs/architecture/data-access.md`.
3. When a step cannot be done, or the job needs a new purpose or would delete user data, stop and ask. Never weaken a check to get past a step.
