"""Settings refuse unsafe combinations, so a bad deployment fails at start-up (ADR-0010)."""

import re
from typing import Any

import pytest
from pydantic import ValidationError

from giv.core.config import Environment, Settings
from tests.support.app import make_settings

PRODUCTION: dict[str, Any] = {
    "environment": Environment.PRODUCTION,
    "auth_stand_in": False,
    "auth_jwks_url": "https://login.example.test/discovery/v2.0/keys",
    "email_backend": "acs",
    "acs_endpoint": "https://acs.example.test",
    "email_sender_address": "no-reply@example.test",
}


def refused(message: str) -> Any:
    return pytest.raises(ValidationError, match=re.escape(message))


def test_test_settings_are_valid() -> None:
    settings = make_settings()
    assert settings.environment is Environment.TEST
    assert settings.auth_stand_in is True


def test_a_production_set_up_is_valid() -> None:
    settings = make_settings(**PRODUCTION)
    assert settings.email_backend == "acs"
    assert settings.api_docs_enabled is False


@pytest.mark.parametrize(
    "environment", [Environment.DEV, Environment.STAGING, Environment.PRODUCTION]
)
def test_stand_in_refused_outside_local_and_test(environment: Environment) -> None:
    with refused("The stand-in issuer may only run in local or test."):
        make_settings(**{**PRODUCTION, "environment": environment, "auth_stand_in": True})


def test_the_real_issuer_needs_its_key_url() -> None:
    with refused("Set GIV_AUTH_JWKS_URL, or GIV_AUTH_STAND_IN=true on a developer machine."):
        make_settings(auth_stand_in=False)


def test_the_acs_backend_needs_its_endpoint_and_sender() -> None:
    with refused("The acs email backend needs GIV_ACS_ENDPOINT and GIV_EMAIL_SENDER_ADDRESS."):
        make_settings(email_backend="acs", acs_endpoint="https://acs.example.test")


@pytest.mark.parametrize("environment", [Environment.STAGING, Environment.PRODUCTION])
def test_staging_and_production_send_real_email(environment: Environment) -> None:
    with refused("Staging and production send real email: set GIV_EMAIL_BACKEND=acs."):
        make_settings(**{**PRODUCTION, "environment": environment, "email_backend": "fake"})


@pytest.mark.parametrize("environment", [Environment.STAGING, Environment.PRODUCTION])
def test_staging_and_production_serve_no_interactive_docs(environment: Environment) -> None:
    with refused("Interactive API docs stay off in staging and production."):
        make_settings(**{**PRODUCTION, "environment": environment, "api_docs_enabled": True})


@pytest.mark.parametrize("size", [0, 101])
def test_the_pool_size_is_bounded(size: int) -> None:
    with pytest.raises(ValidationError, match="database_pool_size"):
        make_settings(database_pool_size=size)


def test_settings_cannot_change_once_made() -> None:
    settings = make_settings()
    with pytest.raises(ValidationError, match="frozen"):
        settings.log_level = "DEBUG"


def test_tooling_settings_connect_nowhere() -> None:
    settings = Settings.for_tooling()
    assert settings.environment is Environment.TEST
    assert settings.auth_stand_in is True
    assert settings.database_url_app.get_secret_value().endswith("@127.0.0.1:1/none")


def test_settings_are_read_from_giv_variables(monkeypatch: pytest.MonkeyPatch) -> None:
    values = {
        "GIV_ENVIRONMENT": "local",
        "GIV_DATABASE_URL_APP": "postgresql+asyncpg://app@127.0.0.1:1/none",
        "GIV_DATABASE_URL_SERVICE": "postgresql+asyncpg://service@127.0.0.1:1/none",
        "GIV_AUTH_ISSUER": "https://stand-in.giv.test/v2.0",
        "GIV_AUTH_AUDIENCE": "api://giv-test",
        "GIV_AUTH_STAND_IN": "true",
        "GIV_DATABASE_POOL_SIZE": "",
        "GIV_LOG_LEVEL": "WARNING",
    }
    for name, value in values.items():
        monkeypatch.setenv(name, value)
    settings = Settings(_env_file=None)
    assert settings.environment is Environment.LOCAL
    assert settings.log_level == "WARNING"
    assert settings.database_pool_size == 10


def test_secrets_stay_hidden_when_settings_are_shown() -> None:
    settings = make_settings(link_keys="k1:planted-secret-key")
    assert "planted-secret-key" not in repr(settings)
    assert "nobody@" not in str(settings)
