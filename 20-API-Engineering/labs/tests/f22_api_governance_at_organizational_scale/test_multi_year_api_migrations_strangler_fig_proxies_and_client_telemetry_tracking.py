"""Lab tests for the Strangler Fig proxy, telemetry, dual-read, codemod, and cutover gate."""

from __future__ import annotations

import json
from datetime import UTC, datetime
from typing import Any

import httpx
import pytest

from api_labs.f22_api_governance_at_organizational_scale.strangler_migration import (
    DualReadStats,
    Receive,
    Route,
    Scope,
    Send,
    Stage,
    StranglerProxy,
    UsageTelemetry,
    bucket,
    cutover_blockers,
    diff_json,
    identify_client,
    migrate_source,
)


class Upstream:
    """A raw ASGI app that records calls and answers from a handler function."""

    def __init__(self, version: str, fail: bool = False) -> None:
        self.version = version
        self.fail = fail
        self.seen: list[tuple[str, str, dict[str, str]]] = []
        self.counter = 0

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        await receive()
        self.seen.append(
            (
                scope["method"],
                scope["path"],
                {k.decode(): v.decode() for k, v in scope["headers"]},
            )
        )
        if self.fail:
            raise RuntimeError("candidate exploded")
        self.counter += 1
        oid = scope["path"].rsplit("/", 1)[-1]
        if self.version == "v1":
            doc: dict[str, Any] = {
                "id": oid,
                "total": 12.5,
                "ok": True,
                "served_at": self.counter,
            }
        else:
            doc = {"id": oid, "total_cents": 1250, "ok": True, "served_at": self.counter * 7}
        await send(
            {
                "type": "http.response.start",
                "status": 200,
                "headers": [
                    (b"content-type", b"application/json"),
                    (b"connection", b"x-hop"),
                    (b"keep-alive", b"timeout=5"),
                    (b"x-hop", b"1"),
                ],
            }
        )
        await send({"type": "http.response.body", "body": json.dumps(doc).encode()})


def to_legacy(doc: Any) -> Any:
    out = dict(doc)
    out["total"] = out.pop("total_cents") / 100
    return out


def make(
    stage: Stage,
    canary_bp: int = 0,
    new_fail: bool = False,
    ignore: frozenset[str] = frozenset({"$.served_at"}),
) -> tuple[StranglerProxy, Upstream, Upstream, list[float]]:
    clock = [1000.0]
    legacy, new = Upstream("v1"), Upstream("v2", fail=new_fail)
    route = Route(
        name="orders",
        legacy_prefix="/v1/orders",
        new_prefix="/v2/orders",
        stage=stage,
        canary_bp=canary_bp,
        to_legacy_shape=to_legacy,
        ignore_paths=ignore,
        deprecated_at=datetime(2026, 1, 1, tzinfo=UTC),
        sunset_at=datetime(2027, 6, 30, 23, 59, 59, tzinfo=UTC),
    )
    proxy = StranglerProxy(
        [route],
        httpx.AsyncClient(transport=httpx.ASGITransport(app=legacy), base_url="http://legacy"),
        httpx.AsyncClient(transport=httpx.ASGITransport(app=new), base_url="http://new"),
        UsageTelemetry(lambda: clock[0], max_clients=3),
    )
    return proxy, legacy, new, clock


def front(proxy: StranglerProxy) -> httpx.AsyncClient:
    return httpx.AsyncClient(transport=httpx.ASGITransport(app=proxy), base_url="http://test")


@pytest.mark.unit
def test_bucket_is_sticky_and_canary_is_monotonic() -> None:
    clients = [f"client-{i}" for i in range(2000)]
    assert [bucket(c, "orders") for c in clients] == [bucket(c, "orders") for c in clients]
    at_10 = {c for c in clients if bucket(c, "orders") < 1000}
    at_50 = {c for c in clients if bucket(c, "orders") < 5000}
    assert at_10 <= at_50
    assert 150 < len(at_10) < 250
    assert {c for c in clients if bucket(c, "invoices") < 1000} != at_10


@pytest.mark.unit
def test_identify_client_prefers_explicit_header_then_user_agent_product() -> None:
    assert identify_client({"x-client-id": "billing", "user-agent": "curl/8"}) == "billing"
    assert identify_client({"user-agent": "ordersdk/3.2 python/3.14"}) == "ordersdk"
    assert identify_client({}) == "unknown"


