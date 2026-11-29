"""Minimal ASGI 3.0 HTTP/1.1 server on asyncio and h11, a lifespan manager, and a radix router."""

from __future__ import annotations

import asyncio
import contextlib
import email.utils
import http
import re
import signal
import time
import urllib.parse
from collections.abc import Awaitable, Callable, Iterable, Mapping, MutableMapping
from contextlib import AbstractAsyncContextManager
from dataclasses import dataclass, field
from typing import Any, Literal, cast

import h11

Scope = MutableMapping[str, Any]
Message = MutableMapping[str, Any]
Receive = Callable[[], Awaitable[Message]]
Send = Callable[[Message], Awaitable[None]]
ASGIApp = Callable[[Scope, Receive, Send], Awaitable[None]]
Headers = list[tuple[bytes, bytes]]

ASGI_VERSION = "3.0"
HTTP_SPEC_VERSION = "2.5"
LIFESPAN_SPEC_VERSION = "2.0"


class ClientDisconnected(OSError):
    """Raised by ``send()`` once the peer is gone (ASGI HTTP spec 2.4)."""


class LifespanError(RuntimeError):
    """Startup or shutdown reported ``*.failed``, or the app crashed in a required lifespan."""


class RouteConflict(ValueError):
    """A route template collides with one that is already registered."""


# ---------------------------------------------------------------------------
# Radix-tree router
# ---------------------------------------------------------------------------

_TOKEN = re.compile(r"\{([A-Za-z_][A-Za-z0-9_]*)(:path)?\}")
_NodeKind = Literal["static", "param", "catch_all"]


def _parse_template(template: str) -> list[tuple[_NodeKind, str]]:
    """Split ``/users/{id}/files/{rest:path}`` into static, param and catch-all tokens."""
    if not template.startswith("/"):
        raise ValueError(f"route template must start with '/': {template!r}")
    tokens: list[tuple[_NodeKind, str]] = []
    pos = 0
    for match in _TOKEN.finditer(template):
        start, end = match.span()
        if template[start - 1] != "/":
            raise ValueError(f"a parameter must fill a whole segment: {template!r}")
        if start > pos:
            tokens.append(("static", template[pos:start]))
        if match.group(2):
            if end != len(template):
                raise ValueError(f"a catch-all must be the last token: {template!r}")
            tokens.append(("catch_all", match.group(1)))
        else:
            if end != len(template) and template[end] != "/":
                raise ValueError(f"a parameter must fill a whole segment: {template!r}")
            tokens.append(("param", match.group(1)))
        pos = end
    if pos < len(template):
        tokens.append(("static", template[pos:]))
    if any(("{" in text or "}" in text) for kind, text in tokens if kind == "static"):
        raise ValueError(f"unbalanced brace in route template: {template!r}")
    return tokens


class _Node:
    __slots__ = ("catch_all", "handlers", "kind", "name", "param", "prefix", "statics")

    def __init__(self, kind: _NodeKind, text: str = "") -> None:
        self.kind = kind
        self.prefix = text if kind == "static" else ""
        self.name = text if kind != "static" else ""
        self.statics: dict[str, _Node] = {}
        self.param: _Node | None = None
        self.catch_all: _Node | None = None
        self.handlers: dict[str, ASGIApp] = {}


@dataclass(frozen=True, slots=True)
class Lookup:
    """Result of a lookup: a handler, or the methods that would have matched the path."""

    handler: ASGIApp | None
    params: dict[str, str]
    allowed: frozenset[str]


