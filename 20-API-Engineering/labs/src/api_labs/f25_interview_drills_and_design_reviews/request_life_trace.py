"""Trace one request through every layer between ``curl`` and the database, in process.

Each layer is reproduced with the real library or the real wire format, and no socket is opened:

* DNS: the RFC 1035 query message ``curl`` hands to the resolver.
* TLS 1.3: a real ``ssl`` handshake over ``MemoryBIO`` with ALPN, plus a ClientHello parser.
* HTTP/2: ``h2`` client and server state machines, and the translation an edge proxy performs
  before it speaks HTTP/1.1 to Uvicorn (Uvicorn has no HTTP/2 implementation).
* Uvicorn: ``HttpToolsProtocol`` (httptools/llhttp) driven with raw bytes over a memory transport.
* Starlette middleware, FastAPI routing and dependency injection, pydantic validation.
* asyncpg: the extended-query messages (Parse, Describe, Flush, Bind, Execute, Sync).
"""

from __future__ import annotations

import asyncio
import datetime as dt
import selectors
import ssl
import struct
import threading
from contextlib import contextmanager, suppress
from dataclasses import dataclass, field
from types import SimpleNamespace
from typing import TYPE_CHECKING, Annotated, Any

import h2.config
import h2.connection
import h2.events
import httptools
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID
from fastapi import Depends, FastAPI, Request
from fastapi._compat import v2 as fastapi_compat_v2
from hyperframe.frame import Frame
from pydantic import BaseModel, TypeAdapter
from starlette import requests as starlette_requests
from starlette.middleware import Middleware
from starlette.middleware.body_limit import RequestBodyLimitMiddleware
from uvicorn.config import Config
from uvicorn.protocols.http.httptools_impl import HttpToolsProtocol
from uvicorn.server import ServerState

if TYPE_CHECKING:
    from collections.abc import AsyncIterator, Callable, Generator

    from starlette.types import ASGIApp, Message, Receive, Scope, Send

# ---------------------------------------------------------------------------------------------
# Layer 1: DNS (RFC 1035 Section 4.1) and Happy Eyeballs timers (RFC 8305 Sections 3 and 5)
# ---------------------------------------------------------------------------------------------

RESOLUTION_DELAY_MS = 50  # RFC 8305 Section 3: recommended wait for AAAA after an A answer
CONNECTION_ATTEMPT_DELAY_MS = 250  # RFC 8305 Section 5: recommended delay between attempts
QTYPE_A = 1
QTYPE_AAAA = 28
QCLASS_IN = 1


def encode_qname(name: str) -> bytes:
    """RFC 1035 Section 4.1.2: length-prefixed labels, terminated by the zero-length root label."""
    out = bytearray()
    for label in name.rstrip(".").split("."):
        raw = label.encode("ascii")
        if not 1 <= len(raw) <= 63:
            raise ValueError(f"label length {len(raw)} outside 1..63: {label!r}")
        out.append(len(raw))
        out += raw
    out.append(0)
    return bytes(out)


def dns_query(name: str, qtype: int, query_id: int) -> bytes:
    """A standard recursive query: header (RFC 1035 Section 4.1.1) plus one question."""
    flags = 0x0100  # QR=0 (query), OPCODE=0 (QUERY), RD=1 (recursion desired)
    header = struct.pack("!HHHHHH", query_id, flags, 1, 0, 0, 0)
    return header + encode_qname(name) + struct.pack("!HH", qtype, QCLASS_IN)


@dataclass(frozen=True, slots=True)
class DnsHeader:
    query_id: int
    is_response: bool
    opcode: int
    recursion_desired: bool
    qdcount: int
    ancount: int


def parse_dns_header(message: bytes) -> DnsHeader:
    query_id, flags, qdcount, ancount, _ns, _ar = struct.unpack("!HHHHHH", message[:12])
    return DnsHeader(
        query_id=query_id,
        is_response=bool(flags & 0x8000),
        opcode=(flags >> 11) & 0xF,
        recursion_desired=bool(flags & 0x0100),
        qdcount=qdcount,
        ancount=ancount,
    )


