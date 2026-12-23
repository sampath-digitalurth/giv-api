"""The log pipeline removes health data, names, addresses and tokens (ADR-0009)."""

import json
import logging

from giv.core.logging import (
    bind_log_context,
    bind_request_context,
    clear_log_context,
    current_request_id,
    get_logger,
    redact,
    safe_exception,
    scrub_text,
)
from giv.core.privacy import REDACTED, Sensitive
from tests.support.app import make_settings
from tests.support.logs import capture_logs
from tests.support.planted import PLANTED_DETAIL, PLANTED_EMAIL, PLANTED_NAME, PLANTED_NOTE

JWT_LIKE = "eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiJzYW1wbGUifQ.c2lnbmF0dXJlLXNhbXBsZQ"


class Shown:
    """An object whose text quotes an address, as some library objects do."""

    def __str__(self) -> str:
        return f"Shown({PLANTED_EMAIL})"


def clean(**event: object) -> dict[str, object]:
    return redact(None, "info", dict(event))


# ---------------------------------------------------------------- free text


def test_bearer_tokens_are_removed_from_text() -> None:
    assert scrub_text(f"Authorization: Bearer {JWT_LIKE}") == "Authorization: Bearer [redacted]"


def test_bare_tokens_are_removed_from_text() -> None:
    assert scrub_text(f"token={JWT_LIKE} sent") == "token=[redacted] sent"


def test_addresses_are_removed_from_text() -> None:
    assert scrub_text(f"could not reach {PLANTED_EMAIL}.") == "could not reach [email]."


def test_other_text_is_kept() -> None:
    assert scrub_text("outbox 42 sent after 3 attempts") == "outbox 42 sent after 3 attempts"


# ---------------------------------------------------------------- the redactor


def test_values_under_sensitive_keys_are_removed() -> None:
    event = clean(email=PLANTED_EMAIL, Display_Name=PLANTED_NAME, notes=PLANTED_NOTE, count=3)
    assert event == {"email": REDACTED, "Display_Name": REDACTED, "notes": REDACTED, "count": 3}


def test_sensitive_values_are_removed_under_any_key() -> None:
    assert clean(value=Sensitive(PLANTED_DETAIL)) == {"value": REDACTED}


def test_nested_values_are_cleaned() -> None:
    event = clean(context={"invite": {"email": PLANTED_EMAIL, "role": "secondary_caregiver"}})
    assert event == {"context": {"invite": {"email": REDACTED, "role": "secondary_caregiver"}}}


def test_lists_are_cleaned_item_by_item() -> None:
    event = clean(conditions=["chronic_illness"], items=[f"to {PLANTED_EMAIL}", 2])
    assert event == {"conditions": REDACTED, "items": ["to [email]", 2]}


def test_other_objects_are_shown_as_cleaned_text() -> None:
    assert clean(thing=Shown()) == {"thing": "Shown([email])"}


def test_deep_nesting_is_cut_off() -> None:
    value: object = PLANTED_DETAIL
    for _ in range(8):
        value = {"level": value}
    assert PLANTED_DETAIL not in json.dumps(clean(nested=value))


def test_private_keys_of_the_pipeline_are_left_alone() -> None:
    marker = object()
    assert redact(None, "info", {"_record": marker})["_record"] is marker


# ---------------------------------------------------------------- exceptions


def test_an_exception_is_logged_as_its_type_and_frames_only() -> None:
    try:
        raise ValueError(PLANTED_DETAIL)
    except ValueError:
        event = safe_exception(None, "error", {"event": "failed", "exc_info": True})
    assert event["exc_type"] == "ValueError"
    assert "test_an_exception_is_logged_as_its_type_and_frames_only" in str(event["stack"])
    assert PLANTED_DETAIL not in json.dumps(event)
    assert "exc_info" not in event


def test_an_exception_object_is_logged_the_same_way() -> None:
    event = safe_exception(None, "error", {"exc_info": ValueError(PLANTED_DETAIL)})
    assert event == {"exc_type": "ValueError", "stack": ""}


# ---------------------------------------------------------------- the whole pipeline


def test_planted_values_never_reach_a_log_line() -> None:
    logs = capture_logs(make_settings())
    get_logger("giv.test").info(
        "planted_event",
        email=PLANTED_EMAIL,
        display_name=PLANTED_NAME,
        detail=f"sent to {PLANTED_EMAIL}",
        value=Sensitive(PLANTED_DETAIL),
        authorization=f"Bearer {JWT_LIKE}",
    )
    for planted in (PLANTED_EMAIL, PLANTED_NAME, PLANTED_DETAIL, JWT_LIKE):
        assert planted not in logs.text
    assert [item["email"] for item in logs.named("planted_event")] == [REDACTED]


def test_library_log_lines_are_cleaned_too() -> None:
    logs = capture_logs(make_settings())
    logging.getLogger("sample.library").warning("could not reach %s", PLANTED_EMAIL)
    (line,) = logs.events()
    assert line["event"] == "could not reach [email]"
    assert line["level"] == "warning"
    assert line["logger"] == "sample.library"


def test_library_exceptions_lose_their_message() -> None:
    logs = capture_logs(make_settings())
    try:
        raise RuntimeError(PLANTED_DETAIL)
    except RuntimeError:
        logging.getLogger("sample.library").exception("failed")
    (line,) = logs.events()
    assert line["exc_type"] == "RuntimeError"
    assert PLANTED_DETAIL not in logs.text


def test_web_server_access_lines_are_cleaned() -> None:
    logs = capture_logs(make_settings())
    access = logging.getLogger("uvicorn.access")
    access.info('%s - "GET %s"', "127.0.0.1:5000", f"/v1/x?email={PLANTED_EMAIL}")
    assert access.handlers == []
    assert access.propagate is True
    assert PLANTED_EMAIL not in logs.text
    assert "[email]" in logs.text


def test_http_clients_do_not_log_the_urls_they_call() -> None:
    logs = capture_logs(make_settings())
    for name in ("httpx", "httpcore.http11", "azure.core.pipeline.policies.http_logging_policy"):
        logging.getLogger(name).info("GET https://api.example.test/v1/notes/%s", PLANTED_NOTE)
    assert PLANTED_NOTE not in logs.text


def test_readable_text_lines_are_cleaned_too() -> None:
    logs = capture_logs(make_settings(log_json=False))
    get_logger("giv.test").info("planted_event", email=PLANTED_EMAIL, note=f"for {PLANTED_EMAIL}")
    assert "planted_event" in logs.text
    assert PLANTED_EMAIL not in logs.text


def test_lines_below_the_level_are_not_written() -> None:
    logs = capture_logs(make_settings(log_level="WARNING"))
    log = get_logger("giv.test")
    log.info("quiet_event")
    log.warning("loud_event")
    assert [item["event"] for item in logs.events()] == ["loud_event"]


# ---------------------------------------------------------------- request context


def test_each_request_starts_a_fresh_context() -> None:
    logs = capture_logs(make_settings())
    bind_request_context("request-one")
    bind_log_context(user_id="user-one")
    bind_request_context("request-two")
    get_logger("giv.test").info("second_request")
    (line,) = logs.events()
    assert current_request_id() == "request-two"
    assert line["request_id"] == "request-two"
    assert "user_id" not in line
    clear_log_context()
    assert current_request_id() is None
