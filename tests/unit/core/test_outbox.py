"""Queueing an email: the refusals that need no database (ADR-0007).

What the outbox writes is proven on PostgreSQL in tests/integration/test_outbox.py.
"""

from typing import Any

import pytest

from giv.core.outbox import cursor_rowcount, enqueue_email


async def test_an_email_needs_a_recipient() -> None:
    no_session: Any = object()
    with pytest.raises(ValueError, match="An email needs a recipient address or a recipient user"):
        await enqueue_email(
            no_session, template_code="sample_invite", category="invitation", dedupe_key="test:1"
        )


def test_only_a_data_changing_statement_has_a_row_count() -> None:
    with pytest.raises(TypeError, match="Expected a CursorResult"):
        cursor_rowcount(object())
