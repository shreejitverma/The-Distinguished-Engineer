"""Deterministic unit tests for sliding-window circuit breaker and tenant blackhole isolation."""

from __future__ import annotations

import asyncio
from typing import Any

import httpx
import pytest
from starlette.applications import Starlette
from starlette.responses import JSONResponse
from starlette.routing import Route

from api_labs.f16_resilience_rate_limiting_and_idempotency.circuit_breaker import (
    CircuitBreaker,
    CircuitBreakerMiddleware,
    CircuitBreakerOpenError,
    CircuitState,
    ProbeConcurrencyExceededError,
    TenantCircuitBreakerRegistry,
)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_closed_state_normal_flow_and_sliding_window() -> None:
    """In CLOSED state, healthy calls pass through and sliding window records outcomes."""
    breaker = CircuitBreaker(
        name="test-closed",
        failure_rate_threshold=0.5,
        min_volume_threshold=5,
        recovery_timeout=10.0,
    )

    async def healthy_dependency() -> str:
        return "ok"

    for _ in range(10):
        result = await breaker.call(healthy_dependency)
        assert result == "ok"

    assert breaker.state == CircuitState.CLOSED
    assert breaker.failure_rate() == 0.0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_min_volume_threshold_prevents_premature_tripping() -> None:
    """High failure rate must not trip the breaker before reaching min_volume_threshold."""
    breaker = CircuitBreaker(
        name="test-min-vol",
        failure_rate_threshold=0.5,
        min_volume_threshold=5,
        recovery_timeout=10.0,
    )

    async def failing_dependency() -> None:
        raise RuntimeError("database down")

    # First 4 calls fail (100% failure rate), but min_volume is 5
    for _ in range(4):
        with pytest.raises(RuntimeError):
            await breaker.call(failing_dependency)
        assert breaker.state == CircuitState.CLOSED

    # 5th failure meets min_volume_threshold and trips to OPEN
    with pytest.raises(RuntimeError):
        await breaker.call(failing_dependency)

    assert breaker.state == CircuitState.OPEN


@pytest.mark.unit
@pytest.mark.asyncio
async def test_open_state_fast_fails_with_retry_after() -> None:
    """When OPEN, calls immediately short-circuit without executing target dependency."""
    breaker = CircuitBreaker(
        name="test-open-fast-fail",
        failure_rate_threshold=0.5,
        min_volume_threshold=2,
        recovery_timeout=15.0,
    )

    called = False

    async def failing_call() -> None:
        raise ConnectionResetError("network dropped")

    async def probe_call() -> str:
        nonlocal called
        called = True
        return "reached"

    # Trip the circuit
    for _ in range(2):
        with pytest.raises(ConnectionResetError):
            await breaker.call(failing_call)

    assert breaker.state == CircuitState.OPEN

    # Subsequent call should fail fast
    with pytest.raises(CircuitBreakerOpenError) as exc_info:
        await breaker.call(probe_call)

    assert not called
    assert exc_info.value.retry_after > 0.0
    assert "is OPEN" in exc_info.value.message


@pytest.mark.unit
@pytest.mark.asyncio
async def test_transition_to_half_open_after_cool_off() -> None:
    """After recovery_timeout elapses, circuit transitions from OPEN to HALF_OPEN."""
    breaker = CircuitBreaker(
        name="test-cooloff",
        failure_rate_threshold=0.5,
        min_volume_threshold=2,
        recovery_timeout=0.05,
    )

    async def failing_call() -> None:
        raise TimeoutError("upstream timeout")

    for _ in range(2):
        with pytest.raises(TimeoutError):
            await breaker.call(failing_call)

    assert breaker.get_state() == CircuitState.OPEN

    # Wait for cool-down period
    await asyncio.sleep(0.06)
    assert breaker.get_state() == CircuitState.HALF_OPEN


