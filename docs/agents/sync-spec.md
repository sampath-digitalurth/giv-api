# Sync specs with a reissued requirement document

Use this when a requirement document gets a new version, for example Getting started moving to 1.2. Claude Code skill: `/sync-spec <prefix>`.

## Before you start

The API lead sets the new version for the prefix in `docs/specs/requirements-index.yaml`. From then on the spec-version check lists every spec still on the old version, and pull requests that touch that module fail until the specs are synced.

## Steps

1. **List the stale specs:** `uv run poe checks`. Note each spec for the prefix whose `source_version` is behind the index.

2. **Read what changed.** Read the new document's change log, then each changed sub-feature section. Stop and ask a person for the document if you cannot read it.

3. **Update each stale spec** in `docs/specs/<PREFIX>-*/`.
   - Changed statements and criteria: change the text under the old ID. Never renumber.
   - New statements and criteria: add them under the IDs the document gives them, which are the next free numbers. IDs are never reused.
   - Withdrawn ones: keep the line and end it with `[withdrawn in <version>]`, so the checks stop asking for a test. Never delete it.
   - Set `source_version` to the new version.
   - Update `design.md` if calls, tables or rules change, and add a task to `tasks.md` for each piece of new work. A spec that was Done goes back to In progress.

4. **Add tests for new criteria.** A new criterion with no test fails the traceability check. Write the test, tagged `@pytest.mark.req(...)`, and see it fail. Then change the code, following steps 5 to 10 of [implement-feature.md](implement-feature.md).

5. **Handle withdrawn criteria.** Remove their tags from tests. Remove a test and its code only when the behaviour is withdrawn too, and say so in the pull request.

6. **Rebuild the contract** if a call changed: `uv run poe docs`. The contract snapshot and the breaking-change check bring in a mobile reviewer.

7. **Verify:** `uv run poe verify`.

8. **Close.** Add a note `changes/YYYY-MM-DD-<slug>.md` with `type: feature` (`breaking` when old apps notice, `internal` when only the specs changed) and `refs:` listing the IDs. The sync is done when every spec for the prefix names the new version and the checks pass.

## Stop and ask

- The new document cannot be read.
- A changed statement is unclear, or contradicts another document.
- A change would alter data already stored, which needs a schema proposal and a plan for existing rows.
- A question has no default.
