---
id: ADR-0005
title: Row-level security with two database keys
status: Proposed
date: 2026-12-23
---

# ADR-0005: Row-level security with two database keys

## Context and problem

The team's design puts row-level security on every table. The API connects as `giv_app` and tells the database who is asking by setting `app.user_id`; workers connect as `giv_service`; `giv_migrator` owns the objects. We must use these roles so that a bug in our code cannot show one family's data to another.

## Decision drivers

- The database, not the code, decides who sees which rows.
- A user setting must never leak to the next request on a pooled connection.
- Every use of the powerful key must have a stated reason.

## Considered options

1. Row-level security, with the app key for user requests and the service key for named purposes only.
2. One powerful login, with permission checks in code.
3. A database login per person.

## Decision outcome

Chosen: option 1.

- **App key.** Every user request runs under `giv_app`, in a transaction that first runs `SELECT set_config('app.user_id', :id, true)`. The `true` makes the setting transaction-local, so it cannot leak between pooled connections. Only `giv.core.db` sets it.
- **Service key.** `giv_service` passes the filters, so it serves only the named purposes in [data-access.md](../architecture/data-access.md), taken from rule A1: sign-up, the identity lookup at each sign-in, invitation steps before and at joining, the deletion job and the workers. A service session cannot be opened without a purpose. A job that acts for a person also sets `app.user_id`, so the audit row names them.
- **Migrator.** `giv_migrator` runs the team's scripts and is never used by the API or the worker.
- **Login roles.** The team's scripts create the three roles without logins. Each environment adds a login role that is a member of `giv_app` or `giv_service`. The test harness does the same.

Option 2 was rejected: one missed check in code would expose data. Option 3 was rejected: it does not fit a mobile app with many users and a connection pool.

## Consequences

Good:

- One guard covers every query, including ones written later by agents.
- A row the caller may not see simply is not there, which gives the 404-not-403 habit for free.

Bad:

- The identity lookup needs the service key, because the app key cannot read `user_identities` before it knows the user.
- Some everyday member writes, such as an invitee's relationship and the last-viewed stamp, need the service key or a small database function (R6). The team decides.

## Confirmation

- `mypy strict`: a service session needs a `ServicePurpose`.
- `tests/architecture/test_banned_patterns.py`: nothing outside `giv.core.db` sets `app.user_id` or opens a session.
- An integration test: a pooled connection carries no user into the next request.
- `tests/security/test_outsider_gets_404.py`, and the outsider test over every first-slice table.

## More information

- Open question 3 covers who runs the scripts and creates login roles on shared environments.
