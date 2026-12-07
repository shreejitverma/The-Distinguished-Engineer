"""Reference numbers for API engineering: physics, round trips, limits, costs, and ceilings.

Pure functions encode the arithmetic behind each number.
``observed_limits`` reads the pinned libraries so the note's limits table cannot drift.
``run_suite`` measures per-operation costs on the machine that runs it, timing every operation
round by round so that host load lands on all of them alike.
"""

from __future__ import annotations

import asyncio
import contextlib
import functools
import hashlib
import hmac
import importlib
import inspect
import json
import math
import socket
import sqlite3
import ssl
import sys
import tempfile
import threading
import time
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import TYPE_CHECKING, Any, Literal

import msgspec
import orjson

if TYPE_CHECKING:
    from collections.abc import Awaitable, Callable, Mapping, Sequence

    from starlette.requests import Request

SPEED_OF_LIGHT_KM_S = 299_792.458
FIBER_INDEX = 1.5  # modelling assumption: light in glass travels at c / 1.5, about 200,000 km/s
EARTH_RADIUS_KM = 6371.0  # mean radius; an approximation, the error is well under 1 percent

Transport = Literal["tcp", "tcp+tls1.2", "tcp+tls1.3", "quic"]


def great_circle_km(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Haversine distance between two points given in degrees."""
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dphi, dlam = p2 - p1, math.radians(lon2 - lon1)
    h = math.sin(dphi / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dlam / 2) ** 2
    return 2 * EARTH_RADIUS_KM * math.asin(min(1.0, math.sqrt(h)))


def fiber_one_way_ms(distance_km: float, index: float = FIBER_INDEX) -> float:
    """Propagation delay over ``distance_km`` of fiber; a floor, real routes are longer."""
    return distance_km / (SPEED_OF_LIGHT_KM_S / index) * 1000.0


def min_rtt_ms(distance_km: float, index: float = FIBER_INDEX) -> float:
    """Round-trip floor on a straight fiber of ``distance_km``."""
    return 2.0 * fiber_one_way_ms(distance_km, index)


def round_trips_to_first_byte(
    transport: Transport,
    *,
    resumed: bool = False,
    early_data: bool = False,
    tcp_fast_open: bool = False,
) -> int:
    """Network round trips from the first packet until the first response byte arrives.

    Counts only propagation round trips: no DNS, no server think time, no serialization.
    A client request that rides the first flight (0-RTT, TCP Fast Open) removes its own wait.
    """
    if early_data and not resumed:
        raise ValueError("early data needs a resumed session")
    if early_data and transport in ("tcp", "tcp+tls1.2"):
        raise ValueError(f"{transport} has no early data")
    if tcp_fast_open and transport == "quic":
        raise ValueError("QUIC does not run over TCP")
    tcp = 0 if tcp_fast_open else 1
    crypto = {"tcp": 0, "tcp+tls1.2": 1 if resumed else 2, "tcp+tls1.3": 1, "quic": 1}[transport]
    if transport == "quic":
        tcp = 0
    if early_data:
        crypto = 0
    return tcp + crypto + 1


def initial_window_tcp(mss: int = 1460) -> int:
    """RFC 6928 Section 2 equation (1): min(10*MSS, max(2*MSS, 14600))."""
    return min(10 * mss, max(2 * mss, 14600))


def initial_window_quic(max_datagram_size: int = 1200) -> int:
    """RFC 9002 Section 7.2: ten datagrams, capped at max(14720, 2 * datagram)."""
    return min(10 * max_datagram_size, max(14_720, 2 * max_datagram_size))


def slow_start_rounds(payload_bytes: int, initial_window: int) -> int:
    """Round trips to send ``payload_bytes`` with cwnd doubling each round and no loss."""
    if payload_bytes < 0 or initial_window <= 0:
        raise ValueError("payload must be >= 0 and window > 0")
    rounds, sent, window = 0, 0, initial_window
    while sent < payload_bytes:
        sent += window
        window *= 2
        rounds += 1
    return rounds


def field_section_size(fields: Sequence[tuple[str, str]]) -> int:
    """HTTP/2 and HTTP/3 field section size: name + value octets + 32 per field line."""
    return sum(len(n.encode()) + len(v.encode()) + 32 for n, v in fields)


def http1_head_size(request_line: str, fields: Sequence[tuple[str, str]]) -> int:
    """Octets of an HTTP/1.1 request head on the wire, including the final blank line."""
    size = len(request_line.encode()) + 2
    size += sum(len(n.encode()) + 2 + len(v.encode()) + 2 for n, v in fields)
    return size + 2


def base64_size(n_bytes: int) -> int:
    """Padded base64 length (RFC 4648 Section 4): four characters per started 3-byte group."""
    return 4 * math.ceil(n_bytes / 3)


def exceeds_ijson_range(value: int) -> bool:
    """True when ``value`` is outside the I-JSON integer range of +/- (2**53 - 1), RFC 7493 2.2."""
    return abs(value) > 2**53 - 1


# --- Throughput ceilings ---------------------------------------------------------------------


def max_rps(concurrency: int, service_time_s: float) -> float:
    """Saturation throughput of ``concurrency`` independent servers: c / S."""
    return concurrency / service_time_s


def littles_law_concurrency(rps: float, latency_s: float) -> float:
    """Little's law, L = lambda * W: average number of requests in the system."""
    return rps * latency_s


def mm1_response_time(service_time_s: float, utilization: float) -> float:
    """M/M/1 mean response time S / (1 - rho)."""
    if not 0.0 <= utilization < 1.0:
        raise ValueError("utilization must be in [0, 1)")
    return service_time_s / (1.0 - utilization)


def erlang_c(servers: int, offered_load: float) -> float:
    """Probability an arrival waits in an M/M/c queue; ``offered_load`` is lambda * S in erlangs."""
    if offered_load >= servers:
        return 1.0
    top = offered_load**servers / math.factorial(servers) * servers / (servers - offered_load)
    return top / (sum(offered_load**k / math.factorial(k) for k in range(servers)) + top)


def mmc_response_time(servers: int, service_time_s: float, rps: float) -> float:
    """M/M/c mean response time S + C(c, A) * S / (c - A)."""
    load = rps * service_time_s
    if load >= servers:
        return math.inf
    return service_time_s + erlang_c(servers, load) * service_time_s / (servers - load)


def workers_for(target_rps: float, service_time_s: float, max_utilization: float = 0.7) -> int:
    """Smallest worker count that keeps utilization at or below ``max_utilization``."""
    return math.ceil(target_rps * service_time_s / max_utilization)


# --- Limits registry ---------------------------------------------------------------------------

DOCUMENTED_LIMITS: Mapping[str, int] = {
    "python.int_max_str_digits": 4300,
    "python.recursion_limit": 1000,
    "h11.max_incomplete_event_size": 16_384,
    "uvicorn.backlog": 2048,
    "uvicorn.timeout_keep_alive": 5,
    "uvicorn.ws_max_size": 16_777_216,
    "uvicorn.flow_control_high_water": 65_536,
    "hypercorn.backlog": 100,
    "hypercorn.keep_alive_timeout": 5,
    "hypercorn.graceful_timeout": 3,
    "hypercorn.h11_max_incomplete_size": 16_384,
    "hypercorn.h2_max_concurrent_streams": 100,
    "hypercorn.h2_max_header_list_size": 65_536,
    "hypercorn.h2_max_inbound_frame_size": 16_384,
    "hypercorn.max_app_queue_size": 10,
    "gunicorn.backlog": 2048,
    "gunicorn.timeout": 30,
    "gunicorn.graceful_timeout": 30,
    "gunicorn.keepalive": 2,
    "gunicorn.worker_connections": 1000,
    "gunicorn.limit_request_line": 4094,
    "gunicorn.limit_request_fields": 100,
    "gunicorn.limit_request_field_size": 8190,
    "granian.http1_header_read_timeout_ms": 30_000,
    "granian.http1_max_buffer_size": 417_792,
    "granian.http2_max_concurrent_streams": 200,
    "granian.http2_max_frame_size": 16_384,
    "granian.http2_initial_stream_window_size": 1_048_576,
    "h2.header_table_size": 4096,
    "h2.max_concurrent_streams": 100,
    "h2.initial_window_size": 65_535,
    "h2.max_frame_size": 16_384,
    "h2.max_header_list_size": 65_536,
    "hpack.decoder_max_header_list_size": 65_536,
    "starlette.max_part_size": 1_048_576,
    "starlette.max_fields": 1000,
    "starlette.max_files": 1000,
    "starlette.spool_max_size": 1_048_576,
    "sqlalchemy.pool_size": 5,
    "sqlalchemy.max_overflow": 10,
    "sqlalchemy.pool_timeout": 30,
    "asyncpg.pool_min_size": 10,
    "asyncpg.pool_max_size": 10,
    "asyncpg.pool_max_queries": 50_000,
}


def _signature_default(obj: Any, parameter: str) -> Any:
    return inspect.signature(obj).parameters[parameter].default


def observed_limits() -> dict[str, int]:
    """Read every limit in ``DOCUMENTED_LIMITS`` from the installed libraries."""
    h11_conn = importlib.import_module("h11._connection")
    flow = importlib.import_module("uvicorn.protocols.http.flow_control")
    uvicorn_cfg = importlib.import_module("uvicorn.config").Config
    hyper = importlib.import_module("hypercorn.config").Config
    gun = importlib.import_module("gunicorn.config").Config().settings
    granian_http = importlib.import_module("granian.http")
    h2_conn = importlib.import_module("h2.connection").H2Connection(
        config=importlib.import_module("h2.config").H2Configuration(client_side=False)
    )
    hpack_decoder = importlib.import_module("hpack").Decoder()
    fp = importlib.import_module("starlette.formparsers")
    req = importlib.import_module("starlette.requests").Request.form
    sa_pool = importlib.import_module("sqlalchemy.pool").QueuePool.__init__
    asyncpg_create = importlib.import_module("asyncpg.pool").create_pool
    h1, h2s = granian_http.HTTP1Settings, granian_http.HTTP2Settings
    local = h2_conn.local_settings
    gun_default = {name: gun[name].default for name in gun}
    return {
        "python.int_max_str_digits": sys.int_info.default_max_str_digits,
        "python.recursion_limit": sys.getrecursionlimit(),
        "h11.max_incomplete_event_size": h11_conn.DEFAULT_MAX_INCOMPLETE_EVENT_SIZE,
        "uvicorn.backlog": _signature_default(uvicorn_cfg.__init__, "backlog"),
        "uvicorn.timeout_keep_alive": _signature_default(
            uvicorn_cfg.__init__, "timeout_keep_alive"
        ),
        "uvicorn.ws_max_size": _signature_default(uvicorn_cfg.__init__, "ws_max_size"),
        "uvicorn.flow_control_high_water": flow.HIGH_WATER_LIMIT,
        "hypercorn.backlog": hyper.backlog,
        "hypercorn.keep_alive_timeout": hyper.keep_alive_timeout,
        "hypercorn.graceful_timeout": hyper.graceful_timeout,
        "hypercorn.h11_max_incomplete_size": hyper.h11_max_incomplete_size,
        "hypercorn.h2_max_concurrent_streams": hyper.h2_max_concurrent_streams,
        "hypercorn.h2_max_header_list_size": hyper.h2_max_header_list_size,
        "hypercorn.h2_max_inbound_frame_size": hyper.h2_max_inbound_frame_size,
        "hypercorn.max_app_queue_size": hyper.max_app_queue_size,
        "gunicorn.backlog": gun_default["backlog"],
        "gunicorn.timeout": gun_default["timeout"],
        "gunicorn.graceful_timeout": gun_default["graceful_timeout"],
        "gunicorn.keepalive": gun_default["keepalive"],
        "gunicorn.worker_connections": gun_default["worker_connections"],
        "gunicorn.limit_request_line": gun_default["limit_request_line"],
        "gunicorn.limit_request_fields": gun_default["limit_request_fields"],
        "gunicorn.limit_request_field_size": gun_default["limit_request_field_size"],
        "granian.http1_header_read_timeout_ms": h1.header_read_timeout,
        "granian.http1_max_buffer_size": h1.max_buffer_size,
        "granian.http2_max_concurrent_streams": h2s.max_concurrent_streams,
        "granian.http2_max_frame_size": h2s.max_frame_size,
        "granian.http2_initial_stream_window_size": h2s.initial_stream_window_size,
        "h2.header_table_size": local[1],
        "h2.max_concurrent_streams": local[3],
        "h2.initial_window_size": local[4],
        "h2.max_frame_size": local[5],
        "h2.max_header_list_size": local[6],
        "hpack.decoder_max_header_list_size": hpack_decoder.max_header_list_size,
        "starlette.max_part_size": _signature_default(req, "max_part_size"),
        "starlette.max_fields": _signature_default(req, "max_fields"),
        "starlette.max_files": _signature_default(req, "max_files"),
        "starlette.spool_max_size": fp.MultiPartParser.spool_max_size,
        "sqlalchemy.pool_size": _signature_default(sa_pool, "pool_size"),
        "sqlalchemy.max_overflow": _signature_default(sa_pool, "max_overflow"),
        "sqlalchemy.pool_timeout": _signature_default(sa_pool, "timeout"),
        "asyncpg.pool_min_size": _signature_default(asyncpg_create, "min_size"),
        "asyncpg.pool_max_size": _signature_default(asyncpg_create, "max_size"),
        "asyncpg.pool_max_queries": _signature_default(asyncpg_create, "max_queries"),
    }


async def default_thread_limiter_tokens() -> int:
    """AnyIO's default worker-thread limiter, which bounds every sync endpoint's concurrency."""
    import anyio.to_thread

    return int(anyio.to_thread.current_default_thread_limiter().total_tokens)


# --- Serialization -----------------------------------------------------------------------------


def sample_records(count: int) -> list[dict[str, Any]]:
    """Deterministic list of small JSON objects shaped like a typical list endpoint."""
    base = datetime(2026, 11, 29, 12, 0, 0, tzinfo=UTC)
    return [
        {
            "id": i,
            "name": f"item-{i:05d}",
            "price": round(i * 1.25, 2),
            "in_stock": i % 2 == 0,
            "tags": ["alpha", "beta"],
            "created": (base + timedelta(seconds=i)).isoformat().replace("+00:00", "Z"),
        }
        for i in range(count)
    ]


class Item(msgspec.Struct):
    """Typed shape of one sample record for typed decoding."""

    id: int
    name: str
    price: float
    in_stock: bool
    tags: list[str]
    created: str


def encoder_sizes(count: int) -> dict[str, int]:
    """Encoded byte length of ``sample_records(count)`` under each encoder."""
    records = sample_records(count)
    return {
        "json_default": len(json.dumps(records).encode()),
        "json_compact": len(json.dumps(records, separators=(",", ":")).encode()),
        "orjson": len(orjson.dumps(records)),
        "msgspec_json": len(msgspec.json.encode(records)),
        "msgspec_msgpack": len(msgspec.msgpack.encode(records)),
    }


# --- Measurement harness -----------------------------------------------------------------------


def _time_batch(fn: Callable[[], object], number: int) -> int:
    start = time.perf_counter_ns()
    for _ in range(number):
        fn()
    return time.perf_counter_ns() - start


async def _time_async_batch(fn: Callable[[], Awaitable[object]], number: int) -> int:
    start = time.perf_counter_ns()
    for _ in range(number):
        await fn()
    return time.perf_counter_ns() - start


def measure_interleaved_ns(
    fns: Mapping[str, Callable[[], object]], *, rounds: int = 5, min_seconds: float = 0.02
) -> dict[str, float]:
    """Best-of-``rounds`` nanoseconds per call for each function, alternating them round by round.

    Each function's batch first doubles until the fastest of three timings of it lasts
    ``min_seconds``, so one preempted timing cannot stop the sizing at a batch of a few calls,
    each of which would then run with cold caches after the other functions; the sizing is not
    counted.
    Every round then times one batch of each function in turn, so a burst of host load lands on
    all of them alike instead of on whichever one was being timed, and each keeps its fastest
    round.
    """
    numbers: dict[str, int] = {}
    for key, fn in fns.items():
        number = 1
        while (
            number < 1 << 24 and min(_time_batch(fn, number) for _ in range(3)) < min_seconds * 1e9
        ):
            number *= 2
        numbers[key] = number
    best = dict.fromkeys(fns, math.inf)
    for _ in range(rounds):
        for key, fn in fns.items():
            best[key] = min(best[key], _time_batch(fn, numbers[key]) / numbers[key])
    return best


def measure_ns(fn: Callable[[], object], *, repeat: int = 5, min_seconds: float = 0.02) -> float:
    """Best-of-``repeat`` nanoseconds per call of one function (``measure_interleaved_ns``)."""
    return measure_interleaved_ns({"fn": fn}, rounds=repeat, min_seconds=min_seconds)["fn"]


async def measure_interleaved_async_ns(
    fns: Mapping[str, Callable[[], Awaitable[object]]],
    *,
    rounds: int = 5,
    min_seconds: float = 0.02,
) -> dict[str, float]:
    """``measure_interleaved_ns`` for awaited calls inside the running event loop."""
    numbers: dict[str, int] = {}
    for key, fn in fns.items():
        number = 1
        while number < 1 << 22 and min([await _time_async_batch(fn, number) for _ in range(3)]) < (
            min_seconds * 1e9
        ):
            number *= 2
        numbers[key] = number
    best = dict.fromkeys(fns, math.inf)
    for _ in range(rounds):
        for key, fn in fns.items():
            best[key] = min(best[key], await _time_async_batch(fn, numbers[key]) / numbers[key])
    return best


# --- ASGI drivers ------------------------------------------------------------------------------

_SCOPE: dict[str, Any] = {
    "type": "http",
    "asgi": {"version": "3.0"},
    "http_version": "1.1",
    "method": "GET",
    "scheme": "http",
    "path": "/",
    "raw_path": b"/",
    "query_string": b"",
    "root_path": "",
    "headers": [(b"host", b"test")],
    "client": ("127.0.0.1", 50000),
    "server": ("test", 80),
}


async def _receive() -> dict[str, Any]:
    return {"type": "http.request", "body": b"", "more_body": False}


async def _discard(message: dict[str, Any]) -> None:
    del message


async def raw_asgi_app(scope: dict[str, Any], receive: Any, send: Any) -> None:
    """The smallest correct HTTP ASGI application: one start message and one body message."""
    del scope, receive
    body = b'{"ok":true}'
    headers = [(b"content-type", b"application/json"), (b"content-length", b"11")]
    await send({"type": "http.response.start", "status": 200, "headers": headers})
    await send({"type": "http.response.body", "body": body})


def build_starlette_app() -> Any:
    """Starlette app with one route returning a prebuilt response (dispatch cost only)."""
    from starlette.applications import Starlette
    from starlette.responses import Response
    from starlette.routing import Route

    async def endpoint(request: Request) -> Response:
        del request
        return Response(b'{"ok":true}', media_type="application/json")

    return Starlette(routes=[Route("/", endpoint)])


def build_fastapi_app() -> Any:
    """FastAPI app with a dict route and a ``response_model`` route over the same data."""
    from fastapi import FastAPI
    from pydantic import BaseModel

    class Out(BaseModel):
        ok: bool

    app = FastAPI()

    @app.get("/")
    async def plain() -> dict[str, bool]:
        return {"ok": True}

    @app.get("/model", response_model=Out)
    async def modeled() -> dict[str, bool]:
        return {"ok": True}

    return app


async def drive_asgi(app: Any, path: str = "/") -> None:
    """Run one request through ``app`` with synthetic receive and send callables."""
    scope = dict(_SCOPE)
    scope["path"] = path
    scope["raw_path"] = path.encode()
    await app(scope, _receive, _discard)


async def asgi_status(app: Any, path: str = "/") -> int:
    """Status code ``app`` answers for ``path`` through the synthetic driver."""
    status = 0

    async def capture(message: dict[str, Any]) -> None:
        nonlocal status
        if message["type"] == "http.response.start":
            status = int(message["status"])

    scope = dict(_SCOPE)
    scope["path"] = path
    scope["raw_path"] = path.encode()
    await app(scope, _receive, capture)
    return status


# --- TLS in memory -----------------------------------------------------------------------------


@dataclass(frozen=True)
class HandshakeResult:
    """Outcome of one in-memory handshake."""

    client_bytes: int
    server_bytes: int
    session: ssl.SSLSession | None
    reused: bool
    version: str | None
    cipher: str | None


class TlsHarness:
    """Two ``ssl.SSLObject`` peers joined by memory BIOs; measures handshake CPU, not network."""

    def __init__(self) -> None:
        from cryptography import x509
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import ec
        from cryptography.x509.oid import NameOID

        key = ec.generate_private_key(ec.SECP256R1())
        name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "localhost")])
        now = datetime(2026, 1, 1, tzinfo=UTC)
        cert = (
            x509.CertificateBuilder()
            .subject_name(name)
            .issuer_name(name)
            .public_key(key.public_key())
            .serial_number(1)
            .not_valid_before(now)
            .not_valid_after(now + timedelta(days=3650))
            .add_extension(x509.SubjectAlternativeName([x509.DNSName("localhost")]), critical=False)
            .sign(key, hashes.SHA256())
        )
        self._tmp = tempfile.TemporaryDirectory(prefix="tls-harness-")
        root = Path(self._tmp.name)
        cert_path, key_path = root / "cert.pem", root / "key.pem"
        cert_path.write_bytes(cert.public_bytes(serialization.Encoding.PEM))
        key_path.write_bytes(
            key.private_bytes(
                serialization.Encoding.PEM,
                serialization.PrivateFormat.PKCS8,
                serialization.NoEncryption(),
            )
        )
        self.cert_der_bytes = len(cert.public_bytes(serialization.Encoding.DER))
        self.server_ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        self.server_ctx.load_cert_chain(cert_path, key_path)
        self.client_ctx = ssl.create_default_context(cafile=str(cert_path))

    def close(self) -> None:
        self._tmp.cleanup()

    def handshake(
        self, version: ssl.TLSVersion, session: ssl.SSLSession | None = None
    ) -> HandshakeResult:
        """One full or resumed handshake and the bytes each side sent."""
        for ctx in (self.client_ctx, self.server_ctx):
            ctx.minimum_version = ctx.maximum_version = version
        c_in, c_out = ssl.MemoryBIO(), ssl.MemoryBIO()
        s_in, s_out = ssl.MemoryBIO(), ssl.MemoryBIO()
        client = self.client_ctx.wrap_bio(c_in, c_out, server_hostname="localhost", session=session)
        server = self.server_ctx.wrap_bio(s_in, s_out, server_side=True)
        sent_c = sent_s = 0
        done_c = done_s = False
        while not (done_c and done_s):
            if not done_c:
                try:
                    client.do_handshake()
                    done_c = True
                except ssl.SSLWantReadError:
                    pass
            data = c_out.read()
            sent_c += len(data)
            if data:
                s_in.write(data)
            if not done_s:
                try:
                    server.do_handshake()
                    done_s = True
                except ssl.SSLWantReadError:
                    pass
            data = s_out.read()
            sent_s += len(data)
            if data:
                c_in.write(data)
        with contextlib.suppress(ssl.SSLWantReadError):
            client.read(1)  # TLS 1.3 delivers the session ticket after the handshake
        cipher = client.cipher()
        return HandshakeResult(
            sent_c,
            sent_s,
            client.session,
            client.session_reused,
            client.version(),
            cipher[0] if cipher else None,
        )


