---
type: problem
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://peps.python.org/pep-0567/"
  - "https://github.com/fastapi/fastapi/tree/0.162.0"
  - "https://github.com/encode/starlette/tree/1.10.0"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://raw.githubusercontent.com/encode/starlette/1.10.0/docs/middleware.md"
  - "https://fastapi.tiangolo.com/tutorial/dependencies/dependencies-with-yield/"
  - "https://github.com/advisories/GHSA-74m5-2c7w-9w3x"
  - "https://api-security.owasp.org/editions/2023/en/0x11-t10"
  - "https://docs.litestar.dev/latest/usage/dependency-injection.html"
  - "https://sqlalche.me/e/20/3o7r"
  - "https://github.com/Kludex/starlette/issues/1678"
  - "https://github.com/Kludex/starlette/pull/2943"
  - "https://github.com/fastapi/fastapi/issues/3205"
---

# Predict-the-Output Drills: 15 FastAPI (0.162.0) and Starlette (1.10.0) Traps in Dependency Caching, Yield Cleanup Order, BaseHTTPMiddleware ContextVars, and Status Codes

> [!summary] Claim
> FastAPI and Starlette hide strict execution boundaries beneath declarative APIs, creating traps where dependency cache keys collapse across callers, yield teardowns run after the response is sent or are skipped when an exception is thrown into a bare `yield`, `BaseHTTPMiddleware` hides downstream `ContextVar` changes, and status code paths either strip a body or hand a forbidden 204 body to the server.

Part of [Interview Drills and Design Reviews](README.md) in [API Engineering](../README.md).

## TL;DR

FastAPI resolves dependencies by depth-first recursion in `solve_dependencies`, with a per-request cache keyed by callable, OAuth scopes, and computed scope, and registers yield dependencies on one of two `AsyncExitStack` instances, while Starlette provides middleware and exception wrapping.
Always wrap generator cleanup in `try...finally`, use `scope="function"` when teardown must precede sending the response, and implement pure ASGI middleware instead of `BaseHTTPMiddleware` when downstream `ContextVar` mutations must propagate.
`use_cache=False` only stops a dependency from reading the cache: its result is still written, so a later `use_cache=True` consumer reuses it, and `scope="request"` dependencies run their teardown only after the response's last body message has been sent.
Synchronous dependencies already run concurrently in AnyIO worker threads; on free-threaded builds (`3.14t`, `3.15t`) they also run in parallel, so shared mutable dependency objects need locks (not run in this lab).
Never rely on FastAPI dependency caching for stateful transactional units of work across multiple database writes, and never use `BaseHTTPMiddleware` for tracing or tenant context propagation across asynchronous boundaries.

## Mental model

The diagram below traces an incoming HTTP request through the nested lifecycles of Starlette middleware, FastAPI dependency resolution, dual exit stacks, and the ASGI wire response pipeline.

```mermaid
sequenceDiagram
    autonumber
    participant C as Client
    participant S as Starlette Middleware<br/>(BaseHTTPMiddleware)
    participant E as Exception Middleware<br/>(Starlette)
    participant R as FastAPI APIRoute<br/>(fastapi_inner_astack)
    participant F as Function Scope Stack<br/>(fastapi_function_astack)
    participant D as Dependency DAG Engine<br/>(solve_dependencies)
    participant H as Endpoint Handler<br/>(async def / def)
    participant B as BackgroundTasks

    C->>S: HTTP Request
    Note over S: Spawns AnyIO child task<br/>ContextVars isolated via copy_context
    S->>E: call_next(request)
    E->>R: app(scope, receive, send)
    Note over R: Enters request_stack (fastapi_inner_astack)
    R->>F: Enters function_stack (fastapi_function_astack)
    F->>D: Resolve Dependency DAG
    Note over D: Solves dependencies via cache<br/>Key: (call, scopes, computed_scope)
    D-->>H: Injected Arguments
    H-->>F: Return raw_response
    Note over F: Exits fastapi_function_astack<br/>Runs scope="function" yield teardown!
    F-->>R: Complete function_stack exit
    R->>C: Stream HTTP Headers and Body (200 OK)
    R->>B: Execute BackgroundTasks (if present)
    Note over R: Exits fastapi_inner_astack<br/>Runs scope="request" yield teardown!
    R-->>E: Request completed
    E-->>S: Response returned
    Note over S: Dispatch inspects ContextVar<br/>Downstream endpoint mutations LOST!
    S-->>C: Complete ASGI transmission
```

The execution flow demonstrates why lifecycle ordering traps emerge in production.
The outer layer `BaseHTTPMiddleware` delegates execution to downstream components by running a child coroutine `coro` with `task_group.start_soon(coro)` inside `create_collapsing_task_group()` `(starlette 1.10.0 starlette/middleware/base.py, BaseHTTPMiddleware.__call__)`.
Because an asyncio task runs in a snapshot of the context taken when it is created (PEP 567, `self._context = contextvars.copy_context()` in the `asyncio.Task` sketch), any mutation made inside downstream handlers stays in the child task's context, leaving the outer middleware observing stale state.
Inside the routing layer, FastAPI nests two distinct `AsyncExitStack` instances inside `request.scope`: `fastapi_inner_astack` (the request-level exit stack) and `fastapi_function_astack` (the function-level exit stack) `(fastapi 0.162.0 fastapi/routing.py, request_response)`.
Dependencies configured with `scope="function"` register their generator context managers in `fastapi_function_astack`, which unwinds immediately after the endpoint function returns.
Dependencies configured with `scope="request"` (the default for generator yield dependencies) register in `fastapi_inner_astack`, which unwinds only after `await response(scope, receive, send)` returns, that is after the final `http.response.body` message has been handed to the server and after any `BackgroundTasks` have run.

## How it works

FastAPI 0.162.0 and Starlette 1.10.0 rely on coordinated mechanisms across dependency compilation, recursive dependency solving, AnyIO task groups, and HTTP status handling.
The mechanisms below govern the 15 specific trap behaviors.

### Domain 1: Dependency Injection DAG and Cache Mechanics

FastAPI compiles path operations into `APIRoute` instances, each holding a root `Dependant` tree `(fastapi 0.162.0 fastapi/routing.py, APIRoute)`.
When an HTTP request arrives, the handler built by `get_request_handler` invokes `solve_dependencies`, which walks the directed acyclic graph (DAG) of dependencies depth-first, solving each sub-dependency's own dependencies before calling it, in parameter declaration order `(fastapi 0.162.0 fastapi/dependencies/utils.py, solve_dependencies)`.
The engine maintains a per-request `dependency_cache` dictionary initialized as `{}` on the root invocation and passed down through recursive calls.