# ---------------------------------------------------------------------------------------------
# Layer 2: TLS 1.3 with ALPN over MemoryBIO (RFC 9846 Section 2, RFC 7301 Section 3)
# ---------------------------------------------------------------------------------------------

SERVER_NAME = "api.example.test"
EXT_SERVER_NAME = 0
EXT_ALPN = 16
EXT_SUPPORTED_VERSIONS = 43
EXT_KEY_SHARE = 51


@dataclass(frozen=True, slots=True)
class ClientHello:
    record_type: int
    record_legacy_version: int
    legacy_version: int
    session_id_length: int
    cipher_suites: tuple[int, ...]
    extensions: dict[int, bytes]

    @property
    def sni(self) -> str:
        """RFC 6066 Section 3: ServerNameList with one host_name(0) entry."""
        data = self.extensions[EXT_SERVER_NAME]
        name_len = struct.unpack("!H", data[3:5])[0]
        return data[5 : 5 + name_len].decode("ascii")

    @property
    def key_share_groups(self) -> list[int]:
        return _key_share_groups(self.extensions[EXT_KEY_SHARE])

    @property
    def alpn(self) -> list[str]:
        """RFC 7301 Section 3.1: ProtocolNameList in descending preference order."""
        data = self.extensions[EXT_ALPN]
        total = struct.unpack("!H", data[:2])[0]
        names: list[str] = []
        pos = 2
        while pos < 2 + total:
            size = data[pos]
            names.append(data[pos + 1 : pos + 1 + size].decode("ascii"))
            pos += 1 + size
        return names


def _key_share_groups(data: bytes) -> list[int]:
    """RFC 9846 Section 4.3.8: KeyShareClientHello is a list of (group, key_exchange) entries."""
    total = struct.unpack("!H", data[:2])[0]
    groups: list[int] = []
    pos = 2
    while pos < 2 + total:
        group, size = struct.unpack("!HH", data[pos : pos + 4])
        groups.append(group)
        pos += 4 + size
    return groups


def parse_client_hello(record: bytes) -> ClientHello:
    """Parse a TLSPlaintext record holding a ClientHello (RFC 9846 Sections 4.2.2 and 5.1)."""
    record_type, record_version, record_len = struct.unpack("!BHH", record[:5])
    body = record[5 : 5 + record_len]
    if body[0] != 1:
        raise ValueError("handshake type is not client_hello(1)")
    pos = 4  # handshake type (1) + uint24 length
    legacy_version = struct.unpack("!H", body[pos : pos + 2])[0]
    pos += 2 + 32  # legacy_version + random
    sid_len = body[pos]
    pos += 1 + sid_len
    suites_len = struct.unpack("!H", body[pos : pos + 2])[0]
    pos += 2
    suites = struct.unpack(f"!{suites_len // 2}H", body[pos : pos + suites_len])
    pos += suites_len
    comp_len = body[pos]
    pos += 1 + comp_len
    ext_total = struct.unpack("!H", body[pos : pos + 2])[0]
    pos += 2
    extensions: dict[int, bytes] = {}
    end = pos + ext_total
    while pos < end:
        ext_type, ext_len = struct.unpack("!HH", body[pos : pos + 4])
        extensions[ext_type] = body[pos + 4 : pos + 4 + ext_len]
        pos += 4 + ext_len
    return ClientHello(
        record_type, record_version, legacy_version, sid_len, tuple(suites), extensions
    )


def make_self_signed_certificate(hostname: str = SERVER_NAME) -> tuple[bytes, bytes]:
    """PEM certificate and private key (P-256) for ``hostname``, valid around a fixed date."""
    key = ec.generate_private_key(ec.SECP256R1())
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, hostname)])
    not_before = dt.datetime(2026, 1, 1, tzinfo=dt.UTC)
    cert = (
        x509.CertificateBuilder()
        .subject_name(name)
        .issuer_name(name)
        .public_key(key.public_key())
        .serial_number(1)
        .not_valid_before(not_before)
        .not_valid_after(not_before + dt.timedelta(days=36500))
        .add_extension(x509.SubjectAlternativeName([x509.DNSName(hostname)]), critical=False)
        .add_extension(x509.BasicConstraints(ca=True, path_length=None), critical=True)
        .sign(key, hashes.SHA256())
    )
    cert_pem = cert.public_bytes(serialization.Encoding.PEM)
    key_pem = key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    )
    return cert_pem, key_pem


