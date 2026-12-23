# Implement a sub-feature

Use this to build one sub-feature, such as CIR-04, from its spec to a pull request. Claude Code skill: `/implement-feature <ID>`.

Before step 1, read `AGENTS.md` and the module's own `AGENTS.md` in `src/giv/modules/<module>/`. The module for each ID prefix is listed in `docs/specs/requirements-index.yaml`.

## Steps

1. **Find or start the spec.**
   - Look for `docs/specs/<ID>-*/`. If it is missing, run `uv run poe new-spec <ID> --title "<title from the requirement document>"`.
   - Check that `source_version` in spec.md equals the version for its prefix in `docs/specs/requirements-index.yaml`. If not, follow [sync-spec.md](sync-spec.md) first.
   - Stop and ask if you cannot read the requirement document the index names: ask a person for the section text.

2. **Fill in spec.md** from the requirement document.
   - Requirements covered: one line per statement, in the document's words, starting with its ID.
   - Acceptance criteria: one line per criterion, `AC-<ID>.<n> Given … When … Then …`. End a criterion that only the app can meet, such as a disabled button, with `[mobile]`.
   - Where an example in the document names a person, write the role instead, such as "the person cared for".
   - Out of scope, and Open questions, each with the default we build to.
   - Stop and ask: a question with no default goes into Open questions. Set `status: Draft` and stop.

3. **Write design.md** under its fixed headings: Calls; Tables and keys; Transactions and repeats; Outbox and jobs; Audit rows; Health data and logging; Decisions; Test plan.
   - Calls: method, path under `/v1`, request and reply shapes, error replies and requirement IDs.
   - Tables and keys: each table and column used, read or write, and the key. The app key by default; the service key only with a purpose from `docs/architecture/data-access.md`.
   - Transactions and repeats: one transaction per use case, and what a repeat of each write does.
   - Health data and logging: which fields are health or personal data, and how none of them reaches a log, URL, push text or email text.
   - Test plan: each criterion mapped to a test file and test name.
   - Every table and column must exist in `db/schema/`. If one is missing, stop and write a proposal as in "Schema changes we need" in [sync-schema.md](sync-schema.md).
   - Stop and ask the API lead to review design.md before any code if the design needs a new service-key purpose, a new library, a schema proposal or a breaking contract change. Otherwise carry on; design.md is reviewed with the pull request.

4. **Write tasks.md** as a checklist: one task per call and per group of tests, plus documents, the changes note and the review. Set `status: In progress` in spec.md.

5. **Write the tests first.**
   - At least one test per criterion, tagged `@pytest.mark.req("AC-<ID>.<n>")`. Mark tests that need PostgreSQL with `@pytest.mark.db`.
   - Calls go in `tests/api/<module>/`, pure logic in `tests/unit/<module>/`, jobs in `tests/worker/`.
   - The generic tests already cover every route: outsiders get 404, edits need If-Match, health-data calls write a read audit row, and no sensitive value appears in paths, queries or logs. Do not copy them.
   - Use made-up data only.
   - Run `uv run poe test-fast`, and `uv run poe test-db` for database tests. The new tests must fail. Tick the task.

6. **Scaffold each call:** `uv run poe new-endpoint <module> <name> --method <METHOD> --path "<path>" --req <ID>`. [add-endpoint.md](add-endpoint.md) gives the rules each file follows.

7. **Fill in the code until the tests pass.**
   - `router.py`: HTTP only. Each route has `openapi_extra=meta(requirements=[...], phi=...)`.
   - `service.py`: the rules, in one transaction per use case: `async with db.app(user.user_id) as session:`. The service key only as `db.service(ServicePurpose.X)`. Outbox rows in the same transaction: `await enqueue_email(session, ...)`. A read audit row for health-data calls: `await record_read(session, ...)`.
   - `repository.py`: the SQL. It returns plain records and knows nothing of HTTP.
   - `models.py`: only the columns the module uses. Ids and timestamps come from the database.
   - `errors.py`: error codes that subclass the `giv.core.errors` types.
   - `public.py`: only what other modules need.
   - If the module's tables, rules or requirement IDs changed, update its `AGENTS.md`. If the protect-paths hook blocks that edit, put the proposed lines in the pull request instead.

8. **Run `uv run poe verify-fast`** and fix every failure. Never weaken a check, skip a test or add an ignore comment to get past it. Stop and ask if a check looks wrong.

9. **Run `uv run poe docs`.** It rebuilds `contracts/openapi.json` and `docs/generated/`. Read the contract diff. A removed or renamed field, a changed type, a newly required field or a removed call is a breaking change: stop and ask the API lead.

10. **Run `uv run poe verify`**, which adds the database tests. It must pass.

11. **Close the documents.** Tick `tasks.md`. Set `status: Done` only when every task is ticked and every criterion has a test or `[mobile]`. Add a note `changes/YYYY-MM-DD-<slug>.md` with `type: feature` and `refs: [<ID>]`.

12. **Review.** Run the reviewer subagents privacy-reviewer, spec-auditor and code-reviewer. Fix each finding or answer it in the pull request.

13. **Open the pull request** from a feature branch, with the template filled in. Check the [definition of done](definition-of-done.md) first. Agents never push to main and never merge.

## Stop and ask

- The requirement document cannot be read, or a question has no default.
- A table or column the design needs is missing from `db/schema/`.
- The design needs a new service-key purpose, a new library or a breaking contract change.
- A check fails and passing it would mean weakening the check.