```python
# fastapi 0.162.0 fastapi/dependencies/models.py, _get_cache_key
def _get_cache_key(
    *,
    dependant: Dependant,
    uses_scopes_cache: _UsesScopesCache | None = None,
) -> DependencyCacheKey:
    scopes_for_cache = (
        tuple(sorted(set(_get_oauth_scopes(dependant=dependant))))
        if _uses_scopes(dependant=dependant, cache=uses_scopes_cache)
        else ()
    )
    return (
        dependant.call,
        scopes_for_cache,
        _get_computed_scope(dependant=dependant) or "",
    )
```

The cache key is a three-element tuple: the callable `dependant.call`, a sorted tuple of OAuth scopes (empty unless `_uses_scopes` finds own scopes, a `SecurityScopes` parameter, or a security scheme in the sub-tree), and the computed scope string (`"request"`, `"function"`, or `""`) `(fastapi 0.162.0 fastapi/dependencies/models.py, _get_computed_scope)`.
The key is looked up with dict equality, so two keys match when their callables compare equal, not only when they are the same object.

#### Drill 1: The Diamond Dependency with use_cache=True (Coalesced Execution)
In a diamond dependency graph where route endpoint `ep` depends on `branch_a` and `branch_b`, and both branches depend on `base_dep` with `use_cache=True`:
FastAPI resolves `branch_a` first, recursively evaluating `base_dep`.
The engine executes `base_dep()`, stores its return value in `dependency_cache[key] = "base_val"`, and returns to `branch_a`.
When resolving `branch_b`, `solve_dependencies` computes `sub_dependant_cache_key` for `base_dep`.
Because `sub_dependant.use_cache` is `True` and `sub_dependant_cache_key in dependency_cache`, the engine retrieves `"base_val"` directly without executing `base_dep()` a second time.
The execution log is strictly `["base", "a", "b", "endpoint"]`.

#### Drill 2: Asymmetric Cache Pollution with use_cache=False
A critical asymmetry exists in `solve_dependencies`:
```python
# simplified excerpt: fastapi 0.162.0 fastapi/dependencies/utils.py, solve_dependencies
if sub_dependant.use_cache and sub_dependant_cache_key in dependency_cache:
    solved = dependency_cache[sub_dependant_cache_key]
...
if sub_dependant_cache_key not in dependency_cache:
    dependency_cache[sub_dependant_cache_key] = solved
```
Notice that `sub_dependant.use_cache` only gates reading from the cache.
It does NOT gate writing to the cache.
If branch A specifies `use_cache=False` and branch B specifies `use_cache=True`:
Branch A runs first, executes `base_dep()`, and populates `dependency_cache[key]`.
When branch B evaluates with `use_cache=True`, it checks `sub_dependant_cache_key in dependency_cache`, finds the value inserted by branch A, and skips execution.
`base_dep` executes exactly ONCE (`["base", "branch_a", "branch_b", "endpoint"]`).
Conversely, if branch A specifies `use_cache=True` and branch B specifies `use_cache=False`:
Branch A runs first, executes `base_dep()`, and caches the value.
When branch B runs with `use_cache=False`, `sub_dependant.use_cache` evaluates to `False`, forcing re-execution of `base_dep()`.
`base_dep` executes TWICE (`["base", "branch_a", "base", "branch_b", "endpoint"]`).
The execution order of parameters alters total dependency execution count.

#### Drill 3: Callable Identity and Bound Methods
The cache key relies on `dependant.call`.
When using `Depends(Service)`, the class object itself is `dependant.call`, so FastAPI instantiates `Service()` once per request and shares it across all parameters declaring `Depends(Service)` (by code reading of the cache path; the lab does not exercise a class dependency).
Writing `Depends(singleton.method)` twice creates two distinct bound-method objects, but bound methods compare equal and hash equal when they share `__self__` and `__func__`, so both parameters produce equal keys and hit the cache: the lab returns `{"a": 1, "b": 1}` with one call.
On CPython 3.14.6, `s.m is s.m` is `False` while `s.m == s.m` is `True` (checked with `uv run --frozen python -c ...`).
However, each `Depends(lambda: make_id())` expression creates its own function object, and functions compare by identity, so `_get_cache_key` generates two separate cache entries, executing both lambdas and producing `{"x": 1, "y": 2}`.

#### Drill 4: SecurityScopes Partitioning in Dependency Cache
When dependencies declare security scopes via `Security(security_dep, scopes=["read"])`, `_get_cache_key` includes `tuple(sorted(set(_get_oauth_scopes(dependant=dependant))))`.
If two parameters declare `Security(security_dep, scopes=["read"])`, their cache keys match `(security_dep, ('read',), '')`, sharing a single execution.
If a third parameter declares `Security(security_dep, scopes=["write"])`, its cache key becomes `(security_dep, ('write',), '')`.
Because the tuple keys differ, FastAPI executes `security_dep` a second time with the new scope requirement, logging `["read", "write"]`.

### Domain 2: Yield Dependencies, Dual-Stack Scopes, and Teardown Lifecycle

FastAPI manages generator dependencies by transforming them into context managers via `asynccontextmanager` or `contextmanager_in_threadpool(contextmanager(fn))` `(fastapi 0.162.0 fastapi/dependencies/utils.py, _solve_generator)`.
These context managers are registered into one of two `AsyncExitStack` instances created by FastAPI's copy of Starlette's `request_response`, which `APIRoute` uses to wrap the handler:
```python
# simplified excerpt: fastapi 0.162.0 fastapi/routing.py, request_response (inner app)
async def app(scope: Scope, receive: Receive, send: Send) -> None:
    response_awaited = False
    async with AsyncExitStack() as request_stack:
        scope["fastapi_inner_astack"] = request_stack
        async with AsyncExitStack() as function_stack:
            scope["fastapi_function_astack"] = function_stack
            response = await f(request)
        await response(scope, receive, send)
        response_awaited = True
```

#### Drill 5: Yield Scope Lifecycle Boundary (Function Scope vs Request Scope)
A dependency declared with `scope="function"` registers its context manager in `fastapi_function_astack`.
A dependency declared with `scope="request"` (the default for generators) registers in `fastapi_inner_astack`; `solve_dependencies` picks `request_astack` unless `sub_dependant.scope == "function"`.
When an endpoint executes, the timeline is deterministic:
1. Both stacks are entered empty; dependencies then resolve in parameter order, so `f` runs its setup up to `yield` and is pushed on `function_stack` (`func_enter`).
2. `r` runs its setup up to `yield` and is pushed on `request_stack` (`req_enter`).
3. Endpoint handler executes (`endpoint_body`).
4. `function_stack` exits, resuming the generator after `yield` (`func_exit`).
5. `response(scope, receive, send)` runs, sending the `http.response.start` and `http.response.body` messages (`response_send_start` -> `response_send_finish`).
6. `request_stack` exits, resuming the request-scoped generator after `yield` (`req_exit`).
Thus, `scope="function"` cleans up before the response is sent, while `scope="request"` cleans up after it, matching the FastAPI documentation for dependencies with `yield`.
Declaring a `scope="request"` generator that itself depends on a `scope="function"` dependency raises `DependencyScopeError` at route registration `(fastapi 0.162.0 fastapi/dependencies/utils.py, get_dependant)`.

