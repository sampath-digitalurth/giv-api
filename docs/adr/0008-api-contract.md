---
id: ADR-0008
title: One OpenAPI 3.1 contract, generated from the code
status: Proposed
date: 2026-12-23
---

# ADR-0008: One OpenAPI 3.1 contract, generated from the code

## Context and problem

Two mobile lanes build against the API while it is being written. They need one exact description of every call, and they need to see at once when a change would break an app already on phones.

## Decision drivers

- One file the mobile lanes generate their client from.
- Breaking changes show up in review, before merge.
- One shape for every reply and every error.

## Considered options

1. Generate `contracts/openapi.json` from the code, commit it, and test it.
2. Write the contract by hand first, then the code.
3. No committed contract; the mobile lanes read the running API's docs page.

## Decision outcome

Chosen: option 1.

- `uv run poe docs` writes `contracts/openapi.json` (OpenAPI 3.1) from the FastAPI app. A snapshot test fails if the code and the committed file differ.
- Paths start with `/v1`. JSON uses camelCase, through `giv.core.web.ApiModel`.
- Errors are RFC 9457 problem details, `application/problem+json`, with `type` set to `urn:giv:problem:<code>`.
- Edits carry `If-Match` with the ETag from the last read, taken from `updated_at` (rule A5). A mismatch gets 412; a missing header gets 428.
- Each route declares its requirement IDs and whether it shows health data, with `openapi_extra=meta(requirements=[...], phi=...)`.
- No token, email address or health field in any path or query.
- A breaking-change check compares the contract with main's (oasdiff, unchecked), and CODEOWNERS asks a mobile reviewer to approve any contract change.

## Consequences

Good:

- The contract cannot drift from the code.
- Every call traces back to its requirements.

Bad:

- Design discussions happen in `design.md` before code, since the contract appears only once the code exists.

## Confirmation

- `tests/contract/test_openapi_snapshot.py` and `poe docs-check`.
- `poe checks: traceability`: a call with no requirement ID fails.
- `tests/api/test_edit_calls_need_if_match.py`.
- `tests/security/test_routes_no_sensitive_params.py`.

## More information

- Conventions in detail: [conventions/api.md](../conventions/api.md) and [conventions/errors.md](../conventions/errors.md).
