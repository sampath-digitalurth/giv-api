"""Traces to Application Insights through OpenTelemetry (ADR-0009).

Off unless GIV_APPLICATIONINSIGHTS_CONNECTION_STRING is set. Only loggers under "giv" are
exported, and they are already redacted by giv.core.logging.
"""

import os

from giv.core.config import Settings


def configure_tracing(settings: Settings, *, service_name: str) -> None:
    connection = settings.applicationinsights_connection_string
    if connection is None:
        return
    from azure.monitor.opentelemetry import configure_azure_monitor  # optional at run time

    os.environ.setdefault("OTEL_SERVICE_NAME", service_name)
    configure_azure_monitor(connection_string=connection.get_secret_value(), logger_name="giv")