#### Drill 6: Teardown Exception Handlers and Wire State Corruption
If a generator with `scope="function"` raises an exception in its teardown (after `yield`):
`function_stack` unwinds before `response(scope, receive, send)` is invoked.
Because `response_started` in Starlette's `wrap_app_handling_exceptions` is still `False`, the exception is caught by the handler registered with `@app.exception_handler(RuntimeError)` and its `500` response is sent to the client.
However, if a generator with `scope="request"` raises an exception in its teardown:
The `http.response.start` and final `http.response.body` messages (here `200 OK`) have ALREADY been sent.
When `request_stack` unwinds and throws the exception, `wrap_app_handling_exceptions` (which `request_response` wraps around the route) catches it, finds the registered handler, observes that `response_started` is `True`, and executes:
`raise RuntimeError("Caught handled exception, but response already started.") from exc` `(starlette 1.10.0 starlette/_exception_handler.py, wrap_app_handling_exceptions)`.
That `RuntimeError` exists only because a handler matched; with no registered handler for the exception type, the original exception is re-raised instead.
Either way the error escapes to the ASGI server, while the client has already received `200 OK`.

#### Drill 7: The Swallowed Yield Exception Trap
If an endpoint handler raises an exception, the exception propagates out of the `async with` blocks, and each `AsyncExitStack` passes it to its registered context managers in LIFO order: `agen.athrow(exc)` for `async def` generators, and for sync generators `contextmanager.__exit__`, which calls `gen.throw(exc)` in a worker thread `(fastapi 0.162.0 fastapi/concurrency.py, contextmanager_in_threadpool)`.
If a developer wraps `yield` in a generic `try...except Exception:` block and swallows the exception without re-raising:
The generator suppresses the exception.
Control continues after the `async with AsyncExitStack() as request_stack:` block, but `await response(scope, receive, send)` and `response_awaited = True` inside it were skipped, so `response_awaited` remains `False`.
FastAPI executes `(fastapi 0.162.0 fastapi/routing.py, request_response)`:
```python
# simplified excerpt (de-indented): fastapi 0.162.0 fastapi/routing.py, request_response
if not response_awaited:
    raise FastAPIError(
        "Response not awaited. There's a high chance that the "
        "application code is raising an exception and a dependency with yield "
        "has a block with a bare except, or a block with except Exception, "
        "and is not raising the exception again. Read more about it in the "
        "docs: https://fastapi.tiangolo.com/tutorial/dependencies/dependencies-with-yield/#dependencies-with-yield-and-except"
    )
```
Swallowing exceptions inside yield dependencies is fatal in FastAPI.

#### Drill 8: Naked Yield Resource Leak under Teardown Exception
`AsyncExitStack` guarantees LIFO (Last-In, First-Out) execution of registered exit callbacks.
If dependencies are resolved in order OuterNaked -> OuterGuarded -> InnerFailing:
Teardown proceeds in reverse: InnerFailing -> OuterGuarded -> OuterNaked.
When InnerFailing raises `RuntimeError` during its teardown, `AsyncExitStack` passes that exception to the next callback on the stack, which throws it into that generator at its `yield` (`gen.throw()` for these sync generators).
In OuterGuarded, which wraps `yield` in `try...finally`, the `finally` block executes, ensuring resources are freed (`guarded_exit_finally`).
In OuterNaked, which contains code after `yield` without a `try...finally` block, the thrown `RuntimeError` terminates the generator immediately at the `yield` statement.
Lines following `yield` in OuterNaked are NEVER executed, leaking sockets, file handles, or transactions.

### Domain 3: Background Tasks and Middleware Concurrency

#### Drill 9: BackgroundTasks vs Yield Scope Lifecycle
Starlette's `Response.__call__` executes background tasks after sending the body message:
```python
# simplified excerpt (websocket branch omitted): starlette 1.10.0 starlette/responses.py, Response.__call__
await send({"type": "http.response.start", "status": self.status_code, "headers": self.raw_headers})
await send({"type": "http.response.body", "body": self.body})
if self.background is not None:
    await self.background()
```
For `scope="request"` dependencies, `request_stack` exits AFTER `response.__call__` completes.
Therefore, `BackgroundTasks` execute while request-scoped dependencies are still active (`session_req_open` -> `endpoint` -> `bg_task_run` -> `session_req_closed`).
For `scope="function"` dependencies, `function_stack` exits BEFORE `response.__call__` runs.
Therefore, function-scoped dependencies close before `BackgroundTasks` start (`session_func_open` -> `endpoint` -> `session_func_closed` -> `bg_task_run`).
A function-scoped database session passed to a background task has therefore always run its teardown before the task starts.
FastAPI attaches the request's `BackgroundTasks` to the response it builds, and to a returned `Response` only when that response has no `background` of its own `(fastapi 0.162.0 fastapi/routing.py, get_request_handler)`.

#### Drill 10: BaseHTTPMiddleware ContextVars Black Hole
Starlette's `BaseHTTPMiddleware` processes requests using an internal memory stream and an AnyIO task group:
```python
# simplified excerpt: starlette 1.10.0 starlette/middleware/base.py, BaseHTTPMiddleware.__call__
send_stream, recv_stream = anyio.create_memory_object_stream[Message]()
with recv_stream, send_stream:
    async with create_collapsing_task_group() as task_group:
        response = await self.dispatch_func(request, call_next)
        await response(scope, wrapped_receive, send)
        response_sent.set()
        recv_stream.close()
```
Inside `call_next(request)`:
```python
task_group.start_soon(coro)
```
On the asyncio backend, `task_group.start_soon` creates a new asyncio Task, and a Task runs in a snapshot of the context current at creation (PEP 567).
When the child task (`coro`) runs the downstream app and endpoint handlers, any call to `ContextVar.set()` mutates only the child task's context.
When `coro` sends `http.response.start` into `send_stream` and `call_next` receives it, control returns to `dispatch` in the parent task.
The parent task's `ContextVar` remains identical to its pre-call value.
Context mutations made in endpoints or dependencies are invisible to `BaseHTTPMiddleware` after `call_next`, which the Starlette 1.10.0 middleware documentation states directly: "Using `BaseHTTPMiddleware` will prevent changes to `contextvars.ContextVar`s from propagating upwards."
The same documentation adds that a `BaseHTTPMiddleware` placed earlier in the stack also disrupts propagation for later pure ASGI middleware.
In contrast, a pure ASGI middleware awaits `self.app(...)` in the same task, so an `async def` endpoint's mutation is visible when the wrapped `send` runs.

