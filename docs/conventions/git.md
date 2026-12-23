# Git conventions

How changes move from a branch to main. The same rules hold for people and agents.

## Rules

| Rule | Check |
|---|---|
| Nobody pushes to main; agents open pull requests and people merge | `Branch protection` |
| Pull requests are squash-merged once every required check passes | `Branch protection` |
| Every pull request that touches src/ adds a note in changes/ | `poe checks: changes` |
| Generated files are rebuilt with uv run poe docs, never edited by hand | `poe docs-check` |
| Formatting and lint pass before each commit | `pre-commit` |
| Branch names: feat/ID-slug, fix/issue-slug, docs/slug or chore/slug | `Review item` |
| Commit messages follow Conventional Commits | `Review item` |
| One spec task per pull request where possible | `Review item` |
| The pull request template is filled in: requirement IDs, health-data impact, document impact | `Review item` |
| No secrets, .env files or real people's data in any commit | `Review item` |

## Branches

- `feat/<ID>-slug` for a sub-feature, for example `feat/CIR-04-invite-by-email`.
- `fix/<issue>-slug` for a bug, for example `fix/123-invite-letter-case`.
- `docs/<slug>` for documents only.
- `chore/<slug>` for tooling, dependencies and housekeeping.

## Commits

Conventional Commits, in the imperative:

```text
feat(circles): create invitations (CIR-04)
fix(circles): match invite email ignoring letter case (CIR-05)
test(home): tag bottom-tab tests with their criteria
docs(adr): propose ADR-0017
chore(deps): update ruff
```

For a bug fix, the first commit holds the failing test, so reviewers can see it fail before the fix.

## Pull requests

- Keep them small: one spec task where possible.
- Fill in the template: requirement IDs, health-data impact and document impact.
- Add a note in `changes/` if the pull request touches `src/` (format in `changes/README.md`).
- Run `uv run poe verify` before opening it.
- Who must approve depends on the paths touched; see [CONTRIBUTING.md](../../CONTRIBUTING.md).

## Agents

Agents commit to feature branches and open pull requests. People merge (open question 5). Agents never force-push, never rewrite main and never change the guardrails themselves.
