---
id: ADR-0004
title: The team's SQL scripts are the schema
status: Proposed
date: 2026-12-23
---

# ADR-0004: The team's SQL scripts are the schema

## Context and problem

The team's database scripts, version 1.0 of 21 Dec 2026, define every table, rule, role and row-level security policy in schema `giv`. The team's README makes the SQL the authority on names. After Sprint 1, migrations may only add, never knock down. If this repository generated its own migrations, there would be two sources of truth.

## Decision drivers

- One authority for names and rules.
- Tests must run against exactly what production runs.
- Our needs must reach the database owner as requests, never as quiet edits.

## Considered options

1. Keep a synced, read-only copy of the team's scripts in `db/schema/`, with checksums, and test against it.
2. Generate migrations from ORM models, for example with Alembic autogenerate.
3. Read the team's folder directly at test time.

## Decision outcome

Chosen: option 1.

- `uv run poe sync-schema` copies the team's scripts into `db/schema/` and records their checksums. `db/schema/SOURCE.md` says where they came from and which version they are.
- The test harness runs them on PostgreSQL 16, in order: `000_extensions.sql`, `001_sprint1.sql`, `001a_sprint1_seed.sql` and `rls_policies.sql`. Later scripts join the run order in their sprint.
- Our change requests go to `db/proposed/`, with an issue for the database owner. Nothing in `src/` relies on a proposal until the owner merges it.

Option 2 was rejected because it makes a second authority for names. Option 3 was rejected because it leaves no history and no checksum, so a silent change would go unnoticed.

## Consequences

Good:

- Names in the code match the database, and drift shows up as a failing test.
- Schema changes stay with their owner, who reviews each one.

Bad:

- We wait for the database owner when we need a change.
- The seed script `001a_sprint1_seed.sql` is not in our local copy yet, so step 2 of the build needs it from the database owner.

## Confirmation

- A hook blocks edits to `db/schema/`.
- `poe checks: schema-checksums`.
- `tests/contract/test_schema_contract.py`: every mapped table and column exists, and every StrEnum matches its CHECK list.

## More information

- Open question 3: who runs the scripts on shared environments, and how? Default: a pipeline step runs them as `giv_migrator`, and the database owner approves each run.
- How proposals work: `db/proposed/README.md`.