#### Drill 11: Sync def Threadpool Context Isolation
When an endpoint is defined with synchronous `def`, FastAPI offloads execution to an AnyIO worker thread using `run_in_threadpool` `(fastapi 0.162.0 fastapi/routing.py, run_endpoint_function)`; synchronous non-generator dependencies take the same path in `solve_dependencies`.
`run_in_threadpool` calls `anyio.to_thread.run_sync` `(starlette 1.10.0 starlette/concurrency.py, run_in_threadpool)`, which takes `context = copy_context()` and runs the callable in the worker with `context.run(func, *args)` `(anyio 4.16.0 anyio/_backends/_asyncio.py, AsyncIOBackend.run_sync_in_worker_thread and WorkerThread.run)`.
Even under pure ASGI middleware, mutations to `ContextVar` instances inside synchronous endpoints land in that copied context and do not propagate back to the event loop task's context.
To pass state outward from synchronous endpoints, mutate a shared mutable object instead, such as `request.state`, which is backed by the request's ASGI `scope["state"]`.

#### Middleware order (code reading, not a lab drill)
`add_middleware` inserts at index 0 of `user_middleware`, so the middleware added last is the outermost user layer `(starlette 1.10.0 starlette/applications.py, Starlette.add_middleware)`.
`build_middleware_stack` wraps the user layers between `ServerErrorMiddleware` on the outside (and `RequestBodyLimitMiddleware` when `max_body_size` is set) and `ExceptionMiddleware` on the inside `(starlette 1.10.0 starlette/applications.py, Starlette.build_middleware_stack)`.
Consequently an exception handled by `ExceptionMiddleware` has already become a response when it reaches user middleware, while an unhandled exception passes through every user middleware and is turned into a `500` only by `ServerErrorMiddleware`.
Adding middleware after the application has started raises `RuntimeError`.

### Domain 4: HTTP Status Codes, Response Models, and Protocol Contracts

#### Drill 12: 204 No Content Body Stripping vs Raw Response Trap
RFC 9110 Section 15.3.5 says "A 204 response is terminated by the end of the header section; it cannot contain content or trailers", Section 6.4.1 says 1xx, 204, and 304 responses "do not include content", and RFC 9112 Section 6.3 rule 1 says such a response "is always terminated by the first empty line after the header fields".
RFC 9110 Section 8.6 adds that a server MUST NOT send `Content-Length` in a 204 response.
In FastAPI, declaring `@app.delete("/items/{id}", status_code=204)` with a return type of `-> dict` makes `dict` the response model and fails at route registration with `AssertionError: Status code 204 must not have a response body` `(fastapi 0.162.0 fastapi/routing.py, _populate_api_route_state, called from APIRoute.__init__)`.
If the endpoint is annotated with `-> None` but returns a dict at runtime, FastAPI's response serialization pipeline invokes:
```python
# simplified excerpt (de-indented): fastapi 0.162.0 fastapi/routing.py, get_request_handler
if not is_body_allowed_for_status_code(response.status_code):
    response.body = b""
```
FastAPI strips the body to `b""`, but leaves the `content-type: application/json` header intact (asserted in the lab).
However, if an endpoint returns a raw Starlette `Response(content=b'{"deleted": 99}', status_code=204)`, FastAPI's router detects `isinstance(raw_response, Response)` and assigns `response = raw_response` directly, bypassing body stripping.
Starlette's `Response.init_headers` omits `content-length` for 204 and 304 responses, but `Response.__call__` unconditionally sends `await send({"type": "http.response.body", "body": self.body})`.
The 15 body bytes are handed to the server in the ASGI `http.response.body` message (the in-process lab client receives them), which contradicts RFC 9110 Section 15.3.5.
What reaches the TCP socket depends on the server: in a raw-socket probe on 2026-11-29 none of Uvicorn 0.54.0, Hypercorn 0.18.0, or Granian 2.8.7 wrote the body bytes (see Portability).

#### Drill 13: Returned HTTPException Status Code Trap
When a developer writes `return HTTPException(status_code=403, detail="forbidden_resource")` instead of `raise HTTPException(...)`:
If `response_model=None` is set on the route, FastAPI skips response model validation and passes the return value to `jsonable_encoder`.
`jsonable_encoder` first tries `dict(obj)`, which fails for an exception, then falls back to `vars(obj)`, producing the instance attributes `status_code`, `detail`, and `headers` `(fastapi 0.162.0 fastapi/encoders.py, jsonable_encoder)`.
Because no exception was raised, FastAPI treats the request as successful, returning HTTP `200 OK` with JSON body `{"status_code": 403, "detail": "forbidden_resource", "headers": null}`.
Clients inspecting only the HTTP status code treat the unauthorized request as a success.

#### Drill 14: Status Code Precedence
FastAPI resolves the final HTTP status code across three competing layers:
1. Route decorator default: `status_code=200` in `@app.get(...)`.
2. Response parameter mutation: Injected `response: Response` mutated via `response.status_code = 202`.
3. Explicit Response return: Endpoint returns `return Response(status_code=201)`.
Precedence is strictly: Explicit Returned Response (201) > Injected Parameter Mutation (202) > Route Decorator Default (200).
`_build_response_args` starts from the decorator's `status_code` and overwrites it with `solved_result.response.status_code` when the injected response has one `(fastapi 0.162.0 fastapi/routing.py, _build_response_args)`.
When returning a raw `Response`, `get_request_handler` uses it as-is and never reads the injected `response`, so its status code and headers are ignored (by code reading; the lab tests the two layers on separate routes).

#### Drill 15: Validation Error Status Codes (422 Request vs 500 Response)
FastAPI distinguishes between incoming client contract violations and outgoing server contract violations:
When a client sends malformed JSON or invalid query parameters, `solve_dependencies` collects the errors and returns them, and the handler from `get_request_handler` raises `RequestValidationError` `(fastapi 0.162.0 fastapi/routing.py, get_request_handler)`.
FastAPI (not Starlette) registers a default handler that translates `RequestValidationError` into `422` with `{"detail": [...]}` `(fastapi 0.162.0 fastapi/exception_handlers.py, request_validation_exception_handler)`; RFC 9110 Section 15.5.21 names the code `422 Unprocessable Content`.
When an endpoint returns data violating its declared `response_model`, `serialize_response` raises `ResponseValidationError` `(fastapi 0.162.0 fastapi/routing.py, serialize_response)`.
FastAPI registers no default handler for `ResponseValidationError` `(fastapi 0.162.0 fastapi/applications.py, FastAPI.__init__)`, so it reaches Starlette's `ServerErrorMiddleware`, which sends `500 Internal Server Error` if the response has not started and then re-raises `(starlette 1.10.0 starlette/middleware/errors.py, ServerErrorMiddleware.__call__)`, so that the server can log the error.
The lab's in-process `httpx.ASGITransport` (default `raise_app_exceptions=True`) surfaces that re-raise as the `ResponseValidationError` itself, with error `loc` `("response", "user_id")`.

