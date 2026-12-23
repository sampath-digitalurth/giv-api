# Add an endpoint

Use this to add one call to a module, tests first. Claude Code skill: `/add-endpoint`. Inside [implement-feature.md](implement-feature.md), these steps cover steps 5 to 10 for one call.

## Steps

1. **Check the design.** The call must be listed under Calls in the spec's `design.md`, with its requirement IDs, and have a task in `tasks.md`. If not, add both first. Stop and ask if no requirement ID fits: every call needs one.

2. **Choose the path and the shapes.**
   - Paths are nouns under `/v1`, such as `/circles/{circle_id}/invitations`. Ids in paths are UUIDs.
   - Never put a token, email, name or health detail in a path or query. They go in the request body.
   - JSON fields are camelCase. Replies follow the shapes in design.md.
   - Name the call after its use case, in snake_case, such as `create_invitation`.

3. **Write the tests first** in `tests/api/<module>/test_<name>.py`. Tag each with `@pytest.mark.req(...)`, and mark it `@pytest.mark.db` if it needs PostgreSQL. Cover what the design asks for:
   - the main case of each criterion;
   - a 422 for invalid input, with no input value echoed back;
   - a 409 where a unique key can clash;
   - what a repeat of the call does.

   The generic tests already cover outsider 404, If-Match on edits, the read audit for health-data calls, and sensitive parameters and logs. Run the new tests and see them fail.

4. **Scaffold:** `uv run poe new-endpoint <module> <name> --method <METHOD> --path "<path>" --req <ID>`. It adds the route to `router.py`, the request and reply models to `schemas.py` and a function to `service.py`. It creates `repository.py` and `models.py` when the module has none, and registers a new router in `src/giv/api/routers.py`. If the test file from step 3 does not exist yet, it writes one with a failing stub for each criterion of the `--req` IDs.

5. **Fill in each file.**
   - `router.py`: parse, call the service, shape the reply. No SQL, repositories or models. Keep `openapi_extra=meta(requirements=[...], phi=...)`, and set `phi=True` if the reply shows health data.
   - `schemas.py`: request and reply models on the shared camelCase base. Mark sensitive fields.
   - `service.py`: the rules and one transaction: `async with db.app(user.user_id) as session:`.
   - `repository.py`: the SQL, returning plain records.
   - Errors: a row the caller may not see is `NotFound` (404), never 403. A clash is `Conflict` (409). A failed CHECK becomes 422 without extra code.
   - Edits require If-Match through `giv.core.concurrency`: 412 on a mismatch, 428 when the header is missing.
   - Health-data calls write a read audit row: `await record_read(session, ...)`.
   - Messages go to the outbox in the same transaction: `await enqueue_email(session, ...)`. The API never sends email itself.

6. **Verify.** Run `uv run poe verify-fast`. Then run `uv run poe docs` and read the contract diff; for a breaking change, stop and ask the API lead. Then run `uv run poe verify`.

7. **Close.** Tick the task in `tasks.md`, and add a `changes/` note with `type: feature`, or `type: breaking` when old apps notice the change.

## Stop and ask

- No requirement ID fits the call.
- The call needs the service key. Its purpose must be on the list in `docs/architecture/data-access.md`; a new purpose needs the API lead.
- The contract change is breaking.
