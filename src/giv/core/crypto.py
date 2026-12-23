"""Invite tokens and links (A9).

- An invite token is random; only its SHA-256 hash is stored (circle_invitations.token_hash).
  The token travels in request bodies, never in URLs.
- The invite link goes into the outbox payload encrypted (AES-256-GCM) with a key from Key
  Vault. The worker decrypts it, sends the email, then blanks it.
- Keys carry ids, so a new key can encrypt while older keys still decrypt queued messages
  (docs/runbooks/key-rotation.md).
"""

import base64
import hashlib
import hmac
import os
import secrets
from collections.abc import Mapping
from dataclasses import dataclass
from typing import Final, Self

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from giv.core.privacy import Sensitive

TOKEN_BYTES: Final = 32
KEY_BYTES: Final = 32
NONCE_BYTES: Final = 12


@dataclass(frozen=True, slots=True)
class InviteToken:
    token: Sensitive[str]
    token_hash: bytes


def hash_token(token: str) -> bytes:
    return hashlib.sha256(token.encode("utf-8")).digest()


def new_invite_token() -> InviteToken:
    token = secrets.token_urlsafe(TOKEN_BYTES)
    return InviteToken(token=Sensitive(token), token_hash=hash_token(token))


def token_matches(token: str, token_hash: bytes) -> bool:
    return hmac.compare_digest(hash_token(token), token_hash)


def new_link_key() -> str:
    """A fresh 256-bit key, base64url without padding, for GIV_LINK_KEYS."""
    return _b64(os.urandom(KEY_BYTES))


class LinkCipherError(Exception):
    """The value cannot be decrypted: unknown key id, or damaged or altered data."""


class LinkCipher:
    def __init__(self, keys: Mapping[str, bytes], *, current_kid: str) -> None:
        if current_kid not in keys:
            msg = "The current key id must be one of the keys"
            raise ValueError(msg)
        for kid, key in keys.items():
            if not kid or ":" in kid or "," in kid:
                msg = "A key id must be non-empty and hold no ':' or ','"
                raise ValueError(msg)
            if len(key) != KEY_BYTES:
                msg = f"Each link key must be {KEY_BYTES} bytes"
                raise ValueError(msg)
        self._keys = dict(keys)
        self._current = current_kid

    @classmethod
    def from_setting(cls, value: str) -> Self:
        """Parse GIV_LINK_KEYS: kid:base64key pairs, comma-separated, newest (current) first."""
        pairs = [pair.strip() for pair in value.split(",") if pair.strip()]
        if not pairs:
            msg = "No link keys configured"
            raise ValueError(msg)
        keys: dict[str, bytes] = {}
        for pair in pairs:
            kid, sep, encoded = pair.partition(":")
            if not sep:
                msg = "Each link key is written kid:base64key"
                raise ValueError(msg)
            keys[kid] = base64.urlsafe_b64decode(_pad(encoded))
        return cls(keys, current_kid=pairs[0].partition(":")[0])

    def encrypt(self, plaintext: str) -> str:
        nonce = os.urandom(NONCE_BYTES)
        sealed = AESGCM(self._keys[self._current]).encrypt(
            nonce, plaintext.encode("utf-8"), self._current.encode("utf-8")
        )
        return f"{self._current}:{_b64(nonce + sealed)}"

    def decrypt(self, value: str) -> str:
        kid, sep, encoded = value.partition(":")
        key = self._keys.get(kid)
        if not sep or key is None:
            msg = "unknown-key"
            raise LinkCipherError(msg)
        try:
            raw = base64.urlsafe_b64decode(_pad(encoded))
            plain = AESGCM(key).decrypt(raw[:NONCE_BYTES], raw[NONCE_BYTES:], kid.encode("utf-8"))
        except (InvalidTag, ValueError) as exc:
            msg = "damaged"
            raise LinkCipherError(msg) from exc
        return plain.decode("utf-8")


def _b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).decode("ascii").rstrip("=")


def _pad(text: str) -> str:
    return text + "=" * (-len(text) % 4)
