"""Request-scoped state: `scope["state"]` versus `ContextVar` across the request lifecycle.

Pinned to starlette 1.10.0, fastapi 0.162.0, anyio 4.16.0 and uvicorn 0.54.0.

Two carriers of per-request data are modelled side by side:

- `scope["state"]`: a plain `dict` that the server shallow-copies from the lifespan namespace for
  every request. It is shared by reference with every layer that receives the same scope object, so
  writes travel in both directions, across threads and into background work.
- `CORRELATION_ID`: a `contextvars.ContextVar`. A value travels *down* into everything that copies
  the context (tasks, `asyncio.to_thread`, `anyio.to_thread.run_sync`), never *up* from a child.

`MiniServer` is a small in-process server that reproduces the two uvicorn behaviours the lab needs:
one task per request, and `"state": self.app_state.copy()` in each request scope. It runs the
lifespan in its own task, as uvicorn does. This module deliberately has no `from __future__
import annotations`: FastAPI resolves dependency annotations at runtime.
"""

import asyncio
import contextvars
import functools
import itertools
import json
import re
import threading
import time
from collections.abc import AsyncIterator, Callable, Iterator, Mapping
from dataclasses import dataclass
from typing import Annotated, Any

from fastapi import BackgroundTasks, Depends, FastAPI
from starlette.applications import Starlette
from starlette.background import BackgroundTask
from starlette.concurrency import run_in_threadpool
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route
from starlette.types import ASGIApp, Lifespan, Message, Receive, Scope, Send

CORRELATION_ID: contextvars.ContextVar[str] = contextvars.ContextVar(
    "correlation_id", default="unset"
)
"""The request-scoped value under study. Always set by `CorrelationMiddleware`."""

SAFE_ID = re.compile(r"^[A-Za-z0-9._-]{1,64}$")
"""Inbound correlation IDs must match this, or they are replaced (log-injection defence)."""

Trace = dict[str, str]
"""Label -> observation. One dict per app instance; tests read it after the request."""

GLOBAL_ID: list[str] = ["unset"]
"""The anti-pattern: a module global holding 'the current request id'."""


def observe(trace: Trace, label: str, scope: Scope | None = None) -> None:
    """Record the ContextVar value and `scope["state"]["correlation_id"]` the caller sees."""
    state = "-"
    if scope is not None:
        state = str(scope.get("state", {}).get("correlation_id", "-"))
    trace[label] = f"var={CORRELATION_ID.get()} state={state}"


def sanitize_correlation_id(raw: str | None, fallback: Callable[[], str]) -> str:
    """Accept an inbound ID only if it is short and made of safe characters."""
    if raw is not None and SAFE_ID.fullmatch(raw):
        return raw
    return fallback()


# --- Pure ASGI middleware ------------------------------------------------------------------


class CorrelationMiddleware:
    """Set `CORRELATION_ID` (and the same value in `scope["state"]`) for the downstream app.

    With `reset=True` (the default) the token is reset in `finally`, so the value is scoped to this
    call. With `reset=False` the value stays in the calling task's context after the call returns:
    harmless under a server that runs one task per request, a leak when many requests share a task.
    """

    def __init__(self, app: ASGIApp, *, reset: bool = True) -> None:
        self.app = app
        self.reset = reset
        self._counter = itertools.count(1)

    def _next_id(self) -> str:
        return f"req-{next(self._counter)}"

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] not in ("http", "websocket"):
            await self.app(scope, receive, send)
            return
        raw = dict(scope["headers"]).get(b"x-correlation-id")
        cid = sanitize_correlation_id(raw.decode("latin-1") if raw else None, self._next_id)
        scope.setdefault("state", {})["correlation_id"] = cid
        GLOBAL_ID[0] = cid
        token = CORRELATION_ID.set(cid)
        try:
            await self.app(scope, receive, send)
        finally:
            if self.reset:
                CORRELATION_ID.reset(token)


class ProbeMiddleware:
    """Record the ContextVar on entry and after the downstream app returns, in the same task."""

    def __init__(self, app: ASGIApp, *, trace: Trace, name: str) -> None:
        self.app = app
        self.trace = trace
        self.name = name

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        observe(self.trace, f"{self.name}:enter", scope)
        await self.app(scope, receive, send)
        observe(self.trace, f"{self.name}:exit", scope)


class CopyScopeMiddleware:
    """Hand the downstream app a shallow copy of the scope, as many wrappers do."""

    def __init__(self, app: ASGIApp) -> None:
        self.app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        await self.app(dict(scope), receive, send)