class RadixTree:
    """Compressed prefix tree over route templates, one tree for all methods.

    Priority at every node is static edge, then ``{param}``, then ``{rest:path}``, with
    backtracking, so ``/users/me`` and ``/users/{id}`` coexist.
    """

    def __init__(self) -> None:
        self._root = _Node("static")
        self.visits = 0  # nodes entered by the most recent lookup

    def add(self, method: str, template: str, handler: ASGIApp) -> None:
        node = self._root
        for kind, text in _parse_template(template):
            if kind == "static":
                node = self._insert_static(node, text)
            elif kind == "param":
                if node.param is None:
                    node.param = _Node("param", text)
                elif node.param.name != text:
                    raise RouteConflict(
                        f"{template!r}: {{{text}}} conflicts with {{{node.param.name}}}"
                    )
                node = node.param
            else:
                if node.catch_all is None:
                    node.catch_all = _Node("catch_all", text)
                elif node.catch_all.name != text:
                    raise RouteConflict(
                        f"{template!r}: {{{text}:path}} conflicts with "
                        f"{{{node.catch_all.name}:path}}"
                    )
                node = node.catch_all
        if method in node.handlers:
            raise RouteConflict(f"duplicate route: {method} {template}")
        node.handlers[method] = handler

    @staticmethod
    def _insert_static(node: _Node, text: str) -> _Node:
        while text:
            child = node.statics.get(text[0])
            if child is None:
                child = _Node("static", text)
                node.statics[text[0]] = child
                return child
            common = 0
            limit = min(len(child.prefix), len(text))
            while common < limit and child.prefix[common] == text[common]:
                common += 1
            if common < len(child.prefix):
                split = _Node("static", child.prefix[:common])
                child.prefix = child.prefix[common:]
                split.statics[child.prefix[0]] = child
                node.statics[text[0]] = split
                child = split
            node = child
            text = text[common:]
        return node

    def lookup(self, method: str, path: str) -> Lookup:
        """Find the handler for ``method`` and ``path`` (``HEAD`` falls back to ``GET``)."""
        self.visits = 0
        params: dict[str, str] = {}
        allowed: set[str] = set()
        methods = (method, "GET") if method == "HEAD" else (method,)
        handler = self._walk(self._root, path, 0, methods, params, allowed)
        if "GET" in allowed:
            allowed.add("HEAD")
        return Lookup(handler, params if handler else {}, frozenset(allowed))

    def _walk(
        self,
        node: _Node,
        path: str,
        i: int,
        methods: tuple[str, ...],
        params: dict[str, str],
        allowed: set[str],
    ) -> ASGIApp | None:
        self.visits += 1
        if i == len(path):
            if node.handlers:
                allowed.update(node.handlers)
                for method in methods:
                    if (handler := node.handlers.get(method)) is not None:
                        return handler
        else:
            child = node.statics.get(path[i])
            if child is not None and path.startswith(child.prefix, i):
                found = self._walk(child, path, i + len(child.prefix), methods, params, allowed)
                if found is not None:
                    return found
            if node.param is not None:
                end = path.find("/", i)
                end = len(path) if end < 0 else end
                if end > i:
                    params[node.param.name] = path[i:end]
                    found = self._walk(node.param, path, end, methods, params, allowed)
                    if found is not None:
                        return found
                    del params[node.param.name]
        if node.catch_all is not None:
            self.visits += 1
            allowed.update(node.catch_all.handlers)
            for method in methods:
                if (handler := node.catch_all.handlers.get(method)) is not None:
                    params[node.catch_all.name] = path[i:]
                    return handler
        return None

    def describe(self) -> list[str]:
        """Render the tree, one node per line, for documentation and tests."""
        lines: list[str] = []

        def label(node: _Node) -> str:
            text = {
                "static": node.prefix or "<root>",
                "param": "{" + node.name + "}",
                "catch_all": "{" + node.name + ":path}",
            }[node.kind]
            return f"{text} [{','.join(sorted(node.handlers))}]" if node.handlers else text

        def visit(node: _Node, depth: int) -> None:
            lines.append("  " * depth + label(node))
            for key in sorted(node.statics):
                visit(node.statics[key], depth + 1)
            if node.param is not None:
                visit(node.param, depth + 1)
            if node.catch_all is not None:
                visit(node.catch_all, depth + 1)

        visit(self._root, 0)
        return lines

    def node_count(self) -> int:
        return len(self.describe())


