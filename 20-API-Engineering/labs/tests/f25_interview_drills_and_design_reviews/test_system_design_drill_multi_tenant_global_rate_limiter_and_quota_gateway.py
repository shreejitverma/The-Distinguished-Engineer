"""Quota gateway lab: leases over a real Lua GCRA store, outage fallback, breaker, and shedding."""

from __future__ import annotations

import asyncio
import hashlib
from typing import TYPE_CHECKING

import fakeredis
import httpx
import pytest
from starlette.applications import Starlette
from starlette.responses import JSONResponse
from starlette.routing import Route

from api_labs.f16_resilience_rate_limiting_and_idempotency.gcra import (
    US_PER_SECOND,
    GcraDecision,
    GcraPolicy,
    RedisGcraLimiter,
)
from api_labs.f25_interview_drills_and_design_reviews.multi_tenant_quota_gateway import (
    Admission,
    HybridTenantLimiter,
    InFlightShedder,
    NodeConfig,
    Priority,
    QuotaGatewayMiddleware,
    RequestClass,
    fallback_policy,
)

if TYPE_CHECKING:
    from starlette.types import Scope

# 10 cells/s, burst 30: T = 100 ms, so the global bucket holds 30 cells and refills 10 per second.
GLOBAL = GcraPolicy(rate=10, period_us=US_PER_SECOND, burst=30)
FIXED_8 = NodeConfig(initial_batch=8, max_batch=8)


class ManualClock:
    def __init__(self) -> None:
        self.now_us = 1_763_164_800_000_000

    def __call__(self) -> int:
        return self.now_us

    def advance(self, us: int) -> None:
        self.now_us += us


class RecordingAuthority:
    """Wraps the real Lua limiter; `rtt` yields once per call so concurrent callers interleave."""

    def __init__(self, inner: RedisGcraLimiter, *, rtt: bool = False) -> None:
        self._inner = inner
        self._rtt = rtt
        self.calls: list[tuple[str, int]] = []

    async def acquire(self, key: str, policy: GcraPolicy, cost: int = 1) -> GcraDecision:
        self.calls.append((key, cost))
        if self._rtt:
            await asyncio.sleep(0)
        return await self._inner.acquire(key, policy, cost)


class HangingAuthority:
    async def acquire(self, key: str, policy: GcraPolicy, cost: int = 1) -> GcraDecision:
        await asyncio.sleep(5)
        return GcraDecision(True, policy.burst, policy.burst, 0, 0)


class Rig:
    """One shared store and clock; `node()` makes a gateway node with its own recording client."""

    def __init__(self) -> None:
        self.server = fakeredis.FakeServer()
        self.clock = ManualClock()
        self._store = RedisGcraLimiter(
            fakeredis.FakeAsyncRedis(server=self.server), clock=self.clock
        )

    def node(
        self, config: NodeConfig = FIXED_8, *, rtt: bool = False
    ) -> tuple[HybridTenantLimiter, RecordingAuthority]:
        authority = RecordingAuthority(self._store, rtt=rtt)
        return HybridTenantLimiter(authority, self.clock, config), authority


async def drain(
    nodes: list[HybridTenantLimiter], tenant: str, policy: GcraPolicy, requests: int
) -> list[Admission]:
    return [await nodes[i % len(nodes)].admit(tenant, policy) for i in range(requests)]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_three_nodes_spend_exactly_the_global_burst() -> None:
    rig = Rig()
    nodes = [rig.node()[0] for _ in range(3)]
    results = await drain(nodes, "acme", GLOBAL, 300)
    assert sum(r.allowed for r in results) == GLOBAL.burst == 30


@pytest.mark.unit
@pytest.mark.asyncio
async def test_global_refill_rate_is_shared_by_all_nodes() -> None:
    rig = Rig()
    nodes = [rig.node()[0] for _ in range(3)]
    await drain(nodes, "acme", GLOBAL, 300)
    rig.clock.advance(US_PER_SECOND)
    second = await drain(nodes, "acme", GLOBAL, 300)
    assert sum(r.allowed for r in second) == GLOBAL.rate == 10


