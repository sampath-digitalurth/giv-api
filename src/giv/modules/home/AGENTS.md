# Module: home

Status: in use. GET /v1/config is the worked example of a finished call: spec, design,
code and tests. Copy its shape for every new call.

## What it owns

| Sub-feature | Server part | Spec |
| --- | --- | --- |
| HOME-06 Bottom tabs | GET /v1/config returns `bottomTabs` | `docs/specs/HOME-06-bottom-tabs/spec.md` |
| HOME-01 Home screen | GET /v1/config returns the tile flags; the circle cards come from the "my circles" call in circles | `docs/specs/HOME-01-home-screen/spec.md` |
| HOME-05 Profile switcher | Later: needs the circles module | none yet |

Tables it reads: `app_config_entries`, `feature_flags`, `feature_flag_overrides`.
It writes none: the seed file and the service role write configuration.

## Rules for this module

- "Now" is the database clock: filter with `func.now()`, never a Python clock.
- `bottom_tabs` is the highest version in effect. A value that is not a list of text
  values is sent as null; the app then uses its bundled value (HOME-06.10).
- Never filter or rename tab names on the server: the app ignores unknown ones (HOME-06.11).
- A user's newest override beats the global flag; platform and `min_app_version` still apply.
- The call answers signed-out callers too (`OptionalUser`), so it must never show anything
  about a person: configuration only.

## Files

`router.py` (HTTP only), `schemas.py`, `service.py` (the rules above), `repository.py`
(SQL), `models.py` (mappings), `errors.py`, `public.py`.

## Tests

- `tests/unit/home/test_rules.py`: the rules, without a database.
- `tests/api/home/test_get_config.py`: the call against PostgreSQL, one test per criterion.

After a change: `uv run poe verify-fast`, then `uv run poe test-db` when Docker is running.
