"""Case study lab: a request-scoped SQLAlchemy session held open across a slow outbound call.

Two layers, both deterministic and free of network access:

- A real FastAPI app over a real SQLAlchemy `AsyncAdaptedQueuePool` (SQLite file through
  aiosqlite).  The "third-party API" is an `httpx.MockTransport` handler parked on an
  `asyncio.Event`, so the tests decide exactly when the slow call returns.
  `/charge/held` keeps the connection checked out during the call; `/charge/split` commits
  first, calls with no connection held, then opens a second short transaction.
- `simulate_pool`, an integer-millisecond FIFO model of the same pool, used for the
  arithmetic the real tests cannot afford to wait for (a 2 second call at 5 requests per
  second).  The model is a queueing model, not a measurement of SQLAlchemy.

No `from __future__ import annotations`: FastAPI evaluates the endpoint annotations, and the
dependencies are local to `create_app`.
"""

import asyncio
import heapq
import json
from collections.abc import AsyncIterator, Callable
from dataclasses import dataclass, field
from typing import Annotated, Literal

import httpx
from fastapi import Depends, FastAPI, HTTPException, Request, status
from fastapi.responses import JSONResponse, StreamingResponse
from sqlalchemy import String, event, insert
from sqlalchemy.exc import TimeoutError as PoolTimeoutError
from sqlalchemy.ext.asyncio import (
    AsyncEngine,
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column

DependencyScope = Literal["request", "function"]
POOL_TIMEOUT_CODE = "3o7r"  # SQLAlchemy error code for "QueuePool limit ... reached"


class Base(DeclarativeBase):
    pass


class Order(Base):
    __tablename__ = "orders"

    id: Mapped[int] = mapped_column(primary_key=True)
    amount_cents: Mapped[int]
    status: Mapped[str] = mapped_column(String(16), default="new")
    charge_id: Mapped[str | None] = mapped_column(String(32), default=None)


# ----------------------------------------------------------------------------------------
# Arithmetic: Little's law and fleet-wide pool capacity
# ----------------------------------------------------------------------------------------


def little_load(arrival_rate_per_s: float, hold_s: float) -> float:
    """Mean connections checked out in steady state: L = lambda * W (Little's law)."""
    return arrival_rate_per_s * hold_s


def pool_capacity(pool_size: int, max_overflow: int) -> int:
    """Most connections one `QueuePool` will ever have checked out at once."""
    return pool_size + max_overflow


def fleet_connections(processes: int, pool_size: int, max_overflow: int) -> int:
    """Worst-case server connections: every process has its own pool."""
    return processes * pool_capacity(pool_size, max_overflow)


# ----------------------------------------------------------------------------------------
# A FIFO model of the pool in integer milliseconds
# ----------------------------------------------------------------------------------------


Phase = tuple[Literal["db", "io"], int]


@dataclass(frozen=True)
class Arrivals:
    """A request class: one request every `period_ms`, each doing `phases` in sequence.

    A phase is `("db", ms)` (needs a pool connection for `ms`) or `("io", ms)` (the slow
    outbound call; holds a connection only if the previous db phase did not release it).
    """

    name: str
    period_ms: int
    phases: tuple[Phase, ...]
    hold_across_io: bool


@dataclass(frozen=True)
class PoolReport:
    served: dict[str, int]
    timed_out: dict[str, int]
    waits_ms: dict[str, tuple[int, ...]]
    peak_checked_out: int

    def percentile_wait(self, name: str, pct: float) -> int:
        waits = sorted(self.waits_ms[name])
        if not waits:
            return 0
        return waits[min(len(waits) - 1, int(pct / 100 * len(waits)))]


def simulate_pool(
    classes: tuple[Arrivals, ...],
    *,
    capacity: int,
    pool_timeout_ms: int,
    duration_ms: int,
) -> PoolReport:
    """Run a deterministic FIFO pool: waiters leave when `pool_timeout_ms` expires.

    With FIFO service, handing each acquisition to the connection that frees first is exact:
    a waiter that times out never takes a connection, so it cannot delay the next one.
    A `hold_across_io` class takes one connection for its whole phase list; any other class
    takes one connection per `db` phase and none during `io`.
    """
    free_at = [0] * capacity  # min-heap of the time each connection becomes free
    heapq.heapify(free_at)
    served = {c.name: 0 for c in classes}
    timed_out = {c.name: 0 for c in classes}
    waits: dict[str, list[int]] = {c.name: [] for c in classes}
    intervals: list[tuple[int, int]] = []
    # event = (time, order, class index, phase index); order breaks ties deterministically
    events: list[tuple[int, int, int, int]] = []
    for idx, cls in enumerate(classes):
        for t in range(0, duration_ms, cls.period_ms):
            heapq.heappush(events, (t, idx, idx, 0))
    while events:
        now, _, idx, phase = heapq.heappop(events)
        cls = classes[idx]
        if cls.hold_across_io:
            span = sum(ms for _, ms in cls.phases)
            end_phase = len(cls.phases)
        else:
            kind, span = cls.phases[phase]
            end_phase = phase + 1
            if kind == "io":  # no connection: just advance time
                if end_phase >= len(cls.phases):
                    served[cls.name] += 1
                else:
                    heapq.heappush(events, (now + span, idx, idx, end_phase))
                continue
        free = free_at[0]
        start = max(now, free)
        wait = start - now
        if wait > pool_timeout_ms:
            timed_out[cls.name] += 1
            continue
        heapq.heapreplace(free_at, start + span)
        intervals.append((start, start + span))
        waits[cls.name].append(wait)
        done = start + span
        if end_phase >= len(cls.phases):
            served[cls.name] += 1
        else:
            heapq.heappush(events, (done, idx, idx, end_phase))
    return PoolReport(
        served,
        timed_out,
        {name: tuple(values) for name, values in waits.items()},
        _peak_overlap(intervals),
    )


def _peak_overlap(intervals: list[tuple[int, int]]) -> int:
    edges = sorted([(s, 1) for s, _ in intervals] + [(e, -1) for _, e in intervals])
    peak = current = 0
    for _, delta in edges:  # at equal times, -1 sorts before +1: a release precedes a take
        current += delta
        peak = max(peak, current)
    return peak


# ----------------------------------------------------------------------------------------
# Real pool, real session, fake third party
# ----------------------------------------------------------------------------------------


def make_engine(
    path: str, *, pool_size: int, max_overflow: int = 0, pool_timeout: float = 30.0
) -> AsyncEngine:
    """File SQLite uses `AsyncAdaptedQueuePool` (sqlalchemy 2.1.8 dialects/sqlite/aiosqlite.py)."""
    return create_async_engine(
        f"sqlite+aiosqlite:///{path}",
        pool_size=pool_size,
        max_overflow=max_overflow,
        pool_timeout=pool_timeout,
    )


async def create_schema(engine: AsyncEngine, orders: int) -> None:
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
        await conn.execute(
            insert(Order), [{"id": i, "amount_cents": 100 * i} for i in range(1, orders + 1)]
        )


@dataclass
class PoolProbe:
    """Counts checkouts and the peak number of simultaneously checked-out connections."""

    engine: AsyncEngine
    checkouts: int = 0
    peak: int = 0
    _current: int = field(default=0, repr=False)

    def __post_init__(self) -> None:
        sync_engine = self.engine.sync_engine

        def on_checkout(*_args: object) -> None:
            self.checkouts += 1
            self._current += 1
            self.peak = max(self.peak, self._current)

        def on_checkin(*_args: object) -> None:
            self._current -= 1

        event.listen(sync_engine, "checkout", on_checkout)
        event.listen(sync_engine, "checkin", on_checkin)

    @property
    def checked_out(self) -> int:
        return self._current


class SlowUpstream:
    """The slow third party: every call parks on `gate` until the test opens it."""

    def __init__(self, checked_out: Callable[[], int]) -> None:
        self._gate = asyncio.Event()
        self._checked_out = checked_out
        self.fail = False
        self.in_flight = 0
        self.calls = 0
        self.checked_out_when_called: list[int] = []

    def open(self) -> None:
        self._gate.set()

    async def _handle(self, request: httpx.Request) -> httpx.Response:
        self.calls += 1
        self.in_flight += 1
        self.checked_out_when_called.append(self._checked_out())
        try:
            await self._gate.wait()
        finally:
            self.in_flight -= 1
        if self.fail:
            return httpx.Response(502, json={"error": "bad gateway"})
        order_id = json.loads(request.content)["order_id"]
        return httpx.Response(200, json={"charge_id": f"ch-{order_id}"})

    def client(self) -> httpx.AsyncClient:
        return httpx.AsyncClient(
            transport=httpx.MockTransport(self._handle), base_url="https://payments.example"
        )


@dataclass(frozen=True)
class OrderSnapshot:
    """Plain values copied out of the ORM object before its transaction ends."""

    id: int
    amount_cents: int


class OutboundFailed(Exception):
    pass


async def call_third_party(
    upstream: httpx.AsyncClient, snapshot: OrderSnapshot, deadline_s: float | None
) -> str:
    """POST the charge with an overall deadline; `None` means wait as long as it takes."""
    try:
        async with asyncio.timeout(deadline_s):
            response = await upstream.post(
                "/charges", json={"order_id": snapshot.id, "amount": snapshot.amount_cents}
            )
    except TimeoutError as exc:
        raise OutboundFailed("deadline") from exc
    if response.status_code != status.HTTP_200_OK:
        raise OutboundFailed(f"upstream {response.status_code}")
    return str(response.json()["charge_id"])


def create_app(
    engine: AsyncEngine,
    upstream: httpx.AsyncClient,
    *,
    deadline_s: float | None = None,
    stream_gate: asyncio.Event | None = None,
) -> FastAPI:
    sessions = async_sessionmaker(engine)  # expire_on_commit stays True on purpose
    app = FastAPI()

    @app.exception_handler(PoolTimeoutError)
    async def pool_exhausted(_request: Request, _exc: PoolTimeoutError) -> JSONResponse:
        # Fail fast and tell the client when to retry; never echo the pool numbers back.
        return JSONResponse(
            {"detail": "database busy"}, status.HTTP_503_SERVICE_UNAVAILABLE, {"Retry-After": "1"}
        )

    @app.exception_handler(OutboundFailed)
    async def outbound_failed(_request: Request, exc: OutboundFailed) -> JSONResponse:
        code = (
            status.HTTP_504_GATEWAY_TIMEOUT
            if str(exc) == "deadline"
            else status.HTTP_502_BAD_GATEWAY
        )
        return JSONResponse({"detail": str(exc)}, code)

    # The request-scoped session: the session object is cheap, the connection is not.
    async def get_session() -> AsyncIterator[AsyncSession]:
        async with sessions() as session:
            yield session

    async def load(session: AsyncSession, order_id: int) -> Order:
        order = await session.get(Order, order_id)
        if order is None:
            raise HTTPException(status.HTTP_404_NOT_FOUND, "order not found")
        return order

    @app.get("/healthz")
    async def healthz() -> dict[str, str]:
        return {"status": "ok"}  # no database: a liveness probe cannot see the starvation

    @app.get("/orders/{order_id}")
    async def read_order(
        order_id: int, session: Annotated[AsyncSession, Depends(get_session)]
    ) -> dict[str, str | int | None]:
        order = await load(session, order_id)
        return {"id": order.id, "status": order.status, "charge_id": order.charge_id}

    @app.post("/orders/{order_id}/charge/held")
    async def charge_held(
        order_id: int, session: Annotated[AsyncSession, Depends(get_session)]
    ) -> dict[str, str]:
        order = await load(session, order_id)  # autobegin: the connection is checked out here
        snapshot = OrderSnapshot(order.id, order.amount_cents)
        charge_id = await call_third_party(upstream, snapshot, deadline_s)  # ... and kept
        order.status, order.charge_id = "charged", charge_id
        await session.commit()  # first release of the connection
        return {"charge_id": charge_id}

    @app.post("/orders/{order_id}/charge/split")
    async def charge_split(
        order_id: int, session: Annotated[AsyncSession, Depends(get_session)]
    ) -> dict[str, str]:
        async with session.begin():  # transaction 1: short
            order = await load(session, order_id)
            order.status = "charging"
            snapshot = OrderSnapshot(order.id, order.amount_cents)
        # `begin()` committed and the connection went back to the pool before this line.
        try:
            charge_id = await call_third_party(upstream, snapshot, deadline_s)
        except OutboundFailed:
            async with session.begin():  # transaction 2 (failure branch)
                (await load(session, order_id)).status = "charge_failed"
            raise
        async with session.begin():  # transaction 2: short
            order = await load(session, order_id)
            order.status, order.charge_id = "charged", charge_id
        return {"charge_id": charge_id}

    @app.post("/orders/{order_id}/charge/call-first")
    async def charge_call_first(
        order_id: int, session: Annotated[AsyncSession, Depends(get_session)]
    ) -> dict[str, str]:
        # The session exists but has run no statement, so it owns no connection yet.
        snapshot = OrderSnapshot(order_id, 100 * order_id)
        charge_id = await call_third_party(upstream, snapshot, deadline_s)
        async with session.begin():
            (await load(session, order_id)).charge_id = charge_id
        return {"charge_id": charge_id}

    async def stream(order_id: int, session: AsyncSession) -> StreamingResponse:
        order = await load(session, order_id)
        body = f"order {order.id} {order.status}\n".encode()

        async def chunks() -> AsyncIterator[bytes]:
            yield body
            if stream_gate is not None:
                await stream_gate.wait()  # a slow client or a slow downstream writer
            yield b"done\n"

        return StreamingResponse(chunks(), media_type="text/plain")

    @app.get("/orders/{order_id}/export/request-scope")
    async def export_request_scope(
        order_id: int, session: Annotated[AsyncSession, Depends(get_session)]
    ) -> StreamingResponse:
        return await stream(order_id, session)

    @app.get("/orders/{order_id}/export/function-scope")
    async def export_function_scope(
        order_id: int, session: Annotated[AsyncSession, Depends(get_session, scope="function")]
    ) -> StreamingResponse:
        return await stream(order_id, session)

    return app