@pytest.mark.unit
@pytest.mark.asyncio
async def test_lease_batching_replaces_per_request_store_calls() -> None:
    rig = Rig()
    node, authority = rig.node()
    policy = GcraPolicy(rate=1000, period_us=US_PER_SECOND, burst=64)
    results = await drain([node], "acme", policy, 64)
    assert all(r.allowed for r in results)
    assert [cost for _, cost in authority.calls] == [8] * 8


@pytest.mark.unit
@pytest.mark.asyncio
async def test_hot_tenant_batch_doubles_up_to_the_cap() -> None:
    rig = Rig()
    node, authority = rig.node(NodeConfig(initial_batch=2, max_batch=16))
    policy = GcraPolicy(rate=1000, period_us=US_PER_SECOND, burst=64)
    await drain([node], "acme", policy, 62)
    assert [cost for _, cost in authority.calls] == [2, 4, 8, 16, 16, 16]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_idle_tenant_batch_halves_after_a_mostly_unused_lease() -> None:
    rig = Rig()
    node, authority = rig.node(NodeConfig(initial_batch=16, max_batch=16))
    policy = GcraPolicy(rate=1000, period_us=US_PER_SECOND, burst=64)
    await node.admit("acme", policy)
    rig.clock.advance(NodeConfig().lease_ttl_us + 1)
    await node.admit("acme", policy)
    assert [cost for _, cost in authority.calls] == [16, 8]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unused_lease_cells_expire_and_force_a_new_store_call() -> None:
    rig = Rig()
    node, authority = rig.node()
    await node.admit("acme", GLOBAL)
    assert len(authority.calls) == 1
    rig.clock.advance(NodeConfig().lease_ttl_us + 1)
    await node.admit("acme", GLOBAL)
    assert len(authority.calls) == 2
    assert node.stats.expired_cells == 7


@pytest.mark.unit
@pytest.mark.asyncio
async def test_concurrent_misses_share_one_refill() -> None:
    rig = Rig()
    node, authority = rig.node(rtt=True)
    results = await asyncio.gather(*(node.admit("acme", GLOBAL) for _ in range(20)))
    assert all(r.allowed for r in results)
    assert len(authority.calls) == 3


@pytest.mark.unit
@pytest.mark.asyncio
async def test_tenants_have_separate_global_keys_and_budgets() -> None:
    rig = Rig()
    node, authority = rig.node()
    small = GcraPolicy(rate=1, period_us=US_PER_SECOND, burst=5)
    noisy = await drain([node], "noisy", small, 20)
    quiet = await drain([node], "quiet", small, 5)
    assert sum(r.allowed for r in noisy) == 5
    assert all(r.allowed for r in quiet)
    assert {key for key, _ in authority.calls} == {"quota:{noisy}", "quota:{quiet}"}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_denied_tenant_is_rejected_locally_until_retry_after() -> None:
    rig = Rig()
    node, authority = rig.node(NodeConfig(initial_batch=5, max_batch=5))
    small = GcraPolicy(rate=1, period_us=US_PER_SECOND, burst=5)
    await drain([node], "acme", small, 5)
    first = await node.admit("acme", small)
    calls_after_first_denial = len(authority.calls)
    assert not first.allowed
    assert first.retry_after_us == US_PER_SECOND
    again = await drain([node], "acme", small, 100)
    assert not any(r.allowed for r in again)
    assert len(authority.calls) == calls_after_first_denial
    assert node.stats.local_denials == 100
    rig.clock.advance(US_PER_SECOND)
    assert (await node.admit("acme", small)).allowed
    assert len(authority.calls) > calls_after_first_denial


@pytest.mark.unit
@pytest.mark.asyncio
async def test_cost_above_burst_is_never_retryable_and_never_reaches_the_store() -> None:
    rig = Rig()
    node, authority = rig.node()
    result = await node.admit("acme", GLOBAL, cost=GLOBAL.burst + 1)
    assert not result.allowed
    assert result.retry_after_us is None
    assert authority.calls == []


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_costly_request_charges_its_whole_cost_to_the_store() -> None:
    rig = Rig()
    node, authority = rig.node(NodeConfig(initial_batch=2, max_batch=2))
    result = await node.admit("acme", GLOBAL, cost=5)
    assert result.allowed
    assert [cost for _, cost in authority.calls] == [5]


