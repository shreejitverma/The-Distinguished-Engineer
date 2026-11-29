"""Unit tests for adaptive concurrency limits using Little's Law, Vegas, and Gradient2."""

from __future__ import annotations

import asyncio
from typing import TYPE_CHECKING

import httpx
import pytest
from starlette.applications import Starlette
from starlette.responses import JSONResponse
from starlette.routing import Route

from api_labs.f16_resilience_rate_limiting_and_idempotency.adaptive_concurrency import (
    AdaptiveConcurrencyMiddleware,
    Gradient2Limiter,
    VegasLimiter,
)

if TYPE_CHECKING:
    from starlette.requests import Request


@pytest.mark.unit
def test_littles_law_equilibrium_concurrency() -> None:
    """Validate Little's Law: L = lambda * W (Concurrency = Throughput * Latency)."""
    # System with arrival rate 200 RPS and average service latency of 15ms (0.015s)
    arrival_rate_rps = 200.0
    mean_latency_sec = 0.015
    expected_concurrency = arrival_rate_rps * mean_latency_sec
    assert expected_concurrency == pytest.approx(3.0)

    # If latency doubles due to queueing (30ms), concurrency must double to sustain 200 RPS
    degraded_latency_sec = 0.030
    inflated_concurrency = arrival_rate_rps * degraded_latency_sec
    assert inflated_concurrency == pytest.approx(6.0)


@pytest.mark.unit
def test_vegas_expands_under_no_queue_delay() -> None:
    """TCP Vegas increases limit when estimated queue backlog is below alpha."""
    limiter = VegasLimiter(
        initial_limit=10.0,
        min_limit=2.0,
        max_limit=50.0,
        alpha=3.0,
        beta=6.0,
        step_size=1.0,
    )
    # Establish baseline RTT at 10ms
    limiter.update(sample_rtt_ms=10.0, inflight=5)
    assert limiter.base_rtt_ms == 10.0
    assert limiter.current_limit == 11.0  # queue_size = 10 * (1 - 10/10) = 0 <= alpha

    # Next sample at 11ms: queue_size = 11 * (1 - 10/11) = 1.0 <= alpha
    limiter.update(sample_rtt_ms=11.0, inflight=8)
    assert limiter.current_limit == 12.0


@pytest.mark.unit
def test_vegas_contracts_when_queue_delay_rises() -> None:
    """TCP Vegas decreases limit when queue backlog exceeds beta."""
    limiter = VegasLimiter(
        initial_limit=20.0,
        min_limit=2.0,
        max_limit=50.0,
        alpha=2.0,
        beta=5.0,
        step_size=2.0,
    )
    # Baseline established at 10ms
    limiter.update(sample_rtt_ms=10.0, inflight=10)
    assert limiter.base_rtt_ms == 10.0

    # Latency inflates to 30ms: queue_size = 22 * (1 - 10/30) = 14.67 >= beta (5.0)
    limiter.update(sample_rtt_ms=30.0, inflight=20)
    assert limiter.current_limit == 20.0  # Decreased by step_size 2.0


@pytest.mark.unit
def test_vegas_equilibrium_deadband() -> None:
    """TCP Vegas keeps limit unchanged when queue backlog is between alpha and beta."""
    limiter = VegasLimiter(
        initial_limit=20.0,
        min_limit=2.0,
        max_limit=50.0,
        alpha=2.0,
        beta=6.0,
        step_size=1.0,
    )
    # Baseline at 10ms
    limiter.update(sample_rtt_ms=10.0, inflight=10)
    # Limit is now 21.0
    # At sample 12ms: queue_size = 21 * (1 - 10/12) = 3.5, which is between alpha(2) and beta(6)
    limit_before = limiter.current_limit
    limiter.update(sample_rtt_ms=12.0, inflight=15)
    assert limiter.current_limit == limit_before


@pytest.mark.unit
def test_gradient2_expands_when_rtt_at_baseline() -> None:
    """Gradient2 expands concurrency ceiling when sample RTT matches baseline."""
    limiter = Gradient2Limiter(
        initial_limit=16.0,
        min_limit=2.0,
        max_limit=100.0,
        rtt_tolerance=1.0,
        alpha_long=0.1,
        alpha_short=0.5,
        smoothing=0.5,
        app_limited_threshold=0.5,
    )
    # Initialize baseline at 20ms
    limiter.update(sample_rtt_ms=20.0, inflight=10)
    initial_limit = limiter.current_limit
    # Feed more 20ms samples with high in-flight: gradient is 1.0, adds headroom
    for _ in range(5):
        limiter.update(sample_rtt_ms=20.0, inflight=12)

    assert limiter.current_limit > initial_limit


@pytest.mark.unit
def test_gradient2_contracts_when_queueing_latency_rises() -> None:
    """Gradient2 contracts concurrency limit when short-term RTT spikes."""
    limiter = Gradient2Limiter(
        initial_limit=50.0,
        min_limit=5.0,
        max_limit=100.0,
        rtt_tolerance=1.0,
        alpha_long=0.01,
        alpha_short=0.8,
        smoothing=0.5,
    )
    # Prime baseline at 10ms
    limiter.update(sample_rtt_ms=10.0, inflight=25)
    limit_before = limiter.current_limit

    # Latency jumps to 50ms (5x baseline): gradient drops to clamp floor 0.5
    for _ in range(5):
        limiter.update(sample_rtt_ms=50.0, inflight=40)

    assert limiter.current_limit < limit_before