## Numbers and limits

The operational boundaries, concurrency limits, and constants below define runtime behavior in FastAPI 0.162.0, Starlette 1.10.0, and AnyIO 4.16.0 (as of 2026-11).

| Metric / Parameter | Value | Scope / Source | Operational Implication |
|---|---|---|---|
| Default AnyIO threadpool limiter | 40 tokens | `(anyio 4.16.0 anyio/_backends/_asyncio.py, AsyncIOBackend.current_default_thread_limiter)`, `CapacityLimiter(40)` | At most 40 synchronous `def` endpoints, sync dependency setups, and sync generator `__enter__` calls run at once; the rest queue. Sync generator `__exit__` uses a fresh `CapacityLimiter(1)` per call, so teardown is not queued behind the 40 `(fastapi 0.162.0 fastapi/concurrency.py, contextmanager_in_threadpool)`. |
| Memory stream capacity in `BaseHTTPMiddleware` | 0 (unbuffered) | `anyio.create_memory_object_stream[Message]()` in `(starlette 1.10.0 starlette/middleware/base.py, BaseHTTPMiddleware.__call__)`; default `max_buffer_size: float = 0` in `(anyio 4.16.0 anyio/_core/_streams.py, create_memory_object_stream)` | Every ASGI message the downstream app sends waits until the middleware side receives it, so the downstream app cannot run ahead of the response consumer. |
| Default `use_cache` setting | `True` | `(fastapi 0.162.0 fastapi/params.py, Depends)` | Dependencies with equal callables, scopes, and computed scope coalesce across the entire request graph. |
| Default generator yield scope | `"request"` | `(fastapi 0.162.0 fastapi/dependencies/models.py, _get_computed_scope)` | Generator teardown runs after the response is sent unless explicitly overridden to `"function"`. |
| Trailing slash redirect status code | `307 Temporary Redirect` | `RedirectResponse(url=...)` in `(starlette 1.10.0 starlette/routing.py, Router.app)`; default `status_code: int = 307` in `(starlette 1.10.0 starlette/responses.py, RedirectResponse)` | RFC 9110 Section 15.4.8: the user agent MUST NOT change the request method on an automatic 307 redirect, so method and body are preserved. |
| Python recursion limit | 1000 (default) | CPython 3.14.6 `sys.getrecursionlimit()` | Each nesting level of the dependency DAG adds at least one `solve_dependencies` frame, so very deep sub-dependency chains can hit `RecursionError`; the exact usable depth was not measured. |
| `BaseHTTPMiddleware` per-request latency, pass-through `dispatch` | 195.6 us vs 20.5 us without middleware (9.6x); pure ASGI pass-through 20.7 us (1.01x) | Measured 2026-11-29: in-process ASGI calls of a FastAPI `GET` returning `{"ok": true}`, no server or network, median of 7 runs x 5000 requests, `uv run --frozen python bench_mw.py` (temporary script), Apple M3 Pro, macOS 27.3 (Darwin 27.3.0 arm64), CPython 3.14.6 | Task group, event, and memory stream setup dominate a trivial handler; the ratio shrinks as real handler, server, and network time are added. |
| Starlette multipart field and file count | `max_fields=1000`, `max_files=1000` | `(starlette 1.10.0 starlette/formparsers.py, MultiPartParser.__init__)` | Limits added in Starlette 0.25.0 for CVE-2023-30798 (GHSA-74m5-2c7w-9w3x), a denial of service from unbounded form fields or files. |
| Starlette multipart non-file part size | `max_part_size = 1024 * 1024` (1 MiB) | `(starlette 1.10.0 starlette/formparsers.py, MultiPartParser)` | A larger non-file part raises `MultiPartException("Part exceeded maximum size of 1024KB.")`. |

## Portability

The matrix below separates what was executed on 2026-11-29 from what follows only from specifications (as of 2026-11).
Only the CPython 3.14.6 row and the three server rows were run; the interpreter matrix and the HTTP/2 and HTTP/3 legs were not executed (user instruction, 2026-11-11) and are marked as such, never as passed.

| Environment / Runtime | Dependency Caching | Yield Scope Teardown | BaseHTTPMiddleware ContextVars | Status 204 Body | Notes and Upstream Citations |
|---|---|---|---|---|---|
| CPython 3.14.6 (macOS 27.3 arm64, uv) | Passed (lab) | Passed (lab) | Isolated (lab) | Dict body stripped; raw `Response` body passed to `send` (lab) | 15 of 15 tests passed in-process with `httpx.ASGITransport`. |
| CPython 3.12.16, 3.13.18, 3.14.10, 3.15.2 | Not executed (matrix paused by user instruction, 2026-11-11) | Not executed (matrix paused by user instruction, 2026-11-11) | Not executed (matrix paused by user instruction, 2026-11-11) | Not executed (matrix paused by user instruction, 2026-11-11) | Source reading only: in the installed releases the version branches are `fastapi/dependencies/models.py` (`iscoroutinefunction` import, 3.13), `fastapi/dependencies/utils.py` `_get_signature` (`annotationlib.Format.FORWARDREF` fallback, 3.14), and in Starlette `_utils.py` (`iscoroutinefunction` and `TypeIs`, 3.13), `formparsers.py` and `requests.py` (3.13 imports), `responses.py` (partitioned cookies, 3.14), and `middleware/errors.py` (debug page, 3.13). None changes cache keys, exit-stack order, or the `contextvars` behavior. |
| CPython 3.15.2t (free-threaded) | Not executed (matrix paused by user instruction, 2026-11-11) | Not executed (matrix paused by user instruction, 2026-11-11) | Not executed (matrix paused by user instruction, 2026-11-11) | Not executed (matrix paused by user instruction, 2026-11-11) | By reasoning from the threading model, not a measurement: without the GIL, sync dependencies in the AnyIO threadpool run in parallel, so module-level mutable singletons need explicit locks. |
| Uvicorn 0.54.0, `--http httptools` (httptools 0.9.0) | Not run under server | Not run under server | Not run under server | Body not written; `RuntimeError: Response content longer than Content-Length` after headers, connection closed, pipelined second request unanswered | Raw-socket probe; `expected_content_length` starts at 0 and no chunked framing is chosen for 204 `(uvicorn 0.54.0 uvicorn/protocols/http/httptools_impl.py, RequestResponseCycle.send)`. |
| Uvicorn 0.54.0, `--http h11` (h11 0.16.0) | Not run under server | Not run under server | Not run under server | Body not written; `h11._util.LocalProtocolError: Too much data for declared Content-Length`, connection closed | h11 frames 204 as zero-length `(h11 0.16.0 h11/_connection.py, _body_framing)` and rejects data `(h11 0.16.0 h11/_writers.py, ContentLengthWriter.send_data)`. |
| Hypercorn 0.18.0 | Not run under server | Not run under server | Not run under server | Body silently dropped; keep-alive kept; pipelined second request answered | Raw-socket probe; status line sent as `HTTP/1.1 204 ` with an empty reason phrase. |
| Granian 2.8.7 | Not run under server | Not run under server | Not run under server | Body silently dropped; keep-alive kept; pipelined second request answered | Raw-socket probe. |
| HTTP/1.1 | Not applicable | Not applicable | Not applicable | Any bytes after the 204 header section belong to the next message | RFC 9112 Section 6.3 rule 1: a 204 response "is always terminated by the first empty line after the header fields". |
| HTTP/2 | Not applicable | Not applicable | Not applicable | Specification only, not run | RFC 9113 Section 8.1.1 says "204 or 304 responses contain no content" and that detected malformed responses "MUST be treated as a stream error" of type `PROTOCOL_ERROR`; the section does not list `DATA` frames on a 204 as a malformed case explicitly, so whether a peer resets the stream is up to the implementation. |
| HTTP/3 over QUIC | Not applicable | Not applicable | Not applicable | Specification only, not run | RFC 9114 Section 4.1.2: detected malformed responses "MUST be treated as a stream error of type H3_MESSAGE_ERROR"; like RFC 9113, it does not enumerate content on a 204 as a malformed case. |

