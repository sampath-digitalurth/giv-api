# Security and health data

All health data is treated as PHI, as the team's README says. Which privacy law applies, and how long audit rows are kept, is open question 7. Until it is answered, we keep every audit row and follow the strictest reading.

## Who sees which rows

- **Row-level security decides.** The API connects with the app key (`giv_app`) and sets `app.user_id` at the start of each transaction. The database then filters every row. Code never works around it.
- **The service key is for named purposes only.** `giv_service` passes the filters, so it serves only the purposes listed in [data-access.md](data-access.md). A service session cannot be opened without a purpose: the type check makes it required. A job that acts for a person also sets `app.user_id`, so the audit row names them (rule A1).
- **The migrator never runs the app.** `giv_migrator` owns the objects and runs the team's scripts. The API and the worker never use it.
- **404, never 403.** A row you may not see is a 404, so a stranger cannot even learn that a circle exists.

## Sign-in

- Entra External ID authenticates people. giv stores no passwords and never receives one.
- Every token is checked for its signature (against the issuer's published keys, cached), its issuer, its audience and its expiry.
- The person is found through `user_identities`, by issuer, tenant and object id (`oid`), not by `sub`. Claim details for External ID tenants are unchecked until the first sign-in is tested end to end.
- The stand-in issuer makes test tokens on developer machines and in tests only. Start-up refuses to run it unless `GIV_ENVIRONMENT` is `local` or `test`, so it can never become an open door on a shared host.

## Secrets

- No secrets in files. `.env.example` lists the settings, with safe local values only. `.env` is never committed, and agents are denied reading it.
- In Azure, secrets come from Key Vault through managed identity (unchecked until hosting is confirmed).
- Developer machines hold no production secrets. That, not any deny rule, is the real protection.

## No health data through side doors

| Door | Rule | Check |
|---|---|---|
| URLs | No token, email address or health field in any path or query | `tests/security/test_routes_no_sensitive_params.py` |
| Logs | A redaction step removes values under sensitive key names, anything wrapped in `Sensitive`, and bearer tokens and email addresses found inside strings | `tests/security/test_logs_no_sensitive_values.py` plants marked values and fails if any reaches a log line |
| Access log | Uvicorn's access log is off. Ours records the route template, status, duration and request id, never the raw URL | `tests/unit/api/test_middleware.py` |
| Outgoing calls | HTTP client libraries log each call's full URL, so httpx, httpcore and the Azure SDK are held at warnings | `tests/unit/core/test_logging.py` |
| Error bodies | Validation errors list field paths and messages, never the input values | unit tests for `giv.api.errors` |
| Email and push | Templates never name the person cared for or their health | Review item |
| Traces | Span attributes hold ids and route templates, never health data or SQL parameters | Review item |

## Invitations (rule A9)

- The invite token is random. Only its SHA-256 hash is stored, in `circle_invitations.token_hash`.
- The token travels in request bodies, never in URLs.
- The invite link is encrypted with AES-GCM, using a key from Key Vault, before it goes into the outbox payload. The relay decrypts it, sends the email, then blanks it.

## Audit

- The team's database triggers record create, update and delete on tables that hold PHI.
- The API writes what triggers cannot (rule A10): a `read` row for every call that shows health data (routes marked `x-phi`), and `permission_change` rows. `tests/security/test_phi_calls_audited.py` checks every `x-phi` route.
- Audit rows hold column names only, never values.

## Reporting a problem

See [SECURITY.md](../../SECURITY.md). For an incident in progress, follow [runbooks/incident.md](../runbooks/incident.md).
