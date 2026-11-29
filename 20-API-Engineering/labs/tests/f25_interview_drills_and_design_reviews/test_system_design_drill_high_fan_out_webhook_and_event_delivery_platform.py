"""Lab for the high fan-out webhook delivery drill: isolation, retries, breakers, replay, SSRF."""

from __future__ import annotations

import base64
import hashlib
import hmac
import ipaddress
import random
from collections.abc import Callable, Sequence

import httpx
import pytest

from api_labs.f25_interview_drills_and_design_reviews.webhook_control_plane import create_app
from api_labs.f25_interview_drills_and_design_reviews.webhook_delivery_platform import (
    EPOCH,
    Attempt,
    Breaker,
    Config,
    Dispatcher,
    Egress,
    EgressBlockedError,
    Event,
    Request,
    Response,
    State,
    inflight_required,
    is_blocked,
    mean_latency,
    sign,
    signature_header,
    simulate_shared_fifo,
    verify,
)

SECRET = b"endpoint-secret-EXAMPLE-NOT-REAL"
PUBLIC = "93.184.215.14"

Behavior = Callable[[Request], Response]


def public_resolver(host: str) -> list[str]:
    del host
    return [PUBLIC]


class World:
    """A dispatcher plus a scripted network that records every request it was asked to send."""

    def __init__(
        self,
        config: Config | None = None,
        resolver: Callable[[str], Sequence[str]] = public_resolver,
        rng: Callable[[], float] | None = None,
    ) -> None:
        self.requests: list[Request] = []
        self.behavior: dict[str, Behavior] = {}
        self.default: Behavior = lambda _r: Response(200, 0.05)
        self.platform = Dispatcher(
            config or Config(), self._transport, Egress(resolver), rng or (lambda: 0.0)
        )

    def _transport(self, request: Request) -> Response:
        self.requests.append(request)
        return self.behavior.get(request.endpoint, self.default)(request)

    def tenant(self, name: str, weight: int = 1, *endpoints: str) -> None:
        self.platform.register_tenant(name, weight)
        for ep in endpoints:
            self.platform.register_endpoint(name, ep, f"https://{ep}.example.test/hook", (SECRET,))

    def send(self, tenant: str, endpoint: str, msg_id: str, created: float = 0.0) -> None:
        self.platform.submit(Event(msg_id, tenant, endpoint, b'{"a":1}', created))


def peak_concurrency(attempts: Sequence[Attempt], predicate: Callable[[Attempt], bool]) -> int:
    edges: list[tuple[float, int]] = []
    for a in attempts:
        if predicate(a) and a.end > a.start:
            edges += [(a.start, 1), (a.end, -1)]
    peak = level = 0
    for _, delta in sorted(edges, key=lambda e: (e[0], e[1])):
        level += delta
        peak = max(peak, level)
    return peak


# -- signing ------------------------------------------------------------------------------


@pytest.mark.unit
def test_signature_matches_independent_hmac_and_openssl_golden() -> None:
    body = b'{"a":1}'
    mine = sign(SECRET, "msg_1", 1700000000, body)
    independent = hmac.digest(SECRET, b'msg_1.1700000000.{"a":1}', hashlib.sha256)
    assert mine.startswith("v1,")
    assert mine == "v1,qFYwUTDFzyIJGEyxkVXuDFMOqH8u86YUMrkzNkLbjqc="  # from `openssl dgst -hmac`
    assert hmac.compare_digest(mine[3:].encode(), base64.b64encode(independent))


@pytest.mark.unit
def test_rotation_header_verifies_with_either_secret_and_rejects_tamper_and_stale() -> None:
    old, new = b"old-secret-EXAMPLE-NOT-REAL", b"new-secret-EXAMPLE-NOT-REAL"
    body = b'{"a":1}'
    headers = {
        "webhook-id": "msg_1",
        "webhook-timestamp": str(EPOCH),
        "webhook-signature": signature_header([new, old], "msg_1", EPOCH, body),
    }
    assert len(headers["webhook-signature"].split(" ")) == 2
    assert verify([old], headers, body, EPOCH)
    assert verify([new], headers, body, EPOCH)
    assert not verify([new], headers, b'{"a":2}', EPOCH)
    assert verify([new], headers, body, EPOCH + 300)
    assert not verify([new], headers, body, EPOCH + 301)
    with pytest.raises(ValueError, match="full stop"):
        sign(new, "msg.1", EPOCH, body)


