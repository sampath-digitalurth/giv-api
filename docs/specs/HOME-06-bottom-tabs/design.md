# HOME-06 Bottom tabs: design

## Calls

`GET /v1/config?platform=ios|android|web&appVersion=1.0.0`, operation `get_config`.

- Sign-in optional (`OptionalUser`). No token: the signed-out answer. A bad token: 401, so
  the app refreshes it rather than silently losing a user's own flags.
- 200 body: `{"bottomTabs": ["home"] | null, "flags": {"home_tile_sam": false, ...}}`.
- 422 when `platform` or `appVersion` is missing or malformed.
- `meta(requirements=["HOME-06", "HOME-01"], phi=False, optional_auth=True)`.

The same call carries the Home tile flags (HOME-01.8): one request at launch gives the app
everything it needs to draw Home.

## Tables and keys

| Table | Columns | Access |
| --- | --- | --- |
| `app_config_entries` | `config_key`, `version`, `value`, `effective_from`, `effective_to` | Read with the app key; policy `app_config_entries_p1` lets everyone read |
| `feature_flags` | `flag_key`, `enabled`, `platforms`, `min_app_version` | Read; `feature_flags_p1` |
| `feature_flag_overrides` | `flag_key`, `user_id`, `enabled`, `created_at` | Read; row-level security shows only the caller's own |

The row in effect is the highest `version` with `effective_from <= now()` and
`effective_to` empty or later, by the database clock. The seed file `001a_sprint1_seed.sql`
creates version 1 with `["home"]`.

## Transactions and repeats

One read-only transaction with the app key. Nothing is written, so repeats are harmless.

## Outbox and jobs

None.

## Audit rows

None: configuration is not health data.

## Health data and logging

None in the answer. The access line logs the route template, status and duration.

## Decisions

- A stored value that is not a list of text values is sent as null, never as an error:
  the app falls back to its bundled value (HOME-06.10).
- Unknown tab names pass through unchanged; the app ignores them (HOME-06.11). Filtering on
  the server would hide a tab from an app version that knows it.
- Signed-out callers get the same list (Q-HOME-06-2).
- Flags: a user's newest override beats the global value; then the platform must be listed
  and the app must be at least `min_app_version`. An unreadable `min_app_version` counts as off.

## Test plan

| Criterion or rule | Test |
| --- | --- |
| AC-HOME-06.1 | `tests/api/home/test_get_config.py::test_sprint_one_value_is_home_only` |
| AC-HOME-06.2 | `tests/api/home/test_get_config.py::test_highest_version_in_effect_wins` |
| AC-HOME-06.3 | `tests/api/home/test_get_config.py::test_tab_order_is_kept` |
| AC-HOME-06.8 | `tests/api/home/test_get_config.py::test_no_value_in_effect_returns_null` |
| HOME-06.2 field rule | `tests/unit/home/test_rules.py::test_parse_tab_list_*` and `tests/api/home/test_get_config.py::test_malformed_value_returns_null` |
| HOME-06.11 | `tests/unit/home/test_rules.py::test_unknown_tab_names_pass_through` |
