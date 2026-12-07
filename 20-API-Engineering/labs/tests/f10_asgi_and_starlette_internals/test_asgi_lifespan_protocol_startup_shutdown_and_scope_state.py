"""ASGI lifespan 2.0: startup and shutdown messages, failure aborts, and scope state sharing.

The model driver is compared with the real lifespan code of uvicorn 0.54.0, Hypercorn 0.18.0,
Granian 2.8.7, Starlette 1.10.0 ``TestClient``, and asgi-lifespan 2.1.0.
"""

from __future__ import annotations

import asyncio
import contextlib
import json
from contextlib import asynccontextmanager
from typing import TYPE_CHECKING, Any, Protocol, cast

import httpx
import pytest
from asgi_lifespan import LifespanManager, LifespanNotSupported
from fastapi import APIRouter, FastAPI
from granian.asgi import LifespanProtocol as GranianLifespan
from hypercorn.app_wrappers import ASGIWrapper
from hypercorn.asyncio.lifespan import Lifespan as HypercornLifespan
from hypercorn.config import Config as HypercornConfig
from hypercorn.utils import LifespanFailureError, LifespanTimeoutError
from starlette.applications import Starlette
from starlette.exceptions import StarletteDeprecationWarning
from starlette.routing import Mount, Router
from starlette.testclient import TestClient
from uvicorn.config import Config as UvicornConfig
from uvicorn.lifespan.on import LifespanOn

from api_labs.f10_asgi_and_starlette_internals.asgi_lifespan_protocol import (
    STATE_TRANSITION_ERROR,
    ASGIApp,
    FakePool,
    LifespanDriver,
    LifespanStateError,
    Receive,
    Scope,
    Send,
    build_starlette_app,
    call_http,
    http_only_app,
    probe_app,
    raw_lifespan_app,
)

if TYPE_CHECKING:
    from collections.abc import AsyncGenerator, AsyncIterator, Callable

COMPLETE_BOTH = ["lifespan.startup.complete", "lifespan.shutdown.complete"]


class GranianLifespanState(Protocol):
    failure_startup: bool
    interrupt: bool
    state: dict[str, object]
    unsupported: bool

    async def startup(self) -> None: ...

    async def shutdown(self) -> None: ...


granian_lifespan = cast("Callable[[ASGIApp], GranianLifespanState]", GranianLifespan)


def uvicorn_lifespan(app: ASGIApp, mode: str = "on") -> LifespanOn:
    config = UvicornConfig(app=cast("Any", app), lifespan=cast("Any", mode), log_config=None)
    return LifespanOn(config)


def hypercorn_lifespan(
    app: ASGIApp, *, startup_timeout: float = 5.0
) -> tuple[HypercornLifespan, asyncio.Task[None]]:
    config = HypercornConfig()
    config.startup_timeout = startup_timeout
    loop = asyncio.get_running_loop()
    wrapper = cast("Any", ASGIWrapper(cast("Any", app)))
    lifespan = HypercornLifespan(wrapper, config, loop, {})
    return lifespan, loop.create_task(lifespan.handle_lifespan())


@pytest.mark.unit
@pytest.mark.asyncio
async def test_raw_spec_app_gets_startup_then_shutdown_and_server_waits_for_each() -> None:
    events: list[str] = []
    driver = LifespanDriver(raw_lifespan_app(events))
    await driver.startup()
    assert events == ["startup"]
    assert driver.received == ["lifespan.startup"]
    assert driver.sent == ["lifespan.startup.complete"]
    served = await call_http(raw_lifespan_app(events), driver.request_scope())
    assert (served.status, served.body) == (200, b"open")
    await driver.shutdown()
    assert driver.received == ["lifespan.startup", "lifespan.shutdown"]
    assert driver.sent == COMPLETE_BOTH
    assert events == ["startup", "pool.close"]
    assert driver.should_exit is False