# -- SSRF ---------------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.parametrize(
    ("address", "blocked"),
    [
        ("127.0.0.1", True),
        ("169.254.169.254", True),
        ("10.1.2.3", True),
        ("::ffff:169.254.169.254", True),
        ("64:ff9b::7f00:1", True),
        ("fd00::1", True),
        (PUBLIC, False),
        ("2606:2800:21f:cb07:6820:80da:af6b:8b2c", False),
    ],
)
def test_classifier_judges_where_the_packet_lands(address: str, blocked: bool) -> None:
    assert is_blocked(ipaddress.ip_address(address)) is blocked


@pytest.mark.unit
@pytest.mark.parametrize(
    "url",
    [
        "http://hooks.example.test/x",
        "https://user:pw@hooks.example.test/x",
        "https://hooks.example.test:8443/x",
        "https://169.254.169.254/latest/meta-data/",
        "https://[::1]/x",
    ],
)
def test_registration_rejects_bad_scheme_userinfo_port_and_literal_internal_hosts(
    url: str,
) -> None:
    egress = Egress(public_resolver)
    with pytest.raises(EgressBlockedError):
        egress.pin(url)


@pytest.mark.unit
def test_one_internal_answer_poisons_the_whole_answer_set() -> None:
    egress = Egress(lambda _h: [PUBLIC, "10.0.0.5"])
    with pytest.raises(EgressBlockedError) as info:
        egress.pin("https://rebind.example.test/x")
    assert info.value.address == "10.0.0.5"


@pytest.mark.unit
def test_dns_rebinding_after_registration_is_blocked_at_attempt_time_and_never_dialed() -> None:
    answers = iter([[PUBLIC], ["127.0.0.1"], ["127.0.0.1"]])
    world = World(resolver=lambda _h: next(answers))
    world.tenant("t1", 1)
    world.platform.register_endpoint("t1", "ep_a", "https://rebind.example.test/h", (SECRET,))
    world.send("t1", "ep_a", "msg_1")
    world.platform.run()
    assert world.requests == []
    assert world.platform.state[("ep_a", "msg_1")] is State.DEAD
    assert [a.result for a in world.platform.attempts] == ["blocked"]


# -- isolation ----------------------------------------------------------------------------


def hol_events() -> list[Event]:
    slow = [Event(f"s{i}", "slow", "ep_slow", b"{}", 0.0) for i in range(200)]
    fast = [Event(f"h{i}", "fast", "ep_fast", b"{}", i * 0.01) for i in range(100)]
    return slow + fast


def hol_latency(event: Event) -> float:
    return 30.0 if event.endpoint == "ep_slow" else 0.05


@pytest.mark.unit
def test_shared_fifo_lets_a_timing_out_tenant_delay_a_healthy_one_by_minutes() -> None:
    finished = simulate_shared_fifo(hol_events(), hol_latency, workers=8, timeout_s=10.0)
    delays = [finished[f"ep_fast/h{i}"] - i * 0.01 for i in range(100)]
    assert max(delays) > 200.0


@pytest.mark.unit
def test_partitioned_dispatcher_keeps_the_healthy_tenant_fast_under_the_same_load() -> None:
    world = World(Config(workers=8, tenant_cap=4, endpoint_cap=2))
    world.behavior["ep_slow"] = lambda _r: Response(200, 30.0)
    world.behavior["ep_fast"] = lambda _r: Response(200, 0.05)
    world.tenant("slow", 1, "ep_slow")
    world.tenant("fast", 1, "ep_fast")
    for event in hol_events():
        world.send(event.tenant, event.endpoint, event.msg_id, event.created)
    world.platform.run(until=3600.0)
    delays = [world.platform.delivered_at[("ep_fast", f"h{i}")] - i * 0.01 for i in range(100)]
    assert max(delays) < 2.0
    assert all(world.platform.state[("ep_slow", f"s{i}")] is State.PENDING for i in range(200))


@pytest.mark.unit
def test_tenant_bulkhead_caps_concurrent_attempts_of_a_slow_tenant() -> None:
    world = World(Config(workers=8, tenant_cap=3, endpoint_cap=8, breaker_threshold=10_000))
    world.behavior["ep_a"] = lambda _r: Response(200, 5.0)
    world.tenant("slow", 1, "ep_a", "ep_b")
    world.behavior["ep_b"] = world.behavior["ep_a"]
    for i in range(40):
        world.send("slow", "ep_a" if i % 2 else "ep_b", f"m{i}")
    world.platform.run()
    assert peak_concurrency(world.platform.attempts, lambda _a: True) == 3


