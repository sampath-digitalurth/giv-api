# Runbooks

What to do when something breaks, or when a routine task comes round. Each runbook is short and follows the same order: when to use it, what to look at, what to do, and what to write down afterwards.

| Runbook | Use it when |
|---|---|
| [deploy.md](deploy.md) | Releasing a new version |
| [rollback.md](rollback.md) | A release misbehaves and you need the last good version back |
| [stuck-outbox.md](stuck-outbox.md) | Emails are not going out, or failed rows are piling up |
| [key-rotation.md](key-rotation.md) | A key or secret is due for rotation, or may have leaked |
| [incident.md](incident.md) | Health data or a token may have leaked, or someone saw data they should not |
| [jobs.md](jobs.md) | A scheduled job failed, or you are adding one |

## Keeping them true

- The API lead checks every runbook at each release.
- After each incident, the runbook that applied gains a line about what was learnt, in the same pull request as the fix.
- Deployment details stay generic until hosting is confirmed (open question 6). Azure steps marked unchecked have not been tried yet.

## Ground rules for every runbook

- Never copy health data, tokens or email addresses into a ticket, a chat or a note. Use ids, counts and times.
- When you run SQL by hand, select only the columns you need, never payloads or addresses.
- Any write by hand under the service key needs the API lead's approval and a note in the incident or the pull request.
