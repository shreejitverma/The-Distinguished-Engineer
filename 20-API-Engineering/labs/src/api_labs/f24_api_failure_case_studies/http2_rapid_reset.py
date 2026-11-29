"""HTTP/2 Rapid Reset (CVE-2023-44487): attack client, per-connection guard, and probe apps.

The attack client builds real HTTP/2 bytes with h2 4.4.1.
The subject under attack is the real Hypercorn 0.18.0 ``H2Protocol`` driven in-process.
No sockets are opened.
The guard is a pure byte-level frame census placed in front of the protocol object.
"""

from __future__ import annotations

import asyncio
from collections import deque
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Any, cast

import h2.config
import h2.connection
import h2.errors
import h2.events
from hypercorn.app_wrappers import ASGIWrapper
from hypercorn.asyncio.task_group import TaskGroup
from hypercorn.asyncio.worker_context import WorkerContext
from hypercorn.config import Config
from hypercorn.events import Closed, RawData
from hypercorn.events import Event as ServerEvent
from hypercorn.protocol.h2 import H2Protocol
from hypercorn.typing import ConnectionState
from hyperframe.frame import GoAwayFrame

if TYPE_CHECKING:
    from types import TracebackType

PREFACE = b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
FRAME_HEADER_LEN = 9
MAX_DEFAULT_FRAME_PAYLOAD = 2**14
TYPE_HEADERS = 0x1
TYPE_RST_STREAM = 0x3
REQUEST_HEADERS = [
    (":method", "GET"),
    (":path", "/"),
    (":scheme", "https"),
    (":authority", "example.test"),
]

ASGIReceive = Callable[[], Awaitable[dict[str, object]]]
ASGISend = Callable[[dict[str, object]], Awaitable[None]]
ASGIApp = Callable[[dict[str, object], ASGIReceive, ASGISend], Awaitable[None]]


class AttackClient:
    """Build HTTP/2 client bytes with h2: plain requests, or HEADERS then RST_STREAM."""

    def __init__(self) -> None:
        self._conn = h2.connection.H2Connection(config=h2.config.H2Configuration(client_side=True))
        self._conn.initiate_connection()
        self._next_stream_id = 1

    def open_streams(self, count: int) -> list[int]:
        """Send ``count`` ``GET`` requests with ``END_STREAM``; they stay open for a response."""
        ids: list[int] = []
        for _ in range(count):
            sid = self._next_stream_id
            self._next_stream_id += 2
            self._conn.send_headers(sid, REQUEST_HEADERS, end_stream=True)
            ids.append(sid)
        return ids

    def reset_streams(self, stream_ids: list[int]) -> None:
        """Send ``RST_STREAM`` with ``CANCEL`` for each stream id."""
        for sid in stream_ids:
            self._conn.reset_stream(sid, h2.errors.ErrorCodes.CANCEL)

    def request_then_reset(self, pairs: int) -> None:
        """The attack: each request is cancelled in the same write, so no stream stays open."""
        for _ in range(pairs):
            self.reset_streams(self.open_streams(1))

    def data_to_send(self) -> bytes:
        return self._conn.data_to_send()

    def receive(self, data: bytes) -> list[h2.events.Event]:
        return self._conn.receive_data(data)


def build_rapid_reset_burst(pairs: int) -> bytes:
    """Return preface, SETTINGS, and ``pairs`` HEADERS+RST_STREAM pairs as one byte string."""
    client = AttackClient()
    client.request_then_reset(pairs)
    return client.data_to_send()


def goaway_bytes(last_stream_id: int, error_code: h2.errors.ErrorCodes) -> bytes:
    """Serialize a ``GOAWAY`` frame (RFC 9113 Section 6.8)."""
    return GoAwayFrame(0, last_stream_id=last_stream_id, error_code=int(error_code)).serialize()


@dataclass(frozen=True)
class GuardPolicy:
    """Per-connection abuse limits.

    The rate rule bounds RST_STREAM frames in a sliding window (the Netty default is 200 per 30 s).
    The ratio rule closes connections whose cancelled share is high once enough requests were seen
    (the shape Google recommends: more than 100 requests with more than 50 percent cancelled).
    Set ``max_resets_per_window`` very high or ``max_reset_ratio`` to 1.0 to disable a rule.
    """

    max_resets_per_window: int = 200
    window_seconds: float = 30.0
    min_requests_for_ratio: int = 100
    max_reset_ratio: float = 0.5


@dataclass
class ConnectionGuard:
    """Frame census over the client-to-server byte stream of one connection.

    ``feed`` returns only whole frames that passed, so a tripped guard never forwards the offending
    RST_STREAM and never forwards a partial frame.
    """

    policy: GuardPolicy
    clock: Callable[[], float]
    tripped_reason: str | None = None
    requests: int = 0
    resets: int = 0
    last_request_stream_id: int = 0
    _buffer: bytearray = field(default_factory=bytearray)
    _preface_done: bool = False
    _reset_times: deque[float] = field(default_factory=lambda: deque[float]())

    @property
    def tripped(self) -> bool:
        return self.tripped_reason is not None

    def feed(self, data: bytes) -> bytes:
        if self.tripped:
            return b""
        self._buffer += data
        out = bytearray()
        if not self._preface_done:
            if len(self._buffer) < len(PREFACE):
                return b""
            out += self._buffer[: len(PREFACE)]
            del self._buffer[: len(PREFACE)]
            self._preface_done = True
        while len(self._buffer) >= FRAME_HEADER_LEN:
            length = int.from_bytes(self._buffer[0:3], "big")
            frame_type = self._buffer[3]
            stream_id = int.from_bytes(self._buffer[5:9], "big") & 0x7FFFFFFF
            if length > MAX_DEFAULT_FRAME_PAYLOAD:
                self.tripped_reason = "oversized_frame"
                break
            total = FRAME_HEADER_LEN + length
            if len(self._buffer) < total:
                break
            if frame_type == TYPE_HEADERS and stream_id > self.last_request_stream_id:
                self.last_request_stream_id = stream_id
                self.requests += 1
            elif frame_type == TYPE_RST_STREAM:
                reason = self._record_reset()
                if reason is not None:
                    self.tripped_reason = reason
                    break
            out += self._buffer[:total]
            del self._buffer[:total]
        if self.tripped:
            self._buffer.clear()
        return bytes(out)

    def _record_reset(self) -> str | None:
        now = self.clock()
        self.resets += 1
        self._reset_times.append(now)
        while self._reset_times and now - self._reset_times[0] >= self.policy.window_seconds:
            self._reset_times.popleft()
        if len(self._reset_times) > self.policy.max_resets_per_window:
            return "reset_rate"
        if (
            self.requests >= self.policy.min_requests_for_ratio
            and self.resets / self.requests > self.policy.max_reset_ratio
        ):
            return "reset_ratio"
        return None


