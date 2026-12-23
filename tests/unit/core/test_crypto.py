"""Invite tokens are stored as hashes; invite links travel encrypted (A9)."""

import base64
import hashlib

import pytest

from giv.core.crypto import (
    KEY_BYTES,
    LinkCipher,
    LinkCipherError,
    hash_token,
    new_invite_token,
    new_link_key,
    token_matches,
)
from tests.support.planted import PLANTED_LINK


def cipher(kid: str = "k1") -> LinkCipher:
    return LinkCipher.from_setting(f"{kid}:{new_link_key()}")


def test_a_token_is_stored_as_its_sha256_hash() -> None:
    assert hash_token("sample-token") == hashlib.sha256(b"sample-token").digest()


def test_a_new_invite_token_matches_its_hash_and_hides_itself() -> None:
    invite = new_invite_token()
    token = invite.token.reveal()
    assert token_matches(token, invite.token_hash)
    assert not token_matches(f"{token}x", invite.token_hash)
    assert token not in repr(invite)


def test_invite_tokens_differ() -> None:
    assert new_invite_token().token.reveal() != new_invite_token().token.reveal()


def test_a_new_link_key_is_256_bits_without_padding() -> None:
    key = new_link_key()
    assert "=" not in key
    assert len(base64.urlsafe_b64decode(key + "=" * (-len(key) % 4))) == KEY_BYTES


def test_a_link_round_trips() -> None:
    keys = cipher()
    sealed = keys.encrypt(PLANTED_LINK)
    assert sealed.startswith("k1:")
    assert PLANTED_LINK not in sealed
    assert keys.decrypt(sealed) == PLANTED_LINK


def test_each_encryption_uses_a_fresh_nonce() -> None:
    keys = cipher()
    assert keys.encrypt(PLANTED_LINK) != keys.encrypt(PLANTED_LINK)


def test_an_older_key_still_decrypts_after_rotation() -> None:
    old_key = new_link_key()
    before = LinkCipher.from_setting(f"k1:{old_key}")
    after = LinkCipher.from_setting(f"k2:{new_link_key()}, k1:{old_key}")
    queued = before.encrypt(PLANTED_LINK)
    assert after.decrypt(queued) == PLANTED_LINK
    assert after.encrypt(PLANTED_LINK).startswith("k2:")


@pytest.mark.parametrize(
    "value", ["k9:AAAA", "no-key-id-here"], ids=["unknown-key-id", "no-key-id"]
)
def test_a_value_from_an_unknown_key_is_refused(value: str) -> None:
    with pytest.raises(LinkCipherError, match="unknown-key"):
        cipher().decrypt(value)


def test_altered_data_is_refused() -> None:
    keys = cipher()
    kid, _, data = keys.encrypt(PLANTED_LINK).partition(":")
    altered = f"{kid}:{'B' if data[0] == 'A' else 'A'}{data[1:]}"
    with pytest.raises(LinkCipherError, match="damaged"):
        keys.decrypt(altered)


def test_data_moved_to_another_key_id_is_refused() -> None:
    first = new_link_key()
    keys = LinkCipher.from_setting(f"k1:{first},k2:{new_link_key()}")
    _, _, data = keys.encrypt(PLANTED_LINK).partition(":")
    with pytest.raises(LinkCipherError, match="damaged"):
        keys.decrypt(f"k2:{data}")


def test_data_that_is_not_base64_is_refused() -> None:
    with pytest.raises(LinkCipherError, match="damaged"):
        cipher().decrypt("k1:!!!")


@pytest.mark.parametrize(
    ("setting", "message"),
    [
        ("", "No link keys configured"),
        (" , ", "No link keys configured"),
        ("only-a-key", "Each link key is written kid:base64key"),
        (f"k1:{base64.urlsafe_b64encode(bytes(16)).decode()}", "Each link key must be 32 bytes"),
    ],
    ids=["empty", "blank-pairs", "no-key-id", "short-key"],
)
def test_bad_settings_are_refused(setting: str, message: str) -> None:
    with pytest.raises(ValueError, match=message):
        LinkCipher.from_setting(setting)


def test_the_current_key_must_be_one_of_the_keys() -> None:
    with pytest.raises(ValueError, match="The current key id must be one of the keys"):
        LinkCipher({"k1": bytes(KEY_BYTES)}, current_kid="k2")


@pytest.mark.parametrize("kid", ["", "a,b"])
def test_key_ids_hold_no_separators(kid: str) -> None:
    with pytest.raises(ValueError, match="A key id must be non-empty"):
        LinkCipher({kid: bytes(KEY_BYTES)}, current_kid=kid)
