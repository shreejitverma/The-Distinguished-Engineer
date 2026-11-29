"""Acceptance suite for Project 1: ASGI 3.0 HTTP/1.1 server, lifespan manager, radix router."""

from __future__ import annotations

import asyncio
import contextlib
import hashlib
import json
import signal
import time
from contextlib import asynccontextmanager
from dataclasses import dataclass
from typing import TYPE_CHECKING, Any

import httpx
import pytest
from asgi_lifespan import LifespanManager as ExternalLifespanManager
from starlette.responses import PlainTextResponse, Response
from starlette.routing import Route
from starlette.routing import Router as StarletteRouter

from api_labs.f26_capstone_projects.minimal_asgi_server import (
    ASGIApp,
    ClientDisconnected,
    Http11Protocol,
    LifespanError,
    LifespanManager,
    Message,
    RadixTree,
    Receive,
    RouteConflict,
    Router,
    Scope,
    Send,
    Server,
    ServerConfig,
    install_signal_handlers,
    respond,
)

if TYPE_CHECKING:
    from collections.abc import AsyncGenerator, Callable

    from starlette.requests import Request


# ---------------------------------------------------------------------------
# Helpers: a loop-driven fake transport, a raw wire parser, and small apps
# ---------------------------------------------------------------------------


class FakeTransport(asyncio.Transport):
    """In-memory transport: records writes and delivers ``connection_lost`` like a real one."""

    def __init__(self, protocol: asyncio.Protocol) -> None:
        super().__init__()
        self.protocol = protocol
        self.out = bytearray()
        self.closing = False
        self.aborted = False
        self.eof_written = False
        self.reading = True
        self.pause_calls = 0
        self.resume_calls = 0
        self._lost = False

    def write(self, data: bytes | bytearray | memoryview[Any]) -> None:
        self.out += data

    def can_write_eof(self) -> bool:
        return True

    def write_eof(self) -> None:
        self.eof_written = True

    def is_closing(self) -> bool:
        return self.closing

    def close(self) -> None:
        if not self.closing:
            self.closing = True
            asyncio.get_running_loop().call_soon(self._lose)

    def abort(self) -> None:
        self.aborted = True
        self.close()

    def _lose(self) -> None:
        if not self._lost:
            self._lost = True
            self.protocol.connection_lost(None)

    def pause_reading(self) -> None:
        if self.reading:
            self.reading = False
            self.pause_calls += 1

    def resume_reading(self) -> None:
        if not self.reading:
            self.reading = True
            self.resume_calls += 1

    def is_reading(self) -> bool:
        return self.reading

    def get_extra_info(self, name: str, default: Any = None) -> Any:
        return {"peername": ("127.0.0.1", 50000), "sockname": ("127.0.0.1", 8000)}.get(
            name, default
        )


async def until(predicate: Callable[[], bool], limit: float = 3.0) -> None:
    deadline = time.monotonic() + limit
    while not predicate():
        if time.monotonic() > deadline:
            raise AssertionError("condition not reached in time")
        await asyncio.sleep(0.001)


@dataclass
class Resp:
    version: str
    status: int
    reason: str
    headers: list[tuple[str, str]]
    body: bytes
    raw_body: bytes

    def header(self, name: str) -> str | None:
        for key, value in self.headers:
            if key.lower() == name:
                return value
        return None


def parse_responses(raw: bytes, *, head_only: bool = False) -> list[Resp]:
    """Parse back-to-back responses; deliberately independent of h11."""
    out: list[Resp] = []
    pos = 0
    while pos < len(raw):
        end = raw.find(b"\r\n\r\n", pos)
        if end < 0:
            break
        lines = raw[pos:end].decode("latin-1").split("\r\n")
        version, status_text, *rest = lines[0].split(" ", 2)
        headers = [(k, v) for k, v in (line.split(": ", 1) for line in lines[1:])]
        lowered = {k.lower(): v for k, v in headers}
        pos = end + 4
        start = pos
        status = int(status_text)
        if head_only or status < 200 or status in (204, 304):
            body = b""
        elif lowered.get("transfer-encoding") == "chunked":
            parts: list[bytes] = []
            while True:
                eol = raw.find(b"\r\n", pos)
                if eol < 0:
                    break
                size = int(raw[pos:eol], 16)
                pos = eol + 2
                if size == 0:
                    pos += 2
                    break
                parts.append(raw[pos : pos + size])
                pos += size + 2
            body = b"".join(parts)
        elif "content-length" in lowered:
            length = int(lowered["content-length"])
            body = raw[pos : pos + length]
            pos += length
        else:
            body = raw[pos:]
            pos = len(raw)
        out.append(Resp(version, status, "".join(rest), headers, body, raw[start:pos]))
    return out


class Conn:
    """One ``Http11Protocol`` wired to a ``FakeTransport``; no sockets involved."""

    def __init__(
        self, app: ASGIApp, config: ServerConfig | None = None, server: Server | None = None
    ) -> None:
        self.server = server or Server(app, config=config)
        self.protocol = Http11Protocol(self.server)
        self.transport = FakeTransport(self.protocol)
        self.protocol.connection_made(self.transport)

    def feed(self, data: bytes) -> None:
        self.protocol.data_received(data)

    @property
    def wire(self) -> bytes:
        return bytes(self.transport.out)

    def responses(self, *, head_only: bool = False) -> list[Resp]:
        return parse_responses(self.wire, head_only=head_only)

    async def wait_responses(self, count: int) -> list[Resp]:
        await until(lambda: len(self.responses()) >= count)
        return self.responses()


GET = b"GET {path} HTTP/1.1\r\nHost: example.test\r\n\r\n"


def get(path: str) -> bytes:
    return GET.replace(b"{path}", path.encode())


async def hello(scope: Scope, receive: Receive, send: Send) -> None:
    await respond(send, 200, b"hello")


async def read_all(receive: Receive) -> list[Message]:
    messages: list[Message] = []
    while True:
        message = await receive()
        messages.append(message)
        if message["type"] != "http.request" or not message.get("more_body", False):
            return messages


