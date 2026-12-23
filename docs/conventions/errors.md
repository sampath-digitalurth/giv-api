# Error conventions

Every error leaves the API in one shape: RFC 9457 problem details, sent as `application/problem+json`. `giv.api.errors` builds the body and maps database refusals; services raise the errors.

## Rules

| Rule | Check |
|---|---|
| Every error body is problem details with `type` set to `urn:giv:problem:<code>`, a title, the status and our code | `unit tests for giv.api.errors` |
| Every error code and its status are listed in docs/generated/errors.md, rebuilt from the code | `poe docs-check` |
| Database refusals map as listed below: unique and foreign key to 409, check and not-null to 422, row-level security to 404 | `unit tests for giv.api.errors` |
| A row the caller may not see is 404, never 403 | `tests/security/test_outsider_gets_404.py` |
| Validation errors list field paths and messages, never the input values | `unit tests for giv.api.errors` |
| An unexpected error returns 500 internal-error with the request id and no detail | `unit tests for giv.api.errors` |
| Module error classes subclass a type from giv.core.errors and keep its status | `Review item` |
| Services raise errors; routers never build error bodies | `Review item` |
| Detail text never holds health data, an email address or a token | `Review item` |

## Codes and statuses

- `unauthenticated`, 401: no token, or a token that is badly signed, expired or meant for another audience.
- `account-not-registered`, 403: a valid token with no giv account yet. The app sends the person to sign-up.
- `not-found`, 404: no such row, or a row the caller may not see.
- `conflict`, 409: a unique clash, or a row that other rows still point to.
- `precondition-failed`, 412: the `If-Match` stamp is stale.
- `validation-failed`, 422: the request, or a database CHECK, refused the values.
- `precondition-required`, 428: an edit sent with no `If-Match`.
- `internal-error`, 500: anything unexpected.
- `service-unavailable`, 503: the database or another dependency is down.

## Database refusals

- `23505` unique violation: 409 `conflict`.
- `23503` foreign key violation: 409 `conflict`.
- `23514` check violation: 422 `validation-failed`.
- `23502` not-null violation: 422 `validation-failed`.
- `42501` insufficient privilege, which is how a row-level security refusal arrives: 404 `not-found`.

Map refusals in `giv.api.errors` only. A service that expects a clash, such as the sign-up race (A3), catches it itself and reads the existing row instead.

## Module errors

- A module's `errors.py` subclasses a type from `giv.core.errors` and keeps its status, for example a narrower 409 for "this person is already a member".
- Codes are lower case with hyphens, such as `invitation-expired`.
- Each new code appears in `docs/generated/errors.md` after `uv run poe docs`.

## The body

A sketch; the contract lists the exact fields.

```json
{
  "type": "urn:giv:problem:precondition-failed",
  "title": "Precondition failed",
  "status": 412,
  "code": "precondition-failed",
  "detail": "This item changed since you last read it."
}
```

Every error body also lets the caller quote the request id, so the on-call person can find the log lines.
