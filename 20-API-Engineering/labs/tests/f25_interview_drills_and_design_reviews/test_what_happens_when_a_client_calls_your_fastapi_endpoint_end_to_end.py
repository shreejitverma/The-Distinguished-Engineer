"""Lab for: What Happens When a Client Calls Your FastAPI Endpoint, End to End."""

from __future__ import annotations

import asyncio
import importlib
import inspect
import socket
import sys
from typing import Any

import pytest
import uvloop
from uvicorn.config import HTTP_PROTOCOLS, Config

from api_labs.f25_interview_drills_and_design_reviews import request_life_trace as rlt

asyncpg: Any = importlib.import_module("asyncpg")
BODY = b'{"sku":"A-1","qty":3}'
EXPECTED_TRACE = [
    "asgi.scope POST /orders/42 http/1.1 query='dry_run=true'",
    "middleware.outer.enter",
    "middleware.inner.enter",
    "asgi.receive http.request body=21 more=False",
    "starlette.Request.json json.loads (CPython json module)",
    "dependency.get_db.setup",
    "dependency.current_tenant",
    "fastapi.ModelField.validate loc=('path', 'customer_id') input=str",
    "fastapi.ModelField.validate loc=('query', 'dry_run') input=str",
    "fastapi.ModelField.validate loc=('body',) input=dict",
    "endpoint customer_id=42 order=OrderIn(sku='A-1', qty=3) tenant=tenant-a dry_run=True",
    "db.fetchrow args=('A-1', 3)",
    "db.wire Parse+Describe+Flush (round trip 1)",
    "db.wire Bind+Execute+Sync (round trip)",
    "fastapi.ModelField.validate loc=('response',) input=dict",
    "fastapi.ModelField.serialize_json value=OrderOut",
    "asgi.send http.response.start status=201",
    "asgi.send http.response.body body=28 more=False",
    "dependency.get_db.teardown",
    "middleware.inner.exit",
    "middleware.outer.exit",
]


def http1_request(body: bytes = BODY, path: str = "/orders/42?dry_run=true") -> bytes:
    exchange = rlt.h2_request("POST", path, "api.example.test", body)
    return rlt.h2_to_http11(exchange.request_headers, exchange.request_body)


async def run_through_uvicorn(stack: rlt.Stack, request: bytes) -> bytes:
    with rlt.spy_on_parsing(stack.trace):
        return await rlt.serve_bytes(stack.entry, request)


# --- Layer 1: DNS (RFC 1035 Section 4.1) ---------------------------------------------------------


@pytest.mark.unit
def test_dns_query_matches_rfc1035_byte_layout() -> None:
    wire = rlt.dns_query("api.example.test", rlt.QTYPE_A, 0x1234)
    expected = (
        b"\x12\x34"  # ID
        b"\x01\x00"  # QR=0 OPCODE=0 AA=0 TC=0 RD=1 RA=0 Z=0 RCODE=0
        b"\x00\x01\x00\x00\x00\x00\x00\x00"  # QDCOUNT=1, ANCOUNT=NSCOUNT=ARCOUNT=0
        b"\x03api\x07example\x04test\x00"  # QNAME
        b"\x00\x01"  # QTYPE=A
        b"\x00\x01"  # QCLASS=IN
    )
    assert wire == expected
    header = rlt.parse_dns_header(wire)
    assert (header.is_response, header.opcode, header.recursion_desired) == (False, 0, True)


@pytest.mark.unit
def test_dns_label_longer_than_63_octets_is_rejected() -> None:
    assert rlt.encode_qname("a" * 63 + ".test").startswith(bytes([63]))
    with pytest.raises(ValueError, match=r"outside 1\.\.63"):
        rlt.encode_qname("a" * 64 + ".test")


# --- Layer 2: TLS 1.3 and ALPN -------------------------------------------------------------------


@pytest.fixture(scope="module")
def credentials() -> tuple[bytes, bytes]:
    return rlt.make_self_signed_certificate()


@pytest.mark.unit
def test_tls13_full_handshake_is_one_round_trip_and_selects_h2(
    credentials: tuple[bytes, bytes],
) -> None:
    outcome = rlt.tls13_handshake(["h2", "http/1.1"], ["h2", "http/1.1"], *credentials)
    assert outcome.version == "TLSv1.3"
    assert outcome.cipher in {
        "TLS_AES_128_GCM_SHA256",
        "TLS_AES_256_GCM_SHA384",
        "TLS_CHACHA20_POLY1305_SHA256",
    }
    assert outcome.alpn == "h2"
    # ClientHello, ServerHello..Finished, client Finished: one RTT (RFC 9846 Section 2).
    assert outcome.directions[:3] == ["c->s", "s->c", "c->s"]