## Worked example

The runnable implementation is located at [implementation](../labs/src/api_labs/f25_interview_drills_and_design_reviews/fastapi_traps.py) and verified by the test suite at [test](../labs/tests/f25_interview_drills_and_design_reviews/test_predict_the_output_fastapi_dependencies_yield_scopes_and_starlette_middleware.py).
Below is a simplified excerpt illustrating the core mechanics of asymmetric cache pollution, dual yield scope boundaries, and ContextVar isolation:

```python
# Simplified excerpt from fastapi_traps.py
from contextvars import ContextVar
from typing import Annotated
from fastapi import Depends, FastAPI, Request, Response
from starlette.middleware.base import BaseHTTPMiddleware, RequestResponseEndpoint
from starlette.types import ASGIApp, Message, Receive, Scope, Send

ctx: ContextVar[str] = ContextVar("ctx", default="initial")

# Trap 1: Asymmetric Dependency Cache Pollution
log: list[str] = []

def base_dep() -> str:
    log.append("base")
    return "val"

def branch_a(val: Annotated[str, Depends(base_dep, use_cache=False)]) -> str:
    log.append("a")
    return val

def branch_b(val: Annotated[str, Depends(base_dep, use_cache=True)]) -> str:
    log.append("b")
    return val

# Trap 2: Dual Yield Scope Lifecycles
trace: list[str] = []

def function_scope_dep():
    trace.append("func_enter")
    yield
    trace.append("func_exit")

def request_scope_dep():
    trace.append("req_enter")
    yield
    trace.append("req_exit")

# Trap 3: BaseHTTPMiddleware ContextVar Black Hole
class ContextTracingMiddleware(BaseHTTPMiddleware):
    async def dispatch(self, request: Request, call_next: RequestResponseEndpoint) -> Response:
        ctx.set("middleware_init")
        response = await call_next(request)
        # BUG: ctx.get() below returns "middleware_init", NOT "mutated_by_endpoint"!
        response.headers["x-ctx-after"] = ctx.get()
        return response
```

The pytest output below was captured by the fact-check run on 2026-11-29 from `labs/`, on CPython 3.14.6 (uv) under macOS 27.3 (Darwin 27.3.0 arm64, Apple M3 Pro):

```text
$ uv run --frozen pytest tests/f25_interview_drills_and_design_reviews/test_predict_the_output_fastapi_dependencies_yield_scopes_and_starlette_middleware.py -q
...............                                                          [100%]
15 passed in 0.57s
```

## Pitfalls

