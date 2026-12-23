---
id: ADR-0009
title: OpenTelemetry traces and redacted JSON logs, sent to Application Insights
status: Proposed
date: 2026-12-23
---

# ADR-0009: OpenTelemetry traces and redacted JSON logs, sent to Application Insights

## Context and problem

When something fails at night, the on-call person needs to follow one request or one job across the API, the database and the worker. The team's schema notes already send job errors to Application Insights. Every log line and trace must stay free of health data.

## Decision drivers

- One request id links every log line, span and error body of a call.
- Health data, tokens and email addresses never reach a log or a span.
- Standard tools, so the backend can change without touching the code.

## Considered options

1. OpenTelemetry traces exported to Application Insights, and structured JSON logs (structlog) with a redaction step.
2. The Application Insights SDK directly, and plain text logs.
3. Logs only, no tracing.

## Decision outcome

Chosen: option 1.

- Traces: OpenTelemetry, exported through the Azure Monitor distribution when a connection string is set, and switched off when it is not (unchecked: distribution options for Python 3.14).
- Logs: structlog, JSON in the cloud and readable text on a developer machine, through `giv.core.logging.get_logger`. A redaction step runs before any handler sees an event: it removes values under sensitive key names, anything wrapped in `Sensitive`, and bearer tokens and email addresses found inside strings.
- Only the `giv` logger namespace is exported, so library logs that skip our redaction stay local (unchecked: exporter option).
- Uvicorn's access log is replaced by our own: route template, status, duration and request id.
- Span attributes carry ids and route templates only. SQL statements are recorded without their parameters.

## Consequences

Good:

- A request id from an error body finds every related line and span.
- Moving off Application Insights changes the exporter, not the code.

Bad:

- Redaction can hide useful detail; log ids, never values.
- A new library that logs on its own needs checking before its logs are exported.
- FastAPI (from 0.168) has its own OpenTelemetry layer. It switches itself on once any provider is set, as `configure_azure_monitor` does, and then exports its own spans, metrics and log records. These bypass standard logging, so `logger_name="giv"` does not filter them. Its record of an error that gets past our middleware carries the error's message; our middleware stops every error except one raised after a reply has started. Before a connection string is set anywhere: decide on `FastAPI(telemetry={"logs": False})`, and turn off the distribution's own FastAPI instrumentation so calls are not traced twice (option name unchecked).

## Confirmation

- `tests/security/test_logs_no_sensitive_values.py` plants marked values and fails if any reaches a log line.
- Review item: span attributes and new log events carry no health data.

## More information

- Logging rules: [conventions/logging.md](../conventions/logging.md).