class EnsureStateMiddleware:
    """Create `scope["state"]` before anything copies the scope (for servers without it)."""

    def __init__(self, app: ASGIApp) -> None:
        self.app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        scope.setdefault("state", {})
        await self.app(scope, receive, send)


# --- Threads ---------------------------------------------------------------------------------


def run_in_bare_thread[T](fn: Callable[[], T], *, copy: bool = False) -> T:
    """Run `fn` in a plain `threading.Thread` and return its result.

    `copy=True` runs it inside `copy_context()` taken in the caller, the portable way to
    propagate the context into a thread on every CPython in the matrix.
    """
    outcome: list[T] = []
    failure: list[BaseException] = []
    target = functools.partial(contextvars.copy_context().run, fn) if copy else fn

    def body() -> None:
        try:
            outcome.append(target())
        except BaseException as exc:  # re-raised in the caller below
            failure.append(exc)

    thread = threading.Thread(target=body)
    thread.start()
    thread.join()
    if failure:
        raise failure[0]
    return outcome[0]


# --- Starlette application ------------------------------------------------------------------


@dataclass
class Pool:
    """A stand-in for a lifespan resource (a connection pool). Mutable on purpose."""

    hits: list[str]


def build_starlette_app(
    trace: Trace,
    *,
    detached: list["asyncio.Task[None]"] | None = None,
    release: asyncio.Event | None = None,
    reset: bool = True,
    probe_outside: bool = False,
    lifespan: Lifespan[Any] | None = None,
) -> "_Entry":
    """A Starlette app whose routes record what each execution context observes.

    Routes: `/async-write`, `/sync`, `/threads`, `/background-async`, `/background-sync`,
    `/detached`, `/detached-clean`, `/concurrent`, `/state`.
    """
    detached_tasks = detached if detached is not None else []

    async def async_write(request: Request) -> Response:
        observe(trace, "endpoint", request.scope)
        CORRELATION_ID.set("written-in-endpoint")
        return JSONResponse({"ok": True})

    def sync_endpoint(request: Request) -> Response:
        observe(trace, "endpoint-thread", request.scope)
        on_loop = str(threading.get_ident()) == trace["loop-ident"]
        trace["endpoint-thread-ident"] = "loop" if on_loop else "worker"
        CORRELATION_ID.set("written-in-thread")
        request.state.written_in_thread = "yes"
        return JSONResponse({"ok": True})

    async def threads(request: Request) -> Response:
        scope = request.scope
        await asyncio.to_thread(observe, trace, "asyncio.to_thread", scope)
        await run_in_threadpool(observe, trace, "run_in_threadpool", scope)
        run_in_bare_thread(functools.partial(observe, trace, "bare-thread", scope))
        run_in_bare_thread(functools.partial(observe, trace, "bare-thread-copy", scope), copy=True)
        return JSONResponse({"ok": True})

    async def background_async(request: Request) -> Response:
        scope = request.scope

        async def task() -> None:
            observe(trace, "background-async", scope)

        return JSONResponse({"ok": True}, background=BackgroundTask(task))

    async def background_sync(request: Request) -> Response:
        scope = request.scope
        return JSONResponse(
            {"ok": True},
            background=BackgroundTask(observe, trace, "background-sync", scope),
        )

    async def spawn_detached(request: Request, *, clean: bool) -> Response:
        scope = request.scope
        gate = release if release is not None else asyncio.Event()

        async def work() -> None:
            await gate.wait()
            observe(trace, "detached-clean" if clean else "detached", scope)

        context = contextvars.Context() if clean else None
        detached_tasks.append(asyncio.create_task(work(), context=context))
        return JSONResponse({"ok": True})

    async def detached_route(request: Request) -> Response:
        return await spawn_detached(request, clean=False)

    async def detached_clean_route(request: Request) -> Response:
        return await spawn_detached(request, clean=True)

    async def concurrent(request: Request) -> Response:
        barrier: asyncio.Barrier = request.app.state.barrier
        await barrier.wait()  # every request has run its middleware before any continues
        return JSONResponse(
            {
                "var": CORRELATION_ID.get(),
                "state": request.state.correlation_id,
                "global": GLOBAL_ID[0],
            }
        )

    async def state_route(request: Request) -> Response:
        pool: Pool = request.state.pool
        before = getattr(request.state, "greeting", "missing")
        request.state.greeting = "mutated"
        pool.hits.append(request.state.correlation_id)
        counter = getattr(request.app.state, "counter", 0) + 1
        request.app.state.counter = counter
        return JSONResponse(
            {
                "greeting_before": before,
                "pool_hits": len(pool.hits),
                "app_counter": counter,
                "var": CORRELATION_ID.get(),
            }
        )

    app = Starlette(
        lifespan=lifespan,
        routes=[
            Route("/async-write", async_write),
            Route("/sync", sync_endpoint),
            Route("/threads", threads),
            Route("/background-async", background_async),
            Route("/background-sync", background_sync),
            Route("/detached", detached_route),
            Route("/detached-clean", detached_clean_route),
            Route("/concurrent", concurrent),
            Route("/state", state_route),
        ],
    )
    inner: ASGIApp = ProbeMiddleware(app, trace=trace, name="inner")
    wrapped: ASGIApp = CorrelationMiddleware(inner, reset=reset)
    if probe_outside:
        wrapped = ProbeMiddleware(wrapped, trace=trace, name="outer")
    return _Entry(wrapped, app)


