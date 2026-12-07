"""Tests for timeout taxonomy, httpx timeout dimensions, and deadline propagation."""

from __future__ import annotations

import asyncio
import time
from typing import TYPE_CHECKING, Any

import httpx
import pytest
from starlette.applications import Starlette
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from api_labs.f16_resilience_rate_limiting_and_idempotency.timeout_propagation import (
    DEADLINE_HEADER,
    ENVOY_EXPECTED_TIMEOUT_HEADER,
    Deadline,
    DeadlineAwareTransport,
    DeadlineExceeded,
    DeadlineMiddleware,
    clamp_timeout,
    get_current_deadline,
    is_timeout_retryable,
    parse_deadline_header,
    parse_grpc_timeout,
    reset_current_deadline,
    set_current_deadline,
)

if TYPE_CHECKING:
    from collections.abc import AsyncIterator

    from starlette.requests import Request

# Wall-clock or CPU-parallelism assertions: the gate runs this module after the parallel phase.
pytestmark = pytest.mark.serial


@pytest.mark.unit
def test_httpx_timeout_taxonomy_and_defaults() -> None:
    """Verify httpx 0.28.1 timeout dimensions, defaults, and tuple unpacking."""
    default_timeout = httpx.Timeout(5.0)
    assert default_timeout.connect == 5.0
    assert default_timeout.read == 5.0
    assert default_timeout.write == 5.0
    assert default_timeout.pool == 5.0

    explicit = httpx.Timeout(connect=1.0, read=2.0, write=3.0, pool=4.0)
    assert explicit.as_dict() == {
        "connect": 1.0,
        "read": 2.0,
        "write": 3.0,
        "pool": 4.0,
    }

    from_tuple = httpx.Timeout((1.5, 2.5, 3.5, 4.5))
    assert from_tuple.connect == 1.5
    assert from_tuple.read == 2.5
    assert from_tuple.write == 3.5
    assert from_tuple.pool == 4.5

    none_timeout = httpx.Timeout(None)
    assert none_timeout.connect is None
    assert none_timeout.read is None
    assert none_timeout.write is None
    assert none_timeout.pool is None


@pytest.mark.unit
def test_clamp_timeout_matrix() -> None:
    """Verify timeout clamping preserves tighter bounds and clamps unbounded phases."""
    remaining = 1.25

    clamped_float = clamp_timeout(5.0, remaining)
    assert clamped_float.connect == 1.25
    assert clamped_float.read == 1.25

    clamped_none = clamp_timeout(None, remaining)
    assert clamped_none.connect == 1.25
    assert clamped_none.read == 1.25
    assert clamped_none.write == 1.25
    assert clamped_none.pool == 1.25

    mixed = httpx.Timeout(connect=0.5, read=10.0, write=None, pool=2.0)
    clamped_mixed = clamp_timeout(mixed, remaining)
    assert clamped_mixed.connect == 0.5  # preserved tighter bound
    assert clamped_mixed.read == 1.25  # clamped from 10.0
    assert clamped_mixed.write == 1.25  # clamped from None
    assert clamped_mixed.pool == 1.25  # clamped from 2.0


@pytest.mark.unit
def test_deadline_header_parsing() -> None:
    """Verify parsing of standard, Envoy, and gRPC timeout headers."""
    assert parse_deadline_header({DEADLINE_HEADER: "250.5"}) == 250.5
    assert parse_deadline_header({ENVOY_EXPECTED_TIMEOUT_HEADER: "180"}) == 180.0
    assert parse_deadline_header({"grpc-timeout": "500m"}) == 500.0
    assert parse_deadline_header({"grpc-timeout": "2S"}) == 2000.0
    assert parse_deadline_header({"grpc-timeout": "1M"}) == 60000.0
    assert parse_deadline_header({"grpc-timeout": "1H"}) == 3600000.0
    assert parse_deadline_header({"grpc-timeout": "1000u"}) == 1.0

    assert parse_grpc_timeout("invalid") is None
    assert parse_grpc_timeout("") is None
    # PROTOCOL-HTTP2.md grammar: 1 to 8 ASCII digits, integer only, one unit letter
    assert parse_grpc_timeout("99999999S") == 99999999000.0
    assert parse_grpc_timeout("100000000S") is None
    assert parse_grpc_timeout("1.5S") is None
    assert parse_grpc_timeout("-5S") is None
    assert parse_grpc_timeout("5s") is None
    # Non-finite budgets are treated as absent instead of poisoning the deadline
    assert parse_deadline_header({DEADLINE_HEADER: "inf"}) is None
    assert parse_deadline_header({DEADLINE_HEADER: "nan"}) is None
    assert parse_deadline_header({DEADLINE_HEADER: "1e999"}) is None
    assert parse_deadline_header({"x-other": "123"}) is None
    assert parse_deadline_header({DEADLINE_HEADER: "not-a-number"}) is None