@pytest.mark.unit
def test_failing_fanout_endpoint_does_not_delay_its_healthy_siblings() -> None:
    world = World(Config(workers=8, tenant_cap=4, endpoint_cap=2))
    world.behavior["ep_down"] = lambda _r: Response(503, 10.0)
    world.behavior["ep_x"] = lambda _r: Response(200, 0.1)
    world.behavior["ep_y"] = lambda _r: Response(200, 0.1)
    world.tenant("t1", 1, "ep_down", "ep_x", "ep_y")
    for i in range(50):
        world.platform.publish("t1", f"m{i}", b"{}", 0.0)
    world.platform.run(until=60.0)
    last = max(
        world.platform.delivered_at[(ep, f"m{i}")] for ep in ("ep_x", "ep_y") for i in range(50)
    )
    assert last <= 6.0


@pytest.mark.unit
def test_deficit_round_robin_splits_starts_by_weight() -> None:
    world = World(Config(workers=1, tenant_cap=1, endpoint_cap=1))
    world.tenant("a", 1, "ep_a")
    world.tenant("b", 3, "ep_b")
    for i in range(60):
        world.send("a", "ep_a", f"a{i}")
        world.send("b", "ep_b", f"b{i}")
    world.platform.run()
    first = sorted(world.platform.attempts, key=lambda a: a.start)[:40]
    assert sum(a.endpoint == "ep_a" for a in first) == 10
    assert sum(a.endpoint == "ep_b" for a in first) == 30


# -- retries and status handling ----------------------------------------------------------


@pytest.mark.unit
def test_exhausted_message_follows_the_schedule_and_dies_after_eight_attempts() -> None:
    world = World(Config(breaker_threshold=10_000, jitter=0.0))
    world.behavior["ep_a"] = lambda _r: Response(500, 0.0)
    world.tenant("t1", 1, "ep_a")
    world.send("t1", "ep_a", "msg_1")
    world.platform.run()
    starts = [a.start for a in world.platform.attempts]
    assert starts == [0.0, 5.0, 305.0, 2105.0, 9305.0, 27305.0, 63305.0, 113705.0]
    assert world.platform.attempts[-1].result == "exhausted"
    assert world.platform.state[("ep_a", "msg_1")] is State.DEAD


@pytest.mark.unit
def test_lost_ack_redelivers_same_webhook_id_with_a_fresh_signed_timestamp() -> None:
    world = World(Config(jitter=0.0))
    seen: list[Request] = []

    def lost_ack(request: Request) -> Response:
        seen.append(request)
        return Response(200, 12.0) if request.attempt == 1 else Response(200, 0.05)

    world.behavior["ep_a"] = lost_ack
    world.tenant("t1", 1, "ep_a")
    world.send("t1", "ep_a", "msg_1")
    world.platform.run()
    assert [r.attempt for r in seen] == [1, 2]
    assert {r.headers["webhook-id"] for r in seen} == {"msg_1"}
    assert seen[0].headers["webhook-timestamp"] != seen[1].headers["webhook-timestamp"]
    assert seen[1].headers["webhook-timestamp"] == str(EPOCH + 15)
    assert all(verify([SECRET], r.headers, r.body, EPOCH + 15, 60) for r in seen)
    assert world.platform.attempts[0].result == "failed"
    assert world.platform.state[("ep_a", "msg_1")] is State.DELIVERED


@pytest.mark.unit
def test_retry_jitter_spreads_a_synchronized_failure_wave() -> None:
    def retry_starts(jitter: float) -> set[float]:
        cfg = Config(workers=100, tenant_cap=100, endpoint_cap=1, jitter=jitter)
        world = World(cfg, rng=random.Random(7).random)  # noqa: S311
        world.behavior = {f"ep_{i}": (lambda _r: Response(500, 0.0)) for i in range(100)}
        world.tenant("t1", 1, *world.behavior)
        for i in range(100):
            world.send("t1", f"ep_{i}", "m")
        world.platform.run(until=6.0)
        return {a.start for a in world.platform.attempts if a.number == 2}

    assert len(retry_starts(0.0)) == 1
    assert len(retry_starts(0.2)) > 50


@pytest.mark.unit
def test_retry_after_overrides_a_shorter_backoff_and_is_clamped() -> None:
    world = World(Config(jitter=0.0, breaker_threshold=10_000))
    world.behavior["ep_a"] = lambda r: Response(429, 0.0, 120.0 if r.attempt == 1 else 1e9)
    world.tenant("t1", 1, "ep_a")
    world.send("t1", "ep_a", "msg_1")
    world.platform.run(until=1e7)
    starts = [a.start for a in world.platform.attempts]
    assert starts[1] == 120.0
    assert starts[2] - starts[1] == 7 * 86400.0