# ---------------------------------------------------------------------------
# HTTP/1.1 protocol behavior without sockets (fake transport)
# ---------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_scope_carries_every_asgi_http_field_decoded_and_raw() -> None:
    scopes: list[Scope] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        scopes.append(scope)
        await respond(send, 200)

    conn = Conn(app)
    conn.feed(
        b"GET /a%20b/%E2%82%AC?x=1&y=%2F HTTP/1.1\r\nHost: example.test\r\n"
        b"X-Dup: 1\r\nX-Dup: 2\r\nAccept: */*\r\n\r\n"
    )
    await conn.wait_responses(1)
    (scope,) = scopes
    assert scope["type"] == "http"
    assert scope["asgi"] == {"version": "3.0", "spec_version": "2.5"}
    assert scope["http_version"] == "1.1"
    assert scope["method"] == "GET"
    assert scope["scheme"] == "http"
    assert scope["path"] == "/a b/\u20ac"
    assert scope["raw_path"] == b"/a%20b/%E2%82%AC"
    assert scope["query_string"] == b"x=1&y=%2F"
    assert scope["root_path"] == ""
    assert scope["headers"] == [
        (b"host", b"example.test"),
        (b"x-dup", b"1"),
        (b"x-dup", b"2"),
        (b"accept", b"*/*"),
    ]
    assert scope["client"] == ("127.0.0.1", 50000)
    assert scope["server"] == ("127.0.0.1", 8000)
    assert scope["state"] == {}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_keep_alive_serves_many_requests_on_one_connection() -> None:
    conn = Conn(hello)
    for expected in (1, 2, 3):
        conn.feed(get("/"))
        await conn.wait_responses(expected)
    assert [r.status for r in conn.responses()] == [200, 200, 200]
    assert not conn.transport.closing
    assert conn.server.accepted == 1
    assert conn.server.total_requests == 3
    assert all(r.header("connection") is None for r in conn.responses())


@pytest.mark.unit
@pytest.mark.asyncio
async def test_connection_close_request_is_answered_then_half_closed() -> None:
    conn = Conn(hello)
    conn.feed(b"GET / HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n")
    (resp,) = await conn.wait_responses(1)
    assert resp.header("connection") == "close"
    await until(lambda: conn.transport.eof_written)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_http_1_0_request_gets_close_delimited_body_and_no_chunking() -> None:
    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await send({"type": "http.response.start", "status": 200, "headers": []})
        await send({"type": "http.response.body", "body": b"ab", "more_body": True})
        await send({"type": "http.response.body", "body": b"cd"})

    conn = Conn(app)
    conn.feed(b"GET / HTTP/1.0\r\n\r\n")
    await until(lambda: conn.transport.eof_written)
    (resp,) = conn.responses()
    assert resp.header("transfer-encoding") is None
    assert resp.header("connection") == "close"
    assert resp.body == b"abcd"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_pipelined_requests_run_one_at_a_time_and_answer_in_order() -> None:
    gate = asyncio.Event()
    order: list[str] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        order.append(f"start {scope['path']}")
        if scope["path"] == "/first":
            await gate.wait()
        await respond(send, 200, scope["path"].encode())

    conn = Conn(app)
    conn.feed(get("/first") + get("/second"))
    await until(lambda: order == ["start /first"])
    await asyncio.sleep(0.02)
    assert order == ["start /first"]
    assert conn.transport.reading is False
    gate.set()
    responses = await conn.wait_responses(2)
    assert [r.body for r in responses] == [b"/first", b"/second"]
    assert order == ["start /first", "start /second"]
    assert conn.transport.reading is True
    assert (conn.transport.pause_calls, conn.transport.resume_calls) == (1, 1)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unknown_length_response_is_chunked_with_exact_wire_bytes() -> None:
    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        headers = [(b"transfer-encoding", b"gzip"), (b"x-a", b"1")]
        await send({"type": "http.response.start", "status": 200, "headers": headers})
        await send({"type": "http.response.body", "body": b"hello", "more_body": True})
        await send({"type": "http.response.body", "body": b" world", "more_body": True})
        await send({"type": "http.response.body", "body": b""})

    conn = Conn(app)
    conn.feed(get("/"))
    await until(lambda: conn.wire.endswith(b"0\r\n\r\n"))
    head, _, body = conn.wire.partition(b"\r\n\r\n")
    assert body == b"5\r\nhello\r\n6\r\n world\r\n0\r\n\r\n"
    lowered = head.lower()
    assert lowered.count(b"transfer-encoding") == 1
    assert b"transfer-encoding: chunked" in lowered
    assert b"content-length" not in lowered
    assert b"gzip" not in lowered
    assert head.startswith(b"HTTP/1.1 200 OK\r\n")
    assert parse_responses(conn.wire)[0].body == b"hello world"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_fixed_length_response_uses_content_length_and_no_chunking() -> None:
    conn = Conn(hello)
    conn.feed(get("/"))
    (resp,) = await conn.wait_responses(1)
    assert resp.header("content-length") == "5"
    assert resp.header("transfer-encoding") is None
    assert resp.raw_body == b"hello"


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("declared", "body"), [(3, b"hello"), (10, b"short")], ids=["too-long", "too-short"]
)
async def test_content_length_violation_aborts_connection_and_surfaces_runtime_error(
    declared: int, body: bytes
) -> None:
    captured: list[BaseException] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        headers = [(b"content-length", str(declared).encode())]
        await send({"type": "http.response.start", "status": 200, "headers": headers})
        try:
            await send({"type": "http.response.body", "body": body})
        except RuntimeError as exc:
            captured.append(exc)
            raise

    conn = Conn(app)
    conn.feed(get("/"))
    await until(lambda: conn.transport.aborted)
    assert len(captured) == 1
    assert "framing" in str(captured[0])
    # Over-long data is refused before any byte is written; short data is written but cut off.
    assert (body in conn.wire.partition(b"\r\n\r\n")[2]) is (len(body) < declared)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_head_response_keeps_headers_drops_body_and_keeps_alive() -> None:
    conn = Conn(hello)
    conn.feed(b"HEAD / HTTP/1.1\r\nHost: x\r\n\r\n")
    await until(lambda: b"\r\n\r\n" in conn.wire)
    head_responses = conn.responses(head_only=True)
    assert head_responses[0].header("content-length") == "5"
    assert conn.wire.endswith(b"\r\n\r\n")
    size = len(conn.wire)
    conn.feed(get("/"))
    await until(lambda: len(conn.wire) > size)
    assert conn.wire[size:].endswith(b"hello")
    assert not conn.transport.closing


