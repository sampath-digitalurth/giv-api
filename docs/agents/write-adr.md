# Write a decision record

Use this when a design makes or changes a decision that others must follow: a tool, a pattern or a convention. Claude Code skill: `/write-adr`.

## Steps

1. **Check what exists.** Read the ADR index in `docs/generated/`, or the records in `docs/adr/`. If an accepted record already decides the matter, a change needs a new record that supersedes it. Accepted records never change except their status, and the protect-paths hook blocks agents from editing them.

2. **Create the draft:** `uv run poe new-adr "<title>"`. It copies the template in `docs/adr/` to the next free number, with status Proposed.

3. **Fill it in**, one page at most:
   - the context and the problem;
   - the options considered, at least two, including doing nothing where that is possible;
   - the decision, and why;
   - the consequences, good and bad;
   - how it is checked: the lint rule, test or review item that enforces it;
   - links to specs, other records and sources. Mark any fact you have not checked as unchecked.

4. **When superseding,** write "Supersedes ADR-NNNN" in the new record. A person changes the old record's status to "Superseded by ADR-MMMM".

5. **If it changes a convention,** update the convention in `docs/conventions/`, its lint rule or test, and the templates in `tools/templates/`, all in the same pull request. If a golden rule in `AGENTS.md` moves, put the proposed lines in the pull request, because `AGENTS.md` is protected.

6. **Verify:** `uv run poe docs` (it rebuilds the ADR index), then `uv run poe verify-fast`.

7. **Close.** Add a `changes/` note with `type: internal`. The record stays Proposed: only the API lead, with the team, sets it to Accepted.

## Stop and ask

- The decision conflicts with an accepted record and you were not asked to supersede it.
- The decision belongs to the team, such as hosting or privacy rules: write the draft, then stop.
