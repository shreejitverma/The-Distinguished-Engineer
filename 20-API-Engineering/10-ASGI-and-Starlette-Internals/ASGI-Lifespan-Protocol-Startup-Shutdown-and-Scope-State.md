---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/django/asgiref/main/specs/lifespan.rst"
  - "https://raw.githubusercontent.com/django/asgiref/3.13.0/specs/lifespan.rst"
  - "https://raw.githubusercontent.com/Kludex/starlette/1.10.0/docs/lifespan.md"
  - "https://raw.githubusercontent.com/Kludex/starlette/1.10.0/docs/release-notes.md"
  - "https://github.com/django/asgiref/pull/354"
  - "https://github.com/encode/uvicorn/pull/1818"
  - "https://github.com/encode/starlette/pull/2060"
  - "https://github.com/encode/uvicorn/pull/972"
  - "https://github.com/encode/uvicorn/discussions/2440"
  - "https://raw.githubusercontent.com/django/asgiref/main/specs/www.rst"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://docs.python.org/3/reference/simple_stmts.html#the-assert-statement"
---

# The ASGI Lifespan Protocol (v2.0): lifespan.startup, lifespan.shutdown, Startup Failure Aborts, and Typed scope['state'] Sharing

> [!summary] Claim
> The server runs one extra `lifespan` scope per event loop, sends `lifespan.startup` before it accepts traffic and `lifespan.shutdown` after it stops, treats `lifespan.startup.failed` as "abort the process", treats a bare exception as "this app has no lifespan, carry on", and hands every later request a shallow copy of the one `scope["state"]` dict the app filled in; Starlette 1.10.0 turns an `async with` block that yields a mapping into exactly that protocol.

Part of [ASGI and Starlette Internals](README.md) in [API Engineering](../README.md).

## TL;DR

The server calls the app once with `scope["type"] == "lifespan"`, the app loops on `receive()` for `lifespan.startup` and `lifespan.shutdown`, and answers `lifespan.startup.complete`, `lifespan.startup.failed`, `lifespan.shutdown.complete`, or `lifespan.shutdown.failed`; the spec is version 2.0 and has been that since 2019.
The server must not serve before `lifespan.startup.complete`, must not terminate before `lifespan.shutdown.complete`, and must give each request scope a shallow copy of the optional `scope["state"]` dict, so a pool built in startup is reachable as `request.state["pool"]` without a global.
The trap is that an exception escaping the app is not a failure: the spec says the server continues with no lifespan events, so only an explicit `lifespan.startup.failed` (which Starlette sends before it re-raises) aborts boot, and `asgi-lifespan` 2.1.0 ignores `lifespan.startup.failed` altogether and, unless the app also raises, waits for its timeout.
Servers disagree on the details that matter at 3 a.m.: uvicorn 0.54.0 `LifespanOn` has no startup timeout, Hypercorn 0.18.0 waits `startup_timeout` (60 s default) and raises, Granian 2.8.7 empties the state dict before it sends shutdown, and each advertises a different `spec_version` for the same scope.
Do not use lifespan for per-request resources, for long migrations that block health probes, or for anything that must run once per cluster rather than once per worker process.

## Mental model

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Starting: server sends lifespan.startup
    Starting --> Running: app sends startup.complete
    Starting --> Aborted: app sends startup.failed<br/>server logs and exits
    Starting --> Unsupported: app raises before replying<br/>server continues, no lifespan events
    Running --> Stopping: server sends lifespan.shutdown
    Stopping --> Stopped: app sends shutdown.complete
    Stopping --> StopFailed: app sends shutdown.failed<br/>server logs and terminates
    Running --> Running: every request gets state.copy()
