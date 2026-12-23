# API conventions

How every call looks from the phone. The contract, `contracts/openapi.json`, is generated from the code by `uv run poe docs`; the mobile lanes build against it.

## Rules

| Rule | Check |
|---|---|
| Every route declares its requirement IDs and whether it shows health data, with openapi_extra=meta(requirements=[...], phi=...) | `poe checks: traceability` |
| No token, email address or health field in any path or query | `tests/security/test_routes_no_sensitive_params.py` |
| Every call that shows health data (phi=True) writes a read audit row | `tests/security/test_phi_calls_audited.py` |
| A caller outside the circle gets 404 from every circle call | `tests/security/test_outsider_gets_404.py` |
| Every edit carries If-Match: 412 when the stamp is stale, 428 when it is missing | `tests/api/test_edit_calls_need_if_match.py` |
| contracts/openapi.json is regenerated with uv run poe docs, never edited by hand | `tests/contract/test_openapi_snapshot.py` |
| The generated endpoint list matches the code | `poe docs-check` |
| Paths start with /v1 | `Review item` |
| JSON fields are camelCase, through giv.core.web.ApiModel | `Review item` |
| Paths use nouns and plural collections, such as /v1/circles/{circle_id}/invitations | `Review item` |
| Ids in paths and bodies are UUIDs | `Review item` |
| Reads of editable things return an ETag taken from updated_at | `Review item` |
| A breaking change is approved by the API lead and a mobile reviewer | `Review item` |
| Lists page with a cursor once they can grow, never with offsets | `Review item` |

## A route, in outline

```python
@router.get(
    "/config",
    summary="Configuration for the Welcome screen, Home tiles and bottom tabs",
    openapi_extra=meta(requirements=["ACC-01", "HOME-01", "HOME-06"], phi=False),
)
async def get_config(...) -> ConfigResponse:
    ...
```

The real code is in `src/giv/modules/home/router.py`. `meta()` comes from `giv.core.web`.

## Methods and statuses

- `GET` reads and never writes, apart from read audit rows.
- `POST` creates a thing or runs an action. A create returns 201.
- `PATCH` edits and always carries `If-Match`.
- `DELETE` is rare. User data is never deleted (C6): removing a member or cancelling an invitation changes a status.
- An action with no body to return answers 204.

## Repeat-safe writes

Phones retry on a weak signal. Each write's `design.md` says what a repeat does. The first-slice data model already settles four cases: finish onboarding once (A2), the sign-up race (A3), one survey run (C8, once agreed) and the outbox dedupe key. Where no guard fits, the design proposes one to the database owner before the code is written.

## Edits and versions (A5)

- A read of an editable thing returns `ETag`, made from its `updated_at`.
- An edit sends it back in `If-Match`. If the row changed since, the edit gets 412 `precondition-failed`; with no header it gets 428 `precondition-required`.
- `giv.core.concurrency` does both checks. Do not write your own.

## Times and zones

- Times are ISO 8601 with a UTC offset.
- Time zones are IANA names, such as `Europe/London`.

## What never goes in a URL

Tokens, invite codes, email addresses, names and any health detail travel in request bodies or headers, never in a path or query (A9, ONB-06.11). Paths carry UUIDs only.

## Versions

- Adding a call or an optional field is not breaking.
- Removing or renaming a field, making one required or changing its meaning is breaking. The breaking-change check flags it, and CODEOWNERS brings in a mobile reviewer.
- A breaking change that cannot be avoided gets a new version path for the changed calls. The old one stays until no supported app version uses it.
