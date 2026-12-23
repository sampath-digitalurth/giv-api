# Conventions

How we write code, calls, errors, logs, tests and commits. There is one way to do each thing, and a working example in the code shows it: copy `src/giv/modules/home/` and the `GET /v1/config` call.

| File | Covers |
|---|---|
| [code.md](code.md) | Layers, transactions, time, ids, enums, SQL |
| [api.md](api.md) | Paths, JSON, requirement IDs, If-Match, what never goes in a URL |
| [errors.md](errors.md) | Error codes, statuses, the problem body, database refusals |
| [logging.md](logging.md) | What to log, what never to log, redaction |
| [tests.md](tests.md) | Markers, tests first, templates, the test database |
| [git.md](git.md) | Branches, commits, pull requests, the changes/ note |
| [review-items.md](review-items.md) | Every rule no machine can check, for reviewers |

## How the rules work

- Each file has a `## Rules` table with two columns, `Rule` and `Check`.
- `Check` names the machine check that fails the build when the rule is broken: a lint rule, a type check, a test file or a `poe checks` step. If no machine can check a rule, it says `Review item`, and the rule is also listed in [review-items.md](review-items.md).
- `poe checks: conventions` fails if any rule has an empty `Check` cell.
- When a check is renamed or removed, update the table in the same pull request.

## Changing a convention

1. Write a new ADR: `uv run poe new-adr "Title"`.
2. In the same pull request, change the convention, its lint rule or test, the templates in `tools/templates/`, and AGENTS.md if a golden rule moves.
3. Run `uv run poe verify`.

Agents may propose a convention change in a pull request; a person reviews and merges it.