@pytest.mark.unit
@pytest.mark.asyncio
async def test_startup_does_not_return_before_the_app_sends_startup_complete() -> None:
    gate = asyncio.Event()

    async def slow(scope: Scope, receive: Receive, send: Send) -> None:
        await receive()
        await gate.wait()
        await send({"type": "lifespan.startup.complete"})
        await receive()
        await send({"type": "lifespan.shutdown.complete"})

    driver = LifespanDriver(slow)
    startup = asyncio.get_running_loop().create_task(driver.startup())
    await asyncio.sleep(0.01)
    assert startup.done() is False
    assert driver.sent == []
    gate.set()
    await startup
    assert driver.sent == ["lifespan.startup.complete"]
    await driver.shutdown()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_startup_failed_sets_should_exit_and_no_shutdown_message_is_delivered() -> None:
    events: list[str] = []
    driver = LifespanDriver(raw_lifespan_app(events, fail_startup=True))
    await driver.startup()
    assert driver.startup_failed is True
    assert driver.should_exit is True
    assert driver.failure_message == "db unreachable"
    assert driver.sent == ["lifespan.startup.failed"]
    await driver.shutdown()
    assert driver.received == ["lifespan.startup"]
    assert "lifespan.shutdown.complete" not in driver.sent


@pytest.mark.unit
@pytest.mark.asyncio
async def test_raw_shutdown_failed_is_reported_and_marks_the_server_for_exit() -> None:
    events: list[str] = []
    driver = LifespanDriver(raw_lifespan_app(events, fail_shutdown=True))
    await driver.startup()
    assert driver.should_exit is False
    await driver.shutdown()
    assert driver.shutdown_failed is True
    assert driver.should_exit is True
    assert driver.failure_message == "flush failed"
    assert driver.sent == ["lifespan.startup.complete", "lifespan.shutdown.failed"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_starlette_startup_exception_sends_failed_with_traceback_and_runs_cleanup() -> None:
    events: list[str] = []
    driver = LifespanDriver(build_starlette_app(events, fail_startup=True), mode="on")
    await driver.startup()
    assert driver.sent == ["lifespan.startup.failed"]
    assert driver.should_exit is True
    assert "Traceback (most recent call last)" in driver.failure_message
    assert "RuntimeError: db unreachable" in driver.failure_message
    assert isinstance(driver.error, RuntimeError)
    assert events == ["startup", "pool.close"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_starlette_shutdown_exception_sends_shutdown_failed_after_cleanup() -> None:
    events: list[str] = []
    driver = LifespanDriver(build_starlette_app(events, fail_shutdown=True), mode="on")
    await driver.startup()
    assert driver.sent == ["lifespan.startup.complete"]
    await driver.shutdown()
    assert driver.sent == ["lifespan.startup.complete", "lifespan.shutdown.failed"]
    assert "RuntimeError: flush failed" in driver.failure_message
    assert driver.should_exit is True
    assert events == ["startup", "pool.close"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_yielded_typed_dict_populates_request_state_through_lifespan_manager() -> None:
    events: list[str] = []
    app = build_starlette_app(events)
    async with LifespanManager(app) as manager:
        transport = httpx.ASGITransport(app=cast("Any", manager.app))
        async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
            response = await client.get("/pool")
        assert response.status_code == 200
        assert response.json() == {"closed": False, "conn": "conn-1"}
        assert events == ["startup"]
    assert events == ["startup", "pool.close"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_asgitransport_alone_runs_no_lifespan_and_request_state_is_empty() -> None:
    events: list[str] = []
    app = build_starlette_app(events)
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        with pytest.raises(KeyError, match="pool"):
            await client.get("/pool")
    assert events == []


@pytest.mark.unit
@pytest.mark.asyncio
async def test_server_driver_gives_each_request_a_shallow_copy_of_the_state() -> None:
    app = build_starlette_app([])
    driver = LifespanDriver(app, mode="on")
    await driver.startup()
    await call_http(app, driver.request_scope("/mark"))
    seen = await call_http(app, driver.request_scope("/seen"))
    assert json.loads(seen.body) == {"seen": False}
    assert driver.state is not None
    assert "seen" not in driver.state
    await driver.shutdown()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_asgi_lifespan_manager_hands_every_request_the_same_state_dict() -> None:
    app = build_starlette_app([])
    async with LifespanManager(app) as manager:
        transport = httpx.ASGITransport(app=cast("Any", manager.app))
        async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
            await client.get("/mark")
            seen = await client.get("/seen")
    assert seen.json() == {"seen": True}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_shallow_copy_still_shares_nested_objects_and_the_pool_identity() -> None:
    app = build_starlette_app([])
    driver = LifespanDriver(app, mode="on")
    await driver.startup()
    assert driver.state is not None
    scope = driver.request_scope()
    assert scope["state"] is not driver.state
    assert scope["state"]["pool"] is driver.state["pool"]
    assert isinstance(driver.state["pool"], FakePool)
    await call_http(app, driver.request_scope("/touch-settings"))
    later = await call_http(app, driver.request_scope("/settings"))
    assert json.loads(later.body) == {"mode": "test", "touched": "yes"}
    await driver.shutdown()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_starlette_yielding_state_fails_startup_on_a_server_without_state_support() -> None:
    events: list[str] = []
    driver = LifespanDriver(build_starlette_app(events), mode="on", state_supported=False)
    await driver.startup()
    assert driver.startup_failed is True
    assert 'The server does not support "state" in the lifespan scope.' in driver.failure_message
    assert events == ["startup", "pool.close"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_starlette_stateless_lifespan_starts_on_a_server_without_state_support() -> None:
    entered: list[str] = []

    @asynccontextmanager
    async def stateless(app: Starlette) -> AsyncGenerator[None]:
        entered.append("in")
        yield
        entered.append("out")

    driver = LifespanDriver(Starlette(lifespan=stateless), mode="on", state_supported=False)
    await driver.startup()
    assert driver.should_exit is False
    assert driver.sent == ["lifespan.startup.complete"]
    await driver.shutdown()
    assert entered == ["in", "out"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_exception_before_first_receive_means_unsupported_in_auto_and_fatal_in_on() -> None:
    auto = LifespanDriver(http_only_app(), mode="auto")
    await auto.startup()
    assert auto.unsupported is True
    assert auto.should_exit is False
    assert auto.sent == []
    on = LifespanDriver(http_only_app(), mode="on")
    await on.startup()
    assert on.unsupported is False
    assert on.should_exit is True


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize("premature", ["lifespan.startup.complete", "lifespan.shutdown.complete"])
async def test_invalid_state_transitions_raise_inside_the_apps_send(premature: str) -> None:
    async def misbehaving(scope: Scope, receive: Receive, send: Send) -> None:
        await receive()
        if premature == "lifespan.shutdown.complete":
            await send({"type": premature})
        await send({"type": "lifespan.startup.complete"})
        await send({"type": premature})

    driver = LifespanDriver(misbehaving, mode="on")
    await driver.startup()
    assert isinstance(driver.error, LifespanStateError)
    assert str(driver.error) == STATE_TRANSITION_ERROR
    assert driver.sent.count("lifespan.startup.complete") <= 1
    assert driver.should_exit is True


@pytest.mark.unit
@pytest.mark.asyncio
async def test_lifespan_receives_the_starlette_app_but_a_bare_router_gets_none() -> None:
    received: list[object] = []

    @asynccontextmanager
    async def lifespan(app: object) -> AsyncGenerator[None]:
        received.append(app)
        yield

    starlette_app = Starlette(lifespan=lifespan)
    driver = LifespanDriver(starlette_app, mode="on")
    await driver.startup()
    await driver.shutdown()
    router_driver = LifespanDriver(Router(lifespan=lifespan), mode="on")
    await router_driver.startup()
    await router_driver.shutdown()
    assert received == [starlette_app, None]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_mounted_sub_application_lifespan_does_not_run() -> None:
    sub_events: list[str] = []
    parent = Starlette(routes=[Mount("/sub", app=build_starlette_app(sub_events))])
    driver = LifespanDriver(parent, mode="on")
    await driver.startup()
    await driver.shutdown()
    assert driver.sent == COMPLETE_BOTH
    assert sub_events == []


@pytest.mark.unit
@pytest.mark.asyncio
async def test_async_generator_lifespan_warns_but_still_runs() -> None:
    entered: list[str] = []

    async def gen_lifespan(app: object) -> AsyncIterator[None]:
        entered.append("in")
        yield
        entered.append("out")

    with pytest.warns(StarletteDeprecationWarning, match="async generator function lifespans"):
        app = Starlette(lifespan=cast("Any", gen_lifespan))
    driver = LifespanDriver(app, mode="on")
    await driver.startup()
    await driver.shutdown()
    assert entered == ["in", "out"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_fastapi_include_router_merges_lifespans_and_the_outer_state_wins() -> None:
    events: list[str] = []

    @asynccontextmanager
    async def outer(app: FastAPI) -> AsyncGenerator[dict[str, str]]:
        events.append("outer.start")
        yield {"who": "outer", "outer_only": "1"}
        events.append("outer.stop")

    @asynccontextmanager
    async def inner(app: FastAPI) -> AsyncGenerator[dict[str, str]]:
        events.append("inner.start")
        yield {"who": "inner", "inner_only": "1"}
        events.append("inner.stop")

    app = FastAPI(lifespan=outer)
    app.include_router(APIRouter(lifespan=inner))
    driver = LifespanDriver(app, mode="on")
    await driver.startup()
    assert driver.state == {"who": "outer", "outer_only": "1", "inner_only": "1"}
    await driver.shutdown()
    assert events == ["outer.start", "inner.start", "inner.stop", "outer.stop"]


@pytest.mark.unit
def test_testclient_runs_lifespan_only_inside_the_with_block() -> None:
    events: list[str] = []
    app = build_starlette_app(events)
    bare = TestClient(app)
    with pytest.raises(KeyError, match="pool"):
        bare.get("/pool")
    assert events == []
    with TestClient(app) as client:
        response = client.get("/pool")
        assert response.json() == {"closed": False, "conn": "conn-1"}
        assert events == ["startup"]
    assert events == ["startup", "pool.close"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_lifespan_manager_reraises_the_startup_exception_after_cleanup() -> None:
    events: list[str] = []
    app = build_starlette_app(events, fail_startup=True)
    with pytest.raises(RuntimeError, match="db unreachable"):
        async with LifespanManager(app):
            pytest.fail("the body must not run when startup fails")
    assert events == ["startup", "pool.close"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_lifespan_manager_ignores_startup_failed_and_waits_for_its_timeout() -> None:
    app = raw_lifespan_app([], fail_startup=True)
    with pytest.raises(TimeoutError):
        async with LifespanManager(app, startup_timeout=0.2):
            pytest.fail("the body must not run when startup times out")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_lifespan_manager_reports_an_http_only_app_as_lifespan_not_supported() -> None:
    with pytest.raises(LifespanNotSupported):
        async with LifespanManager(http_only_app()):
            pytest.fail("the body must not run for an app without lifespan support")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_real_uvicorn_lifespan_matches_the_model_on_startup_failure_and_success() -> None:
    events: list[str] = []
    failing = uvicorn_lifespan(build_starlette_app(events, fail_startup=True))
    await failing.startup()
    assert failing.startup_failed is True
    assert failing.should_exit is True
    model = LifespanDriver(build_starlette_app([], fail_startup=True), mode="on")
    await model.startup()
    assert (model.startup_failed, model.should_exit) == (True, True)
    ok_events: list[str] = []
    ok = uvicorn_lifespan(build_starlette_app(ok_events))
    await ok.startup()
    assert isinstance(ok.state["pool"], FakePool)
    assert set(ok.state) == {"pool", "settings"}
    await ok.shutdown()
    assert ok.should_exit is False
    assert ok_events == ["startup", "pool.close"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_real_uvicorn_auto_tolerates_a_missing_lifespan_and_on_does_not() -> None:
    auto = uvicorn_lifespan(http_only_app(), "auto")
    await auto.startup()
    assert auto.error_occurred is True
    assert auto.should_exit is False
    on = uvicorn_lifespan(http_only_app(), "on")
    await on.startup()
    assert on.should_exit is True


@pytest.mark.unit
@pytest.mark.asyncio
async def test_real_uvicorn_rejects_a_double_startup_complete() -> None:
    async def twice(scope: Scope, receive: Receive, send: Send) -> None:
        await receive()
        await send({"type": "lifespan.startup.complete"})
        await send({"type": "lifespan.startup.complete"})

    lifespan = uvicorn_lifespan(twice)
    await lifespan.startup()
    assert lifespan.error_occurred is True
    assert lifespan.should_exit is True


@pytest.mark.unit
@pytest.mark.asyncio
async def test_real_uvicorn_startup_has_no_timeout() -> None:
    async def never(scope: Scope, receive: Receive, send: Send) -> None:
        await receive()
        await asyncio.sleep(3600)

    lifespan = uvicorn_lifespan(never)
    with pytest.raises(TimeoutError):
        await asyncio.wait_for(lifespan.startup(), timeout=0.1)
    assert lifespan.startup_event.is_set() is False


@pytest.mark.unit
@pytest.mark.asyncio
async def test_real_hypercorn_raises_lifespan_failure_error_and_state_is_filled() -> None:
    failing, failing_task = hypercorn_lifespan(build_starlette_app([], fail_startup=True))
    await failing.wait_for_startup()
    with pytest.raises(LifespanFailureError, match="db unreachable"):
        await failing_task
    events: list[str] = []
    ok, ok_task = hypercorn_lifespan(build_starlette_app(events))
    await ok.wait_for_startup()
    assert isinstance(ok.state["pool"], FakePool)
    await ok.wait_for_shutdown()
    await ok_task
    assert events == ["startup", "pool.close"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_real_hypercorn_times_out_on_a_silent_app_and_degrades_for_http_only() -> None:
    async def never(scope: Scope, receive: Receive, send: Send) -> None:
        await receive()
        await asyncio.sleep(3600)

    lifespan, task = hypercorn_lifespan(never, startup_timeout=0.05)
    with pytest.raises(LifespanTimeoutError):
        await lifespan.wait_for_startup()
    task.cancel()
    with contextlib.suppress(asyncio.CancelledError):
        await task
    degraded, degraded_task = hypercorn_lifespan(http_only_app())
    await degraded.wait_for_startup()
    await degraded_task
    assert degraded.supported is False


@pytest.mark.unit
@pytest.mark.asyncio
async def test_real_granian_interrupts_on_failure_and_clears_state_on_shutdown() -> None:
    failing = granian_lifespan(build_starlette_app([], fail_startup=True))
    await failing.startup()
    assert failing.failure_startup is True
    assert failing.interrupt is True
    ok_events: list[str] = []
    ok = granian_lifespan(build_starlette_app(ok_events))
    await ok.startup()
    assert set(ok.state) == {"pool", "settings"}
    await ok.shutdown()
    assert ok.state == {}
    assert ok.interrupt is False
    assert ok_events == ["startup", "pool.close"]
    degraded = granian_lifespan(http_only_app())
    await degraded.startup()
    assert degraded.unsupported is True
    assert degraded.interrupt is False


@pytest.mark.unit
@pytest.mark.asyncio
async def test_servers_advertise_different_lifespan_scopes_to_the_same_probe_app() -> None:
    uvicorn_seen: list[Scope] = []
    uvicorn_lf = uvicorn_lifespan(probe_app(uvicorn_seen))
    await uvicorn_lf.startup()
    await uvicorn_lf.shutdown()
    hypercorn_seen: list[Scope] = []
    hyper, hyper_task = hypercorn_lifespan(probe_app(hypercorn_seen))
    await hyper.wait_for_startup()
    await hyper.wait_for_shutdown()
    await hyper_task
    granian_seen: list[Scope] = []
    granian = granian_lifespan(probe_app(granian_seen))
    await granian.startup()
    await granian.shutdown()
    manager_seen: list[Scope] = []
    async with LifespanManager(probe_app(manager_seen)):
        pass
    assert uvicorn_seen[0]["asgi"] == {"version": "3.0", "spec_version": "2.0"}
    assert hypercorn_seen[0]["asgi"] == {"spec_version": "2.0", "version": "3.0"}
    assert granian_seen[0]["asgi"] == {"version": "3.0", "spec_version": "2.3"}
    assert "asgi" not in manager_seen[0]
    for seen in (uvicorn_seen, hypercorn_seen, granian_seen, manager_seen):
        assert seen[0]["type"] == "lifespan"
        assert isinstance(seen[0]["state"], dict)
    assert uvicorn_seen[0]["state"] is uvicorn_lf.state