@pytest.mark.unit
def test_fallback_policy_is_one_nth_of_the_rate_and_burst() -> None:
    share = fallback_policy(GLOBAL, 3)
    assert share.burst == 10
    assert share.emission_interval_us == 3 * GLOBAL.emission_interval_us


@pytest.mark.unit
@pytest.mark.asyncio
async def test_store_outage_admits_only_the_local_share() -> None:
    rig = Rig()
    node, _ = rig.node()
    rig.server.connected = False
    first = await drain([node], "acme", GLOBAL, 100)
    assert sum(r.allowed for r in first) == 10
    assert {r.mode for r in first} == {"fallback"}
    rig.clock.advance(3 * US_PER_SECOND)
    second = await drain([node], "acme", GLOBAL, 100)
    assert sum(r.allowed for r in second) == 10


@pytest.mark.unit
@pytest.mark.asyncio
async def test_fallback_shares_of_all_nodes_sum_to_the_global_burst() -> None:
    rig = Rig()
    nodes = [rig.node()[0] for _ in range(3)]
    rig.server.connected = False
    results = await drain(nodes, "acme", GLOBAL, 300)
    assert sum(r.allowed for r in results) == GLOBAL.burst


@pytest.mark.unit
@pytest.mark.asyncio
async def test_paid_lease_cells_are_still_served_during_an_outage() -> None:
    rig = Rig()
    node, authority = rig.node()
    await node.admit("acme", GLOBAL)
    rig.server.connected = False
    modes = [(await node.admit("acme", GLOBAL)).mode for _ in range(8)]
    assert modes == ["leased"] * 7 + ["fallback"]
    assert len(authority.calls) == 2


@pytest.mark.unit
@pytest.mark.asyncio
async def test_breaker_stops_store_calls_during_an_outage_then_probes_and_recovers() -> None:
    rig = Rig()
    node, authority = rig.node()
    rig.server.connected = False
    await drain([node], "acme", GLOBAL, 20)
    assert len(authority.calls) == 2
    assert node.breaker_open
    rig.clock.advance(NodeConfig().breaker_cooldown_us)
    await drain([node], "acme", GLOBAL, 10)
    assert len(authority.calls) == 3
    rig.server.connected = True
    rig.clock.advance(NodeConfig().breaker_cooldown_us)
    recovered = await node.admit("acme", GLOBAL)
    assert recovered.mode == "leased"
    assert recovered.allowed
    assert not node.breaker_open


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_slow_store_times_out_into_the_fallback() -> None:
    node = HybridTenantLimiter(
        HangingAuthority(), ManualClock(), NodeConfig(store_timeout_s=0.01, breaker_threshold=1)
    )
    result = await asyncio.wait_for(node.admit("acme", GLOBAL), timeout=2)
    assert result.allowed
    assert result.mode == "fallback"
    assert node.breaker_open


@pytest.mark.unit
def test_shedder_rejects_lower_priorities_first() -> None:
    shedder = InFlightShedder(10)
    assert all(shedder.try_enter(Priority.BACKGROUND) for _ in range(5))
    assert not shedder.try_enter(Priority.BACKGROUND)
    assert all(shedder.try_enter(Priority.DEFAULT) for _ in range(3))
    assert not shedder.try_enter(Priority.DEFAULT)
    assert all(shedder.try_enter(Priority.CRITICAL) for _ in range(2))
    assert not shedder.try_enter(Priority.CRITICAL)
    assert shedder.in_flight == 10


# --- gateway -------------------------------------------------------------------------------


def _digest(key: str) -> str:
    return hashlib.sha256(key.encode()).hexdigest()


KEYS = {_digest("key-acme-EXAMPLE"): "acme", _digest("key-globex-EXAMPLE"): "globex"}
PLANS = {"acme": GLOBAL, "globex": GcraPolicy(rate=1, period_us=US_PER_SECOND, burst=3)}


async def _boom(_request: object) -> JSONResponse:
    raise RuntimeError("handler failed")


async def _ok(_request: object) -> JSONResponse:
    return JSONResponse({"ok": True})