@dataclass(slots=True)
class TlsOutcome:
    version: str
    cipher: str
    alpn: str | None
    flights: list[tuple[str, bytes]] = field(default_factory=list[tuple[str, bytes]])

    @property
    def client_hello(self) -> ClientHello:
        return parse_client_hello(self.flights[0][1])

    @property
    def directions(self) -> list[str]:
        return [direction for direction, _ in self.flights]


def tls13_handshake(
    client_alpn: list[str], server_alpn: list[str], cert_pem: bytes, key_pem: bytes
) -> TlsOutcome:
    """Run a full TLS 1.3 handshake between two in-memory endpoints and record every flight."""
    import tempfile
    from pathlib import Path

    server_ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    server_ctx.minimum_version = ssl.TLSVersion.TLSv1_3
    with tempfile.TemporaryDirectory() as tmp:
        cert_file, key_file = Path(tmp, "c.pem"), Path(tmp, "k.pem")
        cert_file.write_bytes(cert_pem)
        key_file.write_bytes(key_pem)
        server_ctx.load_cert_chain(str(cert_file), str(key_file))
    server_ctx.set_alpn_protocols(server_alpn)

    client_ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    client_ctx.minimum_version = ssl.TLSVersion.TLSv1_3
    client_ctx.load_verify_locations(cadata=cert_pem.decode("ascii"))
    client_ctx.set_alpn_protocols(client_alpn)

    c_in, c_out = ssl.MemoryBIO(), ssl.MemoryBIO()
    s_in, s_out = ssl.MemoryBIO(), ssl.MemoryBIO()
    client = client_ctx.wrap_bio(c_in, c_out, server_hostname=SERVER_NAME)
    server = server_ctx.wrap_bio(s_in, s_out, server_side=True)

    outcome = TlsOutcome(version="", cipher="", alpn=None)
    for _ in range(8):
        for side, bio_out, peer_in, direction in (
            (client, c_out, s_in, "c->s"),
            (server, s_out, c_in, "s->c"),
        ):
            with suppress(ssl.SSLWantReadError):
                side.do_handshake()
            pending = bio_out.read()
            if pending:
                outcome.flights.append((direction, pending))
                peer_in.write(pending)
        if client.version() is not None and server.version() is not None:
            try:
                client.do_handshake()
                server.do_handshake()
            except ssl.SSLWantReadError:
                continue
            pending = c_out.read()
            if pending:
                outcome.flights.append(("c->s", pending))
            break
    cipher = client.cipher()
    outcome.version = client.version() or ""
    outcome.cipher = cipher[0] if cipher else ""
    outcome.alpn = client.selected_alpn_protocol()
    return outcome


# ---------------------------------------------------------------------------------------------
# Layer 3: HTTP/2 frames (RFC 9113) and the edge hop that turns them into HTTP/1.1
# ---------------------------------------------------------------------------------------------

H2_PREFACE = b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"  # RFC 9113 Section 3.4
FRAME_TYPE_NAMES = {0: "DATA", 1: "HEADERS", 4: "SETTINGS", 8: "WINDOW_UPDATE"}


def split_h2_frames(data: bytes) -> list[tuple[str, tuple[str, ...], int, int]]:
    """Split a byte stream into frames: (type name, flag names, stream id, payload length)."""
    if data.startswith(H2_PREFACE):
        data = data[len(H2_PREFACE) :]
    frames: list[tuple[str, tuple[str, ...], int, int]] = []
    pos = 0
    while pos < len(data):
        frame: Any
        frame, length = Frame.parse_frame_header(memoryview(data[pos : pos + 9]))
        name = FRAME_TYPE_NAMES.get(int(frame.type), str(frame.type))
        frames.append((name, tuple(sorted(frame.flags)), frame.stream_id, length))
        pos += 9 + length
    return frames


@dataclass(slots=True)
class H2Exchange:
    client_bytes: bytes
    request_headers: list[tuple[str, str]]
    request_body: bytes
    server_events: list[str]


