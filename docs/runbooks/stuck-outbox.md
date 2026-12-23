# Stuck outbox

Use this when emails are not going out: the outbox backlog grows, or rows sit in `failed` with no next attempt.

The relay retries each email after 1, 5 and 30 minutes. A row whose fourth attempt fails stays `failed` with no `next_attempt_at`, and waits for a person. An outage shorter than about 36 minutes needs nothing from you. How the relay works: [architecture/worker.md](../architecture/worker.md).

## Look

Use read access approved by the API lead. Select only the columns below: never `payload`, `recipient_email` or `recipient_user_id`, and never copy rows into a ticket or chat.

```sql
-- Backlog by status
SELECT status, count(*)
FROM giv.notification_outbox
GROUP BY status;

-- Terminal failures: failed, with no next attempt
SELECT id, template_code, attempts, last_error, created_at
FROM giv.notification_outbox
WHERE status = 'failed' AND next_attempt_at IS NULL
ORDER BY created_at;

-- Rows held by a worker for over 10 minutes (the relay reclaims these by itself)
SELECT id, locked_by, locked_at, attempts
FROM giv.notification_outbox
WHERE status = 'processing' AND locked_at < now() - interval '10 minutes';
```

## Diagnose

- **Pending rows grow and none is processing:** the relay is not running. Check the `giv-worker` container: is it running, how many replicas, and do its start-up logs show a settings or login error?
- **Many failures with provider error codes:** the email service is down or refusing. Check Azure Communication Services health and quotas (unchecked), then let the retries work.
- **Terminal failures for one template only:** a template or payload bug. Fix the bug first, then requeue.
- **Processing rows that are never reclaimed:** the relay crashes in a loop. Read the worker's logs by relay name.

## Requeue terminal failures

Only once the cause is fixed. A requeue is a write under the service key, so it needs the API lead's approval and a note in the incident or pull request.

```sql
UPDATE giv.notification_outbox
SET status = 'pending',
    attempts = 0,
    next_attempt_at = NULL,
    scheduled_for = now(),
    last_error = NULL
WHERE status = 'failed'
  AND next_attempt_at IS NULL
  AND id IN ('<id 1>', '<id 2>');
```

An invitation email that waited too long may carry an expired invite: invites expire seven days after sending (A8). Set such rows to `cancelled` instead, and let the sender invite again.

## Afterwards

If an outage outlasted the last retry, add a line here about what you learnt.
