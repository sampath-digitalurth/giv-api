---
paths:
  - "tests/**/*.py"
---

# Tests

The full rules are in `docs/conventions/`. These matter most while writing tests:

- Write the test first and see it fail before writing the code.
- Tag each test with the criterion or statement it proves: `@pytest.mark.req("AC-HOME-06.1")`. A bug test also carries `@pytest.mark.bug("<issue>")`.
- A tag must name a criterion or statement that exists in a spec, or the traceability check fails.
- Mark tests that need PostgreSQL with `@pytest.mark.db`, and long fuzzing with `@pytest.mark.fuzz`.
- Folders: `tests/unit/` for pure logic, `tests/api/<module>/` for calls, `tests/integration/` for database behaviour, `tests/worker/` for jobs and the relay, plus `tests/contract/`, `tests/architecture/` and `tests/security/`.
- The generic tests already cover outsider 404, If-Match on edits, the read audit for health-data calls, sensitive parameters and logs for every route. Do not copy them.
- Row-level security is proven only on a real database: never mock the database to test access.
- Made-up data only: `example.test` emails, sample names, no real health details.
- Never weaken a test to make it pass: no removed asserts, and no skip or `xfail` without a reason and an issue.
- Test behaviour, not internals.
- Run `uv run poe test-fast`, and `uv run poe test-db` for database tests.