async def respond(
    send: Send,
    status: int,
    body: bytes = b"",
    headers: Iterable[tuple[bytes, bytes]] = (),
    content_type: bytes = b"text/plain; charset=utf-8",
) -> None:
    """Send a complete fixed-length response."""
    all_headers = [(b"content-type", content_type), (b"content-length", str(len(body)).encode())]
    await send(
        {"type": "http.response.start", "status": status, "headers": [*all_headers, *headers]}
    )
    await send({"type": "http.response.body", "body": body})


class Router:
    """ASGI 3.0 application that dispatches ``http`` scopes through a :class:`RadixTree`."""

    def __init__(
        self,
        *,
        lifespan: Callable[[Router], AbstractAsyncContextManager[Mapping[str, Any] | None]]
        | None = None,
    ) -> None:
        self.tree = RadixTree()
        self._lifespan = lifespan

    def add_route(self, path: str, endpoint: ASGIApp, methods: Iterable[str] = ("GET",)) -> None:
        for method in methods:
            self.tree.add(method.upper(), path, endpoint)

    def route(self, path: str, methods: Iterable[str] = ("GET",)) -> Callable[[ASGIApp], ASGIApp]:
        def decorator(endpoint: ASGIApp) -> ASGIApp:
            self.add_route(path, endpoint, methods)
            return endpoint

        return decorator

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] == "lifespan":
            await self._handle_lifespan(scope, receive, send)
            return
        if scope["type"] != "http":
            raise RuntimeError(f"unsupported scope type {scope['type']!r}")
        found = self.tree.lookup(scope["method"], scope["path"])
        if found.handler is not None:
            scope["path_params"] = found.params
            await found.handler(scope, receive, send)
        elif found.allowed:
            allow = ", ".join(sorted(found.allowed)).encode("ascii")
            await respond(send, 405, b"Method Not Allowed", [(b"allow", allow)])
        else:
            await respond(send, 404, b"Not Found")

    async def _handle_lifespan(self, scope: Scope, receive: Receive, send: Send) -> None:
        started = False
        await receive()
        try:
            if self._lifespan is None:
                await send({"type": "lifespan.startup.complete"})
                started = True
                await receive()
            else:
                async with self._lifespan(self) as maybe_state:
                    if maybe_state is not None:
                        if "state" not in scope:
                            raise RuntimeError('the server does not support "state"')
                        scope["state"].update(maybe_state)
                    await send({"type": "lifespan.startup.complete"})
                    started = True
                    await receive()
        except BaseException as exc:
            kind = "shutdown" if started else "startup"
            await send(
                {"type": f"lifespan.{kind}.failed", "message": f"{type(exc).__name__}: {exc}"}
            )
            raise
        await send({"type": "lifespan.shutdown.complete"})


# ---------------------------------------------------------------------------
# Lifespan manager (server side of the lifespan protocol)
# ---------------------------------------------------------------------------


