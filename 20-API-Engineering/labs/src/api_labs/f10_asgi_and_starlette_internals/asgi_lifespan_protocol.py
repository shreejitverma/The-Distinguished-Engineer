"""ASGI lifespan protocol 2.0: a server-side driver model, spec apps, and typed shared state.

``LifespanDriver`` models what uvicorn 0.54.0 ``LifespanOn`` does: it runs one ``lifespan``
scope task, feeds it ``lifespan.startup`` and ``lifespan.shutdown``, and hands every later
request scope a shallow copy of ``scope["state"]``.
The apps are deterministic and open no sockets.
"""

from __future__ import annotations

import asyncio
from collections.abc import AsyncGenerator, Awaitable, Callable, MutableMapping
from contextlib import asynccontextmanager
from dataclasses import dataclass
from typing import TYPE_CHECKING, Any, Literal, NotRequired, TypedDict

from starlette.applications import Starlette
from starlette.responses import JSONResponse
from starlette.routing import Route

if TYPE_CHECKING:
    from starlette.requests import Request

Scope = MutableMapping[str, Any]
Message = MutableMapping[str, Any]
Receive = Callable[[], Awaitable[Message]]
Send = Callable[[Message], Awaitable[None]]
ASGIApp = Callable[[Scope, Receive, Send], Awaitable[None]]
Mode = Literal["auto", "on"]

STATE_TRANSITION_ERROR = "Got invalid state transition on lifespan protocol."


class LifespanStateError(RuntimeError):
    """Raised inside the app's ``send()`` for a message that is invalid in the current phase."""


class FakePool:
    """A stand-in for a connection pool; records its close in a shared event log."""

    def __init__(self, events: list[str]) -> None:
        self.events = events
        self.closed = False

    async def acquire(self) -> str:
        if self.closed:
            raise RuntimeError("pool is closed")
        return "conn-1"

    async def close(self) -> None:
        self.closed = True
        self.events.append("pool.close")


class AppState(TypedDict):
    """The typed shape the lifespan yields and ``Request[AppState].state`` reads."""

    pool: FakePool
    settings: dict[str, str]
    seen: NotRequired[bool]


@dataclass
class HTTPResult:
    """Status and body of one in-process HTTP call."""

    status: int
    body: bytes


class LifespanDriver:
    """Server-side model of uvicorn 0.54.0 ``uvicorn/lifespan/on.py`` ``LifespanOn``.

    Simplified: ``except Exception`` instead of ``BaseException``, and ``LifespanStateError``
    instead of ``assert`` for invalid transitions.
    """

    def __init__(self, app: ASGIApp, *, mode: Mode = "auto", state_supported: bool = True) -> None:
        self.app = app
        self.mode = mode
        self.state: dict[str, Any] | None = {} if state_supported else None
        self.received: list[str] = []
        self.sent: list[str] = []
        self.failure_message = ""
        self.error: BaseException | None = None
        self.startup_failed = False
        self.shutdown_failed = False
        self.unsupported = False
        self.should_exit = False
        self._queue: asyncio.Queue[Message] = asyncio.Queue()
        self._startup_event = asyncio.Event()
        self._shutdown_event = asyncio.Event()
        self._task: asyncio.Task[None] | None = None

    def lifespan_scope(self) -> Scope:
        """The ``lifespan`` scope; ``state`` is present only when the server supports it."""
        scope: Scope = {"type": "lifespan", "asgi": {"version": "3.0", "spec_version": "2.0"}}
        if self.state is not None:
            scope["state"] = self.state
        return scope

    def request_scope(self, path: str = "/") -> Scope:
        """A minimal ``http`` scope whose ``state`` is a shallow copy of the lifespan state."""
        scope: Scope = {
            "type": "http",
            "asgi": {"version": "3.0", "spec_version": "2.3"},
            "http_version": "1.1",
            "method": "GET",
            "scheme": "http",
            "path": path,
            "raw_path": path.encode("ascii"),
            "root_path": "",
            "query_string": b"",
            "headers": [(b"host", b"test")],
            "client": ("127.0.0.1", 9),
            "server": ("127.0.0.1", 80),
        }
        if self.state is not None:
            scope["state"] = dict(self.state)
        return scope

    async def startup(self) -> None:
        """Start the lifespan task, send ``lifespan.startup``, and wait for the app's reply."""
        self._task = asyncio.get_running_loop().create_task(self._main())
        await self._queue.put({"type": "lifespan.startup"})
        await self._startup_event.wait()
        if self.startup_failed or (self.error is not None and self.mode == "on"):
            self.should_exit = True

    async def shutdown(self) -> None:
        """Send ``lifespan.shutdown`` unless the lifespan task already failed or ended."""
        if self.error is not None:
            return
        await self._queue.put({"type": "lifespan.shutdown"})
        await self._shutdown_event.wait()
        if self.shutdown_failed or (self.error is not None and self.mode == "on"):
            self.should_exit = True
        if self._task is not None:
            await self._task

    async def _main(self) -> None:
        try:
            await self.app(self.lifespan_scope(), self._receive, self._send)
        except Exception as exc:
            self.error = exc
            if not (self.startup_failed or self.shutdown_failed):
                self.unsupported = self.mode == "auto"
        finally:
            self._startup_event.set()
            self._shutdown_event.set()

    async def _receive(self) -> Message:
        message = await self._queue.get()
        self.received.append(str(message["type"]))
        return message

    async def _send(self, message: Message) -> None:
        kind = str(message["type"])
        started = self._startup_event.is_set()
        stopped = self._shutdown_event.is_set()
        if kind in ("lifespan.startup.complete", "lifespan.startup.failed"):
            if started or stopped:
                raise LifespanStateError(STATE_TRANSITION_ERROR)
        elif kind in ("lifespan.shutdown.complete", "lifespan.shutdown.failed"):
            if not started or stopped:
                raise LifespanStateError(STATE_TRANSITION_ERROR)
        else:
            raise LifespanStateError(f"unknown lifespan message {kind!r}")
        self.sent.append(kind)
        if kind == "lifespan.startup.complete":
            self._startup_event.set()
        elif kind == "lifespan.startup.failed":
            self._startup_event.set()
            self.startup_failed = True
            self.failure_message = str(message.get("message", ""))
        elif kind == "lifespan.shutdown.complete":
            self._shutdown_event.set()
        else:
            self._shutdown_event.set()
            self.shutdown_failed = True
            self.failure_message = str(message.get("message", ""))


