"""Verifies the ASGI 3.0 event dictionaries and FastAPI 0.162.0 / Starlette 1.10.0 behavior."""

import asyncio
import json
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from typing import Annotated, Any

import pytest
import uvicorn
from fastapi import APIRouter, FastAPI, Query
from fastapi.exceptions import DependencyScopeError
from starlette.requests import ClientDisconnect

from api_labs.f27_reference import event_schemas as es
from api_labs.f27_reference.asgi_drivers import (
    ClientGone,
    Message,
    Receive,
    Scope,
    Send,
    run_http,
    run_lifespan,
    run_websocket,
)
from api_labs.f27_reference.fastapi_reference import (
    CallCounter,
    ParamRow,
    Trace,
    build_cache_app,
    build_echo_app,
    build_param_app,
    build_scope_app,
    build_scope_cache_app,
    dependency_table,
    injected_names,
    param_table,
)
from api_labs.f27_reference.starlette_reference import build_app, build_lifespan_app

CANONICAL: dict[str, Message] = {
    "lifespan.startup": {"type": "lifespan.startup"},
    "lifespan.startup.complete": {"type": "lifespan.startup.complete"},
    "lifespan.startup.failed": {"type": "lifespan.startup.failed", "message": "x"},
    "lifespan.shutdown": {"type": "lifespan.shutdown"},
    "lifespan.shutdown.complete": {"type": "lifespan.shutdown.complete"},
    "lifespan.shutdown.failed": {"type": "lifespan.shutdown.failed", "message": "x"},
    "http.request": {"type": "http.request", "body": b"", "more_body": False},
    "http.response.start": {
        "type": "http.response.start",
        "status": 200,
        "headers": [(b"content-type", b"text/plain")],
        "trailers": False,
    },
    "http.response.body": {"type": "http.response.body", "body": b"x", "more_body": False},
    "http.disconnect": {"type": "http.disconnect"},
    "websocket.connect": {"type": "websocket.connect"},
    "websocket.accept": {"type": "websocket.accept", "subprotocol": None, "headers": []},
    "websocket.receive": {"type": "websocket.receive", "text": "t"},
    "websocket.send": {"type": "websocket.send", "bytes": b"b"},
    "websocket.disconnect": {"type": "websocket.disconnect", "code": 1005},
    "websocket.close": {"type": "websocket.close", "code": 1000, "reason": ""},
    "websocket.http.response.start": {"type": "websocket.http.response.start", "status": 403},
    "websocket.http.response.body": {"type": "websocket.http.response.body", "body": b"no"},
    "http.response.push": {"type": "http.response.push", "path": "/a.css", "headers": []},
    "http.response.zerocopysend": {"type": "http.response.zerocopysend", "file": object()},
    "http.response.pathsend": {"type": "http.response.pathsend", "path": "/tmp/f"},  # noqa: S108
    "http.response.early_hint": {"type": "http.response.early_hint", "links": [b"</a>"]},
    "http.response.trailers": {
        "type": "http.response.trailers",
        "headers": [(b"x-digest", b"1")],
        "more_trailers": False,
    },
    "http.response.debug": {"type": "http.response.debug", "info": {"k": 1}},
}


def _problems_for_capture(messages: list[Message], direction: es.Direction) -> list[str]:
    return [p for m in messages for p in es.validate_event(m, direction)]


# ---- event dictionary table and validator ----------------------------------------------------


@pytest.mark.unit
def test_table_covers_exactly_the_canonical_event_types() -> None:
    assert set(es.BY_TYPE) == set(CANONICAL)
    assert len(es.EVENTS) == len(es.BY_TYPE) == 24


@pytest.mark.unit
@pytest.mark.parametrize("event_type", sorted(CANONICAL))
def test_canonical_events_validate_in_their_own_direction(event_type: str) -> None:
    direction = es.BY_TYPE[event_type].direction
    assert es.validate_event(CANONICAL[event_type], direction) == []


