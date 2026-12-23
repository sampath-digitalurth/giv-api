---
paths:
  - "src/**/*.py"
---

# Python code in src/

The full rules are in `docs/conventions/`. These matter most while editing:

- Layers: routers handle HTTP only; services hold the rules and own one transaction per use case; repositories hold the SQL and return plain records.
- Modules use one another only through `public.py`. Only `src/giv/core/db/` opens database sessions or sets `app.user_id`.
- The app key by default: `async with db.app(user.user_id) as session:`. The service key only as `db.service(ServicePurpose.X)`, with a purpose listed in `docs/architecture/data-access.md`.
- Never make ids or timestamps for stored values in Python: no `uuid4()` and no clock reads. The database makes them.
- Datetimes are timezone-aware UTC. Time zones are IANA names, checked through `giv.core.time`.
- Allowed values come from the StrEnum copies in `giv.core.types`, never from string literals.
- Errors: raise the `giv.core.errors` types or the module's `errors.py`. A row the caller may not see is `NotFound` (404), never 403.
- Edits need If-Match through `giv.core.concurrency`: 412 on a mismatch, 428 when missing.
- Messages go to the outbox in the same transaction: `await enqueue_email(session, ...)`. The API never calls the email or push adapters.
- Calls that show health data are marked `phi=True` in `meta(...)` and write a read audit row with `record_read`.
- Every route has `openapi_extra=meta(requirements=[...])`.
- Logs carry ids and counts only. Keep names, emails, tokens and health details out; wrap such values in the `Sensitive` marker.
- Never DELETE user data: soft delete or scrub (C6).
- Full type hints; mypy runs in strict mode. No `# type: ignore` or `# noqa` without a reason on the same line.
- After a change, run `uv run poe verify-fast`.
