"""Streaming AI gateway lab: TPM admission, reconciliation, failover, cache, and disconnects."""

from __future__ import annotations

import asyncio
import json
from dataclasses import dataclass
from typing import TYPE_CHECKING

import httpx
import pytest
from starlette.requests import ClientDisconnect

from api_labs.f25_interview_drills_and_design_reviews.streaming_ai_gateway import (
    ChatMessage,
    Gateway,
    GatewayConfig,
    ProviderError,
    QuotaExceeded,
    ScriptedProvider,
    SemanticCache,
    TpmLimiter,
    Usage,
    cosine,
    create_app,
    embed,
    estimate_prompt_tokens,
    sse_event,
)

if TYPE_CHECKING:
    from fastapi import FastAPI

MODEL = "chat-large"
PROMPT = "hello world"  # 11 characters -> 3 estimated prompt tokens
TENANT_TPM = 6000  # 100 tokens per second


class FakeClock:
    def __init__(self) -> None:
        self.now = 1000.0

    def __call__(self) -> float:
        return self.now

    def advance(self, seconds: float) -> None:
        self.now += seconds


@dataclass
class Rig:
    gateway: Gateway
    app: FastAPI
    clock: FakeClock
    limiter: TpmLimiter

    def left(self, tenant: str = "acme") -> float:
        return self.limiter.available(tenant, MODEL)


def make_rig(
    providers: list[ScriptedProvider],
    *,
    cache: SemanticCache | None = None,
    tpm: int = TENANT_TPM,
    ttft: float = 0.05,
    threshold: int = 3,
) -> Rig:
    clock = FakeClock()
    limiter = TpmLimiter({"acme": tpm, "globex": tpm}, clock)
    gateway = Gateway(
        routes={MODEL: providers},
        limiter=limiter,
        cache=cache,
        clock=clock,
        config=GatewayConfig(ttft_deadline_s=ttft, default_max_tokens=256),
        breaker_threshold=threshold,
    )
    return Rig(gateway, create_app(gateway), clock, limiter)


def payload(
    prompt: str = PROMPT, *, max_tokens: int | None = 100, usage: bool = False, **extra: object
) -> dict[str, object]:
    body: dict[str, object] = {"model": MODEL, "messages": [{"role": "user", "content": prompt}]}
    if max_tokens is not None:
        body["max_tokens"] = max_tokens
    if usage:
        body["stream_options"] = {"include_usage": True}
    body.update(extra)
    return body


