"""Request context and the access log (ADR-0009). Plain ASGI, so it wraps every route.

- Gives each request an id, returned in X-Request-ID. A caller's id is kept when it looks
  safe, so the apps can quote it in support requests.
- Writes one access line per request: method, route template (never the real path, which
  can hold ids), status and duration.
- Turns an error nobody handled into a 500 problem reply. Only the error's type and stack
  frames are logged, never its message.
"""

import re
import secrets
import time
from typing import Final

from fastapi.routing import iter_route_contexts
from starlette.datastructures import Headers, MutableHeaders
from starlette.types import ASGIApp, Message, Receive, Scope, Send

from giv.api.errors import internal_error_response
from giv.core.logging import bind_request_context, clear_log_context, get_logger

REQUEST_ID_HEADER: Final = "X-Request-ID"
_SAFE_REQUEST_ID: Final = re.compile(r"[A-Za-z0-9-]{8,64}")

log = get_logger("giv.access")


def route_template(scope: Scope) -> str:
    """The template of the route that answered, with every router prefix: "/v1/config".

    FastAPI keeps an included route as it was declared ("/config") and holds the prefixes
    apart, so the template comes from the app's route contexts. A router can be included
    under more than one prefix; the request path picks the one that answered.
    """
    route = scope.get("route")
    if route is None:
        return "unmatched"
    path = _route_path(scope)
    for context in iter_route_contexts(getattr(scope.get("app"), "routes", [])):
        if context.route is route and context.path_regex.match(path):
            return context.path_format or "unmatched"
    declared: str | None = getattr(route, "path_format", None)
    return declared or "unmatched"


def _route_path(scope: Scope) -> str:
    """The path the router matched: the request path less any root path a proxy added."""
    path = str(scope["path"])
    root_path = str(scope.get("root_path", ""))
    if root_path and path.startswith(f"{root_path}/"):
        return path[len(root_path) :]
    return path


class _ResponseState:
    __slots__ = ("started", "status")

    def __init__(self) -> None:
        self.started = False
        self.status = 500


class RequestContextMiddleware:
    def __init__(self, app: ASGIApp) -> None:
        self.app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        incoming = Headers(scope=scope).get(REQUEST_ID_HEADER)
        request_id = (
            incoming if incoming and _SAFE_REQUEST_ID.fullmatch(incoming) else secrets.token_hex(16)
        )
        bind_request_context(request_id)
        state = _ResponseState()
        started = time.perf_counter()

        async def send_with_id(message: Message) -> None:
            if message["type"] == "http.response.start":
                state.started = True
                state.status = int(message["status"])
                MutableHeaders(scope=message).append(REQUEST_ID_HEADER, request_id)
            await send(message)

        try:
            await self.app(scope, receive, send_with_id)
        except Exception as exc:
            log.error("unhandled_error", exc_info=exc)
            if state.started:
                raise
            await internal_error_response()(scope, receive, send_with_id)
        finally:
            log.info(
                "request",
                method=scope.get("method"),
                route=route_template(scope),
                status=state.status,
                duration_ms=round((time.perf_counter() - started) * 1000, 1),
            )
            clear_log_context()