```

The server owns the transitions on the left of every arrow label, and the app owns the replies.
Nothing is served in `Idle` or `Starting`: that is the whole point of the protocol, because it lets an app build a connection pool inside the running event loop before the first connection is accepted.
In the spec's terms `Aborted` is reachable only through an explicit `lifespan.startup.failed`, while an exception that escapes the callable lands in `Unsupported`, which is a valid, serving state; uvicorn's `--lifespan on` is the one pinned server setting that also aborts on an escaped exception.
The self-loop on `Running` is the state-copy rule: the dict is the app's namespace, and the server only copies it, once per request scope.

## How it works

### The scope and the two version numbers

The lifespan scope exists for the duration of the event loop, which means once per event loop that will process requests: one per process in a multi-process server, one per thread in a multi-threaded one (ASGI lifespan spec 2.0, "Lifespan Protocol" introduction).
The spec's stated reason is that lifespans and requests run in the same loop, so objects such as database pools are never moved or shared across loops.
The scope carries `type` (`"lifespan"`), `asgi["version"]`, `asgi["spec_version"]` (optional, default `"1.0"`), and `state` (optional; if it is missing the server does not support the feature).
The lifespan document fetched for this note is `Version: 2.0 (2019-03-20)` and its own history says 2.0 was dated 2019-03-04 and added `startup.failed` and `shutdown.failed` and clarified exception handling; 1.0 (2018-09-06) introduced the protocol.
The two dates disagree inside the same file, and the history has no entry for `state`, which landed later through [asgiref PR 354](https://github.com/django/asgiref/pull/354) (merged 2023-03-03, titled "Add extensions["lifespan.state"]") alongside [uvicorn PR 1818](https://github.com/encode/uvicorn/pull/1818) (titled "Introduce lifespan state", merged 2023-03-05) and [Starlette PR 2060](https://github.com/encode/starlette/pull/2060) (titled "Support lifespan state", opened 2023-03-04 and merged 2023-03-05, UTC; shipped in 0.26.0).
The tag `3.13.0` of `specs/lifespan.rst` is byte-identical to `main` (as of 2026-11).
There is no lifespan spec version above 2.0, yet Granian 2.8.7 sends `"spec_version": "2.3"` and uvicorn 0.54.0 and Hypercorn 0.18.0 send `"2.0"`; the lab observed all three (see Portability).
`"2.3"` is a version of the separate HTTP and WebSocket spec (`specs/www.rst`: "`2.3`: Added the `reason` key to the WebSocket close event"), so Granian appears to reuse its HTTP `spec_version` in the lifespan scope.
Do not branch on `spec_version` in a lifespan handler.

### The messages

`lifespan.startup` (server to app) means the server is ready to receive connections but has not started to.
`lifespan.startup.complete` (app to server) is a gate: "a server must wait for this message before it starts processing connections".
`lifespan.startup.failed` carries an optional `message` (default `""`), and "if a server sees this it should log/print the message provided and then exit".
`lifespan.shutdown` means the server has stopped accepting connections and closed all active connections.
`lifespan.shutdown.complete` is a gate in the other direction: "a server must wait for this message before terminating".
`lifespan.shutdown.failed` mirrors `startup.failed`: log the message, then terminate.

The reference app in the spec is a `while True` loop over `receive()` that answers each message and returns after `shutdown.complete`.
Nothing in the protocol lets the app refuse the shutdown or request a restart, and neither complete message carries data.

### The exception rule, and why it exists

The spec text: if an exception is raised when calling the application callable with a `lifespan.startup` message or a scope of type `lifespan`, the server must continue but not send any lifespan events.
The spec's stated motivation is "compatibility with applications that do not support the lifespan protocol"; the typical case is an app written as `assert scope["type"] == "http"` (the example `asgi-lifespan` names in its `LifespanNotSupported` message), which crashes on the first, unfamiliar scope and must still serve.
The spec's escape hatch is the sentence "if you want to log an error that occurs during lifespan startup and prevent the server from starting, then send back `lifespan.startup.failed` instead".
This makes the failure of a hand-written ASGI app ambiguous by design.
A pool constructor that raises `ConnectionRefusedError` inside the callable looks, to the server, identical to a legacy app rejecting an unknown scope type, unless the app catches it and sends `startup.failed` first.
Starlette does exactly that catch-send-reraise (next section), which is why a Starlette app fails closed and a naive raw app can fail open.

### Lifespan state

The server must ensure a shallow copy of the namespace is passed into each subsequent request/response call.
The spec says the namespace is "controlled completely by the ASGI application, the server will not interact with it other than to copy it", and asks applications to name keys so that frameworks and middleware do not collide.
The stated payoff is "without using context variables, global mutable state or having to worry about references to stale/closed connections".

Where the copy happens in the pinned servers (read from the installed trees, `labs/.venv`, as of 2026-11):

- uvicorn 0.54.0 builds `"state": self.app_state.copy()` in the HTTP scope of `httptools_impl.py`, `h11_impl.py`, `zttp_impl.py`, and `zttp_h2_impl.py`, and in the WebSocket scopes of `websockets_impl.py`, `wsproto_impl.py`, and `websockets_sansio_impl.py`; `app_state` is the `LifespanOn.state` dict (`uvicorn/lifespan/on.py`, `LifespanOn.__init__`, and `uvicorn/server.py`, `Server.startup`, passes `app_state=self.lifespan.state`).
- Hypercorn 0.18.0 copies per stream: `HTTPStream.handle` in `hypercorn/protocol/http_stream.py` puts `event.state.copy()` in the scope (`WSStream.handle` in `hypercorn/protocol/ws_stream.py` does the same for WebSockets), and the Trio path wraps `lifespan_state.copy()` per connection in `hypercorn/trio/run.py`.
- Granian 2.8.7 copies per request in `_callback_wrapper` in `granian/asgi.py`: `scope.update(root_path=root_url_path, state=state.copy())`.
- Starlette 1.10.0 `TestClient` copies `self.app_state.copy()` in its request scopes (`starlette/testclient.py`, lines 274 and 293 of the installed file) and passes `self.app_state` itself in the lifespan scope.

`dict.copy()` is O(number of keys) per request and copies references, which has two consequences the lab proves.
A request that assigns a new top-level key (`request.state["seen"] = True`) writes only into its own copy.
A request that mutates an object reachable from a top-level key (`request.state["settings"]["touched"] = "yes"`) mutates the shared object, and every later request sees it.

### Starlette 1.10.0: from context manager to messages

`Router.lifespan` in `starlette/routing.py` is the whole bridge, and it is short enough to quote the shape:

```python
started = False
app: Any = scope.get("app")
await receive()
try:
    async with self.lifespan_context(app) as maybe_state:
        if maybe_state is not None:
            if "state" not in scope:
                raise RuntimeError('The server does not support "state" in the lifespan scope.')
            scope["state"].update(maybe_state)
        await send({"type": "lifespan.startup.complete"})
        started = True
        await receive()
except BaseException:
    exc_text = traceback.format_exc()
    if started:
        await send({"type": "lifespan.shutdown.failed", "message": exc_text})
    else:
        await send({"type": "lifespan.startup.failed", "message": exc_text})
    raise
else:
    await send({"type": "lifespan.shutdown.complete"})
