"""Print a sign-in token from the local stand-in issuer: `uv run poe token`.

    uv run poe token                    Carer A1 of the sample families (db/fixtures/README.md)
    uv run poe token --user outsider    someone in no circle
    uv run poe token --oid oid-new --email new.carer@example.test    a first sign-in

Only the token goes to standard output, so a shell can capture it; hints go to standard
error. The API must run with GIV_AUTH_STAND_IN=true, as .env.example sets it. The issuer's
key lives in .local/, which is never committed; this tool creates it on first use.
"""

import argparse
import re
import sys
from collections.abc import Sequence
from datetime import timedelta
from typing import Final

from pydantic import ValidationError

from giv.core.auth.stand_in import StandInIssuer
from giv.core.config import Settings
from tools.common import ROOT, setup_output

SAMPLE_USERS: Final = {
    "a1": ("oid-a1", "carer.a1@example.test"),
    "a2": ("oid-a2", "carer.a2@example.test"),
    "b1": ("oid-b1", "carer.b1@example.test"),
    "outsider": ("oid-outsider", "outsider@example.test"),
}
"""Sample user -> (object id, email claim), as db/fixtures/sample_families.sql holds them."""

MADE_UP_DOMAIN: Final = "@example.test"
OBJECT_ID: Final = re.compile(r"[A-Za-z0-9-]{1,64}")


def _settings_problem(exc: ValidationError) -> str:
    """Which settings are wrong and why, never their values."""
    parts: list[str] = []
    for error in exc.errors(include_input=False, include_url=False):
        where = ".".join(str(part) for part in error["loc"]) or "settings"
        parts.append(f"{where}: {error['msg']}")
    return "; ".join(parts)


def main(argv: Sequence[str] | None = None) -> int:
    setup_output()
    parser = argparse.ArgumentParser(
        prog="uv run poe token",
        description="Print a sign-in token from the local stand-in issuer.",
    )
    parser.add_argument(
        "--user",
        choices=sorted(SAMPLE_USERS),
        default="a1",
        help="a sample user from db/fixtures (default: a1)",
    )
    parser.add_argument("--oid", help="an object id for someone not signed up yet")
    parser.add_argument("--email", help="the email claim; it must end with @example.test")
    parser.add_argument("--minutes", type=int, default=60, help="lifetime (default: 60)")
    args = parser.parse_args(argv)
    object_id, email = SAMPLE_USERS[args.user]
    if args.oid is not None:
        if not OBJECT_ID.fullmatch(args.oid):
            parser.error("--oid takes letters, digits and dashes, at most 64")
        object_id = args.oid
    if args.email is not None:
        if not args.email.endswith(MADE_UP_DOMAIN):
            parser.error("--email must be a made-up address ending with @example.test")
        email = args.email
    if not 1 <= args.minutes <= 24 * 60:
        parser.error("--minutes must be between 1 and 1440")
    try:
        settings = Settings()
    except ValidationError as exc:
        print(f"error: the settings are not valid: {_settings_problem(exc)}", file=sys.stderr)
        print("Copy .env.example to .env and fill in the database URLs.", file=sys.stderr)
        return 1
    if not settings.auth_stand_in:
        msg = "error: GIV_AUTH_STAND_IN is not true, so the API would refuse this token."
        print(msg, file=sys.stderr)
        return 1
    key_file = settings.auth_stand_in_key_file
    if not key_file.is_absolute():
        key_file = ROOT / key_file
    created = not key_file.exists()
    issuer = StandInIssuer.from_file(
        key_file,
        issuer=settings.auth_issuer,
        audience=settings.auth_audience,
    )
    print(issuer.mint(object_id, email=email, lifetime=timedelta(minutes=args.minutes)))
    if created:
        print("Made a new stand-in key in .local/: restart the API.", file=sys.stderr)
    print(f"Valid for {args.minutes} minutes, for {object_id}.", file=sys.stderr)
    print("Send it as the header: Authorization: Bearer <token>", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
