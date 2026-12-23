# AGENTS.md

Read this first, every session, whatever tool you are. It is short on purpose: each rule links to the check that enforces it, and to the document that explains it. `CLAUDE.md` imports this file; each module folder under `src/giv/modules/` has its own AGENTS.md with that module's tables and rules.

## Mission

giv is a mobile app for family caregivers: the people in a care circle look after one care recipient together. This repository is giv's **API and worker**, one Python codebase with three entry points:

- **the API** (FastAPI) that the phone apps call;
- **the worker**, which sends email and push from the outbox;
- **the scheduled jobs**, one run at a time.

It holds health data. Privacy rules come before speed, convenience and cleverness.

## Golden rules

Each rule names the check that fails when it is broken. Never weaken a check to make it pass.

1. **Work from a spec.** Every change starts from a task in a spec folder under `docs/specs/`, a bug or an ADR. Every test is tagged with the criterion it proves, such as `@pytest.mark.req("AC-HOME-06.1")`, and every call names its requirement IDs in `openapi_extra=meta(requirements=[...])`.
   Check: `uv run poe checks` (traceability).
2. **Keep the layers.** Routers handle HTTP only and call one service function. Services hold the rules. Repositories hold the SQL. Modules meet only through each other's public.py. Only the worker sends email or push; the API puts messages in the outbox (`src/giv/core/outbox.py`).
   Check: `tests/architecture/test_layers.py` and `uv run poe layers`.
3. **Two database keys.** A user's call runs on the app key, `db.app(user_id)`, so row-level security applies. The service key is only for the purposes listed in `docs/architecture/data-access.md`, always named, as in `db.service(ServicePurpose.SIGN_UP)`.
   Check: `uv run poe typecheck` and `tests/architecture/test_service_purposes.py`.
4. **No health data leaks.** Never put health data, names, email addresses or tokens in logs, URLs, error text, push text or email subjects. Wrap such values in `Sensitive` when they must pass through code that might log them.
   Check: `tests/security/test_logs_no_sensitive_values.py` and `tests/security/test_routes_no_sensitive_params.py`.
5. **Audit health reads.** A call that shows health data is marked `phi=True` and writes a read audit row through `giv.core.audit.record_read`.
   Check: `tests/security/test_phi_calls_audited.py`.
6. **Outsiders get 404.** A caller outside the circle gets 404, never 403, and never a hint that the row exists.
   Check: `tests/security/test_outsider_gets_404.py` and `tests/security/test_outsider_sees_nothing.py`.
7. **Edits need If-Match.** Every PUT, PATCH and DELETE takes the ETag: 428 when it is missing, 412 when it is stale.
   Check: `tests/api/test_edit_calls_need_if_match.py`.