@pytest.mark.unit
@pytest.mark.asyncio
async def test_half_open_concurrency_cap_rejects_excess_probes() -> None:
    """HALF_OPEN limits concurrent probes and immediately rejects overflow requests."""
    breaker = CircuitBreaker(
        name="test-probe-cap",
        failure_rate_threshold=0.5,
        min_volume_threshold=2,
        recovery_timeout=0.02,
        half_open_max_probes=1,
    )

    breaker.force_open()
    await asyncio.sleep(0.03)
    assert breaker.state == CircuitState.HALF_OPEN

    probe_started = asyncio.Event()
    probe_release = asyncio.Event()

    async def slow_probe() -> str:
        probe_started.set()
        await probe_release.wait()
        return "probe_done"

    async def quick_call() -> str:
        return "quick_done"

    # Start the one permitted probe in background
    probe_task = asyncio.create_task(breaker.call(slow_probe))
    await probe_started.wait()

    # Second concurrent call arrives while probe is in flight; must be rejected
    with pytest.raises(ProbeConcurrencyExceededError) as exc_info:
        await breaker.call(quick_call)

    assert "probe concurrency limit reached" in exc_info.value.message

    # Release probe
    probe_release.set()
    res = await probe_task
    assert res == "probe_done"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_cancelled_half_open_probe_releases_its_permit() -> None:
    """A cancelled probe must free its permit so the next call can probe, not latch HALF_OPEN."""
    breaker = CircuitBreaker(
        name="test-cancel",
        recovery_timeout=0.02,
        half_open_max_probes=1,
        half_open_success_threshold=1,
    )
    breaker.force_open()
    await asyncio.sleep(0.03)

    probe_started = asyncio.Event()

    async def hanging_probe() -> None:
        probe_started.set()
        await asyncio.Event().wait()

    probe_task = asyncio.create_task(breaker.call(hanging_probe))
    await probe_started.wait()
    probe_task.cancel()
    with pytest.raises(asyncio.CancelledError):
        await probe_task

    async def healthy() -> str:
        return "ok"

    # Without the release the permit leaks and this raises ProbeConcurrencyExceededError.
    assert await breaker.call(healthy) == "ok"
    assert breaker.state == CircuitState.CLOSED


@pytest.mark.unit
@pytest.mark.asyncio
async def test_half_open_success_recovers_to_closed() -> None:
    """Successful trial probes transition circuit from HALF_OPEN back to CLOSED."""
    breaker = CircuitBreaker(
        name="test-recovery",
        failure_rate_threshold=0.5,
        min_volume_threshold=2,
        recovery_timeout=0.02,
        half_open_max_probes=1,
        half_open_success_threshold=2,
    )

    breaker.force_open()
    await asyncio.sleep(0.03)
    assert breaker.get_state() == CircuitState.HALF_OPEN

    async def healthy_probe() -> str:
        return "healthy"

    # First successful probe
    res1 = await breaker.call(healthy_probe)
    assert res1 == "healthy"
    assert breaker.get_state() == CircuitState.HALF_OPEN

    # Second successful probe meets half_open_success_threshold=2
    res2 = await breaker.call(healthy_probe)
    assert res2 == "healthy"
    assert breaker.get_state() == CircuitState.CLOSED
    assert breaker.failure_rate() == 0.0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_half_open_failure_immediately_reopens() -> None:
    """A failed trial probe immediately trips circuit back to OPEN and resets timeout."""
    breaker = CircuitBreaker(
        name="test-probe-fail",
        failure_rate_threshold=0.5,
        min_volume_threshold=2,
        recovery_timeout=0.1,
        half_open_max_probes=1,
    )

    breaker.force_open()
    await asyncio.sleep(0.11)
    assert breaker.get_state() == CircuitState.HALF_OPEN

    async def failing_probe() -> None:
        raise ConnectionRefusedError("backend still down")

    with pytest.raises(ConnectionRefusedError):
        await breaker.call(failing_probe)

    assert breaker.get_state() == CircuitState.OPEN


