# db/schema: the team's SQL, copied byte for byte

The database belongs to the team's SQL (ADR-0004). This folder holds an exact copy, so
the API, the tests and local runs build the same database. Nobody edits these files here:
the Claude Code hook refuses edits, and `uv run poe checks` compares every file with its
SHA-256 sum in `manifest.toml`.

| | |
| --- | --- |
| Source | the team's db_schema folder |
| Version | 1.0 (21 Dec 2026) |
| Copied | 23 Dec 2026 |

## What each file holds

| File | Holds | Run by the loader |
| --- | --- | --- |
| `000_extensions.sql` | Extensions, schema `giv`, the roles `giv_app`, `giv_service`, `giv_migrator`, `giv.current_user_id()` | Yes, as superuser |
| `001_sprint1.sql` | Sprint 1 tables, triggers, reference rows, access helper functions | Yes, as `giv_migrator` |
| `001a_sprint1_seed.sql` | Seed rows: surveys, Home flags, `bottom_tabs`, the invite email template | Yes, once it arrives |
| `002_sprint2.sql` to `005_phase2.sql` | Later sprints and Phase 2 | Not yet |
| `full_schema.sql` | Everything in one file, for reading | No |
| `rls_policies.sql` | Row-level security and grants for every table; safe to run again | Yes, as `giv_migrator` |

The order the loader runs is `run` in `manifest.toml`.

## When the team sends a new version

Follow `docs/agents/sync-schema.md`. In short:

```
uv run poe sync-schema --from <folder with the new files> --version <x.y>
uv run poe verify
```

The sync copies the files, rewrites `manifest.toml` and lists what changed. Then update the
mappings (`models.py`), the enum copies in `giv.core.types` and the specs that the change
touches. `tests/contract/test_schema_contract.py` shows what no longer matches.

## Changes we want

Never here. Write them in `db/proposed/` and send them to the team.