@pytest.mark.unit
def test_client_hello_carries_sni_alpn_and_tls13_extensions(
    credentials: tuple[bytes, bytes],
) -> None:
    hello = rlt.tls13_handshake(["h2", "http/1.1"], ["h2"], *credentials).client_hello
    assert hello.record_type == 0x16  # handshake
    assert hello.record_legacy_version == 0x0301  # RFC 9846 Section 5.1: MAY be 0x0301
    assert hello.legacy_version == 0x0303  # RFC 9846 Section 4.2.2: always 0x0303
    assert hello.session_id_length == 32  # middlebox compatibility mode (RFC 9846 Appendix E.4)
    assert hello.sni == rlt.SERVER_NAME
    assert hello.alpn == ["h2", "http/1.1"]
    assert 0x1301 in hello.cipher_suites  # TLS_AES_128_GCM_SHA256, mandatory (RFC 9846 Section 9.1)
    assert {rlt.EXT_SUPPORTED_VERSIONS, rlt.EXT_KEY_SHARE} <= set(hello.extensions)
    assert 29 in hello.key_share_groups  # x25519 (RFC 9846 Section 4.3.7)


@pytest.mark.unit
def test_alpn_falls_back_to_http11_when_server_lacks_h2(credentials: tuple[bytes, bytes]) -> None:
    outcome = rlt.tls13_handshake(["h2", "http/1.1"], ["http/1.1"], *credentials)
    assert outcome.alpn == "http/1.1"


@pytest.mark.unit
def test_alpn_without_overlap_completes_without_protocol_in_python_ssl(
    credentials: tuple[bytes, bytes],
) -> None:
    # RFC 7301 Section 3.2 says the server SHALL send a fatal no_application_protocol alert;
    # CPython's ssl module over OpenSSL instead completes the handshake with no ALPN result.
    outcome = rlt.tls13_handshake(["h2"], ["http/1.1"], *credentials)
    assert outcome.version == "TLSv1.3"
    assert outcome.alpn is None


# --- Layer 3: HTTP/2 frames and the edge hop -----------------------------------------------------


@pytest.mark.unit
def test_h2_client_stream_is_preface_settings_headers_data() -> None:
    exchange = rlt.h2_request("POST", "/orders/42", "api.example.test", BODY)
    assert exchange.client_bytes.startswith(rlt.H2_PREFACE)
    frames = rlt.split_h2_frames(exchange.client_bytes)
    assert [(name, stream) for name, _, stream, _ in frames] == [
        ("SETTINGS", 0),
        ("HEADERS", 1),
        ("DATA", 1),
    ]
    assert frames[1][1] == ("END_HEADERS",)  # no END_STREAM: a body follows
    assert frames[2][1] == ("END_STREAM",)
    assert frames[2][3] == len(BODY)
    assert exchange.server_events == [
        "RemoteSettingsChanged",
        "RequestReceived",
        "DataReceived",
        "StreamEnded",
    ]


@pytest.mark.unit
def test_hpack_encodes_method_and_scheme_as_single_static_table_bytes() -> None:
    exchange = rlt.h2_request("POST", "/orders/42", "api.example.test", BODY)
    settings_len = rlt.split_h2_frames(exchange.client_bytes)[0][3]
    headers_payload_start = len(rlt.H2_PREFACE) + 9 + settings_len + 9
    # RFC 7541 Section 6.1: 1xxxxxxx is an indexed field; Appendix A: 3 is ":method POST", 7 is
    # ":scheme https".
    assert exchange.client_bytes[headers_payload_start : headers_payload_start + 2] == b"\x83\x87"


@pytest.mark.unit
def test_edge_proxy_rewrites_authority_to_host_and_drops_pseudo_headers() -> None:
    exchange = rlt.h2_request("GET", "/orders/42?dry_run=true", "api.example.test")
    upstream = rlt.h2_to_http11(exchange.request_headers, exchange.request_body)
    assert upstream.startswith(
        b"GET /orders/42?dry_run=true HTTP/1.1\r\nHost: api.example.test\r\n"
    )
    assert b"\r\n:" not in upstream


# --- Layer 4: event loop readiness ---------------------------------------------------------------


@pytest.mark.unit
def test_default_selector_matches_the_platform_readiness_api() -> None:
    expected = {"linux": "EpollSelector", "darwin": "KqueueSelector"}
    assert rlt.default_selector_name() == expected[sys.platform]


