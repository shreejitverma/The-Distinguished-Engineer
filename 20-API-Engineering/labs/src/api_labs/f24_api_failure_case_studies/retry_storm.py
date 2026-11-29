"""Retry storms and metastable overload: a deterministic virtual-time model.

The model is the web-application-plus-database example of Bronson et al., "Metastable
Failures in Distributed Systems" (HotOS 2021), Section 2.1, reduced to its mechanism:

- Open-loop users arrive at a fixed rate.  Each user request is one *attempt*, and a client
  that has waited ``client_timeout`` for an attempt abandons it and may send another.
- ``servers`` workers share one queue in front of a database.  Every query costs
  ``service_time`` seconds, except that a query touching the stall window
  ``[stall_start, stall_end)`` cannot finish before ``stall_end``.
- The server cannot tell that a client has abandoned an attempt unless ``drop_expired`` is
  set, so by default it still spends service time on answers nobody will read.

Everything runs on a heap of timestamped events in virtual time: no sleeping, no threads,
no network.  A fixed ``seed`` makes the only random input (backoff jitter) reproducible.
"""

from __future__ import annotations

import heapq
import math
import random
from collections import deque
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Literal, Protocol

if TYPE_CHECKING:
    from collections.abc import Callable


class RetryGate(Protocol):
    """A client-side policy that decides whether a failed attempt may be retried."""

    def on_success(self) -> None: ...

    def on_failure(self) -> None: ...

    def allow_retry(self) -> bool: ...


class UnlimitedRetries:
    """No budget: every failure is retried until ``max_retries`` is used up."""

    def on_success(self) -> None:
        return None

    def on_failure(self) -> None:
        return None

    def allow_retry(self) -> bool:
        return True


class RetryTokenBucket:
    """Brooker's adaptive retries: a success deposits part of a token, a retry spends one.

    The bucket starts full, so a healthy client can retry a burst of ``capacity`` failures.
    Once it is empty a client with no successes cannot retry at all, and a client that is
    succeeding earns ``success_deposit`` retries per success.
    """

    def __init__(
        self, capacity: float = 10.0, success_deposit: float = 0.1, retry_cost: float = 1.0
    ) -> None:
        if capacity <= 0 or success_deposit < 0 or retry_cost <= 0:
            raise ValueError("invalid retry bucket parameters")
        self.capacity = capacity
        self.success_deposit = success_deposit
        self.retry_cost = retry_cost
        self.tokens = capacity

    def on_success(self) -> None:
        self.tokens = min(self.capacity, self.tokens + self.success_deposit)

    def on_failure(self) -> None:
        return None

    def allow_retry(self) -> bool:
        if self.tokens < self.retry_cost:
            return False
        self.tokens -= self.retry_cost
        return True


class GrpcRetryThrottle:
    """The ``retryThrottling`` rule of gRPC proposal A6 (per server name).

    ``token_count`` starts at ``max_tokens``; a failed RPC subtracts 1 (never below 0), a
    successful RPC adds ``token_ratio`` (never above ``max_tokens``), and retries are
    refused while ``token_count <= max_tokens / 2``.
    """

    def __init__(self, max_tokens: int = 10, token_ratio: float = 0.1) -> None:
        if not 0 < max_tokens <= 1000 or token_ratio <= 0:
            raise ValueError("A6 requires 0 < maxTokens <= 1000 and tokenRatio > 0")
        self.max_tokens = max_tokens
        self.token_ratio = token_ratio
        self.token_count = float(max_tokens)

    def on_success(self) -> None:
        self.token_count = min(float(self.max_tokens), self.token_count + self.token_ratio)

    def on_failure(self) -> None:
        self.token_count = max(0.0, self.token_count - 1.0)

    def allow_retry(self) -> bool:
        return self.token_count > self.max_tokens / 2.0


QueueOrder = Literal["fifo", "lifo", "adaptive_lifo"]


@dataclass(frozen=True, slots=True)
class ClientPolicy:
    """What a client does when an attempt times out or is rejected."""

    name: str
    max_retries: int = 0
    backoff_base: float = 0.0
    backoff_cap: float = 8.0
    gate_factory: Callable[[], RetryGate] = UnlimitedRetries


@dataclass(frozen=True, slots=True)
class ServerPolicy:
    """How the server queues, orders, and sheds attempts."""

    name: str
    order: QueueOrder = "fifo"
    lifo_after: float = 0.050
    drop_expired: bool = False
    max_queue: int | None = None


