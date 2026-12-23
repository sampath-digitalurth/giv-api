---
id: ADR-0001
title: Record architecture decisions as short MADR records
status: Proposed
date: 2026-12-23
---

# ADR-0001: Record architecture decisions as short MADR records

## Context and problem

Coding agents will write most of the code here. Each agent session starts with no memory of earlier ones, and people will join later. Code shows what was built, not why. Without a written reason, the next session may undo a decision it does not understand.

## Decision drivers

- Agents and new people must find the reason for a choice in the repository itself.
- Each record must be short enough to read in a minute.
- An accepted decision must never change silently.

## Considered options

1. MADR records in `docs/adr/`, one numbered file per decision.
2. One long design document, edited over time.
3. Decisions kept only in pull request descriptions and chat.

## Decision outcome

Chosen: option 1. Each decision gets one numbered file in MADR form, from [template.md](template.md), with front matter for its id, title, status and date. An accepted record changes only its status; a new record supersedes an old one.

## Consequences

Good:

- The reason for each choice sits next to the code and is versioned with it.
- The index is generated, so it never drifts from the records.

Bad:

- Someone must write each record, so small decisions may be skipped. Reviewers ask for one when a change sets a new pattern.

## Confirmation

- A hook blocks agents from editing accepted records.
- `uv run poe docs-check` fails if `docs/generated/adr-index.md` is stale.
- Review item: a change that sets a new pattern links its ADR.

## More information

- MADR is an open template. We follow its headings loosely (unchecked against its latest version).
- How to add a record: [README.md](README.md).