```

Simplified excerpt of `starlette 1.10.0 starlette/routing.py, Router.lifespan` (docstring omitted).
What follows from reading it:

- There are exactly two `await receive()` calls, and neither checks the message `type`.
  The first swallows whatever arrives as the startup message, the second whatever ends the `async with` body.
- The context manager is entered after the first `receive()`, so `__aenter__` is the startup code and `__aexit__` is the shutdown code.
  The `yield` is the boundary: everything before it runs between `lifespan.startup` and `lifespan.startup.complete`, everything after it between `lifespan.shutdown` and `lifespan.shutdown.complete`.
- The yielded value is merged with `scope["state"].update(maybe_state)`.
  The spec says the app controls the namespace, so Starlette mutates the server's own dict in place: that is why the server's `state` object, not a copy, ends up holding the pool, and it is the reason the yielded value must be a mapping (`dict.update` accepts any `Mapping`).
- A `None` yield (the stateless form) skips the state check, so it works on servers with no `state` support.
  A non-`None` yield on such a server raises `RuntimeError` before `startup.complete`, which becomes `startup.failed` (lab test).
- `started` selects which failure message to send.
  An exception before the `yield` completes, or inside `__aenter__`, is `lifespan.startup.failed`; an exception after it, inside `__aexit__`, is `lifespan.shutdown.failed`.
- The message is `traceback.format_exc()`, the full traceback text, not `str(exc)`.
  Then `raise` re-raises, so the server also sees the exception escape the callable.
  Servers handle that second signal differently (see below), which is why `startup.failed` has to be sent first.
- `app` is `scope.get("app")`, which `Starlette.__call__` sets to the application (`scope["app"] = self`, `starlette/applications.py`), and which is `None` for a bare `Router` (lab test).
- `_DefaultLifespan` (no `lifespan=` argument) is a do-nothing context manager.
- A Starlette `Mount` never sees the lifespan scope: `Router.app` routes `lifespan` to `self.lifespan` before the route loop runs, so a mounted sub-application's own `lifespan=` is never entered (lab test).

Version history of the surrounding API, from the `1.10.0` release notes: lifespan state arrived in 0.26.0 (March 9, 2023, PRs 2060, 2065, 2064); dictionary-style `request.state["key"]` and `Request` generic over the state type arrived in 0.52.0 (January 18, 2026); `on_startup`, `on_shutdown`, `on_event()`, `add_event_handler()`, and `Router.startup()` and `.shutdown()` were removed in 1.0.0rc1 (February 23, 2026, PR 3117) in favor of `lifespan=`.
Passing an async generator function, or a generator function, as `lifespan=` still works in 1.10.0 but emits `StarletteDeprecationWarning` (a `UserWarning` subclass, so it is visible by default); the lab test shows the warning and that the lifespan still runs.

### Typed state

`Request` and `WebSocket` are generic over `StateT` (the `WebSocket` generic arrived in 1.0.0rc1, PR 3132), bound to `Mapping[str, Any] | State`, with default `State` (`starlette/requests.py`: `StateT = TypeVar("StateT", bound=Mapping[str, Any] | State, default=State)`, `class HTTPConnection(Mapping[str, Any], Generic[StateT])`).
`Request.state` builds a `State` wrapper around `scope["state"]` (creating `{}` with `setdefault` when the server provided none) and `cast`s it to `StateT`.
The Starlette docs show the intended pattern: a `TypedDict` for the yielded value, `AsyncIterator[State]` as the lifespan return type, and `Request[State]` in the handler so a type checker infers `request.state["http_client"]` as `httpx.AsyncClient`.
The type is a promise, not a check: nothing validates at runtime that the dict contains the keys, and a server with no state support, or a test client that never ran the lifespan, produces a `KeyError` at the first read (lab test `test_asgitransport_alone_runs_no_lifespan_and_request_state_is_empty`).
Per-request keys written into the copy belong in the `TypedDict` as `NotRequired`, as the lab's `seen` key does.

The same dictionary is also what `State.__getattr__` wraps for the attribute style (`request.state.pool`), which is untyped.
Keep `app.state` (the `State()` created in `Starlette.__init__`) for objects you set by hand, and lifespan state for objects whose lifetime the lifespan owns; they are different containers, and `app.state` is shared by reference, not copied.

### What each server does with the replies

uvicorn 0.54.0 (`uvicorn/lifespan/on.py`, `LifespanOn`; `uvicorn/lifespan/off.py`, `LifespanOff`; `uvicorn/config.py`, `LIFESPAN`, `STARTUP_FAILURE = 3`):

- `--lifespan` is `auto` (default), `on`, or `off`; `auto` and `on` both map to `LifespanOn`, and `off` maps to a class whose `startup` and `shutdown` do nothing.
- `startup()` creates the `main()` task and binds it to a local `main_lifespan_task` (`# noqa: F841`, with a comment "Keep a hard reference to prevent garbage collection" that cites [uvicorn PR 972](https://github.com/encode/uvicorn/pull/972), merged 2021-03-04, which fixed an app being garbage collected because nothing referenced the running lifespan coroutine), enqueues `lifespan.startup`, and waits on an `asyncio.Event` with no timeout.
  The reference is a local, so it lives only until `startup()` returns; it is not stored on the instance.
- It sets `should_exit` when `startup_failed` is true, or when `error_occurred` is true and the mode is `on`.
  `Server.startup` then calls `sys.exit(STARTUP_FAILURE)`, exit code 3, before it creates the listening servers.
- `main()` catches `BaseException` from the app.
  If the app had not sent `startup.failed` or `shutdown.failed`, `auto` logs at INFO "ASGI 'lifespan' protocol appears unsupported." and `on` logs the traceback at ERROR; either way `error_occurred` becomes true and both events are set in `finally`.
- `shutdown()` returns immediately when `error_occurred`, so a lifespan task that crashed is never sent `lifespan.shutdown`.
  `Server.shutdown` runs it last: stop accepting, ask connections to close, wait up to `timeout_graceful_shutdown` (default `None`, no limit), cancel remaining tasks, then `await self.lifespan.shutdown()` unless `force_exit`.
- `send()` validates transitions with `assert`: `startup.complete` and `startup.failed` need both events clear, `shutdown.complete` and `shutdown.failed` need the startup event set and the shutdown event clear, and the message is `"Got invalid state transition on lifespan protocol."`.
  Those are `assert` statements, which Python removes under `-O`; the transition checks do not exist in an optimized run (Python language reference, `assert` statement).
