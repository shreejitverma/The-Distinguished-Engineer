"""Deterministic unit tests for golden-path FastAPI platform chassis library.

Verifies:
- Out-of-the-box Kubernetes liveness (/healthz) and readiness (/readyz) probes.
- OWASP security headers injection across 2xx, 4xx, and 500 error responses.
- W3C Trace Context propagation and extraction.
- RFC 9457 Problem Details formatting on validation, HTTP, and 500 exceptions.
- In-flight concurrency locks, replay caching, and payload mismatch rejection on Idempotency-Key.
- Pre-wired actor extraction and role-based access control.
"""

from __future__ import annotations

import asyncio
from typing import Annotated, Any

import httpx
import pytest
from fastapi import Depends
from pydantic import BaseModel

from api_labs.f22_api_governance_at_organizational_scale.platform_chassis import (
    Actor,
    PlatformConfig,
    create_platform_app,
    require_roles,
)

admin_guard = require_roles("admin")


class OrderItem(BaseModel):
    sku: str
    quantity: int
    unit_price: float


class CreateOrderRequest(BaseModel):
    order_id: str
    items: list[OrderItem]


@pytest.fixture
def test_config() -> PlatformConfig:
    return PlatformConfig(
        service_name="payment-service",
        environment="test",
        enable_security_headers=True,
        enable_idempotency=True,
    )


@pytest.fixture
def app_and_state(test_config: PlatformConfig) -> tuple[Any, dict[str, int]]:
    state = {"created_count": 0}

    async def check_db() -> bool:
        return True

    async def check_vault() -> bool:
        return True

    app = create_platform_app(
        test_config,
        readiness_checks={"database": check_db, "vault": check_vault},
    )

    @app.get("/items/{item_id}")
    async def get_item(item_id: str) -> dict[str, str]:
        if item_id == "missing":
            from fastapi import HTTPException

            raise HTTPException(status_code=404, detail="Item not found in catalog")
        if item_id == "explode":
            raise RuntimeError("Database connection reset by peer")
        return {"item_id": item_id, "name": "Test Widget"}

    @app.post("/orders", status_code=201)
    async def create_order(order: CreateOrderRequest) -> dict[str, Any]:
        state["created_count"] += 1
        return {
            "order_id": order.order_id,
            "status": "confirmed",
            "items_count": len(order.items),
            "created_seq": state["created_count"],
        }

    @app.get("/admin/metrics")
    async def admin_metrics(
        actor: Annotated[Actor, Depends(admin_guard)],
    ) -> dict[str, str]:
        return {"status": "ok", "user": actor.actor_id}

    return app, state