@pytest.mark.unit
@pytest.mark.asyncio
async def test_request_body_with_content_length_streams_as_http_request_messages() -> None:
    seen: list[tuple[bytes, bool]] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        while True:
            message = await receive()
            seen.append((message["body"], message["more_body"]))
            if not message["more_body"]:
                break
        await respond(send, 204)

    conn = Conn(app)
    conn.feed(b"POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 10\r\n\r\n01234")
    await until(lambda: len(seen) == 1)
    conn.feed(b"56789")
    await conn.wait_responses(1)
    assert seen == [(b"01234", True), (b"56789", False)]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_chunked_request_body_is_decoded_before_the_app_sees_it() -> None:
    bodies: list[bytes] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        for message in await read_all(receive):
            bodies.append(message["body"])
        await respond(send, 200)

    conn = Conn(app)
    conn.feed(b"POST / HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhel")
    await asyncio.sleep(0.01)
    conn.feed(b"lo\r\n6\r\n world\r\n0\r\n\r\n")
    await conn.wait_responses(1)
    assert b"".join(bodies) == b"hello world"
    assert all(b"\r\n" not in chunk for chunk in bodies)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_chunk_terminator_garbage_is_rejected_cve_2025_43859() -> None:
    paths: list[str] = []
    seen: list[str] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        paths.append(scope["path"])
        while (message := await receive())["type"] == "http.request":
            seen.append("request")
        seen.append(message["type"])

    conn = Conn(app)
    conn.feed(
        b"POST /one HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n"
        b"5\r\nAAAAAXX2\r\n45\r\n0\r\n\r\n"
        b"GET /two HTTP/1.1\r\nHost: x\r\n\r\n"
    )
    (resp,) = await conn.wait_responses(1)
    assert resp.status == 400
    await until(lambda: seen[-1:] == ["http.disconnect"])
    assert paths == ["/one"]
    assert conn.transport.eof_written


SMUGGLING_SHAPES = {
    "te-and-cl": (
        b"POST / HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\nContent-Length: 5\r\n\r\n"
        b"0\r\n\r\n",
        400,
    ),
    "te-gzip-chunked": (
        b"POST / HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: gzip, chunked\r\n\r\n0\r\n\r\n",
        501,
    ),
    "conflicting-cl": (
        b"POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\nContent-Length: 6\r\n\r\n",
        400,
    ),
    "negative-cl": (b"POST / HTTP/1.1\r\nHost: x\r\nContent-Length: -1\r\n\r\n", 400),
    "missing-host": (b"GET / HTTP/1.1\r\n\r\n", 400),
    "duplicate-host": (b"GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n", 400),
    "space-before-colon": (b"GET / HTTP/1.1\r\nHost : a\r\n\r\n", 400),
}


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize("shape", sorted(SMUGGLING_SHAPES))
async def test_ambiguous_framing_is_refused_before_any_app_code_runs(shape: str) -> None:
    raw, status = SMUGGLING_SHAPES[shape]
    calls: list[str] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        calls.append(scope["path"])
        await respond(send, 200)

    conn = Conn(app)
    conn.feed(raw + get("/smuggled"))
    (resp,) = await conn.wait_responses(1)
    assert resp.status == status
    assert resp.header("connection") == "close"
    await until(lambda: conn.transport.eof_written)
    await asyncio.sleep(0.01)
    assert calls == []
    assert len(conn.responses()) == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_header_block_over_the_limit_gets_431_and_close() -> None:
    conn = Conn(hello, ServerConfig(max_header_bytes=1024))
    conn.feed(b"GET / HTTP/1.1\r\nHost: x\r\nX-Big: " + b"a" * 2000)
    (resp,) = await conn.wait_responses(1)
    assert (resp.status, resp.reason) == (431, "Request Header Fields Too Large")
    await until(lambda: conn.transport.eof_written)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_header_block_under_the_limit_is_served() -> None:
    conn = Conn(hello, ServerConfig(max_header_bytes=4096))
    conn.feed(b"GET / HTTP/1.1\r\nHost: x\r\nX-Big: " + b"a" * 2000 + b"\r\n\r\n")
    (resp,) = await conn.wait_responses(1)
    assert resp.status == 200


