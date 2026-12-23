"""The app under test: settings, the app with its probe routes, and a client that runs it."""

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from typing import IO, Any, Final

import httpx
from fastapi import FastAPI
from pydantic import SecretStr

from giv.api.app import create_app
from giv.core.auth.stand_in import StandInIssuer
from giv.core.config import Environment, Settings
from giv.core.logging import configure_logging
from tests.support.auth import AUDIENCE
from tests.support.families import STAND_IN_ISSUER
from tests.support.probes import probe_router

NOWHERE: Final = "postgresql+asyncpg://nobody@127.0.0.1:1/none"
"""A database URL that refuses every connection: tests without PostgreSQL use it."""

BASE_URL: Final = "http://giv.test"


def make_settings(
    *, app_url: str = NOWHERE, service_url: str = NOWHERE, **overrides: Any
) -> Settings:
    """Test settings. They never read .env or the GIV_* environment of the machine."""
    values: dict[str, Any] = {
        "environment": Environment.TEST,
        "database_url_app": SecretStr(app_url),
        "database_url_service": SecretStr(service_url),
        "database_pool_size": 2,
        "auth_issuer": STAND_IN_ISSUER,
        "auth_audience": AUDIENCE,
        "auth_stand_in": True,
        "identity_cache_seconds": 0,
        "email_backend": "fake",
        "log_level": "INFO",
        "log_json": True,
        "api_docs_enabled": False,
    }
    values.update(overrides)
    return Settings(_env_file=None, **values)


def build_app(
    settings: Settings, issuer: StandInIssuer, *, log_stream: IO[str] | None = None
) -> FastAPI:
    """The real app, plus the probe routes under /test. Logs go to log_stream when given."""
    app = create_app(settings, stand_in=issuer)
    app.include_router(probe_router)
    if log_stream is not None:
        configure_logging(settings, stream=log_stream)
    return app


@asynccontextmanager
async def serve(app: FastAPI) -> AsyncIterator[httpx.AsyncClient]:
    """Run the app's start-up and shut-down around an in-process client."""
    async with app.router.lifespan_context(app):
        transport = httpx.ASGITransport(app=app)
        async with httpx.AsyncClient(transport=transport, base_url=BASE_URL) as client:
            yield client