@pytest.mark.unit
def test_410_disables_the_endpoint_and_parks_the_backlog() -> None:
    world = World()
    world.behavior["ep_a"] = lambda _r: Response(410, 0.0)
    world.tenant("t1", 1, "ep_a")
    for i in range(5):
        world.send("t1", "ep_a", f"m{i}", created=float(i))
    world.platform.run()
    assert len(world.requests) == 1
    assert world.platform.lane("ep_a").disabled
    assert [world.platform.state[("ep_a", f"m{i}")] for i in range(1, 5)] == [State.PENDING] * 4


@pytest.mark.unit
def test_redirect_is_a_failure_and_is_never_followed() -> None:
    world = World(Config(jitter=0.0))
    world.behavior["ep_a"] = lambda r: Response(302 if r.attempt == 1 else 200, 0.0)
    world.tenant("t1", 1, "ep_a")
    world.send("t1", "ep_a", "msg_1")
    world.platform.run()
    assert [a.status for a in world.platform.attempts] == [302, 200]
    assert {r.address for r in world.requests} == {PUBLIC}


@pytest.mark.unit
def test_retries_reorder_deliveries_within_one_endpoint() -> None:
    world = World(Config(jitter=0.0, endpoint_cap=1))
    world.behavior["ep_a"] = lambda r: Response(
        500 if r.msg_id == "m1" and r.attempt == 1 else 200, 0.1
    )
    world.tenant("t1", 1, "ep_a")
    world.send("t1", "ep_a", "m1", 0.0)
    world.send("t1", "ep_a", "m2", 0.0)
    world.platform.run()
    order = sorted(world.platform.delivered_at, key=lambda k: world.platform.delivered_at[k])
    assert [k[1] for k in order] == ["m2", "m1"]


# -- circuit breaker ----------------------------------------------------------------------


@pytest.mark.unit
def test_breaker_opens_after_threshold_probes_once_and_doubles_the_cooldown() -> None:
    world = World(Config(endpoint_cap=2, breaker_threshold=5, breaker_cooldown_s=30.0))
    world.behavior["ep_a"] = lambda _r: Response(500, 0.1)
    world.tenant("t1", 1, "ep_a")
    for i in range(20):
        world.send("t1", "ep_a", f"m{i}")
    world.platform.run(until=400.0)
    attempts = world.platform.attempts
    assert world.platform.lane("ep_a").state is not Breaker.CLOSED
    opened_at = sorted(a.end for a in attempts)[4]
    after = sorted((a for a in attempts if a.start >= opened_at), key=lambda a: a.start)
    assert after[0].start >= opened_at + 30.0
    assert after[1].start >= after[0].end + 60.0
    assert after[2].start >= after[1].end + 120.0
    assert peak_concurrency(after, lambda _a: True) == 1


@pytest.mark.unit
def test_breaker_closes_when_the_probe_succeeds_and_the_backlog_drains() -> None:
    world = World(Config(endpoint_cap=2, breaker_threshold=3, breaker_cooldown_s=30.0))
    world.behavior["ep_a"] = lambda _r: Response(500 if world.platform.now < 50.0 else 200, 0.1)
    world.tenant("t1", 1, "ep_a")
    for i in range(10):
        world.send("t1", "ep_a", f"m{i}")
    world.platform.run()
    assert world.platform.lane("ep_a").state is Breaker.CLOSED
    assert all(world.platform.state[("ep_a", f"m{i}")] is State.DELIVERED for i in range(10))


# -- replay -------------------------------------------------------------------------------


def dead_world(count: int = 20) -> World:
    world = World(Config(workers=8, tenant_cap=8, endpoint_cap=8, replay_cap=2, jitter=0.0))
    world.behavior["ep_a"] = lambda _r: Response(500, 0.0)
    world.tenant("t1", 1, "ep_a", "ep_live")
    for i in range(count):
        world.send("t1", "ep_a", f"m{i}", created=float(i))
    world.platform.run()
    assert all(world.platform.state[("ep_a", f"m{i}")] is State.DEAD for i in range(count))
    return world


