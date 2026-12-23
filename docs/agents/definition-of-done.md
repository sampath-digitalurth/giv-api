# Definition of done

A change is done when every box that applies is ticked. Most boxes have a machine check, shown in brackets; the rest are review items that reviewers look for.

## Spec and tests

- [ ] Every acceptance criterion in scope has at least one test tagged `@pytest.mark.req("AC-<ID>.<n>")`, or ends with `[mobile]` in spec.md. (traceability check)
- [ ] Every test tag names a criterion or statement that exists. (traceability check)
- [ ] Every call carries its requirement IDs in `meta(requirements=[...])`. (traceability check)
- [ ] The tests were written first and failed before the code was written. (review)
- [ ] A bug fix has a test tagged with the bug and the criterion it breaks, alone in the first commit. (review)

## Checks

- [ ] `uv run poe verify` passes. (CI gate)
- [ ] No check was weakened: no skipped test, removed assert, new ignore comment or loosened setting without a reason a reviewer accepted. (review)

## Contract and generated documents

- [ ] `uv run poe docs` was run, and `contracts/openapi.json` and `docs/generated/` are committed. (`uv run poe docs-check`, CI)
- [ ] A contract change is approved by the API lead and a mobile reviewer, and a breaking change says so in the pull request. (contract snapshot, breaking-change check, CODEOWNERS)

## Documents

- [ ] `tasks.md` is ticked and the spec's `status` is set. Done only when no task is open. (spec status check)
- [ ] `design.md` matches the code: calls, tables and keys, repeats, outbox rows, jobs and audit rows. (spec-auditor, review)
- [ ] A note in `changes/`. (changes check)
- [ ] Everything else the change touches is updated in the same pull request: a runbook section for a new job, a decision record for a new decision. New tables or rules for the module's `AGENTS.md` are proposed as lines in the pull request, because a hook stops agents editing it. (review)

## Privacy

- [ ] No health data, names, emails or tokens in logs, URLs, push text, email text, analytics or error replies. (log test, route test, privacy-reviewer)
- [ ] Calls that show health data are marked `phi=True` and write a read audit row. (audit test)
- [ ] The service key is used only with a purpose listed in `docs/architecture/data-access.md`. (type check, architecture test)
- [ ] All test data is made up. (review)

## Review

- [ ] The reviewer subagents ran: privacy-reviewer, spec-auditor and code-reviewer. Each finding is fixed or answered in the pull request. Without Claude Code, a person does the same checks from `.claude/agents/`. (review)
- [ ] A person approves. CODEOWNERS adds the API lead, a mobile reviewer or the database owner where their paths changed. (branch protection)