8. **The database owns ids, times and deletes.** No `uuid4()`, no clock reads for stored values, no `DELETE FROM` (the purge job's allow-list aside), no f-strings in SQL and no `print()`.
   Check: `tests/architecture/test_banned_patterns.py`.
9. **The schema is the team's.** Never edit `db/schema/`. Map only the tables and columns that exist. Ask for changes with a file in `db/proposed/`.
   Check: `tests/contract/test_schema_contract.py`, `uv run poe checks` (schema checksums) and the protected-paths hook.
10. **Code, tests and documents move together.** Run `uv run poe docs`; never hand-edit the contract in `contracts/` or the pages in `docs/generated/`. Tick the spec's tasks, and add a note in `changes/`.
    Check: `uv run poe docs-check`, `tests/contract/test_openapi_snapshot.py` and `uv run poe checks` (changes, spec tasks).

The full rule list, with a check for each, is in `docs/conventions/`. Rules no machine can check are in `docs/conventions/review-items.md`.

## Commands

All commands are the same on Windows, Linux and CI.

| Command | When |
|---|---|
| `uv run poe verify-fast` | Before you finish: format, lint, types, layers, checks and the tests that need no database |
| `uv run poe verify` | Before a pull request: everything CI runs, including database tests (needs Docker) |
| `uv run poe docs` | After changing a call, error, setting, job, ADR or spec |
| `uv run poe test-fast` | Tests without a database; `uv run poe test-db` for the rest |
| `uv run poe fmt` | Format everything |
| `uv run poe new-spec` | Start a spec folder, such as `uv run poe new-spec CIR-04 --title "Invite by email"` |
| `uv run poe new-endpoint` | Add a call, with failing test stubs for its criteria |
| `uv run poe new-module` | Add a module in the agreed shape |
| `uv run poe new-job` | Add a scheduled job, its test stub and its runbook section |
| `uv run poe new-adr` | Draft a decision record |
| `uv run poe db-up` | Start the local PostgreSQL; then `uv run poe db-reset` builds it |
| `uv run poe serve` | Run the API locally; `uv run poe token` prints a stand-in sign-in token |

Every task is listed in `pyproject.toml`, with a one-line help.

## Map

| Path | What lives there |
|---|---|
| `src/giv/api/` | The FastAPI app: the app factory, error handlers, middleware and the router list |
| `src/giv/core/` | Shared parts: settings, database sessions, sign-in, errors, logging, audit, outbox and encryption |
| `src/giv/modules/` | One folder per feature area. `src/giv/modules/home/` is the worked example to copy |
| `src/giv/adapters/` | Outside services (email, push, Key Vault) behind small interfaces, each with a fake |
| `src/giv/worker/` | The outbox relay and the scheduled jobs |
| `tests/` | Unit, API, security, architecture, contract, integration and worker tests |
| `docs/specs/` | One folder per sub-feature: spec, design and tasks. Read `docs/specs/README.md` |
| `docs/agents/` | Playbooks for each kind of change, and `docs/agents/definition-of-done.md` |
| `docs/adr/` | Decisions and why we made them |
| `docs/architecture/` | How the parts fit; start at `docs/architecture/overview.md` |
| `docs/conventions/` | How we write code, calls, errors, logs, tests and commits |
| `docs/runbooks/` | What to do when something breaks |
| `db/schema/` | The team's SQL, read-only, with checksums |
| `db/proposed/` | Our change requests to the database owner |
| `db/fixtures/` | Made-up sample families for tests and local runs |
| `contracts/` | The OpenAPI contract the mobile lanes build against, generated |
| `changes/` | One note per change, gathered into `CHANGELOG.md` at release |
| `tools/` | The code behind the poe tasks; templates in `tools/templates/` |

## How to work

1. **Read.** The spec folder, its design and its open tasks; the module's AGENTS.md; the playbook in `docs/agents/` for this kind of change.
2. **Tests first.** Write the tests for the task, tagged with their criteria, and watch them fail.
3. **Code.** Start from a scaffold where one fits. Copy the shape of `src/giv/modules/home/`.
4. **Documents.** Run `uv run poe docs`. Update the design, tasks and runbooks the change touches, and add the note in `changes/`. New tables or rules for a module's AGENTS.md go in the pull request as proposed lines; a person applies them.
5. **Verify.** `uv run poe verify-fast` must pass before you stop; `uv run poe verify` before a pull request.
6. **Hand over.** Commit to a feature branch and open a pull request using the template. People merge; nobody pushes to main.

The full checklist is `docs/agents/definition-of-done.md`.

## Never

- Edit `db/schema/`, `AGENTS.md`, `CLAUDE.md`, `.claude/`, `.github/` or an accepted ADR. Propose the change in a pull request instead.
- Weaken a check: skip a test, delete an assert, add an ignore comment or loosen a setting without a reason a reviewer accepts.
- Log, print or return health data, names, email addresses or tokens.
- Use the service key without a named purpose, or to read on a user's behalf.
- Use real people's data anywhere. Tests and local runs use `db/fixtures/` and data made up in the test.
- Read or commit `.env` files, keys or connection strings. Secrets live in Key Vault.
- Push to main, force-push, or rewrite shared history.

## When unsure

Stop. Write the question in the spec's Open questions section as `Q-<ID>-<n>`, with the default you would choose and what it would cost to change later. Say in your hand-over that the work is waiting for that answer. Never guess at health-data handling, permissions or anything in `db/schema/`.
