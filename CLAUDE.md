@AGENTS.md

## Claude Code in this repository

The rules above apply to every agent. This part lists what Claude Code adds on top.

### Skills

Each skill wraps one playbook in `docs/agents/`. Type the command, or Claude Code loads the skill when a task matches it.

| Skill | Use it to |
|---|---|
| `/implement-feature <ID>` | Build one sub-feature from its spec, task by task |
| `/add-endpoint` | Add one call to a module |
| `/add-job` | Add a background or scheduled job |
| `/fix-bug <issue>` | Reproduce a bug with a failing test, fix it and record it |
| `/sync-spec <prefix>` | Bring the specs in line with a reissued requirement document |
| `/sync-schema` | Take a new version of the team's SQL |
| `/write-adr` | Draft a decision record |
| `/release-notes` | Build the changelog for a release |

### Reviewer subagents

Read-only reviewers in `.claude/agents/`. `/implement-feature` and `/fix-bug` run all three before a pull request is opened.

- **privacy-reviewer:** health data in logs, URLs, push or email; read audit rows; service-key purposes; anything that bypasses row-level security.
- **spec-auditor:** every acceptance criterion has a test; the spec, design, tasks and code agree.
- **code-reviewer:** layer rules, conventions, ADRs, and plain, simple code.

### Hooks

Set in `.claude/settings.json`; the scripts are in `.claude/hooks/`.

| When | Hook | What it does |
|---|---|---|
| Session start | orient | Shows the branch, the specs in progress and the next open task of each |
| Before an edit or a shell command | protect_paths | Blocks edits to protected paths; explains why |
| After editing a Python file | format_and_lint | Formats the file and reports lint problems back to you |
| Before stopping | verify_on_stop | Runs `uv run poe verify-fast`; if it fails, fix the problems before you stop |

If a hook blocks you, do not work around it. Say what you needed and why, and leave the change for a person.

### Path rules

`.claude/rules/` holds short rules that load when you work on matching files: Python code, SQL, tests and specs.
