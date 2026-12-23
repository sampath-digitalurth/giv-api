"""HTTP layer of the home module: parse, call the service, shape the reply. No rules here."""

from typing import Annotated

from fastapi import APIRouter, Query

from giv.core.auth import OptionalUser
from giv.core.db import Db
from giv.core.types import Platform
from giv.core.web import meta, problem_responses
from giv.modules.home import service
from giv.modules.home.schemas import AppConfigResponse, AppVersionText

router = APIRouter(tags=["home"])


@router.get(
    "/config",
    summary="App configuration: bottom tabs and feature flags",
    response_model=AppConfigResponse,
    responses=problem_responses(401),
    openapi_extra=meta(requirements=["HOME-06", "HOME-01"], phi=False, optional_auth=True),
)
async def get_config(
    db: Db,
    user: OptionalUser,
    platform: Annotated[Platform, Query(description="The app's platform.")],
    app_version: Annotated[
        AppVersionText, Query(alias="appVersion", description="The app's version, such as 1.0.0.")
    ],
) -> AppConfigResponse:
    """Signed-in or not: the Welcome screen asks before sign-in, Home after. A bad token is still 401."""
    config = await service.get_app_config(
        db,
        user_id=user.user_id if user else None,
        platform=platform,
        app_version=app_version,
    )
    return AppConfigResponse(bottom_tabs=config.bottom_tabs, flags=config.flags)