@pytest.mark.unit
def test_diff_json_distinguishes_bool_from_int_and_reports_paths() -> None:
    assert diff_json({"a": True}, {"a": 1}) == ["$.a"]
    assert diff_json({"a": 1}, {"a": 1.0}) == []
    assert diff_json({"a": [1, 2]}, {"a": [1, 2, 3]}) == ["$.a.length"]
    assert diff_json({"a": 1, "b": 2}, {"a": 1}) == ["$.b"]
    assert diff_json({"t": 1}, {"t": 2}, frozenset({"$.t"})) == []


@pytest.mark.unit
@pytest.mark.asyncio
async def test_telemetry_caps_client_cardinality() -> None:
    proxy, _, _, _ = make(Stage.LEGACY)
    async with front(proxy) as c:
        for i in range(40):
            await c.get("/v1/orders/1", headers={"x-client-id": f"c{i}"})
    labels = {client for client, _, _ in proxy.telemetry.calls}
    assert labels == {"c0", "c1", "c2", "__other__"}
    assert proxy.telemetry.calls[("__other__", "orders", "v1")] == 37
    assert proxy.telemetry.series_count() == 4


@pytest.mark.unit
@pytest.mark.asyncio
async def test_legacy_stage_routes_to_v1_and_counts_per_client_and_version() -> None:
    proxy, legacy, new, _ = make(Stage.LEGACY)
    async with front(proxy) as c:
        r = await c.get("/v1/orders/9", headers={"x-client-id": "mobile"})
        await c.get("/v2/orders/9", headers={"x-client-id": "web"})
    assert r.headers["x-upstream-version"] == "v1"
    assert len(legacy.seen) == 1
    assert [p for _, p, _ in new.seen] == ["/v2/orders/9"]
    assert proxy.telemetry.calls[("mobile", "orders", "v1")] == 1
    assert proxy.telemetry.calls[("web", "orders", "v2")] == 1
    assert proxy.telemetry.legacy_clients("orders") == {"mobile": 1}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_canary_serves_each_client_consistently_from_one_backend() -> None:
    proxy, legacy, new, _ = make(Stage.CANARY, canary_bp=5000)
    ids = [f"c{i}" for i in range(60)]
    first: dict[str, str] = {}
    async with front(proxy) as c:
        for _ in range(3):
            for cid in ids:
                r = await c.get("/v1/orders/1", headers={"x-client-id": cid})
                got = r.headers["x-upstream-version"]
                assert first.setdefault(cid, got) == got
    expected = {cid: "v2" if bucket(cid, "orders") < 5000 else "v1" for cid in ids}
    assert first == expected
    assert 15 < sum(v == "v2" for v in first.values()) < 45
    assert len(new.seen) + len(legacy.seen) == 180


@pytest.mark.unit
@pytest.mark.asyncio
async def test_new_backend_serving_v1_caller_gets_legacy_shape_and_path_rewrite() -> None:
    proxy, _, new, _ = make(Stage.NEW)
    async with front(proxy) as c:
        r = await c.get("/v1/orders/42?expand=1", headers={"x-client-id": "mobile"})
    assert [p for _, p, _ in new.seen] == ["/v2/orders/42"]
    assert r.json()["total"] == 12.5
    assert "total_cents" not in r.json()
    assert proxy.telemetry.calls[("mobile", "orders", "v1")] == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_retired_v1_answers_410_no_store_but_v2_still_works() -> None:
    proxy, legacy, new, _ = make(Stage.RETIRED)
    async with front(proxy) as c:
        gone = await c.get("/v1/orders/1")
        ok = await c.get("/v2/orders/1")
    assert gone.status_code == 410
    assert gone.headers["cache-control"] == "no-store"
    assert gone.headers["content-type"] == "application/problem+json"
    assert gone.json()["status"] == 410
    assert legacy.seen == []
    assert ok.status_code == 200
    assert len(new.seen) == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_proxy_strips_hop_by_hop_headers_and_appends_via() -> None:
    proxy, legacy, _, _ = make(Stage.LEGACY)
    async with front(proxy) as c:
        r = await c.get(
            "/v1/orders/1",
            headers={
                "via": "1.1 edge",
                "te": "trailers",
                "connection": "x-private",
                "x-private": "1",
            },
        )
    assert r.headers["via"] == "1.1 strangler"
    assert "x-hop" not in r.headers
    assert "connection" not in r.headers
    assert "keep-alive" not in r.headers
    sent = legacy.seen[0][2]
    assert sent["via"] == "1.1 edge, 1.1 strangler"
    assert "te" not in sent
    assert "x-private" not in sent
    assert int(r.headers["content-length"]) == len(r.content)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_v1_responses_carry_deprecation_and_sunset_but_v2_does_not() -> None:
    proxy, _, _, _ = make(Stage.LEGACY)
    async with front(proxy) as c:
        v1 = await c.get("/v1/orders/1")
        v2 = await c.get("/v2/orders/1")
    assert v1.headers["deprecation"] == "@1767225600"
    assert v1.headers["sunset"] == "Wed, 30 Jun 2027 23:59:59 GMT"
    assert "deprecation" not in v2.headers
    assert "sunset" not in v2.headers


