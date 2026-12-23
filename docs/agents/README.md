# Playbooks for coding agents and people

A playbook lists the steps for one kind of change. Following it is the quickest way to a change that passes every check, so agents and people use the same steps.

Each playbook names the exact command or file for every step, and says where to stop and ask. A question with no default goes into the spec's Open questions, and the work stops until a person answers.

## The playbooks

| Playbook | Use it when | Claude Code skill |
|---|---|---|
| [implement-feature.md](implement-feature.md) | Building one sub-feature from its spec, such as CIR-04 | `/implement-feature <ID>` |
| [add-endpoint.md](add-endpoint.md) | Adding one call to a module | `/add-endpoint` |
| [add-job.md](add-job.md) | Adding a background or scheduled job | `/add-job` |
| [fix-bug.md](fix-bug.md) | Reproducing, fixing and recording a bug | `/fix-bug <issue>` |
| [sync-spec.md](sync-spec.md) | A requirement document is reissued | `/sync-spec <prefix>` |
| [sync-schema.md](sync-schema.md) | The database owner issues new SQL, or a feature needs a schema change | `/sync-schema` |
| [write-adr.md](write-adr.md) | Recording a decision | `/write-adr` |
| [release-notes.md](release-notes.md) | Preparing a release | `/release-notes` |

Every change ends with the [definition of done](definition-of-done.md).

## Other changes

| Change | Starts with | Must also update |
|---|---|---|
| New library | `uv add <package>` | A row in `docs/architecture/dependencies.md`: why, licence, owner. The dependency check fails without it. |
| Convention change | A new ADR, through [write-adr.md](write-adr.md) | The convention, its lint rule or test, the templates in `tools/templates/`, and AGENTS.md if a golden rule moves |
| Security or privacy incident | The incident runbook in `docs/runbooks/` | A note in `docs/incidents/` and a test that would have caught it. A person leads; an agent only helps. |
| Refactor | Its plan in the pull request | Nothing else. Every existing test and the contract snapshot stay unchanged. |

## How Claude Code uses them

Each skill in `.claude/skills/<name>/SKILL.md` wraps one playbook. Claude Code loads the skill when a task matches it, or when someone types `/<name>`, and the skill tells it to follow the playbook step by step.

Before opening a pull request for a feature or a bug fix, Claude Code runs the three read-only reviewer subagents in `.claude/agents/`: privacy-reviewer, spec-auditor and code-reviewer. They report findings and never change files.

Codex, Cursor and people read the playbooks directly. They do not have the Claude Code hooks, so pre-commit and CI catch what the hooks would have caught.

## Keeping playbooks true

A playbook changes in the same pull request as the convention or command it uses. If a step no longer works, stop, say so in the pull request, and fix the playbook together with the code.