async def call_http(app: ASGIApp, scope: Scope) -> HTTPResult:
    """Run one request through ``app`` and collect the status and body."""
    inbound: list[Message] = [{"type": "http.request", "body": b"", "more_body": False}]
    sent: list[Message] = []

    async def receive() -> Message:
        return inbound.pop(0) if inbound else {"type": "http.disconnect"}

    async def send(message: Message) -> None:
        sent.append(message)

    await app(scope, receive, send)
    status = next(int(m["status"]) for m in sent if m["type"] == "http.response.start")
    body = b"".join(bytes(m.get("body", b"")) for m in sent if m["type"] == "http.response.body")
    return HTTPResult(status, body)


def raw_lifespan_app(
    events: list[str], *, fail_startup: bool = False, fail_shutdown: bool = False
) -> ASGIApp:
    """The spec's example app, extended: it stores a pool in ``scope["state"]`` at startup."""
    pool_holder: list[FakePool] = []

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] == "lifespan":
            while True:
                message = await receive()
                if message["type"] == "lifespan.startup":
                    try:
                        if "state" not in scope:
                            raise RuntimeError("server does not support lifespan state")
                        events.append("startup")
                        pool = FakePool(events)
                        pool_holder.append(pool)
                        if fail_startup:
                            raise RuntimeError("db unreachable")
                        scope["state"]["pool"] = pool
                    except Exception as exc:
                        for pool in pool_holder:
                            await pool.close()
                        await send({"type": "lifespan.startup.failed", "message": str(exc)})
                        return
                    await send({"type": "lifespan.startup.complete"})
                elif message["type"] == "lifespan.shutdown":
                    try:
                        for pool in pool_holder:
                            await pool.close()
                        if fail_shutdown:
                            raise RuntimeError("flush failed")
                    except Exception as exc:
                        await send({"type": "lifespan.shutdown.failed", "message": str(exc)})
                        return
                    await send({"type": "lifespan.shutdown.complete"})
                    return
        else:
            pool = scope["state"]["pool"]
            body = b"closed" if pool.closed else b"open"
            await send({"type": "http.response.start", "status": 200, "headers": []})
            await send({"type": "http.response.body", "body": body})

    return app


def http_only_app() -> ASGIApp:
    """An app that predates lifespan: it asserts the scope is HTTP, so ``lifespan`` crashes it."""

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            raise AssertionError("this app only handles http scopes")
        await send({"type": "http.response.start", "status": 204, "headers": []})
        await send({"type": "http.response.body", "body": b""})

    return app


def probe_app(seen: list[Scope]) -> ASGIApp:
    """Record the lifespan scope the server passes, then follow the spec's start and stop."""

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        seen.append(dict(scope))
        await receive()
        await send({"type": "lifespan.startup.complete"})
        await receive()
        await send({"type": "lifespan.shutdown.complete"})

    return app


def build_starlette_app(
    events: list[str], *, fail_startup: bool = False, fail_shutdown: bool = False
) -> Starlette:
    """A Starlette app whose lifespan yields a typed ``AppState`` for ``Request[AppState]``."""

    @asynccontextmanager
    async def lifespan(app: Starlette) -> AsyncGenerator[AppState]:
        pool = FakePool(events)
        events.append("startup")
        try:
            if fail_startup:
                raise RuntimeError("db unreachable")
            yield AppState(pool=pool, settings={"mode": "test"})
            if fail_shutdown:
                raise RuntimeError("flush failed")
        finally:
            await pool.close()

    async def pool_status(request: Request[AppState]) -> JSONResponse:
        pool = request.state["pool"]
        return JSONResponse({"closed": pool.closed, "conn": await pool.acquire()})

    async def mark(request: Request[AppState]) -> JSONResponse:
        request.state["seen"] = True
        return JSONResponse({"marked": True})

    async def seen(request: Request[AppState]) -> JSONResponse:
        return JSONResponse({"seen": "seen" in request.state})

    async def touch_settings(request: Request[AppState]) -> JSONResponse:
        request.state["settings"]["touched"] = "yes"
        return JSONResponse(request.state["settings"])

    async def settings(request: Request[AppState]) -> JSONResponse:
        return JSONResponse(request.state["settings"])

    return Starlette(
        lifespan=lifespan,
        routes=[
            Route("/pool", pool_status),
            Route("/mark", mark),
            Route("/seen", seen),
            Route("/touch-settings", touch_settings),
            Route("/settings", settings),
        ],
    )
