---
name: implement-feature
description: Build one sub-feature from its spec, such as CIR-04, tests first, through to a pull request. Use when asked to implement, build or start a sub-feature by its requirement ID.
argument-hint: "<ID>"
---

# Implement a sub-feature

Sub-feature to build: $ARGUMENTS. If no ID was given, ask for one.

1. Read `AGENTS.md`, then read `docs/agents/implement-feature.md` and follow it step by step, in order. Do not skip steps.
2. Tick the spec's `tasks.md` as you go, so the next session can carry on where this one stops.
3. Before opening the pull request, run the reviewer subagents privacy-reviewer, spec-auditor and code-reviewer. Fix each finding or answer it in the pull request.
4. When a step cannot be done, or a question has no default, write it in the spec's Open questions, then stop and ask. Never weaken a check to get past a step.
