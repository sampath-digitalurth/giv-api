"""The FastAPI app factory: `uvicorn giv.api.app:create_app --factory`.

Start-up builds the Database, the token verifier and the identity resolver into app.state;
shut-down closes them. Nothing connects until the first request.
"""

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

import httpx
from fastapi import FastAPI

from giv import __version__
from giv.api.errors import install_error_handlers
from giv.api.health import router as health_router
from giv.api.middleware import RequestContextMiddleware
from giv.api.openapi import operation_id
from giv.api.routers import api_router
from giv.core.auth.identity import IdentityResolver
from giv.core.auth.jwks import KeySource, RemoteJwks, StaticJwks
from giv.core.auth.stand_in import StandInIssuer
from giv.core.auth.tokens import TokenVerifier
from giv.core.config import Settings, get_settings
from giv.core.db import Database
from giv.core.logging import configure_logging
from giv.core.tracing import configure_tracing
from giv.core.web import problem_responses

JWKS_TIMEOUT_SECONDS = 5.0


def create_app(
    settings: Settings | None = None, *, stand_in: StandInIssuer | None = None
) -> FastAPI:
    """Build the app. Tests pass their own settings and an in-memory stand-in issuer."""
    settings = settings or get_settings()
    configure_logging(settings)
    configure_tracing(settings, service_name="giv-api")

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        database = Database(settings)
        http_client: httpx.AsyncClient | None = None
        keys: KeySource
        if settings.auth_stand_in:
            issuer = stand_in or StandInIssuer.from_file(
                settings.auth_stand_in_key_file,
                issuer=settings.auth_issuer,
                audience=settings.auth_audience,
            )
            keys = StaticJwks(issuer.jwks())
        else:
            if settings.auth_jwks_url is None:  # settings validation already requires it
                msg = "GIV_AUTH_JWKS_URL is not set"
                raise RuntimeError(msg)
            http_client = httpx.AsyncClient(timeout=JWKS_TIMEOUT_SECONDS)
            keys = RemoteJwks(
                settings.auth_jwks_url,
                client=http_client,
                cache_seconds=settings.auth_jwks_cache_seconds,
            )
        app.state.settings = settings
        app.state.database = database
        app.state.token_verifier = TokenVerifier(
            issuer=settings.auth_issuer,
            audience=settings.auth_audience,
            keys=keys,
            leeway_seconds=settings.auth_leeway_seconds,
        )
        app.state.identity_resolver = IdentityResolver(
            database, cache_seconds=settings.identity_cache_seconds
        )
        try:
            yield
        finally:
            if http_client is not None:
                await http_client.aclose()
            await database.dispose()

    app = FastAPI(
        title="giv API",
        version=__version__,
        lifespan=lifespan,
        docs_url="/docs" if settings.api_docs_enabled else None,
        redoc_url=None,
        openapi_url="/openapi.json" if settings.api_docs_enabled else None,
        generate_unique_id_function=operation_id,
        # Every /v1 route can answer these; routes add their own (401, 404, 409, 412, 428 ...).
        responses=problem_responses(422, 500),
    )
    install_error_handlers(app)
    app.add_middleware(RequestContextMiddleware)
    app.include_router(health_router)
    app.include_router(api_router)
    return app