@pytest.mark.socket
def test_asyncio_and_uvloop_both_wake_on_readable_socket_but_only_asyncio_has_a_selector() -> None:
    def wake(loop: asyncio.AbstractEventLoop) -> bytes:
        left, right = socket.socketpair()
        left.setblocking(False)
        received: list[bytes] = []
        done = loop.create_future()

        def on_readable() -> None:
            received.append(left.recv(8))
            loop.remove_reader(left)
            done.set_result(None)

        try:
            loop.add_reader(left, on_readable)
            right.send(b"ping")
            loop.run_until_complete(done)
        finally:
            left.close()
            right.close()
        return b"".join(received)

    asyncio_loop = asyncio.new_event_loop()
    uv_loop = uvloop.new_event_loop()
    try:
        assert wake(asyncio_loop) == b"ping"
        assert wake(uv_loop) == b"ping"
        assert type(asyncio_loop._selector).__name__ == rlt.default_selector_name()  # type: ignore[attr-defined]
        assert not hasattr(uv_loop, "_selector")  # libuv owns the poller, not selectors
    finally:
        asyncio_loop.close()
        uv_loop.close()


# --- Layer 5: Uvicorn and httptools --------------------------------------------------------------


@pytest.mark.unit
def test_httptools_fires_callbacks_in_wire_order() -> None:
    events = rlt.httptools_events(http1_request())
    assert events[0] == "on_message_begin"
    assert events[1] == "on_url /orders/42?dry_run=true"
    assert events[2:5] == ["on_header host", "on_header content-type", "on_header content-length"]
    assert events[5:] == ["on_headers_complete", "on_body 21", "on_message_complete"]


@pytest.mark.unit
def test_uvicorn_selects_httptools_and_needs_zttp_for_http2() -> None:
    assert set(HTTP_PROTOCOLS) == {"auto", "h11", "httptools", "zttp"}
    with pytest.raises(ValueError, match="HTTP/2 requires the `zttp` HTTP protocol"):
        Config(app="x:y", http="httptools", http2=True).load()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_http2_connection_preface_is_a_400_for_the_http11_protocol() -> None:
    stack = rlt.build_stack()
    wire = await rlt.serve_bytes(
        stack.entry, rlt.H2_PREFACE + b"\x00\x00\x00\x04\x00\x00\x00\x00\x00"
    )
    status, headers, body = rlt.parse_http1_response(wire)
    assert status == 400
    assert headers["connection"] == "close"
    assert body == b"Invalid HTTP request received."
    assert stack.trace.events == []  # the app was never reached


# --- Layers 6-9: the full path -------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_one_request_produces_this_exact_event_sequence_across_all_layers() -> None:
    stack = rlt.build_stack()
    wire = await run_through_uvicorn(stack, http1_request())
    status, headers, body = rlt.parse_http1_response(wire)
    assert (status, body) == (201, b'{"id":7,"sku":"A-1","qty":3}')
    assert headers["content-type"] == "application/json"
    assert headers["content-length"] == "28"
    assert "connection" not in headers  # HTTP/1.1 default is persistent (RFC 9112 Section 9.3)
    assert stack.trace.events == EXPECTED_TRACE


@pytest.mark.unit
def test_middleware_stack_nests_user_middleware_between_error_handlers_and_router() -> None:
    stack = rlt.build_stack()
    assert rlt.middleware_chain(stack.app) == [
        "ServerErrorMiddleware",
        "ExceptionTelemetryMiddleware",
        "NamedMiddleware",
        "NamedMiddleware",
        "ExceptionMiddleware",
        "AsyncExitStackMiddleware",
        "APIRouter",
    ]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_request_json_uses_stdlib_json_and_never_pydantic_validate_json() -> None:
    stack = rlt.build_stack()
    await run_through_uvicorn(stack, http1_request())
    events = stack.trace.events
    assert events.count("starlette.Request.json json.loads (CPython json module)") == 1
    assert "pydantic.TypeAdapter.validate_json (Rust JSON parser)" not in events
    assert "fastapi.ModelField.validate loc=('body',) input=dict" in events


@pytest.mark.unit
@pytest.mark.asyncio
async def test_yield_dependency_tears_down_after_the_response_body_is_sent() -> None:
    stack = rlt.build_stack()
    await run_through_uvicorn(stack, http1_request())
    events = stack.trace.events
    last_send = events.index("asgi.send http.response.body body=28 more=False")
    assert events.index("dependency.get_db.teardown") == last_send + 1
    assert events.index("dependency.get_db.setup") < events.index(
        "endpoint customer_id=42 order=OrderIn(sku='A-1', qty=3) tenant=tenant-a dry_run=True"
    )