async def post(rig: Rig, body: dict[str, object], tenant: str | None = "acme") -> httpx.Response:
    headers = {"x-tenant-id": tenant} if tenant else {}
    transport = httpx.ASGITransport(app=rig.app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        return await client.post("/v1/chat/completions", json=body, headers=headers)


def parse_sse(raw: str) -> list[tuple[str, str]]:
    events: list[tuple[str, str]] = []
    for block in raw.split("\n\n"):
        if not block:
            continue
        name = "message"
        data: list[str] = []
        for line in block.split("\n"):
            if line.startswith(":"):
                continue
            field, _, value = line.partition(":")
            value = value.removeprefix(" ")
            if field == "event":
                name = value
            elif field == "data":
                data.append(value)
        events.append((name, "\n".join(data)))
    return events


def text_of(events: list[tuple[str, str]]) -> str:
    out = ""
    for name, data in events:
        if name == "message" and data != "[DONE]":
            for choice in json.loads(data)["choices"]:
                out += choice["delta"].get("content", "")
    return out


# --------------------------------------------------------------------------------------------
# Raw ASGI driver: httpx.ASGITransport buffers the whole body, so disconnects need a manual loop.
# --------------------------------------------------------------------------------------------


@dataclass
class AsgiRun:
    chunks: list[bytes]
    status: int | None
    sent_after_disconnect: int
    raised: str | None = None


async def run_asgi(
    rig: Rig,
    body: dict[str, object],
    *,
    spec_version: str = "2.3",
    disconnect_after: int | None = None,
    disconnect_immediately: bool = False,
) -> AsgiRun:
    raw = json.dumps(body).encode()
    disconnect = asyncio.Event()
    if disconnect_immediately:
        disconnect.set()
    sent_body = False
    run = AsgiRun([], None, 0)

    async def receive() -> dict[str, object]:
        nonlocal sent_body
        if not sent_body:
            sent_body = True
            return {"type": "http.request", "body": raw, "more_body": False}
        await disconnect.wait()
        return {"type": "http.disconnect"}

    async def send(message: dict[str, object]) -> None:
        if message["type"] == "http.response.start":
            run.status = int(str(message["status"]))
            return
        if disconnect.is_set() and spec_version == "2.4":
            run.sent_after_disconnect += 1
            raise OSError("client went away")
        data = message.get("body", b"")
        assert isinstance(data, bytes)
        if data:
            run.chunks.append(data)
            if disconnect_after is not None and len(run.chunks) == disconnect_after:
                disconnect.set()

    scope = {
        "type": "http",
        "asgi": {"version": "3.0", "spec_version": spec_version},
        "http_version": "1.1",
        "method": "POST",
        "scheme": "http",
        "path": "/v1/chat/completions",
        "raw_path": b"/v1/chat/completions",
        "root_path": "",
        "query_string": b"",
        "headers": [
            (b"content-type", b"application/json"),
            (b"x-tenant-id", b"acme"),
            (b"content-length", str(len(raw)).encode()),
        ],
        "client": ("127.0.0.1", 1),
        "server": ("test", 80),
    }
    try:
        await asyncio.wait_for(rig.app(scope, receive, send), timeout=5)  # type: ignore[arg-type]
    except ClientDisconnect as exc:
        run.raised = type(exc).__name__
    return run


# --------------------------------------------------------------------------------------------
# TPM admission and reconciliation
# --------------------------------------------------------------------------------------------


@pytest.mark.unit
def test_retry_after_is_exactly_the_time_the_bucket_needs_to_refill() -> None:
    clock = FakeClock()
    limiter = TpmLimiter({"acme": 600}, clock)  # 10 tokens per second
    limiter.reserve("acme", MODEL, 500)
    with pytest.raises(QuotaExceeded) as info:
        limiter.reserve("acme", MODEL, 200)  # level 100, needs 100 more -> 10 s
    assert info.value.retry_after == pytest.approx(10.0)
    clock.advance(10.0)
    limiter.reserve("acme", MODEL, 200)  # the advertised wait is honest


@pytest.mark.unit
def test_settle_refunds_the_unused_part_of_the_reservation() -> None:
    clock = FakeClock()
    limiter = TpmLimiter({"acme": 1000}, clock)
    reservation = limiter.reserve("acme", MODEL, 500)
    assert limiter.available("acme", MODEL) == pytest.approx(500)
    limiter.settle(reservation, 120)
    assert limiter.available("acme", MODEL) == pytest.approx(880)


@pytest.mark.unit
def test_settle_is_idempotent_so_a_double_finalize_cannot_double_refund() -> None:
    limiter = TpmLimiter({"acme": 600}, FakeClock())
    reservation = limiter.reserve("acme", MODEL, 500)
    assert limiter.settle(reservation, 100) is True
    assert limiter.settle(reservation, 100) is False
    assert limiter.available("acme", MODEL) == pytest.approx(500)  # not capped back to 600


@pytest.mark.unit
def test_overrun_becomes_bounded_debt_that_delays_the_next_request() -> None:
    clock = FakeClock()
    limiter = TpmLimiter({"acme": 600}, clock)  # 10 tokens per second
    reservation = limiter.reserve("acme", MODEL, 100)
    limiter.settle(reservation, 400)  # used 300 more than reserved: level 500 - 300 = 200 ... then
    assert limiter.available("acme", MODEL) == pytest.approx(200)
    limiter.settle(limiter.reserve("acme", MODEL, 200), 5000)  # absurd overrun
    assert limiter.available("acme", MODEL) == pytest.approx(-600)  # floor is one bucket of debt
    with pytest.raises(QuotaExceeded) as info:
        limiter.reserve("acme", MODEL, 100)
    assert info.value.retry_after == pytest.approx(70.0)  # (100 - (-600)) / 10


@pytest.mark.unit
def test_refund_never_pushes_the_bucket_above_capacity() -> None:
    clock = FakeClock()
    limiter = TpmLimiter({"acme": 600}, clock)
    reservation = limiter.reserve("acme", MODEL, 500)
    clock.advance(600)  # fully refilled while the stream was running
    limiter.settle(reservation, 0)
    assert limiter.available("acme", MODEL) == pytest.approx(600)


@pytest.mark.unit
def test_estimate_is_a_character_heuristic_with_a_floor_of_one() -> None:
    assert estimate_prompt_tokens([ChatMessage(role="user", content=PROMPT)]) == 3
    assert estimate_prompt_tokens([ChatMessage(role="user", content="")]) == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_stream_end_to_end_reconciles_provider_usage() -> None:
    provider = ScriptedProvider("primary", tokens=["Hel", "lo", " wor", "ld"])
    rig = make_rig([provider])
    response = await post(rig, payload(max_tokens=100))
    assert response.status_code == 200
    assert response.headers["content-type"].startswith("text/event-stream")
    assert response.headers["x-accel-buffering"] == "no"
    assert response.headers["x-ratelimit-remaining-tokens"] == str(TENANT_TPM - 103)
    events = parse_sse(response.text)
    assert text_of(events) == "Hello world"
    assert events[-1] == ("message", "[DONE]")
    # reserved 3 + 100, actually used 3 prompt + 4 completion
    assert rig.left() == pytest.approx(TENANT_TPM - 7)
    assert rig.gateway.sessions[0].charged == 7


@pytest.mark.unit
@pytest.mark.asyncio
async def test_usage_chunk_reaches_the_client_only_when_requested_but_billing_always_runs() -> None:
    quiet = make_rig([ScriptedProvider("p", tokens=["a", "b"])])
    loud = make_rig([ScriptedProvider("p", tokens=["a", "b"])])
    quiet_events = parse_sse((await post(quiet, payload())).text)
    loud_events = parse_sse((await post(loud, payload(usage=True))).text)
    assert not any('"usage"' in data for _, data in quiet_events)
    usage = [json.loads(d)["usage"] for _, d in loud_events if '"usage"' in d]
    assert usage == [{"prompt_tokens": 3, "completion_tokens": 2, "total_tokens": 5}]
    assert quiet.left() == pytest.approx(TENANT_TPM - 5)
    assert loud.left() == pytest.approx(TENANT_TPM - 5)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_missing_provider_usage_falls_back_to_counted_chunks() -> None:
    provider = ScriptedProvider("p", tokens=["a", "b", "c"], report_usage=False)
    rig = make_rig([provider])
    await post(rig, payload())
    assert rig.gateway.sessions[0].charged == 3 + 3  # estimate + three relayed chunks
    assert rig.left() == pytest.approx(TENANT_TPM - 6)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_over_quota_returns_429_with_honest_retry_after_and_never_calls_a_provider() -> None:
    provider = ScriptedProvider("p", tokens=["a"])
    rig = make_rig([provider], tpm=600)
    rig.limiter.reserve("acme", MODEL, 500)  # another in-flight request holds 500
    response = await post(rig, payload(max_tokens=197))  # 3 + 197 = 200, level is 100
    assert response.status_code == 429
    assert response.headers["retry-after"] == "10"
    assert response.headers["content-type"] == "application/problem+json"
    assert response.json()["type"].endswith("/tpm-quota-exceeded")
    assert provider.calls == 0
    rig.clock.advance(10)
    assert (await post(rig, payload(max_tokens=197))).status_code == 200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_reservation_larger_than_the_bucket_is_422_not_a_retryable_429() -> None:
    rig = make_rig([ScriptedProvider("p", tokens=["a"])], tpm=600)
    response = await post(rig, payload(max_tokens=10_000))
    assert response.status_code == 422
    assert "retry-after" not in response.headers


@pytest.mark.unit
@pytest.mark.asyncio
async def test_omitted_max_tokens_gets_the_default_and_the_provider_sees_the_cap() -> None:
    provider = ScriptedProvider("p", tokens=["a"])
    rig = make_rig([provider])
    response = await post(rig, payload(max_tokens=None))
    assert response.status_code == 200
    assert response.headers["x-ratelimit-remaining-tokens"] == str(TENANT_TPM - 3 - 256)
    assert provider.requests[0].max_tokens == 256


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unknown_tenant_is_rejected_before_any_reservation() -> None:
    provider = ScriptedProvider("p", tokens=["a"])
    rig = make_rig([provider])
    assert (await post(rig, payload(), tenant=None)).status_code == 401
    assert (await post(rig, payload(), tenant="mallory")).status_code == 401
    assert provider.calls == 0


# --------------------------------------------------------------------------------------------
# Failover
# --------------------------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_failure_before_the_first_token_fails_over_transparently_and_charges_once() -> None:
    primary = ScriptedProvider("primary", fail_before_first=ProviderError(529))
    secondary = ScriptedProvider("secondary", tokens=["ok"])
    rig = make_rig([primary, secondary])
    response = await post(rig, payload())
    assert response.status_code == 200
    assert response.headers["x-gateway-provider"] == "secondary"
    assert text_of(parse_sse(response.text)) == "ok"
    assert primary.calls == 1
    assert primary.closed == 1
    assert rig.left() == pytest.approx(TENANT_TPM - 4)  # one reservation, settled to 3 + 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_ttft_deadline_turns_a_silent_primary_into_failover() -> None:
    primary = ScriptedProvider("primary", stall_before_first=True)
    secondary = ScriptedProvider("secondary", tokens=["ok"])
    rig = make_rig([primary, secondary], ttft=0.05)
    response = await post(rig, payload())
    assert response.headers["x-gateway-provider"] == "secondary"
    assert primary.cancelled is True  # the stalled upstream call was cancelled, not abandoned


@pytest.mark.unit
@pytest.mark.asyncio
async def test_all_providers_failing_is_503_with_retry_after_and_a_full_refund() -> None:
    a = ScriptedProvider("a", fail_before_first=ProviderError(503))
    b = ScriptedProvider("b", fail_before_first=ProviderError(529, retry_after=7))
    rig = make_rig([a, b])
    response = await post(rig, payload())
    assert response.status_code == 503
    assert response.headers["retry-after"] == "7"
    assert rig.left() == pytest.approx(TENANT_TPM)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_non_retryable_upstream_4xx_does_not_fail_over() -> None:
    a = ScriptedProvider("a", fail_before_first=ProviderError(400))
    b = ScriptedProvider("b", tokens=["ok"])
    rig = make_rig([a, b])
    response = await post(rig, payload())
    assert response.status_code == 502
    assert b.calls == 0
    assert rig.left() == pytest.approx(TENANT_TPM)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_mid_stream_failure_is_an_sse_error_event_not_a_failover() -> None:
    primary = ScriptedProvider(
        "primary", tokens=["a", "b", "c", "d"], fail_after=(2, ProviderError(529))
    )
    secondary = ScriptedProvider("secondary", tokens=["SECOND"])
    rig = make_rig([primary, secondary])
    response = await post(rig, payload())
    assert response.status_code == 200  # the status line was committed with the first token
    events = parse_sse(response.text)
    assert text_of(events) == "ab"
    assert events[-1][0] == "error"
    assert json.loads(events[-1][1]) == {"error": {"type": "upstream_error", "status": 529}}
    assert ("message", "[DONE]") not in events  # absence of [DONE] is the truncation signal
    assert secondary.calls == 0
    assert rig.gateway.sessions[0].charged == 3 + 2  # no usage reported: estimate + relayed
    assert rig.left() == pytest.approx(TENANT_TPM - 5)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_circuit_breaker_skips_a_failing_provider_then_probes_after_cooldown() -> None:
    primary = ScriptedProvider("primary", fail_before_first=ProviderError(503))
    secondary = ScriptedProvider("secondary", tokens=["ok"])
    rig = make_rig([primary, secondary], threshold=3)
    for _ in range(3):
        await post(rig, payload())
    assert primary.calls == 3
    await post(rig, payload())
    assert primary.calls == 3  # open: skipped without a call
    rig.clock.advance(30)
    await post(rig, payload())
    assert primary.calls == 4  # one half-open probe
    await post(rig, payload())
    assert primary.calls == 4  # probe failed, open again


# --------------------------------------------------------------------------------------------
# Disconnects
# --------------------------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_disconnect_mid_stream_cancels_upstream_and_settles_counted_tokens() -> None:
    gate: asyncio.Queue[str | None] = asyncio.Queue()
    provider = ScriptedProvider("p", gate=gate)
    rig = make_rig([provider])
    for token in ("a", "b", "c"):
        gate.put_nowait(token)
    run = await run_asgi(rig, payload(max_tokens=100), disconnect_after=3)
    assert run.status == 200
    assert len(run.chunks) == 3
    assert provider.cancelled is True
    assert provider.closed == 1
    session = rig.gateway.sessions[0]
    assert session.charged == 3 + 3  # estimate + three relayed tokens; no usage was ever reported
    assert rig.left() == pytest.approx(TENANT_TPM - 6)  # the other 97 reserved tokens came back
    await session.finalize()  # a second finalize must not refund again
    assert rig.left() == pytest.approx(TENANT_TPM - 6)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_asgi_2_4_send_oserror_path_still_closes_upstream_and_settles() -> None:
    gate: asyncio.Queue[str | None] = asyncio.Queue()
    provider = ScriptedProvider("p", gate=gate)
    rig = make_rig([provider])
    for token in ("a", "b"):
        gate.put_nowait(token)
    task = asyncio.create_task(
        run_asgi(rig, payload(max_tokens=100), spec_version="2.4", disconnect_after=2)
    )
    for _ in range(50):  # let both chunks flow, then the generator waits on the gate
        await asyncio.sleep(0)
    assert not task.done()  # on the 2.4 path nothing notices the disconnect until the next write
    gate.put_nowait("c")  # the next write fails with OSError
    run = await task
    assert run.sent_after_disconnect == 1
    assert run.raised == "ClientDisconnect"  # Starlette converts the OSError and re-raises
    assert provider.closed == 1
    assert rig.gateway.sessions[0].charged == 3 + 3
    assert rig.left() == pytest.approx(TENANT_TPM - 6)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_disconnect_while_waiting_for_the_first_token_cancels_the_upstream_call() -> None:
    provider = ScriptedProvider("p", stall_before_first=True)
    rig = make_rig([provider], ttft=30.0)
    run = await run_asgi(rig, payload(), disconnect_immediately=True)
    assert run.status == 499
    assert provider.cancelled is True
    assert provider.closed == 1
    assert rig.left() == pytest.approx(TENANT_TPM)  # the whole reservation was released


# --------------------------------------------------------------------------------------------
# SSE framing
# --------------------------------------------------------------------------------------------


@pytest.mark.unit
def test_sse_data_with_line_breaks_cannot_forge_an_event() -> None:
    forged = "hi\n\nevent: error\ndata: pwned"
    frame = sse_event(forged)
    assert frame == b"data: hi\ndata: \ndata: event: error\ndata: data: pwned\n\n"
    assert len(parse_sse(frame.decode())) == 1
    assert sse_event("a\r\nb\rc").count(b"data: ") == 3


@pytest.mark.unit
def test_sse_event_name_with_a_line_break_is_refused() -> None:
    with pytest.raises(ValueError, match="line break"):
        sse_event("x", event="error\ndata: forged")


# --------------------------------------------------------------------------------------------
# Semantic cache
# --------------------------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_semantic_hit_skips_the_provider_and_costs_no_tokens() -> None:
    provider = ScriptedProvider("p", tokens=["Paris"])
    rig = make_rig([provider], cache=SemanticCache(threshold=0.9))
    first = await post(rig, payload("what is the capital of france"))
    assert first.headers["x-gateway-cache"] == "miss"
    second = await post(rig, payload("what is the capital of france please"))
    assert second.headers["x-gateway-cache"] == "hit"
    assert text_of(parse_sse(second.text)) == "Paris"
    assert provider.calls == 1
    assert rig.left() == pytest.approx(TENANT_TPM - (8 + 1))  # only the first request was charged


@pytest.mark.unit
@pytest.mark.asyncio
async def test_cache_is_partitioned_by_tenant() -> None:
    provider = ScriptedProvider("p", tokens=["secret-answer"])
    rig = make_rig([provider], cache=SemanticCache(threshold=0.9))
    await post(rig, payload("what is my balance"), tenant="acme")
    other = await post(rig, payload("what is my balance"), tenant="globex")
    assert other.headers["x-gateway-cache"] == "miss"
    assert provider.calls == 2


@pytest.mark.unit
@pytest.mark.asyncio
async def test_partial_or_failed_streams_are_never_cached() -> None:
    flaky = ScriptedProvider("p", tokens=["a", "b", "c"], fail_after=(1, ProviderError(529)))
    rig = make_rig([flaky], cache=SemanticCache(threshold=0.9))
    await post(rig, payload("explain tcp slow start"))
    again = await post(rig, payload("explain tcp slow start"))
    assert again.headers["x-gateway-cache"] == "miss"
    assert flaky.calls == 2


@pytest.mark.unit
@pytest.mark.asyncio
async def test_sampling_requests_bypass_the_cache() -> None:
    provider = ScriptedProvider("p", tokens=["x"])
    rig = make_rig([provider], cache=SemanticCache(threshold=0.9))
    await post(rig, payload("write a poem", temperature=0.9))
    again = await post(rig, payload("write a poem", temperature=0.9))
    assert again.headers["x-gateway-cache"] == "miss"
    assert provider.calls == 2


@pytest.mark.unit
def test_similarity_threshold_decides_whether_100_and_900_dollars_are_the_same_question() -> None:
    a, b = "transfer 100 dollars to alice", "transfer 900 dollars to alice"
    score = cosine(embed(a), embed(b))
    assert score == pytest.approx(0.8)  # 4 of 5 words shared
    scope = ("acme", MODEL, "0.0", "s")
    for threshold, expect_hit in ((0.75, True), (0.95, False)):
        cache = SemanticCache(threshold)
        cache.store(scope, a, ["done"], usage=Usage(1, 1))
        assert (cache.lookup(scope, b) is not None) is expect_hit
