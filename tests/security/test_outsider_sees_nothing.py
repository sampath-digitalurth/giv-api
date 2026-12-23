"""Row-level security shows nobody another family's rows (AGENTS.md golden rule 6, A1).

Rows are planted for both families and for the outsider in every table that holds
personal data. Then every table, view and partition in schema giv is read with the app
key, as each viewer, the way the API reads. A viewer may see their own family's rows and
reference data; a row that holds another family's ids is a leak. A table the app key may
not read at all (42501) shows nothing, which is fine.

Proven on a real database only, never with mocks (docs/conventions/tests.md).
"""

import hashlib
from typing import Any, Final
from uuid import UUID

import pytest
from sqlalchemy import Text, cast, func, literal_column, select, table, text
from sqlalchemy.exc import DBAPIError

from giv.core.db import Database
from giv.core.db.errors import INSUFFICIENT_PRIVILEGE, sqlstate
from tests.support.families import (
    CARER_A1,
    CARER_A2,
    CARER_B1,
    CIRCLE_A,
    CIRCLE_B,
    FAMILY_A_IDS,
    FAMILY_B_IDS,
    MEMBERSHIP_A2,
    MEMBERSHIP_B1,
    OUTSIDER,
    OUTSIDER_IDS,
    RECIPIENT_A,
    RECIPIENT_B,
    SamplePerson,
)
from tests.support.rows import add_flag, add_outbox_email, add_override

pytestmark = pytest.mark.db

RELATIONS: Final = """
    SELECT c.relname
      FROM pg_class AS c
      JOIN pg_namespace AS n ON n.oid = c.relnamespace
     WHERE n.nspname = 'giv' AND c.relkind IN ('r', 'p', 'v', 'm')
     ORDER BY c.relname
"""

FAMILY_IDS: Final = {"a": FAMILY_A_IDS, "b": FAMILY_B_IDS, "outsider": OUTSIDER_IDS}
VIEWERS: Final[dict[str, tuple[UUID | None, tuple[str, ...]]]] = {
    "outsider": (OUTSIDER.user_id, ("a", "b")),
    "signed-out": (None, ("a", "b", "outsider")),
    "carer-a1": (CARER_A1.user_id, ("b", "outsider")),
    "carer-a2": (CARER_A2.user_id, ("b", "outsider")),
    "carer-b1": (CARER_B1.user_id, ("a", "outsider")),
}
"""Each viewer, and whose rows they must never see."""

_INVITATION: Final = """
    INSERT INTO giv.circle_invitations
      (circle_id, email, role_code, token_hash, expires_at, invited_by)
    VALUES ($1, CAST($2 AS text), 'secondary_caregiver', $3, now() + interval '7 days', $4)
    RETURNING id
"""
_DELIVERY: Final = """
    INSERT INTO giv.notification_deliveries (outbox_id, channel, provider, status)
    VALUES ($1, 'email', 'acs_email', 'accepted')
    RETURNING id
"""
_CONSENT: Final = """
    INSERT INTO giv.consent_records
      (user_id, care_recipient_id, consent_type, document_version, granted)
    VALUES ($1, $2, $3, '1.0', true)
    RETURNING id
"""
_PERMISSION: Final = """
    INSERT INTO giv.membership_permissions (membership_id, permission_code, effect, granted_by)
    VALUES ($1, 'medications.edit', 'allow', $2)
"""
_DEVICE: Final = """
    INSERT INTO giv.user_devices (user_id, platform, push_provider, push_token)
    VALUES ($1, 'ios', 'apns', $2)
    RETURNING id
"""
_DELETION_REQUEST: Final = """
    INSERT INTO giv.account_deletion_requests (user_id, requested_via)
    VALUES ($1, 'in_app')
    RETURNING id
"""
_CAREGIVER_PROFILE: Final = """
    INSERT INTO giv.caregiver_profiles (user_id, about) VALUES ($1, 'Planted about text')
"""
_STORED_FILE: Final = """
    INSERT INTO giv.stored_files
      (owner_user_id, circle_id, purpose, container, blob_path, content_type, byte_size)
    VALUES ($1, $2, 'recipient_photo', 'sample', $3, 'image/png', 10)
    RETURNING id
"""
_SURVEY: Final = """
    INSERT INTO giv.survey_definitions (code, version, title, status)
    VALUES ('sample_survey', 1, 'Sample survey', 'published')
    RETURNING id
"""
_QUESTION: Final = """
    INSERT INTO giv.survey_questions (survey_definition_id, code, position, prompt, answer_type)
    VALUES ($1, 'q1', 1, 'Sample prompt', 'text')
    RETURNING id
"""
_RESPONSE: Final = """
    INSERT INTO giv.survey_responses (survey_definition_id, user_id, circle_id)
    VALUES ($1, $2, $3)
    RETURNING id
"""
_ANSWER: Final = """
    INSERT INTO giv.survey_answers (response_id, question_id, value_text)
    VALUES ($1, $2, 'Planted answer')
    RETURNING id
"""
_RENAME_CIRCLE: Final = text("UPDATE giv.care_circles SET name = :name WHERE id = :circle_id")
_JOIN_CIRCLE: Final = text(
    "INSERT INTO giv.circle_memberships (circle_id, user_id, role_code)"
    " VALUES (:circle_id, :user_id, 'secondary_caregiver')"
)