@pytest.mark.unit
@pytest.mark.asyncio
async def test_sync_dependency_runs_in_a_worker_thread_and_async_endpoint_on_the_loop() -> None:
    stack = rlt.build_stack()
    await run_through_uvicorn(stack, http1_request())
    names = stack.trace.thread_names
    assert names["endpoint"] == "MainThread"
    assert names["current_tenant"] != names["endpoint"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_invalid_field_gets_422_after_yield_dependency_setup_and_before_endpoint() -> None:
    stack = rlt.build_stack()
    bad = b'{"sku":"A-1","qty":"x"}'
    wire = await run_through_uvicorn(stack, http1_request(bad))
    status, _, body = rlt.parse_http1_response(wire)
    assert status == 422
    assert b'"loc":["body","qty"]' in body
    events = stack.trace.events
    assert "dependency.get_db.setup" in events
    assert "dependency.get_db.teardown" in events
    assert not any(e.startswith(("endpoint", "db.")) for e in events)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_malformed_json_gets_422_before_any_dependency_runs() -> None:
    stack = rlt.build_stack()
    wire = await run_through_uvicorn(stack, http1_request(b'{"sku":"A-1","qty":3'))
    status, _, body = rlt.parse_http1_response(wire)
    assert status == 422
    assert b'"type":"json_invalid"' in body
    assert not any(e.startswith("dependency.") for e in stack.trace.events)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_body_limit_is_explicit_middleware_because_fastapi_rejects_max_body_size() -> None:
    from fastapi import FastAPI

    with pytest.raises(TypeError, match="max_body_size"):
        FastAPI(max_body_size=10)  # type: ignore[call-arg]  # pyright: ignore[reportCallIssue]
    calls: list[str] = []
    app = rlt.build_body_limited_app(10, calls)
    request = http1_request(BODY, "/echo")
    wire = await rlt.serve_bytes(app, request)
    assert rlt.parse_http1_response(wire)[0] == 413
    assert calls == []  # the endpoint never ran
    calls_ok: list[str] = []
    wire_ok = await rlt.serve_bytes(rlt.build_body_limited_app(len(BODY), calls_ok), request)
    assert rlt.parse_http1_response(wire_ok)[0] == 200
    assert calls_ok == ["echo"]


# --- Layer 10: PostgreSQL extended query as asyncpg frames it -------------------------------------


@pytest.mark.unit
def test_first_query_is_parse_describe_flush_then_bind_execute_sync() -> None:
    name = "__asyncpg_stmt_1__"
    sql = "SELECT 1"
    first = rlt.parse_describe_flush(name, sql)
    second = rlt.bind_execute_sync("", name, [b"42"])
    # The Int32 length counts itself and the payload, not the tag byte (PostgreSQL message formats).
    parse_len = 4 + len(name) + 1 + len(sql) + 1 + 2
    assert rlt.split_pg_messages(first) == [
        ("P", parse_len),
        ("D", 4 + 1 + len(name) + 1),
        ("H", 4),
    ]
    bind_len = 4 + 1 + (len(name) + 1) + 2 + 2 + (4 + 2) + 2
    assert rlt.split_pg_messages(second) == [("B", bind_len), ("E", 9), ("S", 4)]
    assert second.endswith(b"S\x00\x00\x00\x04")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_second_call_of_the_same_sql_reuses_the_named_statement() -> None:
    stack = rlt.build_stack()
    await stack.db.fetchrow("SELECT $1, $2", "a", 1)
    await stack.db.fetchrow("SELECT $1, $2", "b", 2)
    tags = [[tag for tag, _ in rlt.split_pg_messages(chunk)] for chunk in stack.db.wire]
    assert tags == [["P", "D", "H"], ["B", "E", "S"], ["B", "E", "S"]]
    # Execute(portal "", max rows 1) then Sync: asyncpg fetchrow passes limit 1, not 0 (no limit).
    execute_then_sync = b"E\x00\x00\x00\x09\x00\x00\x00\x00\x01S\x00\x00\x00\x04"
    assert all(chunk.endswith(execute_then_sync) for chunk in stack.db.wire[1:])


@pytest.mark.unit
def test_asyncpg_statement_cache_defaults() -> None:
    params = inspect.signature(asyncpg.connect).parameters
    assert params["statement_cache_size"].default == 100
    assert params["max_cached_statement_lifetime"].default == 300
    assert params["max_cacheable_statement_size"].default == 1024 * 15
    pool = inspect.signature(asyncpg.create_pool).parameters
    assert (pool["min_size"].default, pool["max_size"].default) == (10, 10)
