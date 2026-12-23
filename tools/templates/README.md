# tools/templates

The shapes that `uv run poe new-module`, `new-endpoint`, `new-job` and `new-spec` copy
(`tools/scaffold.py`). `uv run poe new-adr` copies `docs/adr/template.md` instead.

- Placeholders are `${name}`, filled by Python's `string.Template`. Write `$$` for a literal `$`.
- Keep the files plain ASCII. The scaffold puts every Python file it touches through ruff,
  so imports end up sorted and the layout matches `uv run poe fmt`.
- When a convention changes, change its template in the same pull request
  (`docs/conventions/README.md`).

| Folder | Used by | Makes |
| --- | --- | --- |
| `module/` | `new-module` | A module folder: `__init__.py`, `errors.py`, `public.py`, `AGENTS.md`, `CLAUDE.md` |
| `endpoint/` | `new-endpoint` | A route, its bodies, a service stub, the module's first router, schemas, service, repository and models, and failing test stubs |
| `job/` | `new-job` | A job, its four failing test stubs and its runbook section |
| `spec/` | `new-spec` | A spec folder: `spec.md`, `design.md`, `tasks.md` |