@pytest.mark.unit
@pytest.mark.parametrize(
    ("message", "direction", "needle"),
    [
        ({"type": "http.response.start"}, "send", "missing required key 'status'"),
        ({"type": "http.response.start", "status": 200, "headers": [("a", b"b")]}, "send", "bytes"),
        (
            {"type": "http.response.start", "status": 200, "headers": [(b"Content-Type", b"x")]},
            "send",
            "lowercase",
        ),
        ({"type": "http.response.start", "status": 200, "headers": [(b"a",)]}, "send", "pair"),
        ({"type": "websocket.send", "text": "a", "bytes": b"b"}, "send", "exactly one"),
        ({"type": "websocket.send"}, "send", "exactly one"),
        ({"type": "websocket.disconnect"}, "receive", "missing required key 'code'"),
        ({"type": "http.disconnect"}, "send", "is a receive event"),
        ({"type": "http.nonsense"}, "send", "unknown event type"),
        ({"type": "http.response.body", "body": "text"}, "send", "'body' has type str"),
        ({"status": 200}, "send", "'type'"),
    ],
)
def test_validator_reports_each_spec_violation(
    message: Message, direction: es.Direction, needle: str
) -> None:
    problems = es.validate_event(message, direction)
    assert any(needle in p for p in problems), problems


@pytest.mark.unit
def test_unknown_extra_keys_never_fail_validation() -> None:
    message = {**CANONICAL["http.response.body"], "x_future_key": [1, 2]}
    assert es.validate_event(message, "send") == []


@pytest.mark.unit
def test_documented_defaults() -> None:
    assert es.defaults_for("http.request") == {"body": b"", "more_body": False}
    assert es.defaults_for("http.response.body") == {"body": b"", "more_body": False}
    assert es.defaults_for("websocket.close")["code"] == 1000
    assert es.defaults_for("websocket.accept")["subprotocol"] is None
    assert es.defaults_for("lifespan.startup.failed") == {"message": ""}


@pytest.mark.unit
def test_wire_serializable_follows_asgi_events_section() -> None:
    assert es.is_wire_serializable({"a": [1, b"x", None, 1.5, True, ("t",)]})
    assert not es.is_wire_serializable(2**63)
    assert es.is_wire_serializable(2**63 - 1)
    assert not es.is_wire_serializable(float("nan"))
    assert not es.is_wire_serializable(float("inf"))
    assert not es.is_wire_serializable({1: "int key"})
    assert not es.is_wire_serializable({"s": {1, 2}})


