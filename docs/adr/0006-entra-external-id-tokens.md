---
id: ADR-0006
title: Entra External ID tokens, checked against the issuer's published keys
status: Proposed
date: 2026-12-23
---

# ADR-0006: Entra External ID tokens, checked against the issuer's published keys

## Context and problem

People sign in with Microsoft Entra External ID. It checks the password and sends the one-time code; giv never receives a password (ACC-02.14). The API must trust each call's token and find the giv user behind it.

## Decision drivers

- No passwords in giv.
- Every call is checked, quickly, without a round trip to the issuer.
- Local development and tests must work without a real tenant, and that shortcut must be impossible to switch on anywhere else.

## Considered options

1. Check each token's signature against the issuer's published keys (JWKS), cached, plus its issuer, audience and expiry. Find the user through `user_identities`.
2. Ask the issuer about every token (introspection).
3. Our own sessions after a one-off check.

## Decision outcome

Chosen: option 1.

- `giv.core.auth` checks the signature against the issuer's JWKS, cached and refreshed when a token names an unknown key. It then checks the issuer, the audience and the expiry.
- The user is found through `user_identities` by issuer, tenant id and object id (`oid`). `oid` is stable across applications; `sub` is per application. The lookup runs under the service purpose `identity_lookup` and is cached briefly.
- A valid token with no giv account gets a 403 `account-not-registered`, so the app can finish sign-up (A3).
- A stand-in issuer mints tokens with the same claims on developer machines and in tests only. Start-up refuses to run it unless `GIV_ENVIRONMENT` is `local` or `test`.

## Consequences

Good:

- No passwords and no session store in giv.
- Calls are checked locally, in microseconds, after the first key fetch.

Bad:

- A revoked account keeps working until its token expires, so token lifetimes must stay short (an Entra setting, unchecked).
- The stand-in issuer must copy the real claims exactly, or tests pass on claims production never sends.

## Confirmation

- Unit tests for the token check: wrong issuer, wrong audience, expired, bad signature and unknown key all give 401.
- A start-up test: the stand-in issuer refuses to run outside `local` and `test`.

## More information

- Unchecked: the issuer URL format and the claims (`oid`, `tid`, `email`) for External ID tenants. Step 3 of the build checks them against a test tenant.
- Open: A-ACC-1, whether giv's own screens call Entra or Entra's hosted page is used. Either way, the API checks the same tokens.
