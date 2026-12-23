# Azure: how the image runs

An outline for the team that sets up the cloud (ADR-0014). Resource names, sizes and
regions are the team's to choose; nothing here has been run yet.

## One image, three ways to run it

| Runs | Command | Container Apps setting |
| --- | --- | --- |
| The API | `giv-api` (the default) | A container app with ingress on port 8000; at least one replica; liveness `/health/live`, readiness `/health/ready` |
| The outbox relay | `giv-worker` | A container app without ingress; one replica is enough, two are safe (rows are claimed with `FOR UPDATE SKIP LOCKED`) |
| A scheduled job | `giv-job <name>` | A Container Apps job per entry in `docs/generated/jobs.md`, on its cron schedule (UTC) |

## Settings and secrets

- Every setting is a `GIV_*` environment variable; `docs/generated/settings.md` lists them.
- Secrets (the two database URLs, `GIV_LINK_KEYS`, the Application Insights connection
  string) are Key Vault references, read through the app's managed identity (ADR-0010).
- Set `GIV_ENVIRONMENT` to dev, staging or production. Settings refuse the stand-in
  issuer, the fake email sender and the interactive API docs in staging and production.

## The database

- Azure Database for PostgreSQL flexible server, version 16. Allow-list the extensions
  first (server parameter `azure.extensions`): PGCRYPTO, CITEXT, PG_TRGM, VECTOR.
- The team's SQL creates the roles `giv_app`, `giv_service` and `giv_migrator`. Create one
  login in `giv_app` for the API and one in `giv_service` for the worker and jobs; the
  migrator login is used only to run the team's SQL.
- The API container uses only the app login and the identity lookup's service purpose; the
  worker uses only the service login.

## Other services

- Microsoft Entra External ID: the API's issuer, audience and signing-key URL
  (`GIV_AUTH_ISSUER`, `GIV_AUTH_AUDIENCE`, `GIV_AUTH_JWKS_URL`).
- Azure Communication Services email: `GIV_EMAIL_BACKEND=acs`, `GIV_ACS_ENDPOINT`,
  `GIV_EMAIL_SENDER_ADDRESS`; the worker's managed identity needs the sending role.
- Application Insights: `GIV_APPLICATIONINSIGHTS_CONNECTION_STRING`.

Deploying and rolling back: `docs/runbooks/deploy.md` and `docs/runbooks/rollback.md`.