@pytest.mark.unit
@pytest.mark.asyncio
async def test_oversized_body_is_rejected_before_any_upstream_call() -> None:
    proxy, legacy, new, _ = make(Stage.LEGACY)
    proxy.max_body = 10
    async with front(proxy) as c:
        r = await c.post("/v1/orders/1", content=b"x" * 11)
    assert r.status_code == 413
    assert legacy.seen == []
    assert new.seen == []


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unknown_path_is_404_and_not_counted() -> None:
    proxy, legacy, _, _ = make(Stage.LEGACY)
    async with front(proxy) as c:
        r = await c.get("/v1/orders-archive/1")
    assert r.status_code == 404
    assert legacy.seen == []
    assert proxy.telemetry.series_count() == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_dual_read_returns_legacy_and_counts_clean_comparisons() -> None:
    proxy, legacy, new, _ = make(Stage.DUAL_READ)
    async with front(proxy) as c:
        for i in range(5):
            r = await c.get(f"/v1/orders/{i}")
            assert r.headers["x-upstream-version"] == "v1"
            assert "total" in r.json()
    await proxy.drain()
    stats = proxy.stats["orders"]
    assert (stats.samples, stats.mismatches, stats.candidate_errors) == (5, 0, 0)
    assert len(new.seen) == 5
    assert len(legacy.seen) == 10
    assert stats.ready(min_samples=5)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_dual_read_detects_divergence_and_reports_the_path() -> None:
    proxy, _, _, _ = make(Stage.DUAL_READ)
    route = Route(
        "orders",
        "/v1/orders",
        "/v2/orders",
        Stage.DUAL_READ,
        to_legacy_shape=lambda d: {**to_legacy(d), "total": 99},
        ignore_paths=frozenset({"$.served_at"}),
    )
    proxy.set_route(route)
    async with front(proxy) as c:
        for i in range(4):
            await c.get(f"/v1/orders/{i}")
    await proxy.drain()
    stats = proxy.stats["orders"]
    assert stats.mismatches == 4
    assert stats.by_path == {"$.total": 4}
    assert not stats.ready(min_samples=4)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_noise_baseline_separates_volatile_fields_from_real_regressions() -> None:
    proxy, _, _, _ = make(Stage.DUAL_READ, ignore=frozenset())
    async with front(proxy) as c:
        for i in range(10):
            await c.get(f"/v1/orders/{i}")
    await proxy.drain()
    stats = proxy.stats["orders"]
    assert stats.mismatches == 10
    assert stats.noise_mismatches == 10
    assert stats.excess_rate() == 0.0
    assert stats.ready(min_samples=10)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_failing_candidate_never_changes_the_client_response() -> None:
    proxy, _, _, _ = make(Stage.DUAL_READ, new_fail=True)
    async with front(proxy) as c:
        r = await c.get("/v1/orders/1")
    await proxy.drain()
    assert r.status_code == 200
    assert proxy.stats["orders"].candidate_errors == 1
    assert proxy.stats["orders"].samples == 0
    assert not proxy.stats["orders"].ready(min_samples=0)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_dual_read_never_shadows_unsafe_methods() -> None:
    proxy, _, new, _ = make(Stage.DUAL_READ)
    async with front(proxy) as c:
        await c.post("/v1/orders/1", content=b"{}")
        await c.delete("/v1/orders/1")
    await proxy.drain()
    assert new.seen == []
    assert proxy.stats["orders"].samples == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_dual_read_replays_the_client_method_not_get() -> None:
    proxy, legacy, new, _ = make(Stage.DUAL_READ)
    async with front(proxy) as c:
        await c.head("/v1/orders/1")
    await proxy.drain()
    assert [m for m, _, _ in new.seen] == ["HEAD"]
    assert [m for m, _, _ in legacy.seen] == ["HEAD", "HEAD"]
    assert proxy.stats["orders"].samples == 1


