---
id: ADR-0013
title: AGENTS.md for every agent, with a Claude Code layer and protected paths
status: Proposed
date: 2026-12-23
---

# ADR-0013: AGENTS.md for every agent, with a Claude Code layer and protected paths

## Context and problem

Coding agents will write most of the code. Each session arrives knowing nothing about giv, follows written rules only part of the time, and may be a different tool: Claude Code, Codex or Cursor. The repository must hold everything an agent needs, make the right way the quickest, and stop any change that breaks a rule, whoever wrote it.

## Decision drivers

- Every agent gets the same rules.
- No agent can loosen its own guardrails.
- The checks that matter run for every agent and every person.

## Considered options

1. AGENTS.md as the single rulebook, a Claude Code layer in `.claude/` on top, and protected paths; the gate in CI.
2. Rules written separately for each tool.
3. Rules in documents only, trusting agents to follow them.

## Decision outcome

Chosen: option 1.

- **AGENTS.md** at the root holds the rules every agent reads first, under 200 lines. Each module has its own AGENTS.md with its tables, rules and requirement IDs.
- **CLAUDE.md** holds `@AGENTS.md`, so Claude Code reads the same rules. Each module's CLAUDE.md does the same, so Claude Code loads a module's notes only when it works in that folder.
- **`.claude/`** adds Claude Code's own helpers: `settings.json` (permissions), hooks, skills that wrap the playbooks in `docs/agents/`, read-only reviewer subagents, and path rules.
- **Hooks:** at session start, print the branch, the specs in progress and their next open task; before an edit, block protected paths; after an edit, format and lint the file; before stopping, run `uv run poe verify-fast`.
- **Protected paths:** `db/schema/`, `.claude/`, `.github/`, AGENTS.md, CLAUDE.md and accepted ADRs. Agents may propose changes to them; people make and merge them.
- Codex, Cursor and other tools read AGENTS.md but lack the hooks, so pre-commit and CI catch what the hooks would have.

## Consequences

Good:

- A fresh session carries on from `tasks.md` without anyone explaining the context again.
- Most mistakes are caught before the agent even finishes its turn.

Bad:

- The Claude Code layer needs upkeep when the tool changes.
- Permission deny rules are best-effort, according to Claude Code's documentation; the real protection is that developer machines hold no secrets.

## Confirmation

- The protect_paths hook, and CODEOWNERS for review.
- `poe checks: agents-md`: AGENTS.md stays under 200 lines and names only commands that exist.
- The guardrail rehearsal: 14 deliberate mistakes, each caught where the plan says.

## More information

- Claude Code facts come from its documentation, read on 23 Dec 2026. Facts about other tools are unchecked.
- Open question 5: how much may agents do alone? Default: agents commit to feature branches and open pull requests; people merge; nobody pushes to main.
