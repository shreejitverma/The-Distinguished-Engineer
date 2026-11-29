"""Deterministic model of timeout and retry interaction across gateway, mesh, and app hops.

Virtual time only: no sleeps, no sockets, no randomness (backoff is fixed, not jittered).
"""

from __future__ import annotations

import math
import re
from collections import Counter
from collections.abc import Awaitable, Callable, MutableMapping, Sequence
from dataclasses import dataclass, field
from datetime import UTC, datetime
from decimal import Decimal
from email.utils import parsedate_to_datetime
from typing import Any

import anyio

IDEMPOTENT_METHODS = frozenset({"GET", "HEAD", "OPTIONS", "TRACE", "PUT", "DELETE"})


@dataclass(frozen=True)
class Layer:
    """One hop that calls the next hop and may retry.

    `attempts` counts every try including the first, unlike Envoy `num_retries` and
    Istio `attempts`, which count retries only.
    """

    name: str
    attempts: int = 1
    timeout_s: float | None = None
    per_try_timeout_s: float | None = None
    backoff_s: float = 0.0
    retry_on_5xx: bool = True
    retry_on_timeout: bool = True
    deadline_aware: bool = False
    cancel_on_abandon: bool = False
    min_useful_s: float = 0.0


@dataclass(frozen=True)
class Reply:
    latency_s: float
    status: int


@dataclass(frozen=True)
class Dependency:
    """Leaf service; reply `n` is `replies[min(n, len(replies) - 1)]`."""

    replies: tuple[Reply, ...]
    cancel_on_abandon: bool = False

    def reply_for(self, n: int) -> Reply:
        return self.replies[min(n, len(self.replies) - 1)]


@dataclass(frozen=True)
class Attempt:
    caller: str
    start_s: float
    busy_s: float
    status: int


@dataclass(frozen=True)
class Outcome:
    finish_s: float
    status: int
    used: tuple[Attempt, ...] = ()


@dataclass(frozen=True)
class Report:
    client_status: int | None
    latency_s: float
    attempts: tuple[Attempt, ...]
    useful: tuple[Attempt, ...]
    calls: dict[str, int]

    @property
    def total_busy_s(self) -> float:
        return sum(a.busy_s for a in self.attempts)

    @property
    def wasted_busy_s(self) -> float:
        return self.total_busy_s - sum(a.busy_s for a in self.useful)


class Chain:
    """Client -> layers[0] -> ... -> layers[-1] -> dependency, in virtual time."""

    def __init__(self, layers: Sequence[Layer], dependency: Dependency) -> None:
        self.layers = tuple(layers)
        self.dependency = dependency
        self._attempts: list[Attempt] = []
        self._calls: Counter[str] = Counter()

    def run(self, client_timeout_s: float | None = None) -> Report:
        self._attempts = []
        self._calls = Counter()
        out = self._call(0, 0.0, client_timeout_s, None)
        gave_up = client_timeout_s is not None and out.finish_s > client_timeout_s
        status = None if gave_up else out.status
        latency = client_timeout_s if gave_up and client_timeout_s is not None else out.finish_s
        ok = status is not None and status < 500
        return Report(status, latency, tuple(self._attempts), out.used if ok else (), self._calls)

    def _call(
        self, idx: int, start: float, abandon_at: float | None, inbound: float | None
    ) -> Outcome:
        if idx == len(self.layers):
            return self._leaf(start, abandon_at)
        layer = self.layers[idx]
        self._calls[layer.name] += 1
        deadline = start + layer.timeout_s if layer.timeout_s is not None else math.inf
        if layer.deadline_aware and inbound is not None:
            deadline = min(deadline, inbound)
        stop = deadline
        if layer.cancel_on_abandon and abandon_at is not None:
            stop = min(stop, abandon_at)
        t = start
        for k in range(layer.attempts):
            if t >= stop:
                return Outcome(stop, 504)
            if layer.deadline_aware and stop - t < layer.min_useful_s:
                return Outcome(t, 504)
            per_try = layer.per_try_timeout_s
            try_stop = min(t + per_try, stop) if per_try is not None else stop
            child = self._call(idx + 1, t, try_stop, deadline)
            last = k == layer.attempts - 1
            if child.finish_s <= try_stop:
                if child.status < 500 or last or not layer.retry_on_5xx:
                    return child
                t = child.finish_s + layer.backoff_s
            else:
                if last or not layer.retry_on_timeout:
                    return Outcome(try_stop, 504)
                t = try_stop + layer.backoff_s
        return Outcome(t, 504)

    def _leaf(self, start: float, abandon_at: float | None) -> Outcome:
        reply = self.dependency.reply_for(len(self._attempts))
        end = start + reply.latency_s
        busy = reply.latency_s
        if self.dependency.cancel_on_abandon and abandon_at is not None and abandon_at < end:
            busy = abandon_at - start
        attempt = Attempt(self.layers[-1].name, start, busy, reply.status)
        self._attempts.append(attempt)
        return Outcome(end, reply.status, (attempt,))


