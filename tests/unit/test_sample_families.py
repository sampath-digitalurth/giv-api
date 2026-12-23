"""db/fixtures/sample_families.sql and tests/support/families.py describe the same people."""

import re
from typing import Any, Final

from giv.core.auth.stand_in import STAND_IN_TENANT as ISSUER_TENANT
from giv.core.config import Settings
from tests.support.families import (
    CARER_A1,
    CARER_A2,
    CARER_B1,
    CIRCLE_A,
    CIRCLE_B,
    MEMBERSHIP_A1,
    MEMBERSHIP_A2,
    MEMBERSHIP_B1,
    PEOPLE,
    RECIPIENT_A,
    RECIPIENT_A_NAME,
    RECIPIENT_B,
    RECIPIENT_B_NAME,
    STAND_IN_ISSUER,
    STAND_IN_TENANT,
)
from tests.support.paths import ROOT

FIXTURES_FILE: Final = ROOT / "db" / "fixtures" / "sample_families.sql"
INSERT: Final = re.compile(r"INSERT INTO giv\.(\w+) \(([^)]*)\) VALUES(.*?);", re.DOTALL)
ROW: Final = re.compile(r"\(((?:'(?:[^']|'')*'|now\(\)|[^()'])*)\)")
VALUE: Final = re.compile(r"'((?:[^']|'')*)'|\b(NULL|true|false|now\(\))")
ADDRESS: Final = re.compile(r"[\w.+-]+@[\w.-]+")


def _values(row: str) -> list[Any]:
    found: list[Any] = []
    for quoted, word in VALUE.findall(row):
        if word:
            found.append(None if word == "NULL" else word)
        else:
            found.append(quoted.replace("''", "'"))
    return found


def fixture_rows() -> dict[str, list[dict[str, Any]]]:
    """The rows of each INSERT ... VALUES statement in the fixture file, by table."""
    text = FIXTURES_FILE.read_text(encoding="utf-8")
    tables: dict[str, list[dict[str, Any]]] = {}
    for table, columns, values in INSERT.findall(text):
        names = [name.strip() for name in columns.split(",")]
        for row in ROW.findall(values):
            tables.setdefault(table, []).append(dict(zip(names, _values(row), strict=True)))
    return tables


def test_the_people_match_the_fixture_file() -> None:
    users = fixture_rows()["users"]
    found = {row["id"]: (row["email"], row["display_name"]) for row in users}
    expected = {
        str(person.user_id): (person.email, person.display_name) for person in PEOPLE.values()
    }
    assert found == expected


def test_the_sign_in_identities_match_the_fixture_file() -> None:
    identities = fixture_rows()["user_identities"]
    found = {
        row["user_id"]: (row["issuer"], row["tenant_id"], row["object_id"], row["subject"])
        for row in identities
    }
    expected = {
        str(person.user_id): (STAND_IN_ISSUER, STAND_IN_TENANT, person.object_id, person.subject)
        for person in PEOPLE.values()
    }
    assert found == expected


def test_the_people_cared_for_and_their_circles_match_the_fixture_file() -> None:
    rows = fixture_rows()
    recipients = {row["id"]: row["display_name"] for row in rows["care_recipients"]}
    circles = {row["id"]: row["care_recipient_id"] for row in rows["care_circles"]}
    assert recipients == {str(RECIPIENT_A): RECIPIENT_A_NAME, str(RECIPIENT_B): RECIPIENT_B_NAME}
    assert circles == {str(CIRCLE_A): str(RECIPIENT_A), str(CIRCLE_B): str(RECIPIENT_B)}


def test_the_memberships_match_the_fixture_file() -> None:
    memberships = fixture_rows()["circle_memberships"]
    found = {row["id"]: (row["circle_id"], row["user_id"]) for row in memberships}
    assert found == {
        str(MEMBERSHIP_A1): (str(CIRCLE_A), str(CARER_A1.user_id)),
        str(MEMBERSHIP_A2): (str(CIRCLE_A), str(CARER_A2.user_id)),
        str(MEMBERSHIP_B1): (str(CIRCLE_B), str(CARER_B1.user_id)),
    }


def test_every_address_in_the_fixtures_is_made_up() -> None:
    addresses = ADDRESS.findall(FIXTURES_FILE.read_text(encoding="utf-8"))
    assert addresses != []
    assert [item for item in addresses if not item.endswith("@example.test")] == []


def test_the_stand_in_values_match_the_app() -> None:
    assert STAND_IN_TENANT == ISSUER_TENANT
    assert Settings.for_tooling().auth_issuer == STAND_IN_ISSUER
