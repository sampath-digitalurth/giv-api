"""The building blocks of every router: meta(), problem responses, ApiModel and app state."""

from types import SimpleNamespace

import pytest
from fastapi import Request
from pydantic import ValidationError

from giv.core.web import PROBLEM_JSON, ApiModel, app_state, meta, problem_responses


class SampleBody(ApiModel):
    display_order: int
    tab_name: str


def request_with(**state: object) -> Request:
    holder = SimpleNamespace(state=SimpleNamespace(**state))
    return Request({"type": "http", "app": holder})


def test_meta_names_requirements_and_health_data() -> None:
    assert meta(requirements=["HOME-06"]) == {"x-requirements": ["HOME-06"], "x-phi": False}
    assert meta(requirements=["CIR-02"], phi=True)["x-phi"] is True


def test_meta_marks_calls_that_also_answer_signed_out_callers() -> None:
    assert meta(requirements=["HOME-06"], optional_auth=True)["security"] == [{}]


def test_meta_needs_a_requirement() -> None:
    with pytest.raises(ValueError, match="Every call names at least one sub-feature ID"):
        meta(requirements=[])


@pytest.mark.parametrize("bad", ["home-06", "HOME-6", "AC-HOME-06.1", "HOME-06.2", "H-06"])
def test_meta_takes_sub_feature_ids_only(bad: str) -> None:
    with pytest.raises(ValueError, match="Not sub-feature IDs"):
        meta(requirements=["HOME-06", bad])


def test_problem_responses_document_problem_details() -> None:
    responses = problem_responses(401, 404)
    assert sorted(responses) == [401, 404]
    assert responses[404]["description"] == "Not Found"
    assert responses[401]["content"][PROBLEM_JSON]["schema"] == {
        "$ref": "#/components/schemas/ProblemDetails"
    }


def test_api_models_speak_camel_case() -> None:
    body = SampleBody.model_validate({"displayOrder": 1, "tabName": "home"})
    assert body.model_dump(mode="json") == {"displayOrder": 1, "tabName": "home"}
    assert SampleBody(display_order=2, tab_name="sam").tab_name == "sam"


def test_api_models_refuse_unknown_fields() -> None:
    with pytest.raises(ValidationError, match="extra"):
        SampleBody.model_validate({"displayOrder": 1, "tabName": "home", "email": "x"})


def test_api_models_cannot_change() -> None:
    body = SampleBody(display_order=1, tab_name="home")
    with pytest.raises(ValidationError, match="frozen"):
        body.tab_name = "sam"


def test_app_state_reads_what_start_up_set() -> None:
    marker = SampleBody(display_order=1, tab_name="home")
    assert app_state(request_with(thing=marker), "thing", SampleBody) is marker


@pytest.mark.parametrize(
    "state", [{}, {"thing": "not the right kind"}], ids=["missing", "wrong-kind"]
)
def test_app_state_fails_loudly_when_start_up_did_not_run(state: dict[str, object]) -> None:
    with pytest.raises(RuntimeError, match=r"app\.state\.thing is not set up"):
        app_state(request_with(**state), "thing", SampleBody)
