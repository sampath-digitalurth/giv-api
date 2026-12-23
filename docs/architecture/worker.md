# The worker: outbox relay and scheduled jobs

Two kinds of background work run from the same image:

- `giv-worker` runs the outbox relay. It is always on.
- `giv-job <name>` runs one scheduled job once, then stops. The platform starts it on a timetable.

Neither serves HTTP. Both connect with the service key, each under its own named purpose ([data-access.md](data-access.md)).

## The outbox relay

An API call that must send an email writes a `notification_outbox` row in the same transaction as the change itself. The caller gets its answer at once; the relay sends the email shortly after. If the email service is down, nothing is lost: the row waits in the database.

```mermaid
stateDiagram-v2
  [*] --> pending: API writes the row
  pending --> processing: relay claims it
  processing --> sent: provider accepted
  processing --> failed: send failed
  failed --> processing: next_attempt_at reached
  processing --> processing: stuck over 10 minutes, reclaimed
  failed --> [*]: fourth failure, terminal
  sent --> [*]
```

### One round of the loop

1. **Claim.** In one short transaction, the relay picks due email rows with `FOR UPDATE SKIP LOCKED`. It marks each one: status `pending` becomes `processing`, `attempts` goes up by one, and `locked_by` and `locked_at` record which worker holds it. A row is due when it is pending and its `scheduled_for` has passed, when it failed and its `next_attempt_at` has passed, or when it has sat in `processing` for more than 10 minutes (its worker died). `SKIP LOCKED` lets two relays run side by side without ever claiming the same row.

2. **Send.** The relay sends outside any transaction, so no lock is held while the provider answers. It fills in the template from `notification_templates` and decrypts the invite link from `payload.link_enc` (rule A9). Where the provider supports an idempotency key, the relay passes the row's id (unchecked for Azure Communication Services).

3. **Record.** In a second short transaction:
   - **Sent:** status `sent`, `sent_at` set, the lock cleared, and `payload.link_enc` blanked (A9).
   - **Failed:** status `failed`, `last_error` set, the lock cleared, and `next_attempt_at` set for the retry.

   Each attempt, sent or failed, also adds a `notification_deliveries` row.

4. **Wait.** When nothing is due, the relay sleeps for a few seconds, then repeats.

### Retries

| Attempt that failed | Next attempt |
|---|---|
| First | after 1 minute |
| Second | after 5 minutes |
| Third | after 30 minutes |
| Fourth | none: the row stays `failed` with no `next_attempt_at`, and waits for a person |

An outage shorter than about 36 minutes needs no one. Past that, follow [runbooks/stuck-outbox.md](../runbooks/stuck-outbox.md).

### Rules the relay keeps

- `last_error` holds the error class and the provider's code only. Never an address, a name or message text.
- Never log a payload, an address or a link.
- The relay changes only status columns and the blanked link. It never changes what a message says.
- Two relays running together send a queued email once, not twice. A test in `tests/worker/` proves it.

## Scheduled jobs

Every job is registered in `src/giv/worker/jobs/registry.py`, with:

- its name;
- its cron schedule, in UTC;
- its service purpose;
- a repeat-safety note: what happens if it runs twice or stops half-way;
- its section in [runbooks/jobs.md](../runbooks/jobs.md).

The registry test fails if any of these is missing, and `docs/generated/jobs.md` lists them all. In Azure each job runs as a Container Apps job with a cron trigger, as `giv-job <name>` (unchecked until hosting is confirmed, open question 6).

To add a job: `uv run poe new-job <name> --schedule "<cron>" --purpose <purpose>`. It writes the job file with its `JobSpec`, the registry entry, a test file with failing stubs and a runbook section; then fill in each TODO. Steps: [add-job.md](../agents/add-job.md).

### The first job: audit_partitions

- It creates the monthly partitions of `giv.audit_log` for the coming months, by calling the team's function `giv.ensure_month_partition`.
- It runs at 03:00 UTC on the 20th of each month, so next month's partition exists before the month starts. Rows for a month with no partition land in `audit_log_default`. Once a month has rows there, PostgreSQL refuses to create that month's partition until the rows are moved.
- It needs [db/proposed/0002_partition_function_for_service.sql](../../db/proposed/0002_partition_function_for_service.sql). `giv_service` has no CREATE right on schema `giv`, so the job fails under the service key until the database owner accepts that proposal.
