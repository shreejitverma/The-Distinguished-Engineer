"""Multi-tenant quota gateway: leased token batches over a global GCRA store.

Each gateway node serves a tenant from a local lease (a batch of cells already charged to the
global store), refills it with one store call per batch, and falls back to a local GCRA of
`rate / expected_nodes` when the store is slow or down.
A priority-aware in-flight shedder runs before the quota check, so shed traffic spends no quota.
All times are integer microseconds, the unit of `api_labs.f16...gcra`.
"""

from __future__ import annotations

import asyncio
import enum
import hashlib
import json
from collections.abc import Callable
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Literal, Protocol

from api_labs.f16_resilience_rate_limiting_and_idempotency.gcra import (
    US_PER_SECOND,
    GcraDecision,
    GcraPolicy,
    gcra_virtual_scheduling,
)

if TYPE_CHECKING:
    from collections.abc import Mapping

    from starlette.types import ASGIApp, Message, Receive, Scope, Send

Clock = Callable[[], int]


class CellAuthority(Protocol):
    """The global store: charges `cost` cells to `key` atomically, or says how long to wait."""

    async def acquire(self, key: str, policy: GcraPolicy, cost: int = 1) -> GcraDecision: ...


@dataclass(frozen=True, slots=True)
class NodeConfig:
    """Per-node tuning: lease size and lifetime, fallback share, store timeout, and breaker."""

    lease_ttl_us: int = 500_000
    initial_batch: int = 4
    max_batch: int = 64
    expected_nodes: int = 3
    store_timeout_s: float = 0.02
    breaker_threshold: int = 2
    breaker_cooldown_us: int = 2_000_000


@dataclass(frozen=True, slots=True)
class Admission:
    """One decision; `mode` says whether the global store's budget or the local fallback paid."""

    allowed: bool
    mode: Literal["leased", "fallback"]
    limit: int
    remaining: int
    retry_after_us: int | None


@dataclass(slots=True)
class NodeStats:
    store_calls: int = 0
    lease_hits: int = 0
    fallback_admits: int = 0
    local_denials: int = 0
    expired_cells: int = 0


@dataclass(slots=True)
class _TenantState:
    tokens: int = 0
    expires_us: int = 0
    issued_us: int = 0
    granted: int = 0
    stranded: int = 0
    batch: int = 0
    blocked_until_us: int = 0
    blocked_cost: int = 0
    fallback_tat_us: int | None = None
    lock: asyncio.Lock = field(default_factory=asyncio.Lock)


class StoreBreaker:
    """Opens after `threshold` consecutive failures; after the cooldown one probe is let through."""

    def __init__(self, threshold: int, cooldown_us: int) -> None:
        self._threshold = threshold
        self._cooldown_us = cooldown_us
        self._failures = 0
        self._opened_at: int | None = None
        self._probing = False

    def allow(self, now_us: int) -> bool:
        if self._opened_at is None:
            return True
        if not self._probing and now_us - self._opened_at >= self._cooldown_us:
            self._probing = True
            return True
        return False

    def success(self) -> None:
        self._failures = 0
        self._opened_at = None
        self._probing = False

    def failure(self, now_us: int) -> None:
        self._failures += 1
        self._probing = False
        if self._failures >= self._threshold or self._opened_at is not None:
            self._opened_at = now_us

    @property
    def is_open(self) -> bool:
        return self._opened_at is not None


