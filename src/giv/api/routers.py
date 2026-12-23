"""Every module's router, mounted under /v1.

`uv run poe new-endpoint` adds a module's router here, after the scaffold markers, when
the module gets its first call; keep the markers.
"""

from fastapi import APIRouter

# scaffold:router-imports
from giv.modules.home.router import router as home_router

api_router = APIRouter(prefix="/v1")

# scaffold:routers
api_router.include_router(home_router)