@dataclass(frozen=True, slots=True)
class Workload:
    """Open-loop users, a worker pool, and one database stall.

    Capacity is ``servers / service_time`` attempts per second.  The defaults give
    1000 per second against 600 offered, which is 60 percent utilisation before retries.
    """

    rate: float = 600.0
    duration: float = 60.0
    clients: int = 20
    servers: int = 20
    service_time: float = 0.020
    stall_start: float = 10.0
    stall_end: float = 12.0
    client_timeout: float = 1.0

    @property
    def capacity(self) -> float:
        return self.servers / self.service_time

    def finish_time(self, start: float) -> float:
        """When a query started at ``start`` completes, given the stall window."""
        finish = start + self.service_time
        stalled = self.stall_start < self.stall_end
        if stalled and finish > self.stall_start and start < self.stall_end:
            return self.stall_end + self.service_time
        return finish


@dataclass(slots=True, eq=False)
class _User:
    arrival: float
    client: int
    sent: int = 0
    ok: bool = False
    finished: float | None = None


@dataclass(slots=True, eq=False)
class _Attempt:
    user: _User
    sent_at: float
    deadline: float
    answered: bool = False
    abandoned: bool = False


@dataclass(slots=True, eq=False)
class _Work:
    attempt: _Attempt
    started: float


@dataclass(frozen=True, slots=True)
class UserRecord:
    arrival: float
    ok: bool
    finished: float
    attempts: int


@dataclass(frozen=True, slots=True)
class Counters:
    """Attempt accounting; every attempt ends in exactly one of the first five fields."""

    served_ok: int = 0
    served_wasted: int = 0
    dropped_expired: int = 0
    rejected: int = 0
    unserved_at_end: int = 0
    wasted_seconds: float = 0.0
    useful_seconds: float = 0.0
    max_queue_depth: int = 0


@dataclass(frozen=True, slots=True)
class SimResult:
    name: str
    workload: Workload
    users: tuple[UserRecord, ...]
    counters: Counters
    attempts_sent: int = field(default=0)

    def _window(self, since: float, until: float) -> list[UserRecord]:
        return [u for u in self.users if since <= u.arrival < until]

    def success_ratio(self, since: float = 0.0, until: float = math.inf) -> float:
        """Share of users arriving in the window whose request eventually succeeded."""
        chosen = self._window(since, until)
        return sum(1 for u in chosen if u.ok) / len(chosen) if chosen else math.nan

    def amplification(self, since: float = 0.0, until: float = math.inf) -> float:
        """Mean attempts sent per user arriving in the window (1.0 means no retries)."""
        chosen = self._window(since, until)
        return sum(u.attempts for u in chosen) / len(chosen) if chosen else math.nan

    def series(self, step: float = 1.0) -> list[float]:
        """Success ratio per ``step``-second bucket of user arrival time."""
        buckets = math.ceil(self.workload.duration / step)
        return [self.success_ratio(i * step, (i + 1) * step) for i in range(buckets)]

    def recovery_time(
        self, since: float, floor: float = 0.9, step: float = 1.0, min_run: int = 5
    ) -> float | None:
        """Start of the first run of at least ``min_run`` buckets from ``since`` that all hold.

        Users stop arriving at ``duration``, so the last buckets always drain; requiring a
        run of ``min_run`` buckets stops that tail from being mistaken for recovery.
        """
        values = self.series(step)
        run_start: int | None = None
        for i in range(math.ceil(since / step), len(values)):
            if values[i] < floor:
                run_start = None
                continue
            run_start = i if run_start is None else run_start
            if i - run_start + 1 >= min_run:
                return run_start * step
        return None


_ARRIVE, _SEND, _DONE, _TIMEOUT = 0, 1, 2, 3


