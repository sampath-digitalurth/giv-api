"""The made-up sample families of db/fixtures/sample_families.sql, as Python values.

Keep the two files equal: tests/unit/test_sample_families.py fails when they differ.
This file imports nothing from pytest, so tools may use it too.

- Family A: Carer A1 (primary caregiver) and Carer A2 (secondary) look after Sample Person A.
- Family B: Carer B1 (primary caregiver) looks after Sample Person B.
- The outsider has an account and no circle.
"""

from dataclasses import dataclass
from typing import Final
from uuid import UUID

STAND_IN_ISSUER: Final = "https://stand-in.giv.test/v2.0"
STAND_IN_TENANT: Final = "stand-in-tenant"


@dataclass(frozen=True, slots=True)
class SamplePerson:
    key: str
    user_id: UUID
    object_id: str
    email: str
    display_name: str

    @property
    def subject(self) -> str:
        """The token subject the fixtures store for this person."""
        return f"sub-{self.object_id}"


CARER_A1: Final = SamplePerson(
    key="a1",
    user_id=UUID("10000000-0000-4000-8000-000000000001"),
    object_id="oid-a1",
    email="carer.a1@example.test",
    display_name="Sample Carer A1",
)
CARER_A2: Final = SamplePerson(
    key="a2",
    user_id=UUID("10000000-0000-4000-8000-000000000002"),
    object_id="oid-a2",
    email="carer.a2@example.test",
    display_name="Sample Carer A2",
)
CARER_B1: Final = SamplePerson(
    key="b1",
    user_id=UUID("20000000-0000-4000-8000-000000000001"),
    object_id="oid-b1",
    email="carer.b1@example.test",
    display_name="Sample Carer B1",
)
OUTSIDER: Final = SamplePerson(
    key="outsider",
    user_id=UUID("90000000-0000-4000-8000-000000000001"),
    object_id="oid-outsider",
    email="outsider@example.test",
    display_name="Sample Outsider",
)

PEOPLE: Final = {person.key: person for person in (CARER_A1, CARER_A2, CARER_B1, OUTSIDER)}

RECIPIENT_A: Final = UUID("30000000-0000-4000-8000-000000000001")
RECIPIENT_B: Final = UUID("30000000-0000-4000-8000-000000000002")
RECIPIENT_A_NAME: Final = "Sample Person A"
RECIPIENT_B_NAME: Final = "Sample Person B"

CIRCLE_A: Final = UUID("40000000-0000-4000-8000-000000000001")
CIRCLE_B: Final = UUID("40000000-0000-4000-8000-000000000002")

MEMBERSHIP_A1: Final = UUID("50000000-0000-4000-8000-000000000001")
MEMBERSHIP_A2: Final = UUID("50000000-0000-4000-8000-000000000002")
MEMBERSHIP_B1: Final = UUID("50000000-0000-4000-8000-000000000003")

FAMILY_A_IDS: Final = frozenset(
    {CARER_A1.user_id, CARER_A2.user_id, RECIPIENT_A, CIRCLE_A, MEMBERSHIP_A1, MEMBERSHIP_A2}
)
FAMILY_B_IDS: Final = frozenset({CARER_B1.user_id, RECIPIENT_B, CIRCLE_B, MEMBERSHIP_B1})
OUTSIDER_IDS: Final = frozenset({OUTSIDER.user_id})

PATH_IDS: Final[dict[str, UUID]] = {
    "circle_id": CIRCLE_A,
    "care_recipient_id": RECIPIENT_A,
    "recipient_id": RECIPIENT_A,
    "membership_id": MEMBERSHIP_A2,
    "user_id": CARER_A2.user_id,
}
"""A real id of family A for each path parameter name. The generic route tests fill paths
from here: add a name when a call brings a new path parameter."""
