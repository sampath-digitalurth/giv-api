# Specs

A spec turns one sub-feature of the requirement documents into something we can build and
test. Code follows the spec; when they disagree, fix the spec first (docs/agents/sync-spec.md).

## One folder per sub-feature

```
docs/specs/<ID>-<slug>/
  spec.md    what: requirements covered, acceptance criteria, out of scope, open questions
  design.md  how: calls, tables, transactions, outbox, audit, logging, decisions, test plan
  tasks.md   the checklist, ticked as work lands
```

Start one with `uv run poe new-spec CIR-04 --title "Invite a caregiver by email"`.

## spec.md

Front matter:

```
---
id: HOME-06
title: Bottom tabs
source: giv - Requirements - Home and profile switcher
source_version: "1.1"
status: In progress
depends_on: []
adrs: [ADR-0008]
---
```

- `status` is one of Draft, Ready, In progress, Done.
- `source_version` must equal the version in `requirements-index.yaml`; `uv run poe checks`
  fails a spec left behind once its module's code changes.

Sections, in this order and with these exact headings:

- `## Requirements covered`: one line per statement, starting with its ID:
  `- HOME-06.2 The tabs to show ...`
- `## Acceptance criteria`: one line per criterion, starting with its ID:
  `- AC-HOME-06.1 Given ... When ... Then ...`.
  End a line with `[mobile]` when only the app can meet it. When a new version of the
  document drops an item, keep the line and end it with `[withdrawn in 1.2]` (that version).
  IDs come from the document: never invent, renumber or reuse one.
- `## Out of scope`
- `## Open questions`: the question's ID and the default we build to until it is answered.

Write roles, not names: "the primary caregiver", "the person cared for". The requirement
documents use invented example names; leave them out of specs, tests and code.

## The rules the checks hold

| Rule | Check |
| --- | --- |
| Every test tag (`@pytest.mark.req("AC-HOME-06.1")`) names a criterion or statement in a spec | `uv run poe checks` (traceability) |
| A spec In progress or Done has a test for every criterion not marked `[mobile]` or withdrawn | `uv run poe checks` (traceability) |
| Every route names its sub-features in `meta(requirements=[...])` | `uv run poe checks` (traceability) |
| A Done spec has no open task in `tasks.md` | `uv run poe checks` (spec tasks) |
| `source_version` matches `requirements-index.yaml` | `uv run poe checks` (spec versions) |

`docs/generated/traceability.md` (built by `uv run poe docs`) shows every criterion with
its tests.

## The specs

| Spec | Status |
| --- | --- |
| [HOME-06 Bottom tabs](HOME-06-bottom-tabs/spec.md) | In progress: the worked example |
| [HOME-01 Home screen](HOME-01-home-screen/spec.md) | Draft |
