"""Case study lab: one blocking call inside ``async def`` freezing a worker fleet.

Two halves, both deterministic.

1. A discrete-event model of a fleet of single-event-loop workers behind a round-robin
   load balancer.  A handler that blocks the loop thread serves one request at a time, so a
   liveness probe served by the same loop waits behind every accepted request.  The model
   reproduces the outage chain: capacity collapse, probe timeouts, kubelet-style restarts,
   load shifting onto the survivors, and a fully dark fleet.
2. Real FastAPI endpoints in-process.  A rendezvous gate shows, without any timing guess,
   whether the liveness handler could run while a "slow upstream" call was in flight.
"""

from __future__ import annotations

import asyncio
import heapq
import http.client
import http.server
import threading
import time
from collections import deque
from contextlib import contextmanager
from dataclasses import dataclass, field, replace
from enum import Enum
from typing import TYPE_CHECKING, ClassVar

import httpx
from fastapi import FastAPI
from pydantic import BaseModel

if TYPE_CHECKING:
    from collections.abc import Generator

US = 1_000_000  # microseconds per second; every model time is an integer number of microseconds


class Mode(Enum):
    """How a request spends its slow call."""

    BLOCKING = "blocking"  # sync call on the loop thread: the bug
    OFFLOAD = "offload"  # sync call in a thread pool: a def endpoint or asyncio.to_thread
    ASYNC = "async"  # awaiting non-blocking I/O: the loop is free while waiting


@dataclass(frozen=True, slots=True)
class ProbeConfig:
    """Kubernetes defaults: period 10 s, timeout 1 s, failureThreshold 3."""

    period_us: int = 10 * US
    timeout_us: int = 1 * US
    failure_threshold: int = 3


@dataclass(frozen=True, slots=True)
class Scenario:
    workers: int = 8
    offered_rps: int = 48
    duration_us: int = 400 * US
    normal_block_us: int = 20_000  # the upstream call when healthy: 20 ms
    degraded_block_us: int = 200_000  # the upstream call when slow: 200 ms
    degraded_from_us: int = 60 * US
    degraded_until_us: int = 400 * US
    mode: Mode = Mode.BLOCKING
    probe: ProbeConfig = field(default_factory=ProbeConfig)
    boot_us: int = 20 * US  # a restarted worker rejoins the balancer this long after the kill
    limit_concurrency: int | None = None  # in-flight cap per worker; excess gets 503
    threads: int = 40  # thread-pool size in OFFLOAD mode (AnyIO's default limiter)
    slo_us: int = 2 * US  # a response slower than this counts as a failure for the client
    probe_phase_us: int = 0  # first probe time of worker 0; worker i adds i * period / workers
    arrivals_us: tuple[int, ...] | None = None  # explicit arrival times instead of a uniform stream
    external_kills: tuple[tuple[int, int], ...] = ()  # (time_us, worker): a deploy or node loss

    def block_us(self, at_us: int) -> int:
        degraded = self.degraded_from_us <= at_us < self.degraded_until_us
        return self.degraded_block_us if degraded else self.normal_block_us


def capacity_rps(block_us: int) -> float:
    """Requests per second one event loop can serve when each blocks it for ``block_us``."""
    return US / block_us


def utilization(rps: float, block_us: int) -> float:
    return rps * block_us / US


@dataclass(frozen=True, slots=True)
class FleetResult:
    total: int
    good: int
    slow: int
    lost: int  # in flight on a worker when the kubelet killed it
    shed: int  # rejected with 503 by the concurrency limit
    no_backend: int  # arrived while every worker was down
    kills: tuple[tuple[int, int], ...]  # (time_us, worker index)
    probe_failures: int
    max_probe_latency_us: int
    min_up: int
    dark_us: int  # total time with zero workers up

    @property
    def availability(self) -> float:
        return self.good / self.total if self.total else 1.0

    @property
    def first_kill_us(self) -> int | None:
        return self.kills[0][0] if self.kills else None


# Event kinds, ordered so that at the same instant a restart precedes an arrival and an
# arrival precedes a probe: a probe sees every request that reached the worker first.
_RESTART, _ARRIVAL, _PROBE, _KILL = range(4)


