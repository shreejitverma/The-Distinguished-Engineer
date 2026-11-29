"""Lab for the timeout and retry note: virtual-time chains plus an ASGI deadline shim."""

from __future__ import annotations

import asyncio
import math
import socket
from datetime import UTC, datetime
from typing import Any

import anyio
import httpx
import pytest
import uvicorn
from starlette.requests import Request

from api_labs.f17_api_gateways_proxies_and_edge_architecture.timeout_retry_hazards import (
    Chain,
    DeadlineMiddleware,
    Dependency,
    Layer,
    Reply,
    RetryThrottle,
    audit_hierarchy,
    envoy_retry_limit,
    inbound_budget_s,
    parse_grpc_timeout,
    parse_retry_after,
    retry_permitted,
    worst_case_attempts,
)

HANG = Dependency((Reply(5.0, 200),))
GATEWAY = Layer("gateway", timeout_s=2.0)
APP = Layer("app", attempts=3, per_try_timeout_s=1.0)


@pytest.mark.unit
def test_outage_gateway_abandons_while_app_retry_loop_keeps_hitting_the_dependency() -> None:
    report = Chain([GATEWAY, APP], HANG).run()
    assert report.client_status == 504
    assert report.latency_s == pytest.approx(2.0)
    assert [a.start_s for a in report.attempts] == pytest.approx([0.0, 1.0, 2.0])
    assert report.attempts[-1].start_s >= GATEWAY.timeout_s  # type: ignore[operator]
    assert report.useful == ()
    assert report.wasted_busy_s == pytest.approx(15.0)


@pytest.mark.unit
def test_deadline_aware_app_never_starts_an_attempt_after_the_gateway_deadline() -> None:
    aware = Layer("app", attempts=3, per_try_timeout_s=1.0, deadline_aware=True)
    report = Chain([GATEWAY, aware], HANG).run()
    assert len(report.attempts) == 2
    assert max(a.start_s for a in report.attempts) < 2.0
    assert report.wasted_busy_s == pytest.approx(10.0)


@pytest.mark.unit
def test_cancel_on_abandon_truncates_leaf_work_to_the_callers_wait() -> None:
    cancelling = Dependency((Reply(5.0, 200),), cancel_on_abandon=True)
    aware = Layer("app", attempts=3, per_try_timeout_s=1.0, deadline_aware=True)
    report = Chain([GATEWAY, aware], cancelling).run()
    assert report.wasted_busy_s == pytest.approx(2.0)


@pytest.mark.unit
def test_min_useful_budget_sheds_an_attempt_that_cannot_finish() -> None:
    gateway = Layer("gateway", timeout_s=2.4)
    shed = Layer("app", 3, per_try_timeout_s=1.0, deadline_aware=True, min_useful_s=0.5)
    keep = Layer("app", 3, per_try_timeout_s=1.0, deadline_aware=True, min_useful_s=0.3)
    assert len(Chain([gateway, shed], HANG).run().attempts) == 2
    assert len(Chain([gateway, keep], HANG).run().attempts) == 3


@pytest.mark.unit
def test_inner_success_after_outer_timeout_is_wasted_but_a_longer_outer_budget_delivers_it() -> (
    None
):
    recovers = Dependency((Reply(5.0, 200), Reply(5.0, 200), Reply(0.2, 200)))
    short = Chain([GATEWAY, APP], recovers).run()
    assert short.client_status == 504
    assert short.useful == ()
    assert short.attempts[-1].status == 200
    ok = Chain([Layer("gateway", timeout_s=3.5), APP], recovers).run()
    assert ok.client_status == 200
    assert ok.latency_s == pytest.approx(2.2)
    assert len(ok.useful) == 1


@pytest.mark.unit
def test_route_timeout_contains_every_retry() -> None:
    fails_late = Dependency((Reply(2.7, 503), Reply(5.0, 200)))
    capped = Chain([Layer("gateway", attempts=2, timeout_s=3.0)], fails_late).run()
    assert capped.client_status == 504
    assert capped.latency_s == pytest.approx(3.0)
    assert capped.attempts[1].start_s == pytest.approx(2.7)
    roomy = Chain([Layer("gateway", attempts=2, timeout_s=10.0)], fails_late).run()
    assert roomy.client_status == 200
    assert roomy.latency_s == pytest.approx(7.7)


@pytest.mark.unit
def test_without_a_per_try_timeout_a_timed_out_request_is_not_retried() -> None:
    no_per_try = Layer("gateway", attempts=3, timeout_s=2.0)
    assert len(Chain([no_per_try], HANG).run().attempts) == 1
    with_per_try = Layer("gateway", attempts=10, timeout_s=2.0, per_try_timeout_s=0.5)
    assert len(Chain([with_per_try], HANG).run().attempts) == 4


