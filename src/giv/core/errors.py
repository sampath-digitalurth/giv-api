"""Error types. The API turns each into an RFC 9457 problem body (giv.api.errors).

A module's own errors subclass one of these with a more specific `code`, in its
errors.py. `uv run poe docs` lists every code in docs/generated/errors.md.
"""

from dataclasses import dataclass
from typing import ClassVar


@dataclass(frozen=True, slots=True)
class FieldProblem:
    """One invalid field. Never carries the value that was sent."""

    field: str
    message: str


class GivError(Exception):
    """Base of every error the API answers on purpose."""

    status: ClassVar[int] = 500
    code: ClassVar[str] = "internal-error"
    title: ClassVar[str] = "Something went wrong"

    def __init__(self, detail: str | None = None) -> None:
        super().__init__(detail or self.title)
        self.detail = detail


class Unauthenticated(GivError):
    status = 401
    code = "unauthenticated"
    title = "Sign in to continue"


class AccountNotRegistered(GivError):
    status = 403
    code = "account-not-registered"
    title = "Finish signing up first"


class NotFound(GivError):
    """Also the answer for a row the caller may not see: never 403 for rows."""

    status = 404
    code = "not-found"
    title = "Not found"


class Conflict(GivError):
    status = 409
    code = "conflict"
    title = "This clashes with something that already exists"


class PreconditionFailed(GivError):
    status = 412
    code = "precondition-failed"
    title = "Someone else changed this. Reload and try again"


class ValidationFailed(GivError):
    status = 422
    code = "validation-failed"
    title = "Some values are not valid"

    def __init__(self, detail: str | None = None, errors: list[FieldProblem] | None = None) -> None:
        super().__init__(detail)
        self.errors = errors or []


class PreconditionRequired(GivError):
    status = 428
    code = "precondition-required"
    title = "Send If-Match with the version you are changing"


class ServiceUnavailable(GivError):
    status = 503
    code = "service-unavailable"
    title = "Try again in a moment"
