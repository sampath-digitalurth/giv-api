# Logging conventions

Logs help the on-call person follow one request or one job. They must never carry health data. All health data counts as PHI.

## Rules

| Rule | Check |
|---|---|
| Log through giv.core.logging.get_logger; never print() | `tests/architecture/test_banned_patterns.py` |
| No health data, tokens or email addresses in any log line | `tests/security/test_logs_no_sensitive_values.py` |
| A value that must pass through code that might log it is wrapped in Sensitive | `tests/security/test_logs_no_sensitive_values.py` |
| Event names are snake_case and say what happened, such as invitation_created | `Review item` |
| Log ids (UUIDs) and counts, never names, email addresses or text a person typed | `Review item` |
| Never log request or response bodies, outbox payloads or SQL parameters | `Review item` |
| Every API log line carries the request id; every worker line carries the relay or job name | `Review item` |
| Levels: info for business events, warning for handled problems, error for failures that need a person | `Review item` |
| An exception is logged once, where it is handled, with its error class | `Review item` |

## How to log

```python
from giv.core.logging import get_logger

log = get_logger(__name__)

log.info("invitation_created", circle_id=str(circle_id), invitation_id=str(invitation_id))
```

The request id, the route template and, once known, the user's id are added for you from the request context.

## What the redaction step removes

`giv.core.logging` runs a redaction step before any handler sees an event. It removes:

- values under sensitive key names, such as `token`, `authorization`, `password`, `email`, `phone` and health fields;
- anything wrapped in `Sensitive`;
- bearer tokens and email addresses found inside any string.

Redaction is the safety net, not the plan. Do not log those values in the first place.

## Where logs go

- On a developer machine: readable text in the console.
- In the cloud: JSON lines, exported with traces to Application Insights. Only the `giv` logger namespace is exported.
- Uvicorn's access log is off. Our middleware writes one access line per call: route template, status, duration and request id.
- HTTP client libraries (httpx, httpcore and the Azure SDK) log the full URL of every call they make, so they are held at warnings. Do not lower them to debug a call; log the step and its status yourself.
