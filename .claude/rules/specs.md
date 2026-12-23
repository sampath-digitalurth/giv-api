---
paths:
  - "docs/specs/**"
---

# Spec folders

The steps are in `docs/agents/implement-feature.md` and `docs/agents/sync-spec.md`.

- One folder per sub-feature: `docs/specs/<ID>-<slug>/` with `spec.md`, `design.md` and `tasks.md`. Start one with `uv run poe new-spec <ID> --title "<title>"`.
- spec.md front matter: `id`, `title`, `source`, `source_version`, `status` (Draft, Ready, In progress or Done), `depends_on`, `adrs`.
- `source_version` must equal the version for the prefix in `docs/specs/requirements-index.yaml`.
- Requirements covered: one line per statement, in the document's words, starting with its ID.
- Acceptance criteria: one line per criterion, `AC-<ID>.<n> Given … When … Then …`. A criterion only the app can meet ends with `[mobile]`.
- IDs come from the requirement document. Never invent, renumber or reuse one. Withdrawn items stay, with `[withdrawn in <version>]` at the end of the line.
- Where the document's example names a person, write the role instead, such as "the person cared for".
- Open questions: each has its ID and the default we build to. A question with no default stops the work.
- design.md keeps its fixed headings: Calls; Tables and keys; Transactions and repeats; Outbox and jobs; Audit rows; Health data and logging; Decisions; Test plan.
- tasks.md is a checklist ticked as work is done. Status Done only when no task is open.
- The requirement documents decide behaviour. Add no behaviour they do not state; put ideas in Open questions.
- No real names, emails or health details anywhere in a spec.