class _Entry:
    """Expose the Starlette app (for `app.state`) behind a middleware chain built by hand."""

    def __init__(self, entry: ASGIApp, app: Starlette) -> None:
        self.entry = entry
        self.app = app

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        await self.entry(scope, receive, send)


# --- FastAPI application: dependencies and BackgroundTasks ---------------------------------


def _trace(request: Request) -> Trace:
    trace: Trace = request.app.state.trace
    return trace


async def dep_async_set(request: Request) -> str:
    CORRELATION_ID.set("dep-async")
    return "dep-async"


def dep_sync_set(request: Request) -> str:
    CORRELATION_ID.set("dep-sync")
    request.state.dep_sync = "set-in-thread"
    return "dep-sync"


async def dep_async_yield(request: Request) -> AsyncIterator[str]:
    trace = _trace(request)
    token = CORRELATION_ID.set("dep-async-yield")
    observe(trace, "async-yield:enter")
    yield "dep-async-yield"
    observe(trace, "async-yield:exit")
    try:
        CORRELATION_ID.reset(token)
        trace["async-yield:reset"] = "ok"
    except ValueError as exc:
        trace["async-yield:reset"] = type(exc).__name__


def dep_sync_yield(request: Request) -> Iterator[str]:
    trace = _trace(request)
    token = CORRELATION_ID.set("dep-sync-yield")
    observe(trace, "sync-yield:enter")
    yield "dep-sync-yield"
    observe(trace, "sync-yield:exit")
    try:
        CORRELATION_ID.reset(token)
        trace["sync-yield:reset"] = "ok"
    except ValueError as exc:
        trace["sync-yield:reset"] = type(exc).__name__


def build_fastapi_app(trace: Trace) -> FastAPI:
    """A FastAPI app whose dependencies and background tasks record what they observe."""
    app = FastAPI()
    app.state.trace = trace

    @app.get("/dep-async")
    async def dep_async_route(
        request: Request, _: Annotated[str, Depends(dep_async_set)]
    ) -> dict[str, str]:
        observe(trace, "endpoint", request.scope)
        return {"ok": "1"}

    @app.get("/dep-sync")
    async def dep_sync_route(
        request: Request, _: Annotated[str, Depends(dep_sync_set)]
    ) -> dict[str, str]:
        observe(trace, "endpoint", request.scope)
        trace["endpoint-state-dep"] = str(getattr(request.state, "dep_sync", "missing"))
        return {"ok": "1"}

    @app.get("/dep-async-yield")
    async def dep_async_yield_route(
        request: Request, _: Annotated[str, Depends(dep_async_yield)]
    ) -> dict[str, str]:
        observe(trace, "endpoint", request.scope)
        return {"ok": "1"}

    @app.get("/dep-sync-yield")
    async def dep_sync_yield_route(
        request: Request, _: Annotated[str, Depends(dep_sync_yield)]
    ) -> dict[str, str]:
        observe(trace, "endpoint", request.scope)
        return {"ok": "1"}

    @app.get("/bg")
    async def bg_route(request: Request, tasks: BackgroundTasks) -> dict[str, str]:
        scope = request.scope

        async def run_async() -> None:
            observe(trace, "fastapi-background-async", scope)

        tasks.add_task(run_async)
        tasks.add_task(observe, trace, "fastapi-background-sync", scope)
        return {"ok": "1"}

    app.add_middleware(CorrelationMiddleware)
    return app


# --- A small in-process server ---------------------------------------------------------------


@dataclass(frozen=True)
class ServerResponse:
    status: int
    headers: dict[str, str]
    body: bytes

    def json(self) -> Any:
        return json.loads(self.body)


