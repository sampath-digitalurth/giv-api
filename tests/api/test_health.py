"""Health probes for the container platform (ADR-0014)."""

import httpx
import pytest


async def test_live_answers_without_a_database(client: httpx.AsyncClient) -> None:
    response = await client.get("/health/live")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}


async def test_ready_is_503_when_the_database_cannot_be_reached(client: httpx.AsyncClient) -> None:
    response = await client.get("/health/ready")
    assert response.status_code == 503
    assert response.json()["code"] == "service-unavailable"
    assert "detail" not in response.json()


@pytest.mark.db
async def test_ready_answers_when_the_database_can_be_reached(db_client: httpx.AsyncClient) -> None:
    response = await db_client.get("/health/ready")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}
