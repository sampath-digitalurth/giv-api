"""Typed settings, read from GIV_* environment variables (and .env on a developer machine).

In the cloud the values come from Key Vault through the managed identity (ADR-0010).
`uv run poe docs` lists every setting in docs/generated/settings.md.
"""

from enum import StrEnum
from functools import lru_cache
from pathlib import Path
from typing import Literal, Self

from pydantic import Field, SecretStr, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Environment(StrEnum):
    LOCAL = "local"
    TEST = "test"
    DEV = "dev"
    STAGING = "staging"
    PRODUCTION = "production"


STAND_IN_ENVIRONMENTS = frozenset({Environment.LOCAL, Environment.TEST})


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_prefix="GIV_",
        env_file=".env",
        env_file_encoding="utf-8",
        env_ignore_empty=True,  # a blank line copied from .env.example keeps the default
        extra="ignore",
        frozen=True,
    )

    environment: Environment = Field(
        description="Where this process runs. The stand-in issuer starts only in local or test."
    )

    database_url_app: SecretStr = Field(
        description="URL for the app key: a login in role giv_app, bound by row-level security."
    )
    database_url_service: SecretStr = Field(
        description="URL for the service key: a login in role giv_service, used only for named purposes."
    )
    database_pool_size: int = Field(
        default=10, ge=1, le=100, description="Connections per engine (app and service)."
    )

    auth_issuer: str = Field(description="Expected token issuer (iss).")
    auth_audience: str = Field(
        description="Expected token audience (aud): the API's application id."
    )
    auth_jwks_url: str | None = Field(
        default=None,
        description="Where the issuer publishes its signing keys. Not used by the stand-in.",
    )
    auth_jwks_cache_seconds: int = Field(
        default=3600, ge=60, description="How long signing keys are kept before a refresh."
    )
    auth_leeway_seconds: int = Field(
        default=60, ge=0, le=300, description="Clock skew allowed on token times."
    )
    auth_stand_in: bool = Field(
        default=False,
        description="Use the local stand-in issuer instead of Entra. Refused outside local and test.",
    )
    auth_stand_in_key_file: Path = Field(
        default=Path(".local/stand_in_key.pem"),
        description="Private key of the stand-in issuer on a developer machine.",
    )
    identity_cache_seconds: int = Field(
        default=300, ge=0, description="How long a token's users.id is cached after the lookup."
    )

    link_keys: SecretStr | None = Field(
        default=None,
        description="Invite-link encryption keys as kid:base64key pairs, comma-separated, newest first.",
    )

    email_backend: Literal["fake", "acs"] = Field(
        default="fake",
        description="fake keeps emails in memory; acs sends through Azure Communication Services.",
    )
    email_sender_address: str | None = Field(default=None, description="From address for emails.")
    acs_endpoint: str | None = Field(
        default=None, description="Azure Communication Services endpoint."
    )

    outbox_batch_size: int = Field(
        default=20, ge=1, le=500, description="Rows the relay claims at once."
    )
    outbox_poll_seconds: float = Field(
        default=2.0, gt=0, description="Wait between relay rounds when nothing is due."
    )
    outbox_lock_timeout_minutes: int = Field(
        default=10, ge=1, description="A row stuck in processing this long is claimed again."
    )

    log_level: Literal["DEBUG", "INFO", "WARNING", "ERROR"] = Field(
        default="INFO", description="Lowest level written."
    )
    log_json: bool = Field(default=True, description="JSON lines (cloud) or readable text (local).")
    applicationinsights_connection_string: SecretStr | None = Field(
        default=None, description="Sends traces to Application Insights when set."
    )

    api_host: str = Field(default="127.0.0.1", description="Interface the API listens on.")
    api_port: int = Field(default=8000, description="Port the API listens on.")
    api_docs_enabled: bool = Field(
        default=False, description="Serve the interactive API docs at /docs (local only)."
    )

    @model_validator(mode="after")
    def _check_combinations(self) -> Self:
        if self.auth_stand_in and self.environment not in STAND_IN_ENVIRONMENTS:
            msg = "The stand-in issuer may only run in local or test."
            raise ValueError(msg)
        if not self.auth_stand_in and not self.auth_jwks_url:
            msg = "Set GIV_AUTH_JWKS_URL, or GIV_AUTH_STAND_IN=true on a developer machine."
            raise ValueError(msg)
        if self.email_backend == "acs" and not (self.acs_endpoint and self.email_sender_address):
            msg = "The acs email backend needs GIV_ACS_ENDPOINT and GIV_EMAIL_SENDER_ADDRESS."
            raise ValueError(msg)
        if self.environment in {Environment.STAGING, Environment.PRODUCTION}:
            if self.email_backend != "acs":
                msg = "Staging and production send real email: set GIV_EMAIL_BACKEND=acs."
                raise ValueError(msg)
            if self.api_docs_enabled:
                msg = "Interactive API docs stay off in staging and production."
                raise ValueError(msg)
        return self

    @classmethod
    def for_tooling(cls) -> Self:
        """Settings that never connect anywhere: for building the contract and generated docs.
        Ignores .env, so every machine builds the same output."""
        return cls(
            _env_file=None,
            environment=Environment.TEST,
            database_url_app=SecretStr("postgresql+asyncpg://tooling@127.0.0.1:1/none"),
            database_url_service=SecretStr("postgresql+asyncpg://tooling@127.0.0.1:1/none"),
            auth_issuer="https://stand-in.giv.test/v2.0",
            auth_audience="api://giv-test",
            auth_stand_in=True,
            log_json=True,
        )


@lru_cache(maxsize=1)
def get_settings() -> Settings:
    """The process-wide settings, read once from the environment."""
    return Settings()
