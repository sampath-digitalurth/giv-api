# docs/generated

Built from the code by `uv run poe docs`; never edit these files by hand. CI runs
`uv run poe docs-check`, which fails when a file here is out of date.

| File | Built from |
| --- | --- |
| `endpoints.md` | The routes, with their requirement IDs and whether they show health data |
| `errors.md` | Every error code in `giv.core.errors` and the modules' `errors.py` |
| `settings.md` | Every `GIV_*` setting in `giv.core.config.Settings` |
| `jobs.md` | Every scheduled job in `giv.worker.jobs.registry` |
| `adr-index.md` | The decision records in `docs/adr/` |
| `traceability.md` | Every acceptance criterion in `docs/specs/`, with the tests that prove it |

On a fresh copy of the repository these appear after the first `uv run poe docs`.