> [!warning] Database Connection Leak via Naked Yield Teardown
> Trigger: Writing a database session dependency with statements after `yield` outside of a `try...finally` block (`session = Session(); yield session; session.close()`).
> Symptom: Whenever an exception is thrown into the generator at `yield` (an endpoint error or an inner dependency's teardown failure, Drill 8), `session.close()` is skipped; repeated under load this exhausts the SQLAlchemy pool, reported as `QueuePool limit of size 5 overflow 10 reached` with the defaults `pool_size=5`, `max_overflow=10` `(sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, QueuePool)`.
> Fix: Enforce `try...finally` around every generator `yield` statement without exception, or use the session as a context manager (`with Session() as session: yield session`).
> Evidence: the SQLAlchemy error reference for `QueuePool limit of size <x> overflow <y> reached` names this cause, a session that is never closed, and prescribes `.close()` or a `with:` block (https://sqlalche.me/e/20/3o7r).
> A real report of pool exhaustion from yield-based session dependencies is fastapi/fastapi issue 3205 (2021-05-10, closed), which showed a small pool deadlocking under concurrent requests; its mechanism is pool size against the thread pool, not a skipped `close()`, so it motivates the pool limit rather than proving the naked-yield case.
> No public postmortem for the naked-yield case itself was found; the skipped teardown is asserted by the lab (Drill 8).

> [!warning] ContextVar Loss in Distributed Tracing and Tenant Isolation
> Trigger: Using `BaseHTTPMiddleware` to extract `X-Trace-ID` or `X-Tenant-ID` headers and expecting endpoint mutations to reflect in response headers after `call_next`.
> Symptom: Downstream log aggregators and response headers exhibit missing or stale correlation IDs, breaking distributed tracing spans and multi-tenant routing.
> Evidence: the Starlette maintainers proposed deprecating `BaseHTTPMiddleware` over these limitations (Kludex/starlette issue 1678, 2022-06-09), and merged a documentation clarification about `contextvars` and later middleware in pull request 2943 (2025-09-06).
> Fix: Eliminate `BaseHTTPMiddleware` in favor of pure ASGI middleware classes wrapping `send` directly; the Starlette 1.10.0 middleware documentation lists the `contextvars` limitation and gives the same remedy ("To overcome these limitations, use pure ASGI middleware").
> Trade-off: pure ASGI middleware must handle the raw message protocol itself (`http.response.start`, `more_body`, non-`http` scopes), which `BaseHTTPMiddleware` hides.

> [!warning] BackgroundTasks Querying Injected Database Sessions
> Trigger: Injecting a database session via `Depends(get_db)` and passing that session instance into `background_tasks.add_task(worker, session)`.
> Symptom: If `get_db` uses `scope="function"`, its teardown has already run `session.close()` before the background task executes (Drill 9).
> In SQLAlchemy 2.1.8 `close_resets_only` defaults to `True`, so the closed `Session` is silently reusable: the task opens a new connection outside the request's transaction, and ORM objects loaded during the request were expunged by `close()`, so their unloaded attributes raise `DetachedInstanceError` `(sqlalchemy 2.1.8 sqlalchemy/orm/session.py, Session.__init__)`.
> Fix: Pass primary keys or scalar IDs to `BackgroundTasks`, and construct a dedicated, isolated database session inside the background worker coroutine.

> [!warning] Accidental 200 OK from Returned HTTPException
> Trigger: Accidentally writing `return HTTPException(...)` instead of `raise HTTPException(...)` inside an endpoint handler when `response_model=None` is active.
> Symptom: Clients receive an HTTP `200 OK` status code containing serialized exception attributes in the JSON body, causing frontend clients to assume successful mutations.
> Fix: Enable static type analysis with strict return type annotations and configure lint rules checking for returned exception instances.
> Evidence: no public incident report was found; the status code and body are asserted by the lab (Drill 13).

## Security and robustness

From an API security perspective (OWASP API Security Top 10 2023), dependency resolution and middleware boundaries create distinct attack surfaces:

1. API3:2023 Broken Object Property Level Authorization (BOPLA) and Response Model Leakage:
When an endpoint returns a raw Starlette `Response`, or the route has no response model (`response_model=None`, or no return annotation), FastAPI skips response model filtering.
If the database entity contains hashed passwords, internal tenant identifiers, or billing tokens, they are serialized directly to the client without filtering.
Enforce explicit Pydantic return types and audit endpoints returning raw responses.

2. API8:2023 Security Misconfiguration via a 204 Body:
Returning a raw `Response(content=..., status_code=204)` hands body bytes to the server in an `http.response.body` message with no `Content-Length` (Drill 12).
RFC 9112 Section 6.3 rule 1 makes any 204 end at the first empty line, so if a server or proxy did write those bytes onto a persistent connection, the client or proxy would parse them as the start of the next response, a response desynchronization.
The three servers probed on 2026-11-29 did not write them: Uvicorn 0.54.0 raised after the headers and closed the connection, dropping any pipelined request, while Hypercorn 0.18.0 and Granian 2.8.7 dropped the body and kept the connection (Portability).
The practical risks are therefore error-log noise and dropped pipelined requests on Uvicorn, and a silent contract violation on the others; a custom ASGI server or proxy that forwards the ASGI body bytes verbatim was not probed and could behave differently.

3. API4:2023 Unrestricted Resource Consumption via Synchronous Dependencies:
Synchronous endpoints and synchronous dependencies declared without `async def` run in AnyIO's default thread limiter, 40 tokens by default (Numbers and limits).
An attacker who holds 40 slow synchronous calls in flight (blocking file reads, blocking outbound HTTP) makes every other synchronous endpoint and dependency in the process queue for a token, while `async def` paths on the event loop keep running.
Defense: keep blocking I/O out of request paths, bound outbound timeouts, and raise the limiter only together with the database pool size it would otherwise overrun.

4. Authorization confusion via Shared Cached Security Dependencies:
`Security(dep, scopes=[...])` partitions the cache by scope set (Drill 4), but a permission requirement expressed any other way (a flag checked by the consumer, a wrapper that calls the same callable) does not change the cache key.
In composite endpoints, every consumer of the same callable then receives the first solved value for the request, so a check that should have run with stricter inputs never runs; express elevated requirements as scopes, or use `use_cache=False` on the consumer that needs a fresh evaluation.

## The principal's view

At staff and principal level, framework selection and middleware architecture are operational decisions with long-term reliability consequences.
FastAPI's dependency injection gives high developer velocity for standard CRUD services, but its implicit lifecycle rules (cache keys, two exit stacks, middleware task boundaries) are easy to get wrong at scale.

1. Banning BaseHTTPMiddleware Across Services:
`BaseHTTPMiddleware` is the wrong default for cross-cutting concerns in high-throughput services.
It runs the downstream app in a separate task with an unbuffered memory stream, which hides downstream `ContextVar` changes (documented by Starlette) and cost 9.6x a no-middleware baseline for a trivial in-process handler in the measurement in Numbers and limits.
Principal engineers should establish lint rules and architecture guardrails mandating pure ASGI middleware for cross-cutting concerns (authentication, tracing, rate limiting, and metrics).
Trade-off: pure ASGI middleware is harder to write and review, so the organization needs a small vetted library of them rather than per-team implementations.

2. Mandating Explicit Scope Boundaries for Database Sessions:
A `scope="request"` yield dependency stays open until `await response(...)` returns, and for a `StreamingResponse` that is after the last chunk is sent, so a slow client holds a pooled connection for the whole transfer.
Teams should commit and release database work before streaming starts, or use `scope="function"` dependencies, accepting that a function-scoped session can no longer be used by the streaming generator or by `BackgroundTasks` (Drill 9).

3. Framework Evolution and Alternatives:
When architectural requirements demand explicit execution lifecycles, evaluate Litestar or pure Starlette.
Litestar documents dependency declaration "on all layers of the application" (app, router, controller, and route handler), while pure Starlette has no dependency injection, so composition is explicit and every lifecycle is hand-written.

## Interview questions

> [!question] L5: What is the HTTP status code and response body when an endpoint executes `return HTTPException(status_code=401, detail="denied")` on a route with `response_model=None`?
>
> > [!success]- Answer
> > The endpoint returns an HTTP `200 OK` status code with JSON body `{"status_code": 401, "detail": "denied", "headers": null}`.
> > Because the exception was returned rather than raised, Starlette's exception middleware is never invoked.
> > FastAPI treats the returned exception instance as a regular object, serializing its attributes via `jsonable_encoder` under the route's default `200 OK` status.
> >
> > Follow-up: How do you prevent this bug using static analysis?

> [!question] L5: In a diamond dependency graph where route endpoint `ep` depends on `a` and `b`, and both depend on `base_dep` with default settings, how many times does `base_dep` execute?
>
> > [!success]- Answer
> > `base_dep` executes exactly once.
> > FastAPI's `Depends` defaults to `use_cache=True`.
> > During request evaluation, `solve_dependencies` caches the return value under the key `(base_dep, (), '')` and returns the cached result to the second branch.
> >
> > Follow-up: What happens if `base_dep` is wrapped in a lambda?

> [!question] L6: Predict the output on asymmetric cache pollution
> Given dependency `base` tracked by a counter, Branch A declares `Depends(base, use_cache=False)` and Branch B declares `Depends(base, use_cache=True)`.
> How many times does `base` run, and what happens if parameter order is reversed?
>
> > [!success]- Answer
> > When Branch A (`use_cache=False`) runs first, `base` executes once.
> > Branch A's execution unconditionally populates `dependency_cache[key]`, so Branch B (`use_cache=True`) hits the populated cache and skips execution.
> > If parameter order is reversed so Branch B (`use_cache=True`) runs first, `base` executes and caches.
> > Branch A (`use_cache=False`) then runs and ignores the cache, executing `base` a second time for a total of two executions.
> >
> > Follow-up: Why does FastAPI populate `dependency_cache` even when `use_cache=False`?

> [!question] L6: Why does an exception raised in the teardown of a `scope="request"` yield dependency escape as an unhandled `RuntimeError: Caught handled exception, but response already started`?
>
> > [!success]- Answer
> > `scope="request"` dependencies unwind inside `fastapi_inner_astack` after `await response(scope, receive, send)` has completed.
> > By the time the generator resumes and raises an exception, the `http.response.start` and final body messages have already been sent to the server.
> > Starlette's `wrap_app_handling_exceptions` finds the handler registered for the exception type, sees that `response_started` is `True`, and refuses to send a second response, raising `RuntimeError` from the original exception.
> > With no matching handler registered, the original exception propagates instead.
> >
> > Follow-up: How does changing the dependency scope to `scope="function"` alter this failure mode?

> [!question] L6: Explain why a `ContextVar` mutated inside an `async def` endpoint is not visible in `BaseHTTPMiddleware.dispatch` after `await call_next(request)`.
>
> > [!success]- Answer
> > `BaseHTTPMiddleware` delegates execution to downstream handlers inside an AnyIO task group using `task_group.start_soon(coro)`.
> > Under PEP 567, an asyncio Task runs in a copy of the context taken at creation (`contextvars.copy_context()`).
> > Mutations made inside the endpoint affect only the child task's context, leaving the parent middleware's context unchanged; Starlette's middleware documentation states this limitation.
> >
> > Follow-up: How does pure ASGI middleware solve this problem without task boundaries?

> [!question] L6: Debug this API background task session failure
> A background task scheduled via `background_tasks.add_task(worker, session, user)` raises `DetachedInstanceError` when it reads `user.orders`, and its writes are not part of the request's transaction.
> Diagnose the root cause.
>
> > [!success]- Answer
> > The injected session was declared with `scope="function"`, so its teardown ran `session.close()` after the endpoint returned and before `Response.__call__` ran the background task (Drill 9).
> > `close()` expunged every loaded object, so lazy loads on `user` fail, and with SQLAlchemy 2.1.8's default `close_resets_only=True` the session silently starts a new connection and transaction for the task's writes.
> > With `scope="request"` the session would still be open during the task, but background tasks still should not share request-bound sessions, because the response has already reported success.
> >
> > Follow-up: How should database access be structured inside background workers?

> [!question] L7+: How does the removal of the Global Interpreter Lock in CPython 3.14t/3.15t impact thread-safety in FastAPI dependency injection?
>
> > [!success]- Answer
> > Synchronous `def` endpoints and dependencies already run concurrently in AnyIO worker threads, so races on shared state exist with the GIL too; in free-threaded Python those threads also run Python bytecode in parallel, widening the race windows.
> > The per-request `dependency_cache` is not shared between requests, but module-level singletons and service objects injected into many requests are exposed to simultaneous writes.
> > Applications must add explicit locks or immutable state, or move the work to `async def` endpoints on the event loop, accepting that blocking calls there stall every request on the loop.
> > This answer follows from the threading model and was not run on a free-threaded build in this lab.
> >
> > Follow-up: Does `async def` guarantee thread-safety in free-threaded runtimes?

> [!question] L7+: How would you architect a resilient streaming API in FastAPI that processes a large database cursor without holding open connection pool slots or leaking resources on client disconnect?
>
> > [!success]- Answer
> > The architecture must decouple database consumption from network transmission.
> > Fetch rows in bounded memory batches or offload to an in-memory queue, committing and releasing the database connection immediately.
> > Yield bytes to `StreamingResponse` using an async generator that monitors client cancellation via `request.is_disconnected()`.
> > Wrap the streaming generator in strict `try...finally` blocks to guarantee cursor cleanup.
> >
> > Follow-up: What occurs if an unhandled exception is raised midway through an HTTP/2 streaming chunk?

## Related

Prerequisites: [[Predict-the-Output-Pydantic-v2-Coercion-Validators-and-Serialization-Edge-Cases]]

Next: [[Predict-the-Output-Asyncio-TaskGroups-Cancellation-and-SQLAlchemy-Sessions]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/04-FastAPI]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/17-Concurrency-in-Web-Services-and-Coding]], [[What-Happens-When-a-Client-Calls-Your-FastAPI-Endpoint-End-to-End]], [[Debug-This-API-Production-Incident-Exercises-in-FastAPI-and-SQLAlchemy]]

