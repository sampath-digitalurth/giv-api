## Requirement IDs

<!-- The sub-feature, statement and criterion IDs this pull request serves, such as CIR-04 and AC-CIR-04.3. Write "none" for tooling or a refactor. -->

## What changed and why

<!-- Two or three plain sentences. -->

## Health-data impact

- [ ] No: this change does not touch health or personal data, logs, URLs, push text or email text.
- [ ] Yes: <!-- say what it touches and how it stays protected -->

## API contract

- [ ] No change to `contracts/openapi.json`.
- [ ] Changed, not breaking.
- [ ] Breaking: <!-- what the mobile lanes must change --> The API lead and a mobile reviewer must both approve.

## Documents updated

- [ ] Spec, design and tasks
- [ ] Decision record (a new draft; accepted records are never edited)
- [ ] Runbook
- [ ] Conventions or playbooks
- [ ] None needed, because: <!-- reason -->

## Definition of done

- [ ] Every criterion in scope has a test tagged `@pytest.mark.req(...)`, or is marked `[mobile]`.
- [ ] The tests were written first. For a bug fix, the first commit holds only the failing test.
- [ ] `uv run poe verify` passes.
- [ ] `uv run poe docs` was run, and the generated files are committed.
- [ ] A note in `changes/`.
- [ ] `tasks.md` is ticked and the spec status is set.
- [ ] No health data, names, emails or tokens in logs, URLs, push text or email text.
- [ ] The reviewer subagents ran (privacy-reviewer, spec-auditor, code-reviewer), or a person did the same checks from `.claude/agents/`.

## Review findings not fixed

<!-- Each finding left open, with the reason. Write "none" if all were fixed. -->
