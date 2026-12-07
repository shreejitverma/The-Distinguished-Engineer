"""In-process ASGI protocol-server drivers that record every event dictionary.

These drivers play the role of the server side of ASGI 3.0 without opening a socket.
They follow the sequencing in the asgiref 3.13.0 specs (specs/asgi.rst, specs/www.rst,
specs/lifespan.rst) and in uvicorn 0.54.0 (protocols/http/h11_impl.py, lifespan/on.py).
"""

from __future__ import annotations

import asyncio
import contextlib
from collections.abc import Awaitable, Callable, Iterable, Mapping, MutableMapping
from dataclasses import dataclass, field
from typing import Any

Scope = MutableMapping[str, Any]
Message = MutableMapping[str, Any]
Receive = Callable[[], Awaitable[Message]]
Send = Callable[[Message], Awaitable[None]]
ASGIApp = Callable[[Scope, Receive, Send], Awaitable[None]]

HeaderList = list[tuple[bytes, bytes]]


class ClientGone(OSError):
    """Raised from send() once the client is gone (ASGI HTTP spec 2.4, "Disconnected Client")."""


def encode_headers(headers: Mapping[str, str] | None) -> HeaderList:
    """Lowercase names and encode to the byte pairs the HTTP scope requires."""
    return [(k.lower().encode("latin-1"), v.encode("latin-1")) for k, v in (headers or {}).items()]


@dataclass
class HttpExchange:
    """Everything one HTTP connection scope saw."""

    scope: Scope
    received: list[Message] = field(default_factory=list[Message])
    sent: list[Message] = field(default_factory=list[Message])
    error: BaseException | None = None

    @property
    def sent_types(self) -> list[str]:
        return [str(m["type"]) for m in self.sent]

    @property
    def status(self) -> int:
        start = next(m for m in self.sent if m["type"] == "http.response.start")
        return int(start["status"])

    @property
    def body(self) -> bytes:
        return b"".join(m.get("body", b"") for m in self.sent if m["type"] == "http.response.body")

    def header(self, name: str) -> bytes | None:
        start = next(m for m in self.sent if m["type"] == "http.response.start")
        wanted = name.lower().encode("latin-1")
        return next((v for k, v in start.get("headers", []) if k == wanted), None)


async def run_http(
    app: ASGIApp,
    *,
    method: str = "GET",
    path: str = "/",
    query: bytes = b"",
    headers: Mapping[str, str] | None = None,
    body_chunks: Iterable[bytes] = (b"",),
    spec_version: str = "2.3",
    extensions: Mapping[str, Mapping[str, Any]] | None = None,
    state: Mapping[str, Any] | None = None,
    disconnect_after_sent: int | None = None,
    reraise: bool = False,
) -> HttpExchange:
    """Drive one HTTP scope to completion the way a protocol server does.

    After the request body is exhausted, `receive()` blocks until the response completes (or the
    client "disconnects") and then returns `http.disconnect`, as uvicorn's `h11_impl.py` does.
    `disconnect_after_sent=N` simulates a client that vanishes after N sent events: later
    `send()` calls raise `ClientGone`, which is what spec 2.4 asks servers to do.
    """
    scope: Scope = {
        "type": "http",
        "asgi": {"version": "3.0", "spec_version": spec_version},
        "http_version": "1.1",
        "method": method,
        "scheme": "http",
        "path": path,
        "raw_path": path.encode("ascii"),
        "query_string": query,
        "root_path": "",
        "headers": encode_headers(headers),
        "client": ("127.0.0.1", 50000),
        "server": ("127.0.0.1", 8000),
        "state": dict(state or {}),
    }
    if extensions is not None:
        scope["extensions"] = {k: dict(v) for k, v in extensions.items()}
    exchange = HttpExchange(scope=scope)
    chunks = list(body_chunks)
    finished = asyncio.Event()
    gone = False

    async def receive() -> Message:
        if chunks:
            body = chunks.pop(0)
            message: Message = {"type": "http.request", "body": body, "more_body": bool(chunks)}
        else:
            await finished.wait()
            message = {"type": "http.disconnect"}
        exchange.received.append(message)
        return message

    async def send(message: Message) -> None:
        nonlocal gone
        if gone:
            raise ClientGone("client disconnected")
        exchange.sent.append(dict(message))
        if message["type"] == "http.response.body" and not message.get("more_body", False):
            finished.set()
        if disconnect_after_sent is not None and len(exchange.sent) >= disconnect_after_sent:
            gone = True
            finished.set()

    try:
        await app(scope, receive, send)
    except BaseException as exc:
        if reraise:
            raise
        exchange.error = exc
    return exchange


