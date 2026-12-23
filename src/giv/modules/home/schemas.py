"""Request and response bodies of the home module. JSON is camelCase (ApiModel)."""

from typing import Annotated

from pydantic import Field, StringConstraints

from giv.core.web import ApiModel

AppVersionText = Annotated[
    str, StringConstraints(pattern=r"^[0-9]{1,4}(\.[0-9]{1,4}){0,2}$", max_length=14)
]


class AppConfigResponse(ApiModel):
    bottom_tabs: list[str] | None = Field(
        description=(
            "Tabs to show, in order (HOME-06.2). Names the app does not know are passed "
            "through for it to ignore (HOME-06.11). null means none is in effect or the stored "
            "value is not a list of text values: use the value bundled with the app (HOME-06.10)."
        ),
        examples=[["home"]],
    )
    flags: dict[str, bool] = Field(
        description=(
            "Every feature flag, worked out for this platform, app version and user "
            "(HOME-01.8). A flag the app does not find here is off."
        ),
        examples=[{"home_tile_sam": False}],
    )