def fits_anti_amplification(server_bytes: int, client_initial_bytes: int = 1200) -> bool:
    """RFC 9000 Section 8: before address validation a server sends at most 3x what it received."""
    return server_bytes <= 3 * client_initial_bytes


# --- Loopback round trip -----------------------------------------------------------------------


def measure_loopback_rtt_us(samples: int = 2000) -> float:
    """Median one-byte TCP ping-pong time over 127.0.0.1 in microseconds."""
    listener = socket.socket()
    listener.bind(("127.0.0.1", 0))
    listener.listen(1)
    port = listener.getsockname()[1]

    def echo() -> None:
        conn, _ = listener.accept()
        with conn:
            conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            while data := conn.recv(1):
                conn.sendall(data)

    thread = threading.Thread(target=echo, daemon=True)
    thread.start()
    times: list[int] = []
    with socket.create_connection(("127.0.0.1", port)) as client:
        client.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        for _ in range(samples):
            start = time.perf_counter_ns()
            client.sendall(b"x")
            client.recv(1)
            times.append(time.perf_counter_ns() - start)
    thread.join(timeout=5)
    listener.close()
    times.sort()
    return times[len(times) // 2] / 1000.0


# --- The suite ---------------------------------------------------------------------------------


async def _async_suite(rounds: int, min_seconds: float) -> dict[str, float]:
    import httpx

    starlette_app, fastapi_app = build_starlette_app(), build_fastapi_app()
    routes: dict[str, tuple[Any, str]] = {
        "asgi.raw": (raw_asgi_app, "/"),
        "asgi.starlette_route": (starlette_app, "/"),
        "asgi.fastapi_dict_route": (fastapi_app, "/"),
        "asgi.fastapi_response_model": (fastapi_app, "/model"),
    }
    cases: dict[str, Callable[[], Awaitable[object]]] = {
        key: functools.partial(drive_asgi, app, path) for key, (app, path) in routes.items()
    }

    async def spawn() -> None:
        await asyncio.create_task(asyncio.sleep(0))

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=starlette_app), base_url="http://test"
    ) as client:
        cases["asgi.httpx_client_starlette"] = lambda: client.get("/")
        cases["asyncio.sleep0"] = lambda: asyncio.sleep(0)
        cases["asyncio.create_task_await"] = spawn
        return await measure_interleaved_async_ns(cases, rounds=rounds, min_seconds=min_seconds)


