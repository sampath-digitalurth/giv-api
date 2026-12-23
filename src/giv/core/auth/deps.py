"""Sign-in dependencies for routers.

    async def get_thing(user: CurrentUser, db: Db) -> Thing: ...

The verifier and resolver are built at start-up (giv.api.app) and read from app.state.
"""

from dataclasses import dataclass
from typing import Annotated
from uuid import UUID

from fastapi import Depends, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from giv.core.auth.identity import IdentityResolver
from giv.core.auth.tokens import TokenClaims, TokenVerifier
from giv.core.errors import AccountNotRegistered, Unauthenticated
from giv.core.logging import bind_log_context
from giv.core.web import app_state

bearer = HTTPBearer(
    auto_error=False,
    scheme_name="EntraExternalId",
    description="Access token from Entra External ID",
)

Credentials = Annotated[HTTPAuthorizationCredentials | None, Depends(bearer)]


@dataclass(frozen=True, slots=True)
class AuthenticatedUser:
    user_id: UUID
    claims: TokenClaims


async def _verify(request: Request, credentials: HTTPAuthorizationCredentials) -> TokenClaims:
    verifier = app_state(request, "token_verifier", TokenVerifier)
    return await verifier.verify(credentials.credentials)


async def _resolve(request: Request, claims: TokenClaims) -> UUID | None:
    resolver = app_state(request, "identity_resolver", IdentityResolver)
    user_id = await resolver.resolve(claims)
    if user_id is not None:
        bind_log_context(user_id=str(user_id))
    return user_id


async def get_verified_claims(request: Request, credentials: Credentials) -> TokenClaims:
    if credentials is None:
        raise Unauthenticated
    return await _verify(request, credentials)


async def get_current_user(request: Request, credentials: Credentials) -> AuthenticatedUser:
    if credentials is None:
        raise Unauthenticated
    claims = await _verify(request, credentials)
    user_id = await _resolve(request, claims)
    if user_id is None:
        raise AccountNotRegistered
    return AuthenticatedUser(user_id=user_id, claims=claims)


async def get_optional_user(request: Request, credentials: Credentials) -> AuthenticatedUser | None:
    """None without a token, or for a valid token with no account yet. A bad token is still 401."""
    if credentials is None:
        return None
    claims = await _verify(request, credentials)
    user_id = await _resolve(request, claims)
    if user_id is None:
        return None
    return AuthenticatedUser(user_id=user_id, claims=claims)


CurrentUser = Annotated[AuthenticatedUser, Depends(get_current_user)]
OptionalUser = Annotated[AuthenticatedUser | None, Depends(get_optional_user)]
VerifiedClaims = Annotated[TokenClaims, Depends(get_verified_claims)]
