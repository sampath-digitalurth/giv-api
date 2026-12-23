# Dependencies

Every library in `pyproject.toml`, with why we have it. `uv run poe checks` fails when a
library is added without a row here, or a row stays after its library is removed.
Versions are pinned in `uv.lock`; Dependabot proposes upgrades weekly, and the nightly run
checks known vulnerabilities with pip-audit.

Licences are as each project publishes them; check again on a major upgrade.

## Runtime

| Package | Why | Licence | Owner |
| --- | --- | --- | --- |
| `fastapi` | HTTP framework and the OpenAPI contract (ADR-0002, ADR-0008) | MIT | API lead |
| `uvicorn` | ASGI server for `giv-api` | BSD-3-Clause | API lead |
| `pydantic` | Request and response bodies, validation | MIT | API lead |
| `pydantic-settings` | Typed settings from the environment (ADR-0010) | MIT | API lead |
| `sqlalchemy` | Async database access and table mappings | MIT | API lead |
| `asyncpg` | PostgreSQL driver for SQLAlchemy | Apache-2.0 | API lead |
| `pyjwt` | Checking sign-in tokens (ADR-0006) | MIT | API lead |
| `cryptography` | RSA for tokens; AES-GCM for invite links (A9) | Apache-2.0 or BSD-3-Clause | API lead |
| `httpx` | Fetching the issuer's signing keys; test client | BSD-3-Clause | API lead |
| `structlog` | Structured, redacted logs (ADR-0009) | MIT or Apache-2.0 | API lead |
| `tzdata` | IANA time zones on machines without them, such as Windows | Apache-2.0 | API lead |
| `azure-identity` | Managed identity for Azure services | MIT | API lead |
| `azure-keyvault-secrets` | Secrets read at run time (ADR-0010) | MIT | API lead |
| `azure-communication-email` | Sending email (ADR-0015) | MIT | API lead |
| `azure-monitor-opentelemetry` | Traces to Application Insights (ADR-0009) | MIT | API lead |

## Development

| Package | Why | Licence | Owner |
| --- | --- | --- | --- |
| `pytest` | Test runner (ADR-0011) | MIT | API lead |
| `pytest-asyncio` | Async tests | Apache-2.0 | API lead |
| `pytest-cov` | Coverage reports | MIT | API lead |
| `hypothesis` | Property tests for rules | MPL-2.0 | API lead |
| `testcontainers` | A throwaway PostgreSQL 16 for tests | Apache-2.0 | API lead |
| `ruff` | Formatting and lint rules (ADR-0012) | MIT | API lead |
| `mypy` | Strict type checks | MIT | API lead |
| `import-linter` | Package boundaries | BSD-2-Clause | API lead |
| `pre-commit` | Checks before each commit | MIT | API lead |
| `poethepoet` | The `uv run poe` task runner | MIT | API lead |
| `pyyaml` | Reading `requirements-index.yaml` and spec front matter in tools | MIT | API lead |
| `types-pyyaml` | Type hints for pyyaml | Apache-2.0 | API lead |
| `pip-audit` | Known-vulnerability scan (nightly) | Apache-2.0 | API lead |
