---
id: ADR-0012
title: uv, ruff, mypy strict, import-linter, pre-commit and poe tasks
status: Proposed
date: 2026-12-23
---

# ADR-0012: uv, ruff, mypy strict, import-linter, pre-commit and poe tasks

## Context and problem

People and agents work on Windows, macOS and Linux, and CI runs on Linux. Each needs the same commands with the same results, fast enough to run after every edit.

## Decision drivers

- One fast toolchain, one command per task, on every machine and in CI.
- Exact, locked versions of everything.
- Mistakes caught seconds after they are made.

## Considered options

1. uv with a lock file; ruff for formatting and linting; mypy in strict mode; import-linter for boundaries; pre-commit; poe tasks in `pyproject.toml`.
2. pip with requirements files, black, flake8 and isort, and a Makefile.
3. Poetry, with shell scripts for tasks.

## Decision outcome

Chosen: option 1.

- **uv** installs Python and every library from `uv.lock`. Adding a library: `uv add <name>`, plus a row in [dependencies.md](../architecture/dependencies.md).
- **ruff** formats and lints, including the DTZ rules that reject naive datetimes.
- **mypy** checks types in strict mode.
- **import-linter** checks the boundaries between packages.
- **pre-commit** runs the fast checks before each commit.
- **poe** gives every task one name: `uv run poe verify` runs everything CI runs, `uv run poe verify-fast` the quick subset the hooks run, `uv run poe docs` rebuilds the generated pages and the contract.

Option 2 needs a Makefile, which does not run the same way on Windows. Option 3 is slower and needs extra scripts.

## Consequences

Good:

- One command per task, the same on Windows, Linux and CI.
- Fast enough to run after each edit.

Bad:

- Everyone needs uv installed; it brings Python 3.14 itself.
- Tool support for Python 3.14 is unchecked until step 1 of the build.

## Confirmation

- CI runs `uv run poe verify`, which runs every tool above.
- `poe checks: dependencies` compares `pyproject.toml` with the dependency register.
- `poe checks: agents-md` fails if AGENTS.md names a command that no longer exists.

## More information

- Command list: [CONTRIBUTING.md](../../CONTRIBUTING.md).
