# giv API and worker

The server side of giv, a mobile app for family caregivers. One Python codebase, three ways to run it:

| Entry point | What it does |
|---|---|
| `giv-api` | The FastAPI service the phone apps call. Contract: [contracts/](contracts/README.md) |
| `giv-worker` | Sends email and push from the outbox, with retries |
| `giv-job <name>` | Runs one scheduled job, such as the monthly audit partitions |

Built with Python 3.14, FastAPI, Pydantic and SQLAlchemy on PostgreSQL 16 with row-level security, hosted on Azure Container Apps. Why: [docs/adr/](docs/adr/README.md).

## Quick start

You need [uv](https://docs.astral.sh/uv/), which also installs Python 3.14. Database tests and the local database need Docker.

```text
uv sync                      # Python, the libraries and the dev tools
uv run pre-commit install    # checks before each commit
uv run poe docs              # build the contract and the generated pages
uv run poe verify-fast       # format, lint, types, layers, checks, fast tests
uv run poe verify            # everything CI runs, with the database tests
```

Run it locally:

```text
uv run poe db-up             # PostgreSQL 16 with pgvector, from deploy/compose.yaml
uv run poe db-reset          # build the giv database and the made-up sample families
uv run poe token --user a1   # a sign-in token from the local stand-in issuer
uv run poe serve             # the API on http://127.0.0.1:8000
uv run poe worker            # the outbox relay
```

Copy `.env.example` to `.env` first, then paste in the two database URLs that `db-reset` prints. The example already holds the local values: the stand-in issuer, so the API trusts tokens from `uv run poe token` instead of Entra External ID; the fake email sender; and the interactive docs at `/docs`.

## Where to read next

| If you want to | Read |
|---|---|
| Change code, as a person or a coding agent | [AGENTS.md](AGENTS.md), then [CONTRIBUTING.md](CONTRIBUTING.md) |
| Find any document | [docs/README.md](docs/README.md) |
| See how the parts fit | [docs/architecture/overview.md](docs/architecture/overview.md) |
| Build a feature from its spec | [docs/specs/README.md](docs/specs/README.md) and [docs/agents/implement-feature.md](docs/agents/implement-feature.md) |
| Know the health-data rules | [SECURITY.md](SECURITY.md) and [docs/architecture/security.md](docs/architecture/security.md) |
| Fix something in production | [docs/runbooks/README.md](docs/runbooks/README.md) |

## Status

A skeleton with one worked example: `GET /v1/config` (HOME-06 bottom tabs, HOME-01 tile flags). Every other module is an empty, documented shape waiting for its spec. See [CHANGELOG.md](CHANGELOG.md) and [changes/](changes/README.md).
