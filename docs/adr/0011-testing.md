---
id: ADR-0011
title: pytest against a real PostgreSQL 16, with tests tagged by requirement
status: Proposed
date: 2026-12-23
---

# ADR-0011: pytest against a real PostgreSQL 16, with tests tagged by requirement

## Context and problem

The most important rules here live in the database: row-level security, CHECK lists, unique keys and triggers. A mocked database would pass tests that production fails. We also need to prove, for every acceptance criterion, which test covers it.

## Decision drivers

- Row-level security can only be proven on a real database.
- Every acceptance criterion maps to at least one test.
- Fast tests run after every edit; slow ones run before merge and at night.

## Considered options

1. pytest, with Testcontainers starting PostgreSQL 16 with pgvector for database tests; Hypothesis for fuzzing and properties.
2. pytest with SQLite or a mocked session for speed.
3. A shared test database that everyone uses.

## Decision outcome

Chosen: option 1.

- Database tests start PostgreSQL 16 with pgvector through Testcontainers (image `pgvector/pgvector:pg16`, unchecked), or use an existing database named in `GIV_TEST_DATABASE_URL`.
- Each run loads the team's scripts from `db/schema/` in run order, adds login roles for the two keys, and loads the made-up sample families from `db/fixtures/`.
- Markers: `req` ties a test to a criterion (`@pytest.mark.req("AC-HOME-06.1")`), `bug` ties it to a bug, `db` marks tests that need PostgreSQL, and `fuzz` marks long fuzzing.
- Commands: `uv run poe test-fast` (no database), `uv run poe test-db`, `uv run poe test-fuzz` (nightly) and `uv run poe test` (all).
- Hypothesis fuzzes the calls through the real app (`tests/contract/test_fuzz.py`, nightly) and tests properties such as the tab and version rules (unchecked against its latest version).
- Schemathesis, which fuzzes every call from the contract itself, is a later step: add it once its version 4 interface and its handling of the app's startup are checked.

Option 2 would pass tests that production fails. Option 3 makes tests depend on each other and on shared state.

## Consequences

Good:

- A green run proves the rules on the same schema production runs.
- The traceability page shows each criterion next to its passing tests.

Bad:

- Database tests need Docker or a local PostgreSQL 16 with pgvector.
- They are slower, so the Stop hook runs only the fast subset.

## Confirmation

- `poe checks: traceability`: a criterion in an active spec with no test, or a tag that names no criterion, fails the build.
- CI runs `uv run poe verify`, which includes the database tests.

## More information

- Test conventions: [conventions/tests.md](../conventions/tests.md).
