"""Tokens for tests: stand-in tokens for the sample people, and hand-made bad ones."""

import base64
import json
from collections.abc import Mapping
from typing import Any, Final

import jwt
from cryptography.hazmat.primitives.asymmetric import rsa

from giv.core.auth.stand_in import KEY_ID, StandInIssuer
from giv.core.time import now_utc
from tests.support.families import STAND_IN_ISSUER, STAND_IN_TENANT, SamplePerson

AUDIENCE: Final = "api://giv-test"
TOKEN_SECONDS: Final = 3600


def new_key() -> rsa.RSAPrivateKey:
    return rsa.generate_private_key(public_exponent=65537, key_size=2048)


def new_issuer(
    key: rsa.RSAPrivateKey | None = None,
    *,
    issuer: str = STAND_IN_ISSUER,
    audience: str = AUDIENCE,
) -> StandInIssuer:
    """A stand-in issuer. Pass the app's key to make tokens it trusts."""
    return StandInIssuer(key if key is not None else new_key(), issuer=issuer, audience=audience)


def token_for(issuer: StandInIssuer, person: SamplePerson, **options: Any) -> str:
    """A token for a sample person, carrying their email claim unless options say otherwise."""
    options.setdefault("email", person.email)
    return issuer.mint(person.object_id, **options)


def bearer(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def signed_in(issuer: StandInIssuer, person: SamplePerson, **options: Any) -> dict[str, str]:
    """Request headers for a sample person."""
    return bearer(token_for(issuer, person, **options))


def claims_for(person: SamplePerson, **changes: Any) -> dict[str, Any]:
    """The claims a stand-in token for this person carries, with changes applied."""
    issued = int(now_utc().timestamp())
    claims: dict[str, Any] = {
        "iss": STAND_IN_ISSUER,
        "aud": AUDIENCE,
        "tid": STAND_IN_TENANT,
        "oid": person.object_id,
        "sub": person.subject,
        "email": person.email,
        "iat": issued,
        "nbf": issued,
        "exp": issued + TOKEN_SECONDS,
    }
    claims.update(changes)
    return claims


def sign_raw(key: rsa.RSAPrivateKey, claims: Mapping[str, Any], *, kid: str = KEY_ID) -> str:
    """An RS256 token with exactly these claims, such as one missing a required claim."""
    return jwt.encode(dict(claims), key, algorithm="RS256", headers={"kid": kid})


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def hand_made(header: Mapping[str, Any], claims: Mapping[str, Any], signature: bytes = b"") -> str:
    """A token put together by hand, for headers a JWT library refuses to write."""
    head = b64url(json.dumps(dict(header)).encode("utf-8"))
    body = b64url(json.dumps(dict(claims)).encode("utf-8"))
    return f"{head}.{body}.{b64url(signature)}"