def h2_request(method: str, path: str, authority: str, body: bytes = b"") -> H2Exchange:
    """Drive a real ``h2`` client into a real ``h2`` server and capture the client's bytes."""
    client = h2.connection.H2Connection(h2.config.H2Configuration(client_side=True))
    server = h2.connection.H2Connection(h2.config.H2Configuration(client_side=False))
    client.initiate_connection()
    headers = [
        (":method", method),
        (":scheme", "https"),
        (":authority", authority),
        (":path", path),
    ]
    if body:
        headers += [("content-type", "application/json"), ("content-length", str(len(body)))]
    client.send_headers(1, headers, end_stream=not body)
    if body:
        client.send_data(1, body, end_stream=True)
    wire = client.data_to_send()
    events = server.receive_data(wire)
    received: list[tuple[str, str]] = []
    data = bytearray()
    names: list[str] = []
    for event in events:
        names.append(type(event).__name__)
        if isinstance(event, h2.events.RequestReceived):
            received = [(_text(k), _text(v)) for k, v in event.headers]
        elif isinstance(event, h2.events.DataReceived):
            data += event.data
    return H2Exchange(wire, received, bytes(data), names)


def _text(value: bytes | str) -> str:
    return value.decode("ascii") if isinstance(value, bytes) else value


def h2_to_http11(headers: list[tuple[str, str]], body: bytes) -> bytes:
    """What a TLS-terminating proxy writes upstream (RFC 9113 Section 8.3.1, bullet ``:authority``).

    The proxy MUST build ``Host`` from ``:authority`` and drop every pseudo-header field.
    """
    pseudo = {k: v for k, v in headers if k.startswith(":")}
    lines = [f"{pseudo[':method']} {pseudo[':path']} HTTP/1.1", f"Host: {pseudo[':authority']}"]
    for name, value in headers:
        if not name.startswith(":") and name != "content-length":
            lines.append(f"{name}: {value}")
    if body:
        lines.append(f"Content-Length: {len(body)}")
    return ("\r\n".join(lines) + "\r\n\r\n").encode("ascii") + body


# ---------------------------------------------------------------------------------------------
# Layer 4: the event loop's readiness mechanism
# ---------------------------------------------------------------------------------------------


def default_selector_name() -> str:
    """``EpollSelector`` on Linux, ``KqueueSelector`` on macOS and the BSDs (``selectors``)."""
    return selectors.DefaultSelector.__name__


# ---------------------------------------------------------------------------------------------
# Layer 5: Uvicorn's httptools protocol over a memory transport (no sockets)
# ---------------------------------------------------------------------------------------------


class MemoryTransport(asyncio.Transport):
    """Collects the bytes the protocol writes, as a socket transport would send them."""

    def __init__(self, loop: asyncio.AbstractEventLoop) -> None:
        super().__init__()
        self.loop = loop
        self.protocol: asyncio.BaseProtocol | None = None
        self.output = bytearray()
        self.closed = False

    def write(self, data: bytes | bytearray | memoryview[int]) -> None:
        self.output += data

    def close(self) -> None:
        if not self.closed:
            self.closed = True
            if self.protocol is not None:
                self.loop.call_soon(self.protocol.connection_lost, None)

    def is_closing(self) -> bool:
        return self.closed

    def pause_reading(self) -> None:
        return None

    def resume_reading(self) -> None:
        return None

    def get_extra_info(self, name: str, default: Any = None) -> Any:
        return default

    def set_protocol(self, protocol: asyncio.BaseProtocol) -> None:
        self.protocol = protocol


SERVE_LIMIT_S = 30.0


