"""Sensitive values stay hidden; sensitive names are recognised (ADR-0009)."""

import pytest
from pydantic import BaseModel

from giv.core.privacy import (
    REDACTED,
    SENSITIVE_MARKER,
    SENSITIVE_NAME,
    Sensitive,
    is_sensitive_key,
    sensitive_field,
)
from tests.support.planted import PLANTED_DETAIL, PLANTED_EMAIL


def test_a_sensitive_value_is_hidden_when_shown() -> None:
    value = Sensitive(PLANTED_EMAIL)
    shown = [str(value), repr(value), f"{value}", f"{value!r}", str([value]), str({"to": value})]
    assert all(PLANTED_EMAIL not in text for text in shown)
    assert str(value) == REDACTED


def test_a_sensitive_value_can_be_revealed_where_it_is_needed() -> None:
    assert Sensitive(PLANTED_DETAIL).reveal() == PLANTED_DETAIL


@pytest.mark.parametrize("key", ["email", "Email", "DISPLAY_NAME", "link_enc", "Authorization"])
def test_sensitive_keys_are_recognised_in_any_case(key: str) -> None:
    assert is_sensitive_key(key)


@pytest.mark.parametrize("key", ["user_id", "circle_id", "status", "count", "outbox_id"])
def test_ids_and_counts_are_not_sensitive_keys(key: str) -> None:
    assert not is_sensitive_key(key)


@pytest.mark.parametrize(
    "name",
    [
        "email",
        "displayName",
        "dateOfBirth",
        "inviteToken",
        "careNote",
        "healthSummary",
        "medication",
    ],
)
def test_sensitive_parameter_names_are_recognised(name: str) -> None:
    assert SENSITIVE_NAME.search(name)


@pytest.mark.parametrize("name", ["platform", "appVersion", "circleId", "page", "limit", "status"])
def test_plain_parameter_names_pass(name: str) -> None:
    assert SENSITIVE_NAME.search(name) is None


def test_a_sensitive_field_is_marked_in_the_json_schema() -> None:
    class Invite(BaseModel):
        email: str = sensitive_field(description="Where the invitation goes")
        role: str

    properties = Invite.model_json_schema()["properties"]
    assert properties["email"][SENSITIVE_MARKER] is True
    assert SENSITIVE_MARKER not in properties["role"]