@pytest.mark.unit
@pytest.mark.asyncio
async def test_health_probes_liveness_and_readiness(test_config: PlatformConfig) -> None:
    """Proves built-in /healthz and /readyz probes respond with standard contract."""
    db_healthy = True

    async def db_check() -> bool:
        return db_healthy

    app = create_platform_app(test_config, readiness_checks={"postgres": db_check})
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        # Liveness
        r_live = await client.get("/healthz")
        assert r_live.status_code == 200
        assert r_live.json() == {"status": "pass", "service": "payment-service"}

        # Readiness - healthy
        r_ready = await client.get("/readyz")
        assert r_ready.status_code == 200
        assert r_ready.json() == {"status": "pass", "checks": {"postgres": "ok"}}

        # Readiness - failing dependency
        db_healthy = False
        r_unready = await client.get("/readyz")
        assert r_unready.status_code == 503
        assert r_unready.headers["content-type"] == "application/problem+json"
        data = r_unready.json()
        assert data["type"] == "https://api.example.internal/errors/dependency-unavailable"
        assert data["status"] == 503
        assert len(data["errors"]) == 1
        assert data["errors"][0]["component"] == "postgres"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_security_headers_on_standard_and_error_responses(
    app_and_state: tuple[Any, dict[str, int]],
) -> None:
    """Proves security headers are attached to 200 OK, 404 Not Found, and 500 Internal Error."""
    app, _ = app_and_state
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        # 1. Standard 200 response
        r_200 = await client.get("/items/widget-1")
        assert r_200.status_code == 200
        assert r_200.headers["x-content-type-options"] == "nosniff"
        assert r_200.headers["x-frame-options"] == "DENY"
        assert "default-src 'none'" in r_200.headers["content-security-policy"]
        assert r_200.headers["referrer-policy"] == "no-referrer"
        assert "max-age=31536000" in r_200.headers["strict-transport-security"]

        # 2. 404 HTTPException response
        r_404 = await client.get("/items/missing")
        assert r_404.status_code == 404
        assert r_404.headers["x-content-type-options"] == "nosniff"
        assert r_404.headers["x-frame-options"] == "DENY"

        # 3. 500 Uncaught Exception response (outer error boundary)
        r_500 = await client.get("/items/explode")
        assert r_500.status_code == 500
        assert r_500.headers["content-type"] == "application/problem+json"
        assert r_500.headers["x-content-type-options"] == "nosniff"
        assert r_500.headers["x-frame-options"] == "DENY"
        data_500 = r_500.json()
        assert data_500["status"] == 500
        assert data_500["title"] == "Internal Server Error"
        # Must not leak internal Python exception message
        assert "reset by peer" not in r_500.text
        assert data_500["code"] == "INTERNAL_SERVER_ERROR"
        assert "errors" not in data_500


@pytest.mark.unit
@pytest.mark.asyncio
async def test_w3c_trace_context_propagation(
    app_and_state: tuple[Any, dict[str, int]],
) -> None:
    """Proves W3C traceparent is extracted from inbound headers or generated when absent."""
    app, _ = app_and_state
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        inbound_trace = "00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01"
        res = await client.get("/items/missing", headers={"traceparent": inbound_trace})
        assert res.headers["traceparent"] == inbound_trace
        body = res.json()
        assert body["trace_id"] == "4bf92f3577b34da6a3ce929d0e0e4736"

        # When missing, traceparent is auto-generated
        res2 = await client.get("/items/widget-2")
        assert "traceparent" in res2.headers
        parts = res2.headers["traceparent"].split("-")
        assert len(parts) == 4
        assert parts[0] == "00"
        assert len(parts[1]) == 32
        assert len(parts[2]) == 16

        # All-zero trace-id is invalid (W3C Trace Context Section 3.2.2.3): ignored, new trace
        zero_trace = "00-00000000000000000000000000000000-00f067aa0ba902b7-01"
        res3 = await client.get("/items/missing", headers={"traceparent": zero_trace})
        assert res3.headers["traceparent"] != zero_trace
        assert res3.json()["trace_id"] != "0" * 32