class LifespanManager:
    """Drives one ``lifespan`` scope: ``startup()`` before listening, ``shutdown()`` after drain."""

    def __init__(self, app: ASGIApp, *, required: bool = False) -> None:
        self.app = app
        self.required = required
        self.state: dict[str, Any] = {}
        self.supported: bool | None = None
        self._inbox: asyncio.Queue[Message] = asyncio.Queue()
        self._startup_done = asyncio.Event()
        self._shutdown_done = asyncio.Event()
        self._task: asyncio.Task[None] | None = None
        self._started = False
        self._startup_failure: str | None = None
        self._shutdown_failure: str | None = None
        self._crash: Exception | None = None

    async def startup(self) -> None:
        self._inbox.put_nowait({"type": "lifespan.startup"})
        self._task = asyncio.get_running_loop().create_task(self._run())
        await self._startup_done.wait()
        if self._startup_failure is not None:
            raise LifespanError(self._startup_failure)
        if self._started:
            self.supported = True
            return
        # The app raised or returned without answering: lifespan is simply unsupported.
        self.supported = False
        if self.required:
            raise LifespanError("app does not implement lifespan") from self._crash

    async def shutdown(self) -> None:
        if not self.supported or self._task is None:
            return
        self._inbox.put_nowait({"type": "lifespan.shutdown"})
        await self._shutdown_done.wait()
        await self._task
        if self._shutdown_failure is not None:
            raise LifespanError(self._shutdown_failure)
        if self._crash is not None:
            raise LifespanError("lifespan task crashed during shutdown") from self._crash

    async def _run(self) -> None:
        scope: Scope = {
            "type": "lifespan",
            "asgi": {"version": ASGI_VERSION, "spec_version": LIFESPAN_SPEC_VERSION},
            "state": self.state,
        }
        try:
            await self.app(scope, self._receive, self._send)
        except Exception as exc:
            self._crash = exc
        finally:
            self._startup_done.set()
            self._shutdown_done.set()

    async def _receive(self) -> Message:
        return await self._inbox.get()

    async def _send(self, message: Message) -> None:
        kind = message["type"]
        if kind == "lifespan.startup.complete":
            self._started = True
            self._startup_done.set()
        elif kind == "lifespan.startup.failed":
            self._startup_failure = str(message.get("message", ""))
            self._startup_done.set()
        elif kind == "lifespan.shutdown.complete":
            self._shutdown_done.set()
        elif kind == "lifespan.shutdown.failed":
            self._shutdown_failure = str(message.get("message", ""))
            self._shutdown_done.set()
        else:
            raise RuntimeError(f"unexpected lifespan message {kind!r}")


# ---------------------------------------------------------------------------
# HTTP/1.1 server
# ---------------------------------------------------------------------------


@dataclass(frozen=True, slots=True)
class ServerConfig:
    max_header_bytes: int = 16 * 1024  # h11's default for max_incomplete_event_size
    max_buffered_body: int = 64 * 1024  # request bytes parsed but not yet read by receive()
    keep_alive_timeout: float = 5.0  # idle time before an idle connection is closed
    header_timeout: float = 10.0  # first byte of a request to the end of its head, else 408
    close_linger: float = 1.0  # time to keep draining a half-closed connection
    lifespan_required: bool = False
    honor_half_close: bool = False  # keep serving a client that sent FIN after its request
    clock: Callable[[], float] = field(default=time.time)


