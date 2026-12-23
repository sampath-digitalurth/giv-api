# Test conventions

Tests prove that the code meets each acceptance criterion and keeps each rule. They are written first.

## Rules

| Rule | Check |
|---|---|
| Every acceptance criterion of a spec In progress or Done has at least one test tagged @pytest.mark.req | `poe checks: traceability` |
| A req tag names a criterion that exists in a spec | `poe checks: traceability` |
| Markers are registered (req, bug, db, fuzz) and an unknown marker fails | `pytest strict markers` |
| Every circle call has the outsider test: a stranger gets 404 | `tests/security/test_outsider_gets_404.py` |
| Every edit call has the If-Match test: 428 without the header, 412 when stale | `tests/api/test_edit_calls_need_if_match.py` |
| The contract snapshot changes only together with a regenerated contract | `tests/contract/test_openapi_snapshot.py` |
| Tests come first: the failing tests land before the code that makes them pass | `Review item` |
| A bug fix starts with a test tagged @pytest.mark.bug that fails before the fix | `Review item` |
| Tests that need PostgreSQL carry @pytest.mark.db; long fuzzing carries @pytest.mark.fuzz | `Review item` |
| Row-level security is tested on a real PostgreSQL 16 with pgvector, never mocked | `Review item` |
| Only made-up data, from db/fixtures or built in the test; never real people's data | `Review item` |
| Tests do not sleep, and do not depend on each other or on their order | `Review item` |

## Where tests live

- `tests/unit/`: pure code, no database.
- `tests/integration/`: database sessions, row-level security, repositories.
- `tests/api/`: calls through the app, one folder per module.
- `tests/worker/`: the relay and the jobs.
- `tests/contract/`: the OpenAPI snapshot, the schema contract and fuzzing.
- `tests/architecture/`: layer rules, banned patterns and service purposes.
- `tests/security/`: outsiders see nothing; no health data in logs or URLs; PHI calls are audited.

## Markers

```python
@pytest.mark.req("AC-HOME-06.1")   # proves an acceptance criterion
@pytest.mark.bug("GH-123")         # reproduces a bug; stays for good
@pytest.mark.db                    # needs PostgreSQL
@pytest.mark.fuzz                  # long fuzzing, run at night
```

A test may carry several `req` tags. A spec's criteria marked as for the mobile lane need no API test.

## Running tests

- `uv run poe test-fast`: no database; the Stop hook runs this subset.
- `uv run poe test-db`: tests marked `db`.
- `uv run poe test-fuzz`: long fuzzing; CI runs it every night.
- `uv run poe test`: everything.

## The test database

- Database tests start PostgreSQL 16 with pgvector through Testcontainers, so they need Docker. Or point `GIV_TEST_DATABASE_URL` at an existing PostgreSQL 16 with pgvector.
- Each run loads the team's scripts from `db/schema/` in run order, adds login roles for the app key and the service key, then loads the sample families from `db/fixtures/`.
- Tests run as the app key, with a real `app.user_id`, exactly as the API does.

## Templates to copy

- **Outsider test:** a user in no circle calls each circle route with a real circle's id and gets 404, never 403 and never data.
- **If-Match test:** each edit call gets 428 without `If-Match`, and 412 with a stale one.
- **Log test:** plant marked values in a request, then assert that none reaches a log line.

The generic tests in `tests/security/` and `tests/api/test_edit_calls_need_if_match.py` run over every route, so a new call gets these checks without new code; `uv run poe new-endpoint` adds failing stubs for the call's own criteria. For a test of your own, copy the shape from the files named in the Rules table.
