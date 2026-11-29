"""Request-scoped state: `scope["state"]` versus `ContextVar`, proven in process.

Pinned to starlette 1.10.0, fastapi 0.162.0, anyio 4.16.0 and the uvicorn 0.54.0 behaviours that
`MiniServer` models (task per request, `app_state.copy()` per request scope, lifespan in its own
task).
"""

import asyncio
import contextvars
import sys
import threading
from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from typing import Any, cast

import httpx
import pytest
from starlette.applications import Starlette
from starlette.concurrency import run_in_threadpool
from starlette.requests import Request
from starlette.responses import PlainTextResponse
from starlette.types import ASGIApp, Receive, Scope, Send

from api_labs.f10_asgi_and_starlette_internals.asgi_state_isolation_and_contextvars import (
    CORRELATION_ID,
    CopyScopeMiddleware,
    EnsureStateMiddleware,
    MiniServer,
    Pool,
    Trace,
    build_fastapi_app,
    build_starlette_app,
    measure_context_costs,
    run_in_bare_thread,
    sanitize_correlation_id,
)


def client_for(app: ASGIApp) -> httpx.AsyncClient:
    transport = httpx.ASGITransport(app=cast("Any", app))
    return httpx.AsyncClient(transport=transport, base_url="http://test")


ABC = {"x-correlation-id": "abc"}


def make_lifespan(pool: Pool, trace: Trace) -> Any:
    @asynccontextmanager
    async def lifespan(app: Starlette) -> AsyncGenerator[dict[str, Any]]:
        CORRELATION_ID.set("set-in-lifespan")
        trace["lifespan"] = f"var={CORRELATION_ID.get()}"
        yield {"pool": pool, "greeting": "hello"}

    return lifespan


# --- ContextVar: what travels where ------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_async_endpoint_write_reaches_outer_middleware_and_is_reset_afterwards() -> None:
    trace: Trace = {}
    async with client_for(build_starlette_app(trace)) as client:
        await client.get("/async-write", headers=ABC)
    assert trace["endpoint"] == "var=abc state=abc"
    # same task all the way down: the endpoint's set() is visible to middleware after the call
    assert trace["inner:exit"] == "var=written-in-endpoint state=abc"
    assert CORRELATION_ID.get() == "unset"  # the outer middleware reset its token


@pytest.mark.unit
@pytest.mark.asyncio
async def test_sync_endpoint_sees_var_but_its_var_write_is_lost_and_state_write_survives() -> None:
    trace: Trace = {"loop-ident": str(threading.get_ident())}
    app = build_starlette_app(trace)
    async with MiniServer(app) as server:
        await server.request("/sync", headers=ABC)
    assert trace["endpoint-thread-ident"] == "worker"
    assert trace["endpoint-thread"] == "var=abc state=abc"  # context copied down into the thread
    assert trace["inner:exit"] == "var=abc state=abc"  # the thread's set() never came back up
    assert server.last_scope["state"]["written_in_thread"] == "yes"  # the dict is shared


@pytest.mark.unit
@pytest.mark.asyncio
async def test_thread_hops_copy_the_context_except_a_bare_thread() -> None:
    trace: Trace = {}
    async with client_for(build_starlette_app(trace)) as client:
        await client.get("/threads", headers=ABC)
    assert trace["asyncio.to_thread"] == "var=abc state=abc"
    assert trace["run_in_threadpool"] == "var=abc state=abc"
    assert trace["bare-thread-copy"] == "var=abc state=abc"
    inherits = bool(getattr(sys.flags, "thread_inherit_context", False))
    # a bare Thread starts empty, except where thread_inherit_context is on (free-threaded builds)
    assert trace["bare-thread"] == ("var=abc state=abc" if inherits else "var=unset state=abc")