class _Cycle:
    """One request/response exchange: owns the ASGI ``receive`` and ``send`` callables."""

    def __init__(self, protocol: Http11Protocol, scope: Scope, *, waiting_for_100: bool) -> None:
        self.protocol = protocol
        self.scope = scope
        self.waiting_for_100 = waiting_for_100
        self.body = bytearray()
        self.more_body = True
        self.event = asyncio.Event()
        self.disconnected = False
        self.response_started = False
        self.response_complete = False

    def wake(self) -> None:
        self.event.set()

    async def receive(self) -> Message:
        proto = self.protocol
        if self.waiting_for_100 and not self.disconnected:
            proto.write(
                proto.conn.send(
                    h11.InformationalResponse(status_code=100, headers=[], reason="Continue")
                )
            )
            self.waiting_for_100 = False
        if not self.disconnected and not self.response_complete:
            await self.event.wait()
            self.event.clear()
        if self.disconnected or self.response_complete:
            return {"type": "http.disconnect"}
        message: Message = {
            "type": "http.request",
            "body": bytes(self.body),
            "more_body": self.more_body,
        }
        self.body.clear()
        proto.sync_reading()
        return message

    def _response_headers(self, message: Message) -> Headers:
        headers: Headers = []
        names: set[bytes] = set()
        for pair in message.get("headers", ()):
            name, value = pair
            if not isinstance(name, bytes) or not isinstance(value, bytes):
                raise TypeError("ASGI header names and values must be bytes")
            name = name.lower()
            if name == b"transfer-encoding":  # the server owns framing (ASGI HTTP spec)
                continue
            names.add(name)
            headers.append((name, value))
        if b"date" not in names:
            headers.append((b"date", self.protocol.date_header()))
        proto = self.protocol
        body_unsent = proto.conn.their_state is h11.SEND_BODY
        if proto.draining or (self.waiting_for_100 and body_unsent):
            headers.append((b"connection", b"close"))
        return headers

    async def send(self, message: Message) -> None:
        proto = self.protocol
        if not self.disconnected and not proto.writable.is_set():
            await proto.writable.wait()  # transport above its high-water mark
        if self.disconnected or proto.closing:
            raise ClientDisconnected("client disconnected")
        kind = message.get("type")
        try:
            if not self.response_started:
                if kind != "http.response.start":
                    raise RuntimeError(f"expected http.response.start, got {kind!r}")
                status = message["status"]
                if not isinstance(status, int) or not 200 <= status <= 599:
                    raise RuntimeError(f"unsupported status {status!r}")
                reason = http.HTTPStatus(status).phrase if status in http.HTTPStatus else ""
                response = h11.Response(
                    status_code=status, headers=self._response_headers(message), reason=reason
                )
                proto.write(proto.conn.send(response))
                self.response_started = True
                self.waiting_for_100 = False
            elif not self.response_complete:
                if kind != "http.response.body":
                    raise RuntimeError(f"expected http.response.body, got {kind!r}")
                body = message.get("body", b"")
                if not isinstance(body, bytes | bytearray):
                    raise TypeError("ASGI body must be bytes")
                if self.scope["method"] != "HEAD" and body:
                    proto.write(proto.conn.send(h11.Data(data=bytes(body))))
                if not message.get("more_body", False):
                    proto.write(proto.conn.send(h11.EndOfMessage()))
                    self.response_complete = True
            else:
                raise RuntimeError(f"unexpected {kind!r} after the response completed")
        except h11.LocalProtocolError as exc:
            if proto.conn.our_state is h11.ERROR:
                proto.abort()  # h11 cannot frame anything more on this connection
            raise RuntimeError(f"HTTP framing violation: {exc}") from exc
        if self.response_complete:
            self.wake()
            proto.response_complete()

    async def run(self, app: ASGIApp) -> None:
        server = self.protocol.server
        try:
            await app(self.scope, self.receive, self.send)
        except ClientDisconnected:
            return  # the spec says servers must not log this as an error
        except asyncio.CancelledError:
            self.protocol.abort()
            raise
        except Exception as exc:
            server.errors.append(exc)
            await self._fail()
        else:
            if not self.disconnected and not self.response_complete:
                server.errors.append(RuntimeError("app returned before completing the response"))
                await self._fail()

    async def _fail(self) -> None:
        if self.disconnected:
            return
        if self.response_started:
            self.protocol.close(linger=False)  # truncation is the only honest signal left
            return
        with contextlib.suppress(ClientDisconnected, RuntimeError):
            await self.send(
                {
                    "type": "http.response.start",
                    "status": 500,
                    "headers": [(b"content-type", b"text/plain"), (b"connection", b"close")],
                }
            )
            await self.send({"type": "http.response.body", "body": b"Internal Server Error"})