@pytest.mark.unit
@pytest.mark.asyncio
async def test_rfc9457_validation_error_contract(
    app_and_state: tuple[Any, dict[str, int]],
) -> None:
    """Proves schema validation errors produce RFC 9457 problem JSON with sanitized fields."""
    app, _ = app_and_state
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        # Invalid body: missing required items, wrong type for order_id
        res = await client.post("/orders", json={"order_id": 12345, "items": "invalid_type"})
        assert res.status_code == 422
        assert res.headers["content-type"] == "application/problem+json"

        body = res.json()
        assert body["type"] == "https://api.example.internal/errors/validation-error"
        assert body["title"] == "Unprocessable Content"
        assert body["status"] == 422
        assert isinstance(body["detail"], str)
        assert "Request validation failed" in body["detail"]
        assert body["instance"] == "/orders"
        assert isinstance(body["errors"], list)
        assert len(body["errors"]) >= 1
        assert "field" in body["errors"][0]
        assert "message" in body["errors"][0]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_auth_actor_extraction_and_rbac(
    app_and_state: tuple[Any, dict[str, int]],
) -> None:
    """Proves pre-wired actor extraction and role-based access control enforcement."""
    app, _ = app_and_state
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        # 1. Unauthenticated request -> 401 Problem Details
        r_no_auth = await client.get("/admin/metrics")
        assert r_no_auth.status_code == 401
        assert r_no_auth.headers["content-type"] == "application/problem+json"
        assert r_no_auth.json()["status"] == 401

        # 2. Authenticated but lacks required 'admin' role -> 403 Problem Details
        headers_viewer = {
            "x-consumer-id": "usr_viewer_01",
            "x-consumer-roles": "viewer,analyst",
        }
        r_forbidden = await client.get("/admin/metrics", headers=headers_viewer)
        assert r_forbidden.status_code == 403
        assert r_forbidden.headers["content-type"] == "application/problem+json"
        assert "admin" in r_forbidden.json()["detail"]

        # 3. Authenticated with 'admin' role -> 200 OK
        headers_admin = {
            "x-consumer-id": "usr_admin_99",
            "x-consumer-roles": "viewer,admin",
        }
        r_ok = await client.get("/admin/metrics", headers=headers_admin)
        assert r_ok.status_code == 200
        assert r_ok.json() == {"status": "ok", "user": "usr_admin_99"}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_idempotency_lifecycle_replay_and_mismatch(
    app_and_state: tuple[Any, dict[str, int]],
) -> None:
    """Proves Idempotency-Key caches and replays responses, rejecting payload mismatches."""
    app, state = app_and_state
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        payload_1 = {
            "order_id": "ord_1001",
            "items": [{"sku": "SKU-A", "quantity": 2, "unit_price": 49.99}],
        }
        headers = {
            "idempotency-key": "idem-key-abc-001",
            "x-consumer-id": "usr_alice",
        }

        # 1. First execution -> creates resource (seq 1)
        r1 = await client.post("/orders", json=payload_1, headers=headers)
        assert r1.status_code == 201
        assert r1.json()["created_seq"] == 1
        assert "idempotency-replayed" not in r1.headers
        assert state["created_count"] == 1

        # 2. Second execution with identical key and payload -> replayed from cache
        r2 = await client.post("/orders", json=payload_1, headers=headers)
        assert r2.status_code == 201
        assert r2.json()["created_seq"] == 1
        assert r2.headers["idempotency-replayed"] == "true"
        # Handler was NOT invoked a second time
        assert state["created_count"] == 1

        # 3. Third execution with same key but DIFFERENT payload -> 422 Mismatch
        payload_mutated = {
            "order_id": "ord_1001",
            "items": [{"sku": "SKU-MUTATED", "quantity": 99, "unit_price": 999.0}],
        }
        r3 = await client.post("/orders", json=payload_mutated, headers=headers)
        assert r3.status_code == 422
        assert r3.headers["content-type"] == "application/problem+json"
        data3 = r3.json()
        assert data3["type"] == "https://api.example.internal/errors/idempotency-mismatch"
        assert state["created_count"] == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_idempotency_in_progress_conflict(test_config: PlatformConfig) -> None:
    """Proves concurrent requests with the same key receive 409 Conflict Problem Details."""
    release_event = asyncio.Event()

    app = create_platform_app(test_config)

    @app.post("/slow-op", status_code=201)
    async def slow_operation() -> dict[str, str]:
        await release_event.wait()
        return {"status": "done"}

    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        headers = {"idempotency-key": "slow-key-1", "x-consumer-id": "usr_bob"}

        # Launch slow request
        task1 = asyncio.create_task(client.post("/slow-op", json={}, headers=headers))
        await asyncio.sleep(0.01)

        # Launch concurrent request with same key
        r_conflict = await client.post("/slow-op", json={}, headers=headers)
        assert r_conflict.status_code == 409
        assert r_conflict.headers["content-type"] == "application/problem+json"
        assert (
            r_conflict.json()["type"] == "https://api.example.internal/errors/idempotency-conflict"
        )

        # Release first request
        release_event.set()
        r1 = await task1
        assert r1.status_code == 201
