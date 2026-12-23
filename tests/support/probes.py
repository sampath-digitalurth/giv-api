"""Routes that exist only in tests, mounted under /test by tests.support.app.build_app.

They reach the sign-in dependencies, an unhandled error and a database refusal without
needing a real call that does so. They are kept out of the OpenAPI document.
"""

from typing import Annotated

from fastapi import APIRouter, Query
from sqlalchemy.exc import DBAPIError

from giv.core.auth import CurrentUser, OptionalUser
from tests.support.planted import PLANTED_DETAIL, PLANTED_EMAIL

probe_router = APIRouter(prefix="/test", include_in_schema=False)


class PlantedError(Exception):
    """An error nobody handles. Its message quotes planted values that must never be logged."""


class FakeDriverError(Exception):
    """Stands in for a database driver error: a SQLSTATE, and a message that quotes data."""

    def __init__(self, message: str, state: str) -> None:
        super().__init__(message)
        self.sqlstate = state


@probe_router.get("/me")
async def probe_me(user: CurrentUser) -> dict[str, str]:
    return {"userId": str(user.user_id)}


@probe_router.get("/maybe")
async def probe_maybe(user: OptionalUser) -> dict[str, str | None]:
    return {"userId": str(user.user_id) if user else None}


@probe_router.get("/items/{item_id}")
async def probe_item(item_id: str) -> dict[str, str]:
    return {"itemId": item_id}


@probe_router.get("/boom")
async def probe_boom() -> None:
    message = f"could not save {PLANTED_EMAIL}: {PLANTED_DETAIL}"
    raise PlantedError(message)


@probe_router.get("/database-error")
async def probe_database_error(state: Annotated[str, Query(pattern=r"^[0-9A-Z]{5}$")]) -> None:
    message = f"Key (email)=({PLANTED_EMAIL}) already exists: {PLANTED_DETAIL}"
    raise DBAPIError("SELECT 1", None, FakeDriverError(message, state))
