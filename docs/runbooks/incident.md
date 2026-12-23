# Security or privacy incident

Use this when health data or a token may have leaked, when someone saw data they should not, or when a check finds such a leak after merge. All health data counts as PHI. Which privacy law applies is open question 7; until it is answered, follow the strictest reading.

## First hour

1. **Contain.** Stop the leak first, before a full diagnosis: roll back ([rollback.md](rollback.md)), switch the feature off with its flag, or rotate the exposed key ([key-rotation.md](key-rotation.md)).
2. **Tell the API lead** through the team's private channel. Never put health data, tokens or email addresses in the message, a ticket or a chat. Refer to ids, counts and times only.
3. **Keep evidence.** Note the times, request ids and commit hashes. Do not copy logs that hold the leaked data; restrict access to them instead.
4. **Size it.** Decide whether health data left the system, and for how many people (counts, not names). The API lead decides who must be told; the legal duty depends on open question 7.

## Within a week

5. **Write the incident note** in `docs/incidents/`, named `YYYY-MM-DD-slug.md`. The format is in [incidents/README.md](../incidents/README.md).
6. **Add a test** that would have caught it, in the same pull request as the fix.
7. **Close the gap:** update the convention, check or runbook that should have stopped it.
8. **Review:** the privacy-reviewer subagent and a person review the fix.

## Never

- Never delete audit rows or logs to tidy up after an incident.
- Never test a fix against real people's data.
- Never discuss the details in a shared channel.
