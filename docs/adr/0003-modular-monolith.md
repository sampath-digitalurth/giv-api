---
id: ADR-0003
title: One deployable, with one module per requirement area
status: Proposed
date: 2026-12-23
---

# ADR-0003: One deployable, with one module per requirement area

## Context and problem

The first slice has 19 sub-features in five requirement areas, one PostgreSQL schema and one API lane. We need a structure where each sub-feature lands in one place, and where boundaries stay clean as many agent sessions add code.

## Decision drivers

- Each sub-feature lands in one folder.
- Boundaries are checked by machine, not by memory.
- One thing to deploy, one database to run.

## Considered options

1. One deployable, with one module per requirement area, layered inside.
2. A separate service per area.
3. Folders by layer: all routers together, all services together.

## Decision outcome

Chosen: option 1.

- The modules are accounts (ACC), onboarding (ONB), circles (CIR), home (HOME) and notifications (NOT), under `src/giv/modules/`.
- Every module has the same files: `router.py` (HTTP only), `schemas.py`, `service.py` (rules, one transaction per use case), `repository.py` (SQL, plain records), `models.py`, `errors.py`, `public.py`, `AGENTS.md` and `CLAUDE.md`.
- Modules use one another only through `public.py`.
- Only `giv.core.db` opens database sessions. Only the worker imports the email and push adapters.

Option 2 was rejected: one change often spans areas in one transaction (an invitation touches circles and notifications), and row-level security works best in one place. Option 3 was rejected: a single feature would spread across many folders.

## Consequences

Good:

- A feature's code, tests and notes sit together, and `uv run poe new-module` and `uv run poe new-endpoint` give every module the same shape.
- The code can split along module lines later, if scale ever needs it.

Bad:

- The `public.py` boundary needs discipline, so it is checked by machine.
- Some tables, such as `users`, are used by more than one module. Each module maps only the tables and columns it uses, and the schema contract test checks every mapping against the database.

## Confirmation

- import-linter contracts in `pyproject.toml`.
- `tests/architecture/test_layers.py`.
- `tests/contract/test_schema_contract.py`.

## More information

- Layer rules in plain words: [conventions/code.md](../conventions/code.md).