async def serve_bytes(app: ASGIApp, request_bytes: bytes) -> bytes:
    """Feed ``request_bytes`` to Uvicorn's ``HttpToolsProtocol`` and return the response bytes."""
    loop = asyncio.get_running_loop()
    config = Config(app=app, http="httptools", lifespan="off", log_level="critical")
    config.load()
    state = ServerState()
    state.default_headers = [(b"server", b"uvicorn")]  # Server.on_tick also adds ``date``
    protocol = HttpToolsProtocol(
        config=config,
        server_state=state,
        app_state={},
        _loop=loop,
    )
    transport = MemoryTransport(loop)
    transport.set_protocol(protocol)
    protocol.connection_made(transport)
    protocol.data_received(request_bytes)
    # Wait for the ASGI call itself to return, middleware exits and yield-dependency teardown
    # included, rather than for a fixed number of loop turns: the sync dependency runs in an
    # AnyIO worker thread, which a loaded host can delay past any turn count. The timeout only
    # turns a hung app into an error.
    if state.tasks:
        async with asyncio.timeout(SERVE_LIMIT_S):
            await asyncio.wait(set(state.tasks))
    for _ in range(5):
        await asyncio.sleep(0)  # let the transport's scheduled close callbacks run
    protocol.connection_lost(None)
    return bytes(transport.output)


def parse_http1_response(wire: bytes) -> tuple[int, dict[str, str], bytes]:
    """Parse one HTTP/1.1 response with ``Content-Length`` framing (RFC 9112 Section 6.3 item 6)."""
    head, _, rest = wire.partition(b"\r\n\r\n")
    lines = head.decode("latin-1").split("\r\n")
    status = int(lines[0].split(" ")[1])
    headers = {k.lower(): v for k, v in (line.split(": ", 1) for line in lines[1:])}
    length = int(headers.get("content-length", "0"))
    return status, headers, rest[:length]


def httptools_events(request_bytes: bytes) -> list[str]:
    """Callback order of the httptools (llhttp) parser for one request, as Uvicorn sees it."""
    events: list[str] = []

    class Callbacks:
        def on_message_begin(self) -> None:
            events.append("on_message_begin")

        def on_url(self, url: bytes) -> None:
            events.append(f"on_url {url.decode()}")

        def on_header(self, name: bytes, value: bytes) -> None:
            events.append(f"on_header {name.decode().lower()}")

        def on_headers_complete(self) -> None:
            events.append("on_headers_complete")

        def on_body(self, body: bytes) -> None:
            events.append(f"on_body {len(body)}")

        def on_message_complete(self) -> None:
            events.append("on_message_complete")

    parser = httptools.HttpRequestParser(Callbacks())
    parser.feed_data(request_bytes)
    return events


# ---------------------------------------------------------------------------------------------
# Layers 6-9: Starlette middleware, FastAPI routing and DI, pydantic, and an asyncpg-shaped pool
# ---------------------------------------------------------------------------------------------


class OrderIn(BaseModel):
    sku: str
    qty: int


class OrderOut(BaseModel):
    id: int
    sku: str
    qty: int


class Trace:
    """An ordered, append-only event log shared by every layer of one request."""

    def __init__(self) -> None:
        self.events: list[str] = []
        self.thread_names: dict[str, str] = {}

    def add(self, event: str) -> None:
        self.events.append(event)


def _short(message: Message) -> str:
    kind = message["type"]
    if kind == "http.request":
        return f"{kind} body={len(message.get('body', b''))} more={message.get('more_body', False)}"
    if kind == "http.response.start":
        return f"{kind} status={message['status']}"
    return f"{kind} body={len(message.get('body', b''))} more={message.get('more_body', False)}"


class TracingASGI:
    """The outermost wrapper: what the server sees at the ASGI boundary."""

    def __init__(self, app: ASGIApp, trace: Trace) -> None:
        self.app = app
        self.trace = trace

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        self.trace.add(
            f"asgi.scope {scope['method']} {scope['path']} http/{scope['http_version']}"
            f" query={scope['query_string'].decode()!r}"
        )

        async def traced_receive() -> Message:
            message = await receive()
            self.trace.add(f"asgi.receive {_short(message)}")
            return message

        async def traced_send(message: Message) -> None:
            self.trace.add(f"asgi.send {_short(message)}")
            await send(message)

        await self.app(scope, traced_receive, traced_send)


class NamedMiddleware:
    """A pure ASGI middleware that logs entry and exit around the inner application."""

    def __init__(self, app: ASGIApp, name: str, trace: Trace) -> None:
        self.app = app
        self.name = name
        self.trace = trace

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        self.trace.add(f"middleware.{self.name}.enter")
        await self.app(scope, receive, send)
        self.trace.add(f"middleware.{self.name}.exit")