@pytest.mark.unit
def test_gradient2_app_limited_prevents_unearned_limit_growth() -> None:
    """Gradient2 suppresses limit expansion when current in-flight is below threshold."""
    limiter = Gradient2Limiter(
        initial_limit=20.0,
        min_limit=2.0,
        max_limit=100.0,
        app_limited_threshold=0.75,
    )
    # Prime baseline at 10ms
    limiter.update(sample_rtt_ms=10.0, inflight=18)
    limit_primed = limiter.current_limit

    # Send requests with only 2 in-flight (< 20 * 0.75 = 15): limit must not grow
    for _ in range(5):
        limiter.update(sample_rtt_ms=10.0, inflight=2)

    assert limiter.current_limit == limit_primed


@pytest.mark.unit
def test_gradient2_fast_recovery_on_sudden_latency_drop() -> None:
    """Gradient2 accelerates baseline recovery when long_rtt exceeds 2x short_rtt."""
    limiter = Gradient2Limiter(
        initial_limit=20.0,
        min_limit=2.0,
        max_limit=100.0,
        alpha_long=0.01,
        alpha_short=0.8,
    )
    # Seed baseline at elevated latency of 100ms
    limiter.update(sample_rtt_ms=100.0, inflight=10)
    assert limiter.long_rtt_ms == 100.0

    # Latency suddenly drops to 10ms: long_rtt/short_rtt > 2.0 triggers fast 0.95 decay
    limiter.update(sample_rtt_ms=10.0, inflight=10)
    assert limiter.long_rtt_ms is not None
    # If only alpha_long (0.01) was applied, long_rtt would be 0.99*100 + 0.01*10 = 99.1
    # With fast decay 0.95: 99.1 * 0.95 = 94.145
    assert limiter.long_rtt_ms < 95.0


@pytest.mark.unit
def test_gradient2_drop_penalty_on_error_or_timeout() -> None:
    """Gradient2 penalizes limit immediately when a request is dropped or timed out."""
    limiter = Gradient2Limiter(
        initial_limit=40.0,
        min_limit=5.0,
        backoff_factor=0.75,
    )
    new_limit = limiter.update(sample_rtt_ms=0.0, inflight=30, did_drop=True)
    assert new_limit == pytest.approx(30.0)
    assert limiter.current_limit == pytest.approx(30.0)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_asgi_middleware_admits_within_limit_and_sheds_excess() -> None:
    """ASGI middleware admits within limit and returns 503 with Retry-After when saturated."""
    limiter = Gradient2Limiter(initial_limit=2.0, min_limit=1.0, max_limit=10.0)
    release_barrier = asyncio.Event()

    async def slow_endpoint(request: Request) -> JSONResponse:
        await release_barrier.wait()
        return JSONResponse({"status": "ok"})

    starlette_app = Starlette(routes=[Route("/work", slow_endpoint)])
    app = AdaptiveConcurrencyMiddleware(
        starlette_app,
        limiter=limiter,
        rejection_status=503,
        retry_after_seconds=2,
    )

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app),
        base_url="http://test",
    ) as client:
        # Launch two requests concurrently to saturate the limit of 2
        t1 = asyncio.create_task(client.get("/work"))
        t2 = asyncio.create_task(client.get("/work"))
        await asyncio.sleep(0.01)  # Allow both to enter the middleware

        assert app.inflight == 2

        # A third request arrives while inflight == 2 >= limit(2)
        shed_response = await client.get("/work")
        assert shed_response.status_code == 503
        assert shed_response.headers["retry-after"] == "2"
        assert shed_response.headers["x-concurrency-limit"] == "2"
        assert shed_response.headers["x-concurrency-inflight"] == "2"
        assert shed_response.json() == {
            "error": "concurrency_limit_exceeded",
            "inflight": 2,
            "limit": 2,
        }
        # Shedding must not feed the limiter: the ceiling is unchanged by a rejection
        assert limiter.current_limit == pytest.approx(2.0)

        # Release first two requests
        release_barrier.set()
        res1 = await t1
        res2 = await t2
        assert res1.status_code == 200
        assert res2.status_code == 200
        assert app.inflight == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_asgi_middleware_inflight_counter_invariants_on_handler_crash() -> None:
    """ASGI middleware decrements inflight and records drop when downstream handler raises."""
    limiter = Gradient2Limiter(initial_limit=10.0, min_limit=2.0, backoff_factor=0.8)

    async def crashing_endpoint(request: Request) -> JSONResponse:
        msg = "database connection failure"
        raise RuntimeError(msg)

    starlette_app = Starlette(routes=[Route("/crash", crashing_endpoint)])
    app = AdaptiveConcurrencyMiddleware(starlette_app, limiter=limiter)

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app),
        base_url="http://test",
    ) as client:
        with pytest.raises(RuntimeError, match="database connection failure"):
            await client.get("/crash")

        # In-flight counter must be safely restored to 0 via finally block
        assert app.inflight == 0
        # Limiter must have backed off due to crash (did_drop=True)
        assert limiter.current_limit == pytest.approx(8.0)