@dataclass
class WorkProbe:
    """Counts backend work started, running, cancelled, and finished behind the HTTP/2 layer."""

    started: int = 0
    running: int = 0
    peak_running: int = 0
    cancelled: int = 0
    finished: int = 0
    gate: asyncio.Event = field(default_factory=asyncio.Event)

    async def backend_call(self) -> None:
        """A slow upstream call that returns only when the test opens ``gate``."""
        self.running += 1
        self.peak_running = max(self.peak_running, self.running)
        try:
            await self.gate.wait()
            self.finished += 1
        except asyncio.CancelledError:
            self.cancelled += 1
            raise
        finally:
            self.running -= 1

    async def naive_app(
        self, scope: dict[str, object], receive: ASGIReceive, send: ASGISend
    ) -> None:
        """Ignores ``http.disconnect``: the backend call runs to completion for a dead request."""
        self.started += 1
        await self.backend_call()

    async def disconnect_aware_app(
        self, scope: dict[str, object], receive: ASGIReceive, send: ASGISend
    ) -> None:
        """Cancels the backend call as soon as the server delivers ``http.disconnect``."""
        self.started += 1
        work = asyncio.ensure_future(self.backend_call())
        watcher = asyncio.ensure_future(_wait_for_disconnect(receive))
        _, pending = await asyncio.wait({work, watcher}, return_when=asyncio.FIRST_COMPLETED)
        for task in pending:
            task.cancel()
        await asyncio.gather(*pending, return_exceptions=True)


async def _wait_for_disconnect(receive: ASGIReceive) -> None:
    while True:
        message = await receive()
        if message["type"] == "http.disconnect":
            return


def bounded_handlers(app: ASGIApp, limit: int) -> ASGIApp:
    """Cap executing handlers at ``limit`` and queue the rest (the shape of the Go 1.21.3 fix)."""
    semaphore = asyncio.Semaphore(limit)

    async def wrapper(scope: dict[str, object], receive: ASGIReceive, send: ASGISend) -> None:
        async with semaphore:
            await app(scope, receive, send)

    return wrapper


class HypercornH2Harness:
    """Drive the real Hypercorn ``H2Protocol`` in-process, optionally behind a guard."""

    def __init__(
        self,
        app: ASGIApp,
        *,
        guard: ConnectionGuard | None = None,
        max_concurrent_streams: int = 100,
    ) -> None:
        self._app = app
        self._guard = guard
        self._config = Config()
        self._config.h2_max_concurrent_streams = max_concurrent_streams
        self._out = bytearray()
        self._task_group: TaskGroup | None = None
        self.protocol: H2Protocol | None = None
        self.closed_by_guard = False

    async def _send(self, event: ServerEvent) -> None:
        if isinstance(event, RawData):
            self._out += event.data

    async def __aenter__(self) -> HypercornH2Harness:
        self._task_group = TaskGroup(asyncio.get_running_loop())
        await self._task_group.__aenter__()
        self.protocol = H2Protocol(
            ASGIWrapper(self._app),  # type: ignore[arg-type]
            self._config,
            WorkerContext(None),
            self._task_group,
            ConnectionState({}),
            False,
            ("203.0.113.7", 40000),
            ("198.51.100.1", 443),
            self._send,
        )
        await self.protocol.initiate()
        return self

    async def __aexit__(
        self,
        exc_type: type[BaseException] | None,
        exc: BaseException | None,
        tb: TracebackType | None,
    ) -> None:
        task_group, protocol = self._require_started()
        if exc is None:
            await protocol.handle(Closed())
        await cast("Any", task_group).__aexit__(exc_type, exc, tb)

    def _require_started(self) -> tuple[TaskGroup, H2Protocol]:
        if self._task_group is None or self.protocol is None:
            raise RuntimeError("harness used outside 'async with'")
        return self._task_group, self.protocol

    async def feed(self, data: bytes) -> None:
        """Deliver client bytes, through the guard when one is configured."""
        _, protocol = self._require_started()
        if self._guard is not None:
            data = self._guard.feed(data)
        if data:
            await protocol.handle(RawData(data))
        if self._guard is not None and self._guard.tripped and not self.closed_by_guard:
            self.closed_by_guard = True
            last = self._guard.last_request_stream_id
            self._out += goaway_bytes(last, h2.errors.ErrorCodes.ENHANCE_YOUR_CALM)
            await protocol.handle(Closed())

    def server_bytes(self) -> bytes:
        return bytes(self._out)


async def settle(ticks: int = 50) -> None:
    """Give every ready task ``ticks`` event-loop iterations to make progress."""
    for _ in range(ticks):
        await asyncio.sleep(0)