@pytest.mark.unit
def test_bare_thread_helper_reraises_and_copy_flag_controls_visibility() -> None:
    token = CORRELATION_ID.set("main")
    try:
        copied = run_in_bare_thread(CORRELATION_ID.get, copy=True)
        assert copied == "main"
        inherits = bool(getattr(sys.flags, "thread_inherit_context", False))
        assert run_in_bare_thread(CORRELATION_ID.get) == ("main" if inherits else "unset")

        def boom() -> str:
            raise KeyError("from thread")

        with pytest.raises(KeyError, match="from thread"):
            run_in_bare_thread(boom)
    finally:
        CORRELATION_ID.reset(token)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_worker_threads_do_not_carry_a_context_between_jobs() -> None:
    def write() -> None:
        CORRELATION_ID.set("leak")

    for _ in range(10):
        await run_in_threadpool(write)
        assert await run_in_threadpool(CORRELATION_ID.get) == "unset"
    assert CORRELATION_ID.get() == "unset"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_background_tasks_run_inside_the_middleware_and_see_both_carriers() -> None:
    trace: Trace = {}
    async with client_for(build_starlette_app(trace)) as client:
        await client.get("/background-async", headers=ABC)
        await client.get("/background-sync", headers={"x-correlation-id": "def"})
    assert trace["background-async"] == "var=abc state=abc"
    assert trace["background-sync"] == "var=def state=def"  # sync task: threadpool copy


@pytest.mark.unit
@pytest.mark.asyncio
async def test_detached_task_keeps_a_snapshot_after_the_middleware_reset() -> None:
    trace: Trace = {}
    release = asyncio.Event()
    tasks: list[asyncio.Task[None]] = []
    app = build_starlette_app(trace, detached=tasks, release=release)
    async with client_for(app) as client:
        await client.get("/detached", headers=ABC)
        await client.get("/detached-clean", headers=ABC)
    assert CORRELATION_ID.get() == "unset"  # the request is over and the token is reset
    release.set()
    await asyncio.gather(*tasks)
    assert trace["detached"] == "var=abc state=abc"  # snapshot taken by create_task
    assert trace["detached-clean"] == "var=unset state=abc"  # context=Context(): nothing copied


@pytest.mark.unit
@pytest.mark.asyncio
async def test_concurrent_requests_keep_their_own_var_while_a_module_global_is_clobbered() -> None:
    count = 5
    trace: Trace = {}
    entry = build_starlette_app(trace)
    entry.app.state.barrier = asyncio.Barrier(count)
    ids = [f"id-{i}" for i in range(count)]
    async with client_for(entry) as client:
        responses = await asyncio.gather(
            *(client.get("/concurrent", headers={"x-correlation-id": i}) for i in ids)
        )
    bodies = [r.json() for r in responses]
    assert [b["var"] for b in bodies] == ids
    assert [b["state"] for b in bodies] == ids
    assert len({b["global"] for b in bodies}) == 1  # last writer wins for everyone


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unreset_var_leaks_between_sequential_requests_that_share_a_task() -> None:
    trace: Trace = {}
    app = build_starlette_app(trace, reset=False, probe_outside=True)
    async with client_for(app) as client:
        await client.get("/background-async")
        first = trace["outer:enter"]
        await client.get("/background-async")
        second = trace["outer:enter"]
    assert first == "var=unset state=-"
    assert second == "var=req-1 state=-"  # request 1's value survived into request 2
    assert CORRELATION_ID.get() == "req-2"  # and into the caller's own context


@pytest.mark.unit
@pytest.mark.asyncio
async def test_reset_prevents_the_leak_and_task_per_request_hides_it() -> None:
    trace: Trace = {}
    reset_app = build_starlette_app(trace, reset=True, probe_outside=True)
    async with client_for(reset_app) as client:
        await client.get("/background-async")
        await client.get("/background-async")
    assert trace["outer:enter"] == "var=unset state=-"

    trace2: Trace = {}
    leaky = build_starlette_app(trace2, reset=False, probe_outside=True)
    async with MiniServer(leaky) as server:
        await server.request("/background-async")
        await server.request("/background-async")
    assert trace2["outer:enter"] == "var=unset state=-"  # each request task has its own copy
    assert CORRELATION_ID.get() == "unset"  # the caller's context never saw the writes


@pytest.mark.unit
@pytest.mark.asyncio
async def test_eager_task_factory_still_gives_the_child_its_own_context() -> None:
    loop = asyncio.get_running_loop()
    previous = loop.get_task_factory()
    loop.set_task_factory(asyncio.eager_task_factory)
    seen: list[str] = []

    async def child() -> None:
        seen.append(CORRELATION_ID.get())
        CORRELATION_ID.set("child")  # runs eagerly, inside create_task, before it returns

    try:
        token = CORRELATION_ID.set("parent")
        task = asyncio.create_task(child())
        assert task.done()  # eager: finished before create_task returned
        assert CORRELATION_ID.get() == "parent"
        CORRELATION_ID.reset(token)
    finally:
        loop.set_task_factory(previous)
    assert seen == ["parent"]


