---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://asgi.readthedocs.io/en/latest/specs/lifespan.html"
  - "https://peps.python.org/pep-0567/"
  - "https://docs.python.org/3/library/contextvars.html"
  - "https://docs.python.org/3/library/asyncio-task.html"
  - "https://docs.python.org/3/library/threading.html"
  - "https://docs.python.org/3/using/cmdline.html"
  - "https://github.com/python/cpython/issues/140947"
  - "https://github.com/python/cpython/blob/3.14/Lib/asyncio/threads.py"
  - "https://github.com/python/cpython/blob/3.14/Lib/asyncio/tasks.py"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://github.com/Kludex/starlette/blob/1.10.0/docs/lifespan.md"
  - "https://github.com/Kludex/starlette/blob/1.10.0/starlette/requests.py"
  - "https://github.com/Kludex/starlette/blob/1.10.0/starlette/datastructures.py"
  - "https://github.com/Kludex/starlette/blob/1.10.0/starlette/routing.py"
  - "https://github.com/Kludex/starlette/blob/1.10.0/starlette/responses.py"
  - "https://github.com/Kludex/starlette/blob/1.10.0/starlette/background.py"
  - "https://github.com/Kludex/starlette/blob/1.10.0/starlette/concurrency.py"
  - "https://github.com/Kludex/starlette/blob/1.10.0/starlette/applications.py"
  - "https://github.com/Kludex/starlette/blob/1.10.0/starlette/testclient.py"
  - "https://github.com/fastapi/fastapi/blob/0.162.0/fastapi/routing.py"
  - "https://github.com/fastapi/fastapi/blob/0.162.0/fastapi/concurrency.py"
  - "https://github.com/fastapi/fastapi/blob/0.162.0/fastapi/applications.py"
  - "https://github.com/fastapi/fastapi/blob/0.162.0/fastapi/dependencies/utils.py"
  - "https://github.com/agronholm/anyio/blob/4.16.0/src/anyio/_backends/_asyncio.py"
  - "https://github.com/Kludex/uvicorn/blob/0.54.0/uvicorn/protocols/http/h11_impl.py"
  - "https://github.com/Kludex/uvicorn/blob/0.54.0/uvicorn/protocols/http/httptools_impl.py"
  - "https://github.com/Kludex/uvicorn/blob/0.54.0/uvicorn/lifespan/on.py"
  - "https://github.com/Kludex/uvicorn/blob/0.54.0/uvicorn/main.py"
  - "https://github.com/pgjones/hypercorn/blob/0.18.0/src/hypercorn/protocol/http_stream.py"
  - "https://github.com/emmett-framework/granian/blob/v2.8.7/granian/asgi.py"
  - "https://github.com/emmett-framework/granian/blob/v2.8.7/granian/_futures.py"
  - "https://github.com/emmett-framework/granian/blob/v2.8.7/src/callbacks.rs"
  - "https://github.com/emmett-framework/granian/blob/v2.8.7/src/asyncio.rs"
  - "https://github.com/pgjones/hypercorn/blob/0.18.0/src/hypercorn/asyncio/task_group.py"
  - "https://github.com/pgjones/hypercorn/blob/0.18.0/src/hypercorn/asyncio/run.py"
  - "https://github.com/open-telemetry/opentelemetry-python/blob/v1.45.2/opentelemetry-api/src/opentelemetry/context/__init__.py"
  - "https://github.com/hynek/structlog/blob/26.1.0/src/structlog/contextvars.py"
  - "https://owasp.org/API-Security/editions/2023/en/0xa1-broken-object-level-authorization/"
  - "https://github.com/python/cpython/pull/141158"
  - "https://github.com/python/cpython/compare/60fbc20ef91bdde2ca8372455bc043d5327454e8...v3.15.0a8"
  - "https://github.com/python/cpython/blob/3.14/Lib/concurrent/futures/thread.py"
  - "https://github.com/Kludex/starlette/blob/1.10.0/docs/release-notes.md"
  - "https://github.com/Kludex/uvicorn/blob/0.54.0/uvicorn/server.py"
  - "https://github.com/encode/httpx/blob/0.28.1/httpx/_transports/asgi.py"
  - "https://github.com/pgjones/hypercorn/blob/0.18.0/src/hypercorn/asyncio/udp_server.py"
  - "https://github.com/open-telemetry/opentelemetry-python/blob/v1.45.2/opentelemetry-api/src/opentelemetry/context/contextvars_context.py"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
---

# Request-Scoped State Isolation: scope['state'] vs contextvars.ContextVar Across Middleware, Dependencies, and Background Tasks

> [!summary] Claim
> A `ContextVar` is copied down into every task and thread that snapshots the context and is never copied back up, while `scope["state"]` is one `dict` that the server shallow-copies per request and that every layer holding the same scope object shares by reference; so put read-mostly ambient data (a correlation ID for logs) in the `ContextVar`, put request-owned data that must flow upward or be set from a thread in `request.state`, and never put a mutable object in lifespan state unless you own its concurrency.