def simulate(
    workload: Workload, client: ClientPolicy, server: ServerPolicy, seed: int = 1
) -> SimResult:
    """Run one scenario to completion in virtual time and return per-user outcomes."""
    rng = random.Random(seed)  # noqa: S311 - seeded simulation, not security
    gates = [client.gate_factory() for _ in range(workload.clients)]
    events: list[tuple[float, int, int, object]] = []
    seq = 0

    def push(when: float, kind: int, payload: object) -> None:
        nonlocal seq
        heapq.heappush(events, (when, seq, kind, payload))
        seq += 1

    users: list[_User] = []
    for i in range(int(workload.rate * workload.duration)):
        user = _User(arrival=i / workload.rate, client=i % workload.clients)
        users.append(user)
        push(user.arrival, _ARRIVE, user)

    queue: deque[_Attempt] = deque()
    free = workload.servers
    counts = {"ok": 0, "wasted": 0, "expired": 0, "rejected": 0}
    wasted_s = useful_s = 0.0
    max_depth = 0
    attempts_sent = 0

    def settle(user: _User, now: float, ok: bool) -> None:
        user.ok = ok
        user.finished = now

    def fail(attempt: _Attempt, now: float) -> None:
        user = attempt.user
        gate = gates[user.client]
        gate.on_failure()
        if user.sent <= client.max_retries and gate.allow_retry():
            delay = 0.0
            if client.backoff_base > 0:
                ceiling = min(client.backoff_cap, client.backoff_base * 2 ** (user.sent - 1))
                delay = rng.uniform(0.0, ceiling)
            push(now + delay, _SEND, user)
        else:
            settle(user, now, ok=False)

    def pick(now: float) -> _Attempt:
        lifo = server.order == "lifo" or (
            server.order == "adaptive_lifo" and queue[0].sent_at < now - server.lifo_after
        )
        return queue.pop() if lifo else queue.popleft()

    def start_work(now: float) -> None:
        nonlocal free
        while free > 0 and queue:
            attempt = pick(now)
            if server.drop_expired and now >= attempt.deadline:
                counts["expired"] += 1
                continue
            free -= 1
            push(workload.finish_time(now), _DONE, _Work(attempt, now))

    while events:
        now, _, kind, payload = heapq.heappop(events)
        if kind in (_ARRIVE, _SEND):
            assert isinstance(payload, _User)  # noqa: S101 - narrows the event payload
            user = payload
            user.sent += 1
            attempts_sent += 1
            attempt = _Attempt(user, now, now + workload.client_timeout)
            push(attempt.deadline, _TIMEOUT, attempt)
            if server.max_queue is not None and len(queue) >= server.max_queue:
                counts["rejected"] += 1
                attempt.abandoned = True
                fail(attempt, now)
            else:
                queue.append(attempt)
                max_depth = max(max_depth, len(queue))
        elif kind == _DONE:
            assert isinstance(payload, _Work)  # noqa: S101
            attempt = payload.attempt
            free += 1
            cost = now - payload.started
            if attempt.abandoned:
                counts["wasted"] += 1
                wasted_s += cost
            else:
                counts["ok"] += 1
                useful_s += cost
                attempt.answered = True
                gates[attempt.user.client].on_success()
                settle(attempt.user, now, ok=True)
        else:
            assert isinstance(payload, _Attempt)  # noqa: S101
            if not payload.answered and not payload.abandoned:
                payload.abandoned = True
                fail(payload, now)
        start_work(now)

    records = tuple(
        UserRecord(u.arrival, u.ok, u.finished if u.finished is not None else math.inf, u.sent)
        for u in users
    )
    counters = Counters(
        served_ok=counts["ok"],
        served_wasted=counts["wasted"],
        dropped_expired=counts["expired"],
        rejected=counts["rejected"],
        unserved_at_end=len(queue),
        wasted_seconds=wasted_s,
        useful_seconds=useful_s,
        max_queue_depth=max_depth,
    )
    return SimResult(f"{client.name} / {server.name}", workload, records, counters, attempts_sent)


NO_RETRY = ClientPolicy("no_retry")
NAIVE_RETRY = ClientPolicy("retry_x2", max_retries=2)
BACKOFF_RETRY = ClientPolicy("retry_x2_jitter", max_retries=2, backoff_base=0.5, backoff_cap=4.0)
BUCKET_RETRY = ClientPolicy("retry_x2_bucket", max_retries=2, gate_factory=RetryTokenBucket)
GRPC_RETRY = ClientPolicy("retry_x2_grpc", max_retries=2, gate_factory=GrpcRetryThrottle)

FIFO = ServerPolicy("fifo")
FIFO_TTL = ServerPolicy("fifo_ttl", drop_expired=True)
LIFO_TTL = ServerPolicy("lifo_ttl", order="adaptive_lifo", drop_expired=True)
BOUNDED = ServerPolicy("bounded_q", max_queue=200)

SCENARIOS: tuple[tuple[ClientPolicy, ServerPolicy], ...] = (
    (NO_RETRY, FIFO),
    (NAIVE_RETRY, FIFO),
    (BACKOFF_RETRY, FIFO),
    (BUCKET_RETRY, FIFO),
    (GRPC_RETRY, FIFO),
    (NAIVE_RETRY, FIFO_TTL),
    (NAIVE_RETRY, LIFO_TTL),
    (NAIVE_RETRY, BOUNDED),
    (BUCKET_RETRY, LIFO_TTL),
)


def report(workload: Workload | None = None) -> str:
    """Render the scenario comparison table shown in the note."""
    wl = workload or Workload()
    after = wl.stall_end + 8.0
    head = (
        f"{'scenario':<34} {'ok%':>6} {'ok%@after':>9} {'amp@after':>9} "
        f"{'wasted_s':>8} {'maxq':>6} {'recovers_at':>11}"
    )
    rows = [head]
    for client, server in SCENARIOS:
        r = simulate(wl, client, server)
        rec = r.recovery_time(wl.stall_end)
        rows.append(
            f"{r.name:<34} {100 * r.success_ratio():6.1f} "
            f"{100 * r.success_ratio(after):9.1f} {r.amplification(after):9.2f} "
            f"{r.counters.wasted_seconds:8.1f} {r.counters.max_queue_depth:6d} "
            f"{'never' if rec is None else f'{rec:.0f}s':>11}"
        )
    return "\n".join(rows)


if __name__ == "__main__":
    print(report())
