# The request path

What happens to one call from the phone. Every call takes the same path. The worked example is `GET /v1/config` in `src/giv/modules/home/`.

```mermaid
flowchart TD
  a["1 Middleware: request id, log context, trace"] --> b["2 Token check: signature, issuer, audience, expiry"]
  b --> c["3 Identity lookup: users.id via user_identities"]
  c --> d["4 Router: HTTP only"]
  d --> e["5 Service: one transaction, app.user_id set first"]
  e --> f["6 Repository: SQL, plain records"]
  e --> g["7 Outbox row and read-audit row, same transaction"]
  e --> h["8 Reply, or an RFC 9457 error body"]
```

## The steps

1. **Middleware.** The call gets a request id, which is bound to every log line and to the trace span. Our own access log records the route template (for example `/v1/circles/{circle_id}`), the status, the duration and the request id. It never records the raw URL. Uvicorn's own access log is switched off.

2. **Token check.** `giv.core.auth` reads the bearer token and checks its signature against the issuer's published keys. The keys sit in a JWKS cache, which refreshes when a token names a key it has not seen. Then it checks the issuer, the audience and the expiry. A missing or bad token gets a 401 problem body.

3. **Identity lookup.** The token's issuer, tenant and object id (`oid`) find the caller's `users.id` in `user_identities`. The app key cannot read that table before it knows the user. So this one lookup runs under the service key, with the purpose `identity_lookup`, and the answer is cached briefly. A valid token with no giv account gets a 403 `account-not-registered`, so the app can send the person to sign-up.

4. **Router.** The module's `router.py` handles HTTP only. It parses the request into a Pydantic model, calls one service function and shapes the reply. It never touches SQL, and never imports the repository or the models.

5. **Service and transaction.** The service function owns one transaction per use case:

   ```python
   async with db.app(user_id) as session:
       ...
   ```

   Opening it runs `SELECT set_config('app.user_id', :id, true)` before anything else. The `true` makes the setting transaction-local, so it cannot leak to the next user of a pooled connection. From then on, the database's row-level security filters every row. Only `giv.core.db` opens sessions or sets `app.user_id`.

6. **Repository.** `repository.py` holds the SQL and returns plain records. A row the caller may not see is simply not there, so the service turns a missing row into a 404, never a 403. A stranger cannot even learn that a circle exists.

7. **Side effects in the same transaction.** If the use case sends a message, the service writes a `notification_outbox` row through `giv.core.outbox`, inside the same transaction. If the call shows health data, `giv.core.audit` writes a `read` row to `audit_log`. Both commit, or roll back, together with the change itself.

8. **Reply or error.** Success returns camelCase JSON. Any error becomes an RFC 9457 body, sent as `application/problem+json`, with `type` set to `urn:giv:problem:<code>`. Database refusals are mapped: a unique clash is 409, a failed check is 422, and a row-level security refusal is 404. Codes and statuses: [conventions/errors.md](../conventions/errors.md).

## The worked example: GET /v1/config

- It serves ACC-01 (Welcome), HOME-01 (the Home tile flags) and HOME-06 (the bottom tabs).
- It reads `app_config_entries`, `feature_flags` and `feature_flag_overrides`, and writes nothing. These are reference data: the app key may read them.
- The Welcome screen needs it before sign-in, so a token is optional. A token that is sent is still checked, and the caller's own flag overrides then apply.
- Its spec folder is `docs/specs/HOME-06-bottom-tabs/`. Its tests are tagged with the AC-HOME-06 criteria they prove.
- Copy its shape for every new call: spec folder, tests tagged by criterion, router, service, repository, then `uv run poe docs` to rebuild the contract.

## Where the rules live

| Rule | Home in the code |
|---|---|
| Token check, identity lookup | `giv.core.auth` |
| Sessions, `app.user_id`, service purposes | `giv.core.db` |
| Outbox rows | `giv.core.outbox` |
| Read and permission-change audit rows (A10) | `giv.core.audit` |
| If-Match and ETag (A5) | `giv.core.concurrency` |
| Error bodies and database error mapping | `giv.api.errors` |
| Log redaction | `giv.core.logging` |