@pytest.mark.unit
def test_stats_are_not_ready_without_samples() -> None:
    assert not DualReadStats().ready(min_samples=1)
    assert DualReadStats().excess_rate() == 1.0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_cutover_blockers_name_clients_and_clear_after_quiet_window() -> None:
    proxy, _, _, clock = make(Stage.NEW)
    async with front(proxy) as c:
        await c.get("/v1/orders/1", headers={"x-client-id": "mobile-ios"})
    route = Route("orders", "/v1/orders", "/v2/orders", Stage.NEW)
    stats = DualReadStats(samples=100)
    blockers = cutover_blockers(route, proxy.telemetry, stats, clock[0] + 10, 3600, 100)
    assert blockers == ["client mobile-ios called v1 in the last 3600s"]
    assert cutover_blockers(route, proxy.telemetry, stats, clock[0] + 7200, 3600, 100) == []
    dirty = DualReadStats(samples=100, mismatches=3)
    assert any(
        "dual-read" in b for b in cutover_blockers(route, proxy.telemetry, dirty, 9e9, 1, 100)
    )
    canary = Route("orders", "/v1/orders", "/v2/orders", Stage.CANARY)
    assert any("stage" in b for b in cutover_blockers(canary, proxy.telemetry, stats, 9e9, 1, 100))


SOURCE = '''\
"""Docs mention /v1/orders but must stay."""
import httpx

BASE = "/v1/orders"  # keep this comment
name = "caf\u00e9"; url = "/v1/orders/7"
msg = f"/v1/orders/{name}/items"
other = "/v1/invoices/1"
joined = ("/v1/"
          "orders")
def f(c: httpx.Client) -> None:
    c.get("/v1/orders/1", params={"q": "/v1/orders"})  # trailing
def g() -> None:
    """/v1/orders is named in this docstring and must stay."""
'''


@pytest.mark.unit
def test_codemod_rewrites_literals_preserves_comments_and_skips_docstrings() -> None:
    result = migrate_source(SOURCE, "/v1/orders", "/v2/orders")
    out = result.source
    assert result.rewritten == 5
    assert '"""Docs mention /v1/orders but must stay."""' in out
    assert '"""/v1/orders is named in this docstring and must stay."""' in out
    assert 'BASE = "/v2/orders"  # keep this comment' in out
    assert 'url = "/v2/orders/7"' in out
    assert 'f"/v2/orders/{name}/items"' in out
    assert '"/v1/invoices/1"' in out
    assert '"/v1/"\n          "orders"' in out
    assert "# trailing" in out
    assert result.manual == (8,)


@pytest.mark.unit
def test_codemod_uses_utf8_byte_offsets_on_lines_with_non_ascii_text() -> None:
    src = 'x = "\u00e9\u00e9\u00e9"; y = "/v1/orders/1"\n'
    result = migrate_source(src, "/v1/orders", "/v2/orders")
    assert result.source == 'x = "\u00e9\u00e9\u00e9"; y = "/v2/orders/1"\n'


@pytest.mark.unit
def test_codemod_is_idempotent_and_output_still_parses() -> None:
    once = migrate_source(SOURCE, "/v1/orders", "/v2/orders")
    twice = migrate_source(once.source, "/v1/orders", "/v2/orders")
    assert twice.source == once.source
    assert twice.rewritten == 0
    compile(once.source, "<migrated>", "exec")


@pytest.mark.unit
def test_codemod_reports_escaped_literals_for_manual_review() -> None:
    src = 'p = "\\x2fv1/orders/1"\n'
    result = migrate_source(src, "/v1/orders", "/v2/orders")
    assert result.rewritten == 0
    assert result.manual == (1,)
    assert result.source == src
