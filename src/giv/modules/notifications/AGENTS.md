# Module: notifications

Status: the email path works end to end (queue, relay, render, send) with the fake sender.
The invite email itself (NOT-05) comes with CIR-04.

## What it owns

| Sub-feature | Server part |
| --- | --- |
| NOT-05 Account invite email | The template, its rendering and the relay's send |

Tables: `notification_templates` (this module), `notification_outbox` and
`notification_deliveries` (written through `giv.core.outbox` and `giv.worker.relay`).

## Rules for this module

- Modules never send. They queue with `enqueue_email(session, ...)` in the same
  transaction as the change that causes the message.
- The dedupe key makes a repeat harmless: build it from what makes the message unique.
- Payloads never name the person cared for (NOT-05). A link goes in only encrypted, under
  `link_enc` (A9); the relay blanks it after sending.
- Templates use `$placeholders`. A missing value fails the message; it never sends half-filled.
- `last_error` and log lines hold error class names and ids, never addresses or text.
- Only the service key reads templates, so rendering happens in the worker.

## Files

`service.py` (render_email), `repository.py`, `models.py`, `errors.py`, `public.py`
(what the worker imports).

After a change: `uv run poe verify-fast`, then `uv run poe test-db` when Docker is running.