- Lab: `labs/tests/f25_interview_drills_and_design_reviews/test_predict_the_output_fastapi_dependencies_yield_scopes_and_starlette_middleware.py`

## Further reading

- IETF RFC 9110 (HTTP Semantics): Section 15.3.5 says a 204 response cannot contain content, Section 8.6 forbids `Content-Length` on it, and Section 15.4.8 defines 307.
- IETF RFC 9112 (HTTP/1.1): Section 6.3 details message framing and length rules across persistent connection pipelines.
- Python PEP 567 (Context Variables): Specification of asynchronous execution context propagation and task boundary semantics.
- FastAPI documentation, "Dependencies with yield": states that exit code after `yield` runs after the response is sent and introduces `scope="function"`.
- FastAPI GitHub Repository (Release 0.162.0): Source implementation of `solve_dependencies` and the dual `AsyncExitStack` architecture.
- Starlette GitHub Repository (Release 1.10.0): Core implementation of `BaseHTTPMiddleware`, `ExceptionMiddleware`, and ASGI response streaming.
- IETF RFC 9113 (HTTP/2) Section 8.1.1 and RFC 9114 (HTTP/3) Section 4.1.2: how malformed responses, including content on no-content responses, are treated per protocol.
- Starlette 1.10.0 `docs/middleware.md`: the maintainers' statement of the `BaseHTTPMiddleware` `contextvars` limitation and the pure ASGI remedy.
- SQLAlchemy 2.0 error reference, `QueuePool limit of size <x> overflow <y> reached`: the maintainers' account of unclosed sessions exhausting the pool.
- GitHub advisory GHSA-74m5-2c7w-9w3x (CVE-2023-30798): the multipart denial of service that introduced Starlette's `max_fields` and `max_files` limits in 0.25.0.