async def _plant_family(
    conn: Any,
    family: str,
    *,
    carer: UUID,
    circle: UUID,
    recipient: UUID,
    member: UUID,
    survey: tuple[Any, Any],
) -> set[str]:
    definition, question = survey
    invitee = f"invitee.{family}@example.test"
    outbox = await add_outbox_email(
        conn, template_code="sample_invite", recipient_user_id=carer, circle_id=circle
    )
    response = await conn.fetchval(_RESPONSE, definition, carer, circle)
    made = [
        outbox,
        response,
        await conn.fetchval(_DELIVERY, outbox),
        await conn.fetchval(_ANSWER, response, question),
        await conn.fetchval(
            _INVITATION, circle, invitee, hashlib.sha256(invitee.encode()).digest(), carer
        ),
        await add_outbox_email(
            conn, template_code="sample_invite", recipient_email=invitee, circle_id=circle
        ),
        await conn.fetchval(_CONSENT, carer, recipient, "health_data_sharing"),
        await conn.fetchval(_DEVICE, carer, f"planted-device-{family}"),
        await conn.fetchval(_DELETION_REQUEST, carer),
        await conn.fetchval(_STORED_FILE, carer, circle, f"{family}/photo.png"),
    ]
    await conn.execute(_PERMISSION, member, carer)
    await conn.execute(_CAREGIVER_PROFILE, carer)
    await add_override(conn, "home_tile_sam", enabled=True, user_id=carer)
    await add_override(conn, "home_tile_sam", enabled=False, circle_id=circle)
    return {str(item) for item in made}


async def _plant_outsider(conn: Any) -> set[str]:
    made = [
        await conn.fetchval(_CONSENT, OUTSIDER.user_id, None, "terms"),
        await conn.fetchval(_DEVICE, OUTSIDER.user_id, "planted-device-outsider"),
        await add_outbox_email(
            conn, template_code="sample_invite", recipient_user_id=OUTSIDER.user_id
        ),
    ]
    await conn.execute(_CAREGIVER_PROFILE, OUTSIDER.user_id)
    await add_override(conn, "home_tile_sam", enabled=True, user_id=OUTSIDER.user_id)
    return {str(item) for item in made}


@pytest.fixture
async def planted(superuser: Any) -> dict[str, set[str]]:
    """Rows for both families and the outsider. Returns the planted rows' ids, by family."""
    await add_flag(superuser, "home_tile_sam", keep_existing=True)
    definition = await superuser.fetchval(_SURVEY)
    survey = (definition, await superuser.fetchval(_QUESTION, definition))
    return {
        "a": await _plant_family(
            superuser,
            "a",
            carer=CARER_A1.user_id,
            circle=CIRCLE_A,
            recipient=RECIPIENT_A,
            member=MEMBERSHIP_A2,
            survey=survey,
        ),
        "b": await _plant_family(
            superuser,
            "b",
            carer=CARER_B1.user_id,
            circle=CIRCLE_B,
            recipient=RECIPIENT_B,
            member=MEMBERSHIP_B1,
            survey=survey,
        ),
        "outsider": await _plant_outsider(superuser),
    }