Part of [ASGI and Starlette Internals](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: the server hands each request a scope whose `"state"` is `lifespan_state.copy()` and runs it in a new asyncio task that starts with a copy of the creator's context; Starlette's `Request.state` is a view of that dict (starlette 1.10.0 starlette/requests.py, HTTPConnection.state), and a `ContextVar` value lives in the task's `Context` (PEP 567).
- Contract rule: `ContextVar` writes flow down (task creation, `asyncio.to_thread`, `anyio.to_thread.run_sync`, `copy_context().run`) and never up; `scope["state"]` writes flow in every direction because it is one shared `dict`, but its values are shared across requests when they came from the lifespan, because the copy is shallow (ASGI lifespan spec, "Lifespan State").
- Trap: a `def` endpoint or `def` dependency runs in a worker thread with a copied context, so `CORRELATION_ID.set(...)` there is silently lost, and a sync `yield` dependency that calls `reset(token)` raises `ValueError` because its `__enter__` and `__exit__` run in two different copies (lab, fastapi 0.162.0).
- Portability: the lab's 26 tests pass on CPython 3.12.13, 3.13.18, 3.14.6, 3.14.10, 3.15.2, and a 3.15.0b3 free-threaded build; the one version-dependent cell is a bare `threading.Thread`, which starts with an empty context except where `thread_inherit_context` is on (free-threaded builds, `1` in the lab run).
- When not to use it: do not carry business data, authorization decisions, or anything that must survive a queue, a process, or a `ProcessPoolExecutor` in a `ContextVar`; pass those explicitly, and use the `ContextVar` only for ambient, read-mostly observability context.

## Mental model

```mermaid
flowchart TD
    L["Lifespan task<br/>state = {pool, greeting}"] -->|"shallow copy<br/>per request"| R
    R["Request task<br/>context = copy of server context<br/>scope['state'] = copy"] --> M["Pure ASGI middleware<br/>set var, write state, reset in finally"]
    M --> E["async endpoint, async dependency<br/>same task, same context"]
    M --> T["def endpoint, def dependency<br/>worker thread, copy_context per call"]
    M --> B["BackgroundTask<br/>after final body, same task<br/>def task: thread copy"]
    M --> D["asyncio.create_task<br/>snapshot taken at creation"]
    T -.->|"var writes lost<br/>state writes shared"| M
    E -.->|"var and state writes<br/>visible upward"| M
```

The server spawns one task per request, and that task's context is a snapshot of whatever context created it, never of the lifespan task, which is why a variable set at startup is invisible to requests.
The middleware sets the variable and writes the same value into `scope["state"]`, then awaits the app in the same task, so everything downstream that is a plain `await` sees both, and the middleware sees both again after the app returns.
A `def` endpoint or dependency hops to a worker thread that runs inside `copy_context()`, so the variable arrives intact but a `set` there dies with the copy, while a write to the shared `state` dict survives.
A `BackgroundTask` runs after the final body message but still inside the middleware's `await`, so it sees the live context; a task created with `asyncio.create_task` keeps the snapshot it took, even after the middleware reset the variable.

## How it works

### Two carriers with different sharing rules

`scope["state"]` is defined by the ASGI specification: the HTTP and WebSocket connection scopes carry an optional `state` key, "a copy of the namespace passed into the lifespan corresponding to this request", and "if missing the server does not support this feature" (ASGI HTTP and WebSocket spec, "HTTP Connection Scope" and "Websocket Connection Scope").
The lifespan spec fixes the copy depth: "the server will ensure that a shallow copy of the namespace is passed into each subsequent request/response call", and it names the design goal, that the application always sees the connection "that corresponds to the right event loop and lifecycle, without using context variables, global mutable state or having to worry about references to stale/closed connections" (ASGI lifespan spec, "Lifespan State").
The same section tells applications to name keys so they "will not collide with other frameworks or middleware", which is the only namespacing rule there is.
Starlette says the same thing in its own words: the request state "is a **shallow** copy of the state received on the lifespan handler" (starlette 1.10.0 docs/lifespan.md, "Lifespan State").

A `ContextVar` is defined by PEP 567.
A `Context` is an immutable mapping implemented as a hash array mapped trie, "This allows for a O(1) implementation of the `copy_context()` function" (PEP 567, "Implementation").
`asyncio.Task.__init__` takes `contextvars.copy_context()` once and runs every step of the coroutine in it (PEP 567, "asyncio"; CPython 3.14.6 Lib/asyncio/tasks.py, Task.__init__), and `loop.call_soon(callback)` without a `context` argument also snapshots the current context at scheduling time (PEP 567, "asyncio").
`ContextVar.reset(token)` "raises a ValueError if the current Context object does not match the one where the token object was created", and a `RuntimeError` if the token was already used (PEP 567, Specification, `ContextVar.reset`; Python docs, contextvars).

The sharing rules follow directly:

| Property | `scope["state"]` | `ContextVar` |
|---|---|---|
| Unit of isolation | the request scope (one `dict` per request) | the `Context` of a task or thread |
| Copy semantics | shallow `dict.copy()` per request from the lifespan namespace | O(1) snapshot (`copy_context`) at task or thread hand-off |
| Child write visible to parent | yes, same `dict` object | no, the child has its own copy |
| Parent write after hand-off visible to child | yes (same `dict`) | no (snapshot) |
| Crosses `await` in the same task | yes | yes |
| Crosses a thread hop | yes, by reference (no ordering guarantee beyond the GIL or your lock) | only via a context copy, one way |
| Crosses a process or queue | no | no |

### Where the request's `state` comes from

uvicorn 0.54.0 builds the request scope with `"state": self.app_state.copy()` in both HTTP/1.1 implementations (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, H11Protocol.handle_events; uvicorn/protocols/http/httptools_impl.py, HttpToolsProtocol.on_message_begin), where `app_state` is the `LifespanOn.state` dictionary that the lifespan scope also carries (uvicorn 0.54.0 uvicorn/lifespan/on.py, LifespanOn.__init__ and main; uvicorn/server.py passes `app_state=self.lifespan.state` to the protocol).
Hypercorn 0.18.0 copies per request stream: `"state": event.state.copy()` in `HTTPStream.handle`, and again per UDP connection (hypercorn 0.18.0 hypercorn/protocol/http_stream.py, HTTPStream.handle; hypercorn/asyncio/udp_server.py).
Granian 2.8.7 sets `state=state.copy()` in the per-request `_runner` wrapper (granian 2.8.7 granian/asgi.py, `_callback_wrapper`).
Starlette's `TestClient` copies `self.app_state.copy()` into each request scope (starlette 1.10.0 starlette/testclient.py, _TestClientTransport.handle_request), whereas `httpx.ASGITransport` 0.28.1 builds a scope with no `state` key at all (httpx 0.28.1 httpx/_transports/asgi.py, ASGITransport.handle_async_request), so Starlette creates one lazily (lab test `test_a_scope_copy_made_before_state_exists_hides_writes_from_the_outer_layer` asserts `"state" not in scope`).

On the application side, `Router.lifespan` merges what the lifespan context manager yields into the lifespan scope's dictionary: `scope["state"].update(maybe_state)`, and raises `RuntimeError('The server does not support "state" in the lifespan scope.')` if the key is absent (starlette 1.10.0 starlette/routing.py, Router.lifespan).
`Request.state` is a `State` wrapper over that dictionary: the property does `self.scope.setdefault("state", {})` and wraps the dict once in `State(self.scope["state"])`, caching the wrapper on the `Request` instance (starlette 1.10.0 starlette/requests.py, HTTPConnection.state); `State` stores everything in `_state` and implements both attribute and item access (starlette 1.10.0 starlette/datastructures.py, State).
`app.state` is a different object entirely: `self.state = State()` on the `Starlette` instance, one per application and shared by every request (starlette 1.10.0 starlette/applications.py, Starlette.__init__; fastapi 0.162.0 fastapi/applications.py documents it as "the same object for the entire application, it doesn't change from request to request").

### Sharing by reference down the stack

Every layer that receives the same `scope` object sees the same `"state"` dict.
`Router.app` calls `scope.update(child_scope)` after a route match, so routing mutates the scope in place and does not replace it (starlette 1.10.0 starlette/routing.py, Router.app), and `Starlette.__call__` sets `scope["app"] = self` on the same object (starlette 1.10.0 starlette/applications.py, Starlette.__call__).
Three edge cases break the sharing, and the lab pins each of them:

- A wrapper that copies the scope (`dict(scope)`) before `"state"` exists hands its child a different dict, so the child's `Request(scope).state` lazily creates a second `"state"` that the outer layer never sees; creating it first with `scope.setdefault("state", {})` makes the copy share the dict (lab: `CopyScopeMiddleware`, `EnsureStateMiddleware`).
- Assigning a new dict to `scope["state"]` after any `Request` has read `.state` leaves that `Request` bound to the old dict, because the wrapper is cached per instance (lab: `test_replacing_scope_state_after_first_access_leaves_a_stale_view`).
- Servers that do not implement `state` (ASGI spec: "if missing the server does not support this feature") leave `scope["state"]` absent, so lifespan-yielded state cannot reach requests at all, and Starlette fails loudly at startup when the lifespan yields state (the `RuntimeError` above).

### How a context reaches each execution site

| Hand-off | Context the callee runs in | Source |
|---|---|---|
| `asyncio.create_task(coro)` | a copy taken at creation; `context=` overrides it | PEP 567; Python docs, `asyncio.create_task` |
| `await coro()` | the caller's own context, no copy | PEP 567 |
| `asyncio.to_thread(fn)` | `ctx = contextvars.copy_context()` then `ctx.run(fn, ...)` in the default executor | CPython 3.14.6 Lib/asyncio/threads.py, to_thread |
| `anyio.to_thread.run_sync(fn)` | `context = copy_context()`, then `set_current_async_library(None)` inside it, handed to the worker with `context.run(func, *args)` | anyio 4.16.0 anyio/_backends/_asyncio.py, AsyncIOBackend.run_sync_in_worker_thread and WorkerThread.run |
| `starlette.concurrency.run_in_threadpool(fn)` | the same, because it is `anyio.to_thread.run_sync(functools.partial(...))` | starlette 1.10.0 starlette/concurrency.py, run_in_threadpool |
| `threading.Thread(target=...)` | empty `Context`, unless `sys.flags.thread_inherit_context` (default on free-threaded builds, off otherwise) | Python docs, `threading.Thread`; `-X thread_inherit_context` |
| `anyio` worker thread creation (3.14+) | `Thread(context=Context())`, an explicit empty context for the pool thread itself | anyio 4.16.0 anyio/_backends/_asyncio.py, WorkerThread.__init__ |

The anyio row has two layers: on 3.14 and later the pool thread itself is created with an explicit empty `Context()` (the source does not state why; the effect is that a free-threaded build's `thread_inherit_context=1` cannot hand the creating request's context to a long-lived worker), and each job then runs in its own `copy_context()`, which is why a value set by one job never reaches the next (lab: `test_worker_threads_do_not_carry_a_context_between_jobs`).
anyio's idle workers expire after `MAX_IDLE_TIME = 10` seconds and the default thread limiter has 40 tokens (anyio 4.16.0 anyio/_backends/_asyncio.py, WorkerThread and AsyncIOBackend.current_default_thread_limiter).
An eager task (Python 3.12+) runs its first step synchronously inside `create_task`, but still in its own context copy; the lab confirms the child's `set` does not reach the parent (see [[Eager-Task-Factory-in-Python-3-12-to-3-15-and-Execution-Order-Shifts]]).

### Walking one request through the layers

The server task enters the outermost middleware; everything below is the call chain of `await app(scope, receive, send)` unless a row says otherwise.

| Layer | Runs in | Sees middleware var | Its `ContextVar.set` visible to outer middleware afterwards | Its `request.state` write visible upward |
|---|---|---|---|---|
| Pure ASGI middleware, `await self.app(...)` | the request task | yes | yes, until the outer one resets it | yes |
| `async def` endpoint | the request task | yes | yes | yes |
| `def` endpoint (`request_response` wraps with `run_in_threadpool`) | worker thread, `copy_context()` | yes | no | yes |
| `async def` dependency | the request task | yes | yes (the endpoint sees it) | yes |
| `def` dependency | worker thread, `copy_context()` | yes | no | yes |
| `async def` generator dependency (`yield`) | the request task, `enter_async_context` | yes | yes | yes |
| `def` generator dependency (`yield`) | enter in one worker thread copy, exit in another | yes on enter | no | yes |
| `BackgroundTask` with an `async def` function | the request task, after the final body | yes | yes | yes |
| `BackgroundTask` with a `def` function | worker thread, `copy_context()` | yes | no | yes |
| `asyncio.create_task` child | its own snapshot copy | the value at creation | no | yes (same dict) |
| `BaseHTTPMiddleware` `call_next` child (see [[Why-BaseHTTPMiddleware-Hurts-Performance-Streaming-and-ContextVars]]) | its own task and copy | the value at `call_next` | no | yes |

The `def` endpoint row comes from `request_response`: Starlette wraps a non-async callable with `functools.partial(run_in_threadpool, func)` (starlette 1.10.0 starlette/routing.py, request_response) and FastAPI's copy of the function does the same, then runs the response inside `AsyncExitStack`s (fastapi 0.162.0 fastapi/routing.py, request_response; `run_endpoint_function` calls `run_in_threadpool(_run_sync_endpoint, ...)` for a sync endpoint).
FastAPI's `solve_dependencies` awaits an `async def` dependency inline (`solved = await call(**solved_result.values)`) and sends a `def` dependency through `run_in_threadpool` (fastapi 0.162.0 fastapi/dependencies/utils.py, solve_dependencies), so the first shares the endpoint's task and the second does not.

### Generator dependencies, in detail

`_solve_generator` builds the dependency's context manager and enters it on an `AsyncExitStack` owned by the request: `asynccontextmanager(dependant.call)(**sub_values)` for an async generator, and `contextmanager_in_threadpool(contextmanager(dependant.call)(**sub_values))` for a sync one (fastapi 0.162.0 fastapi/dependencies/utils.py, `_solve_generator`).
`contextmanager_in_threadpool` awaits `run_in_threadpool(cm.__enter__)` and later `anyio.to_thread.run_sync(cm.__exit__, ..., limiter=exit_limiter)`, two separate `copy_context()` snapshots, with a fresh `CapacityLimiter(1)` for the exit so a saturated pool cannot deadlock teardown (fastapi 0.162.0 fastapi/concurrency.py, contextmanager_in_threadpool).
Consequences, all asserted in the lab: a sync generator's `CORRELATION_ID.set(...)` before `yield` is invisible to the endpoint, its code after `yield` runs in a context that never saw the set, and its `reset(token)` raises `ValueError` ("was created in a different Context").
An async generator dependency has none of this: setup, the endpoint, teardown, and `reset(token)` are all in the request task.

FastAPI also places `AsyncExitStackMiddleware` inside every user middleware, and a source comment explains why: user middleware built on a task group "create a new contextvars context copy", so the stack must live inside them for a context set by a dependency to be visible to the cleanup (fastapi 0.162.0 fastapi/applications.py, FastAPI.build_middleware_stack).

### Background work

`Response.__call__` sends `http.response.start` and the body, then runs `await self.background()` in the same coroutine (starlette 1.10.0 starlette/responses.py, Response.__call__).
`BackgroundTask.__call__` awaits an `async def` function directly, or runs a `def` function through `run_in_threadpool` (starlette 1.10.0 starlette/background.py, BackgroundTask.__call__), and `BackgroundTasks.__call__` runs its tasks one after another.
FastAPI's `BackgroundTasks` subclasses Starlette's and the route attaches it to the response (fastapi 0.162.0 fastapi/routing.py, `_build_response_args`: `"background": solved_result.background_tasks`).
Because all of this sits inside the middleware's `await self.app(...)`, the background function runs before the middleware's `finally: reset(token)`, so the variable is still set; the HTTP response is complete for the client by then, but the ASGI call has not returned (see [[Starlette-Responses-StreamingResponse-FileResponse-and-Background-Execution]] for the disconnect and ordering rules).
Work that must outlive the request, or survive a worker restart, does not belong here (see [[BackgroundTasks-vs-Durable-Task-Queues-Celery-and-Dramatiq]]).

A detached `asyncio.create_task` is different: it keeps its creation-time snapshot after the request ends.
It still logs the old request's ID, which is usually what you want, and it also keeps every object that snapshot references alive; pass `context=contextvars.Context()` to start clean (Python docs, `asyncio.create_task`: "The current context copy is created when no context is provided").
See [[Fire-and-Forget-Task-Hazards-GC-Disappearance-and-Managed-Task-Nurseries]] for the lifetime side.

### What the server contributes

uvicorn creates one task per request: `task = self.loop.create_task(self.cycle.run_asgi(app))` (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, H11Protocol.handle_events; uvicorn/protocols/http/httptools_impl.py, HttpToolsProtocol._start_asgi_task).
It runs the lifespan in a separate task, `loop.create_task(self.main())` (uvicorn 0.54.0 uvicorn/lifespan/on.py, LifespanOn.startup), so a variable set in the lifespan context manager is set in a context that no request task copies.
Its `--reset-contextvars` option, default `False`, creates each request task with `contextvars.Context()` instead.
Its help text says to "Run each ASGI request in a fresh contextvars.Context" and that this "Hides context set in the lifespan" (uvicorn 0.54.0 uvicorn/main.py, the `--reset-contextvars` option; uvicorn/protocols/http/httptools_impl.py, HttpToolsProtocol._start_asgi_task).
The source comment ("asyncio can leak context vars between tasks") links the reason: CPython issue 140947, titled "context variables can leak out of asyncio.Task".
The reproducer there has a protocol's `data_received` create the task and then pause reading, and the task resumes reading from inside itself; the variables the task set before `resume_reading()` are then observed outside any task (`connection_lost` showed `cvar1` and `cvar2`), and a Windows run posted in the thread showed no leak.
The fix (CPython PR 141158, "fix contextvars handling for server tasks in asyncio") was merged to `main` on 2026-03-21 and first shipped in 3.15.0a8 (GitHub compare of the merge commit against the `v3.15.0a7`, `v3.15.0a8`, and `v3.15.0` tags), so every 3.15 release has it; per the maintainer's 2026-07-23 comment it was judged too risky to backport to 3.13 and 3.14 (as of 2026-11).
Re-run here with the issue's reproducer on macOS 27.3 arm64: `connection_lost` sees `['cvar1', 'cvar2']` on CPython 3.13.18, 3.14.6, and 3.14.10, and an empty context on 3.15.2.
Reading: on 3.13 and 3.14 you cannot assume a request task's context starts clean, which is the reason to reset the variable in `finally` and the reason `--reset-contextvars` exists.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| `ContextVar.get()` | 11 ns (3.14.6), 14 ns (3.15.0b3 free-threaded) | `cd labs && uv run --frozen python -m api_labs.f10_asgi_and_starlette_internals.asgi_state_isolation_and_contextvars` on 3.14.6; on 3.15.0b3t the same `measure_context_costs` function run standalone (the full lab dependencies are not installed there); 200000 iterations, one run each, Apple M3 Pro, macOS 27.3 arm64, 2026-11-29 |
| `ContextVar.set` + `reset` | 82 ns (3.14.6), 116 ns (3.15.0b3 free-threaded) | same run |
| `copy_context()`, empty context | 18 ns (3.14.6), 18 ns (3.15.0b3 free-threaded) | same run |
| `copy_context()`, 1000 variables set | 18 ns (3.14.6), 18 ns (3.15.0b3 free-threaded) | same run; O(1) as PEP 567 specifies (HAMT) |
| Shallow copies of lifespan state per request | 1 (uvicorn h11, httptools; Hypercorn stream; Granian) | uvicorn 0.54.0, hypercorn 0.18.0, granian 2.8.7 source above |
| anyio default thread limiter | 40 tokens | anyio 4.16.0 anyio/_backends/_asyncio.py, `current_default_thread_limiter` |
| anyio idle worker lifetime | 10 s (`MAX_IDLE_TIME`) | anyio 4.16.0 anyio/_backends/_asyncio.py, WorkerThread |
| Inbound correlation ID accepted by the lab | `^[A-Za-z0-9._-]{1,64}$` | lab choice (`SAFE_ID`), not a standard; no RFC defines `X-Correlation-ID` |
| `State` item/attribute access in Starlette | dict-style since 0.52.0 (January 2026) | starlette 1.10.0 docs/lifespan.md, "Accessing State" |
| Lab test count, runtime | 26 tests, 0.28 s (3.14.6) | `uv run --frozen pytest ... -v` below |

The nanosecond figures are single runs of a tight loop on a laptop, quoted to show order of magnitude: a `ContextVar` read costs about the same as an attribute lookup, a set-and-reset pair roughly 80 to 120 ns, and a context snapshot does not grow with the number of variables.
Per-request cost is therefore dominated by the thread hop for `def` handlers, not by the context machinery.

## Portability

| Dimension | Result | Evidence |
|---|---|---|
| CPython 3.12.13 | all 26 tests pass | lab, `uv run --frozen --python 3.12` |
| CPython 3.13.18 | all 26 pass | lab, `uv run --frozen --python 3.13` |
| CPython 3.14.6 | all 26 pass; `sys.flags.thread_inherit_context == 0` | lab |
| CPython 3.14.10 | all 26 pass | lab, Homebrew interpreter |
| CPython 3.15.2 | all 26 pass | lab, Homebrew interpreter |
| CPython 3.15.0b3 free-threaded (`3.15.2t` was not available here) | all 26 pass; `thread_inherit_context == 1`, GIL disabled; a bare `Thread` sees the request's context | lab, run with the starlette, fastapi, anyio, httpx, pytest, and pydantic pins only (the full lock does not build on this interpreter: `psycopg-binary` has no wheel and `aioquic` failed to build) |
| Bare `threading.Thread` | empty context on GIL builds, a copy on free-threaded builds | lab, Python docs (`threading.Thread`: "The flag defaults true on free-threaded builds and false otherwise") |
| `threading.Thread(context=...)` | new in 3.14; the lab uses `copy_context().run` instead so it works on 3.12 and 3.13 | Python docs, `threading.Thread` ("Changed in version 3.14: Added the context parameter") |
| `asyncio.create_task(context=)` | 3.11+ | Python docs, `asyncio.create_task` ("Changed in version 3.11") |
| `ContextVar.set` token as a context manager | 3.14+ | Python docs, contextvars ("Added in version 3.14") |
| uvicorn 0.54.0 (h11, httptools) | per-request `state.copy()`, one task per request, opt-in `--reset-contextvars` | source read; not run against a socket in this lab |
| Hypercorn 0.18.0 | per-stream `state.copy()`; on asyncio each app call is `asyncio.TaskGroup.create_task(func(*args))` with no `context=` and no reset option, so the request task copies the connection task's context (hypercorn 0.18.0 hypercorn/asyncio/task_group.py, TaskGroup.spawn_app and spawn) | source read, and run against a real socket: a probe app that does `cv.set(...)` in every request saw `unset` in all four requests, two on one keep-alive connection and two on separate connections (`uv run --frozen python` 3.14.6, hypercorn 0.18.0 serving `127.0.0.1`, macOS 27.3 arm64, 2026-11-29, single run); the connection task comes from `asyncio.start_server`, so its context is a copy taken at accept time and a request's `set` does not reach it |
| Granian 2.8.7 | per-request `state.copy()` in the Python wrapper; task creation happens in its Rust core | Python and Rust source read (granian 2.8.7 granian/_futures.py, `_cbsched_schedule`; src/callbacks.rs, `CallbackScheduler::new` and `_run`, which call `copy_context` and so run each request coroutine in a copy of the scheduler's context, not a connection context); run against a real socket: `granian --interface asgi --workers 1` with a probe app that sets a variable per request returned `unset` on four consecutive requests, one with keep-alive (granian 2.8.7, CPython 3.14.6, macOS 27.3 arm64, 2026-11-29, single run) |
| HTTP/1.1 vs HTTP/2 vs HTTP/3 | unspecified by ASGI: state and context rules belong to the ASGI scope, not the HTTP version; Hypercorn copies once more per UDP connection | hypercorn 0.18.0 source; no protocol-level test in this lab |
| starlette 1.10.0, fastapi 0.162.0, anyio 4.16.0 | the behavior asserted in the lab | pinned in `labs/uv.lock` |

## Worked example

The lab models a pure ASGI correlation-ID middleware and observes the value from every execution site: an `async def` endpoint, a `def` endpoint, `asyncio.to_thread`, `run_in_threadpool`, a bare thread, sync and async `BackgroundTask`s, a detached task, and FastAPI sync and async dependencies, with and without `yield`.
`MiniServer` reproduces the two uvicorn behaviours that matter (a task per request and `state.copy()` per request, plus a lifespan task) so that the isolation tests run in process with no sockets.

- Implementation: [implementation](../labs/src/api_labs/f10_asgi_and_starlette_internals/asgi_state_isolation_and_contextvars.py)
- Test: [test](../labs/tests/f10_asgi_and_starlette_internals/test_asgi_state_isolation_and_contextvars_across_request_lifecycle.py)

The middleware writes both carriers and resets the token in `finally`:

```python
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
```

A sync `yield` dependency that sets and resets a token, and what the lab asserts about it:

```python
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
```

```python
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
```

`MiniServer.request` is where the per-request copy and the per-request task come from (simplified excerpt: the class's lifespan handling and `_serve` are omitted):

```python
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
```

The shallow-copy test, which shows rebinding isolating requests and mutation leaking across them:

```python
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
```

The sync endpoint test, where the context travels down but the write does not come back, and the `state` write does:

```python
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
```

Captured with `cd labs && uv run --frozen pytest tests/f10_asgi_and_starlette_internals/test_asgi_state_isolation_and_contextvars_across_request_lifecycle.py -v -p no:cacheprovider` on CPython 3.14.6, macOS 27.3 arm64 (Apple M3 Pro), 2026-11-29 (the long test-file path is shortened to `T`, and the plugin list and header lines are trimmed):

```text
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 26 items
T::test_async_endpoint_write_reaches_outer_middleware_and_is_reset_afterwards PASSED [  3%]
T::test_sync_endpoint_sees_var_but_its_var_write_is_lost_and_state_write_survives PASSED [  7%]
T::test_thread_hops_copy_the_context_except_a_bare_thread PASSED [ 11%]
T::test_bare_thread_helper_reraises_and_copy_flag_controls_visibility PASSED [ 15%]
T::test_worker_threads_do_not_carry_a_context_between_jobs PASSED [ 19%]
T::test_background_tasks_run_inside_the_middleware_and_see_both_carriers PASSED [ 23%]
T::test_detached_task_keeps_a_snapshot_after_the_middleware_reset PASSED [ 26%]
T::test_concurrent_requests_keep_their_own_var_while_a_module_global_is_clobbered PASSED [ 30%]
T::test_unreset_var_leaks_between_sequential_requests_that_share_a_task PASSED [ 34%]
T::test_reset_prevents_the_leak_and_task_per_request_hides_it PASSED [ 38%]
T::test_eager_task_factory_still_gives_the_child_its_own_context PASSED [ 42%]
T::test_copy_context_is_a_snapshot_not_a_view PASSED [ 46%]
T::test_measure_context_costs_reports_every_operation PASSED [ 50%]
T::test_request_state_is_a_view_of_scope_state_shared_by_every_request_object PASSED [ 53%]
T::test_replacing_scope_state_after_first_access_leaves_a_stale_view PASSED [ 57%]
T::test_a_scope_copy_made_before_state_exists_hides_writes_from_the_outer_layer PASSED [ 61%]
T::test_lifespan_state_is_shallow_copied_so_rebinding_isolates_and_mutation_leaks PASSED [ 65%]
T::test_app_state_is_process_global_while_request_state_is_per_request PASSED [ 69%]
T::test_a_contextvar_set_in_lifespan_never_reaches_request_tasks PASSED [ 73%]
T::test_polluted_server_context_reaches_request_tasks_unless_reset_contextvars PASSED [ 76%]
T::test_async_dependency_set_is_visible_in_the_endpoint_sync_dependency_set_is_not PASSED [ 80%]
T::test_async_yield_dependency_enters_and_exits_in_the_request_context PASSED [ 84%]
T::test_sync_yield_dependency_cannot_reset_a_token_across_its_two_thread_hops PASSED [ 88%]
T::test_fastapi_background_tasks_run_after_the_response_with_both_carriers PASSED [ 92%]
T::test_sanitize_correlation_id_accepts_safe_ids_and_replaces_everything_else PASSED [ 96%]
T::test_middleware_replaces_a_hostile_inbound_id_before_it_reaches_state_or_var PASSED [100%]
============================== 26 passed in 0.28s ==============================
```

The `bare-thread` observation, printed from the same app on two interpreters (`/threads`, request header `x-correlation-id: abc`):

```text
3.14.6 macOS-27.3-arm64-arm-64bit-Mach-O thread_inherit_context= 0
  asyncio.to_thread: var=abc state=abc
  run_in_threadpool: var=abc state=abc
  bare-thread: var=unset state=abc
  bare-thread-copy: var=abc state=abc
3.15.0b3 macOS-27.3-arm64-arm-64bit-Mach-O thread_inherit_context= 1
  asyncio.to_thread: var=abc state=abc
  run_in_threadpool: var=abc state=abc
  bare-thread: var=abc state=abc
  bare-thread-copy: var=abc state=abc
```

Other commands run for this note: `uv run --frozen ruff format --check`, `ruff check`, `mypy`, and `pyright` on the two lab files (all clean), and the cost figures in the table above with `python -m api_labs.f10_asgi_and_starlette_internals.asgi_state_isolation_and_contextvars`.
Mutation testing was not run (the brief paused it); the tests are written so each assertion has an opposite value in the code path it names, but that has not been proven by breaking the code.

## Pitfalls

> [!warning] A `def` endpoint or dependency cannot set the request's `ContextVar`
> Trigger: a sync dependency does `CORRELATION_ID.set(user_id)` or structlog's `bind_contextvars(user=...)` (which calls `ContextVar.set` per key, structlog 26.1.0 structlog/contextvars.py, bind_contextvars), and the endpoint or a middleware reads it later.
> Symptom: the read returns the default (`unset` in the lab) with no error; `request.state` written in the same function does arrive.
> Fix: make the function `async def`, or write to `request.state` and read it from there, or have a middleware read `scope["state"]` after the call.
> Source: `run_in_threadpool` copies the context per call (anyio 4.16.0 `run_sync_in_worker_thread`); lab `test_async_dependency_set_is_visible_in_the_endpoint_sync_dependency_set_is_not`.

> [!warning] A sync `yield` dependency cannot reset a token it set
> Trigger: `token = var.set(x); yield; var.reset(token)` in a `def` dependency.
> Symptom: `ValueError: <Token ...> was created in a different Context` during teardown, after the response is already produced; the endpoint never saw `x` either.
> Fix: use an `async def` generator, or do not reset (the thread copy is discarded anyway), or use `request.state`.
> The same class of error is why OpenTelemetry's `detach` wraps the runtime context's `detach` (which is `ContextVar.reset`, opentelemetry-api 1.45.2 opentelemetry/context/contextvars_context.py, ContextVarsRuntimeContext.detach) in `try/except Exception` and logs "Failed to detach context" with `logger.exception` instead of raising (opentelemetry-api 1.45.2 opentelemetry/context/__init__.py, `detach`), so a token reset in the wrong context shows up as a log line, not a failure.

> [!warning] Mutable objects in lifespan state are shared by every request
> Trigger: `yield {"cache": {}}` or a list, a pool with per-request mutable fields, or a `State` attribute holding a per-user object.
> Symptom: request A's data appears in request B (lab: `pool_hits` of `1` then `2`, and `pool.hits == ["one", "two"]`); under concurrency, torn updates.
> Fix: put only immutable values or thread-safe, concurrency-aware objects in lifespan state, and build per-request data in the request scope (`request.state.user = ...`, which rebinds on the copy and is isolated).
> Source: the lifespan spec's "shallow copy"; starlette docs/lifespan.md.

> [!warning] Per-request data on `app.state` or in a module global
> Trigger: `request.app.state.current_user = ...` or `CURRENT_ID = ...` at module level.
> Symptom: under concurrency every request reads the last writer's value (lab: five concurrent requests all report the same `global`, while each reports its own `var` and `state`).
> Fix: `request.state` for request-owned data, a `ContextVar` for ambient data; `app.state` is for process-lifetime objects.

> [!warning] A `ContextVar` set without `reset` leaks across requests that share a task
> Trigger: middleware that sets without `reset(token)`, run behind `httpx.ASGITransport` (the app runs in the caller's task) or on an interpreter or server where a request task starts with a polluted context (CPython issue 140947).
> Symptom: request 2 starts with request 1's value (lab: `var=req-1` entering request 2, and the caller's own context ends as `req-2`); a test passes alone and fails in sequence.
> Fix: `try/finally` with `reset(token)`; for the server side, `uvicorn --reset-contextvars`, and run each request in `asyncio.create_task`-per-request in your own tests when the code under test sets state it does not reset.

> [!warning] A scope copied before `state` exists, or `scope["state"]` replaced
> Trigger: a wrapper does `dict(scope)` on a server without `state` (for example `httpx.ASGITransport`), or code assigns `scope["state"] = {...}` after a `Request` read `.state`.
> Symptom: writes made downstream vanish upstream; a long-lived `Request` object reads a stale dict.
> Fix: call `scope.setdefault("state", {})` as the first thing in the outermost middleware, mutate the dict in place, and never rebind it.

> [!warning] Fire-and-forget tasks and threads do not behave like the request
> Trigger: `asyncio.create_task(...)` that outlives the request, `threading.Thread(...)`, `loop.run_in_executor(...)`, a `ProcessPoolExecutor`, or a queue consumer.
> Symptom: the first keeps a stale snapshot (correct IDs, but it pins every object the snapshot references); a bare `Thread` has no ID on GIL builds and has one on free-threaded builds; a bare `loop.run_in_executor` call does not copy the context (`to_thread` does it itself, CPython 3.14.6 Lib/asyncio/threads.py, and neither Lib/asyncio/base_events.py nor Lib/concurrent/futures/thread.py contains a `copy_context` call); processes and queues carry nothing.
> Fix: `asyncio.to_thread` or `copy_context().run` for threads, `context=Context()` for tasks that must start clean, and put the ID in the job payload for anything out of process.

## Security and robustness

- Untrusted IDs: a client-supplied `X-Correlation-ID` flows into logs, response headers, and downstream calls.
  A field value containing CR, LF, or NUL is "invalid and dangerous", and a recipient must reject or replace those characters (RFC 9110 Section 5.5), so reject early anyway: the lab accepts only `^[A-Za-z0-9._-]{1,64}$` and generates a server ID otherwise, which also bounds log-line size.
  Keep the client's value as a separate, clearly labelled field if you need it; do not let it become the identity of the request in audit logs.
- Cross-tenant leakage defeats the object-level checks that OWASP API1:2023 (Broken Object Level Authorization) requires on every endpoint that acts on an object: a module global, an `app.state` field, a shared mutable in lifespan state, or an unreset `ContextVar` can make request B act with request A's tenant or user.
  Make tenant and user part of the call signature or of `request.state`, and treat an ambient `ContextVar` as a log label, never as the authorization input.
- Shared lifespan objects are also a memory-growth and contention surface: the lab's `Pool.hits` grows for the life of the process, and every request mutates the same list.
- Boundary enforcement: validate the ID at the outermost layer, write it once, and reset on exit; stack the correlation middleware outside authentication so that rejected requests are still correlated (see [[Starlette-AuthenticationMiddleware-SessionMiddleware-and-TrustedHost]]).
- Defense in depth for tests: run an isolation test per carrier (concurrent requests with distinct IDs and a barrier, as the lab does) so that a regression to a global or a missing `reset` fails in CI rather than in a tenant's data.
- Failure containment: a token reset in the wrong context raises `ValueError`; decide whether teardown code may raise (an OpenTelemetry-style swallow-and-log is a deliberate choice that hides ordering bugs).

## The principal's view

Decision: choose the carrier by who owns the data and which direction it flows.
Ambient, read-mostly, observability-only values (request ID, trace context, locale for log formatting) go in a `ContextVar`, set by exactly one pure ASGI middleware that resets in `finally`.
Request-owned values that handlers or middleware write and others read afterwards (authenticated principal, resolved tenant, timing marks) go in `request.state`, a typed `TypedDict` or dataclass where you can.
Process-lifetime resources go in lifespan state, with the rule that everything in it is immutable or owns its own concurrency control.
Business inputs go through function parameters, because both carriers hide data flow from readers, type checkers, and tests.

Trade-offs to name explicitly:
the `ContextVar` makes logging libraries and tracing work without threading a parameter through every call, at the price of a rule that is invisible in signatures and silently different across `def`, `async def`, threads, and `BaseHTTPMiddleware`;
`request.state` is explicit but ties code to a request object and to Starlette;
lifespan state avoids global singletons and event-loop mismatches (the spec's own rationale) but its shallow copy makes it the easiest place to leak data between users.

Organizational consequences: give one team ownership of the observability context (one variable, one middleware, one module that exports `get_correlation_id()`), forbid per-feature variables that bind request identity, and add a lint or review rule that bans `BaseHTTPMiddleware` and `@app.middleware("http")` in services that rely on upward-flowing context.
When to choose something else: use a worker-queue payload for anything async beyond the request; use OpenTelemetry's context API where tracing already owns the abstraction (see [[Distributed-Tracing-W3C-Trace-Context-and-Baggage-Propagation]]); and if a service needs per-request mutable shared state across many concurrent coroutines, model it as an explicit request-scoped object created by a dependency, not as ambient state.
A cheap guard is a runtime assertion in the outermost middleware that `CORRELATION_ID.get()` is still the default on entry, which turns a polluted request context (see CPython issue 140947) into a loud failure.

## Interview questions

> [!question] L5: What is the difference between `request.state` and a `ContextVar`, and when do you use each?
>
> > [!success]- Answer
> > `request.state` is a view of `scope["state"]`, one `dict` that every layer holding the scope shares by reference, so writes are visible in both directions and from threads.
> > A `ContextVar` is stored in the task's `Context`, which is copied when a task or thread is created, so writes flow down and never back up.
> > Use the `ContextVar` for ambient values that logging and tracing read without a parameter, and `request.state` for request-owned data that another layer must read after you write it.
> >
> > Follow-up: which of the two survives a `def` endpoint hop to a worker thread when written inside the thread?

> [!question] L5: Why does `CORRELATION_ID.set("x")` inside a plain `def` FastAPI dependency not reach the endpoint?
>
> > [!success]- Answer
> > FastAPI runs a `def` dependency with `run_in_threadpool`, which calls `anyio.to_thread.run_sync`, which runs the function inside `copy_context()`.
> > The `set` modifies that copy, and the copy is discarded when the call returns.
> > An `async def` dependency runs inline in the request task, so its `set` is visible to the endpoint.
> >
> > Follow-up: how would you pass a value from a sync dependency to the endpoint without changing it to `async def`?

> [!question] L5: What does it mean that lifespan state is "a shallow copy"?
>
> > [!success]- Answer
> > The server calls `.copy()` on the lifespan dictionary for every request, so the top-level keys are independent per request but the values are the same objects.
> > Rebinding `request.state.greeting = "x"` affects only that request, but `request.state.pool.hits.append(...)` mutates the one `Pool` all requests share.
> > The lab asserts both: `greeting_before == "hello"` for both requests and `pool_hits` going `1` then `2`.
> >
> > Follow-up: how would you give each request a private cache object while keeping a shared connection pool?

> [!question] L6: Predict the output: a pure ASGI middleware sets `CORRELATION_ID` to `abc` and resets in `finally`, an `async def` endpoint does `CORRELATION_ID.set("written")`, and an inner pure ASGI probe prints the variable after `await self.app(...)` returns; what does the probe print?
>
> > [!success]- Answer
> > The probe prints `written`, because the endpoint, the inner probe, and the middleware all run in the same request task and the same `Context`, and an `await` does not copy it.
> > After the outer middleware returns, `reset(token)` restores the pre-request value, so the caller's context shows the default again.
> > If the endpoint were `def`, the probe would print `abc`, because the write would have happened in a thread copy.
> >
> > Follow-up: what does the probe print if the middleware between them is a `BaseHTTPMiddleware`?

> [!question] L6: Debug this API: a service logs another request's ID on a small fraction of lines, only under load and only from a helper that reads the ID from a module-level variable, so where do you look and what do you change?
>
> > [!success]- Answer
> > First suspect an ambient value stored where it is not request-isolated: a module global or `app.state` (last writer wins under concurrency) or a lifespan-state mutable object.
> > The lab reproduces the global with five concurrent requests released by a barrier: all five read the same `global` value while each reads its own `var` and `state`.
> > The fix is to read the ID from the `ContextVar` or `request.state`, and to pass `context=Context()` or an explicit argument to any task created outside the request.
> >
> > Follow-up: what test would have caught it before production, and why does it need a barrier?

> [!question] L6: Why does a sync `yield` dependency that does `reset(token)` raise `ValueError`, while the same code as `async def` does not?
>
> > [!success]- Answer
> > FastAPI enters a sync generator with `run_in_threadpool(cm.__enter__)` and exits it with `anyio.to_thread.run_sync(cm.__exit__, ...)`, two separate context copies.
> > The token belongs to the first copy, and `ContextVar.reset` raises `ValueError` when the current context is not the one that created the token (PEP 567).
> > An `async def` generator is entered and exited in the request task, so the context is the same.
> >
> > Follow-up: what would you change so teardown can still log the request ID?

> [!question] L7+: Why can uvicorn ship `--reset-contextvars`, and what does it protect you from?
>
> > [!success]- Answer
> > uvicorn creates one task per request, and a new task starts in a copy of its creator's context; with the flag it passes `contextvars.Context()` so the copy is empty.
> > That hides anything set in the lifespan or by external instrumentation and works around CPython issue 140947, where a context set inside a task was observed on the main thread after reading was paused and resumed.
> > The CPython fix landed on `main` in 2026-03, first shipped in 3.15.0a8, and was not backported to 3.13 and 3.14, so on those versions you cannot assume a request starts clean.
> >
> > Follow-up: what is the cost of the flag for a service that relies on instrumentation that sets context before the request task starts?

> [!question] L7+: Design the context and state strategy for a service that has middleware, sync and async dependencies, background tasks, a Celery hand-off, and OpenTelemetry.
>
> > [!success]- Answer
> > One pure ASGI middleware validates or generates the ID, writes `scope["state"]["request_id"]`, sets one `ContextVar`, and resets it in `finally`; OpenTelemetry owns trace context through its own context API.
> > Dependencies that need to publish values for the endpoint are `async def` or write `request.state`; authorization inputs are parameters, not ambient.
> > Background tasks that must outlive the request get the ID in their arguments, and the Celery job carries it in its payload because processes share nothing.
> > Lifespan state holds only immutable values or objects that manage their own concurrency, and CI has a concurrent-request test with distinct IDs.
> >
> > Follow-up: which failure would you alert on if the middleware's `reset` raised in production?

> [!question] L7+: A teammate proposes storing the authenticated user in a `ContextVar` set by the authentication middleware because it works in every handler today, so what do you say?
>
> > [!success]- Answer
> > It works for `async def` handlers and for `def` handlers that only read, because the value is copied down, but it is ambient authorization input that no signature shows.
> > It breaks silently when a `BaseHTTPMiddleware` or a detached task is inserted, when a worker thread is created without a context copy, or when a task snapshot outlives the request.
> > Starlette already exposes the principal as `request.user` and `request.auth` from the scope (starlette 1.10.0 starlette/requests.py, HTTPConnection.user); use that, and make downstream code take the principal as a parameter.
> >
> > Follow-up: how would you write a test that fails if someone introduces a handler that reads the principal from a different request?

## Related

Prerequisites: [[In-Process-Testing-of-ASGI-Apps-with-HTTPX-ASGITransport]]

Next: [[FastAPI-Architecture-What-FastAPI-Adds-Over-Starlette-and-Pydantic]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/16-Asyncio-Deep-Dive]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/17-Concurrency-in-Web-Services-and-Coding]], [[ASGI-Lifespan-Protocol-Startup-Shutdown-and-Scope-State]], [[Pure-ASGI-Middleware-Onion-Architecture-and-Send-Receive-Wrapping]], [[Why-BaseHTTPMiddleware-Hurts-Performance-Streaming-and-ContextVars]], [[Starlette-Responses-StreamingResponse-FileResponse-and-Background-Execution]], [[ASGI-3-0-Callable-Contract-Scope-Receive-and-Send]], [[Async-Def-vs-Def-Endpoints-and-AnyIO-Threadpool-Limiter-Semantics]], [[Yield-Dependencies-AsyncExitStack-Cleanup-Timing-and-Scope]], [[BackgroundTasks-vs-Durable-Task-Queues-Celery-and-Dramatiq]], [[Eager-Task-Factory-in-Python-3-12-to-3-15-and-Execution-Order-Shifts]], [[Fire-and-Forget-Task-Hazards-GC-Disappearance-and-Managed-Task-Nurseries]], [[Uvicorn-Internals-Server-Lifecycle-Protocols-and-Flow-Control]], [[Distributed-Tracing-W3C-Trace-Context-and-Baggage-Propagation]], [[Structured-Logging-with-Structlog-and-Stripe-Canonical-Log-Lines]]

- Lab: `labs/tests/f10_asgi_and_starlette_internals/test_asgi_state_isolation_and_contextvars_across_request_lifecycle.py`

## Further reading

- [ASGI lifespan specification](https://asgi.readthedocs.io/en/latest/specs/lifespan.html): "Lifespan State" defines the shallow copy and its rationale.
- [ASGI HTTP and WebSocket specification](https://asgi.readthedocs.io/en/latest/specs/www.html): the optional `state` key in both connection scopes.
- [PEP 567](https://peps.python.org/pep-0567/): `Context`, `ContextVar`, `Token`, the `reset` rules, and how asyncio snapshots context.
- [Python contextvars documentation](https://docs.python.org/3/library/contextvars.html): `copy_context`, token reuse, and the 3.14 token context manager.
- [Python asyncio tasks documentation](https://docs.python.org/3/library/asyncio-task.html): `create_task(context=)` and `to_thread` context propagation.
- [Python threading documentation](https://docs.python.org/3/library/threading.html): the 3.14 `context` parameter and the `thread_inherit_context` default.
- [CPython issue 140947](https://github.com/python/cpython/issues/140947): the context-leak reproducer behind uvicorn's `--reset-contextvars`.
- [starlette 1.10.0 docs/lifespan.md](https://github.com/Kludex/starlette/blob/1.10.0/docs/lifespan.md): the maintainers' statement of shallow-copy lifespan state.
- [starlette 1.10.0 starlette/requests.py](https://github.com/Kludex/starlette/blob/1.10.0/starlette/requests.py): `HTTPConnection.state`, the lazy `setdefault`, and the cached `State`.
- [anyio 4.16.0 anyio/_backends/_asyncio.py](https://github.com/agronholm/anyio/blob/4.16.0/src/anyio/_backends/_asyncio.py): `run_sync_in_worker_thread` and the worker thread context handling.
- [fastapi 0.162.0 fastapi/dependencies/utils.py](https://github.com/fastapi/fastapi/blob/0.162.0/fastapi/dependencies/utils.py): `_solve_generator` and `solve_dependencies`.
- [uvicorn 0.54.0 uvicorn/protocols/http/httptools_impl.py](https://github.com/Kludex/uvicorn/blob/0.54.0/uvicorn/protocols/http/httptools_impl.py): the per-request task and the `reset_contextvars` branch.
- [RFC 9110 Section 5.5](https://www.rfc-editor.org/rfc/rfc9110.html#section-5.5): why field values with CR, LF, or NUL must be rejected.
- [OWASP API1:2023 Broken Object Level Authorization](https://owasp.org/API-Security/editions/2023/en/0xa1-broken-object-level-authorization/): the risk class a leaked tenant or user context falls into.