def _classify(scope: Scope) -> RequestClass:
    path = scope["path"]
    return RequestClass(Priority.BACKGROUND if str(path).startswith("/batch") else Priority.DEFAULT)


class Gateway:
    def __init__(self, rig: Rig, shedder: InFlightShedder | None = None) -> None:
        self.rig = rig
        self.node, self.authority = rig.node()
        self.shedder = shedder or InFlightShedder(100)
        inner = Starlette(routes=[Route("/work", _ok), Route("/batch", _ok), Route("/boom", _boom)])
        self.app = QuotaGatewayMiddleware(
            inner,
            limiter=self.node,
            shedder=self.shedder,
            plans=PLANS,
            key_digests=KEYS,
            classify=_classify,
        )

    async def get(self, path: str, key: str = "key-acme-EXAMPLE") -> httpx.Response:
        transport = httpx.ASGITransport(app=self.app)
        async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
            return await client.get(path, headers={"Authorization": f"Bearer {key}"})


@pytest.mark.unit
@pytest.mark.asyncio
async def test_gateway_advertises_the_policy_and_remaining_quota() -> None:
    response = await Gateway(Rig()).get("/work")
    assert response.status_code == 200
    assert response.headers["ratelimit-policy"] == '"tenant";q=10;w=1'
    assert response.headers["ratelimit"] == '"tenant";a=7;w=1'


@pytest.mark.unit
@pytest.mark.asyncio
async def test_gateway_429_rounds_retry_after_up_and_carries_a_problem_body() -> None:
    gateway = Gateway(Rig())
    allowed = [await gateway.get("/work", "key-globex-EXAMPLE") for _ in range(3)]
    gateway.rig.clock.advance(400_000)  # 0.4 s of a 1 s emission interval has passed
    limited = [await gateway.get("/work", "key-globex-EXAMPLE") for _ in range(2)]
    assert [r.status_code for r in allowed + limited] == [200, 200, 200, 429, 429]
    for response in limited:
        assert response.headers["retry-after"] == "1"  # 0.6 s rounds up, never down to 0
        assert response.headers["content-type"] == "application/problem+json"
        assert response.json()["status"] == 429
        assert response.headers["ratelimit"] == '"tenant";a=0;w=1'


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unauthenticated_requests_never_touch_the_limiter() -> None:
    gateway = Gateway(Rig())
    wrong = [await gateway.get("/work", f"key-guess-{i}") for i in range(50)]
    assert {r.status_code for r in wrong} == {401}
    assert wrong[0].headers["www-authenticate"] == "Bearer"
    assert gateway.authority.calls == []
    assert gateway.node.stats.lease_hits == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_shed_request_spends_no_quota() -> None:
    shedder = InFlightShedder(4)
    gateway = Gateway(Rig(), shedder)
    assert shedder.try_enter(Priority.CRITICAL)
    assert shedder.try_enter(Priority.CRITICAL)
    shed = await gateway.get("/batch")
    assert shed.status_code == 503
    assert shed.headers["retry-after"] == "1"
    assert gateway.authority.calls == []
    assert (await gateway.get("/work")).status_code == 200
    assert len(gateway.authority.calls) == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_in_flight_slots_are_released_on_200_429_and_handler_errors() -> None:
    gateway = Gateway(Rig())
    for _ in range(5):
        await gateway.get("/work", "key-globex-EXAMPLE")
    assert gateway.shedder.in_flight == 0
    with pytest.raises(RuntimeError, match="handler failed"):
        await gateway.get("/boom")
    assert gateway.shedder.in_flight == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_gateway_outage_serves_a_bounded_burst_then_429() -> None:
    gateway = Gateway(Rig())
    gateway.rig.server.connected = False
    codes = [(await gateway.get("/work")).status_code for _ in range(15)]
    assert codes == [200] * 10 + [429] * 5


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_hot_tenant_does_not_limit_its_neighbour() -> None:
    gateway = Gateway(Rig())
    hot = [await gateway.get("/work", "key-globex-EXAMPLE") for _ in range(30)]
    assert sum(r.status_code == 200 for r in hot) == 3
    quiet = [await gateway.get("/work") for _ in range(10)]
    assert {r.status_code for r in quiet} == {200}