TARGET_FORMS = [
    (b"GET http://example.test/x?y=1 HTTP/1.1", 200, "/x", b"y=1"),
    (b"OPTIONS * HTTP/1.1", 200, "*", b""),
    (b"GET * HTTP/1.1", 400, None, b""),
    (b"CONNECT example.test:443 HTTP/1.1", 501, None, b""),
]


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize(("line", "status", "path", "query"), TARGET_FORMS)
async def test_request_target_forms(
    line: bytes, status: int, path: str | None, query: bytes
) -> None:
    scopes: list[Scope] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        scopes.append(scope)
        await respond(send, 200)

    conn = Conn(app)
    conn.feed(line + b"\r\nHost: example.test\r\n\r\n")
    (resp,) = await conn.wait_responses(1)
    assert resp.status == status
    if path is None:
        assert scopes == []
    else:
        assert (scopes[0]["path"], scopes[0]["query_string"]) == (path, query)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_absolute_form_target_replaces_the_host_header() -> None:
    scopes: list[Scope] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        scopes.append(scope)
        await respond(send, 200)

    conn = Conn(app)
    conn.feed(b"GET http://real.test:8080/x HTTP/1.1\r\nHost: spoofed.test\r\nAccept: */*\r\n\r\n")
    await conn.wait_responses(1)
    assert scopes[0]["headers"] == [(b"host", b"real.test:8080"), (b"accept", b"*/*")]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_h11_unfolds_obsolete_line_folding_and_accepts_bare_lf_terminators() -> None:
    scopes: list[Scope] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        scopes.append(scope)
        await respond(send, 200)

    conn = Conn(app)
    conn.feed(b"GET /fold HTTP/1.1\r\nHost: x\r\nX-Folded: a\r\n b\r\n\r\n")
    conn.feed(b"GET /lf HTTP/1.1\nHost: x\nX-Lf: 1\n\n")
    await conn.wait_responses(2)
    assert (b"x-folded", b"a b") in scopes[0]["headers"]
    assert (b"x-lf", b"1") in scopes[1]["headers"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_app_exception_before_response_start_becomes_500_and_connection_closes() -> None:
    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        raise ValueError("boom")

    conn = Conn(app)
    conn.feed(get("/"))
    (resp,) = await conn.wait_responses(1)
    assert (resp.status, resp.body) == (500, b"Internal Server Error")
    assert resp.header("connection") == "close"
    await until(lambda: conn.transport.eof_written)
    assert [type(e) for e in conn.server.errors] == [ValueError]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_app_exception_after_response_start_truncates_instead_of_lying() -> None:
    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await send({"type": "http.response.start", "status": 200, "headers": []})
        await send({"type": "http.response.body", "body": b"part", "more_body": True})
        raise ValueError("late")

    conn = Conn(app)
    conn.feed(get("/"))
    await until(lambda: conn.transport.closing)
    assert conn.wire.endswith(b"4\r\npart\r\n")
    assert b"0\r\n\r\n" not in conn.wire
    assert [type(e) for e in conn.server.errors] == [ValueError]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_app_returning_without_a_response_becomes_500() -> None:
    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        return None

    conn = Conn(app)
    conn.feed(get("/"))
    (resp,) = await conn.wait_responses(1)
    assert resp.status == 500
    assert len(conn.server.errors) == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_header_value_with_crlf_cannot_split_the_response() -> None:
    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        headers = [(b"x-evil", b"a\r\nSet-Cookie: pwned=1")]
        await send({"type": "http.response.start", "status": 200, "headers": headers})

    conn = Conn(app)
    conn.feed(get("/"))
    (resp,) = await conn.wait_responses(1)
    assert resp.status == 500
    assert b"pwned" not in conn.wire
    assert isinstance(conn.server.errors[0], RuntimeError)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_second_response_start_and_body_after_completion_are_runtime_errors() -> None:
    errors: list[str] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await respond(send, 200, b"x")
        try:
            await send({"type": "http.response.body", "body": b"again"})
        except RuntimeError as exc:
            errors.append(str(exc))

    conn = Conn(app)
    conn.feed(get("/"))
    await until(lambda: bool(errors))
    assert "after the response completed" in errors[0]
    assert conn.wire.count(b"HTTP/1.1") == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_expect_100_continue_is_sent_only_when_the_app_reads_the_body() -> None:
    gate = asyncio.Event()
    got: list[bytes] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await gate.wait()
        got.append((await receive())["body"])
        await respond(send, 200)

    conn = Conn(app)
    conn.feed(b"POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\nExpect: 100-continue\r\n\r\n")
    await asyncio.sleep(0.02)
    assert conn.wire == b""
    gate.set()
    await until(lambda: b"100 Continue" in conn.wire)
    conn.feed(b"hello")
    await conn.wait_responses(2)
    assert [r.status for r in conn.responses()] == [100, 200]
    assert got == [b"hello"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_final_status_before_100_continue_skips_the_interim_and_closes() -> None:
    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await respond(send, 401, b"no")

    conn = Conn(app)
    conn.feed(
        b"POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 100000\r\nExpect: 100-continue\r\n\r\n"
    )
    (resp,) = await conn.wait_responses(1)
    assert [r.status for r in conn.responses()] == [401]
    assert resp.header("connection") == "close"
    await until(lambda: conn.transport.eof_written)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unread_request_body_closes_the_connection_instead_of_misparsing_it() -> None:
    calls: list[str] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        calls.append(scope["path"])
        await respond(send, 413, b"too big")

    conn = Conn(app, ServerConfig(close_linger=0.05))
    conn.feed(b"POST /upload HTTP/1.1\r\nHost: x\r\nContent-Length: 200\r\n\r\nabc")
    await conn.wait_responses(1)
    await until(lambda: conn.transport.eof_written)
    conn.feed(b"x" * 20 + b"GET /smuggled HTTP/1.1\r\nHost: x\r\n\r\n")
    await asyncio.sleep(0.01)
    assert calls == ["/upload"]
    assert len(conn.responses()) == 1
    await until(lambda: conn.transport.closing)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_disconnect_wakes_receive_and_makes_send_raise_an_oserror() -> None:
    log: list[str] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        log.append((await receive())["type"])
        log.append((await receive())["type"])
        try:
            await send({"type": "http.response.start", "status": 200, "headers": []})
        except OSError as exc:
            log.append(type(exc).__name__)
            raise

    conn = Conn(app)
    conn.feed(get("/"))
    await until(lambda: log == ["http.request"])
    conn.protocol.connection_lost(None)
    await until(lambda: len(log) == 3)
    assert log == ["http.request", "http.disconnect", "ClientDisconnected"]
    assert issubclass(ClientDisconnected, OSError)
    await asyncio.sleep(0.01)
    assert conn.server.errors == []


@pytest.mark.unit
@pytest.mark.asyncio
async def test_receive_after_the_response_completed_returns_http_disconnect() -> None:
    log: list[str] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await receive()
        await respond(send, 200)
        log.append((await receive())["type"])

    conn = Conn(app)
    conn.feed(get("/"))
    await until(lambda: log == ["http.disconnect"])


@pytest.mark.unit
@pytest.mark.asyncio
async def test_send_blocks_while_the_transport_is_over_its_write_high_water_mark() -> None:
    conn = Conn(hello)
    conn.protocol.pause_writing()
    conn.feed(get("/"))
    await asyncio.sleep(0.02)
    assert conn.wire == b""
    conn.protocol.resume_writing()
    (resp,) = await conn.wait_responses(1)
    assert resp.body == b"hello"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_request_body_buffer_over_the_limit_pauses_reading_until_the_app_reads() -> None:
    gate = asyncio.Event()
    sizes: list[int] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await gate.wait()
        sizes.append(len((await receive())["body"]))
        await respond(send, 204)

    conn = Conn(app, ServerConfig(max_buffered_body=10))
    conn.feed(b"POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 100\r\n\r\n" + b"x" * 50)
    assert conn.transport.reading is False
    assert conn.transport.pause_calls == 1
    gate.set()
    await until(lambda: sizes == [50])
    assert conn.transport.reading is True


@pytest.mark.unit
@pytest.mark.asyncio
async def test_client_half_close_does_not_cancel_the_response() -> None:
    gate = asyncio.Event()

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await gate.wait()
        await respond(send, 200, b"late")

    conn = Conn(app, ServerConfig(honor_half_close=True))
    conn.feed(get("/"))
    assert conn.protocol.eof_received() is True
    gate.set()
    (resp,) = await conn.wait_responses(1)
    assert resp.body == b"late"
    await until(lambda: conn.transport.closing)  # the peer's FIN is already in: no linger


@pytest.mark.unit
@pytest.mark.asyncio
async def test_client_eof_is_a_disconnect_by_default_and_the_transport_closes() -> None:
    log: list[str] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await receive()
        log.append((await receive())["type"])

    conn = Conn(app)
    conn.feed(get("/"))
    await asyncio.sleep(0.01)
    assert conn.protocol.eof_received() is False
    await until(lambda: log == ["http.disconnect"])


@pytest.mark.unit
@pytest.mark.asyncio
async def test_eof_on_an_idle_connection_lets_the_transport_close() -> None:
    conn = Conn(hello)
    assert conn.protocol.eof_received() is False


@pytest.mark.unit
@pytest.mark.asyncio
async def test_idle_keep_alive_connection_is_closed_silently_after_the_timeout() -> None:
    conn = Conn(hello, ServerConfig(keep_alive_timeout=0.05))
    conn.feed(get("/"))
    await conn.wait_responses(1)
    size = len(conn.wire)
    await until(lambda: conn.transport.closing)
    assert len(conn.wire) == size


@pytest.mark.unit
@pytest.mark.asyncio
async def test_slow_request_head_gets_408_and_a_prompt_head_does_not() -> None:
    slow = Conn(hello, ServerConfig(header_timeout=0.05))
    slow.feed(b"GET / HT")
    (resp,) = await slow.wait_responses(1)
    assert resp.status == 408
    prompt = Conn(hello, ServerConfig(header_timeout=0.05))
    prompt.feed(get("/"))
    await prompt.wait_responses(1)
    await asyncio.sleep(0.12)
    assert [r.status for r in prompt.responses()] == [200]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_date_header_comes_from_the_injected_clock_and_is_not_duplicated() -> None:
    async def own_date(scope: Scope, receive: Receive, send: Send) -> None:
        await respond(send, 200, headers=[(b"date", b"Mon, 02 Jan 2006 00:00:00 GMT")])

    config = ServerConfig(clock=lambda: 0.0)
    conn = Conn(hello, config)
    conn.feed(get("/"))
    (resp,) = await conn.wait_responses(1)
    assert resp.header("date") == "Thu, 01 Jan 1970 00:00:00 GMT"
    other = Conn(own_date, config)
    other.feed(get("/"))
    (resp2,) = await other.wait_responses(1)
    assert [v for k, v in resp2.headers if k == "date"] == ["Mon, 02 Jan 2006 00:00:00 GMT"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_draining_closes_idle_connections_and_marks_in_flight_ones_close() -> None:
    gate = asyncio.Event()

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await gate.wait()
        await respond(send, 200)

    idle = Conn(app)
    idle.protocol.begin_drain()
    assert idle.transport.closing
    busy = Conn(app)
    busy.feed(get("/"))
    await asyncio.sleep(0.01)
    busy.protocol.begin_drain()
    assert not busy.transport.closing
    gate.set()
    (resp,) = await busy.wait_responses(1)
    assert resp.header("connection") == "close"
    await until(lambda: busy.transport.eof_written)


# ---------------------------------------------------------------------------
# Radix-tree router
# ---------------------------------------------------------------------------


async def noop(scope: Scope, receive: Receive, send: Send) -> None:
    return None


def tree_with(*routes: str) -> RadixTree:
    tree = RadixTree()
    for route in routes:
        method, _, template = route.partition(" ")
        tree.add(method, template, noop)
    return tree


@pytest.mark.unit
def test_prefix_compression_shares_nodes_and_splits_edges() -> None:
    tree = tree_with(
        "GET /users",
        "GET /users/{id}",
        "GET /users/{id}/posts",
        "GET /users/me",
        "GET /user-groups",
        "GET /files/{rest:path}",
    )
    assert tree.describe() == [
        "<root>",
        "  /",
        "    files/",
        "      {rest:path} [GET]",
        "    user",
        "      -groups [GET]",
        "      s [GET]",
        "        /",
        "          me [GET]",
        "          {id} [GET]",
        "            /posts [GET]",
    ]


@pytest.mark.unit
def test_static_edge_beats_param_beats_catch_all() -> None:
    tree = tree_with("GET /u/me", "GET /u/{id}", "GET /u/{rest:path}")
    assert tree.lookup("GET", "/u/me").params == {}
    assert tree.lookup("GET", "/u/42").params == {"id": "42"}
    assert tree.lookup("GET", "/u/a/b").params == {"rest": "a/b"}


@pytest.mark.unit
def test_lookup_backtracks_from_a_dead_end_static_branch_into_the_param_branch() -> None:
    tree = tree_with("GET /a/b/c", "GET /a/b/e", "GET /a/{x}/d")
    found = tree.lookup("GET", "/a/b/d")
    assert found.handler is not None
    assert found.params == {"x": "b"}
    assert tree.lookup("GET", "/a/b/c").params == {}
    assert tree.lookup("GET", "/a/b/z").handler is None


@pytest.mark.unit
def test_failed_branches_do_not_leak_params_into_the_result() -> None:
    tree = tree_with("GET /a/{x}/z", "GET /a/{x}/{y}/q", "GET /a/{rest:path}")
    found = tree.lookup("GET", "/a/1/2/3")
    assert found.params == {"rest": "1/2/3"}


@pytest.mark.unit
def test_param_matches_one_non_empty_segment_only() -> None:
    tree = tree_with("GET /users/{id}")
    assert tree.lookup("GET", "/users/").handler is None
    assert tree.lookup("GET", "/users/a/b").handler is None
    assert tree.lookup("GET", "/users").handler is None
    assert tree.lookup("GET", "/users/a").params == {"id": "a"}


@pytest.mark.unit
def test_catch_all_takes_the_remainder_including_empty_and_slashes() -> None:
    tree = tree_with("GET /files/{rest:path}")
    assert tree.lookup("GET", "/files/").params == {"rest": ""}
    assert tree.lookup("GET", "/files/a/b.txt").params == {"rest": "a/b.txt"}
    assert tree.lookup("GET", "/files").handler is None


@pytest.mark.unit
def test_trailing_slash_is_a_different_route_and_there_is_no_redirect() -> None:
    tree = tree_with("GET /items", "GET /things/")
    assert tree.lookup("GET", "/items/").handler is None
    assert tree.lookup("GET", "/things").handler is None
    assert tree.lookup("GET", "/things/").handler is not None


@pytest.mark.unit
def test_methods_are_per_node_and_allow_is_the_union_over_matching_nodes() -> None:
    tree = tree_with("GET /items", "POST /items", "GET /items/{id}", "DELETE /items/{id}")
    miss = tree.lookup("PUT", "/items")
    assert miss.handler is None
    assert miss.allowed == {"GET", "HEAD", "POST"}
    assert tree.lookup("HEAD", "/items").handler is not None
    assert tree.lookup("PUT", "/nothing").allowed == frozenset()


@pytest.mark.unit
def test_method_fallthrough_finds_the_param_route_when_the_static_node_lacks_the_method() -> None:
    tree = tree_with("GET /u/me", "DELETE /u/{id}")
    found = tree.lookup("DELETE", "/u/me")
    assert found.handler is not None
    assert found.params == {"id": "me"}
    assert tree.lookup("PATCH", "/u/me").allowed == {"GET", "HEAD", "DELETE"}


@pytest.mark.unit
@pytest.mark.parametrize(
    "routes",
    [
        ["GET /a", "GET /a"],
        ["GET /u/{id}", "GET /u/{uid}"],
        ["GET /f/{a:path}", "GET /f/{b:path}"],
    ],
    ids=["duplicate", "param-name", "catch-all-name"],
)
def test_conflicting_registrations_raise(routes: list[str]) -> None:
    with pytest.raises(RouteConflict):
        tree_with(*routes)


@pytest.mark.unit
@pytest.mark.parametrize(
    "template",
    ["users", "/a/{rest:path}/b", "/a{id}", "/a/{id}x", "/a/{id", "/a/}", "/a/{1x}"],
)
def test_malformed_templates_are_rejected(template: str) -> None:
    with pytest.raises(ValueError, match=r"route template|parameter|catch-all|brace"):
        RadixTree().add("GET", template, noop)


@pytest.mark.unit
def test_lookup_cost_does_not_grow_with_route_count_unlike_a_linear_scan(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    count = 1000
    tree = RadixTree()
    for i in range(count):
        tree.add("GET", f"/r{i}/{{id}}", noop)
    assert tree.lookup("GET", f"/r{count - 1}/x").params == {"id": "x"}
    radix_visits = tree.visits
    assert radix_visits <= 8

    calls = 0
    original = Route.matches

    def counting(self: Route, scope: Any) -> Any:
        nonlocal calls
        calls += 1
        return original(self, scope)

    monkeypatch.setattr(Route, "matches", counting)

    async def endpoint(request: Request) -> Response:
        return PlainTextResponse("ok")

    starlette = StarletteRouter([Route(f"/r{i}/{{id}}", endpoint) for i in range(count)])

    async def drive() -> int:
        transport = httpx.ASGITransport(app=starlette)
        async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
            return (await client.get(f"/r{count - 1}/x")).status_code

    assert asyncio.run(drive()) == 200
    assert calls == count


def build_router() -> Router:
    router = Router()

    async def user(scope: Scope, receive: Receive, send: Send) -> None:
        body = json.dumps(scope["path_params"]).encode()
        await respond(send, 200, body, content_type=b"application/json")

    router.add_route("/users/{id}", user)
    router.add_route("/users/me", user, ["GET", "POST"])
    router.add_route("/files/{rest:path}", user)
    return router


@asynccontextmanager
async def in_process(app: ASGIApp) -> AsyncGenerator[httpx.AsyncClient]:
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        yield client


@pytest.mark.unit
@pytest.mark.asyncio
async def test_router_dispatches_with_path_params_404_and_405() -> None:
    async with in_process(build_router()) as client:
        ok = await client.get("/users/42")
        assert (ok.status_code, ok.json()) == (200, {"id": "42"})
        assert (await client.get("/users/me")).json() == {}
        files = await client.get("/files/a/b.txt")
        assert files.json() == {"rest": "a/b.txt"}
        missing = await client.get("/nope")
        assert (missing.status_code, missing.text) == (404, "Not Found")
        wrong = await client.delete("/users/42")
        assert wrong.status_code == 405
        assert wrong.headers["allow"] == "GET, HEAD"
        both = await client.put("/users/me")
        assert both.headers["allow"] == "GET, HEAD, POST"
        head = await client.head("/users/42")
        assert head.status_code == 200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_catch_all_hands_dot_dot_segments_to_the_app_unnormalized() -> None:
    seen: list[str] = []

    async def files(scope: Scope, receive: Receive, send: Send) -> None:
        seen.append(scope["path_params"]["rest"])
        await respond(send, 200)

    router = Router()
    router.add_route("/files/{rest:path}", files)
    conn = Conn(router)
    conn.feed(get("/files/%2e%2e/%2e%2e/etc/passwd"))
    await conn.wait_responses(1)
    assert seen == ["../../etc/passwd"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_percent_encoded_slash_is_decoded_before_routing_so_it_splits_the_segment() -> None:
    router = Router()
    router.add_route("/files/{name}", hello)
    async with in_process(router) as client:
        assert (await client.get("/files/a%20b")).status_code == 200
        assert (await client.get("/files/a%2Fb")).status_code == 404


# ---------------------------------------------------------------------------
# Lifespan manager and state
# ---------------------------------------------------------------------------


def lifespan_router(events: list[str]) -> Router:
    @asynccontextmanager
    async def lifespan(app: Router) -> AsyncGenerator[dict[str, Any]]:
        events.append("startup")
        yield {"db": "pool", "counter": {"n": 0}}
        events.append("shutdown")

    router = Router(lifespan=lifespan)

    async def read_state(scope: Scope, receive: Receive, send: Send) -> None:
        scope["state"]["seen"] = True
        scope["state"]["counter"]["n"] += 1
        body = json.dumps(
            {"db": scope["state"]["db"], "n": scope["state"]["counter"]["n"]}
        ).encode()
        await respond(send, 200, body)

    router.add_route("/state", read_state)
    return router


@pytest.mark.unit
@pytest.mark.asyncio
async def test_lifespan_manager_wraps_requests_and_hands_state_to_every_scope() -> None:
    events: list[str] = []
    router = lifespan_router(events)
    manager = LifespanManager(router, required=True)
    await manager.startup()
    assert events == ["startup"]
    assert manager.state["db"] == "pool"
    conn = Conn(router, server=Server(router))
    conn.server.lifespan.state.update(manager.state)
    conn.feed(get("/state"))
    (resp,) = await conn.wait_responses(1)
    assert json.loads(resp.body) == {"db": "pool", "n": 1}
    await manager.shutdown()
    assert events == ["startup", "shutdown"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_each_request_gets_a_shallow_copy_of_the_lifespan_state() -> None:
    events: list[str] = []
    router = lifespan_router(events)
    server = Server(router)
    await server.lifespan.startup()
    conn = Conn(router, server=server)
    conn.feed(get("/state"))
    conn.feed(get("/state"))
    first, second = await conn.wait_responses(2)
    assert json.loads(first.body)["n"] == 1
    assert json.loads(second.body)["n"] == 2  # nested dict is shared: a shallow copy
    assert "seen" not in server.lifespan.state  # top-level writes stay request-local
    await server.lifespan.shutdown()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_failed_startup_raises_and_never_opens_the_listener() -> None:
    called: list[str] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] == "lifespan":
            await receive()
            await send({"type": "lifespan.startup.failed", "message": "db down"})
            return
        called.append("request")

    server = Server(app)
    with pytest.raises(LifespanError, match="db down"):
        await server.start()
    assert called == []
    assert server.port == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_router_lifespan_exception_is_reported_as_startup_failed() -> None:
    @asynccontextmanager
    async def lifespan(app: Router) -> AsyncGenerator[None]:
        raise ConnectionError("pool refused")
        yield

    manager = LifespanManager(Router(lifespan=lifespan))
    with pytest.raises(LifespanError, match="pool refused"):
        await manager.startup()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_app_without_lifespan_support_is_tolerated_unless_required() -> None:
    async def http_only(scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            raise RuntimeError("no lifespan here")
        await respond(send, 200)

    lenient = LifespanManager(http_only)
    await lenient.startup()
    assert lenient.supported is False
    await lenient.shutdown()
    strict = LifespanManager(http_only, required=True)
    with pytest.raises(LifespanError, match="does not implement lifespan"):
        await strict.startup()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_shutdown_failed_is_raised_to_the_caller() -> None:
    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await receive()
        await send({"type": "lifespan.startup.complete"})
        await receive()
        await send({"type": "lifespan.shutdown.failed", "message": "flush failed"})

    manager = LifespanManager(app)
    await manager.startup()
    with pytest.raises(LifespanError, match="flush failed"):
        await manager.shutdown()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_router_lifespan_is_compatible_with_the_asgi_lifespan_library() -> None:
    events: list[str] = []
    router = lifespan_router(events)
    async with ExternalLifespanManager(router) as manager:
        assert events == ["startup"]
        async with in_process(manager.app) as client:
            assert (await client.get("/state")).json() == {"db": "pool", "n": 1}
    assert events == ["startup", "shutdown"]


# ---------------------------------------------------------------------------
# Real loopback sockets: keep-alive, streaming, disconnects, SIGTERM drain
# ---------------------------------------------------------------------------


async def read_head(reader: asyncio.StreamReader) -> bytes:
    return await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 3)


async def read_response(reader: asyncio.StreamReader) -> Resp:
    head = await read_head(reader)
    probe = parse_responses(head + b"\r\n", head_only=True)[0]
    if probe.header("transfer-encoding") == "chunked":
        raw = bytearray()
        while True:
            line = await asyncio.wait_for(reader.readuntil(b"\r\n"), 3)
            raw += line
            size = int(line, 16)
            raw += await asyncio.wait_for(reader.readexactly(size + 2), 3)
            if size == 0:
                break
        return parse_responses(head + bytes(raw))[0]
    length = int(probe.header("content-length") or 0)
    body = await asyncio.wait_for(reader.readexactly(length), 3) if length else b""
    return parse_responses(head + body)[0]


def http_only(app: ASGIApp) -> ASGIApp:
    """Refuse the lifespan scope the way the spec tells an app without lifespan support to."""
    if isinstance(app, Router):
        return app

    async def wrapper(scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            raise RuntimeError("lifespan not supported")
        await app(scope, receive, send)

    return wrapper


@asynccontextmanager
async def running(app: ASGIApp, config: ServerConfig | None = None) -> AsyncGenerator[Server]:
    server = Server(http_only(app), config=config)
    await server.start()
    try:
        yield server
    finally:
        await server.shutdown(grace=2.0)


async def connect(server: Server) -> tuple[asyncio.StreamReader, asyncio.StreamWriter]:
    return await asyncio.open_connection("127.0.0.1", server.port)


async def close(writer: asyncio.StreamWriter) -> None:
    writer.close()
    with contextlib.suppress(ConnectionError):
        await writer.wait_closed()


@pytest.mark.socket
@pytest.mark.asyncio
async def test_keep_alive_reuses_one_tcp_connection_for_raw_and_httpx_clients() -> None:
    async def echo_port(scope: Scope, receive: Receive, send: Send) -> None:
        await respond(send, 200, str(scope["client"][1]).encode())

    async with running(echo_port) as server:
        reader, writer = await connect(server)
        ports: set[bytes] = set()
        for _ in range(3):
            writer.write(get("/"))
            ports.add((await read_response(reader)).body)
        await close(writer)
        assert len(ports) == 1
        assert server.accepted == 1
        async with httpx.AsyncClient(base_url=f"http://127.0.0.1:{server.port}") as client:
            first = await client.get("/")
            second = await client.get("/")
        assert first.text == second.text
        assert server.accepted == 2
        assert server.errors == []


@pytest.mark.socket
@pytest.mark.asyncio
async def test_chunked_response_reaches_the_client_before_the_app_finishes() -> None:
    gate = asyncio.Event()

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await send({"type": "http.response.start", "status": 200, "headers": []})
        await send({"type": "http.response.body", "body": b"hello", "more_body": True})
        await gate.wait()
        await send({"type": "http.response.body", "body": b"world"})

    async with running(app) as server:
        reader, writer = await connect(server)
        writer.write(get("/"))
        head = await read_head(reader)
        assert b"transfer-encoding: chunked" in head.lower()
        first = await asyncio.wait_for(reader.readexactly(len(b"5\r\nhello\r\n")), 3)
        assert first == b"5\r\nhello\r\n"
        assert not gate.is_set()
        gate.set()
        rest = await asyncio.wait_for(reader.readexactly(len(b"5\r\nworld\r\n0\r\n\r\n")), 3)
        assert rest == b"5\r\nworld\r\n0\r\n\r\n"
        await close(writer)


@pytest.mark.socket
@pytest.mark.asyncio
async def test_chunked_request_body_streams_to_the_app_piece_by_piece() -> None:
    pieces: asyncio.Queue[bytes] = asyncio.Queue()

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        while True:
            message = await receive()
            if message["body"]:
                await pieces.put(message["body"])
            if not message["more_body"]:
                break
        await respond(send, 200, b"done")

    async with running(app) as server:
        reader, writer = await connect(server)
        writer.write(b"POST / HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n")
        writer.write(b"5\r\nhello\r\n")
        assert await asyncio.wait_for(pieces.get(), 3) == b"hello"
        writer.write(b"6\r\n world\r\n")
        assert await asyncio.wait_for(pieces.get(), 3) == b" world"
        writer.write(b"0\r\n\r\n")
        assert (await read_response(reader)).body == b"done"
        await close(writer)


@pytest.mark.socket
@pytest.mark.asyncio
async def test_client_disconnect_reaches_the_app_as_http_disconnect_and_a_send_error() -> None:
    log: list[str] = []
    done = asyncio.Event()

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await receive()
        log.append((await receive())["type"])
        try:
            await send({"type": "http.response.start", "status": 200, "headers": []})
        except OSError as exc:
            log.append(type(exc).__name__)
        done.set()

    async with running(app) as server:
        _reader, writer = await connect(server)
        writer.write(get("/"))
        await asyncio.sleep(0.05)
        assert log == []
        await close(writer)
        await asyncio.wait_for(done.wait(), 3)
        assert log == ["http.disconnect", "ClientDisconnected"]
        await until(lambda: not server.connections)
        assert server.errors == []


@pytest.mark.socket
@pytest.mark.asyncio
async def test_client_half_close_still_receives_the_full_response() -> None:
    gate = asyncio.Event()

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await gate.wait()
        await respond(send, 200, b"answer")

    async with running(app, ServerConfig(honor_half_close=True)) as server:
        reader, writer = await connect(server)
        writer.write(get("/"))
        writer.write_eof()
        await asyncio.sleep(0.05)
        gate.set()
        assert (await read_response(reader)).body == b"answer"
        assert await asyncio.wait_for(reader.read(), 3) == b""
        await close(writer)


@pytest.mark.socket
@pytest.mark.asyncio
async def test_early_response_to_a_large_upload_is_delivered_before_the_close() -> None:
    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        await respond(send, 413, b"too big")

    async with running(app, ServerConfig(close_linger=2.0)) as server:
        reader, writer = await connect(server)
        writer.write(b"POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 4000000\r\n\r\n")
        resp_task = asyncio.create_task(read_response(reader))
        for _ in range(48):
            writer.write(b"x" * 65536)
            await asyncio.wait_for(writer.drain(), 3)
        resp = await resp_task
        assert (resp.status, resp.body) == (413, b"too big")
        assert await asyncio.wait_for(reader.read(), 3) == b""
        await close(writer)


@pytest.mark.socket
@pytest.mark.asyncio
async def test_real_client_round_trip_through_router_with_a_body_over_the_read_limit() -> None:
    router = Router()

    async def user(scope: Scope, receive: Receive, send: Send) -> None:
        await respond(send, 200, json.dumps(scope["path_params"]).encode())

    async def digest(scope: Scope, receive: Receive, send: Send) -> None:
        sha, size = hashlib.sha256(), 0
        for message in await read_all(receive):
            sha.update(message["body"])
            size += len(message["body"])
        await respond(send, 200, json.dumps({"size": size, "sha": sha.hexdigest()}).encode())

    router.add_route("/users/{id}", user)
    router.add_route("/digest", digest, ["POST"])
    payload = bytes(range(256)) * 1024  # 262144 bytes, four times max_buffered_body
    async with running(router) as server:
        async with httpx.AsyncClient(base_url=f"http://127.0.0.1:{server.port}") as client:
            r1 = await client.get("/users/42")
            r2 = await client.post("/digest", content=payload)
            r3 = await client.delete("/users/42")
        assert r1.json() == {"id": "42"}
        assert r2.json() == {"size": len(payload), "sha": hashlib.sha256(payload).hexdigest()}
        assert r3.status_code == 405
        assert r3.headers["allow"] == "GET, HEAD"
        assert "date" in r1.headers
        assert server.accepted == 1
        assert server.errors == []


@pytest.mark.socket
@pytest.mark.asyncio
async def test_lifespan_startup_precedes_serving_and_shutdown_follows_the_last_connection() -> None:
    events: list[str] = []
    holder: list[Server] = []

    @asynccontextmanager
    async def lifespan(app: Router) -> AsyncGenerator[dict[str, Any]]:
        events.append("startup")
        yield {"pool": "p"}
        events.append(f"shutdown connections={len(holder[0].connections)}")

    router = Router(lifespan=lifespan)

    async def handler(scope: Scope, receive: Receive, send: Send) -> None:
        events.append(f"request pool={scope['state']['pool']}")
        await respond(send, 200)

    router.add_route("/", handler)
    server = Server(router)
    holder.append(server)
    assert events == []
    await server.start()
    assert events == ["startup"]
    reader, writer = await connect(server)
    writer.write(get("/"))
    await read_response(reader)
    await server.shutdown(grace=2.0)
    assert events == ["startup", "request pool=p", "shutdown connections=0"]
    assert await asyncio.wait_for(reader.read(), 3) == b""
    await close(writer)


@pytest.mark.socket
@pytest.mark.asyncio
async def test_sigterm_drains_in_flight_requests_and_runs_lifespan_shutdown_last() -> None:
    events: list[str] = []
    started = asyncio.Event()
    release = asyncio.Event()
    holder: list[Server] = []

    @asynccontextmanager
    async def lifespan(app: Router) -> AsyncGenerator[None]:
        yield
        events.append(f"lifespan.shutdown connections={len(holder[0].connections)}")

    router = Router(lifespan=lifespan)

    async def fast(scope: Scope, receive: Receive, send: Send) -> None:
        await respond(send, 200, b"fast")

    async def slow(scope: Scope, receive: Receive, send: Send) -> None:
        started.set()
        await release.wait()
        events.append("slow.done")
        await respond(send, 200, b"slow")

    router.add_route("/fast", fast)
    router.add_route("/slow", slow)
    server = Server(router)
    holder.append(server)
    ready = asyncio.Event()
    serve_task = asyncio.create_task(server.serve(ready, grace=5.0))
    await asyncio.wait_for(ready.wait(), 3)
    remove = install_signal_handlers(server)
    try:
        idle_reader, idle_writer = await connect(server)
        idle_writer.write(get("/fast"))
        assert (await read_response(idle_reader)).body == b"fast"
        busy_reader, busy_writer = await connect(server)
        busy_writer.write(get("/slow"))
        await asyncio.wait_for(started.wait(), 3)

        signal.raise_signal(signal.SIGTERM)

        assert await asyncio.wait_for(idle_reader.read(), 3) == b""
        with pytest.raises(ConnectionRefusedError):
            await asyncio.open_connection("127.0.0.1", server.port)
        assert not serve_task.done()
        release.set()
        resp = await read_response(busy_reader)
        assert (resp.status, resp.body, resp.header("connection")) == (200, b"slow", "close")
        assert await asyncio.wait_for(busy_reader.read(), 3) == b""
        await asyncio.wait_for(serve_task, 3)
        assert events == ["slow.done", "lifespan.shutdown connections=0"]
        await close(idle_writer)
        await close(busy_writer)
    finally:
        remove()
        if not serve_task.done():
            server.request_shutdown()
            release.set()
            await asyncio.wait_for(serve_task, 5)


@pytest.mark.socket
@pytest.mark.asyncio
async def test_grace_timeout_cancels_a_stuck_handler_and_still_runs_lifespan_shutdown() -> None:
    events: list[str] = []
    started = asyncio.Event()

    async def stuck(scope: Scope, receive: Receive, send: Send) -> None:
        started.set()
        try:
            await asyncio.Event().wait()
        except asyncio.CancelledError:
            events.append("cancelled")
            raise

    server = Server(http_only(stuck))
    await server.start()
    reader, writer = await connect(server)
    writer.write(get("/"))
    await asyncio.wait_for(started.wait(), 3)
    began = time.monotonic()
    await server.shutdown(grace=0.2)
    elapsed = time.monotonic() - began
    assert events == ["cancelled"]
    assert 0.15 <= elapsed < 2.0
    with contextlib.suppress(ConnectionResetError):
        assert await asyncio.wait_for(reader.read(), 3) == b""
    assert server.connections == set()
    await close(writer)