class MiniServer:
    """One task per request, `scope["state"]` copied from the lifespan namespace per request.

    Mirrors uvicorn 0.54.0: `loop.create_task(self.cycle.run_asgi(app))` per request in
    `protocols/http/h11_impl.py`, `"state": self.app_state.copy()` in the request scope, and the
    lifespan in its own task (`lifespan/on.py`). `reset_contextvars=True` models
    `--reset-contextvars`: each request task starts in an empty `contextvars.Context`.
    """

    def __init__(
        self,
        app: ASGIApp,
        *,
        state: dict[str, Any] | None = None,
        lifespan: bool = True,
        reset_contextvars: bool = False,
    ) -> None:
        self.app = app
        self.state: dict[str, Any] = state if state is not None else {}
        self.use_lifespan = lifespan
        self.reset_contextvars = reset_contextvars
        self.last_scope: Scope = {}
        self._lifespan_task: asyncio.Task[None] | None = None
        self._to_app: asyncio.Queue[Message] = asyncio.Queue()
        self._from_app: asyncio.Queue[Message] = asyncio.Queue()

    async def __aenter__(self) -> "MiniServer":
        if self.use_lifespan:
            scope: Scope = {
                "type": "lifespan",
                "asgi": {"version": "3.0", "spec_version": "2.0"},
                "state": self.state,
            }

            async def run_lifespan() -> None:
                await self.app(scope, self._to_app.get, self._from_app.put)

            self._lifespan_task = asyncio.create_task(run_lifespan())
            await self._to_app.put({"type": "lifespan.startup"})
            reply = await self._from_app.get()
            if reply["type"] != "lifespan.startup.complete":
                raise RuntimeError(f"lifespan startup failed: {reply}")
        return self

    async def __aexit__(self, *exc_info: object) -> None:
        if self._lifespan_task is not None:
            await self._to_app.put({"type": "lifespan.shutdown"})
            reply = await self._from_app.get()
            await self._lifespan_task
            if reply["type"] != "lifespan.shutdown.complete":
                raise RuntimeError(f"lifespan shutdown failed: {reply}")

    async def request(
        self, path: str, *, headers: Mapping[str, str] | None = None
    ) -> ServerResponse:
        scope: Scope = {
            "type": "http",
            "asgi": {"version": "3.0", "spec_version": "2.3"},
            "http_version": "1.1",
            "method": "GET",
            "scheme": "http",
            "path": path,
            "raw_path": path.encode(),
            "root_path": "",
            "query_string": b"",
            "headers": [(k.lower().encode(), v.encode()) for k, v in (headers or {}).items()],
            "server": ("test", 80),
            "client": ("127.0.0.1", 50000),
            "state": self.state.copy(),
        }
        self.last_scope = scope
        context = contextvars.Context() if self.reset_contextvars else None
        return await asyncio.create_task(self._serve(scope), context=context)

    async def _serve(self, scope: Scope) -> ServerResponse:
        sent: list[Message] = []
        done = asyncio.Event()
        delivered = False

        async def receive() -> Message:
            nonlocal delivered
            if not delivered:
                delivered = True
                return {"type": "http.request", "body": b"", "more_body": False}
            await done.wait()
            return {"type": "http.disconnect"}

        async def send(message: Message) -> None:
            sent.append(message)
            if message["type"] == "http.response.body" and not message.get("more_body", False):
                done.set()

        await self.app(scope, receive, send)
        start = next(m for m in sent if m["type"] == "http.response.start")
        headers = {k.decode(): v.decode() for k, v in start["headers"]}
        body = b"".join(m.get("body", b"") for m in sent if m["type"] == "http.response.body")
        return ServerResponse(start["status"], headers, body)


# --- Cost of the machinery -------------------------------------------------------------------


def measure_context_costs(iterations: int = 200_000) -> dict[str, float]:
    """Mean nanoseconds for `get`, `set`+`reset`, and `copy_context()` at two context sizes."""
    small = contextvars.ContextVar("small", default=0)
    many = [contextvars.ContextVar(f"v{i}", default=0) for i in range(1000)]

    def per_call_ns(fn: Callable[[], object]) -> float:
        start = time.perf_counter_ns()
        for _ in range(iterations):
            fn()
        return (time.perf_counter_ns() - start) / iterations

    def set_reset() -> None:
        small.reset(small.set(1))

    costs = {
        "ContextVar.get": per_call_ns(small.get),
        "ContextVar.set+reset": per_call_ns(set_reset),
        "copy_context (0 vars)": per_call_ns(contextvars.copy_context),
    }
    for var in many:
        var.set(1)
    costs["copy_context (1000 vars)"] = per_call_ns(contextvars.copy_context)
    return costs


if __name__ == "__main__":
    for name, ns in measure_context_costs().items():
        print(f"{name}: {ns:.0f} ns")
