"""FastAPI dependency for the Database built at start-up (giv.api.app)."""

from typing import Annotated

from fastapi import Depends, Request

from giv.core.db.database import Database
from giv.core.web import app_state


def get_database(request: Request) -> Database:
    return app_state(request, "database", Database)


Db = Annotated[Database, Depends(get_database)]