@pytest.mark.unit
@pytest.mark.asyncio
async def test_deadline_middleware_inbound_budget() -> None:
    """Verify DeadlineMiddleware extracts budget and manages ContextVar lifecycle."""

    async def endpoint(request: Request) -> Response:
        deadline = get_current_deadline()
        assert deadline is not None
        rem = deadline.remaining_ms()
        return JSONResponse({"remaining_ms": rem})

    app = Starlette(routes=[Route("/api/data", endpoint)])
    wrapped_app = DeadlineMiddleware(app)

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=wrapped_app),
        base_url="http://testserver",
    ) as client:
        resp = await client.get("/api/data", headers={DEADLINE_HEADER: "500"})
        assert resp.status_code == 200
        data = resp.json()
        assert 0 < data["remaining_ms"] <= 500

    # Ensure context was cleaned up after request finished
    assert get_current_deadline() is None


@pytest.mark.unit
@pytest.mark.asyncio
async def test_deadline_middleware_exhausted_budget_short_circuit() -> None:
    """Verify DeadlineMiddleware short-circuits with 504 if inbound budget is <= 0."""
    app_invoked = False

    async def endpoint(request: Request) -> Response:
        nonlocal app_invoked
        app_invoked = True
        return JSONResponse({"ok": True})

    app = Starlette(routes=[Route("/api/data", endpoint)])
    wrapped_app = DeadlineMiddleware(app)

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=wrapped_app),
        base_url="http://testserver",
    ) as client:
        resp = await client.get("/api/data", headers={DEADLINE_HEADER: "0"})
        assert resp.status_code == 504
        assert resp.headers["x-deadline-exceeded"] == "true"
        assert not app_invoked

        # Also verify negative budget
        resp_neg = await client.get("/api/data", headers={DEADLINE_HEADER: "-50"})
        assert resp_neg.status_code == 504
        assert not app_invoked


