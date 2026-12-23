# Code conventions

How we write Python here. The worked example to copy is `src/giv/modules/home/`, which serves `GET /v1/config`.

## Rules

| Rule | Check |
|---|---|
| Routers handle HTTP only: parse, call one service function, shape the reply. They never import repositories, models or SQL | `tests/architecture/test_layers.py` |
| Repositories hold the SQL, return plain records and know nothing of HTTP | `tests/architecture/test_layers.py` |
| Modules import one another only through their public.py | `tests/architecture/test_layers.py` |
| Modules never import adapters; only the worker imports the email and push adapters | `import-linter` |
| giv.core imports nothing from giv.api, giv.modules, giv.worker or giv.adapters | `import-linter` |
| Only giv.core.db opens database sessions or sets app.user_id | `tests/architecture/test_banned_patterns.py` |
| A service-key session names its ServicePurpose | `mypy strict` |
| Each service function owns one transaction per use case | `Review item` |
| Repositories return plain records, never ORM objects or sessions | `Review item` |
| Every module has the same files: router, schemas, service, repository, models, errors, public, AGENTS.md and CLAUDE.md | `Review item` |
| The database makes ids and timestamps: no uuid4() and no clock reads for stored values | `tests/architecture/test_banned_patterns.py` |
| Datetimes are timezone-aware; stored times are UTC timestamptz, beside an IANA zone name where local time matters | `ruff DTZ` |
| Allowed values are StrEnum copies of the database's CHECK lists, kept in giv.core.types | `tests/contract/test_schema_contract.py` |
| Models map only tables and columns that exist in db/schema/ | `tests/contract/test_schema_contract.py` |
| No DELETE of user data outside the purge job's allow-list (C6) | `tests/architecture/test_banned_patterns.py` |
| SQL takes bound parameters; no f-strings or string formatting in SQL | `tests/architecture/test_banned_patterns.py` |
| No print(); log through giv.core.logging.get_logger | `tests/architecture/test_banned_patterns.py` |
| Full type hints in src/ and tools/ | `mypy strict` |
| A `# noqa` or `# type: ignore` gives a reason on the same line | `tests/architecture/test_banned_patterns.py` |
| Code that lists routes walks them with `fastapi.routing.iter_route_contexts`. FastAPI keeps an included route without its routers' prefixes, so `app.routes` alone misses or misnames calls | `tests/contract/test_route_walks.py` |
| Formatting and import order | `ruff format` |
| Lint rules | `ruff` |
| A new library gets a row in docs/architecture/dependencies.md | `poe checks: dependencies` |
| Plain, simple code: no clever tricks, no abstraction before a second use | `Review item` |

## Inside a module

```text
src/giv/modules/circles/
├── AGENTS.md        tables, rules and requirement IDs for this area
├── CLAUDE.md        holds @AGENTS.md, so Claude Code loads it here
├── router.py        HTTP only: parse, call the service, shape the reply
├── schemas.py       request and response models
├── service.py       use cases and rules; one transaction each
├── repository.py    SQL; returns records, knows nothing of HTTP
├── models.py        mappings of the team's tables this module uses
├── errors.py        this module's error codes
└── public.py        the only file other modules may import
```

`uv run poe new-module <name>` creates this shape; `uv run poe new-endpoint <module> <name>` adds one call to it.

## Transactions

- A service function opens one transaction for one use case, with `async with db.app(user_id) as session:`. Everything the use case writes, including its outbox and audit rows, goes through that session, so it all commits or all rolls back.
- Pass the session down to repository functions. Never open a second session inside a use case.
- A service-key session is opened only for a named purpose, such as the identity lookup. The purposes are listed in [data-access.md](../architecture/data-access.md).

## Ids and time

- Ids come from the database (`gen_random_uuid()` defaults). Read them back with `RETURNING`.
- Stored timestamps come from the database (`now()` defaults, or `now()` in the SQL). In PostgreSQL, `now()` is the start time of the transaction.
- When code needs the current time for something that is not stored, use `giv.core.time`.
- Store times in UTC (`timestamptz`). Where local time matters, keep the IANA zone name (for example `Europe/London`) beside it; `giv.core.time` rejects unknown zone names.

## Allowed values

- Every CHECK list in the team's SQL that code uses has a StrEnum copy in `giv.core.types`, with the same values in the same spelling. The schema contract test compares them with the database.
- Codes that live in reference tables, such as role codes, are rows, not CHECK lists. When code needs them by name, they get a StrEnum copy too (`RoleCode`), and the schema contract test compares it with the table's rows.

## Deleting

- User data is never deleted (C6). Accounts are scrubbed, members leave by status, and rows that support soft delete get `deleted_at`.
- Only the purge job may run `DELETE`, and only on its allow-list of tables.

## Spelling and naming

- Comments and documents use British spelling. Identifiers follow the library's spelling where they extend one.
- Modules and functions in snake_case, classes in PascalCase, constants in UPPER_CASE.
- Table and column names are the team's, exactly as in `db/schema/`.