@dataclass(slots=True)
class _Worker:
    up: bool = True
    generation: int = 0
    free_at: int = 0  # when the loop thread is next idle (BLOCKING)
    pending: deque[int] = field(default_factory=lambda: deque[int]())  # finish times in flight
    pool: list[int] = field(default_factory=lambda: list[int]())  # thread free times (OFFLOAD)
    fails: int = 0
    killed_at: dict[int, int] = field(default_factory=lambda: dict[int, int]())  # by generation


@dataclass(slots=True)
class _Record:
    arrival: int
    finish: int
    worker: int
    generation: int


def _uniform_arrivals(rps: int, duration_us: int) -> list[int]:
    step = US // rps
    return list(range(0, duration_us, step))


def simulate_fleet(s: Scenario) -> FleetResult:
    workers = [_Worker() for _ in range(s.workers)]
    events: list[tuple[int, int, int, int]] = []  # (time, kind, seq, worker)
    seq = 0

    def push(time_us: int, kind: int, worker: int) -> None:
        nonlocal seq
        heapq.heappush(events, (time_us, kind, seq, worker))
        seq += 1

    arrivals = (
        s.arrivals_us
        if s.arrivals_us is not None
        else _uniform_arrivals(s.offered_rps, s.duration_us)
    )
    for at in arrivals:
        push(at, _ARRIVAL, -1)
    for at, victim in s.external_kills:
        push(at, _KILL, victim)
    for i in range(s.workers):
        first = s.probe_phase_us + i * s.probe.period_us // s.workers
        for at in range(first, s.duration_us, s.probe.period_us):
            push(at, _PROBE, i)

    records: list[_Record] = []
    kills: list[tuple[int, int]] = []
    probe_failures = 0
    max_probe_latency = 0
    shed = 0
    no_backend = 0
    rr = 0
    min_up = s.workers
    dark_since: int | None = None
    dark_us = 0

    def up_count() -> int:
        return sum(1 for w in workers if w.up)

    while events:
        now, kind, _, wi = heapq.heappop(events)
        if kind == _RESTART:
            w = workers[wi]
            w.up = True
            w.free_at = now
            w.pending.clear()
            w.pool.clear()
            w.fails = 0
            if dark_since is not None:
                dark_us += now - dark_since
                dark_since = None
        elif kind == _KILL:
            w = workers[wi]
            if not w.up:
                continue
            w.up = False
            w.killed_at[w.generation] = now
            w.generation += 1
            kills.append((now, wi))
            push(now + s.boot_us, _RESTART, wi)
            n_up = up_count()
            min_up = min(min_up, n_up)
            if n_up == 0 and dark_since is None:
                dark_since = now
        elif kind == _ARRIVAL:
            chosen = next(
                (j for j in ((rr + k) % s.workers for k in range(s.workers)) if workers[j].up),
                None,
            )
            if chosen is None:
                no_backend += 1
                continue
            rr = chosen + 1
            w = workers[chosen]
            if s.mode is Mode.BLOCKING:
                while w.pending and w.pending[0] <= now:
                    w.pending.popleft()
                if s.limit_concurrency is not None and len(w.pending) >= s.limit_concurrency:
                    shed += 1  # the cheap 503 runs on the loop but costs ~0
                    continue
                start = max(w.free_at, now)
                finish = start + s.block_us(start)
                w.free_at = finish
                w.pending.append(finish)
            elif s.mode is Mode.OFFLOAD:
                start = now if len(w.pool) < s.threads else max(now, heapq.heappop(w.pool))
                finish = start + s.block_us(start)
                heapq.heappush(w.pool, finish)
            else:
                finish = now + s.block_us(now)
            records.append(_Record(now, finish, chosen, w.generation))
        else:  # _PROBE
            w = workers[wi]
            if not w.up:
                continue
            latency = max(0, w.free_at - now) if s.mode is Mode.BLOCKING else 0
            max_probe_latency = max(max_probe_latency, latency)
            if latency > s.probe.timeout_us:
                probe_failures += 1
                w.fails += 1
                if w.fails >= s.probe.failure_threshold:
                    w.fails = -(10**9)  # one kill per episode; the restart resets it
                    push(now + s.probe.timeout_us, _KILL, wi)
            else:
                w.fails = 0

    good = slow = lost = 0
    for r in records:
        killed = workers[r.worker].killed_at.get(r.generation)
        if killed is not None and killed < r.finish:
            lost += 1
        elif r.finish - r.arrival <= s.slo_us:
            good += 1
        else:
            slow += 1
    total = len(arrivals)
    return FleetResult(
        total=total,
        good=good,
        slow=slow,
        lost=lost,
        shed=shed,
        no_backend=no_backend,
        kills=tuple(kills),
        probe_failures=probe_failures,
        max_probe_latency_us=max_probe_latency,
        min_up=min_up,
        dark_us=dark_us + (s.duration_us - dark_since if dark_since is not None else 0),
    )