class Http11Protocol(asyncio.Protocol):
    """One instance per TCP connection: bytes -> h11 events -> ASGI scopes and messages."""

    transport: asyncio.Transport

    def __init__(self, server: Server) -> None:
        self.server = server
        self.config = server.config
        self.loop = asyncio.get_running_loop()
        self.conn = h11.Connection(
            h11.SERVER, max_incomplete_event_size=self.config.max_header_bytes
        )
        self.cycle: _Cycle | None = None
        self.writable = asyncio.Event()
        self.writable.set()
        self.draining = False
        self.closing = False
        self._reading_paused = False
        self._pipeline_blocked = False
        self._peer_eof = False
        self._idle_timer: asyncio.TimerHandle | None = None
        self._header_timer: asyncio.TimerHandle | None = None
        self._linger_timer: asyncio.TimerHandle | None = None
        self._client: tuple[str, int] | None = None
        self._local: tuple[str, int] | None = None

    # -- asyncio.Protocol -------------------------------------------------

    def connection_made(self, transport: asyncio.BaseTransport) -> None:
        self.transport = cast("asyncio.Transport", transport)
        self._client = _addr(transport.get_extra_info("peername"))
        self._local = _addr(transport.get_extra_info("sockname"))
        self.server.connections.add(self)
        self.server.accepted += 1
        self._arm_idle()

    def connection_lost(self, exc: Exception | None) -> None:
        self.closing = True
        self._cancel_timers()
        self.server.connections.discard(self)
        if self.cycle is not None and not self.cycle.response_complete:
            self.cycle.disconnected = True
            self.cycle.wake()
        self.writable.set()
        self.server.note_connection_gone()

    def data_received(self, data: bytes) -> None:
        if self.closing:
            return  # lingering after our half-close: read and discard (RFC 9112 Section 9.6)
        self._cancel_idle()
        if self.cycle is None and self._header_timer is None:
            self._header_timer = self.loop.call_later(
                self.config.header_timeout, self._on_header_timeout
            )
        self.conn.receive_data(data)
        self._handle_events()

    def eof_received(self) -> bool:
        if self.closing:
            return False
        self._peer_eof = True
        self.conn.receive_data(b"")
        self._handle_events()
        cycle = self.cycle
        if cycle is not None and not cycle.response_complete:
            if self.config.honor_half_close:
                return True  # RFC 9112 Section 9.6: a half-close is not an abandoned request
            cycle.disconnected = True  # the usual server choice: EOF means the client is gone
            cycle.wake()
        return False

    def pause_writing(self) -> None:
        self.writable.clear()

    def resume_writing(self) -> None:
        self.writable.set()

    # -- request parsing ----------------------------------------------------

    def _handle_events(self) -> None:
        while not self.closing:
            try:
                event = self.conn.next_event()
            except h11.RemoteProtocolError as exc:
                self._reject(exc.error_status_hint or 400)
                return
            if event is h11.NEED_DATA:
                return
            if event is h11.PAUSED:
                self._pipeline_blocked = True  # a pipelined request waits for this response
                self.sync_reading()
                return
            if isinstance(event, h11.Request):
                self._cancel_header()
                self._start_cycle(event)
            elif isinstance(event, h11.Data):
                if self.cycle is not None:
                    self.cycle.body += event.data
                    self.cycle.wake()
                    self.sync_reading()
            elif isinstance(event, h11.EndOfMessage):
                if self.cycle is not None:
                    self.cycle.more_body = False
                    self.cycle.wake()
            elif isinstance(event, h11.ConnectionClosed):
                if self.cycle is None:
                    self.close(linger=False)
                return

    def _start_cycle(self, event: h11.Request) -> None:
        target = event.target
        scheme = "http"
        authority: bytes | None = None
        if target.startswith(b"/"):
            raw_path, _, query = target.partition(b"?")
        elif target == b"*" and event.method == b"OPTIONS":
            raw_path, query = b"*", b""
        elif target.lower().startswith(b"http://"):  # absolute-form (RFC 9112 Section 3.2.2)
            parts = urllib.parse.urlsplit(target.decode("ascii"))
            raw_path = (parts.path or "/").encode("ascii")
            query = parts.query.encode("ascii")
            authority = parts.netloc.encode("ascii")  # replaces Host (RFC 9112 Section 3.2.2)
        elif event.method == b"CONNECT":
            self._reject(501)
            return
        else:
            self._reject(400)
            return
        names = {name.lower() for name, _ in event.headers}
        if b"transfer-encoding" in names and b"content-length" in names:
            # RFC 9112 Section 6.3 item 3: both framings is a smuggling signal; h11 lets
            # Transfer-Encoding win and keeps both headers visible, so refuse it here.
            self._reject(400)
            return
        headers = [(name.lower(), value) for name, value in event.headers]
        if authority is not None:
            headers = [(b"host", authority), *(h for h in headers if h[0] != b"host")]
        scope: Scope = {
            "type": "http",
            "asgi": {"version": ASGI_VERSION, "spec_version": HTTP_SPEC_VERSION},
            "http_version": event.http_version.decode("ascii"),
            "method": event.method.decode("ascii"),
            "scheme": scheme,
            "path": urllib.parse.unquote(raw_path.decode("ascii")),
            "raw_path": raw_path,
            "query_string": query,
            "root_path": "",
            "headers": headers,
            "client": self._client,
            "server": self._local,
            "state": dict(self.server.lifespan.state),  # shallow copy per request
        }
        self.cycle = _Cycle(
            self, scope, waiting_for_100=self.conn.they_are_waiting_for_100_continue
        )
        task = self.loop.create_task(self.cycle.run(self.server.app))
        self.server.tasks.add(task)
        task.add_done_callback(self.server.tasks.discard)

    # -- response side ------------------------------------------------------

    def write(self, data: bytes | None) -> None:
        if data:
            self.transport.write(data)

    def date_header(self) -> bytes:
        return email.utils.formatdate(self.config.clock(), usegmt=True).encode("ascii")

    def response_complete(self) -> None:
        """Called once the response has been fully handed to the transport."""
        self.server.total_requests += 1
        conn = self.conn
        must_close = (
            conn.our_state is h11.MUST_CLOSE
            or conn.their_state in (h11.CLOSED, h11.MUST_CLOSE)
            or conn.their_state is h11.SEND_BODY  # unread request body (RFC 9112 Section 9.3)
            or self.draining
        )
        if must_close:
            self.close(linger=True)
            return
        if conn.our_state is h11.DONE and conn.their_state is h11.DONE:
            conn.start_next_cycle()
            self.cycle = None
            self._pipeline_blocked = False
            self.sync_reading()
            self._arm_idle()
            self._handle_events()  # a pipelined request may already be buffered

    def _reject(self, status: int) -> None:
        cycle = self.cycle
        if cycle is not None:
            cycle.disconnected = True
            cycle.wake()
        if cycle is None or not cycle.response_started:
            phrase = http.HTTPStatus(status).phrase.encode("ascii")
            headers = [
                (b"content-length", str(len(phrase)).encode()),
                (b"content-type", b"text/plain; charset=utf-8"),
                (b"connection", b"close"),
                (b"date", self.date_header()),
            ]
            with contextlib.suppress(h11.LocalProtocolError):
                response = h11.Response(status_code=status, headers=headers, reason=phrase)
                self.write(self.conn.send(response))
                self.write(self.conn.send(h11.Data(data=phrase)))
                self.write(self.conn.send(h11.EndOfMessage()))
        self.close(linger=True)

    # -- flow control and lifecycle ----------------------------------------

    def sync_reading(self) -> None:
        over = self.cycle is not None and len(self.cycle.body) > self.config.max_buffered_body
        want_pause = over or self._pipeline_blocked
        if want_pause and not self._reading_paused:
            self.transport.pause_reading()
            self._reading_paused = True
        elif not want_pause and self._reading_paused:
            self.transport.resume_reading()
            self._reading_paused = False

    def close(self, *, linger: bool) -> None:
        """Close now, or half-close and keep discarding input for ``close_linger`` seconds."""
        if self.closing:
            return
        self.closing = True
        self._cancel_timers()
        lingering = linger and not self._peer_eof  # nothing left to drain after the peer's FIN
        if lingering and self.transport.can_write_eof() and not self.transport.is_closing():
            self.transport.write_eof()
            self._linger_timer = self.loop.call_later(
                self.config.close_linger, self.transport.close
            )
            if self._reading_paused:
                self.transport.resume_reading()
                self._reading_paused = False
        else:
            self.transport.close()

    def abort(self) -> None:
        self.closing = True
        self._cancel_timers()
        self.transport.abort()

    def begin_drain(self) -> None:
        self.draining = True
        if self.cycle is None:
            self.close(linger=False)

    def _arm_idle(self) -> None:
        self._cancel_idle()
        self._idle_timer = self.loop.call_later(self.config.keep_alive_timeout, self._on_idle)

    def _on_idle(self) -> None:
        self._idle_timer = None
        if self.cycle is None and self._header_timer is None:
            self.close(linger=False)

    def _on_header_timeout(self) -> None:
        self._header_timer = None
        if self.cycle is None and not self.closing:
            self._reject(408)

    def _cancel_idle(self) -> None:
        if self._idle_timer is not None:
            self._idle_timer.cancel()
            self._idle_timer = None

    def _cancel_header(self) -> None:
        if self._header_timer is not None:
            self._header_timer.cancel()
            self._header_timer = None

    def _cancel_timers(self) -> None:
        self._cancel_idle()
        self._cancel_header()
        if self._linger_timer is not None:
            self._linger_timer.cancel()
            self._linger_timer = None


