"""Where token-signing keys come from.

RemoteJwks fetches the issuer's published keys and keeps them for a while; an unknown key
id triggers one early refresh (the issuer rotated its keys), at most every 30 seconds.
StaticJwks serves fixed keys: the stand-in issuer and tests use it.
"""

import asyncio
import time
from collections.abc import Callable, Mapping
from typing import Any, Final, Protocol

import httpx
import jwt

from giv.core.logging import get_logger

MIN_REFRESH_SECONDS: Final = 30.0

log = get_logger(__name__)


class KeySource(Protocol):
    async def get_key(self, kid: str) -> jwt.PyJWK | None: ...


def parse_jwks(document: Mapping[str, Any]) -> dict[str, jwt.PyJWK]:
    """RS256 signing keys by key id. Keys of other kinds, and damaged keys, are skipped."""
    keys: dict[str, jwt.PyJWK] = {}
    raw_keys = document.get("keys")
    if not isinstance(raw_keys, list):
        return keys
    for item in raw_keys:
        if not isinstance(item, dict):
            continue
        kid = item.get("kid")
        if not isinstance(kid, str) or item.get("kty") != "RSA" or item.get("use", "sig") != "sig":
            continue
        try:
            keys[kid] = jwt.PyJWK(item, algorithm="RS256")
        except jwt.PyJWTError, ValueError, TypeError, AttributeError:
            # A damaged key raises from cryptography, not PyJWT. Skip it; the others still work.
            continue
    return keys


class StaticJwks:
    def __init__(self, document: Mapping[str, Any]) -> None:
        self._keys = parse_jwks(document)

    async def get_key(self, kid: str) -> jwt.PyJWK | None:
        return self._keys.get(kid)


class RemoteJwks:
    def __init__(
        self,
        url: str,
        *,
        client: httpx.AsyncClient,
        cache_seconds: int,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self._url = url
        self._client = client
        self._cache_seconds = cache_seconds
        self._clock = clock
        self._keys: dict[str, jwt.PyJWK] = {}
        self._expires_at = float("-inf")
        self._last_refresh = float("-inf")
        self._lock = asyncio.Lock()

    async def get_key(self, kid: str) -> jwt.PyJWK | None:
        if self._needs_refresh(kid):
            async with self._lock:
                if self._needs_refresh(kid):
                    await self._refresh()
        return self._keys.get(kid)

    def _needs_refresh(self, kid: str) -> bool:
        now = self._clock()
        if now >= self._expires_at:
            return True
        return kid not in self._keys and now - self._last_refresh >= MIN_REFRESH_SECONDS

    async def _refresh(self) -> None:
        self._last_refresh = self._clock()
        try:
            response = await self._client.get(self._url)
            response.raise_for_status()
            document = response.json()
            if not isinstance(document, dict):
                msg = "The key document is not a JSON object"
                raise ValueError(msg)
        except (httpx.HTTPError, ValueError) as exc:
            self._keep_keys_and_retry_soon(type(exc).__name__)
            return
        keys = parse_jwks(document)
        if not keys:
            self._keep_keys_and_retry_soon("NoUsableKeys")
            return
        self._keys = keys
        self._expires_at = self._last_refresh + self._cache_seconds

    def _keep_keys_and_retry_soon(self, error_type: str) -> None:
        # Tokens signed with a key we do not have still fail closed.
        log.warning("jwks_refresh_failed", error_type=error_type)
        self._expires_at = self._last_refresh + MIN_REFRESH_SECONDS