@dataclass
class LifespanExchange:
    """Outcome of one lifespan scope."""

    scope: Scope
    received: list[Message] = field(default_factory=list[Message])
    sent: list[Message] = field(default_factory=list[Message])
    startup_error: BaseException | None = None
    shutdown_error: BaseException | None = None

    @property
    def sent_types(self) -> list[str]:
        return [str(m["type"]) for m in self.sent]


async def run_lifespan(app: ASGIApp, *, with_state: bool = True) -> LifespanExchange:
    """Play uvicorn's `LifespanOn`: send startup, await the reply, then send shutdown."""
    scope: Scope = {"type": "lifespan", "asgi": {"version": "3.0", "spec_version": "2.0"}}
    if with_state:
        scope["state"] = {}
    exchange = LifespanExchange(scope=scope)
    inbox: asyncio.Queue[Message] = asyncio.Queue()
    outbox: asyncio.Queue[Message] = asyncio.Queue()

    async def receive() -> Message:
        message = await inbox.get()
        exchange.received.append(message)
        return message

    async def send(message: Message) -> None:
        exchange.sent.append(dict(message))
        await outbox.put(message)

    async def run_app() -> None:
        await app(scope, receive, send)

    task = asyncio.create_task(run_app())

    async def next_reply() -> Message | None:
        getter = asyncio.create_task(outbox.get())
        await asyncio.wait({getter, task}, return_when=asyncio.FIRST_COMPLETED)
        if getter.done():
            return getter.result()
        getter.cancel()
        return None

    await inbox.put({"type": "lifespan.startup"})
    reply = await next_reply()
    if reply is None or reply["type"] == "lifespan.startup.failed":
        with contextlib.suppress(BaseException):
            await task
        exchange.startup_error = _task_exception(task)
        return exchange
    await inbox.put({"type": "lifespan.shutdown"})
    await next_reply()
    with contextlib.suppress(BaseException):
        await task
    exchange.shutdown_error = _task_exception(task)
    return exchange


def _task_exception(task: asyncio.Task[None]) -> BaseException | None:
    if task.cancelled():
        return asyncio.CancelledError()
    return task.exception()


@dataclass
class WebSocketExchange:
    """Everything one WebSocket connection scope saw."""

    scope: Scope
    received: list[Message] = field(default_factory=list[Message])
    sent: list[Message] = field(default_factory=list[Message])
    error: BaseException | None = None

    @property
    def sent_types(self) -> list[str]:
        return [str(m["type"]) for m in self.sent]


async def run_websocket(
    app: ASGIApp,
    *,
    path: str = "/ws",
    subprotocols: Iterable[str] = (),
    client_messages: Iterable[Message] = (),
    extensions: Mapping[str, Mapping[str, Any]] | None = None,
    spec_version: str = "2.4",
) -> WebSocketExchange:
    """Drive one WebSocket scope: connect, scripted client frames, then a 1005 disconnect."""
    scope: Scope = {
        "type": "websocket",
        "asgi": {"version": "3.0", "spec_version": spec_version},
        "http_version": "1.1",
        "scheme": "ws",
        "path": path,
        "raw_path": path.encode("ascii"),
        "query_string": b"",
        "root_path": "",
        "headers": [],
        "client": ("127.0.0.1", 50000),
        "server": ("127.0.0.1", 8000),
        "subprotocols": list(subprotocols),
        "state": {},
    }
    if extensions is not None:
        scope["extensions"] = {k: dict(v) for k, v in extensions.items()}
    exchange = WebSocketExchange(scope=scope)
    script: list[Message] = [{"type": "websocket.connect"}, *client_messages]

    async def receive() -> Message:
        message = script.pop(0) if script else {"type": "websocket.disconnect", "code": 1005}
        exchange.received.append(message)
        return message

    async def send(message: Message) -> None:
        exchange.sent.append(dict(message))

    try:
        await app(scope, receive, send)
    except BaseException as exc:
        exchange.error = exc
    return exchange
