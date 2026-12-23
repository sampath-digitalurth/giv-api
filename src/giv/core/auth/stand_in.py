"""A stand-in token issuer for developer machines and tests (ADR-0006).

It signs tokens shaped like Entra External ID tokens with a local RSA key, so the API
can be run and tested without a tenant. Settings refuse it outside local and test.
`uv run poe token --user a1` prints a token for one of the made-up sample users.
"""

from collections.abc import Mapping
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any, Final, Self

import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from jwt.algorithms import RSAAlgorithm

from giv.core.time import now_utc

KEY_ID: Final = "stand-in-1"
STAND_IN_TENANT: Final = "stand-in-tenant"


class StandInIssuer:
    def __init__(self, private_key: rsa.RSAPrivateKey, *, issuer: str, audience: str) -> None:
        self._key = private_key
        self.issuer = issuer
        self.audience = audience

    @classmethod
    def generate(cls, *, issuer: str, audience: str) -> Self:
        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        return cls(key, issuer=issuer, audience=audience)

    @classmethod
    def from_file(cls, path: Path, *, issuer: str, audience: str) -> Self:
        """Load the key, creating it on first use (the folder .local/ is never committed)."""
        if path.exists():
            loaded = serialization.load_pem_private_key(path.read_bytes(), password=None)
            if not isinstance(loaded, rsa.RSAPrivateKey):
                msg = f"{path} does not hold an RSA private key"
                raise TypeError(msg)
            return cls(loaded, issuer=issuer, audience=audience)
        created = cls.generate(issuer=issuer, audience=audience)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(
            created._key.private_bytes(
                serialization.Encoding.PEM,
                serialization.PrivateFormat.PKCS8,
                serialization.NoEncryption(),
            )
        )
        return created

    def jwks(self) -> dict[str, Any]:
        public = RSAAlgorithm.to_jwk(self._key.public_key(), as_dict=True)
        return {"keys": [{**public, "kid": KEY_ID, "alg": "RS256", "use": "sig"}]}

    def mint(
        self,
        object_id: str,
        *,
        tenant_id: str = STAND_IN_TENANT,
        subject: str | None = None,
        email: str | None = None,
        lifetime: timedelta = timedelta(hours=1),
        issued_at: datetime | None = None,
        extra: Mapping[str, Any] | None = None,
    ) -> str:
        issued = issued_at or now_utc()
        claims: dict[str, Any] = {
            "iss": self.issuer,
            "aud": self.audience,
            "tid": tenant_id,
            "oid": object_id,
            "sub": subject or f"sub-{object_id}",
            "iat": int(issued.timestamp()),
            "nbf": int(issued.timestamp()),
            "exp": int((issued + lifetime).timestamp()),
        }
        if email is not None:
            claims["email"] = email
        claims.update(extra or {})
        return jwt.encode(claims, self._key, algorithm="RS256", headers={"kid": KEY_ID})
