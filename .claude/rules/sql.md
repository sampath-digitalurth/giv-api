---
paths:
  - "src/giv/**/repository.py"
  - "src/giv/worker/**/*.py"
---

# SQL in repositories and the worker

The full rules are in `docs/conventions/`. These matter most while writing SQL:

- Use SQLAlchemy expressions, or `text()` with bound parameters. Never build SQL with f-strings, `%` or `.format()`.
- Name tables with their schema: `giv.<table>`.
- Use only tables and columns that exist in `db/schema/`. Anything new goes to `db/proposed/`, as `docs/agents/sync-schema.md` says.
- Let the database make ids and timestamps (`gen_random_uuid()`, `now()`), and read them back with `RETURNING`.
- Never DELETE user data. Soft delete with `deleted_at`, or scrub (C6). Only the purge job's allow-list may delete.
- Filter archived and soft-deleted circles out of every circle query (A4).
- Never run `SET app.user_id` or `set_config`. `giv.core.db` sets it at the start of every transaction.
- A row the caller may not see is a 404: use the `get_visible_or_404` helper.
- Unique keys make writes repeat-safe. On a clash, do what `design.md` says, usually read the existing row and carry on (A3, C8).
- Emails are `citext`: let the database compare them, and never lower-case them in Python to match.
- Return plain records, never ORM objects or HTTP types.
- Worker: claim rows with `FOR UPDATE SKIP LOCKED` in a short transaction, and never hold a lock while calling an outside service.
- Worker: write `last_error` and log lines without personal data; ids and counts only.
