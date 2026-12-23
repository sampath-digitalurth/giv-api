"""Table mappings. Each module declares its own Base for the tables it owns:

    class Base(DeclarativeBase):
        metadata = new_metadata()
        type_annotation_map = TYPE_ANNOTATION_MAP

Mapped classes describe the team's tables; they never create or change them (ADR-0004).
tests/contract/test_schema_contract.py checks every mapped column against the database.
"""

from datetime import datetime
from typing import Any, Final

from sqlalchemy import DateTime, MetaData
from sqlalchemy.dialects.postgresql import JSONB

SCHEMA: Final = "giv"

TYPE_ANNOTATION_MAP: Final[dict[Any, Any]] = {
    datetime: DateTime(timezone=True),
    dict[str, Any]: JSONB,
}


def new_metadata() -> MetaData:
    return MetaData(schema=SCHEMA)
