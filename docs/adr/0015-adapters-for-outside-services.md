---
id: ADR-0015
title: Adapters behind small interfaces for outside services
status: Proposed
date: 2026-12-23
---

# ADR-0015: Adapters behind small interfaces for outside services

## Context and problem

giv talks to outside services: Azure Communication Services for email now, APNs and FCM for push later, and Key Vault for secrets. Tests must run without them, a provider may change, and only the worker should ever send anything.

## Decision drivers

- Tests and local runs never call a real provider.
- A provider can be swapped by changing one file.
- Only the worker sends; the API writes outbox rows instead.

## Considered options

1. A small interface per service in `src/giv/adapters/`, a real implementation, and a fake for tests and local use.
2. Call each provider's SDK directly where it is needed.

## Decision outcome

Chosen: option 1.

- Email: an interface with a send method, an Azure Communication Services implementation, and a fake that keeps messages in memory and never logs their content.
- Push: the interface only, until push arrives.
- Key Vault: a small secret source, with a fake.
- Only the worker imports the email and push adapters. Modules never import adapters at all.

## Consequences

Good:

- Tests run offline and fast, and can make a provider fail on purpose to test retries.
- Changing provider touches one adapter.

Bad:

- Each real adapter needs its own check against a sandbox, because the fakes cannot prove the provider's behaviour (unchecked until then).

## Confirmation

- import-linter: modules cannot import `giv.adapters`, and the API cannot import the email or push adapters.

## More information

- How the relay uses the email adapter: [architecture/worker.md](../architecture/worker.md).
