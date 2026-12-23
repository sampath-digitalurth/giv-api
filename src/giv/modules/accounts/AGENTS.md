# Module: accounts

Status: not built. Write the spec first: `uv run poe new-spec ACC-02 --title "Sign up"`.

## What it owns

| Sub-feature | Server part (expected) |
| --- | --- |
| ACC-01 Welcome screen | Welcome text from configuration, through GET /v1/config (home) once its keys are known |
| ACC-02 Sign up | Create the user and identity rows after the first sign-in |
| ACC-03 Sign in and sign out | Device row per install; sign-out clears only the phone |

Tables: `users`, `user_identities`, `user_devices`, `consent_records`, `user_settings`,
`account_deletion_requests`.

## Rules for this module

- Sign-up runs with the service key, purpose `sign_up` (A1), because the app key cannot
  create users. Ask for `VerifiedClaims`, not `CurrentUser`: the user does not exist yet.
- Two first calls at once: the second hits a unique key. Roll back and read again (A3). If
  the sign-in service holds the account but giv has no user yet, the next sign-in finishes
  sign-up through the same call.
- Sign-up sends the phone's time zone; never default to UTC (C5). Check it with `TimeZoneName`.
- One device row per install of the app, per account (C7): update it at each sign-in.
- Accounts are scrubbed, never deleted (C6). The deletion job uses purpose `account_deletion_job`.
- Emails are `citext`: let the database compare them; never lower-case to match.
- After sign-up creates the user, call `set_acting_user(session, user_id)` so the audit rows
  name them.

## Files

`uv run poe new-endpoint accounts <name> ...` creates router.py, schemas.py, service.py,
repository.py and models.py on first use. Already here: `errors.py`, `public.py`.