class FakePostgres:
    """A pool whose ``fetchrow`` records the SQL and the asyncpg wire messages it would send."""

    def __init__(self, trace: Trace) -> None:
        self.trace = trace
        self.prepared: dict[str, str] = {}
        self.wire: list[bytes] = []

    async def fetchrow(self, sql: str, *args: object) -> dict[str, object]:
        self.trace.add(f"db.fetchrow args={args}")
        name = self.prepared.get(sql)
        if name is None:
            name = f"__asyncpg_stmt_{len(self.prepared) + 1:x}__"
            self.prepared[sql] = name
            self.wire.append(parse_describe_flush(name, sql))
            self.trace.add("db.wire Parse+Describe+Flush (round trip 1)")
        # asyncpg ``Connection.fetchrow`` calls ``_execute(query, args, 1, ...)``: Execute limit 1.
        self.wire.append(bind_execute_sync("", name, [str(a).encode() for a in args], limit=1))
        self.trace.add("db.wire Bind+Execute+Sync (round trip)")
        await asyncio.sleep(0)
        return {"id": 7, "sku": args[0], "qty": args[1]}


def _cstr(text: str) -> bytes:
    return text.encode("utf-8") + b"\x00"


def _message(tag: bytes, payload: bytes) -> bytes:
    """PostgreSQL frontend message: one tag byte, Int32 length that includes itself, payload."""
    return tag + struct.pack("!I", len(payload) + 4) + payload


def parse_describe_flush(statement: str, sql: str) -> bytes:
    """What asyncpg ``_prepare_and_describe`` writes: Parse, Describe(Statement), Flush."""
    parse = _message(b"P", _cstr(statement) + _cstr(sql) + struct.pack("!H", 0))
    describe = _message(b"D", b"S" + _cstr(statement))
    flush = _message(b"H", b"")
    return parse + describe + flush


def bind_execute_sync(portal: str, statement: str, params: list[bytes], limit: int = 0) -> bytes:
    """What asyncpg ``_send_bind_message`` writes: Bind, Execute(limit), Sync in one packet.

    Execute's row limit 0 means "no limit" (PostgreSQL message formats); ``fetchrow`` sends 1.
    Text parameter format codes keep the bytes readable; asyncpg's codecs mostly send binary.
    """
    values = b"".join(struct.pack("!i", len(p)) + p for p in params)
    bind_body = (
        _cstr(portal)
        + _cstr(statement)
        + struct.pack("!H", 0)  # parameter format codes: none -> all text
        + struct.pack("!H", len(params))
        + values
        + struct.pack("!H", 0)  # result format codes: none -> all text
    )
    return (
        _message(b"B", bind_body)
        + _message(b"E", _cstr(portal) + struct.pack("!I", limit))
        + _message(b"S", b"")
    )


def split_pg_messages(data: bytes) -> list[tuple[str, int]]:
    """Split a frontend byte stream into (tag, declared length) pairs."""
    out: list[tuple[str, int]] = []
    pos = 0
    while pos < len(data):
        tag = chr(data[pos])
        (length,) = struct.unpack("!I", data[pos + 1 : pos + 5])
        out.append((tag, length))
        pos += 1 + length
    return out


@dataclass(slots=True)
class Stack:
    app: FastAPI
    entry: ASGIApp
    trace: Trace
    db: FakePostgres


async def get_db(request: Request) -> AsyncIterator[FakePostgres]:
    """A ``yield`` dependency: setup before the endpoint, teardown after the response is sent."""
    trace: Trace = request.app.state.trace
    trace.add("dependency.get_db.setup")
    try:
        yield request.app.state.db
    finally:
        trace.add("dependency.get_db.teardown")


def current_tenant(request: Request) -> str:
    """A plain ``def`` dependency: FastAPI runs it in the AnyIO worker thread pool."""
    trace: Trace = request.app.state.trace
    trace.thread_names["current_tenant"] = threading.current_thread().name
    trace.add("dependency.current_tenant")
    return "tenant-a"