def run_suite(
    rounds: int = 40, min_seconds: float = 0.005, *, include_loopback: bool = True
) -> dict[str, float]:
    """Measure serialization, validation, hashing, signing, TLS, ASGI, and DB costs in ns per op.

    Many short rounds rather than a few long ones: on a loaded host, and on a CPU whose cores
    differ in speed, one operation can stay slowed for longer than a round, so its fastest
    round is only reliable when there are many of them.
    """
    import argon2
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.asymmetric import ec, ed25519, padding, rsa, x25519
    from pydantic import BaseModel, TypeAdapter

    class PItem(BaseModel):
        id: int
        name: str
        price: float
        in_stock: bool
        tags: list[str]
        created: str

    records = sample_records(100)
    text = json.dumps(records)
    raw = text.encode()
    typed = msgspec.json.Decoder(list[Item])
    adapter = TypeAdapter(list[PItem])
    kib = b"x" * 1024
    hasher = argon2.PasswordHasher()
    msg = b"m" * 64
    ed = ed25519.Ed25519PrivateKey.generate()
    ecdsa = ec.generate_private_key(ec.SECP256R1())
    rsa_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    peer = x25519.X25519PrivateKey.generate().public_key()
    own = x25519.X25519PrivateKey.generate()
    harness = TlsHarness()
    db = sqlite3.connect(":memory:")
    try:
        ticket = harness.handshake(ssl.TLSVersion.TLSv1_3).session
        db.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)")
        db.executemany("INSERT INTO t VALUES (?, ?)", [(i, f"v{i}") for i in range(1000)])
        cases: dict[str, Callable[[], object]] = {
            "encode.json_dumps_100": lambda: json.dumps(records),
            "encode.orjson_dumps_100": lambda: orjson.dumps(records),
            "encode.msgspec_json_100": lambda: msgspec.json.encode(records),
            "encode.msgspec_msgpack_100": lambda: msgspec.msgpack.encode(records),
            "decode.json_loads_100": lambda: json.loads(text),
            "decode.orjson_loads_100": lambda: orjson.loads(raw),
            "decode.msgspec_typed_100": lambda: typed.decode(raw),
            "decode.pydantic_validate_json_100": lambda: adapter.validate_json(raw),
            "hash.sha256_1KiB": lambda: hashlib.sha256(kib).digest(),
            "hash.hmac_sha256_1KiB": lambda: hmac.digest(b"k" * 32, kib, "sha256"),
            "hash.argon2id_default": lambda: hasher.hash("correct horse"),
            "sign.ed25519": lambda: ed.sign(msg),
            "sign.ecdsa_p256": lambda: ecdsa.sign(msg, ec.ECDSA(hashes.SHA256())),
            "sign.rsa2048_pkcs1v15": lambda: rsa_key.sign(msg, padding.PKCS1v15(), hashes.SHA256()),
            "kex.x25519_exchange": lambda: own.exchange(peer),
            "tls.handshake_tls13_full": lambda: harness.handshake(ssl.TLSVersion.TLSv1_3),
            "tls.handshake_tls12_full": lambda: harness.handshake(ssl.TLSVersion.TLSv1_2),
            "tls.handshake_tls13_resumed": lambda: harness.handshake(
                ssl.TLSVersion.TLSv1_3, ticket
            ),
            "db.sqlite_memory_select_pk": lambda: db.execute(
                "SELECT v FROM t WHERE id = 500"
            ).fetchone(),
        }
        out = measure_interleaved_ns(cases, rounds=rounds, min_seconds=min_seconds)
    finally:
        db.close()
        harness.close()

    out.update(asyncio.run(_async_suite(rounds, min_seconds)))
    if include_loopback:
        out["net.loopback_tcp_rtt_median"] = measure_loopback_rtt_us() * 1000.0
    return out


def format_suite(results: Mapping[str, float]) -> str:
    """Render ``run_suite`` output as an aligned text table (ns per operation)."""
    width = max(len(k) for k in results)
    return "\n".join(f"{k:<{width}}  {v:>14,.0f} ns" for k, v in sorted(results.items()))


if __name__ == "__main__":
    print(f"python {sys.version.split()[0]} on {sys.platform}")
    print(format_suite(run_suite()))
