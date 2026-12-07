"""Lab: a request-scoped session held across a slow outbound call starves the pool."""

import asyncio
import time
from collections.abc import AsyncGenerator, Callable
from contextlib import asynccontextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Literal

import httpx
import pytest
from sqlalchemy.exc import TimeoutError as PoolTimeoutError
from sqlalchemy.ext.asyncio import AsyncEngine, async_sessionmaker

from api_labs.f24_api_failure_case_studies.connection_pool_exhaustion import (
    POOL_TIMEOUT_CODE,
    Arrivals,
    Order,
    Phase,
    PoolProbe,
    SlowUpstream,
    create_app,
    create_schema,
    fleet_connections,
    little_load,
    make_engine,
    pool_capacity,
    simulate_pool,
)

POOL = 3
# Tests that study the pool timeout pass a short one; everywhere else a burst may queue for the
# pool (nine released calls on three connections) and must not race a wall-clock limit: every
# commit is an fsync on Linux, and a loaded host made some of the nine wait past 0.2 s.
QUEUE_TIMEOUT_S = 30.0
Mode = Literal["held", "split", "call-first"]


async def wait_until(predicate: Callable[[], bool], what: str, limit_s: float = 5.0) -> None:
    """Poll the event loop until `predicate` holds; fail loudly instead of hanging."""
    deadline = time.monotonic() + limit_s
    while not predicate():
        if time.monotonic() > deadline:
            raise AssertionError(f"timed out waiting for: {what}")
        await asyncio.sleep(0.005)


@dataclass
class Lab:
    engine: AsyncEngine
    probe: PoolProbe
    upstream: SlowUpstream
    client: httpx.AsyncClient

    def charge(self, mode: Mode, order_id: int) -> "asyncio.Task[httpx.Response]":
        return asyncio.create_task(self.client.post(f"/orders/{order_id}/charge/{mode}"))

    async def charge_parked(
        self, mode: Mode, order_ids: range
    ) -> list["asyncio.Task[httpx.Response]"]:
        """Start requests one at a time, each parked at the upstream before the next starts."""
        tasks: list[asyncio.Task[httpx.Response]] = []
        for order_id in order_ids:
            tasks.append(self.charge(mode, order_id))
            await wait_until(lambda: self.upstream.calls == len(tasks), f"call {len(tasks)}")
        return tasks

    async def order_status(self, order_id: int) -> str:
        async with async_sessionmaker(self.engine)() as session:
            order = await session.get(Order, order_id)
            assert order is not None
            return order.status


@asynccontextmanager
async def open_lab(
    tmp_path: Path,
    *,
    pool_size: int = POOL,
    max_overflow: int = 0,
    pool_timeout: float = QUEUE_TIMEOUT_S,
    deadline_s: float | None = None,
    stream_gate: asyncio.Event | None = None,
    orders: int = 12,
) -> AsyncGenerator[Lab]:
    engine = make_engine(
        str(tmp_path / "lab.db"),
        pool_size=pool_size,
        max_overflow=max_overflow,
        pool_timeout=pool_timeout,
    )
    await create_schema(engine, orders)
    probe = PoolProbe(engine)
    upstream = SlowUpstream(lambda: probe.checked_out)
    app = create_app(engine, upstream.client(), deadline_s=deadline_s, stream_gate=stream_gate)
    client = httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")
    try:
        yield Lab(engine, probe, upstream, client)
    finally:
        upstream.open()  # never leave a parked call behind
        await client.aclose()
        await engine.dispose()


# ---- arithmetic ------------------------------------------------------------------------


@pytest.mark.unit
def test_five_requests_per_second_for_two_seconds_needs_exactly_ten_connections() -> None:
    assert little_load(5, 2.0) == 10.0
    assert little_load(5, 2.0) == pool_capacity(10, 0)  # no headroom at all
    assert little_load(5, 0.010) == pytest.approx(0.05)  # the same traffic, DB time only