def worst_case_attempts(layers: Sequence[Layer]) -> int:
    """Attempts a single client request can cause at the leaf: the product over layers."""
    return math.prod(layer.attempts for layer in layers)


def _worst_case_duration_s(layer: Layer, child_s: float) -> float:
    span = min(layer.per_try_timeout_s, child_s) if layer.per_try_timeout_s else child_s
    total = layer.attempts * span + (layer.attempts - 1) * layer.backoff_s
    return min(total, layer.timeout_s) if layer.timeout_s is not None else total


@dataclass(frozen=True)
class Finding:
    kind: str
    layer: str
    detail: str


def audit_hierarchy(
    layers: Sequence[Layer], leaf_latency_s: float, max_amplification: int = 4
) -> list[Finding]:
    """Flag inner hops that can outlive their caller's wait, and multiplicative retries."""
    findings: list[Finding] = []
    inner_s = [leaf_latency_s]
    for layer in reversed(layers):
        inner_s.append(_worst_case_duration_s(layer, inner_s[-1]))
    inner_s.reverse()
    for i, layer in enumerate(layers):
        child_worst = inner_s[i + 1]
        wait = layer.timeout_s
        if layer.per_try_timeout_s is not None:
            wait = layer.per_try_timeout_s if wait is None else min(wait, layer.per_try_timeout_s)
        if i + 1 == len(layers):
            continue
        child = layers[i + 1]
        protected = child.deadline_aware or child.cancel_on_abandon
        if wait is not None and child_worst > wait and not protected:
            detail = f"{layer.name} waits {wait}s but the next hop can run {child_worst}s"
            findings.append(Finding("inner-outlives-outer", layer.name, detail))
    amplification = worst_case_attempts(layers)
    if amplification > max_amplification:
        detail = f"one request can cause {amplification} leaf attempts"
        findings.append(Finding("retry-amplification", layers[0].name, detail))
    return findings


@dataclass
class RetryThrottle:
    """gRPC A6 `retryThrottling`, in milli-tokens so fractional `tokenRatio` has no float drift."""

    max_tokens: int
    token_ratio: float
    _milli: int = field(init=False)
    _ratio_milli: int = field(init=False)

    def __post_init__(self) -> None:
        self._milli = self.max_tokens * 1000
        self._ratio_milli = int(Decimal(str(self.token_ratio)) * 1000)

    def record_success(self) -> None:
        self._milli = min(self.max_tokens * 1000, self._milli + self._ratio_milli)

    def record_failure(self) -> None:
        self._milli = max(0, self._milli - 1000)

    def allow_retry(self) -> bool:
        return self._milli > self.max_tokens * 1000 // 2