def fallback_policy(policy: GcraPolicy, expected_nodes: int) -> GcraPolicy:
    """The node's share of `policy`: the same cell rate over `expected_nodes` times the period."""
    return GcraPolicy(
        rate=policy.rate,
        period_us=policy.period_us * expected_nodes,
        burst=max(1, policy.burst // expected_nodes),
    )


class HybridTenantLimiter:
    """Leased batches from `authority`, one store call per batch, bounded local fallback."""

    def __init__(self, authority: CellAuthority, clock: Clock, config: NodeConfig) -> None:
        self._authority = authority
        self._clock = clock
        self._cfg = config
        self._breaker = StoreBreaker(config.breaker_threshold, config.breaker_cooldown_us)
        self._states: dict[str, _TenantState] = {}
        self.stats = NodeStats()

    @property
    def breaker_open(self) -> bool:
        return self._breaker.is_open

    def _state(self, tenant: str) -> _TenantState:
        state = self._states.get(tenant)
        if state is None:
            state = self._states[tenant] = _TenantState(batch=self._cfg.initial_batch)
        return state

    def _take(self, state: _TenantState, cost: int, now_us: int) -> bool:
        if state.tokens and now_us >= state.expires_us:
            self.stats.expired_cells += state.tokens
            state.stranded, state.tokens = state.tokens, 0
        if state.tokens >= cost:
            state.tokens -= cost
            return True
        return False

    async def admit(self, tenant: str, policy: GcraPolicy, cost: int = 1) -> Admission:
        if cost < 1:
            raise ValueError("cost must be >= 1")
        if cost > policy.burst:
            return Admission(False, "leased", policy.burst, 0, None)
        state = self._state(tenant)
        now = self._clock()
        if self._take(state, cost, now):
            self.stats.lease_hits += 1
            return Admission(True, "leased", policy.burst, state.tokens, 0)
        if now < state.blocked_until_us and cost >= state.blocked_cost:
            self.stats.local_denials += 1
            return Admission(False, "leased", policy.burst, 0, state.blocked_until_us - now)
        async with state.lock:  # single flight: one refill per tenant at a time
            now = self._clock()
            if self._take(state, cost, now):
                self.stats.lease_hits += 1
                return Admission(True, "leased", policy.burst, state.tokens, 0)
            if now < state.blocked_until_us and cost >= state.blocked_cost:
                self.stats.local_denials += 1
                return Admission(False, "leased", policy.burst, 0, state.blocked_until_us - now)
            if self._breaker.allow(now):
                settled = await self._refill(tenant, state, policy, cost)
                if settled is not None:
                    return settled
            return self._fallback(state, policy, cost, self._clock())

    async def _call(self, tenant: str, policy: GcraPolicy, cells: int) -> GcraDecision | None:
        self.stats.store_calls += 1
        try:
            async with asyncio.timeout(self._cfg.store_timeout_s):
                decision = await self._authority.acquire(f"quota:{{{tenant}}}", policy, cells)
        except TimeoutError:
            return None
        return None if decision.degraded else decision

    async def _refill(
        self, tenant: str, state: _TenantState, policy: GcraPolicy, cost: int
    ) -> Admission | None:
        self._adapt(state, self._clock())
        want = min(max(cost, state.batch), policy.burst)
        decision = await self._call(tenant, policy, want)
        if decision is not None and not decision.allowed and want > cost:
            want = max(cost, decision.remaining)  # take what is left, or learn the exact wait
            decision = await self._call(tenant, policy, want)
        now = self._clock()
        if decision is None:
            self._breaker.failure(now)
            return None
        self._breaker.success()
        if not decision.allowed:
            if decision.retry_after_us is not None:
                state.blocked_until_us = now + decision.retry_after_us
                state.blocked_cost = cost
            return Admission(False, "leased", policy.burst, 0, decision.retry_after_us)
        state.tokens += want - cost
        state.expires_us = now + self._cfg.lease_ttl_us
        state.issued_us, state.granted = now, want
        state.blocked_until_us = 0
        return Admission(True, "leased", policy.burst, state.tokens, 0)

    def _adapt(self, state: _TenantState, now_us: int) -> None:
        """Hot tenants (lease gone in under half a TTL) double the batch; idle ones halve it."""
        if state.granted == 0:
            return
        if state.tokens == 0 and now_us - state.issued_us < self._cfg.lease_ttl_us // 2:
            state.batch = min(self._cfg.max_batch, state.batch * 2)
        elif state.stranded > state.granted // 2:
            state.batch = max(1, state.batch // 2)
        # Adapt once per lease, even if the refill that follows fails.
        state.granted = state.stranded = 0

    def _fallback(
        self, state: _TenantState, policy: GcraPolicy, cost: int, now_us: int
    ) -> Admission:
        share = fallback_policy(policy, self._cfg.expected_nodes)
        decision, new_tat = gcra_virtual_scheduling(state.fallback_tat_us, now_us, share, cost)
        if new_tat is not None:
            state.fallback_tat_us = new_tat
            self.stats.fallback_admits += 1
        return Admission(
            decision.allowed, "fallback", share.burst, decision.remaining, decision.retry_after_us
        )


class Priority(enum.IntEnum):
    CRITICAL = 0
    DEFAULT = 1
    BACKGROUND = 2


DEFAULT_FRACTIONS: Mapping[Priority, float] = {
    Priority.CRITICAL: 1.0,
    Priority.DEFAULT: 0.8,
    Priority.BACKGROUND: 0.5,
}


class InFlightShedder:
    """Admits a request only while in-flight work is below its priority's share of `capacity`."""

    def __init__(
        self, capacity: int, fractions: Mapping[Priority, float] = DEFAULT_FRACTIONS
    ) -> None:
        self._limits = {p: max(1, int(capacity * f)) for p, f in fractions.items()}
        self.in_flight = 0

    def try_enter(self, priority: Priority) -> bool:
        if self.in_flight >= self._limits[priority]:
            return False
        self.in_flight += 1
        return True

    def leave(self) -> None:
        self.in_flight -= 1


@dataclass(frozen=True, slots=True)
class RequestClass:
    priority: Priority
    cost: int = 1


def _problem(status: int, title: str, extra: list[tuple[bytes, bytes]]) -> tuple[Message, Message]:
    body = json.dumps({"type": "about:blank", "title": title, "status": status}).encode()
    headers = [
        (b"content-type", b"application/problem+json"),
        (b"content-length", str(len(body)).encode()),
        *extra,
    ]
    return (
        {"type": "http.response.start", "status": status, "headers": headers},
        {"type": "http.response.body", "body": body},
    )


def _seconds(us: int) -> int:
    return max(1, -(-us // US_PER_SECOND))


def ratelimit_headers(
    policy: GcraPolicy, admission: Admission, name: str = "tenant"
) -> list[tuple[bytes, bytes]]:
    """`RateLimit-Policy` and `RateLimit` (draft-ietf-httpapi-ratelimit-headers-12 Sections 2-3)."""
    window = _seconds(policy.period_us)
    wait = window if admission.retry_after_us is None else _seconds(admission.retry_after_us)
    return [
        (b"ratelimit-policy", f'"{name}";q={policy.rate};w={window}'.encode()),
        (b"ratelimit", f'"{name}";a={admission.remaining};w={wait}'.encode()),
    ]


class QuotaGatewayMiddleware:
    """Pure ASGI: authenticate, shed by priority, charge the tenant's quota, then call the app."""

    def __init__(
        self,
        app: ASGIApp,
        *,
        limiter: HybridTenantLimiter,
        shedder: InFlightShedder,
        plans: Mapping[str, GcraPolicy],
        key_digests: Mapping[str, str],
        classify: Callable[[Scope], RequestClass],
    ) -> None:
        self.app = app
        self._limiter = limiter
        self._shedder = shedder
        self._plans = plans
        self._key_digests = key_digests
        self._classify = classify

    def _tenant(self, scope: Scope) -> str | None:
        for name, value in scope["headers"]:
            if name == b"authorization" and value.startswith(b"Bearer "):
                digest = hashlib.sha256(value[7:]).hexdigest()
                return self._key_digests.get(digest)
        return None

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        tenant = self._tenant(scope)
        if tenant is None:  # unauthenticated input must never create limiter state
            for message in _problem(401, "Unauthorized", [(b"www-authenticate", b"Bearer")]):
                await send(message)
            return
        klass = self._classify(scope)
        if not self._shedder.try_enter(klass.priority):
            for message in _problem(503, "Overloaded", [(b"retry-after", b"1")]):
                await send(message)
            return
        try:
            policy = self._plans[tenant]
            admission = await self._limiter.admit(tenant, policy, klass.cost)
            headers = ratelimit_headers(policy, admission)
            if not admission.allowed:
                if admission.retry_after_us is not None:
                    wait = str(_seconds(admission.retry_after_us)).encode()
                    headers.append((b"retry-after", wait))
                for message in _problem(429, "Too Many Requests", headers):
                    await send(message)
                return

            async def send_with_headers(message: Message) -> None:
                if message["type"] == "http.response.start":
                    message["headers"] = [*message.get("headers", []), *headers]
                await send(message)

            await self.app(scope, receive, send_with_headers)
        finally:
            self._shedder.leave()