- The multiprocess supervisor (`uvicorn/supervisors/multiprocess.py`) treats a child that exits with code 3 as a permanent failure: "the app, TLS or socket bind is broken and would fail the same way on every restart" (a comment that cites [uvicorn discussion 2440](https://github.com/encode/uvicorn/discussions/2440)), so it sets its own exit flag instead of respawning in a loop.
- The supervisor is also the only startup bound in uvicorn: on `SIGHUP`, `Multiprocess.restart_all` starts each replacement worker and gives it `timeout_worker_healthcheck` (`--timeout-worker-healthcheck`, default 5 s) to report `server.started`; a replacement that is not ready in time is killed, the old worker is kept, and the restart is aborted.
  Healthcheck pongs come from a daemon thread in the child, so a worker that is merely slow in lifespan startup is not killed by the periodic `keep_subprocess_alive` check, only by the restart path.
- With `--workers` above 1 (or `--reload`), `uvicorn.main.run` calls `config.bind_socket()` in the parent before any worker runs its lifespan, so the port is already listening during startup; only the single-process host and port path creates the socket in `Server.startup` after the lifespan.

Hypercorn 0.18.0 (`hypercorn/asyncio/lifespan.py`, `Lifespan`; `hypercorn/utils.py`):

- `wait_for_startup()` enqueues `lifespan.startup` and waits `config.startup_timeout` (`60 * SECONDS`, SECONDS being `1.0`), raising `LifespanTimeoutError` whose message says "Your application may not support the ASGI Lifespan protocol correctly".
  `wait_for_shutdown()` does the same with `shutdown_timeout` (also 60 s).
- The queue is `asyncio.Queue(config.max_app_queue_size)` with default 10.
- Its `asgi_send` raises `LifespanFailureError(stage, message)` inside the app's own `send()` call for a `*.failed` message, after setting the corresponding event; that exception propagates through the app (through Starlette's `except BaseException` block, so Starlette's own `raise` is never reached) and `handle_lifespan` re-raises it, so the lifespan task finishes with `LifespanFailureError`, and `hypercorn/asyncio/run.py` re-raises a finished lifespan task's exception after `wait_for_startup()`.
- Any other `Exception` (or a `BaseExceptionGroup` with no `LifespanFailureError` or `CancelledError` in it) marks the app unsupported: it logs "ASGI Framework Lifespan error, continuing without Lifespan support" with `log.warning` before startup completes, "ASGI Framework Lifespan error, shutdown without Lifespan support" with `log.exception` (error level, with traceback) between startup and shutdown, and "ASGI Framework Lifespan errored after shutdown." after.
- Any other message `type` raises `UnexpectedMessageError`, a class defined locally in `hypercorn/asyncio/lifespan.py` (not the two-argument one in `hypercorn/utils.py`).
- Shutdown order in `run.py`: close the servers, wait `graceful_timeout`, then `lifespan.wait_for_shutdown()`, then cancel the lifespan task.
- `hypercorn/config.py` has no on/off switch for lifespan (a grep for `lifespan` there finds nothing).

Granian 2.8.7 (`granian/asgi.py`, `LifespanProtocol`):

- The scope is `{'type': 'lifespan', 'asgi': {'version': '3.0', 'spec_version': '2.3'}, 'state': self.state}`.
- An exception that is not preceded by a `*.failed` message sets `unsupported` and logs "ASGI Lifespan errored, continuing without Lifespan support (to avoid Lifespan completely use "asginl" interface)" through `logger.warn`, which emits a `DeprecationWarning` on the pinned Python (the lab run printed it).
  `handle()` catches `Exception`, not `BaseException`, so a cancellation or `KeyboardInterrupt` in the app is not treated as "unsupported".
- `startup()` sets `interrupt` when `failure_startup` is true or when an error occurred and the app was not marked unsupported.
- `shutdown()` begins with `self.state.clear()`, before it enqueues `lifespan.shutdown`.
  The dict the app holds in `scope["state"]` is therefore empty while the app's own shutdown code runs; code that rereads `scope["state"]["pool"]` at shutdown gets a `KeyError` on Granian, while code that kept a local reference (every `async with` lifespan does) is unaffected.
  The lab asserts only `state == {}` after shutdown; the ordering was executed by a one-off script during the fact-check (a raw app that reads `scope["state"]` after `lifespan.shutdown` saw `{}` and `KeyError('pool')` against the real `LifespanProtocol`), not by a lab test.
- Transitions are `assert`ed with the message `Invalid lifespan state transition`.

`asgi-lifespan` 2.1.0 (`asgi_lifespan/_manager.py`, `LifespanManager`), the in-process test driver:

- `LifespanManager(app, startup_timeout=5, shutdown_timeout=5)`; `run_app` builds the lifespan scope as only `{"type": "lifespan"}`, with no `asgi` key, and the state middleware below adds `state` to it.
- `state_middleware` wraps the app so that `scope["state"] = state` is set on every scope type with one shared dict, so `manager.app` gives requests the same dict, not a copy.
- `send()` handles only `lifespan.startup.complete` and `lifespan.shutdown.complete`; a `startup.failed` is ignored, and an app that sends it and returns normally leaves `startup()` waiting until `startup_timeout` and then raising `TimeoutError`.
  An app that raises, as Starlette does after `startup.failed`, makes `run_app` record the exception and set both events, and `startup()` re-raises it.
- `send()` before the first `receive()` raises `LifespanNotSupported`, as does a crash before the first `receive()`.
- The receive queue has capacity 2.

`httpx.ASGITransport` never runs a lifespan and never puts `state` in the scope (the scope dict in `httpx/_transports/asgi.py` has no `state` key), which is why the sibling note [[In-Process-Testing-of-ASGI-Apps-with-HTTPX-ASGITransport]] pairs it with a lifespan driver.
Starlette's `TestClient` runs the lifespan only inside a `with` block (`__enter__` starts the portal and waits for startup; `__exit__` waits for shutdown).

### FastAPI 0.162.0

`FastAPI.__call__` special-cases `scope["type"] == "lifespan"` and delegates to `fastapi.telemetry._runtime.lifespan`, which wraps `receive` and `send`: on `lifespan.startup` it runs `_configure_from_environment` and logs a warning instead of failing startup if that raises, and on `shutdown.complete`, `shutdown.failed`, or `startup.failed` it flushes any telemetry components it owns in a thread before forwarding the message.
`APIRouter.include_router` merges lifespans with `_merge_lifespan_context(self.lifespan_context, router.lifespan_context)`: the app's context is entered first and the router's nested inside it, so shutdown runs the router's cleanup first, and the yielded states are merged as `{**nested, **original}`, so on a key collision the outer (app) value wins; if both yield `None` the merged one yields `None`.
The lab proves the order and the collision rule.
How routers organize domain lifespans is [[Structuring-Large-FastAPI-Applications-APIRouter-Lifespan-and-Domain-Modules]], and yield-dependency cleanup, which is a different, per-request lifecycle, is [[Yield-Dependencies-AsyncExitStack-Cleanup-Timing-and-Scope]].

### What the lab models

`LifespanDriver` in the lab is the server half of the protocol, modeled on uvicorn's `LifespanOn`: one task that runs the app with a lifespan scope, a queue that feeds it `lifespan.startup` and `lifespan.shutdown`, two events that gate `startup()` and `shutdown()`, the `auto` and `on` modes, `should_exit`, a `state` dict that is `None` when the server does not support state, and `request_scope()` which builds an HTTP scope with `dict(self.state)`.
Differences from the real code, deliberately: it catches `Exception`, not `BaseException`, and it raises `LifespanStateError` rather than using `assert`.
The tests run the same apps against the real uvicorn, Hypercorn, Granian, `asgi-lifespan`, and `TestClient` code; only `test_real_uvicorn_lifespan_matches_the_model_on_startup_failure_and_success` asserts model and uvicorn side by side (on `startup_failed` and `should_exit`), so drift in the model's other behaviors would not be caught by a comparison.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Lifespan spec version | 2.0; header date 2019-03-20, history date 2019-03-04 | asgiref `specs/lifespan.rst` at `main` and tag `3.13.0`, identical (fetched 2026-11-29) |
| Messages | 2 inbound (`lifespan.startup`, `lifespan.shutdown`), 4 outbound (`startup.complete`, `startup.failed`, `shutdown.complete`, `shutdown.failed`) | spec |
| `receive()` calls in Starlette's `Router.lifespan` | 2, neither checks `type` | `starlette 1.10.0 starlette/routing.py, Router.lifespan` |
| uvicorn startup and shutdown timeout | none; `startup()` awaits an event forever | `uvicorn 0.54.0 uvicorn/lifespan/on.py, LifespanOn.startup`; lab test cancels it at 0.1 s |
| uvicorn replacement-worker readiness on `SIGHUP` | 5 s (`timeout_worker_healthcheck`), then the new worker is killed and the restart aborted | `uvicorn 0.54.0 uvicorn/supervisors/multiprocess.py, Multiprocess.restart_all`; `uvicorn/config.py` |
| uvicorn startup-failure exit code | 3 (`STARTUP_FAILURE`) | `uvicorn 0.54.0 uvicorn/config.py`, `uvicorn/server.py, Server.startup` |
| uvicorn graceful shutdown limit before lifespan shutdown | `timeout_graceful_shutdown`, default `None` | `uvicorn 0.54.0 uvicorn/config.py`, `uvicorn/server.py, Server.shutdown` |
| Hypercorn `startup_timeout`, `shutdown_timeout` | 60 s each | `hypercorn 0.18.0 hypercorn/config.py` |
| Hypercorn `graceful_timeout` before lifespan shutdown | 3 s | `hypercorn 0.18.0 hypercorn/config.py`, `hypercorn/asyncio/run.py` |
| Hypercorn lifespan app queue | 10 messages (`max_app_queue_size`) | `hypercorn 0.18.0 hypercorn/config.py` |
| `asgi-lifespan` timeouts, receive queue | 5 s, 5 s, capacity 2 | `asgi-lifespan 2.1.0 asgi_lifespan/_manager.py, LifespanManager.__init__` |
| `spec_version` in the lifespan scope | uvicorn `"2.0"`, Hypercorn `"2.0"`, Granian `"2.3"`, `asgi-lifespan` no `asgi` key | lab test `test_servers_advertise_different_lifespan_scopes_to_the_same_probe_app`, CPython 3.14.6 |
| State copy cost per request | one `dict.copy()`, O(keys), references only | `uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py` |
| Lab run | 32 passed, 1 warning in 1.45 s (fact-check rerun, 2026-11-29) | `pytest` below, CPython 3.14.6, macOS 27.3 arm64 (`uname -r` 27.3.0) |

No latency or throughput number is claimed here: the per-request copy cost was not benchmarked.

## Portability

The CPython matrix in `STYLE.md` is 3.12.16, 3.13.18, 3.14.10, 3.15.2, and 3.15.2t.
This job ran the lab once, on the workspace interpreter, and did not run it on the other builds (lab checks are paused by the user's 2026-11-11 instruction).
The one executed cell is CPython `3.14.6 (main, Jun 23 2026, 15:46:31) [Clang 22.1.3 ]` on `macOS-27.3-arm64-arm-64bit-Mach-O`.

| Surface | Behavior | Basis |
| --- | --- | --- |
| CPython 3.12.16, 3.13.18, 3.14.10, 3.15.2, 3.15.2t | Not executed; the protocol is dicts and awaitables, but the lab imports `typing.NotRequired` (3.11+) and relies on `asyncio.TimeoutError` being `TimeoutError` (3.11+) | lab matrix paused; Python documentation |
| CPython 3.14.6 | 32 passed | the run below |
| Starlette 1.10.0 | `startup.failed` then re-raise; `shutdown.failed` after the yield; `RuntimeError` for state without server support | `Router.lifespan`; lab tests |
| uvicorn 0.54.0 | `auto` continues past an escaped exception, `on` exits with code 3; no startup timeout; `assert` transition checks | `LifespanOn`, `Server.startup`; lab tests run against the real `LifespanOn` |
| Hypercorn 0.18.0 | `LifespanFailureError` raised through the app; `LifespanTimeoutError` after `startup_timeout`; unsupported app degrades with a warning | `hypercorn/asyncio/lifespan.py`; lab tests run against the real `Lifespan` |
| Granian 2.8.7 | `interrupt` on failure; `unsupported` degrades; `state.clear()` at shutdown; `spec_version` `"2.3"` | `granian/asgi.py`; lab tests run against the real `LifespanProtocol` (the clear-before-shutdown ordering was executed only by a one-off fact-check script, not a lab test) |
| `asgi-lifespan` 2.1.0 | one shared state dict; ignores `startup.failed`; no `asgi` key | `_manager.py`; lab tests |
| HTTP/1.1, HTTP/2, HTTP/3 | The lifespan scope does not depend on the HTTP version; the copy is made per request or per stream (Hypercorn `HTTPStream.handle` for HTTP/2 and HTTP/3 streams) | spec; `hypercorn/protocol/http_stream.py`; not executed over HTTP/2 or HTTP/3 |
| Trio | Hypercorn has a separate `hypercorn/trio/lifespan.py` with the same `LifespanFailureError` and `LifespanTimeoutError`; its `wait_for_shutdown` raises `LifespanTimeoutError("startup")`, so a shutdown timeout is reported as a startup timeout | source read; not executed |

## Worked example

Implementation: [implementation](../labs/src/api_labs/f10_asgi_and_starlette_internals/asgi_lifespan_protocol.py).
Test: [test](../labs/tests/f10_asgi_and_starlette_internals/test_asgi_lifespan_protocol_startup_shutdown_and_scope_state.py).

Simplified excerpt of the lifespan the lab's Starlette app uses; `AppState` is the typed contract and `finally` is what keeps cleanup running when startup itself fails:

```python
class AppState(TypedDict):
    pool: FakePool
    settings: dict[str, str]
    seen: NotRequired[bool]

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
```

Simplified excerpt of the server-side state rule in `LifespanDriver` that the copy tests depend on:

```python
def request_scope(self, path: str = "/") -> Scope:
    scope: Scope = {"type": "http", "path": path, ...}
    if self.state is not None:
        scope["state"] = dict(self.state)
    return scope
```

Simplified excerpt of the test that fails if a request could write into the shared dict:

```python
driver = LifespanDriver(app, mode="on")
await driver.startup()
await call_http(app, driver.request_scope("/mark"))
seen = await call_http(app, driver.request_scope("/seen"))
assert json.loads(seen.body) == {"seen": False}
assert "seen" not in driver.state
```

Simplified excerpt of the contrast, the same two requests through `asgi-lifespan`, which hands out one dict:

```python
async with LifespanManager(app) as manager:
    transport = httpx.ASGITransport(app=manager.app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        await client.get("/mark")
        seen = await client.get("/seen")
assert seen.json() == {"seen": True}
```

Captured from `labs/` with `uv run --frozen pytest tests/f10_asgi_and_starlette_internals/test_asgi_lifespan_protocol_startup_shutdown_and_scope_state.py -q`.
The interpreter was `labs/.venv/bin/python`, `3.14.6 (main, Jun 23 2026, 15:46:31) [Clang 22.1.3 ]`, on `macOS-27.3-arm64-arm-64bit-Mach-O`.

```text
................................                                         [100%]
=============================== warnings summary ===============================
tests/f10_asgi_and_starlette_internals/test_asgi_lifespan_protocol_startup_shutdown_and_scope_state.py::test_real_granian_interrupts_on_failure_and_clears_state_on_shutdown
  .../site-packages/granian/asgi.py:37: DeprecationWarning: The 'warn' method is deprecated, use 'warning' instead
    logger.warn(

-- Docs: https://docs.pytest.org/en/stable/how-to/capture-warnings.html
32 passed, 1 warning in 1.45s
```

This block is the independent fact-check rerun of 2026-11-29 on the same machine and interpreter; the drafter's run reported the same result in 1.74 s.
The path in the warning was shortened to `...` for this note.
Mutations, ruff format and type checks as a gate, and the other CPython builds were not run, because lab checks are paused (user instruction, 2026-11-11); the drafter reports that `ruff` was run by the editing hook on the two lab files and its findings were fixed.

## Pitfalls

> [!warning] An escaped exception is "no lifespan", not "failed"
> Trigger: a raw ASGI app (or middleware that wraps `lifespan` scopes) raises while building its pool, instead of sending `lifespan.startup.failed`.
> Symptom: under uvicorn `--lifespan auto` the log line is INFO "ASGI 'lifespan' protocol appears unsupported." and the server then serves requests with no pool; Hypercorn logs a warning and does the same; Granian logs the `asginl` warning.
> Fix: catch, send `lifespan.startup.failed` with a message, then return (or re-raise); use `--lifespan on` in production so that an escaped exception exits with code 3; prefer Starlette's `lifespan=`, which sends `startup.failed` before it re-raises.
> The lab shows the `auto` and `on` split against the real uvicorn `LifespanOn` for an app that fails before its first `receive()`; the same `except` branch handles a later raise, which was read from source and not run.

> [!warning] Mutating a shared object through the shallow copy
> Trigger: a handler writes `request.state["settings"]["flag"] = x`, or appends to a list stored in state, believing `request.state` is request-private.
> Symptom: the change shows up in every later request and in concurrent ones, an intermittent cross-request leak that the per-request copy does not prevent.
> Fix: store immutable values or objects with their own locking in state, and keep per-request data in new top-level keys or in the request object; the lab test `test_shallow_copy_still_shares_nested_objects_and_the_pool_identity` fails if the copy were deep.

> [!warning] Tests that skip the lifespan
> Trigger: `httpx.AsyncClient(transport=httpx.ASGITransport(app=app))` or a `TestClient(app)` without `with`.
> Symptom: `KeyError: 'pool'` (or `AttributeError` with the attribute style) on the first state read, because no lifespan ran and `ASGITransport` adds no `state`.
> Fix: wrap the app with `LifespanManager` and send requests to `manager.app`, or use `with TestClient(app) as client`; remember that `asgi-lifespan` shares one dict, so a test can pass on state leakage that production's copy would prevent.

> [!warning] `LifespanManager` hangs on `startup.failed`
> Trigger: a raw app answers failure with `lifespan.startup.failed` and returns, instead of raising.
> Symptom: `async with LifespanManager(app)` waits the full `startup_timeout` (5 s default) and raises `TimeoutError`, not the real error; the lab shows it with a 0.2 s timeout.
> Fix: raise after sending `startup.failed` (what Starlette does), or set a small `startup_timeout` in tests.

> [!warning] Lifespan task garbage collection
> Trigger: a server starts the lifespan with a bare `create_task(...)` and keeps no reference.
> Symptom: the coroutine, and everything it holds such as a Redis pool, can be collected while the app runs, with subtle failures ([uvicorn PR 972](https://github.com/encode/uvicorn/pull/972), merged 2021-03-04, whose description uses an `aioredis` pool as the example).
> Fix: keep a reference; uvicorn 0.54.0 `LifespanOn.startup` binds the task to a local `main_lifespan_task` for that purpose, and a custom server or test harness is safer storing it on an object that outlives startup, as the lab's `LifespanDriver._task` does.

> [!warning] Mounted sub-applications and nested lifespans
> Trigger: a `Mount("/sub", app=sub_app)` where `sub_app` has its own `lifespan=`.
> Symptom: the sub-app's startup never runs and its state is missing; Starlette does not forward the `lifespan` scope to mounts.
> Fix: run the sub-app's context manager from the parent's lifespan (`async with sub.router.lifespan_context(sub):`), or on FastAPI use `include_router` so lifespans merge; the lab proves the mount case.

> [!warning] Reading `scope["state"]` in raw shutdown code on Granian
> Trigger: a raw ASGI app reads `scope["state"]["pool"]` after `lifespan.shutdown`.
> Symptom: `KeyError` on Granian only, because `LifespanProtocol.shutdown` clears the dict before it sends the message (executed against Granian 2.8.7 by a one-off fact-check script, not by a lab test).
> Fix: hold the resource in a local variable (or an `async with`) from startup to shutdown.

## Security and robustness

- Fail closed.
  A secret, key set, or policy that cannot be loaded must abort startup (`lifespan.startup.failed`, `--lifespan on`), not degrade into serving unauthenticated or unauthorized, which is the fail-open path the exception rule creates for raw apps.
  This is the lifespan form of OWASP API Security Top 10 2023 API8:2023 Security Misconfiguration.
- The `startup.failed` message is a full traceback in Starlette (`traceback.format_exc()`), and uvicorn logs it.
  An exception string that embeds a connection string or a token ends up in the log pipeline.
  Wrap secrets in types whose `repr` redacts, and scrub at the log sink.
- `scope["state"]` is a plain dict inside every scope.
  Anything that dumps scopes (debug middleware, an error reporter, a tracing integration) will serialize the pool and any secret in it.
  Keep secrets out of state or behind objects with a redacting `repr`.
- Shared mutable state across concurrent requests is a data race in the logical sense even on one event loop: two coroutines interleave at every `await`.
  Make shared state read-only after startup, or give it a lock owned by the object.
- Unbounded startup is an availability risk.
  uvicorn waits forever for `startup.complete`, so a dependency that never answers produces a pod that is up and never ready.
  In single-process mode the port is not bound at all (the listening socket is created after the lifespan startup), so clients get connection refused; with `--workers` the parent has already bound the port, so connections complete the TCP handshake into the listen backlog and then wait unserved, which looks like a hang rather than a refusal.
  Put a timeout on each resource acquisition inside the lifespan, and give the orchestrator a startup probe budget that expects it.
  See [[Health-Check-Engineering-Liveness-Readiness-Startup-and-Cascading-Restarts]].
- Shutdown must be bounded too.
  `lifespan.shutdown.complete` is awaited before the process may end, and uvicorn's `timeout_graceful_shutdown` defaults to no limit; a stuck close blocks the rollout until the platform sends `SIGKILL`.
  The drain sequence is in [[Graceful-Shutdown-SIGTERM-Drain-Windows-and-Kubernetes-PreStop-Hooks]].
- Do not rely on `assert` for protocol validation in your own server or harness: uvicorn and Granian do, and a `python -O` run removes the check (language reference).
  The lab's model raises an explicit `LifespanStateError`.
- Context variables set during lifespan are a separate isolation question: uvicorn ships `--reset-contextvars` whose help text says it hides context set in the lifespan from requests.
  That is covered in [[ASGI-State-Isolation-and-ContextVars-Across-Request-Lifecycle]].

## The principal's view

The decision is where each lifetime lives, and lifespan is exactly one of three: process, request, and cluster.

- Process lifetime (HTTP client, DB pool, loaded model, compiled regexes, a thread pool): lifespan, handed to handlers through typed state, so the object is built in the right event loop and closed in it, and there is no import-time global to leak across tests and workers.
- Request lifetime (a transaction, a unit of work, a per-request session): dependencies or middleware, not state.
  Borrowing from the pool per request is the usual pairing; see [[Request-Scoped-Transaction-Patterns-Commit-As-You-Go-vs-Unit-of-Work]].
- Cluster lifetime (schema migrations, seeding, cache warmup that only one process should do): an init container, a migration job, or a leader election, never the lifespan of N identical workers.
  The spec says there is a lifespan per process, so a `--workers 8` deployment on 3 pods runs the startup code 24 times; size pools accordingly ([[Sizing-Connection-Pools-Across-Workers-Pods-and-PgBouncer-Transaction-Mode]]).

The organizational trade-off is typed state versus `app.state` versus a dependency-injection container.
Typed state gives static checking at the handler boundary and no framework lock-in beyond the ASGI `state` key, at the cost of a single flat namespace that every middleware and sub-application shares, which the spec asks you to manage by key naming.
`app.state` is untyped and by reference.
A DI container (FastAPI dependencies with `lru_cache`, or a library) can hide the lifecycle again, which is how teams end up with a pool created at import time.
Pick one convention per service, enforce it in review, and write the `TypedDict` next to the lifespan so the contract is one file.

Operationally, make `--lifespan on` the production setting so a failed startup is a crash with exit code 3 and not a silently degraded service, make readiness depend on the pool being usable, and keep startup short.
Choose a different shape when startup is heavy and shared (a model warm-up of minutes): a separate readiness gate, a sidecar, or a pre-loaded artifact, so that rolling restarts do not repeat the cost on every worker.
Choose a different server only knowing the differences above: if your platform needs bounded startup, Hypercorn gives you a lifespan timeout and uvicorn's lifespan gives you none.

## Interview questions

> [!question] L5: What happens when an ASGI app raises while handling the `lifespan` scope, and how do you make startup failure stop the server?
>
> > [!success]- Answer
> > The spec says the server must continue but send no lifespan events, so an escaped exception means "this app has no lifespan", not "startup failed".
> > To stop the server the app must send `lifespan.startup.failed` (optionally with a `message`) before it returns or raises.
> > Starlette does that for you: its `Router.lifespan` catches any exception, sends `startup.failed` with `traceback.format_exc()`, then re-raises.
> > On uvicorn, `--lifespan on` makes an escaped exception fatal too, with exit code 3.
> >
> > Follow-up: Why is `--lifespan auto` the dangerous default for a raw ASGI app?

> [!question] L5: In Starlette, which part of the `@asynccontextmanager` function runs on `lifespan.startup` and which on `lifespan.shutdown`?
>
> > [!success]- Answer
> > Everything before the `yield` runs between `lifespan.startup` and `lifespan.startup.complete`.
> > The `yield` itself is the point at which Starlette sends `startup.complete` and then awaits the next `receive()`.
> > Everything after the `yield` runs after that second `receive()` returns, and its end is followed by `lifespan.shutdown.complete`.
> > An exception before the `yield` becomes `startup.failed`, and one after it becomes `shutdown.failed`.
> >
> > Follow-up: Why put `try/finally` around the `yield` instead of after it?

> [!question] L5: Predict the output: when `build_starlette_app(events, fail_startup=True)` runs under `LifespanDriver(app, mode="on")`, what are `driver.sent`, `driver.should_exit`, and `events` after `await driver.startup()`?
>
> > [!success]- Answer
> > `driver.sent == ["lifespan.startup.failed"]`, `driver.should_exit is True`, and `events == ["startup", "pool.close"]`.
> > The generator raises before its `yield`, its `finally` closes the pool, Starlette sends the failed message with the traceback, then re-raises.
> > The driver records `startup_failed`, and the re-raise lands in `driver.error` as a `RuntimeError`.
> >
> > Follow-up: What would `events` be if the `try/finally` were removed and the pool were closed after the `yield`?

> [!question] L6: Why does the spec say the server passes a shallow copy of `scope["state"]` to each request, and what does shallow let go wrong?
>
> > [!success]- Answer
> > The copy keeps a request from adding or rebinding top-level keys that other requests would see, while still handing every request the same pool object that belongs to the right event loop.
> > Because it is shallow, nested containers and the objects themselves are shared, so `request.state["settings"]["x"] = 1` is visible to every later request.
> > uvicorn, Hypercorn, and Granian each call `dict.copy()` per request or stream, and `asgi-lifespan` does not copy at all.
> >
> > Follow-up: Which state behavior would explain a test that passes under `LifespanManager` and fails under uvicorn?

> [!question] L6: Debug this API: a FastAPI endpoint that reads `request.state["pool"]` works under uvicorn but raises `KeyError: 'pool'` in a test that uses `httpx.ASGITransport(app=app)`, so why, and what is the fix?
>
> > [!success]- Answer
> > `ASGITransport` never runs the lifespan and never puts `state` in the scope, so the pool was never built and nothing populates `request.state`.
> > Wrap the app in `asgi_lifespan.LifespanManager` and send requests to `manager.app`, which injects the state dict into every scope, or use `with TestClient(app)`.
> > The lab test `test_asgitransport_alone_runs_no_lifespan_and_request_state_is_empty` fails if that were not true.
> >
> > Follow-up: What does `LifespanManager` do when the app answers `lifespan.startup.failed` but returns instead of raising?

> [!question] L6: When two lifespans are merged with `include_router`, in what order do they start and stop, and which wins when both yield the same state key?
>
> > [!success]- Answer
> > FastAPI enters the application's lifespan first and the router's inside it, so startup is outer then inner and shutdown is inner then outer.
> > The yielded dicts are merged as `{**nested, **original}`, so the application's (outer) value wins on a collision.
> > If both yield `None` the merged lifespan yields `None`.
> >
> > Follow-up: Why does a `Mount`ed sub-application's own lifespan not run at all?

> [!question] L7+: What goes in the lifespan, what stays out, and what do you configure, for a service whose model load takes 90 seconds and which runs 8 uvicorn workers per pod under Kubernetes?
>
> > [!success]- Answer
> > The lifespan runs once per worker process, so the 90-second load runs 8 times per pod unless it is shared; load a memory-mapped artifact or move the heavy step out of the worker.
> > uvicorn's `LifespanOn` has no startup timeout; with `--workers 8` the parent binds the port before the workers start, so during the load connections queue in the listen backlog unserved instead of being refused: configure a startup probe that allows the budget, and put per-resource timeouts inside the lifespan so a dead dependency fails fast with `startup.failed`.
> > Run with `--lifespan on` so a failure exits with code 3 and the supervisor stops respawning.
> > A `SIGHUP` rolling restart gives each replacement worker only `--timeout-worker-healthcheck` (5 s default) to finish startup, so with a 90-second load the restart is aborted and the old workers are kept unless that flag is raised.
> > Migrations and warmup that must happen once belong in an init container or job.
> >
> > Follow-up: What changes if you move to Hypercorn, and which new failure mode appears?

> [!question] L7+: How do uvicorn, Hypercorn, and Granian each react to `lifespan.startup.failed`, an escaped exception, and a missing reply, and which would you pick for a 30-second boot SLO?
>
> > [!success]- Answer
> > uvicorn: `startup.failed` sets `should_exit` and the process exits with code 3; an escaped exception is "unsupported" in `auto` and fatal in `on`; a missing reply waits forever.
> > Hypercorn: `startup.failed` raises `LifespanFailureError` through the app and out of the lifespan task; an escaped exception degrades with a warning; a missing reply raises `LifespanTimeoutError` after `startup_timeout` (60 s default, configurable).
> > Granian: `startup.failed` sets `interrupt`; an escaped exception sets `unsupported` and continues; no timeout in `granian/asgi.py`.
> > For a 30-second SLO the bounded wait is the useful property, so set Hypercorn's `startup_timeout` to 30, or wrap resource acquisition in explicit timeouts under uvicorn or Granian.
> >
> > Follow-up: How would you prove the missing-reply behavior for each server in a test without sockets?

> [!question] L7+: Why does a raw ASGI app that works on uvicorn fail only at shutdown with `KeyError: 'pool'` on Granian, and how do you fix it?
>
> > [!success]- Answer
> > Granian's `LifespanProtocol.shutdown` calls `self.state.clear()` before it enqueues `lifespan.shutdown`, so the dict in `scope["state"]` is empty when the app's shutdown code reads it; uvicorn leaves the dict alone.
> > The fix is to keep the pool in a local variable (or an `async with` that spans startup and shutdown) instead of rereading `scope["state"]`.
> > A one-off script against Granian 2.8.7 during the fact-check reproduced it (the app saw `{}` and `KeyError('pool')`); the lab itself asserts only that the dict is empty after shutdown.
> >
> > Follow-up: Why do Starlette lifespans not hit this?

## Related

Prerequisites: [[ASGI-HTTP-and-Disconnect-Event-Lifecycle]]

Next: [[Starlette-Routing-Internals-Regex-Compilation-and-Mount-Dispatch]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/04-FastAPI]]

Also: [[ASGI-3-0-Callable-Contract-Scope-Receive-and-Send]], [[ASGI-State-Isolation-and-ContextVars-Across-Request-Lifecycle]], [[In-Process-Testing-of-ASGI-Apps-with-HTTPX-ASGITransport]], [[Pure-ASGI-Middleware-Onion-Architecture-and-Send-Receive-Wrapping]], [[Uvicorn-Internals-Server-Lifecycle-Protocols-and-Flow-Control]], [[Hypercorn-Internals-HTTP-2-HTTP-3-QUIC-and-AnyIO-Trio-Workers]], [[Granian-Internals-Rust-Tokio-Hyper-Engine-and-RSGI-vs-ASGI]], [[Graceful-Shutdown-SIGTERM-Drain-Windows-and-Kubernetes-PreStop-Hooks]], [[Structuring-Large-FastAPI-Applications-APIRouter-Lifespan-and-Domain-Modules]], [[Testing-FastAPI-Applications-AsyncClient-Lifespan-and-Dependency-Overrides]]

- Lab: `labs/tests/f10_asgi_and_starlette_internals/test_asgi_lifespan_protocol_startup_shutdown_and_scope_state.py`

## Further reading

- [ASGI Lifespan Protocol 2.0](https://raw.githubusercontent.com/django/asgiref/main/specs/lifespan.rst) is the normative text for the scope, the six messages, the exception rule, and lifespan state.
- [asgiref PR 354](https://github.com/django/asgiref/pull/354) is where `state` entered the specification.
- [uvicorn PR 1818](https://github.com/encode/uvicorn/pull/1818) and [Starlette PR 2060](https://github.com/encode/starlette/pull/2060) are the first server and framework implementations of lifespan state.
- [Starlette lifespan documentation](https://raw.githubusercontent.com/Kludex/starlette/1.10.0/docs/lifespan.md) is the maintainers' statement of the typed-state pattern and the shallow-copy rule.
- [Starlette release notes](https://raw.githubusercontent.com/Kludex/starlette/1.10.0/docs/release-notes.md) date lifespan state (0.26.0), dictionary-style state (0.52.0), and the removal of `on_startup` and friends (1.0.0rc1).
- [uvicorn PR 972](https://github.com/encode/uvicorn/pull/972) is the primary account of the lifespan-task garbage collection bug and its fix.
- [uvicorn discussion 2440](https://github.com/encode/uvicorn/discussions/2440) is the thread the multiprocess supervisor cites for stopping on a failed worker start.