@pytest.mark.unit
def test_every_worker_process_has_its_own_pool_so_the_fleet_multiplies_the_limit() -> None:
    assert pool_capacity(5, 10) == 15  # QueuePool defaults: pool_size=5, max_overflow=10
    assert fleet_connections(processes=16, pool_size=5, max_overflow=10) == 240
    assert fleet_connections(processes=16, pool_size=5, max_overflow=10) > 100  # PG default


# ---- the queueing model ----------------------------------------------------------------

SLOW_PHASES: tuple[Phase, ...] = (("db", 5), ("io", 2000), ("db", 5))


def run_model(*, hold: bool, period_ms: int = 200) -> tuple[int, int, int, int]:
    slow = Arrivals("slow", period_ms, SLOW_PHASES, hold_across_io=hold)
    fast = Arrivals("fast", 20, (("db", 5),), hold_across_io=False)
    report = simulate_pool((slow, fast), capacity=10, pool_timeout_ms=30_000, duration_ms=60_000)
    return (
        report.peak_checked_out,
        report.percentile_wait("fast", 50),
        report.percentile_wait("fast", 99),
        sum(report.timed_out.values()),
    )


@pytest.mark.unit
def test_model_held_session_pins_all_ten_connections_and_delays_the_fast_endpoint() -> None:
    peak, fast_p50, fast_p99, timed_out = run_model(hold=True)
    assert peak == 10
    assert (fast_p50, fast_p99, timed_out) == (960, 1860, 0)  # queued, not yet failing


@pytest.mark.unit
def test_model_split_transactions_keep_the_same_traffic_at_two_connections() -> None:
    peak, fast_p50, fast_p99, timed_out = run_model(hold=False)
    assert peak == 2
    assert (fast_p50, fast_p99, timed_out) == (0, 0, 0)


@pytest.mark.unit
def test_model_double_the_rate_makes_held_sessions_time_out_but_not_split_ones() -> None:
    held = run_model(hold=True, period_ms=100)
    split = run_model(hold=False, period_ms=100)
    assert held[3] == 1420  # 153 slow + 1267 fast requests exceeded the 30 s pool_timeout
    assert split == (2, 0, 0, 0)


# ---- the real pool ---------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_held_requests_keep_one_connection_each_for_the_whole_outbound_call(
    tmp_path: Path,
) -> None:
    async with open_lab(tmp_path) as lab:
        tasks = await lab.charge_parked("held", range(1, POOL + 1))
        assert lab.upstream.in_flight == POOL
        assert lab.probe.checked_out == POOL
        assert lab.upstream.checked_out_when_called == [1, 2, 3]
        lab.upstream.open()
        assert [r.status_code for r in await asyncio.gather(*tasks)] == [200] * POOL
        assert lab.probe.checked_out == 0
        assert lab.probe.peak == POOL


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unrelated_endpoint_waits_pool_timeout_then_gets_503_while_healthz_stays_green(
    tmp_path: Path,
) -> None:
    async with open_lab(tmp_path, pool_timeout=0.2) as lab:
        tasks = await lab.charge_parked("held", range(1, POOL + 1))
        started = time.perf_counter()
        starved = await lab.client.get("/orders/10")
        waited = time.perf_counter() - started
        health = await lab.client.get("/healthz")
        assert starved.status_code == 503
        assert starved.headers["Retry-After"] == "1"
        assert starved.json() == {"detail": "database busy"}
        assert waited >= 0.15  # it queued for pool_timeout; it did not fail instantly
        assert health.status_code == 200  # a liveness probe never touches the pool
        lab.upstream.open()
        await asyncio.gather(*tasks)
        recovered = await lab.client.get("/orders/10")
        assert recovered.status_code == 200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_split_transactions_hold_no_connection_during_the_outbound_call(
    tmp_path: Path,
) -> None:
    async with open_lab(tmp_path, orders=12) as lab:
        tasks = await lab.charge_parked("split", range(1, 3 * POOL + 1))
        assert lab.upstream.in_flight == 3 * POOL  # three times the pool size, all parked
        assert lab.probe.checked_out == 0
        assert lab.upstream.checked_out_when_called == [0] * (3 * POOL)
        assert (await lab.client.get("/orders/12")).status_code == 200
        intermediate = await lab.client.get("/orders/1")
        assert intermediate.json()["status"] == "charging"  # the price of splitting
        lab.upstream.open()
        assert {r.status_code for r in await asyncio.gather(*tasks)} == {200}
        assert await lab.order_status(1) == "charged"
        assert lab.probe.peak <= POOL


