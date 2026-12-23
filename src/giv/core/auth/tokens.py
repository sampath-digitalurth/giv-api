"""Token checks (ADR-0006): RS256 tokens from Entra External ID, checked against the
issuer's published keys. A failed check is always 401 and never echoes the token."""

from dataclasses import dataclass
from typing import Any

import jwt

from giv.core.auth.jwks import KeySource
from giv.core.errors import Unauthenticated

ALGORITHM = "RS256"
REQUIRED_CLAIMS = ["exp", "iat", "iss", "aud", "sub"]


@dataclass(frozen=True, slots=True)
class TokenClaims:
    """What giv uses from a token. (issuer, tenant_id, object_id) finds the user."""

    issuer: str
    tenant_id: str
    object_id: str
    subject: str
    email: str | None
    identity_provider: str | None


class TokenVerifier:
    def __init__(
        self, *, issuer: str, audience: str, keys: KeySource, leeway_seconds: int = 60
    ) -> None:
        self._issuer = issuer
        self._audience = audience
        self._keys = keys
        self._leeway = leeway_seconds

    async def verify(self, token: str) -> TokenClaims:
        try:
            header = jwt.get_unverified_header(token)
        except jwt.PyJWTError:
            raise Unauthenticated from None
        kid = header.get("kid")
        if header.get("alg") != ALGORITHM or not isinstance(kid, str):
            raise Unauthenticated
        key = await self._keys.get_key(kid)
        if key is None:
            raise Unauthenticated
        try:
            claims: dict[str, Any] = jwt.decode(
                token,
                key=key.key,
                algorithms=[ALGORITHM],
                audience=self._audience,
                issuer=self._issuer,
                leeway=self._leeway,
                options={"require": REQUIRED_CLAIMS},
            )
        except jwt.PyJWTError:
            raise Unauthenticated from None
        return _claims(claims)


def _claims(claims: dict[str, Any]) -> TokenClaims:
    issuer, tenant_id, object_id, subject = (
        claims.get("iss"),
        claims.get("tid"),
        claims.get("oid"),
        claims.get("sub"),
    )
    if not all(
        isinstance(value, str) and value for value in (issuer, tenant_id, object_id, subject)
    ):
        raise Unauthenticated
    email = claims.get("email")
    idp = claims.get("idp")
    return TokenClaims(
        issuer=str(issuer),
        tenant_id=str(tenant_id),
        object_id=str(object_id),
        subject=str(subject),
        email=email if isinstance(email, str) and email else None,
        identity_provider=idp if isinstance(idp, str) and idp else None,
    )
