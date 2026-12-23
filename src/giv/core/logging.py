"""Structured logs with a redaction step (ADR-0009).

Every line is JSON (or readable text locally) and carries the request id. Before anything
is written, the redactor removes values under sensitive keys, any Sensitive value, bearer
tokens and email addresses. Exceptions are logged as their type and stack frames only:
exception messages can quote data (a unique-key error quotes the clashing email), so they
never reach a log line.

Use: `log = get_logger(__name__)`, then `log.info("invitation_created", circle_id=str(cid))`.
"""

import logging
import re
import sys
import traceback
from collections.abc import Mapping
from typing import IO, Final

import structlog
from structlog.contextvars import bind_contextvars, clear_contextvars, get_contextvars
from structlog.typing import EventDict, Processor, WrappedLogger

from giv.core.config import Settings
from giv.core.privacy import REDACTED, Sensitive, is_sensitive_key

_BEARER: Final = re.compile(r"(?i)\bbearer\s+[\w.~+/=-]+")
_JWT: Final = re.compile(r"\beyJ[\w-]{5,}\.[\w-]{5,}\.[\w-]*")
_EMAIL: Final = re.compile(r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+")
_MAX_DEPTH: Final = 6
_MAX_STACK: Final = 4000


def scrub_text(text: str) -> str:
    """Remove bearer tokens, JWTs and email addresses from free text."""
    text = _BEARER.sub(f"Bearer {REDACTED}", text)
    text = _JWT.sub(REDACTED, text)
    return _EMAIL.sub("[email]", text)


def _clean(key: str | None, value: object, depth: int) -> object:
    if isinstance(value, Sensitive) or (key is not None and is_sensitive_key(key)):
        return REDACTED
    if value is None or isinstance(value, bool | int | float):
        return value
    if depth >= _MAX_DEPTH:
        return REDACTED
    if isinstance(value, str):
        return scrub_text(value)
    if isinstance(value, Mapping):
        return {str(k): _clean(str(k), v, depth + 1) for k, v in value.items()}
    if isinstance(value, list | tuple | set | frozenset):
        return [_clean(key, v, depth + 1) for v in value]
    return scrub_text(str(value))


def redact(_logger: WrappedLogger, _method: str, event_dict: EventDict) -> EventDict:
    """structlog processor: the last step before a line is rendered."""
    return {
        key: value if key.startswith("_") else _clean(key, value, 0)
        for key, value in event_dict.items()
    }


def safe_exception(_logger: WrappedLogger, _method: str, event_dict: EventDict) -> EventDict:
    """Replace exc_info with the exception's type and stack frames, never its message."""
    exc_info = event_dict.pop("exc_info", None)
    if not exc_info:
        return event_dict
    if exc_info is True:
        exc_info = sys.exc_info()
    elif isinstance(exc_info, BaseException):
        exc_info = (type(exc_info), exc_info, exc_info.__traceback__)
    if isinstance(exc_info, tuple) and len(exc_info) == 3 and exc_info[0] is not None:
        event_dict["exc_type"] = exc_info[0].__name__
        event_dict["stack"] = "".join(traceback.format_tb(exc_info[2]))[-_MAX_STACK:]
    return event_dict


def configure_logging(settings: Settings, *, stream: IO[str] | None = None) -> None:
    """Send structlog and standard-library logs through one redacting pipeline."""
    shared: list[Processor] = [
        structlog.contextvars.merge_contextvars,
        structlog.stdlib.add_log_level,
        structlog.stdlib.add_logger_name,
        structlog.processors.TimeStamper(fmt="iso", utc=True),
        safe_exception,
        redact,
    ]
    structlog.configure(
        processors=[*shared, structlog.stdlib.ProcessorFormatter.wrap_for_formatter],
        logger_factory=structlog.stdlib.LoggerFactory(),
        wrapper_class=structlog.stdlib.BoundLogger,
        cache_logger_on_first_use=False,
    )
    renderer: Processor = (
        structlog.processors.JSONRenderer()
        if settings.log_json
        else structlog.dev.ConsoleRenderer(colors=False)
    )
    formatter = structlog.stdlib.ProcessorFormatter(
        foreign_pre_chain=shared,
        processors=[structlog.stdlib.ProcessorFormatter.remove_processors_meta, renderer],
    )
    handler = logging.StreamHandler(stream or sys.stdout)
    handler.setFormatter(formatter)
    root = logging.getLogger()
    root.handlers[:] = [handler]
    root.setLevel(settings.log_level)
    # Uvicorn's own handlers would bypass redaction: route its loggers through ours.
    for name in ("uvicorn", "uvicorn.error", "uvicorn.access"):
        uvicorn_logger = logging.getLogger(name)
        uvicorn_logger.handlers.clear()
        uvicorn_logger.propagate = True
    # HTTP client libraries log the full URL of each call they make, ids and query included.
    for name in ("httpx", "httpcore", "azure"):
        logging.getLogger(name).setLevel(logging.WARNING)


def get_logger(name: str) -> structlog.stdlib.BoundLogger:
    logger: structlog.stdlib.BoundLogger = structlog.stdlib.get_logger(name)
    return logger


def bind_request_context(request_id: str) -> None:
    """Start a fresh log context for one request or job run."""
    clear_contextvars()
    bind_contextvars(request_id=request_id)


def bind_log_context(**values: str) -> None:
    bind_contextvars(**values)


def clear_log_context() -> None:
    clear_contextvars()


def current_request_id() -> str | None:
    value = get_contextvars().get("request_id")
    return value if isinstance(value, str) else None
