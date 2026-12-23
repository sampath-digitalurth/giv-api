# Architecture decision records

One short file per decision: what was chosen, and why. Agents and new people read these to learn why the code looks the way it does, so a later session does not undo a choice it does not understand.

## How they work

- **Format.** A simplified MADR (Markdown Architectural Decision Records). Copy [template.md](template.md).
- **Numbering.** Four digits, in order, never reused. File name: `NNNN-short-slug.md`, for example `0005-row-level-security-two-keys.md`.
- **Front matter.** Every record starts with `id`, `title`, `status` and `date`:

  ```yaml
  ---
  id: ADR-0005
  title: Row-level security with two database keys
  status: Proposed
  date: 2026-12-23
  ---
  ```

- **Statuses.** `Proposed` (a draft waiting for the team), `Accepted` or `Superseded`. A superseded record also gets a line `superseded_by: ADR-NNNN` in its front matter.
- **Accepted means frozen.** After acceptance, a record never changes except its status. To change a decision, write a new record that supersedes the old one, and mark the old one `Superseded`.
- **Index.** `uv run poe docs` rebuilds [docs/generated/adr-index.md](../generated/adr-index.md) from the front matter. Never edit the index by hand; `uv run poe docs-check` fails if it is stale.

## Adding a record

1. Run `uv run poe new-adr "Title"`. It copies the template with the next free number.
2. Fill in every section. Keep it to one screen where you can.
3. Name the machine check that enforces the decision under Confirmation, or write `Review item` and say what reviewers look for.
4. Open a pull request. Agents may draft new records; only people accept them, and the API lead approves.

A hook blocks agents from editing accepted records.

## The first sixteen

Records 0001 to 0016 come from the skeleton plan's technology choices. Only ADR-0002, the language, is Accepted; the rest wait for the team. Each sprint, the API lead brings open records to the team to decide.
