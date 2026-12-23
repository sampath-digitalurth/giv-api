"""Rendering an email from its template (notifications module): the highest active version
for the code, channel and locale; a missing value fails and names only the template; only
the service key may read templates.
"""

from typing import Any, Final
from uuid import UUID

import pytest
from sqlalchemy.exc import DBAPIError

from giv.core.db import Database, ServicePurpose
from giv.core.db.errors import INSUFFICIENT_PRIVILEGE, sqlstate
from giv.modules.notifications.public import (
    DEFAULT_LOCALE,
    RenderedEmail,
    TemplateNotFound,
    TemplateRenderFailed,
    render_email,
)
from tests.support.families import CARER_A1
from tests.support.rows import add_template

pytestmark = pytest.mark.db

CODE: Final = "sample_welcome"
VALUES: Final = {"first_name": "Samplename"}


async def render(database: Database, values: Any, *, locale: str = DEFAULT_LOCALE) -> RenderedEmail:
    async with database.service(ServicePurpose.OUTBOX_RELAY) as session:
        return await render_email(session, template_code=CODE, values=values, locale=locale)


async def test_placeholders_are_filled(database: Database, superuser: Any) -> None:
    await add_template(superuser, CODE, subject="Welcome, $first_name", body="Hello $first_name.")
    rendered = await render(database, VALUES)
    assert rendered.subject.reveal() == "Welcome, Samplename"
    assert rendered.text.reveal() == "Hello Samplename."


async def test_the_highest_active_version_is_used(database: Database, superuser: Any) -> None:
    await add_template(superuser, CODE, body="Old text", version=1)
    await add_template(superuser, CODE, body="New text", version=2)
    await add_template(superuser, CODE, body="Draft text", version=3, is_active=False)
    assert (await render(database, VALUES)).text.reveal() == "New text"


async def _render_in_french(database: Database) -> None:
    await render(database, VALUES, locale="fr-FR")


async def _render_in_english(database: Database) -> None:
    await render(database, VALUES)


@pytest.mark.parametrize(
    ("template", "attempt"),
    [
        ({"is_active": False}, _render_in_english),
        ({"channel": "push"}, _render_in_english),
        ({}, _render_in_french),
    ],
    ids=["inactive", "other-channel", "other-locale"],
)
async def test_without_an_active_template_nothing_is_rendered(
    database: Database, superuser: Any, template: dict[str, Any], attempt: Any
) -> None:
    await add_template(superuser, CODE, body="Hello.", **template)
    with pytest.raises(TemplateNotFound):
        await attempt(database)


async def _render_without_values(database: Database) -> None:
    await render(database, {})


async def test_a_missing_value_fails_and_names_only_the_template(
    database: Database, superuser: Any
) -> None:
    await add_template(superuser, CODE, body="Hello $first_name.")
    with pytest.raises(TemplateRenderFailed) as caught:
        await _render_without_values(database)
    assert str(caught.value) == CODE
    assert caught.value.__cause__ is None


async def _render_with_the_app_key(database: Database, user_id: UUID) -> None:
    async with database.app(user_id) as session:
        await render_email(session, template_code=CODE, values=VALUES)


async def test_the_app_key_may_not_read_templates(database: Database, superuser: Any) -> None:
    await add_template(superuser, CODE, body="Hello $first_name.")
    with pytest.raises(DBAPIError) as caught:
        await _render_with_the_app_key(database, CARER_A1.user_id)
    assert sqlstate(caught.value) == INSUFFICIENT_PRIVILEGE