@pytest.mark.unit
def test_retries_at_every_layer_multiply_into_the_product_of_attempts() -> None:
    always_503 = Dependency((Reply(0.01, 503),))
    layers = [Layer("gateway", 4), Layer("mesh", 4), Layer("app", 4)]
    report = Chain(layers, always_503).run()
    assert len(report.attempts) == 64 == 4**3 == worst_case_attempts(layers)
    assert report.calls == {"gateway": 1, "mesh": 4, "app": 16}
    single = Chain([Layer("gateway"), Layer("mesh"), Layer("app", 4)], always_503).run()
    assert len(single.attempts) == 4


@pytest.mark.unit
def test_audit_flags_the_seed_outage_and_accepts_both_fixes() -> None:
    seed = audit_hierarchy([GATEWAY, APP], math.inf)
    assert [f.kind for f in seed] == ["inner-outlives-outer"]
    assert seed[0].layer == "gateway"
    assert audit_hierarchy([Layer("gateway", timeout_s=3.5), APP], math.inf) == []
    aware = Layer("app", attempts=3, per_try_timeout_s=1.0, deadline_aware=True)
    assert audit_hierarchy([GATEWAY, aware], math.inf) == []


@pytest.mark.unit
def test_audit_flags_retry_amplification() -> None:
    layers = [Layer("gateway", 3), Layer("mesh", 3), Layer("app", 3)]
    kinds = [f.kind for f in audit_hierarchy(layers, 0.1)]
    assert kinds == ["retry-amplification"]
    assert audit_hierarchy([Layer("gateway", 2), Layer("app", 2)], 0.1) == []


@pytest.mark.unit
def test_retry_throttle_stops_retries_at_half_the_tokens_and_recovers_on_success() -> None:
    throttle = RetryThrottle(max_tokens=10, token_ratio=0.1)
    retries = 0
    while True:
        throttle.record_failure()
        if not throttle.allow_retry():
            break
        retries += 1
    assert retries == 4
    throttle.record_success()
    assert throttle.allow_retry()
    throttle.record_failure()
    assert not throttle.allow_retry()


@pytest.mark.unit
def test_envoy_retry_budget_scales_with_load_and_never_drops_below_the_floor() -> None:
    assert envoy_retry_limit(100) == 20
    assert envoy_retry_limit(10) == 3
    assert envoy_retry_limit(0) == 3
    assert envoy_retry_limit(1000, budget_percent=25.0) == 250


@pytest.mark.unit
def test_proxy_retries_a_non_idempotent_request_only_if_it_never_reached_upstream() -> None:
    assert retry_permitted("GET", {}, reached_upstream=True)
    assert retry_permitted("PUT", {}, reached_upstream=True)
    assert not retry_permitted("POST", {}, reached_upstream=True)
    assert retry_permitted("POST", {}, reached_upstream=False)
    assert retry_permitted("POST", {"Idempotency-Key": "k-1"}, reached_upstream=True)


@pytest.mark.unit
def test_grpc_timeout_grammar_has_eight_digits_and_case_sensitive_units() -> None:
    assert parse_grpc_timeout("1S") == 1.0
    assert parse_grpc_timeout("100m") == pytest.approx(0.1)
    assert parse_grpc_timeout("1M") == 60.0
    assert parse_grpc_timeout("2H") == 7200.0
    assert parse_grpc_timeout("99999999n") == pytest.approx(0.099999999)
    for bad in ("123456789S", "5s", "S", "", "1 S"):
        with pytest.raises(ValueError, match="invalid grpc-timeout"):
            parse_grpc_timeout(bad)


@pytest.mark.unit
def test_retry_after_accepts_delay_seconds_and_http_date() -> None:
    now = datetime(1999, 12, 31, 23, 57, 59, tzinfo=UTC)
    assert parse_retry_after("120", now) == 120.0
    assert parse_retry_after("Fri, 31 Dec 1999 23:59:59 GMT", now) == pytest.approx(120.0)
    assert parse_retry_after("Fri, 31 Dec 1999 23:00:00 GMT", now) == 0.0
    with pytest.raises(ValueError, match=r"parse|date|tuple"):
        parse_retry_after("soon", now)