async def readable(database: Database, viewer: UUID | None, relation: str) -> list[str] | None:
    """The relation's rows the viewer can see, as JSON text; None when the app key may not
    read the relation at all."""
    rows = table(relation, schema="giv").alias("t")
    statement = select(cast(func.to_jsonb(literal_column("t")), Text)).select_from(rows)
    try:
        async with database.app(viewer) as session:
            return list((await session.execute(statement)).scalars())
    except DBAPIError as exc:
        if sqlstate(exc) == INSUFFICIENT_PRIVILEGE:
            return None
        raise


async def everything_seen_by(
    database: Database, superuser: Any, viewer: UUID | None
) -> dict[str, list[str]]:
    seen: dict[str, list[str]] = {}
    for record in await superuser.fetch(RELATIONS):
        rows = await readable(database, viewer, record["relname"])
        if rows is not None:
            seen[record["relname"]] = rows
    return seen


@pytest.mark.parametrize("viewer", list(VIEWERS))
async def test_nobody_sees_another_familys_rows(
    database: Database, superuser: Any, planted: dict[str, set[str]], viewer: str
) -> None:
    user_id, others = VIEWERS[viewer]
    foreign = {str(item) for family in others for item in FAMILY_IDS[family]}
    foreign |= {item for family in others for item in planted[family]}
    seen = await everything_seen_by(database, superuser, user_id)
    leaks = {
        relation: [row for row in rows if any(item in row for item in foreign)]
        for relation, rows in seen.items()
    }
    assert {relation: rows for relation, rows in leaks.items() if rows} == {}


@pytest.mark.parametrize("person", [CARER_A1, CARER_B1, OUTSIDER], ids=["a1", "b1", "outsider"])
async def test_the_scan_sees_a_persons_own_rows(
    database: Database, planted: dict[str, set[str]], person: SamplePerson
) -> None:
    own = str(person.user_id)
    for relation in ("users", "consent_records", "user_devices", "caregiver_profiles"):
        rows = await readable(database, person.user_id, relation)
        assert rows is not None, relation
        assert any(own in row for row in rows), relation


@pytest.mark.parametrize(
    ("person", "circle"),
    [(CARER_A1, CIRCLE_A), (CARER_A2, CIRCLE_A), (CARER_B1, CIRCLE_B)],
    ids=["a1", "a2", "b1"],
)
async def test_members_see_their_own_circle(
    database: Database, person: SamplePerson, circle: UUID
) -> None:
    rows = await readable(database, person.user_id, "care_circles")
    assert rows is not None
    assert [str(circle) in row for row in rows] == [True]


async def test_an_outsider_cannot_change_a_circle(database: Database, superuser: Any) -> None:
    async with database.app(OUTSIDER.user_id) as session:
        result = await session.execute(
            _RENAME_CIRCLE, {"name": "Planted takeover", "circle_id": CIRCLE_A}
        )
        changed = result.rowcount
    name = await superuser.fetchval("SELECT name FROM giv.care_circles WHERE id = $1", CIRCLE_A)
    assert changed == 0
    assert name == "Sample Person A's Care Circle"


async def _join_circle_a_as_the_outsider(database: Database) -> None:
    async with database.app(OUTSIDER.user_id) as session:
        await session.execute(_JOIN_CIRCLE, {"circle_id": CIRCLE_A, "user_id": OUTSIDER.user_id})


async def test_an_outsider_cannot_join_a_circle(database: Database) -> None:
    with pytest.raises(DBAPIError) as caught:
        await _join_circle_a_as_the_outsider(database)
    assert sqlstate(caught.value) == INSUFFICIENT_PRIVILEGE