@pytest.mark.unit
@pytest.mark.asyncio
async def test_deadline_aware_transport_clamping_and_propagation() -> None:
    """Verify transport wrapper clamps extensions and injects remaining budget."""
    captured_request: dict[str, Any] = {}

    class MockTransport(httpx.AsyncBaseTransport):
        async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
            captured_request["headers"] = dict(request.headers)
            captured_request["extensions"] = dict(request.extensions)
            return httpx.Response(200, json={"status": "ok"}, request=request)

    inner = MockTransport()
    deadline_transport = DeadlineAwareTransport(inner, transit_buffer_ms=10.0)

    token = set_current_deadline(Deadline.from_timeout_ms(300.0))
    try:
        async with httpx.AsyncClient(
            transport=deadline_transport, base_url="http://mock"
        ) as client:
            resp = await client.get("/downstream", timeout=httpx.Timeout(10.0))
            assert resp.status_code == 200

            outbound_header = captured_request["headers"].get(DEADLINE_HEADER)
            assert outbound_header is not None
            outbound_ms = int(outbound_header)
            # Budget was ~300ms minus 10ms transit buffer
            assert 200 <= outbound_ms <= 295

            # Extensions timeout should be clamped to ~0.3s instead of 10.0s
            timeouts = captured_request["extensions"]["timeout"]
            assert timeouts["connect"] <= 0.35
            assert timeouts["read"] <= 0.35
    finally:
        reset_current_deadline(token)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_deadline_exceeded_before_dispatch() -> None:
    """Verify transport raises TimeoutException immediately if deadline already expired."""
    inner_invoked = False

    class MockTransport(httpx.AsyncBaseTransport):
        async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
            nonlocal inner_invoked
            inner_invoked = True
            return httpx.Response(200, request=request)

    deadline_transport = DeadlineAwareTransport(MockTransport())

    # Set an already expired deadline
    expired_deadline = Deadline(expires_at=0.0)
    token = set_current_deadline(expired_deadline)
    try:
        async with httpx.AsyncClient(
            transport=deadline_transport, base_url="http://mock"
        ) as client:
            with pytest.raises(DeadlineExceeded) as exc_info:
                await client.get("/downstream")
            assert "exceeded before dispatch" in str(exc_info.value)
            assert not inner_invoked
    finally:
        reset_current_deadline(token)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_slowloris_trickle_guard() -> None:
    """Verify total deadline wrapper catches Slowloris streams where individual chunks are fast."""

    class TrickleTransport(httpx.AsyncBaseTransport):
        async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
            # Simulate a slow server that delays longer than total deadline
            await asyncio.sleep(0.15)
            return httpx.Response(200, content=b"done", request=request)

    # Allow only 50ms deadline
    short_deadline = Deadline.from_timeout_ms(50.0)
    token = set_current_deadline(short_deadline)
    deadline_transport = DeadlineAwareTransport(TrickleTransport())

    try:
        async with httpx.AsyncClient(
            transport=deadline_transport, base_url="http://trickle"
        ) as client:
            with pytest.raises(DeadlineExceeded) as exc_info:
                await client.get("/trickle", timeout=httpx.Timeout(1.0))
            assert "Overall request deadline" in str(exc_info.value)
    finally:
        reset_current_deadline(token)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_multi_hop_end_to_end_propagation() -> None:
    """Simulate a 3-tier microservice call graph with deadline budget propagation."""

    # Tier 2 Service: expects deadline, echoes remaining budget
    async def downstream_endpoint(request: Request) -> Response:
        rem = get_current_deadline()
        return JSONResponse({"downstream_remaining_ms": rem.remaining_ms() if rem else None})

    tier2_app = Starlette(routes=[Route("/data", downstream_endpoint)])
    tier2_wrapped = DeadlineMiddleware(tier2_app)

    # Tier 1 Service: receives incoming request, forwards to Tier 2
    async def gateway_endpoint(request: Request) -> Response:
        tier2_transport = DeadlineAwareTransport(
            httpx.ASGITransport(app=tier2_wrapped),
            transit_buffer_ms=5.0,
        )
        async with httpx.AsyncClient(
            transport=tier2_transport,
            base_url="http://tier2",
        ) as t2_client:
            res = await t2_client.get("/data", timeout=httpx.Timeout(5.0))
            return JSONResponse(res.json())

    tier1_app = Starlette(routes=[Route("/gateway", gateway_endpoint)])
    tier1_wrapped = DeadlineMiddleware(tier1_app)

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=tier1_wrapped),
        base_url="http://gateway",
    ) as gateway_client:
        # Client initiates with 400ms budget
        resp = await gateway_client.get("/gateway", headers={DEADLINE_HEADER: "400"})
        assert resp.status_code == 200
        data = resp.json()
        downstream_rem = data["downstream_remaining_ms"]
        assert downstream_rem is not None
        # Only the outbound transport subtracts the 5 ms transit buffer (400 - 5 = 395 or less)
        assert 300 <= downstream_rem <= 395


@pytest.mark.unit
def test_is_timeout_retryable_classification() -> None:
    """Verify retry safety classification for idempotent vs non-idempotent operations."""
    dummy_req = httpx.Request("POST", "http://example.com")

    conn_err = httpx.ConnectTimeout("Connect timed out", request=dummy_req)
    pool_err = httpx.PoolTimeout("Pool timed out", request=dummy_req)
    read_err = httpx.ReadTimeout("Read timed out", request=dummy_req)
    write_err = httpx.WriteTimeout("Write timed out", request=dummy_req)

    # Connect and Pool errors are ALWAYS safe to retry because no request bytes reached server
    assert is_timeout_retryable(conn_err, "POST") is True
    assert is_timeout_retryable(conn_err, "GET") is True
    assert is_timeout_retryable(pool_err, "POST") is True
    assert is_timeout_retryable(pool_err, "DELETE") is True

    # Read and Write errors on idempotent methods (GET, PUT, DELETE) are safe
    assert is_timeout_retryable(read_err, "GET") is True
    assert is_timeout_retryable(read_err, "PUT") is True
    assert is_timeout_retryable(write_err, "DELETE") is True

    # Read/Write errors on non-idempotent methods without idempotency key are unsafe
    assert is_timeout_retryable(read_err, "POST", has_idempotency_key=False) is False
    assert is_timeout_retryable(write_err, "PATCH", has_idempotency_key=False) is False

    # With an idempotency key, retrying POST or PATCH on timeout IS safe
    assert is_timeout_retryable(read_err, "POST", has_idempotency_key=True) is True
    assert is_timeout_retryable(write_err, "PATCH", has_idempotency_key=True) is True

    # An exhausted overall budget is never retryable, whatever the method or key
    spent = DeadlineExceeded("budget spent", request=dummy_req)
    assert isinstance(spent, httpx.TimeoutException)
    assert is_timeout_retryable(spent, "GET") is False
    assert is_timeout_retryable(spent, "POST", has_idempotency_key=True) is False


