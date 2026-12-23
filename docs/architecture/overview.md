# Architecture overview

The giv API and worker are one Python package, `giv`, built into one container image. The image has three entry points:

| Entry point | What it runs | Where it runs |
|---|---|---|
| `giv-api` | The HTTP API the phone apps call | A container app with HTTPS ingress |
| `giv-worker` | The outbox relay, always on | A container app with no ingress |
| `giv-job <name>` | One scheduled job, once, then it stops | A Container Apps job on a timetable |

Hosting on Azure Container Apps is the default until open question 6 is answered ([ADR-0014](../adr/0014-hosting-container-apps.md)).

## The big picture

```mermaid
flowchart LR
  phone["Phone app"]
  entra["Entra External ID"]
  api["giv-api"]
  worker["giv-worker: outbox relay"]
  jobs["giv-job: scheduled jobs"]
  db[("PostgreSQL 16, schema giv")]
  acs["Azure Communication Services: email"]
  kv["Key Vault"]
  ai["Application Insights"]

  entra -- "sign-in, tokens" --> phone
  phone -- "HTTPS with bearer token" --> api
  api -- "fetches signing keys" --> entra
  api -- "app key, one user per transaction" --> db
  worker -- "service key" --> db
  jobs -- "service key" --> db
  worker -- "sends email" --> acs
  kv -. "secrets" .-> api
  kv -. "secrets" .-> worker
  kv -. "secrets" .-> jobs
  api -- "traces and logs" --> ai
  worker -- "traces and logs" --> ai
  jobs -- "traces and logs" --> ai
```

## Inside the package

| Folder | What it holds | May import |
|---|---|---|
| `src/giv/api/` | App factory, middleware, error handlers, the router list | core; each module's router |
| `src/giv/core/` | Settings, database sessions, sign-in, audit, outbox, encryption, logging, time | nothing else in giv |
| `src/giv/modules/` | One folder per requirement area | core; other modules through their public.py |
| `src/giv/adapters/` | Email, push (later) and Key Vault, each with a fake | core |
| `src/giv/worker/` | The relay, the job registry and the jobs | core; adapters; modules through their public.py |

The modules are accounts (ACC), onboarding (ONB), circles (CIR), home (HOME) and notifications (NOT). Every module has the same files: router, schemas, service, repository, models, errors, public, AGENTS.md and CLAUDE.md. An agent that has seen one module has seen them all. The AGENTS.md in each module lists its tables, rules and requirement IDs.

Only the worker imports the email and push adapters. The API never sends anything itself: it writes an outbox row, and the worker sends it. import-linter and `tests/architecture/test_layers.py` check these rules on every change. Why one deployable: [ADR-0003](../adr/0003-modular-monolith.md).

## The database

- PostgreSQL 16, schema `giv`. Azure Database for PostgreSQL flexible server is the default host (unchecked until hosting is confirmed).
- The team's SQL scripts define every table, rule and role. This repository keeps a read-only copy in `db/schema/` and never changes it. Our requests go to the database owner through `db/proposed/` ([ADR-0004](../adr/0004-team-sql-is-the-schema.md)).
- Three roles: `giv_app` serves the API, `giv_service` serves the worker, the jobs and the named purposes, and `giv_migrator` owns the objects and runs the scripts. Neither the API nor the worker ever uses `giv_migrator`. Details: [data-access.md](data-access.md).

## Outside services

| Service | Used for | Where in the code |
|---|---|---|
| Entra External ID | Sign-in. giv never sees a password | `giv.core.auth` |
| Azure Communication Services | Email | an adapter, called by the worker only |
| APNs and FCM | Push notifications, later | an adapter, called by the worker only |
| Key Vault | Secrets, through managed identity | settings at start-up ([ADR-0010](../adr/0010-settings-and-secrets.md)) |
| Application Insights | Traces and logs | `giv.core.logging` and tracing set-up |

Facts about these services stay unchecked until each adapter is built and tested against a sandbox.

## Read next

- [request-path.md](request-path.md): one call from the phone, step by step.
- [worker.md](worker.md): the outbox relay and the scheduled jobs.
- [data-access.md](data-access.md): the two keys and the service purposes.
- [security.md](security.md): how health data is protected.
- [dependencies.md](dependencies.md): every library and why.