@pytest.mark.unit
@pytest.mark.asyncio
async def test_client_errors_do_not_trip_circuit() -> None:
    """Custom predicate ensures 4xx client errors do not count toward circuit failure."""

    class HttpError(Exception):
        def __init__(self, status_code: int) -> None:
            self.status_code = status_code

    def is_infra_failure(exc_or_res: Any) -> bool:
        if isinstance(exc_or_res, HttpError):
            return exc_or_res.status_code >= 500
        return isinstance(exc_or_res, Exception)

    breaker = CircuitBreaker(
        name="test-4xx",
        failure_rate_threshold=0.5,
        min_volume_threshold=5,
        is_failure_predicate=is_infra_failure,
    )

    async def bad_request() -> None:
        raise HttpError(400)

    # 10 client errors occur
    for _ in range(10):
        with pytest.raises(HttpError):
            await breaker.call(bad_request)

    # Breaker must remain CLOSED because 4xx are client errors
    assert breaker.state == CircuitState.CLOSED
    assert breaker.failure_rate() == 0.0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_naive_global_breaker_blackholes_healthy_tenants() -> None:
    """Shared breaker trips on bad tenant 500s, blackholing healthy tenants."""
    shared_breaker = CircuitBreaker(
        name="shared-gateway",
        failure_rate_threshold=0.5,
        min_volume_threshold=5,
        recovery_timeout=30.0,
    )

    async def gateway_call(tenant_id: str) -> str:
        if tenant_id == "bad-tenant":
            raise RuntimeError("poison pill 500")
        return f"success for {tenant_id}"

    # Bad tenant sends 5 consecutive poisoned requests causing 500s
    for _ in range(5):
        with pytest.raises(RuntimeError):
            await shared_breaker.call(gateway_call, "bad-tenant")

    # Shared breaker is now tripped to OPEN
    assert shared_breaker.state == CircuitState.OPEN

    # Healthy tenant's legitimate request is now blackholed by the shared breaker!
    with pytest.raises(CircuitBreakerOpenError) as exc_info:
        await shared_breaker.call(gateway_call, "good-tenant")

    assert "is OPEN" in exc_info.value.message


@pytest.mark.unit
@pytest.mark.asyncio
async def test_tenant_partitioned_breaker_isolates_failure() -> None:
    """Per-tenant breaker registry isolates bad tenant without impacting healthy tenants."""
    registry = TenantCircuitBreakerRegistry(
        breaker_factory=lambda tenant: CircuitBreaker(
            name=f"tenant-{tenant}",
            failure_rate_threshold=0.5,
            min_volume_threshold=5,
            recovery_timeout=30.0,
        )
    )

    async def gateway_call(tenant_id: str) -> str:
        breaker = await registry.get(tenant_id)
        if tenant_id == "bad-tenant":

            async def failing_worker() -> None:
                raise RuntimeError("poison pill 500")

            await breaker.call(failing_worker)
            return "unreached"
        else:

            async def healthy_worker() -> str:
                return f"success for {tenant_id}"

            return await breaker.call(healthy_worker)

    # Bad tenant trips its breaker
    for _ in range(5):
        with pytest.raises(RuntimeError):
            await gateway_call("bad-tenant")

    bad_breaker = await registry.get("bad-tenant")
    assert bad_breaker.state == CircuitState.OPEN

    # Good tenant is isolated and succeeds without error
    for _ in range(3):
        res = await gateway_call("good-tenant")
        assert res == "success for good-tenant"

    good_breaker = await registry.get("good-tenant")
    assert good_breaker.state == CircuitState.CLOSED


@pytest.mark.unit
@pytest.mark.asyncio
async def test_asgi_middleware_integration() -> None:
    """CircuitBreakerMiddleware short-circuits requests with HTTP 503 and Retry-After header."""
    breaker = CircuitBreaker(
        name="api-breaker",
        failure_rate_threshold=0.5,
        min_volume_threshold=2,
        recovery_timeout=10.0,
    )

    async def endpoint(request: Any) -> JSONResponse:
        return JSONResponse({"status": "healthy"})

    routes = [Route("/items", endpoint)]
    app = Starlette(routes=routes)
    app.add_middleware(CircuitBreakerMiddleware, breaker=breaker)

    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        # Initial request succeeds
        resp1 = await client.get("/items")
        assert resp1.status_code == 200
        assert resp1.json() == {"status": "healthy"}

        # Force breaker open
        breaker.force_open()

        # Next request short-circuits to 503
        resp2 = await client.get("/items")
        assert resp2.status_code == 503
        assert resp2.headers["content-type"] == "application/problem+json"
        assert int(resp2.headers["retry-after"]) >= 1
        data = resp2.json()
        assert data["status"] == 503
        assert data["title"] == "Service Unavailable"
        # The problem detail must not leak the internal breaker name.
        assert "api-breaker" not in resp2.text