# ---- Starlette HTTP events ---------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_starlette_http_events_conform_to_the_spec() -> None:
    app = build_app()
    sent: list[Message] = []
    received: list[Message] = []
    for kwargs in (
        {"path": "/"},
        {"path": "/stream"},
        {"path": "/body", "method": "POST", "body_chunks": [b"ab", b"cd"]},
        {"path": "/nope"},
        {"path": "/", "method": "DELETE"},
    ):
        exchange = await run_http(app, **kwargs)  # type: ignore[arg-type]
        assert exchange.error is None
        sent += exchange.sent
        received += exchange.received
    assert _problems_for_capture(sent, "send") == []
    assert _problems_for_capture(received, "receive") == []
    assert {m["type"] for m in sent} == {"http.response.start", "http.response.body"}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_streaming_response_framing_is_start_chunks_then_empty_final_body() -> None:
    exchange = await run_http(build_app(), path="/stream", spec_version="2.4")
    bodies = [m for m in exchange.sent if m["type"] == "http.response.body"]
    assert exchange.sent_types[0] == "http.response.start"
    assert [(m["body"], m["more_body"]) for m in bodies] == [
        (b"a", True),
        (b"b", True),
        (b"", False),
    ]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_plain_response_is_one_start_and_one_final_body() -> None:
    exchange = await run_http(build_app(), path="/")
    assert exchange.sent_types == ["http.response.start", "http.response.body"]
    assert exchange.sent[1] == {"type": "http.response.body", "body": b"hi"}
    assert exchange.header("content-length") == b"2"
    assert exchange.header("content-type") == b"text/plain; charset=utf-8"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_request_body_chunks_are_concatenated_until_more_body_is_false() -> None:
    exchange = await run_http(
        build_app(), path="/body", method="POST", body_chunks=[b"ab", b"cd", b"ef"]
    )
    assert json.loads(exchange.body) == {"length": 6, "body": "abcdef"}
    assert [m["more_body"] for m in exchange.received] == [True, True, False]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_spec_version_below_2_4_starts_a_disconnect_listener() -> None:
    old = await run_http(build_app(), path="/stream", spec_version="2.3")
    new = await run_http(build_app(), path="/stream", spec_version="2.4")
    assert [m["type"] for m in old.received] == ["http.request", "http.disconnect"]
    assert new.received == []
    assert old.body == new.body == b"ab"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_spec_2_4_send_oserror_becomes_client_disconnect() -> None:
    new = await run_http(build_app(), path="/endless", spec_version="2.4", disconnect_after_sent=2)
    old = await run_http(build_app(), path="/endless", spec_version="2.3", disconnect_after_sent=2)
    assert isinstance(new.error, ClientDisconnect)
    assert isinstance(old.error, ClientGone)
    assert not isinstance(old.error, ClientDisconnect)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_pathsend_is_used_only_when_the_server_advertises_it() -> None:
    plain = await run_http(build_app(), path="/file", spec_version="2.4")
    fast = await run_http(
        build_app(),
        path="/file",
        spec_version="2.4",
        extensions={"http.response.pathsend": {}},
    )
    assert "http.response.pathsend" not in plain.sent_types
    assert plain.body.startswith(b'"""Starlette 1.10.0 apps')
    assert fast.sent_types == ["http.response.start", "http.response.pathsend"]
    assert es.validate_event(fast.sent[1], "send") == []
    assert fast.sent[1]["path"].endswith("starlette_reference.py")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_early_hints_are_sent_only_when_the_server_advertises_them() -> None:
    plain = await run_http(build_app(), path="/hints")
    hinted = await run_http(build_app(), path="/hints", extensions={"http.response.early_hint": {}})
    assert plain.sent_types == ["http.response.start", "http.response.body"]
    assert hinted.sent_types == [
        "http.response.early_hint",
        "http.response.start",
        "http.response.body",
    ]
    assert hinted.sent[0]["links"] == [b"</a.css>; rel=preload"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_handled_exception_after_response_start_is_a_runtime_error() -> None:
    exchange = await run_http(build_app(), path="/midstream", spec_version="2.4")
    assert exchange.sent_types[0] == "http.response.start"
    assert exchange.status == 200
    assert isinstance(exchange.error, RuntimeError)
    assert "response already started" in str(exchange.error)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_max_body_size_rejects_by_content_length_and_by_running_total() -> None:
    app = build_app(max_body_size=5)
    declared = await run_http(
        app,
        path="/body",
        method="POST",
        headers={"content-length": "10"},
        body_chunks=[b"0123456789"],
    )
    running = await run_http(app, path="/body", method="POST", body_chunks=[b"123", b"456"])
    exact = await run_http(app, path="/body", method="POST", body_chunks=[b"123", b"45"])
    assert (declared.status, declared.body) == (413, b"Content Too Large")
    assert declared.received == []
    assert (running.status, running.body) == (413, b"Content Too Large")
    assert len(running.received) == 2
    assert exact.status == 200
    assert json.loads(exact.body)["length"] == 5


# ---- lifespan ----------------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_lifespan_event_order_and_state_reaches_requests() -> None:
    log: list[str] = []
    app = build_lifespan_app(log)
    lifespan = await run_lifespan(app)
    assert [m["type"] for m in lifespan.received] == ["lifespan.startup", "lifespan.shutdown"]
    assert lifespan.sent_types == ["lifespan.startup.complete", "lifespan.shutdown.complete"]
    assert log == ["startup", "shutdown"]
    assert lifespan.scope["state"] == {"db": "pool-1"}
    request = await run_http(app, path="/state", state=lifespan.scope["state"])
    assert json.loads(request.body) == {"db": "pool-1"}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_startup_failure_sends_failed_with_the_traceback_and_reraises() -> None:
    log: list[str] = []
    lifespan = await run_lifespan(build_lifespan_app(log, fail_at="startup"))
    assert lifespan.sent_types == ["lifespan.startup.failed"]
    assert "ValueError: startup exploded" in lifespan.sent[0]["message"]
    assert isinstance(lifespan.startup_error, ValueError)
    assert [m["type"] for m in lifespan.received] == ["lifespan.startup"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_shutdown_failure_sends_shutdown_failed_after_startup_complete() -> None:
    log: list[str] = []
    lifespan = await run_lifespan(build_lifespan_app(log, fail_at="shutdown"))
    assert lifespan.sent_types == ["lifespan.startup.complete", "lifespan.shutdown.failed"]
    assert "shutdown exploded" in lifespan.sent[1]["message"]
    assert isinstance(lifespan.shutdown_error, ValueError)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_yielding_state_needs_a_server_that_provides_scope_state() -> None:
    lifespan = await run_lifespan(build_lifespan_app([]), with_state=False)
    assert lifespan.sent_types == ["lifespan.startup.failed"]
    assert 'does not support "state"' in lifespan.sent[0]["message"]
    assert isinstance(lifespan.startup_error, RuntimeError)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_fastapi_include_router_nests_lifespans_and_app_state_wins() -> None:
    log: list[str] = []

    @asynccontextmanager
    async def outer(app: FastAPI) -> AsyncIterator[dict[str, Any]]:
        log.append("outer:start")
        yield {"k": "outer", "o": 1}
        log.append("outer:stop")

    @asynccontextmanager
    async def inner(app: FastAPI) -> AsyncIterator[dict[str, Any]]:
        log.append("inner:start")
        yield {"k": "inner", "i": 1}
        log.append("inner:stop")

    app = FastAPI(lifespan=outer)
    app.include_router(APIRouter(lifespan=inner))
    lifespan = await run_lifespan(app)
    assert log == ["outer:start", "inner:start", "inner:stop", "outer:stop"]
    assert lifespan.scope["state"] == {"k": "outer", "i": 1, "o": 1}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_fastapi_on_startup_handlers_still_run_through_the_default_lifespan() -> None:
    log: list[str] = []
    app = FastAPI(on_startup=[lambda: log.append("up")], on_shutdown=[lambda: log.append("down")])
    lifespan = await run_lifespan(app)
    assert log == ["up", "down"]
    assert lifespan.sent_types == ["lifespan.startup.complete", "lifespan.shutdown.complete"]


# ---- WebSocket ---------------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_websocket_events_follow_connect_accept_send_close() -> None:
    exchange = await run_websocket(
        build_app(),
        path="/ws",
        subprotocols=["v1"],
        client_messages=[{"type": "websocket.receive", "text": "hello"}],
    )
    assert exchange.error is None
    assert exchange.sent == [
        {"type": "websocket.accept", "subprotocol": "v1", "headers": []},
        {"type": "websocket.send", "text": "HELLO"},
        {"type": "websocket.close", "code": 1001, "reason": "bye"},
    ]
    assert _problems_for_capture(exchange.sent, "send") == []
    assert _problems_for_capture(exchange.received, "receive") == []
    assert exchange.received[0] == {"type": "websocket.connect"}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_websocket_send_before_accept_is_rejected_by_the_state_machine() -> None:
    exchange = await run_websocket(build_app(), path="/ws-early")
    assert exchange.sent == []
    assert isinstance(exchange.error, RuntimeError)
    assert "websocket.accept" in str(exchange.error)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_denial_response_needs_the_websocket_http_response_extension() -> None:
    plain = await run_websocket(build_app(), path="/ws-deny")
    ext = await run_websocket(
        build_app(), path="/ws-deny", extensions={"websocket.http.response": {}}
    )
    assert plain.sent == []
    assert isinstance(plain.error, RuntimeError)
    assert ext.sent_types == ["websocket.http.response.start", "websocket.http.response.body"]
    assert ext.sent[0]["status"] == 403
    assert _problems_for_capture(ext.sent, "send") == []


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unmatched_websocket_path_is_a_close_before_accept() -> None:
    exchange = await run_websocket(build_app(), path="/missing")
    assert exchange.sent == [{"type": "websocket.close", "code": 1000, "reason": ""}]


# ---- FastAPI parameter annotations -------------------------------------------------------------

P = ParamRow


@pytest.mark.unit
def test_param_table_is_the_frameworks_own_classification() -> None:
    table = param_table(build_param_app(), "/items/{item_id}")
    assert table == [
        P("path", "item_id", "item_id", "Path", True),
        P("query", "q", "q", "Query", True),
        P("query", "flag", "flag", "Query", False),
        P("query", "tags", "tags", "Query", False),
        P("query", "filters", "filters", "Query", True),
        P("header", "user_agent", "user-agent", "Header", False),
        P("header", "x_trace_id", "x_trace_id", "Header", False),
        P("cookie", "sid", "sid", "Cookie", False),
        P("body", "item", "item", "Body", False),
        P("body", "note", "note", "Body", False),
    ]


@pytest.mark.unit
def test_injected_parameters_and_dependencies_are_not_fields() -> None:
    app = build_param_app()
    assert injected_names(app, "/items/{item_id}") == {
        "request": "request",
        "response": "response",
        "background_tasks": "background",
    }
    (row,) = dependency_table(app, "/items/{item_id}")
    assert (row.param, row.call, row.use_cache, row.scope) == ("sub", "_sub_dependency", True, None)


@pytest.mark.unit
def test_upload_file_and_form_are_body_parameters() -> None:
    table = param_table(build_param_app(), "/upload")
    assert [(r.name, r.marker, r.kind) for r in table] == [
        ("one", "File", "body"),
        ("many", "File", "body"),
        ("title", "Form", "body"),
    ]


@pytest.mark.unit
def test_a_default_inside_annotated_is_rejected_at_decoration_time() -> None:
    app = FastAPI()
    with pytest.raises(AssertionError, match="cannot be set in `Annotated`"):

        @app.get("/x")
        async def route(q: Annotated[int, Query(default=1)]) -> int:
            return q


@pytest.mark.unit
@pytest.mark.asyncio
async def test_each_parameter_is_read_from_its_declared_source() -> None:
    exchange = await run_http(
        build_echo_app(),
        path="/echo/7",
        query=b"q=z&tags=a&tags=b",
        headers={"user-agent": "ua", "x_trace_id": "T", "x-trace-id": "H", "cookie": "sid=abc"},
    )
    assert json.loads(exchange.body) == {
        "item_id": 7,
        "q": "z",
        "tags": ["a", "b"],
        "user_agent": "ua",
        "x_trace_id": "T",
        "sid": "abc",
    }


@pytest.mark.unit
@pytest.mark.asyncio
async def test_hyphenated_header_does_not_bind_when_underscores_are_kept() -> None:
    exchange = await run_http(
        build_echo_app(), path="/echo/7", query=b"q=z", headers={"x-trace-id": "H"}
    )
    assert json.loads(exchange.body)["x_trace_id"] is None


@pytest.mark.unit
@pytest.mark.asyncio
async def test_validation_failure_is_422_with_the_source_in_loc() -> None:
    exchange = await run_http(build_echo_app(), path="/echo/notint", query=b"")
    assert exchange.status == 422
    locs = [tuple(e["loc"]) for e in json.loads(exchange.body)["detail"]]
    assert ("path", "item_id") in locs
    assert ("query", "q") in locs


# ---- FastAPI dependency scopes and cache -------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_function_scope_exits_before_the_response_and_request_scope_after() -> None:
    trace = Trace()
    exchange = await run_http(trace.wrap(build_scope_app(trace)), path="/ok")
    assert exchange.status == 200
    assert trace.events == [
        "function:enter",
        "request:enter",
        "endpoint",
        "function:exit",
        "send:start",
        "send:body",
        "request:exit",
    ]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_request_scope_cleanup_runs_before_an_error_response_is_sent() -> None:
    trace = Trace()
    exchange = await run_http(trace.wrap(build_scope_app(trace)), path="/boom")
    assert exchange.status == 404
    assert trace.events == ["request:enter", "endpoint", "request:exit", "send:start", "send:body"]


@pytest.mark.unit
def test_request_scoped_dependency_cannot_depend_on_a_function_scoped_one() -> None:
    from fastapi import Depends

    async def inner() -> AsyncIterator[int]:
        yield 1

    async def outer(x: Annotated[int, Depends(inner, scope="function")]) -> AsyncIterator[int]:
        yield x

    app = FastAPI()
    with pytest.raises(DependencyScopeError, match="cannot depend on dependencies"):

        @app.get("/c")
        async def route(v: Annotated[int, Depends(outer)]) -> int:
            return v


@pytest.mark.unit
@pytest.mark.asyncio
async def test_use_cache_dedupes_per_request_and_false_calls_every_time() -> None:
    counter = CallCounter()
    app = build_cache_app(counter)
    cached = await run_http(app, path="/cached")
    uncached = await run_http(app, path="/uncached")
    assert json.loads(cached.body) == {"a": 1, "b": 1}
    assert json.loads(uncached.body) == {"a": 2, "b": 3}
    assert counter.calls == 3


@pytest.mark.unit
@pytest.mark.asyncio
async def test_cache_key_includes_the_computed_scope() -> None:
    calls = 0

    async def counted() -> AsyncIterator[int]:
        nonlocal calls
        calls += 1
        yield calls

    exchange = await run_http(build_scope_cache_app(counted), path="/mixed")
    assert json.loads(exchange.body) == {"a": 1, "b": 2, "c": 1}
    assert calls == 2


# ---- real server (loopback socket) --------------------------------------------------------------


async def _probe_server(http: str) -> tuple[dict[str, Any], dict[str, Any], dict[str, Any]]:
    seen: dict[str, Any] = {}

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] == "lifespan":
            await receive()
            scope["state"]["pool"] = "P"
            seen["lifespan"] = {"asgi": dict(scope["asgi"]), "has_state": "state" in scope}
            await send({"type": "lifespan.startup.complete"})
            seen["second"] = (await receive())["type"]
            await send({"type": "lifespan.shutdown.complete"})
            return
        view = {
            "asgi": dict(scope["asgi"]),
            "extensions": sorted(scope.get("extensions", {})),
            "state_before": dict(scope["state"]),
            "raw_path": scope["raw_path"].decode(),
            "path": scope["path"],
        }
        scope["state"]["mutated"] = True
        body = json.dumps(view).encode()
        headers = [(b"content-length", str(len(body)).encode())]
        await send({"type": "http.response.start", "status": 200, "headers": headers})
        await send({"type": "http.response.body", "body": body})

    config = uvicorn.Config(
        app,
        host="127.0.0.1",
        port=0,
        lifespan="on",
        http=http,  # type: ignore[arg-type]
        loop="asyncio",
        ws="none",
        log_level="warning",
    )
    server = uvicorn.Server(config)
    task = asyncio.create_task(server.serve())
    while not server.started:  # noqa: ASYNC110 - uvicorn.Server has no awaitable readiness
        await asyncio.sleep(0.01)
    port = server.servers[0].sockets[0].getsockname()[1]
    replies: list[dict[str, Any]] = []
    for _ in range(2):
        reader, writer = await asyncio.open_connection("127.0.0.1", port)
        writer.write(b"GET /a%20b?x=1 HTTP/1.1\r\nHost: t\r\nConnection: close\r\n\r\n")
        await writer.drain()
        raw = await reader.read()
        writer.close()
        replies.append(json.loads(raw.partition(b"\r\n\r\n")[2]))
    server.should_exit = True
    await task
    return replies[0], replies[1], seen


@pytest.mark.socket
@pytest.mark.asyncio
@pytest.mark.parametrize("http", ["h11", "httptools"])
async def test_uvicorn_scope_values_and_per_request_state_copy(http: str) -> None:
    first, second, seen = await _probe_server(http)
    assert first["asgi"] == {"version": "3.0", "spec_version": "2.3"}
    assert first["extensions"] == []
    assert (first["path"], first["raw_path"]) == ("/a b", "/a%20b")
    assert seen["lifespan"] == {
        "asgi": {"version": "3.0", "spec_version": "2.0"},
        "has_state": True,
    }
    assert seen["second"] == "lifespan.shutdown"
    assert first["state_before"] == {"pool": "P"}
    assert second["state_before"] == {"pool": "P"}