def build_stack() -> Stack:
    """A FastAPI app with two middlewares, a yield dependency, a sync dependency, and a model."""
    trace = Trace()
    db = FakePostgres(trace)
    middleware = [
        Middleware(NamedMiddleware, name="outer", trace=trace),
        Middleware(NamedMiddleware, name="inner", trace=trace),
    ]
    app = FastAPI(middleware=middleware)
    app.state.trace = trace
    app.state.db = db

    @app.post("/orders/{customer_id}", response_model=OrderOut, status_code=201)
    async def create_order(
        customer_id: int,
        order: OrderIn,
        pool: Annotated[FakePostgres, Depends(get_db)],
        tenant: Annotated[str, Depends(current_tenant)],
        dry_run: bool = False,
    ) -> dict[str, object]:
        trace.thread_names["endpoint"] = threading.current_thread().name
        trace.add(
            f"endpoint customer_id={customer_id!r} order={order!r}"
            f" tenant={tenant} dry_run={dry_run!r}"
        )
        return await pool.fetchrow("INSERT INTO orders ...", order.sku, order.qty)

    return Stack(app=app, entry=TracingASGI(app, trace), trace=trace, db=db)


def build_body_limited_app(max_body_size: int, calls: list[str]) -> FastAPI:
    """FastAPI has no ``max_body_size`` argument; the limit is explicit Starlette middleware."""
    app = FastAPI(middleware=[Middleware(RequestBodyLimitMiddleware, max_body_size=max_body_size)])

    @app.post("/echo")
    async def echo(order: OrderIn) -> OrderIn:
        calls.append("echo")
        return order

    return app


@contextmanager
def spy_on_parsing(trace: Trace) -> Generator[None]:
    """Record the JSON decode, the field validation, and the JSON dump FastAPI performs.

    ``starlette.requests`` calls ``json.loads`` through its module global ``json``, and FastAPI's
    ``ModelField`` calls the TypeAdapter through ``validate`` and ``serialize_json``.
    """
    import json as real_json

    requests_module: Any = starlette_requests
    model_field: Any = fastapi_compat_v2.ModelField
    type_adapter: Any = TypeAdapter
    original_validate = model_field.validate
    original_serialize_json = model_field.serialize_json
    original_validate_json = type_adapter.validate_json

    def loads(data: bytes | str) -> Any:
        trace.add("starlette.Request.json json.loads (CPython json module)")
        return real_json.loads(data)

    def validate(self: Any, value: Any, values: Any = None, *, loc: tuple[Any, ...] = ()) -> Any:
        trace.add(f"fastapi.ModelField.validate loc={loc!r} input={type(value).__name__}")
        return original_validate(self, value, {} if values is None else values, loc=loc)

    def serialize_json(self: Any, value: Any, **kwargs: Any) -> Any:
        trace.add(f"fastapi.ModelField.serialize_json value={type(value).__name__}")
        return original_serialize_json(self, value, **kwargs)

    def validate_json(self: Any, *args: Any, **kwargs: Any) -> Any:
        trace.add("pydantic.TypeAdapter.validate_json (Rust JSON parser)")
        return original_validate_json(self, *args, **kwargs)

    original_json = requests_module.json
    requests_module.json = SimpleNamespace(loads=loads, JSONDecodeError=real_json.JSONDecodeError)
    model_field.validate = validate
    model_field.serialize_json = serialize_json
    type_adapter.validate_json = validate_json
    try:
        yield
    finally:
        requests_module.json = original_json
        model_field.validate = original_validate
        model_field.serialize_json = original_serialize_json
        type_adapter.validate_json = original_validate_json


def middleware_chain(app: FastAPI) -> list[str]:
    """Class names from the outermost ASGI callable to the router, as ``__call__`` reaches them."""
    names: list[str] = []
    node: Any = app.build_middleware_stack()
    while node is not None:
        names.append(type(node).__name__)
        if node is app.router:
            break
        node = getattr(node, "app", None)
    return names


def run_on(loop_factory: Callable[[], asyncio.AbstractEventLoop], coro: Any) -> Any:
    """Run ``coro`` to completion on a fresh loop made by ``loop_factory``."""
    loop = loop_factory()
    try:
        return loop.run_until_complete(coro)
    finally:
        loop.close()