@pytest.mark.unit
def test_copy_context_is_a_snapshot_not_a_view() -> None:
    var: contextvars.ContextVar[str] = contextvars.ContextVar("snap", default="d")
    token = var.set("before")
    snapshot = contextvars.copy_context()
    var.set("after")
    assert snapshot.run(var.get) == "before"
    snapshot.run(var.set, "inside")
    assert var.get() == "after"  # a write inside the copy never reaches the original
    assert snapshot[var] == "inside"
    var.reset(token)


@pytest.mark.unit
def test_measure_context_costs_reports_every_operation() -> None:
    costs = measure_context_costs(iterations=2000)
    assert set(costs) == {
        "ContextVar.get",
        "ContextVar.set+reset",
        "copy_context (0 vars)",
        "copy_context (1000 vars)",
    }
    assert all(ns > 0 for ns in costs.values())


# --- scope["state"]: identity, copies, and lifetime --------------------------------------------


@pytest.mark.unit
def test_request_state_is_a_view_of_scope_state_shared_by_every_request_object() -> None:
    scope: Scope = {"type": "http", "state": {}}
    first, second = Request(scope), Request(scope)
    first.state.user = "alice"
    assert second.state.user == "alice"
    assert scope["state"] == {"user": "alice"}
    with pytest.raises(AttributeError):
        _ = first.state.missing


@pytest.mark.unit
def test_replacing_scope_state_after_first_access_leaves_a_stale_view() -> None:
    scope: Scope = {"type": "http", "state": {}}
    early = Request(scope)
    early.state.a = 1  # caches a State bound to the first dict
    scope["state"] = {}
    assert len(Request(scope).state) == 0
    assert early.state.a == 1  # the cached view still points at the replaced dict


async def _writer(scope: Scope, receive: Receive, send: Send) -> None:
    Request(scope).state.written = "inner"
    await PlainTextResponse("ok")(scope, receive, send)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_scope_copy_made_before_state_exists_hides_writes_from_the_outer_layer() -> None:
    outer_saw: dict[str, bool] = {}
    server_scope: dict[str, Scope] = {}

    def observer(inner: ASGIApp, label: str) -> ASGIApp:
        async def app(scope: Scope, receive: Receive, send: Send) -> None:
            server_scope["scope"] = scope
            await inner(scope, receive, send)
            outer_saw[label] = "written" in scope.get("state", {})

        return app

    async with client_for(observer(CopyScopeMiddleware(_writer), "broken")) as client:
        await client.get("/")
    assert "state" not in server_scope["scope"]  # ASGITransport provides no scope["state"]
    assert outer_saw["broken"] is False

    fixed = observer(EnsureStateMiddleware(CopyScopeMiddleware(_writer)), "fixed")
    async with client_for(fixed) as client:
        await client.get("/")
    assert outer_saw["fixed"] is True  # the copy shares the dict created up front


