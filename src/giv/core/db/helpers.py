"""Small helpers every repository uses."""

from typing import Any
from uuid import UUID

from sqlalchemy.ext.asyncio import AsyncSession

from giv.core.errors import NotFound


async def get_visible_or_404[T](session: AsyncSession, model: type[T], row_id: UUID) -> T:
    """Load one row the caller may see, or raise NotFound (A3).

    Row-level security hides rows the caller may not see, so "hidden" and "missing" look
    the same and both answer 404: never 403 for a row. Soft-deleted rows (deleted_at set,
    C6) count as missing.
    """
    row = await session.get(model, row_id)
    if row is None:
        raise NotFound
    deleted_at: Any = getattr(row, "deleted_at", None)
    if deleted_at is not None:
        raise NotFound
    return row