def _addr(value: Any) -> tuple[str, int] | None:
    """Reduce a TCP sockaddr (2 fields for IPv4, 4 for IPv6) to ``(host, port)``."""
    if value is None or isinstance(value, str | bytes):
        return None  # a UNIX socket has a path, not a (host, port) pair
    return (str(value[0]), int(value[1]))


class Server:
    """Owns the listener, the lifespan, the connection set, and the drain sequence."""

    def __init__(
        self,
        app: ASGIApp,
        *,
        host: str = "127.0.0.1",
        port: int = 0,
        config: ServerConfig | None = None,
    ) -> None:
        self.app = app
        self.host = host
        self.port = port
        self.config = config or ServerConfig()
        self.lifespan = LifespanManager(app, required=self.config.lifespan_required)
        self.connections: set[Http11Protocol] = set()
        self.tasks: set[asyncio.Task[None]] = set()
        self.errors: list[BaseException] = []
        self.accepted = 0
        self.total_requests = 0
        self._listener: asyncio.Server | None = None
        self._stop = asyncio.Event()
        self._drained = asyncio.Event()
        self._drained.set()
        self._shut_down = False

    async def start(self) -> None:
        """Run lifespan startup, then bind. A failed startup never opens the listener."""
        await self.lifespan.startup()
        self._listener = await asyncio.get_running_loop().create_server(
            lambda: Http11Protocol(self), self.host, self.port
        )
        self.port = self._listener.sockets[0].getsockname()[1]

    def note_connection_gone(self) -> None:
        if not self.connections:
            self._drained.set()

    def request_shutdown(self) -> None:
        """Idempotent and loop-thread only; this is what a SIGTERM handler calls."""
        self._stop.set()

    async def serve(self, ready: asyncio.Event | None = None, grace: float | None = None) -> None:
        await self.start()
        if ready is not None:
            ready.set()
        await self._stop.wait()
        await self.shutdown(grace)

    async def shutdown(self, grace: float | None = None) -> None:
        """Stop accepting, drain connections, cancel stragglers after ``grace``, then lifespan."""
        if self._shut_down:
            return
        self._shut_down = True
        if self._listener is not None:
            self._listener.close()
        self._drained.clear()
        for connection in list(self.connections):
            connection.begin_drain()
        self.note_connection_gone()
        try:
            await asyncio.wait_for(self._quiesce(), grace)
        except TimeoutError:
            for task in list(self.tasks):
                task.cancel()
            for connection in list(self.connections):
                connection.abort()
            await self._quiesce()
        if self._listener is not None:
            await self._listener.wait_closed()
        await self.lifespan.shutdown()

    async def _quiesce(self) -> None:
        await self._drained.wait()
        if self.tasks:
            await asyncio.gather(*list(self.tasks), return_exceptions=True)


def install_signal_handlers(
    server: Server, signals: Iterable[signal.Signals] = (signal.SIGTERM, signal.SIGINT)
) -> Callable[[], None]:
    """Route signals to ``server.request_shutdown``; returns a function that removes them."""
    loop = asyncio.get_running_loop()
    installed = list(signals)
    for sig in installed:
        loop.add_signal_handler(sig, server.request_shutdown)

    def remove() -> None:
        for sig in installed:
            loop.remove_signal_handler(sig)

    return remove
