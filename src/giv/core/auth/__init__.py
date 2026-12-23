"""Sign-in (ADR-0006): check the Entra External ID token, then find the users.id behind it.

Routers ask for one of these dependencies (giv.core.auth.deps):
- CurrentUser: a signed-in, registered user. No token is 401; no account yet is 403.
- OptionalUser: the same, or None when no token is sent.
- VerifiedClaims: a valid token whose user may not exist yet (sign-up only).
"""

from giv.core.auth.deps import AuthenticatedUser, CurrentUser, OptionalUser, VerifiedClaims
from giv.core.auth.tokens import TokenClaims

__all__ = ["AuthenticatedUser", "CurrentUser", "OptionalUser", "TokenClaims", "VerifiedClaims"]
