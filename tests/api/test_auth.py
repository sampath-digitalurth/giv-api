"""Sign-in (ADR-0006): any bad token is 401, and a good token finds the account by its
issuer, tenant and object id.

The probe routes /test/me (CurrentUser) and /test/maybe (OptionalUser) stand in for real
calls, so these rules are proven once for every call that signs in.
"""

import base64
import hashlib
import hmac
from collections.abc import Callable
from datetime import timedelta
from typing import Any, Final

import httpx
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat

from giv.core.auth.stand_in import KEY_ID, StandInIssuer
from giv.core.time import now_utc
from tests.support.auth import (
    bearer,
    claims_for,
    hand_made,
    new_issuer,
    sign_raw,
    signed_in,
    token_for,
)
from tests.support.families import CARER_A1, CARER_A2
from tests.support.logs import LogCapture

UNREGISTERED: Final = "oid-not-registered"

type HeaderMaker = Callable[[StandInIssuer, rsa.RSAPrivateKey], dict[str, str]]


def _not_a_token(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    return bearer("not-a-token")


def _signed_by_another_key(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    return signed_in(new_issuer(), CARER_A1)


def _expired(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    return signed_in(issuer, CARER_A1, issued_at=now_utc() - timedelta(hours=3))


def _not_yet_valid(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    return signed_in(issuer, CARER_A1, issued_at=now_utc() + timedelta(minutes=10))


def _for_another_app(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    return signed_in(new_issuer(key, audience="api://another-app"), CARER_A1)


def _from_another_issuer(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    other = new_issuer(key, issuer="https://another-issuer.example.test/v2.0")
    return signed_in(other, CARER_A1)


def _without_object_id(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    return signed_in(issuer, CARER_A1, extra={"oid": None})


def _without_tenant(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    return signed_in(issuer, CARER_A1, extra={"tid": None})


def _empty_subject(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    return bearer(sign_raw(key, claims_for(CARER_A1, sub="")))


def _without_expiry(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    claims = claims_for(CARER_A1)
    del claims["exp"]
    return bearer(sign_raw(key, claims))


def _unknown_key_id(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    return bearer(sign_raw(key, claims_for(CARER_A1), kid="rotated-away"))


def _key_id_not_text(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    return bearer(hand_made({"alg": "RS256", "typ": "JWT", "kid": 7}, claims_for(CARER_A1)))


def _unsigned(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    return bearer(hand_made({"alg": "none", "typ": "JWT", "kid": KEY_ID}, claims_for(CARER_A1)))


def _hmac_with_the_public_key(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    """The algorithm-confusion attack: HS256 keyed with the issuer's public key."""
    header: dict[str, Any] = {"alg": "HS256", "typ": "JWT", "kid": KEY_ID}
    claims = claims_for(CARER_A1)
    signing_input = hand_made(header, claims).rsplit(".", 1)[0].encode("ascii")
    public = key.public_key().public_bytes(Encoding.PEM, PublicFormat.SubjectPublicKeyInfo)
    signature = hmac.new(public, signing_input, hashlib.sha256).digest()
    return bearer(hand_made(header, claims, signature))


def _basic_scheme(issuer: StandInIssuer, key: rsa.RSAPrivateKey) -> dict[str, str]:
    secret = base64.b64encode(b"sample-user:sample-password").decode("ascii")
    return {"Authorization": f"Basic {secret}"}


BAD_TOKENS: Final[dict[str, HeaderMaker]] = {
    "not-a-token": _not_a_token,
    "signed-by-another-key": _signed_by_another_key,
    "expired": _expired,
    "not-yet-valid": _not_yet_valid,
    "for-another-app": _for_another_app,
    "from-another-issuer": _from_another_issuer,
    "without-object-id": _without_object_id,
    "without-tenant": _without_tenant,
    "empty-subject": _empty_subject,
    "without-expiry": _without_expiry,
    "unknown-key-id": _unknown_key_id,
    "key-id-not-text": _key_id_not_text,
    "unsigned": _unsigned,
    "hmac-with-the-public-key": _hmac_with_the_public_key,
    "basic-scheme": _basic_scheme,
}


def assert_refused(response: httpx.Response) -> None:
    assert response.status_code == 401
    assert response.headers["www-authenticate"] == "Bearer"
    assert response.json()["code"] == "unauthenticated"


# ---------------------------------------------------------------- refusals, no database


async def test_a_call_without_a_token_is_401(client: httpx.AsyncClient) -> None:
    assert_refused(await client.get("/test/me"))


@pytest.mark.parametrize("make", list(BAD_TOKENS.values()), ids=list(BAD_TOKENS))
async def test_a_bad_token_is_401_and_never_echoed(
    client: httpx.AsyncClient,
    log_output: LogCapture,
    stand_in: StandInIssuer,
    stand_in_key: rsa.RSAPrivateKey,
    make: HeaderMaker,
) -> None:
    headers = make(stand_in, stand_in_key)
    response = await client.get("/test/me", headers=headers)
    assert_refused(response)
    sent = headers["Authorization"].split(" ", 1)[1]
    assert sent not in response.text
    assert sent not in log_output.text


@pytest.mark.parametrize("make", [_expired, _unsigned], ids=["expired", "unsigned"])
async def test_a_bad_token_is_401_where_signing_in_is_optional(
    client: httpx.AsyncClient,
    stand_in: StandInIssuer,
    stand_in_key: rsa.RSAPrivateKey,
    make: HeaderMaker,
) -> None:
    assert_refused(await client.get("/test/maybe", headers=make(stand_in, stand_in_key)))


async def test_no_token_is_a_signed_out_caller_where_signing_in_is_optional(
    client: httpx.AsyncClient,
) -> None:
    response = await client.get("/test/maybe")
    assert response.status_code == 200
    assert response.json() == {"userId": None}


# ---------------------------------------------------------------- finding the account


@pytest.mark.db
async def test_a_registered_person_is_signed_in(
    db_client: httpx.AsyncClient, stand_in: StandInIssuer
) -> None:
    response = await db_client.get("/test/me", headers=signed_in(stand_in, CARER_A1))
    assert response.status_code == 200
    assert response.json() == {"userId": str(CARER_A1.user_id)}


@pytest.mark.db
async def test_a_good_token_without_an_account_is_403(
    db_client: httpx.AsyncClient, stand_in: StandInIssuer
) -> None:
    token = stand_in.mint(UNREGISTERED, email="new.person@example.test")
    response = await db_client.get("/test/me", headers=bearer(token))
    assert response.status_code == 403
    assert response.json()["code"] == "account-not-registered"


@pytest.mark.db
async def test_the_account_is_found_by_object_id_not_subject(
    db_client: httpx.AsyncClient, stand_in: StandInIssuer
) -> None:
    own_object_id = signed_in(stand_in, CARER_A1, subject="sub-from-another-app")
    other_subject_only = bearer(stand_in.mint(UNREGISTERED, subject=CARER_A2.subject))
    found = await db_client.get("/test/me", headers=own_object_id)
    not_found = await db_client.get("/test/me", headers=other_subject_only)
    assert found.json() == {"userId": str(CARER_A1.user_id)}
    assert not_found.status_code == 403


@pytest.mark.db
async def test_the_same_object_id_in_another_tenant_is_someone_else(
    db_client: httpx.AsyncClient, stand_in: StandInIssuer
) -> None:
    headers = signed_in(stand_in, CARER_A1, tenant_id="another-tenant")
    response = await db_client.get("/test/me", headers=headers)
    assert response.status_code == 403


@pytest.mark.db
async def test_a_deleted_account_cannot_sign_in(
    db_client: httpx.AsyncClient, superuser: Any, stand_in: StandInIssuer
) -> None:
    await superuser.execute(
        "UPDATE giv.users SET status = 'deleted', deleted_at = now() WHERE id = $1",
        CARER_A2.user_id,
    )
    response = await db_client.get("/test/me", headers=signed_in(stand_in, CARER_A2))
    assert response.status_code == 403


@pytest.mark.db
async def test_an_account_waiting_for_deletion_can_still_sign_in(
    db_client: httpx.AsyncClient, superuser: Any, stand_in: StandInIssuer
) -> None:
    await superuser.execute(
        "UPDATE giv.users SET status = 'deletion_pending' WHERE id = $1", CARER_A2.user_id
    )
    response = await db_client.get("/test/me", headers=signed_in(stand_in, CARER_A2))
    assert response.json() == {"userId": str(CARER_A2.user_id)}


@pytest.mark.db
async def test_signing_in_stamps_the_last_login(
    db_client: httpx.AsyncClient, superuser: Any, stand_in: StandInIssuer
) -> None:
    query = "SELECT last_login_at FROM giv.user_identities WHERE user_id = $1"
    before = await superuser.fetchval("SELECT now()")
    await db_client.get("/test/me", headers=signed_in(stand_in, CARER_A1))
    stamped = await superuser.fetchval(query, CARER_A1.user_id)
    assert stamped is not None
    assert stamped >= before


@pytest.mark.db
async def test_optional_sign_in_finds_the_account(
    db_client: httpx.AsyncClient, stand_in: StandInIssuer
) -> None:
    response = await db_client.get("/test/maybe", headers=signed_in(stand_in, CARER_A1))
    assert response.json() == {"userId": str(CARER_A1.user_id)}


@pytest.mark.db
async def test_optional_sign_in_without_an_account_is_signed_out(
    db_client: httpx.AsyncClient, stand_in: StandInIssuer
) -> None:
    response = await db_client.get("/test/maybe", headers=bearer(stand_in.mint(UNREGISTERED)))
    assert response.status_code == 200
    assert response.json() == {"userId": None}


@pytest.mark.db
async def test_the_token_and_address_never_reach_the_logs(
    db_client: httpx.AsyncClient, log_output: LogCapture, stand_in: StandInIssuer
) -> None:
    token = token_for(stand_in, CARER_A1)
    await db_client.get("/test/me", headers=bearer(token))
    assert token not in log_output.text
    assert CARER_A1.email not in log_output.text
    assert [line["status"] for line in log_output.named("request")] == [200]
