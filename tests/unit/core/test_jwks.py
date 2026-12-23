"""Signing keys: which published keys count, and how the remote key set is cached (ADR-0006)."""

from collections.abc import AsyncIterator, Callable
from contextlib import asynccontextmanager
from functools import cache
from typing import Any, Final

import httpx
import jwt
import pytest

from giv.core.auth.jwks import MIN_REFRESH_SECONDS, RemoteJwks, StaticJwks, parse_jwks
from giv.core.auth.stand_in import KEY_ID
from tests.support.app import make_settings
from tests.support.auth import new_issuer
from tests.support.logs import capture_logs

JWKS_URL: Final = "https://login.example.test/discovery/v2.0/keys"
CACHE_SECONDS: Final = 3600


@cache
def _published() -> dict[str, Any]:
    key: dict[str, Any] = new_issuer().jwks()["keys"][0]
    return key


def published_key() -> dict[str, Any]:
    """A copy of a key as an issuer publishes it."""
    return dict(_published())


class Clock:
    """A clock the test moves by hand."""

    def __init__(self) -> None:
        self.now = 1000.0

    def __call__(self) -> float:
        return self.now


class Publisher:
    """The issuer's key endpoint: answers with a key set, or with the reply a test sets."""

    def __init__(self) -> None:
        self.document: dict[str, Any] = {"keys": [published_key()]}
        self.reply: Callable[[], httpx.Response] | None = None
        self.calls = 0

    def handle(self, request: httpx.Request) -> httpx.Response:
        self.calls += 1
        if self.reply is not None:
            return self.reply()
        return httpx.Response(200, json=self.document)


@asynccontextmanager
async def remote(publisher: Publisher, clock: Clock) -> AsyncIterator[RemoteJwks]:
    transport = httpx.MockTransport(publisher.handle)
    async with httpx.AsyncClient(transport=transport) as client:
        yield RemoteJwks(JWKS_URL, client=client, cache_seconds=CACHE_SECONDS, clock=clock)


# ---------------------------------------------------------------- which keys count


def test_rs256_signing_keys_are_read() -> None:
    keys = parse_jwks({"keys": [published_key()]})
    assert list(keys) == [KEY_ID]
    assert isinstance(keys[KEY_ID], jwt.PyJWK)


def test_a_key_without_a_use_is_read() -> None:
    key = published_key()
    del key["use"]
    assert list(parse_jwks({"keys": [key]})) == [KEY_ID]


@pytest.mark.parametrize(
    "change",
    [{"use": "enc"}, {"kty": "EC"}, {"kid": 7}, {"kid": None}],
    ids=["encryption-key", "not-rsa", "number-as-key-id", "no-key-id"],
)
def test_keys_it_cannot_use_are_skipped(change: dict[str, Any]) -> None:
    key = {**published_key(), **change}
    assert parse_jwks({"keys": [key]}) == {}


@pytest.mark.parametrize(
    "document",
    [{}, {"keys": {}}, {"keys": "none"}, {"keys": ["not-a-key", 7]}],
    ids=["no-keys", "keys-not-a-list", "keys-text", "items-not-objects"],
)
def test_a_document_without_usable_keys_gives_none(document: dict[str, Any]) -> None:
    assert parse_jwks(document) == {}


def test_parse_jwks_skips_a_damaged_key() -> None:
    """One bad key must not hide the good ones, nor turn every sign-in into a 500.

    n = 1 is not a usable RSA modulus. This fails until src/giv/core/auth/jwks.py also
    catches ValueError around jwt.PyJWK: see the hand-over of the tests.
    """
    damaged = {"kty": "RSA", "kid": "damaged-1", "use": "sig", "n": "AQ", "e": "AQAB"}
    assert list(parse_jwks({"keys": [damaged, published_key()]})) == [KEY_ID]


async def test_static_keys_are_served_by_key_id() -> None:
    keys = StaticJwks({"keys": [published_key()]})
    assert await keys.get_key(KEY_ID) is not None
    assert await keys.get_key("other") is None


# ---------------------------------------------------------------- the remote key set


async def test_keys_are_fetched_once_and_kept() -> None:
    publisher, clock = Publisher(), Clock()
    async with remote(publisher, clock) as keys:
        assert await keys.get_key(KEY_ID) is not None
        clock.now += CACHE_SECONDS - 1
        assert await keys.get_key(KEY_ID) is not None
    assert publisher.calls == 1


async def test_keys_are_fetched_again_when_the_cache_ends() -> None:
    publisher, clock = Publisher(), Clock()
    async with remote(publisher, clock) as keys:
        await keys.get_key(KEY_ID)
        clock.now += CACHE_SECONDS
        await keys.get_key(KEY_ID)
    assert publisher.calls == 2


async def test_an_unknown_key_id_refreshes_early_but_not_too_often() -> None:
    publisher, clock = Publisher(), Clock()
    async with remote(publisher, clock) as keys:
        assert await keys.get_key("rotated-in") is None
        clock.now += MIN_REFRESH_SECONDS / 2
        assert await keys.get_key("rotated-in") is None
        assert publisher.calls == 1
        clock.now += MIN_REFRESH_SECONDS
        publisher.document = {"keys": [{**published_key(), "kid": "rotated-in"}]}
        assert await keys.get_key("rotated-in") is not None
    assert publisher.calls == 2


@pytest.mark.parametrize(
    ("reply", "error_type"),
    [
        (lambda: httpx.Response(503), "HTTPStatusError"),
        (lambda: httpx.Response(200, json=["not", "an", "object"]), "ValueError"),
        (lambda: httpx.Response(200, text="not json"), "JSONDecodeError"),
        (lambda: httpx.Response(200, json={"keys": []}), "NoUsableKeys"),
    ],
    ids=["server-error", "not-an-object", "not-json", "no-usable-keys"],
)
async def test_a_failed_refresh_keeps_the_keys_and_says_why(
    reply: Callable[[], httpx.Response], error_type: str
) -> None:
    logs = capture_logs(make_settings())
    publisher, clock = Publisher(), Clock()
    async with remote(publisher, clock) as keys:
        await keys.get_key(KEY_ID)
        publisher.reply = reply
        clock.now += CACHE_SECONDS
        assert await keys.get_key(KEY_ID) is not None
        failures = [item["error_type"] for item in logs.named("jwks_refresh_failed")]
        clock.now += MIN_REFRESH_SECONDS / 2
        await keys.get_key(KEY_ID)
        calls_while_waiting = publisher.calls
        clock.now += MIN_REFRESH_SECONDS
        await keys.get_key(KEY_ID)
    assert failures == [error_type]
    assert calls_while_waiting == 2
    assert publisher.calls == 3