@pytest.mark.unit
def test_inbound_budget_prefers_the_envoy_header_and_ignores_header_case() -> None:
    assert inbound_budget_s({"X-Envoy-Expected-Rq-Timeout-Ms": "1500"}) == 1.5
    assert inbound_budget_s({"grpc-timeout": "250m"}) == pytest.approx(0.25)
    both = {"grpc-timeout": "250m", "x-envoy-expected-rq-timeout-ms": "900"}
    assert inbound_budget_s(both) == pytest.approx(0.9)
    assert inbound_budget_s({}) is None


def _app(state: dict[str, Any]) -> Any:
    async def app(scope: Any, receive: Any, send: Any) -> None:
        state["ran"] = state.get("ran", 0) + 1
        try:
            if scope["path"] == "/hang":
                await anyio.Event().wait()
            await send({"type": "http.response.start", "status": 200, "headers": []})
            await send({"type": "http.response.body", "body": b"ok"})
        except BaseException:
            state["cancelled"] = True
            raise

    return app


def _client(app: Any) -> httpx.AsyncClient:
    return httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_middleware_cancels_a_handler_that_outlives_the_inbound_budget() -> None:
    state: dict[str, Any] = {}
    app = DeadlineMiddleware(_app(state), min_useful_s=0.001)
    async with _client(app) as client:
        with anyio.fail_after(5):
            resp = await client.get("/hang", headers={"x-envoy-expected-rq-timeout-ms": "20"})
    assert resp.status_code == 504
    assert resp.content == b"deadline exceeded"
    assert state["cancelled"] is True


@pytest.mark.unit
@pytest.mark.asyncio
async def test_middleware_sheds_a_request_whose_remaining_budget_is_below_the_floor() -> None:
    state: dict[str, Any] = {}
    async with _client(DeadlineMiddleware(_app(state), min_useful_s=0.05)) as client:
        resp = await client.get("/ok", headers={"grpc-timeout": "10m"})
    assert (resp.status_code, resp.content) == (504, b"budget exhausted")
    assert state.get("ran", 0) == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_middleware_reserve_is_subtracted_before_the_floor_check() -> None:
    headers = {"x-envoy-expected-rq-timeout-ms": "100"}
    state: dict[str, Any] = {}
    async with _client(DeadlineMiddleware(_app(state), 0.05, reserve_s=0.06)) as client:
        assert (await client.get("/ok", headers=headers)).status_code == 504
    assert state.get("ran", 0) == 0
    async with _client(DeadlineMiddleware(_app(state), 0.05, reserve_s=0.01)) as client:
        assert (await client.get("/ok", headers=headers)).status_code == 200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_middleware_passes_requests_without_a_budget_header() -> None:
    state: dict[str, Any] = {}
    async with _client(DeadlineMiddleware(_app(state))) as client:
        resp = await client.get("/ok")
    assert (resp.status_code, resp.content) == (200, b"ok")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_starlette_request_reports_disconnect_only_when_it_polls_receive() -> None:
    async def receive() -> dict[str, Any]:
        return {"type": "http.disconnect"}

    scope: dict[str, Any] = {"type": "http", "method": "GET", "path": "/", "headers": []}
    assert await Request(scope, receive).is_disconnected() is True


@pytest.mark.socket
@pytest.mark.asyncio
async def test_uvicorn_does_not_cancel_a_handler_when_the_client_disconnects() -> None:
    seen: dict[str, Any] = {}
    started = asyncio.Event()
    finished = asyncio.Event()

    async def app(scope: Any, receive: Any, send: Any) -> None:
        if scope["type"] != "http":
            return
        await receive()  # the (empty) request body
        started.set()
        await anyio.sleep(0.3)  # the client is long gone when this ends
        seen["finished"] = True
        seen["next_event"] = (await receive())["type"]
        finished.set()
        await send({"type": "http.response.start", "status": 200, "headers": []})
        await send({"type": "http.response.body", "body": b"late"})

    sock = socket.socket()
    sock.bind(("127.0.0.1", 0))
    port = sock.getsockname()[1]
    server = uvicorn.Server(uvicorn.Config(app, lifespan="off", log_level="warning"))
    task = asyncio.create_task(server.serve([sock]))
    try:
        with anyio.fail_after(10):
            while not server.started:  # noqa: ASYNC110 - uvicorn exposes no startup event
                await anyio.sleep(0.01)
            reader, writer = await asyncio.open_connection("127.0.0.1", port)
            writer.write(b"GET / HTTP/1.1\r\nHost: t\r\n\r\n")
            await writer.drain()
            await started.wait()
            writer.close()
            del reader
            await finished.wait()
    finally:
        server.should_exit = True
        await task
        sock.close()
    assert seen == {"finished": True, "next_event": "http.disconnect"}
