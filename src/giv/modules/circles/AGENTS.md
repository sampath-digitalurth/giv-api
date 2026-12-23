# Module: circles

Status: not built. Write the spec first: `uv run poe new-spec CIR-04 --title "Invite a caregiver by email"`.

## What it owns

| Sub-feature | Server part (expected) |
| --- | --- |
| CIR-01 Care circle foundations | Create and list circles; "my circles" for Home |
| CIR-02 Profile of the person you care for | Read and edit the profile, conditions |
| CIR-03 Roles and permissions | Roles are data; per-member permission changes |
| CIR-04 Invite a caregiver by email | Create, resend and revoke invitations; queue the email |
| CIR-05 Invitee joins with own login | Look up and accept an invitation |

Tables: `care_recipients`, `care_circles`, `circle_roles`, `permissions`,
`role_default_permissions`, `circle_memberships`, `membership_permissions`,
`circle_invitations`, `conditions`, `care_recipient_conditions`.

## Rules for this module

- Every call runs with the app key; row-level security decides what the caller sees.
  A circle or row the caller may not see is 404, never 403 (`get_visible_or_404`).
- Every route with `{circle_id}` needs a test named `test_<operation>_outsider_gets_404`.
- Filter archived and soft-deleted circles out of every circle query (A4).
- Edits send `If-Match`; `updated_at` is the version: 412 on a mismatch, 428 when missing (A5).
- Invitations (A8): insert with `expires_at` seven days on and `send_count` 1, in one
  transaction with the outbox row. Before a new invite to the same email, mark that
  circle's expired one expired. Lists filter on `expires_at`, so reading writes nothing.
- The invite link (A9): only the token's hash is stored; the token travels in request
  bodies, never in URLs. The link goes into the payload encrypted (`LinkCipher`).
- Looking up and accepting an invitation before the invitee is a member uses the service
  key, purposes `invitation_lookup`, `invitation_accept`, `invitation_mark_expired` (A1).
- Profiles that show conditions are health data: mark the route `phi=True` and write a
  read row with `record_read` (A10). Permission changes write `record_permission_change`.
- Roles are rows of `circle_roles`; use `RoleCode`, never string literals.
- A row's circle and person must belong together (C2); one current primary per circle (C3).
- Never DELETE: soft delete with `deleted_at`, or end a membership with its status.

## Files

`uv run poe new-endpoint circles <name> ...` creates router.py, schemas.py, service.py,
repository.py and models.py on first use. Already here: `errors.py`, `public.py`.