@pytest.mark.unit
def test_replay_reuses_ids_resets_the_attempt_budget_and_is_idempotent_while_pending() -> None:
    world = dead_world(10)
    world.behavior["ep_a"] = lambda _r: Response(200, 0.2)
    world.requests.clear()
    first = world.platform.replay("ep_a", 0.0, 5.0, limit=100)
    second = world.platform.replay("ep_a", 0.0, 5.0, limit=100)
    assert (first.enqueued, first.skipped) == (6, 0)
    assert (second.enqueued, second.skipped) == (0, 6)
    world.platform.run()
    assert sorted(r.msg_id for r in world.requests) == sorted(f"m{i}" for i in range(6))
    assert {r.attempt for r in world.requests} == {1}
    assert all(world.platform.state[("ep_a", f"m{i}")] is State.DELIVERED for i in range(6))
    assert all(world.platform.state[("ep_a", f"m{i}")] is State.DEAD for i in range(6, 10))


@pytest.mark.unit
def test_replay_limit_truncates_and_reports_it() -> None:
    world = dead_world(10)
    result = world.platform.replay("ep_a", 0.0, 100.0, limit=4)
    assert (result.enqueued, result.truncated) == (4, True)


@pytest.mark.unit
def test_replay_traffic_is_capped_and_yields_to_live_traffic() -> None:
    world = dead_world(20)
    world.behavior["ep_a"] = lambda _r: Response(200, 1.0)
    world.behavior["ep_live"] = lambda _r: Response(200, 0.1)
    start = world.platform.now
    world.platform.replay("ep_a", 0.0, 100.0, limit=100)
    world.platform.submit(Event("live1", "t1", "ep_a", b"{}", start + 0.5))
    world.platform.run()
    attempts = [a for a in world.platform.attempts if a.start >= start]
    assert peak_concurrency(attempts, lambda a: a.replay) == 2
    live = next(a for a in attempts if a.msg_id == "live1")
    replays = sorted((a for a in attempts if a.replay), key=lambda a: a.start)
    assert live.start < replays[-1].start


# -- control-plane API --------------------------------------------------------------------


def client(world: World) -> httpx.AsyncClient:
    transport = httpx.ASGITransport(app=create_app(world.platform))
    return httpx.AsyncClient(transport=transport, base_url="http://test")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_api_rejects_internal_destinations_with_problem_details() -> None:
    world = World()
    world.tenant("t1", 1)
    async with client(world) as http:
        bad = await http.post(
            "/v1/endpoints",
            headers={"x-tenant": "t1"},
            json={"endpoint_id": "ep_a", "url": "https://169.254.169.254/latest"},
        )
        good = await http.post(
            "/v1/endpoints",
            headers={"x-tenant": "t1"},
            json={"endpoint_id": "ep_b", "url": "https://hooks.example.test/h"},
        )
    assert bad.status_code == 422
    assert bad.headers["content-type"] == "application/problem+json"
    assert bad.json()["status"] == 422
    assert good.status_code == 201
    assert good.json()["resolved"] == PUBLIC


@pytest.mark.unit
@pytest.mark.asyncio
async def test_api_replay_is_tenant_scoped_bounded_and_refuses_disabled_endpoints() -> None:
    world = dead_world(3)
    world.tenant("t2", 1)
    async with client(world) as http:
        body = {"since": 0.0, "until": 10.0, "limit": 2}
        other = await http.post("/v1/endpoints/ep_a/replay", headers={"x-tenant": "t2"}, json=body)
        missing = await http.post(
            "/v1/endpoints/ep_zz/replay", headers={"x-tenant": "t1"}, json=body
        )
        ok = await http.post("/v1/endpoints/ep_a/replay", headers={"x-tenant": "t1"}, json=body)
        huge = await http.post(
            "/v1/endpoints/ep_a/replay",
            headers={"x-tenant": "t1"},
            json={**body, "limit": 1001},
        )
        world.platform.lane("ep_a").disabled = True
        gone = await http.post("/v1/endpoints/ep_a/replay", headers={"x-tenant": "t1"}, json=body)
    assert other.status_code == missing.status_code == 404
    assert other.json() == missing.json()
    assert ok.status_code == 202
    assert ok.json() == {"enqueued": 2, "skipped": 0, "truncated": True}
    assert huge.status_code == 422
    assert gone.status_code == 409


# -- capacity arithmetic ------------------------------------------------------------------


@pytest.mark.unit
def test_littles_law_shows_timeouts_double_the_concurrency_a_fleet_needs() -> None:
    healthy = inflight_required(50_000, 0.1)
    degraded = inflight_required(50_000, mean_latency(0.01, 0.1, 10.0))
    assert healthy == pytest.approx(5_000)
    assert degraded == pytest.approx(50_000 * 0.199)
    assert degraded / healthy == pytest.approx(1.99)
