---
name: fix-bug
description: Reproduce a reported bug with a failing test, fix it and record it. Use when given a bug issue or asked to fix a defect or wrong behaviour.
argument-hint: "<issue>"
---

# Fix a bug

Bug to fix: $ARGUMENTS. If no issue was given, ask for one.

1. Read `docs/agents/fix-bug.md` and follow it step by step, in order. The failing test comes first and goes alone in the first commit.
2. If health data was exposed, or might have been, stop at once and tell a person.
3. Before opening the pull request, run the reviewer subagents privacy-reviewer, spec-auditor and code-reviewer. Fix each finding or answer it in the pull request.
4. When a step cannot be done, or the right behaviour is unclear, stop and ask. Never weaken a check to get past a step.