def describe(result: FleetResult, label: str) -> str:
    first = "never" if result.first_kill_us is None else f"{result.first_kill_us / US:.1f}s"
    return (
        f"{label:<22} kills={len(result.kills):>3} first_kill={first:>7} min_up={result.min_up} "
        f"dark={result.dark_us / US:>5.1f}s good={result.availability:6.1%} "
        f"lost={result.lost} shed={result.shed} no_backend={result.no_backend} "
        f"max_probe_latency={result.max_probe_latency_us / US:.2f}s"
    )


# ---------------------------------------------------------------------------------------
# Real endpoints: a rendezvous gate instead of a stopwatch.
# ---------------------------------------------------------------------------------------


class WorkResult(BaseModel):
    probe_ran_during_call: bool
    call_seconds: float


@dataclass(slots=True)
class Gate:
    """The slow call waits here until the liveness handler has run, or ``wait_s`` passes.

    ``True`` from the wait means the liveness handler ran while the call was in flight, so
    the event loop was free.  ``False`` means nothing could run for the whole ``wait_s``.
    """

    wait_s: float = 0.5
    probe_ran: threading.Event = field(default_factory=threading.Event)  # set by /healthz
    started: threading.Event = field(default_factory=threading.Event)  # set by the work route
    started_at: float = 0.0  # perf_counter when the slow call began
    loop_probe_ran: asyncio.Event = field(default_factory=asyncio.Event)  # for the awaiting route


def sync_slow_call(gate: Gate) -> bool:
    """Stand-in for ``requests.get`` or ``Path.read_bytes`` on a slow upstream or disk."""
    gate.started_at = time.perf_counter()
    gate.started.set()
    return gate.probe_ran.wait(gate.wait_s)


def build_app(gate: Gate, upstream_port: int | None = None) -> FastAPI:
    app = FastAPI()

    @app.get("/healthz")
    async def healthz() -> dict[str, str]:  # the shallow liveness probe: no dependencies
        gate.probe_ran.set()
        gate.loop_probe_ran.set()
        return {"status": "ok"}

    @app.get("/work/blocking")
    async def work_blocking() -> WorkResult:  # the bug: a sync call inside async def
        t0 = time.perf_counter()
        saw = sync_slow_call(gate)
        return WorkResult(probe_ran_during_call=saw, call_seconds=time.perf_counter() - t0)

    @app.get("/work/def")
    def work_def() -> WorkResult:  # plain def: FastAPI runs it in the AnyIO thread pool
        t0 = time.perf_counter()
        saw = sync_slow_call(gate)
        return WorkResult(probe_ran_during_call=saw, call_seconds=time.perf_counter() - t0)

    @app.get("/work/to-thread")
    async def work_to_thread() -> WorkResult:  # async def that offloads the sync call
        t0 = time.perf_counter()
        saw = await asyncio.to_thread(sync_slow_call, gate)
        return WorkResult(probe_ran_during_call=saw, call_seconds=time.perf_counter() - t0)

    @app.get("/work/async")
    async def work_async() -> WorkResult:  # a truly asynchronous wait
        t0 = time.perf_counter()
        gate.started_at = t0
        gate.started.set()
        try:
            await asyncio.wait_for(gate.loop_probe_ran.wait(), gate.wait_s)
            saw = True
        except TimeoutError:
            saw = False
        return WorkResult(probe_ran_during_call=saw, call_seconds=time.perf_counter() - t0)

    if upstream_port is not None:

        @app.get("/proxy/sync")
        async def proxy_sync() -> dict[str, str]:  # stdlib blocking HTTP client in async def
            conn = http.client.HTTPConnection("127.0.0.1", upstream_port, timeout=5)
            try:
                gate.started_at = time.perf_counter()
                gate.started.set()
                conn.request("GET", "/slow")
                return {"upstream": conn.getresponse().read().decode()}
            finally:
                conn.close()

        @app.get("/proxy/async")
        async def proxy_async() -> dict[str, str]:  # httpx.AsyncClient: the loop stays free
            async with httpx.AsyncClient() as client:
                gate.started_at = time.perf_counter()
                gate.started.set()
                reply = await client.get(f"http://127.0.0.1:{upstream_port}/slow")
                return {"upstream": reply.text}

    return app


