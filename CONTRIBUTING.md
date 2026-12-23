# Contributing

How a change flows here, for people and coding agents alike. The same checks run for everyone. Agents also read [AGENTS.md](AGENTS.md) first.

## Set up

You need uv, which installs Python 3.14 itself. For database tests you also need Docker, or a PostgreSQL 16 with pgvector named in `GIV_TEST_DATABASE_URL`.

```text
uv sync
uv run pre-commit install
uv run poe docs
uv run poe verify
```

For a local database: `uv run poe db-up`, then `uv run poe db-reset`. Then `uv run poe serve` runs the API, `uv run poe worker` runs the relay, and `uv run poe token` prints a sign-in token from the local stand-in issuer.

## How a change flows

1. **Spec.** Every change starts from a spec task in `docs/specs/<ID>-<slug>/tasks.md`, a bug issue, or an ADR. A new sub-feature starts with `uv run poe new-spec`; agents use `/implement-feature <ID>`.
2. **Tests first.** Tag each test with the criterion it proves, such as `@pytest.mark.req("AC-HOME-06.1")`, or with its bug. Run them and watch them fail.
3. **Code.** Scaffold with `uv run poe new-endpoint`, `uv run poe new-job` or `uv run poe new-module`, then fill in until the tests pass.
4. **Documents.** `uv run poe docs` rebuilds the contract and the generated pages. Update any architecture note, runbook or convention the change touches, and tick `tasks.md`.
5. **Verify.** `uv run poe verify` runs everything CI runs. `uv run poe verify-fast` is the quick subset.
6. **Pull request.** Fill in the template: requirement IDs, health-data impact and document impact. If it touches `src/`, add a note in `changes/` (format in `changes/README.md`).

Every change updates the code, its tests and its documents in the same pull request.

## Branches and commits

- Branches: `feat/<ID>-slug`, `fix/<issue>-slug`, `docs/<slug>`, `chore/<slug>`.
- Commits follow Conventional Commits, such as `feat(circles): create invitations (CIR-04)`.
- One spec task per pull request where possible. Pull requests are squash-merged.
- Nobody pushes to main. Agents commit to feature branches and open pull requests; people merge (open question 5).

More: [docs/conventions/git.md](docs/conventions/git.md).

## Who approves what

| Path | Agents may edit | Approval needed |
|---|---|---|
| `src/giv/modules/`, `tests/`, `docs/specs/` | Yes | Any reviewer |
| `src/giv/core/db/`, `core/auth/`, `core/crypto.py`, `core/audit.py` | Yes | API lead |
| `pyproject.toml`, `uv.lock` | Yes; a new library needs a register entry | API lead |
| `contracts/openapi.json` | Only by regenerating | API lead and one mobile reviewer |
| `docs/generated/` | Only by regenerating | None: CI rebuilds and compares |
| `docs/adr/` | New drafts only | API lead; an accepted record changes only through a new one |
| `db/schema/` | No: a hook blocks it | Database owner, through `uv run poe sync-schema` |
| `AGENTS.md`, `CLAUDE.md`, `.claude/`, `.github/`, `.pre-commit-config.yaml` | No: a hook blocks it | A person, reviewed by the API lead |

People own the guardrails. Agents may propose changes to them, but never merge them alone.

## Commands

| Command | What it does |
|---|---|
| `uv run poe verify` | Everything CI runs |
| `uv run poe verify-fast` | The quick subset the hooks run |
| `uv run poe docs` | Rebuild the generated pages and the contract |
| `uv run poe docs-check` | Fail if a generated page or the contract is stale |
| `uv run poe checks` | Traceability, spec versions, tasks, dependencies, changes, links and more |
| `uv run poe fmt`, `lint`, `typecheck`, `layers` | Format, lint, type check, layer rules |
| `uv run poe test-fast`, `test-db`, `test-fuzz`, `test` | Tests: no database, database, long fuzzing, all |
| `uv run poe new-spec`, `new-endpoint`, `new-job`, `new-module`, `new-adr` | Scaffold from `tools/templates/` |
| `uv run poe sync-schema` | Take a new version of the team's SQL |
| `uv run poe release-notes` | Build `CHANGELOG.md` from `changes/` |
