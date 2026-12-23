---
id: ADR-0007
title: The team's outbox table and a relay worker, with no broker
status: Proposed
date: 2026-12-23
---

# ADR-0007: The team's outbox table and a relay worker, with no broker

## Context and problem

Some calls must send something later: an invitation email in the first slice, push reminders after it. The message must go out if and only if the change that caused it commits. The team's schema already has `notification_outbox`, `notification_templates` and `notification_deliveries`.

## Decision drivers

- A message is queued in the same transaction as its change, so neither can happen without the other.
- An outage of the email service loses nothing.
- As few moving parts as possible for the first slice.

## Considered options

1. The team's `notification_outbox`, sent by a relay worker that claims rows with `SKIP LOCKED`.
2. Celery with Redis as the broker.
3. A cloud queue, such as Azure Service Bus.

## Decision outcome

Chosen: option 1.

- The API writes the outbox row in the same transaction as the change, through `giv.core.outbox`.
- The relay (`giv-worker`) claims due rows with `FOR UPDATE SKIP LOCKED`, sends outside the transaction, and records each attempt. Retries come after 1, 5 and 30 minutes; after the fourth failure the row waits for a person. Details: [architecture/worker.md](../architecture/worker.md).
- Scheduled jobs run as Container Apps jobs, one entry point (`giv-job <name>`), each registered with its schedule and service purpose.
- No Redis and no broker in the first slice.

Options 2 and 3 add a service to run, secure and pay for, and still need an outbox to stay consistent with the database.

## Consequences

Good:

- One database, one transaction, one place to look when a message is late.
- Two relays can run side by side without sending twice.

Bad:

- PostgreSQL carries the queue load. That is fine for invitation emails; push reminders at scale may need more.
- Polling adds a few seconds of delay.

## Confirmation

- A worker test: two relays running together send a queued email once.
- import-linter: modules cannot import adapters, so only the worker sends.

## More information

- Open question 4: is a PostgreSQL-only outbox acceptable for the first slice? Default: yes; revisit when push reminders arrive.
