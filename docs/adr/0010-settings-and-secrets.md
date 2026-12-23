---
id: ADR-0010
title: Typed settings, checked at start-up, with secrets from Key Vault
status: Proposed
date: 2026-12-23
---

# ADR-0010: Typed settings, checked at start-up, with secrets from Key Vault

## Context and problem

The API, the worker and the jobs need database logins, the issuer and audience for tokens, the invite-link key, the email sender and the telemetry connection. A missing or wrong setting should stop the process at start-up, not fail a user's call at night. No secret may sit in a file.

## Decision drivers

- One typed place that lists every setting.
- Fail fast on a missing or invalid value.
- No secrets in the repository, on developer machines or in images.

## Considered options

1. Typed settings with pydantic-settings, read from environment variables, with secrets from Key Vault through managed identity.
2. Plain environment variables read wherever needed.
3. A settings file per environment, committed to the repository.

## Decision outcome

Chosen: option 1.

- All settings live in one class in `giv.core.config`, with the prefix `GIV_`, and are checked when the process starts.
- `uv run poe docs` lists every setting, its type and its default in `docs/generated/settings.md`.
- In Azure, secret values come from Key Vault through managed identity, for example as Container Apps secret references (unchecked until hosting is confirmed).
- On a developer machine, values come from a `.env` file that is never committed. `.env.example` lists every setting, with safe local values (the stand-in issuer, the fake email sender) and never a secret.
- Guard rails in the settings: the stand-in issuer can only be switched on when `GIV_ENVIRONMENT` is `local` or `test`.

Option 2 scatters settings and hides missing ones until they are used. Option 3 puts secrets in files.

## Consequences

Good:

- A misconfigured release fails at start-up, where the deploy notices it.
- One generated page answers "what does this service need?".

Bad:

- Changing a secret may need a restart of each container (unchecked for Container Apps secret references).

## Confirmation

- `poe docs-check` fails if the settings reference is stale.
- A permission deny rule stops agents reading `.env` files.
- Review item: no secret in any file, template or test.

## More information

- Key rotation: [runbooks/key-rotation.md](../runbooks/key-rotation.md).