@pytest.mark.unit
@pytest.mark.asyncio
async def test_lifespan_state_is_shallow_copied_so_rebinding_isolates_and_mutation_leaks() -> None:
    trace: Trace = {}
    pool = Pool(hits=[])
    app = build_starlette_app(trace, lifespan=make_lifespan(pool, trace))
    async with MiniServer(app) as server:
        first = (await server.request("/state", headers={"x-correlation-id": "one"})).json()
        scope_one = server.last_scope
        second = (await server.request("/state", headers={"x-correlation-id": "two"})).json()
    assert scope_one["state"] is not server.state  # a copy per request
    assert scope_one["state"]["pool"] is pool  # but a shallow one: same Pool object
    assert first["greeting_before"] == second["greeting_before"] == "hello"  # rebinding isolated
    assert server.state["greeting"] == "hello"
    assert (first["pool_hits"], second["pool_hits"]) == (1, 2)  # mutation leaked across requests
    assert pool.hits == ["one", "two"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_app_state_is_process_global_while_request_state_is_per_request() -> None:
    trace: Trace = {}
    app = build_starlette_app(trace, lifespan=make_lifespan(Pool(hits=[]), trace))
    async with MiniServer(app) as server:
        counters = [(await server.request("/state")).json()["app_counter"] for _ in range(3)]
    assert counters == [1, 2, 3]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_contextvar_set_in_lifespan_never_reaches_request_tasks() -> None:
    trace: Trace = {}
    app = build_starlette_app(
        trace, probe_outside=True, lifespan=make_lifespan(Pool(hits=[]), trace)
    )
    async with MiniServer(app) as server:
        await server.request("/state")
    assert trace["lifespan"] == "var=set-in-lifespan"  # it was set...
    assert trace["outer:enter"] == "var=unset state=-"  # ...in a different task's context


@pytest.mark.unit
@pytest.mark.asyncio
async def test_polluted_server_context_reaches_request_tasks_unless_reset_contextvars() -> None:
    token = CORRELATION_ID.set("polluted")
    try:
        trace: Trace = {}
        async with MiniServer(build_starlette_app(trace, probe_outside=True)) as server:
            await server.request("/background-async")
        assert trace["outer:enter"] == "var=polluted state=-"

        trace2: Trace = {}
        app = build_starlette_app(trace2, probe_outside=True)
        async with MiniServer(app, reset_contextvars=True) as isolated:
            await isolated.request("/background-async")
        assert trace2["outer:enter"] == "var=unset state=-"
    finally:
        CORRELATION_ID.reset(token)


# --- FastAPI dependencies and background tasks -------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_async_dependency_set_is_visible_in_the_endpoint_sync_dependency_set_is_not() -> None:
    trace: Trace = {}
    async with client_for(build_fastapi_app(trace)) as client:
        await client.get("/dep-async", headers=ABC)
        assert trace["endpoint"] == "var=dep-async state=abc"
        await client.get("/dep-sync", headers=ABC)
    assert trace["endpoint"] == "var=abc state=abc"  # the sync dependency ran in a thread copy
    assert trace["endpoint-state-dep"] == "set-in-thread"  # request.state crosses the boundary


@pytest.mark.unit
@pytest.mark.asyncio
async def test_async_yield_dependency_enters_and_exits_in_the_request_context() -> None:
    trace: Trace = {}
    async with client_for(build_fastapi_app(trace)) as client:
        await client.get("/dep-async-yield", headers=ABC)
    assert trace["async-yield:enter"] == "var=dep-async-yield state=-"
    assert trace["endpoint"] == "var=dep-async-yield state=abc"
    assert trace["async-yield:exit"] == "var=dep-async-yield state=-"
    assert trace["async-yield:reset"] == "ok"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_sync_yield_dependency_cannot_reset_a_token_across_its_two_thread_hops() -> None:
    trace: Trace = {}
    async with client_for(build_fastapi_app(trace)) as client:
        await client.get("/dep-sync-yield", headers=ABC)
    assert trace["sync-yield:enter"] == "var=dep-sync-yield state=-"  # thread copy A
    assert trace["endpoint"] == "var=abc state=abc"  # the endpoint never saw it
    assert trace["sync-yield:exit"] == "var=abc state=-"  # teardown ran in thread copy B
    assert trace["sync-yield:reset"] == "ValueError"  # token belongs to copy A


@pytest.mark.unit
@pytest.mark.asyncio
async def test_fastapi_background_tasks_run_after_the_response_with_both_carriers() -> None:
    trace: Trace = {}
    async with client_for(build_fastapi_app(trace)) as client:
        response = await client.get("/bg", headers=ABC)
    assert response.json() == {"ok": "1"}
    assert trace["fastapi-background-async"] == "var=abc state=abc"
    assert trace["fastapi-background-sync"] == "var=abc state=abc"


# --- Untrusted inbound IDs ----------------------------------------------------------------------


@pytest.mark.unit
def test_sanitize_correlation_id_accepts_safe_ids_and_replaces_everything_else() -> None:
    def fallback() -> str:
        return "generated"

    assert sanitize_correlation_id("abc-123_X.y", fallback) == "abc-123_X.y"
    assert sanitize_correlation_id("a" * 64, fallback) == "a" * 64
    assert sanitize_correlation_id("a" * 65, fallback) == "generated"
    assert sanitize_correlation_id("has space", fallback) == "generated"
    assert sanitize_correlation_id("line\nbreak", fallback) == "generated"
    assert sanitize_correlation_id("", fallback) == "generated"
    assert sanitize_correlation_id(None, fallback) == "generated"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_middleware_replaces_a_hostile_inbound_id_before_it_reaches_state_or_var() -> None:
    trace: Trace = {}
    async with client_for(build_starlette_app(trace)) as client:
        await client.get("/async-write", headers={"x-correlation-id": "x" * 65})
    assert trace["endpoint"] == "var=req-1 state=req-1"
