# Data access: the two keys

Every query runs through `giv.core.db.Database`, in one of two kinds of transaction
(ADR-0005, rule A1).

| Key | Database role | Opened with | Row-level security |
| --- | --- | --- | --- |
| App key | a login in `giv_app` | `async with db.app(user_id) as session:` | Every row is checked against `app.user_id` |
| Service key | a login in `giv_service` | `async with db.service(ServicePurpose.X) as session:` | The policies let it through: use with care |

The app key is the default. Pass `None` for a signed-out caller: `giv_app` then sees only
rows meant for everyone, such as configuration. Each transaction starts by setting
`app.user_id` with `set_config(..., true)`, so the value ends with the transaction and
never leaks to the next use of a pooled connection.

## Service purposes

The service key may be used only for these purposes. `ServicePurpose` in
`src/giv/core/db/database.py` must list exactly the values in the first column;
`tests/architecture/test_service_purposes.py` checks both, and checks that every
`db.service(...)` call names a `ServicePurpose` member. Adding a purpose needs a row
here, a reason, and a reviewer who owns the data model.

| Purpose | Used by | Why the app key is not enough |
| --- | --- | --- |
| `sign_up` | accounts: the first sign-in (ACC-02) | The user row does not exist yet, and `giv_app` may not insert users |
| `identity_lookup` | `giv.core.auth`: every request with a token not in the cache | Before the lookup there is no `app.user_id`, so `giv_app` sees no identity |
| `invitation_lookup` | circles: opening an invite link (CIR-05) | The invitee is not a member, so the policies hide the invitation |
| `invitation_accept` | circles: accepting an invitation (CIR-05) | The invitee becomes a member in the same transaction; members join only through the service (R3) |
| `invitation_mark_expired` | circles: an opened link that has expired | The invitee may not update the invitation |
| `account_deletion_job` | worker job: scrubbing accounts after the waiting period | Runs for no signed-in user and touches rows across circles |
| `outbox_relay` | worker: claiming, sending and recording messages | Reads every queued row and the templates, which `giv_app` may not read |
| `audit_partition_job` | worker job: next months' audit_log partitions | Creates tables; needs `db/proposed/0002_partition_function_for_service.sql` |

A service transaction that acts for a person also sets the acting user, with
`acting_user_id=` or `set_acting_user(session, user_id)`, so the audit rows name them.

## Rules that go with the keys

- Only `src/giv/core/db/` sets `app.user_id` (`tests/architecture/test_banned_patterns.py`).
- A row the caller may not see is 404, never 403 (`get_visible_or_404`).
- Lists filter archived and soft-deleted circles (A4); nothing deletes user data (C6).
- Outbox and audit inserts under the app key use no `RETURNING`: the policies would hide
  the new row from its writer.