@pytest.mark.unit
@pytest.mark.asyncio
async def test_deadline_middleware_caps_untrusted_budget() -> None:
    """Verify max_deadline_ms caps a huge inbound budget and 'inf' falls back to the default."""

    async def endpoint(request: Request) -> Response:
        deadline = get_current_deadline()
        assert deadline is not None
        return JSONResponse({"remaining_ms": deadline.remaining_ms()})

    app = Starlette(routes=[Route("/api/data", endpoint)])
    wrapped_app = DeadlineMiddleware(app, default_deadline_ms=200.0, max_deadline_ms=1000.0)

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=wrapped_app),
        base_url="http://testserver",
    ) as client:
        huge = await client.get("/api/data", headers={DEADLINE_HEADER: "99999999"})
        assert 900 <= huge.json()["remaining_ms"] <= 1000

        infinite = await client.get("/api/data", headers={DEADLINE_HEADER: "inf"})
        assert 100 <= infinite.json()["remaining_ms"] <= 200


class _TrickleBody(httpx.AsyncByteStream):
    """Body that yields one byte per gap; each gap is far below any read timeout."""

    def __init__(self, chunks: int, gap_seconds: float) -> None:
        self._chunks = chunks
        self._gap = gap_seconds

    async def __aiter__(self) -> AsyncIterator[bytes]:
        for _ in range(self._chunks):
            await asyncio.sleep(self._gap)
            yield b"x"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_deadline_bounds_trickled_response_body() -> None:
    """Verify the deadline still applies after headers, while httpx reads the body."""

    class TrickleBodyTransport(httpx.AsyncBaseTransport):
        async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
            # Headers return at once; the body then trickles for 10 x 30 ms = 300 ms
            return httpx.Response(200, stream=_TrickleBody(10, 0.03), request=request)

    deadline_transport = DeadlineAwareTransport(TrickleBodyTransport())
    async with httpx.AsyncClient(transport=deadline_transport, base_url="http://t") as client:
        token = set_current_deadline(Deadline.from_timeout_ms(100.0))
        try:
            with pytest.raises(DeadlineExceeded) as exc_info:
                await client.get("/body", timeout=httpx.Timeout(1.0))
            assert "while reading body" in str(exc_info.value)
        finally:
            reset_current_deadline(token)

        # Control: with enough budget the same trickled body completes intact
        token = set_current_deadline(Deadline.from_timeout_ms(2000.0))
        try:
            resp = await client.get("/body", timeout=httpx.Timeout(1.0))
            assert resp.content == b"x" * 10
        finally:
            reset_current_deadline(token)


@pytest.mark.socket
@pytest.mark.asyncio
async def test_real_socket_read_timeout_is_idle_not_total() -> None:
    """Over a real loopback socket, httpcore's read timeout resets on every chunk."""

    async def trickle_server(reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        try:
            await reader.readuntil(b"\r\n\r\n")
            writer.write(b"HTTP/1.1 200 OK\r\nContent-Length: 10\r\n\r\n")
            await writer.drain()
            for _ in range(10):
                await asyncio.sleep(0.05)
                writer.write(b"x")
                await writer.drain()
        except (ConnectionError, asyncio.IncompleteReadError):
            pass
        finally:
            writer.close()

    server = await asyncio.start_server(trickle_server, "127.0.0.1", 0)
    port = server.sockets[0].getsockname()[1]
    url = f"http://127.0.0.1:{port}/"
    try:
        # 1. read=0.2 s never fires: every 50 ms gap resets the idle timer
        async with httpx.AsyncClient(timeout=httpx.Timeout(5.0, read=0.2)) as client:
            started = time.monotonic()
            resp = await client.get(url)
            elapsed = time.monotonic() - started
        assert resp.content == b"x" * 10
        assert elapsed > 0.4  # total transfer took 2x longer than the read timeout

        # 2. The same server under a 200 ms overall deadline fails mid-body
        transport = DeadlineAwareTransport(httpx.AsyncHTTPTransport())
        async with httpx.AsyncClient(
            transport=transport, timeout=httpx.Timeout(5.0, read=0.2)
        ) as client:
            token = set_current_deadline(Deadline.from_timeout_ms(200.0))
            try:
                with pytest.raises(DeadlineExceeded) as exc_info:
                    await client.get(url)
                assert "while reading body" in str(exc_info.value)
            finally:
                reset_current_deadline(token)
    finally:
        server.close()
        await server.wait_closed()
