# Fix a bug

Use this to reproduce, fix and record a bug. Claude Code skill: `/fix-bug <issue>`.

## Steps

1. **Read the issue.** Note the sub-feature ID, the steps, what was expected and what happened.
   - If health data was exposed, or might have been, stop. Tell a person at once and follow the incident runbook in `docs/runbooks/`. Do not fix it alone.

2. **Find the rule the bug breaks.** Open `docs/specs/<ID>-*/spec.md` and find the statement or criterion. If the spec is silent, note that it needs a clarification (step 8). If the right behaviour is unclear, stop and ask: add the question, with the default you propose, to the spec's Open questions.

3. **Write a test that reproduces the bug**, in the folder for its kind: `tests/api/<module>/`, `tests/unit/<module>/` or `tests/worker/`. Tag it with both `@pytest.mark.bug("<issue>")` and `@pytest.mark.req("<criterion or statement ID>")`. Use made-up data only.

4. **See it fail for the right reason:** `uv run pytest <test file>`. The failure must show the reported problem. If the test passes, the bug is not reproduced: stop and ask for more detail.

5. **Commit the test alone.** The first commit on the branch holds only this test, for example `test: reproduce <issue>`. Reviewers use it to see that the test failed before the fix.

6. **Fix the code** with the smallest change that makes the test pass. Do not change the test's expectation unless the spec shows the test is wrong. Never weaken another test or a check.

7. **Verify.** Run `uv run poe verify-fast`, then `uv run poe verify`. If the contract changed, run `uv run poe docs` and read the diff.

8. **Update what the bug touched.**
   - Spec silent: add a short clarification under the statement in spec.md, starting "Clarified for <issue>:". It must not change what the requirement document says; if it would, stop and ask.
   - Operations hurt, such as messages stuck in the outbox: add a line to the matching runbook in `docs/runbooks/`.
   - Add a note `changes/YYYY-MM-DD-<slug>.md` with `type: fix` and `refs: [<ID>, <issue>]`.

9. **Review.** Run the reviewer subagents privacy-reviewer, spec-auditor and code-reviewer. Fix each finding or answer it in the pull request.

10. **Open the pull request.** The test stays for good, so the bug cannot quietly come back.

## Stop and ask

- Health data was, or may have been, exposed.
- The right behaviour is not clear from the spec or the requirement document.
- The test passes before any fix.
- The fix needs a schema change: follow "Schema changes we need" in [sync-schema.md](sync-schema.md).