@dataclass(frozen=True, slots=True)
class RaceResult:
    work: httpx.Response
    probe_latency_s: float  # from the slow call starting to the probe response arriving


async def race(app: FastAPI, gate: Gate, work_path: str) -> RaceResult:
    """Start a work request, then send ``/healthz`` once the slow call has begun.

    The probe task cannot be dispatched before the work handler starts, so a ``False`` in
    the result is caused by the blocked loop, never by scheduling order.
    """
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:

        async def probe() -> float:
            await asyncio.to_thread(gate.started.wait, 5.0)
            reply = await client.get("/healthz")
            reply.raise_for_status()
            return time.perf_counter() - gate.started_at

        work, latency = await asyncio.gather(client.get(work_path), probe())
    return RaceResult(work, latency)


@contextmanager
def loopback_upstream(gate: Gate) -> Generator[int]:
    """A slow upstream on ``127.0.0.1:0``: replies once the probe ran or ``wait_s`` passed."""

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            body = b"released" if gate.probe_ran.wait(gate.wait_s) else b"timeout"
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, format: str, *args: object) -> None:
            return

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        yield int(server.server_address[1])
    finally:
        server.shutdown()
        server.server_close()
        thread.join()


# ---------------------------------------------------------------------------------------
# Health that survives a blocked loop: a heartbeat read from another thread.
# ---------------------------------------------------------------------------------------


@dataclass(frozen=True, slots=True)
class HealthThresholds:
    ready_after_s: float = 0.25  # heartbeat older than this: stop sending traffic (readiness)
    live_after_s: float = 30.0  # heartbeat older than this: the loop is wedged, restart (liveness)


@dataclass(frozen=True, slots=True)
class HealthState:
    live: bool
    ready: bool


def classify(heartbeat_age_s: float, t: HealthThresholds) -> HealthState:
    return HealthState(
        live=heartbeat_age_s < t.live_after_s, ready=heartbeat_age_s < t.ready_after_s
    )


class Heartbeat:
    """A canary task on the loop stamps ``time.monotonic()``; any thread can read the age."""

    interval: ClassVar[float] = 0.01

    def __init__(self) -> None:
        self._last = time.monotonic()
        self._lock = threading.Lock()

    def age(self) -> float:
        with self._lock:
            return time.monotonic() - self._last

    async def run(self) -> None:
        while True:
            with self._lock:
                self._last = time.monotonic()
            await asyncio.sleep(self.interval)


def report_lines() -> list[str]:
    """The fleet scenarios quoted in the note; ``python -m`` prints them."""
    base = Scenario()
    near_cliff = replace(base, offered_rps=38, external_kills=((100 * US, 0),))
    cases = [
        ("blocking", base),
        ("offload (def endpoint)", replace(base, mode=Mode.OFFLOAD)),
        ("async I/O", replace(base, mode=Mode.ASYNC)),
        ("blocking, cap 2", replace(base, limit_concurrency=2)),
        ("blocking, cap 6", replace(base, limit_concurrency=6)),
        ("blocking, timeout 30s", replace(base, probe=ProbeConfig(timeout_us=30 * US))),
        ("38rps, no pod lost", replace(near_cliff, external_kills=())),
        ("38rps, lose 1 pod", near_cliff),
        ("38rps, lose 1, offload", replace(near_cliff, mode=Mode.OFFLOAD)),
    ]
    return [describe(simulate_fleet(s), label) for label, s in cases]


async def _race_lines() -> list[str]:
    lines: list[str] = []
    for path in ("/work/blocking", "/work/def", "/work/to-thread", "/work/async"):
        gate = Gate(wait_s=0.5)
        got = await race(build_app(gate), gate, path)
        lines.append(
            f"{path:<16} probe_ran_during_call={got.work.json()['probe_ran_during_call']!s:<5} "
            f"probe_latency={got.probe_latency_s * 1000:6.1f} ms (call waits at most 500 ms)"
        )
    return lines


if __name__ == "__main__":
    print("\n".join(report_lines()))
    print("\n".join(asyncio.run(_race_lines())))