@pytest.mark.unit
@pytest.mark.asyncio
async def test_failed_upstream_rolls_back_a_held_order_but_records_failure_when_split(
    tmp_path: Path,
) -> None:
    async with open_lab(tmp_path) as lab:
        lab.upstream.fail = True
        lab.upstream.open()
        held = await lab.client.post("/orders/1/charge/held")
        split = await lab.client.post("/orders/2/charge/split")
        assert (held.status_code, split.status_code) == (502, 502)
        assert await lab.order_status(1) == "new"  # the rollback erased any trace
        assert await lab.order_status(2) == "charge_failed"
        assert lab.probe.checked_out == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_session_without_a_statement_owns_no_connection_during_the_call(
    tmp_path: Path,
) -> None:
    async with open_lab(tmp_path) as lab:
        tasks = await lab.charge_parked("call-first", range(1, 2 * POOL + 1))
        assert lab.probe.checkouts == 0  # a Session checks out lazily, on its first statement
        assert lab.upstream.checked_out_when_called == [0] * (2 * POOL)
        lab.upstream.open()
        assert {r.status_code for r in await asyncio.gather(*tasks)} == {200}
        assert lab.probe.checkouts == 2 * POOL


@pytest.mark.unit
@pytest.mark.asyncio
async def test_outbound_deadline_bounds_how_long_a_held_connection_can_be_pinned(
    tmp_path: Path,
) -> None:
    async with open_lab(tmp_path, deadline_s=0.05) as lab, asyncio.timeout(5):
        response = await lab.client.post("/orders/1/charge/held")  # upstream never answers
        assert response.status_code == 504
        assert response.json() == {"detail": "deadline"}
        assert lab.upstream.in_flight == 0  # the parked call was cancelled
        assert lab.probe.checked_out == 0  # and the connection came back


@pytest.mark.unit
@pytest.mark.asyncio
async def test_default_dependency_scope_pins_the_connection_until_the_stream_ends(
    tmp_path: Path,
) -> None:
    for scope, expected_during_stream in (("request-scope", 1), ("function-scope", 0)):
        gate = asyncio.Event()
        (tmp_path / scope).mkdir()
        async with open_lab(tmp_path / scope, stream_gate=gate) as lab:
            task = asyncio.create_task(lab.client.get(f"/orders/1/export/{scope}"))
            await wait_until(lambda: lab.probe.checkouts == 1, "the export read")
            await asyncio.sleep(0.05)
            assert lab.probe.checked_out == expected_during_stream, scope
            gate.set()
            assert (await task).status_code == 200
            assert lab.probe.checked_out == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_raising_max_overflow_only_moves_the_cliff(tmp_path: Path) -> None:
    async with open_lab(tmp_path, pool_size=2, max_overflow=2, pool_timeout=0.1) as lab:
        held = [await lab.engine.connect() for _ in range(pool_capacity(2, 2))]
        assert lab.probe.checked_out == 4
        with pytest.raises(PoolTimeoutError) as caught:
            await lab.engine.connect()
        assert caught.value.code == POOL_TIMEOUT_CODE
        assert "QueuePool limit of size 2 overflow 2 reached" in str(caught.value)
        assert "timeout 0.10" in str(caught.value)
        for conn in held:
            await conn.close()
        assert lab.probe.checked_out == 0
