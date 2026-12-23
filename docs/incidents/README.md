# Incident notes

One note per security or privacy incident, written within a week of it starting. How to handle the incident itself: [runbooks/incident.md](../runbooks/incident.md).

## File name

`YYYY-MM-DD-slug.md`, dated the day the incident started. For example: `2027-01-15-invite-token-in-log.md`.

## What a note never holds

Health data, tokens, email addresses or names. Use ids, counts, times and roles.

## What a note holds

Copy this:

```markdown
# Short title

- Date: YYYY-MM-DD
- Status: Open or Closed
- PHI exposed: Yes, No or Unknown. If yes: how many people, and which kinds of data. No names.
- Found by: a check, a person, or a user report

## What happened

Two or three sentences.

## Timeline (UTC)

- HH:MM what happened, and who (by role) did what.

## Cause

The root cause, not only the trigger.

## Fix

The pull request that fixed it, and what it changed.

## The test that would have caught it

The test added with the fix, and where it lives.

## Follow-ups

Runbook, convention or check changes, each with its pull request.
```