def envoy_retry_limit(
    active_requests: int, budget_percent: float = 20.0, min_retry_concurrency: int = 3
) -> int:
    """Concurrent retries Envoy allows (RetryBudgetImpl::max); counts active plus pending."""
    return max(int(budget_percent / 100.0 * active_requests), min_retry_concurrency)


def retry_permitted(method: str, headers: dict[str, str], reached_upstream: bool) -> bool:
    """Retry rule of thumb: safe if never sent, or idempotent by method, or by key.

    RFC 9110 Section 9.2.2 says a proxy MUST NOT automatically retry non-idempotent requests;
    the never-sent case is outside that rule because no side effect can exist, and the
    `Idempotency-Key` escape is an application contract, not part of RFC 9110.
    """
    if not reached_upstream or method.upper() in IDEMPOTENT_METHODS:
        return True
    return any(k.lower() == "idempotency-key" for k in headers)


_GRPC_UNITS = {"H": 3600.0, "M": 60.0, "S": 1.0, "m": 1e-3, "u": 1e-6, "n": 1e-9}
_GRPC_TIMEOUT = re.compile(r"(\d{1,8})([HMSmun])")


def parse_grpc_timeout(value: str) -> float:
    """`grpc-timeout` (PROTOCOL-HTTP2): at most 8 ASCII digits, then one unit letter."""
    m = _GRPC_TIMEOUT.fullmatch(value)
    if m is None:
        raise ValueError(f"invalid grpc-timeout: {value!r}")
    return int(m.group(1)) * _GRPC_UNITS[m.group(2)]


def parse_retry_after(value: str, now: datetime) -> float:
    """RFC 9110 Section 10.2.3: `delay-seconds` or `HTTP-date`; returns seconds to wait."""
    if value.isascii() and value.isdigit():
        return float(int(value))
    when = parsedate_to_datetime(value)
    return max(0.0, (when - now.astimezone(UTC)).total_seconds())


def inbound_budget_s(headers: dict[str, str]) -> float | None:
    """Remaining budget from `x-envoy-expected-rq-timeout-ms` or `grpc-timeout`, in seconds."""
    lowered = {k.lower(): v for k, v in headers.items()}
    if "x-envoy-expected-rq-timeout-ms" in lowered:
        return int(lowered["x-envoy-expected-rq-timeout-ms"]) / 1000.0
    if "grpc-timeout" in lowered:
        return parse_grpc_timeout(lowered["grpc-timeout"])
    return None


Scope = MutableMapping[str, Any]
Receive = Callable[[], Awaitable[MutableMapping[str, Any]]]
Send = Callable[[MutableMapping[str, Any]], Awaitable[None]]
App = Callable[[Scope, Receive, Send], Awaitable[None]]


class DeadlineMiddleware:
    """ASGI middleware: shed a doomed request, and cancel the handler when the budget ends."""

    def __init__(self, app: App, min_useful_s: float = 0.05, reserve_s: float = 0.0) -> None:
        self.app = app
        self.min_useful_s = min_useful_s
        self.reserve_s = reserve_s

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        headers = {k.decode("latin-1"): v.decode("latin-1") for k, v in scope["headers"]}
        budget = inbound_budget_s(headers)
        if budget is not None:
            budget -= self.reserve_s
        if budget is not None and budget < self.min_useful_s:
            await self._respond(send, 504, b"budget exhausted")
            return
        started = False

        async def tracking_send(message: MutableMapping[str, Any]) -> None:
            nonlocal started
            started = started or message["type"] == "http.response.start"
            await send(message)

        with anyio.move_on_after(budget) as cancel_scope:
            await self.app(scope, receive, tracking_send)
        if cancel_scope.cancelled_caught and not started:
            await self._respond(send, 504, b"deadline exceeded")

    @staticmethod
    async def _respond(send: Send, status: int, body: bytes) -> None:
        start: dict[str, Any] = {"type": "http.response.start", "status": status, "headers": []}
        await send(start)
        await send({"type": "http.response.body", "body": body})
