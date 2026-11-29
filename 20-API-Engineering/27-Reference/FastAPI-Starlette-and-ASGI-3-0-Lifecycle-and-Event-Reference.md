---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/django/asgiref/3.13.0/specs/asgi.rst"
  - "https://raw.githubusercontent.com/django/asgiref/3.13.0/specs/www.rst"
  - "https://raw.githubusercontent.com/django/asgiref/3.13.0/specs/lifespan.rst"
  - "https://raw.githubusercontent.com/django/asgiref/3.13.0/specs/tls.rst"
  - "https://raw.githubusercontent.com/django/asgiref/3.13.0/docs/extensions.rst"
  - "https://www.rfc-editor.org/rfc/rfc6455.txt"
  - "https://www.rfc-editor.org/rfc/rfc8297.txt"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://www.rfc-editor.org/rfc/rfc9112.txt"
  - "https://www.rfc-editor.org/rfc/rfc9113.txt"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-24762"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-47874"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2025-62727"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2023-29159"
  - "https://github.com/Kludex/starlette/pull/3117"
  - "https://github.com/Kludex/starlette/tree/1.10.0"
  - "https://github.com/fastapi/fastapi/tree/0.162.0"
---

# FastAPI (0.162.0), Starlette (1.10.0), and ASGI 3.0 Event Dictionary, Parameter Annotation, and Dependency Scope Reference

> [!summary] Claim
> An ASGI app is one `async def app(scope, receive, send)` that exchanges plain dictionaries with the server, Starlette 1.10.0 maps those dictionaries to `Request`, `Response`, `WebSocket`, and `Router.lifespan`, and FastAPI 0.162.0 adds exactly three things on top - parameter classification from annotations, a dependency solver, and three nested `AsyncExitStack` objects that decide when `yield` cleanup runs relative to the response.

Part of [Reference](README.md) in [API Engineering](../README.md).

Versions and dates: every behavior below is for `fastapi==0.162.0`, `starlette==1.10.0`, `uvicorn==0.54.0`, `hypercorn==0.18.0`, `granian==2.8.7`, and the ASGI specs from the `asgiref` 3.13.0 tag (as of 2026-11).
"Source" citations name the installed package at that release and the symbol, for example `(starlette 1.10.0 starlette/routing.py, Router.lifespan)`.

## TL;DR

- Mechanism: the server calls `app(scope, receive, send)` once per connection scope (`lifespan`, `http`, `websocket`), the app `await`s event dicts from `receive` and `send`s event dicts back, and every event is a dict whose `type` is `protocol.message_type`.
- Contract rule: unknown extra keys should not raise, missing required keys and wrong Python types should raise (the spec says "should", not "must"), and a `send` after the peer left should raise an `OSError` subclass from spec 2.4 on - but `asgi["spec_version"]` tells you which of those a given server promises.
- Trap: FastAPI `yield` dependencies default to `scope="request"`, so their cleanup runs after the response is sent, and a `yield` dependency without `try/finally` skips its cleanup entirely when the endpoint raises.
- Portability fact: the same app sees `spec_version` `"2.3"` and no extensions on uvicorn HTTP/1.1, `"2.1"` on Hypercorn, and pathsend plus the WebSocket denial extension on Granian, so extension use must be conditional on `scope["extensions"]`.
- Do not use this note as a substitute for the per-mechanism notes it indexes; use it to look up a key, a default, a marker, or an ordering, then follow the link for the why.

## Mental model

```mermaid
sequenceDiagram
    participant S as Server<br/>(uvicorn)
    participant M as Middleware stack<br/>(ServerError, ExceptionTelemetry, user, Exception, AsyncExitStackMiddleware)
    participant R as APIRoute<br/>request_response
    participant D as Dependencies<br/>and endpoint
    S->>M: lifespan.startup (once per loop)
    M-->>S: lifespan.startup.complete
    S->>M: scope type=http, then http.request
    M->>R: scope["fastapi_middleware_astack"] set
    R->>R: open request stack then function stack
    R->>D: solve_dependencies then endpoint
    D-->>R: function-scope yield deps exit here
    R-->>S: http.response.start, http.response.body
    R->>R: request stack exits (request-scope cleanup)
    S->>M: http.disconnect on any later receive
    S->>M: lifespan.shutdown
    M-->>S: lifespan.shutdown.complete
```

The server owns the sockets and calls the app once per connection scope: one `lifespan` scope per event loop, one `http` scope per request, one `websocket` scope per socket.
Inside the app, Starlette wraps the router in `ServerErrorMiddleware` (outermost) and `ExceptionMiddleware` (innermost), and FastAPI adds `AsyncExitStackMiddleware` inside both.
The route handler opens two nested exit stacks, so a `scope="function"` dependency exits after the endpoint returns but before the first response event is sent, and a `scope="request"` dependency exits only after the response has been sent.
Receive after the response completes yields `http.disconnect`, which is how a long-running handler learns the client left.

## How it works

### 1. The ASGI 3.0 application contract

(asgiref 3.13.0 specs/asgi.rst, "Applications", "Events", "Error Handling", "Extensions")

- An application is a single awaitable `application(scope, receive, send)`.
  The two-callable form (`application(scope)` returning `instance(receive, send)`) is the retired ASGI 2.0 "Legacy Applications" style.
- `scope` is a `dict` with at least `type`; `scope["asgi"]["version"]` defaults to `"2.0"` when absent, and `scope["asgi"]["spec_version"]` versions each sub-spec independently.
- Event `type` strings are `protocol.message_type`, where `protocol` matches the scope type (`http.request`, `websocket.send`).
- Events may carry only `bytes`, `str`, `int` within signed 64-bit range, `float` within IEEE 754 double range with no `NaN` or infinities, `list` (tuples encoded as lists), `dict` with `str` keys, `bool`, and `None`.
  The lab encodes this as `is_wire_serializable`.
- Error rules: a server receiving an invalid event from `send` should raise from `send`; an app receiving an invalid event from `receive` should raise; extra keys should not raise.
  Messages sent after the connection closed are generally not errors; if no error is specified, `send` acts as a no-op.
- Middleware should copy `scope` before mutating it and should not keep a reference to mutate later.
- An application should actively reject protocols it does not understand with an exception of any type, otherwise a server waiting on lifespan can hang waiting for a startup reply.
- Extensions are a `dict` under `scope["extensions"]` keyed by name; a present key means the server accepts that extra event type or scope data, and the value is a `dict` (often empty).

### 2. Scope key reference

HTTP connection scope (specs/www.rst version 2.5, "HTTP Connection Scope"):

| Key | Type | Default if absent | Notes |
|---|---|---|---|
| `type` | `str` | required | `"http"` |
| `asgi["version"]` | `str` | `"2.0"` per asgi.rst | `"3.0"` for single-callable apps |
| `asgi["spec_version"]` | `str` | `"2.0"` | HTTP sub-spec version the server understands |
| `http_version` | `str` | required | one of `"1.0"`, `"1.1"`, `"2"`, `"3"` |
| `method` | `str` | required | uppercased |
| `scheme` | `str` | `"http"` | must not be empty |
| `path` | `str` | required | request target without query, percent-decoded and UTF-8 decoded |
| `raw_path` | `bytes` | `None` | original bytes; some servers cannot provide it |
| `query_string` | `bytes` | required | percent-encoded, no leading `?` |
| `root_path` | `str` | `""` | WSGI `SCRIPT_NAME` equivalent |
| `headers` | iterable of `[bytes, bytes]` | required | order preserved, duplicates preserved, pseudo headers removed, `:authority` becomes `host` at the start |
| `client` | `[str, int]` | `None` | remote address |
| `server` | `[str, int or None]` or `[path, None]` | `None` | listening address; `None` port allowed since spec 2.2 |
| `state` | `dict` | absent means no support | shallow copy of the lifespan namespace |
| `extensions` | `dict` | absent | named optional features |

WebSocket connection scope (specs/www.rst "Websocket Connection Scope"): same keys as HTTP except `type` is `"websocket"`, there is no `method`, `scheme` defaults to `"ws"`, `http_version` defaults to `"1.1"` and is one of `"1.1"`, `"2"`, `"3"`, `query_string` may be missing or `None` and then means empty, and `subprotocols` (list of `str`, default empty) is added.
The spec text for the WebSocket `asgi["spec_version"]` bullet still lists only `"2.0"` through `"2.3"` while the version history runs to `2.5`; treat the version-history list as authoritative.

Lifespan scope (specs/lifespan.rst version 2.0): `type` `"lifespan"`, `asgi["version"]`, `asgi["spec_version"]` (default `"1.0"` if missing), and optional `state`, an empty `dict` the app fills.

TLS extension (specs/tls.rst version 0.3, dated 2026-09-15): present only on TLS connections, as `scope["extensions"]["tls"]` with `spec_version` (`"0.3"`, assume `"0.2"` if missing) and `client_cert_chain` (PEM strings, first is the client certificate, empty iterable if none or if TLS terminates at a proxy).
Version 0.3 removed every earlier field except `client_cert_chain`, so code written against 0.2 that read any other field must be re-checked.

Keys Starlette 1.10.0 adds to the scope while handling a request (source: `starlette/applications.py` `Starlette.__call__`, `starlette/routing.py` `Router.app`, `Route.matches`, `Mount.matches`, `starlette/middleware/exceptions.py`):

| Key | Set by | Meaning |
|---|---|---|
| `app` | `Starlette.__call__` | the application object |
| `router` | `Router.app` (only if absent) | the outermost router |
| `route` | `Router.app` | the matched `BaseRoute` |
| `endpoint` | `Route.matches` and `WebSocketRoute.matches` child scope (`Mount.matches` and `Host.matches` set the mounted app) | the endpoint callable |
| `path_params` | route `matches` | matched path parameters, merged with a parent mount's |
| `starlette.exception_handlers` | `ExceptionMiddleware` | `(exception_handlers, status_handlers)` consumed by `wrap_app_handling_exceptions` |
| `starlette.max_body_size` | `RequestBodyLimitResponder.__call__` (`starlette/middleware/body_limit.py`, `MAX_BODY_SIZE_SCOPE_KEY`) | the active body limit |
| `fastapi_middleware_astack`, `fastapi_inner_astack`, `fastapi_function_astack` | FastAPI | the three exit stacks (section 7) |

### 3. Event dictionary reference

Direction is from the application: `receive` events arrive from the server, `send` events go to it.
Optional keys show their documented default.
The lab table `EVENTS` in `event_schemas.py` transcribes this and `validate_event` enforces it.

Lifespan (specs/lifespan.rst):

| Event | Dir | Keys | Starlette 1.10.0 behavior |
|---|---|---|---|
| `lifespan.startup` | receive | none | `Router.lifespan` first `await receive()` ignores the payload |
| `lifespan.startup.complete` | send | none | sent inside the `async with lifespan_context` block |
| `lifespan.startup.failed` | send | `message` `str`, default `""` | sent with `traceback.format_exc()` text, then the exception is re-raised |
| `lifespan.shutdown` | receive | none | second `await receive()` inside the block |
| `lifespan.shutdown.complete` | send | none | sent after the context manager exits cleanly |
| `lifespan.shutdown.failed` | send | `message` `str`, default `""` | sent when the exception happens after `started = True` |

HTTP (specs/www.rst version 2.5):

| Event | Dir | Keys | Notes |
|---|---|---|---|
| `http.request` | receive | `body` `bytes` default `b""`, `more_body` `bool` default `False` | chunked transfer coding is decoded by the server; also the trigger to run request code |
| `http.response.start` | send | `status` `int` required, `headers` iterable default empty, `trailers` `bool` default `False` | header names must be lowercase; a `Transfer-Encoding` header is ignored by the server; servers need not flush until the first body event |
| `http.response.body` | send | `body` `bytes` default `b""`, `more_body` `bool` default `False` | server must flush before `send` returns; `more_body=False` completes the response unless trailers are expected |
| `http.disconnect` | receive | none | returned from `receive` after the response was sent or the connection closed |

WebSocket (specs/www.rst version 2.5):

| Event | Dir | Keys | Notes |
|---|---|---|---|
| `websocket.connect` | receive | none | must be answered with accept or close before the handshake completes |
| `websocket.accept` | send | `subprotocol` `str` default `None`, `headers` default empty (spec 2.1) | `headers` must not contain `sec-websocket-protocol` |
| `websocket.receive` | receive | `bytes`, `text` (each default `None`) | exactly one is non-`None` |
| `websocket.send` | send | `bytes`, `text` (each default `None`) | exactly one is non-`None` |
| `websocket.disconnect` | receive | `code` `int`, `reason` `str` default `""` (spec 2.5) | `code` is `1005` if the frame carried none |
| `websocket.close` | send | `code` `int` default `1000`, `reason` `str` default `""` (spec 2.3) | before accept the server must answer HTTP `403` and not complete the handshake |

Extension events (docs/extensions.rst), all `send` unless noted:

| Extension key | Event | Keys | Condition |
|---|---|---|---|
| `websocket.http.response` | `websocket.http.response.start` and `websocket.http.response.body` | like `http.response.start` and `http.response.body` | only after `websocket.connect`, then the server closes |
| `http.response.push` | `http.response.push` | `path` `str`, `headers` | after Response Start, before the final body |
| `http.response.zerocopysend` | `http.response.zerocopysend` | `file`, `offset`, `count`, `more_body` | mixable with body events; the app closes the descriptor |
| `http.response.pathsend` | `http.response.pathsend` | `path` `str` | once per response, not mixable with body events; app sends `Content-Length` |
| `http.response.early_hint` | `http.response.early_hint` | `links` iterable of `bytes` | before Response Start, any number of times; server may drop it |
| `http.response.trailers` | `http.response.trailers` | `headers`, `more_trailers` default `False` | app sets `trailers: True` in Response Start; server sends them only if the request had `TE: trailers` |
| `http.response.debug` | `http.response.debug` | `info` `dict` | once, before Response Start; for tests, servers should not implement it |

Who emits or consumes each in Starlette 1.10.0 and FastAPI 0.162.0 (read from source, plus the lab where noted):

- `http.request`: `Request.stream` (`starlette/requests.py`) yields each non-empty `body` chunk as it arrives until `more_body` is false, then yields a final `b""` (`Request.body` does the concatenation); `RequestBodyLimitResponder.receive_with_limit` (`starlette/middleware/body_limit.py`) counts bytes.
- `http.disconnect`: `Request.stream` raises `ClientDisconnect`; `Request.is_disconnected` polls `receive` under a cancelled `anyio.CancelScope` so it never blocks; `StreamingResponse.listen_for_disconnect` and `FileResponse.__call__` race on it for spec versions below 2.4 (`FileResponse` skips the race for `HEAD` and for pathsend) (lab: `test_spec_version_below_2_4_starts_a_disconnect_listener`).
- `http.response.start` and `http.response.body`: `Response.__call__` sends exactly one of each; `StreamingResponse.stream_response` sends start, then one body per chunk with `more_body: True`, then `b""` with `more_body: False` (lab: `test_streaming_response_framing_is_start_chunks_then_empty_final_body`).
- `http.response.pathsend`: `FileResponse` when `"http.response.pathsend"` is in `scope["extensions"]` and the response is the whole file (a satisfiable `Range` request sets `send_pathsend = False` and falls back to body events) (lab: `test_pathsend_is_used_only_when_the_server_advertises_it`); `GZipMiddleware` passes it through uncompressed.
- `http.response.early_hint`: `Request.send_early_hints` only when the extension is advertised (lab: `test_early_hints_are_sent_only_when_the_server_advertises_them`); `BaseHTTPMiddleware` forwards it.
- `http.response.push`: `Request.send_push_promise`, copying `accept`, `accept-encoding`, `accept-language`, `cache-control`, and `user-agent` from the request (`SERVER_PUSH_HEADERS_TO_COPY`).
- `http.response.debug`: `_TemplateResponse.__call__` in `starlette/templating.py` when advertised; `BaseHTTPMiddleware` captures its `info` and re-sends it just before its own `http.response.start` (`starlette/middleware/base.py`, `_StreamingResponse.__call__`).
- `http.response.trailers`: not emitted by Starlette; `GZipMiddleware` forwards it; `BaseHTTPMiddleware` drops it silently, because `_StreamingResponse` re-sends `http.response.start` without the `trailers` key and `body_stream` stops at the final body event, so the app's later trailers `send` lands on a closed stream and is discarded (scratch probe on CPython 3.14.6: the server saw `http.response.start`, `http.response.body`, `http.response.body`, no trailers, no error).
- `http.response.zerocopysend`: no occurrence in `starlette/` or `fastapi/` at these releases.
- `websocket.*`: the `WebSocket` class state machine in `starlette/websockets.py` (section 5).
- FastAPI-specific: `fastapi/telemetry/_runtime.py` `lifespan` wraps the lifespan `receive` and `send`, and `fastapi/telemetry/_asgi.py` watches `http.response.start`, `http.response.body`, `http.response.trailers`, `http.response.pathsend`, and `http.disconnect` when native telemetry is enabled.

### 4. Lifecycle contracts and failure semantics

HTTP request cycle (www.rst "Disconnect - receive event", "Disconnected Client - send exception"):

- Spec 2.4 says `send` on a closed connection should raise a server-specific `OSError` subclass; before 2.4 it is a silent no-op.
- uvicorn 0.54.0 `h11_impl.py` `send` returns silently when `self.disconnected`, and advertises `spec_version` `"2.3"`, which is consistent: it does not promise the 2.4 behavior.
- Starlette gates on the advertised version: `StreamingResponse.__call__` parses `scope["asgi"]["spec_version"]`, and at `>= (2, 4)` it just awaits `stream_response` and converts `OSError` into `ClientDisconnect`; below that it runs `stream_response` and `listen_for_disconnect` in a collapsing task group (lab: `test_spec_2_4_send_oserror_becomes_client_disconnect`).
- After the response completes, uvicorn's `receive` returns `{"type": "http.disconnect"}` (`h11_impl.py`, `RequestResponseCycle.receive`), which is what ends the listener.
- A handled exception after `http.response.start` cannot become an error response: `wrap_app_handling_exceptions` raises `RuntimeError("Caught handled exception, but response already started.")` chained from the original (lab: `test_handled_exception_after_response_start_is_a_runtime_error`).
  `ServerErrorMiddleware` sends its 500 only if the response has not started, and always re-raises so the server can log.

WebSocket state machine (`starlette/websockets.py`, `WebSocket.receive` and `WebSocket.send`):

```mermaid
stateDiagram-v2
    [*] --> CONNECTING
    CONNECTING --> CONNECTED: accept
    CONNECTING --> DISCONNECTED: close before accept
    CONNECTING --> RESPONSE: websocket.http.response.start
    CONNECTED --> DISCONNECTED: close or OSError (code 1006)
    RESPONSE --> DISCONNECTED: body with more_body false
    DISCONNECTED --> [*]
```

- `client_state` and `application_state` are separate `WebSocketState` values, each `CONNECTING`, `CONNECTED`, `DISCONNECTED`, or `RESPONSE`.
- In `CONNECTING` the only legal sends are `websocket.accept`, `websocket.close`, and `websocket.http.response.start`; anything else raises `RuntimeError` (lab: `test_websocket_send_before_accept_is_rejected_by_the_state_machine`).
- `send_denial_response` needs `"websocket.http.response"` in `scope["extensions"]`, otherwise `RuntimeError` (lab: `test_denial_response_needs_the_websocket_http_response_extension`).
- A send that raises `OSError` while `CONNECTED` becomes `WebSocketDisconnect(code=1006)`; `1006` and `1005` are reserved values that must not be put in a Close frame, they only describe an abnormal close and a close with no status code (RFC 6455 Section 7.4.1, Section 7.1.5).
- An unmatched WebSocket path is `Router.not_found`, which sends `websocket.close` with the default code `1000`, which the server turns into HTTP `403` (lab: `test_unmatched_websocket_path_is_a_close_before_accept`).

Lifespan (`starlette/routing.py`, `Router.lifespan`; specs/lifespan.rst):

- Order: `await receive()` (startup), enter `lifespan_context`, merge the yielded mapping into `scope["state"]`, send `lifespan.startup.complete`, `await receive()` (shutdown), exit the context, send `lifespan.shutdown.complete`.
- Any `BaseException` sends `lifespan.startup.failed` (if not yet `started`) or `lifespan.shutdown.failed` (if started) with the formatted traceback, then re-raises (lab: `test_startup_failure_sends_failed_with_the_traceback_and_reraises`, `test_shutdown_failure_sends_shutdown_failed_after_startup_complete`).
- A lifespan that yields a non-`None` mapping against a server that gave no `scope["state"]` fails startup with `RuntimeError('The server does not support "state" in the lifespan scope.')` (lab: `test_yielding_state_needs_a_server_that_provides_scope_state`).
- Spec rule: if the app raises on the lifespan scope the server must continue without lifespan; uvicorn's `LifespanOn.main` implements this for `lifespan="auto"` and treats it as fatal for `lifespan="on"`.
- Per-request state is a shallow copy: uvicorn's HTTP implementations set `"state": self.app_state.copy()` (lab: `test_uvicorn_scope_values_and_per_request_state_copy`).
- Absent from Starlette 1.10.0: the `on_startup` and `on_shutdown` constructor arguments; FastAPI keeps `_DefaultLifespan`, `add_event_handler`, and the deprecated `on_event` for compatibility, and its source comment references Starlette PR 3117 (`fastapi/routing.py`, `_DefaultLifespan`, `APIRouter.on_event`).
- `APIRouter.include_router` merges the child's `lifespan_context` with `_merge_lifespan_context`: the parent enters first and exits last, and on a key collision the parent's yielded state wins because the merge is `{**nested, **original}` (lab: `test_fastapi_include_router_nests_lifespans_and_app_state_wins`).

### 5. Starlette 1.10.0 request path

`Starlette.build_middleware_stack` (`starlette/applications.py`) builds, outermost first: `ServerErrorMiddleware`, `RequestBodyLimitMiddleware` (only when `max_body_size` is set), the user middleware in list order, `ExceptionMiddleware`, then the `Router`.
The router matches routes in order; a `Match.FULL` wins immediately, the first `Match.PARTIAL` (method mismatch) is remembered and used for `405`, and with `redirect_slashes` a trailing-slash toggle that would match returns a `307` redirect.
`request_response` wraps an endpoint into an ASGI app: it builds `Request(scope, receive, send)`, runs a sync endpoint through `run_in_threadpool`, and passes exceptions through `wrap_app_handling_exceptions`.

`RequestBodyLimitMiddleware` (`starlette/middleware/body_limit.py`, keyword-only constructor argument `max_body_size` on `Starlette`, `Router`, `Route`, and `Mount`):

- If `Content-Length` is a valid integer above the limit, the first `receive()` raises `_RequestBodyTooLarge`, converted to `413` with body `Content Too Large`, before any request body was read (lab: `test_max_body_size_rejects_by_content_length_and_by_running_total`).
- Otherwise it sums `len(body)` over `http.request` messages and raises when the running total exceeds the limit; exactly the limit passes.
- If the app already started its response, the error is re-raised instead of replaced; if the declared length is over the limit and the app responds without reading, `send_with_limit` replaces the response with the `413`.
- `413` is "Content Too Large" (RFC 9110 Section 15.5.14).

Form parsing (`Request._get_form`, `starlette/requests.py`): defaults `max_files=1000`, `max_fields=1000`, `max_part_size=1024 * 1024`; a `MultiPartException` becomes `HTTPException(400)` when running inside an app; parsing needs `python-multipart`.

### 6. FastAPI 0.162.0 request path

`FastAPI.build_middleware_stack` (`fastapi/applications.py`): `ServerErrorMiddleware`, `ExceptionTelemetryMiddleware`, user middleware, `ExceptionMiddleware`, then `AsyncExitStackMiddleware`, then the router.
There is no `RequestBodyLimitMiddleware` in this stack and no `max_body_size` anywhere in `fastapi/` 0.162.0: `FastAPI(max_body_size=10)` raises `TypeError`, so a FastAPI app adds the limit as user middleware, `FastAPI(middleware=[Middleware(RequestBodyLimitMiddleware, max_body_size=n)])`, which returned `413` `Content Too Large` for an oversized `Content-Length` in a scratch probe on CPython 3.14.6.
`AsyncExitStackMiddleware` puts an `AsyncExitStack` in `scope["fastapi_middleware_astack"]`; today it only closes uploaded files (`body.close` is pushed onto it by `get_request_handler`), and its position inside the user middleware keeps `contextvars` set there visible.
`FastAPI.__call__` also special-cases `scope["type"] == "lifespan"` to wrap `receive` and `send` for telemetry setup and flushing, and sets `scope["root_path"]` when `root_path` was passed to the constructor.

`fastapi/routing.py` `request_response` (the FastAPI copy):

1. `async with AsyncExitStack() as request_stack` -> `scope["fastapi_inner_astack"]`.
2. `async with AsyncExitStack() as function_stack` -> `scope["fastapi_function_astack"]`.
3. `response = await f(request)` runs `get_request_handler.app`, which reads the body, calls `solve_dependencies`, runs the endpoint, and builds a `Response`.
4. Leave the function stack: `scope="function"` dependencies exit here.
5. `await response(scope, receive, send)` sends the events.
6. Leave the request stack: `scope="request"` dependencies exit here.

If an exception propagates, both stacks unwind first and the exception then reaches `wrap_app_handling_exceptions`, which is why request-scope cleanup precedes an error response (lab: `test_request_scope_cleanup_runs_before_an_error_response_is_sent`).
The same code raises `FastAPIError("Response not awaited ...")` if a `yield` dependency swallowed the exception with a bare `except` and the response was never sent.

`get_request_handler.app` body handling: for a `Form` or `File` body it calls `request.form()` and registers `body.close` on the middleware stack; otherwise it reads `request.body()` and parses JSON only when the `Content-Type` is `application/json` or a `+json` subtype, or when it is missing and `strict_content_type` is false; a JSON syntax error becomes a `RequestValidationError` with type `json_invalid`; any other parse failure becomes `HTTPException(400, "There was an error parsing the body")`.

`solve_dependencies` (`fastapi/dependencies/utils.py`) order, for one `Dependant`:

1. For each sub-dependency in signature order, recursively solve it; if its result has validation errors, collect them and skip calling it.
2. Pick the result by cache: `use_cache` and key present -> reuse; generator or async generator -> enter on the request stack, or the function stack if `scope == "function"`; coroutine -> `await`; plain function -> `run_in_threadpool`.
3. Store the result in the per-request `dependency_cache` under the key if absent.
4. Then validate path, query, header, cookie parameters in that order, then body parameters.
5. Inject `Request`/`WebSocket`/`HTTPConnection`, `BackgroundTasks`, `Response`, and `SecurityScopes` by type.

Validation errors from all sources are collected and raised together as one `RequestValidationError` (HTTP `422`); the `loc` of each error starts with the source (`path`, `query`, `header`, `cookie`, `body`) (lab: `test_validation_failure_is_422_with_the_source_in_loc`).

Streaming endpoints (`get_request_handler`): an async or sync generator endpoint with `response_class=EventSourceResponse` is encoded as Server-Sent Events by `format_sse_event` (`fastapi/sse.py`), with `Cache-Control: no-cache`, `X-Accel-Buffering: no`, and a `: ping` comment after `_PING_INTERVAL = 15.0` seconds idle; with a JSON-lines stream it emits `application/jsonl`; otherwise a generator is a raw `StreamingResponse`.
The SSE producer context manager is entered on the request exit stack so its task group is cancelled by structured teardown after the response, not by generator finalization.

### 7. Parameter annotation reference

Markers (`fastapi/params.py`, exported from `fastapi/param_functions.py`):

| Marker | Class | Source of the value | Special options |
|---|---|---|---|
| `Path()` | `Path(Param)` `in_=path` | `request.path_params` | always required; a default is an assertion error |
| `Query()` | `Query(Param)` `in_=query` | `request.query_params` (`getlist` for sequences) | accepts a Pydantic model as a whole-query model |
| `Header()` | `Header(Param)` `in_=header` | `request.headers` | `convert_underscores` (default `True`) maps `user_agent` to `user-agent` |
| `Cookie()` | `Cookie(Param)` `in_=cookie` | `request.cookies` | none |
| `Body()` | `Body(FieldInfo)` | JSON body, `media_type="application/json"` | `embed` forces a `{"name": ...}` wrapper |
| `Form()` | `Form(Body)` | `application/x-www-form-urlencoded` | needs `python-multipart` |
| `File()` | `File(Form)` | `multipart/form-data` | `UploadFile` |
| `Depends()` | frozen dataclass | callable result | `use_cache=True`, `scope=None`, `"function"`, or `"request"` |
| `Security()` | `Depends` subclass | callable result | adds `scopes` for OAuth2 scope accumulation |

Inference when there is no marker (`analyze_param`, `fastapi/dependencies/utils.py`):

| Parameter | Classified as |
|---|---|
| name appears in the path template | `Path` (and the `Annotated` marker must be `Path`) |
| `UploadFile`, `UploadFile | None`, or a sequence of `UploadFile` | `File` |
| scalar type (`field_annotation_is_scalar`) | `Query` |
| anything else (a `BaseModel`, `dict`, nested type, and also a bare `list[str]`) | `Body` |
| type is `Request`, `WebSocket`, `HTTPConnection`, `Response`, `BackgroundTasks`, `SecurityScopes` | injected, not a field |

Rules enforced by assertions at route-definition time:

- Put the default after `=`, not inside `Annotated[..., Query(default=1)]`; that raises `AssertionError` "default value cannot be set in `Annotated`" (lab: `test_a_default_inside_annotated_is_rejected_at_decoration_time`).
- When several FastAPI markers appear in one `Annotated`, the last one wins.
- A path parameter cannot have a default; a `Depends` cannot be given both in `Annotated` and as the default value.
- A `Query` parameter must be scalar, a scalar sequence, or a `BaseModel`.
- A sequence of scalars is a query list only with an explicit marker, as in the lab's `tags: Annotated[list[str] | None, Query()]`; a bare `tags: list[str]` lands in `body_params` (scratch probe on CPython 3.14.6), because inference tests `field_annotation_is_scalar`, which a sequence fails.
- `Header(convert_underscores=False)` keeps `x_trace_id` literal, so a request header `x-trace-id` does not bind to it (lab: `test_hyphenated_header_does_not_bind_when_underscores_are_kept`).
- An optional-looking type does not make a parameter optional: `str | None` with no default is required but nullable; supply `= None`.

Compiled result for the lab route `POST /items/{item_id}` (captured by `param_table`, asserted in `test_param_table_is_the_frameworks_own_classification`):

| kind | name | alias | marker | required |
|---|---|---|---|---|
| path | `item_id` | `item_id` | `Path` | yes |
| query | `q` | `q` | `Query` | yes |
| query | `flag` | `flag` | `Query` | no |
| query | `tags` | `tags` | `Query` | no |
| query | `filters` (a `Query` model) | `filters` | `Query` | yes |
| header | `user_agent` | `user-agent` | `Header` | no |
| header | `x_trace_id` | `x_trace_id` | `Header` | no |
| cookie | `sid` | `sid` | `Cookie` | no |
| body | `item` (a `BaseModel`) | `item` | `Body` | no |
| body | `note` | `note` | `Body` | no |

`UploadFile`, `Annotated[list[UploadFile], File()]`, and `Annotated[str, Form()]` all land in `body_params` (lab: `test_upload_file_and_form_are_body_parameters`).
For the Pydantic validation side of these markers see [[Pydantic-v2-ConfigDict-Validators-Serializers-and-Types-Cheat-Sheet]]; for the compile step see [[APIRoute-Compilation-Signature-Inspection-and-Dependant-Construction]] and [[Request-Parameter-Validation-Path-Query-Header-Cookie-and-Body-Models]].

### 8. Dependency scope and cache reference

| Callable | Computed scope (`_get_computed_scope`) | Exit stack | Cleanup runs |
|---|---|---|---|
| plain function or coroutine | `None` | none | nothing to clean |
| generator or async generator, `scope=None` | `"request"` | `fastapi_inner_astack` | after the response was sent |
| generator or async generator, `scope="request"` | `"request"` | `fastapi_inner_astack` | after the response was sent |
| generator or async generator, `scope="function"` | `"function"` | `fastapi_function_astack` | after the endpoint returns, before `http.response.start` |

- Captured order for `GET /ok` with one dependency of each scope: `function:enter`, `request:enter`, `endpoint`, `function:exit`, `send:start`, `send:body`, `request:exit` (lab: `test_function_scope_exits_before_the_response_and_request_scope_after`).
- A request-scoped generator cannot depend on a `scope="function"` dependency: `get_dependant` raises `DependencyScopeError` when the route is defined (lab: `test_request_scoped_dependency_cannot_depend_on_a_function_scoped_one`).
- Cache key (`_get_cache_key`): `(call, sorted unique OAuth2 scopes if the tree uses scopes else (), computed scope or "")`, so the same generator used once as `scope="function"` and once as the default is two entries and is called twice, while two default uses share one (lab: `test_cache_key_includes_the_computed_scope`).
- `use_cache=False` bypasses the lookup but the first result is still stored if the key was empty; the lab shows `Depends(counter)` twice -> `{"a":1,"b":1}` and `use_cache=False` twice -> `{"a":2,"b":3}` (lab: `test_use_cache_dedupes_per_request_and_false_calls_every_time`).
- `dependency_overrides` rebuilds the `Dependant` for the replacement call with `get_dependant`, keeping the original `scope`.
- Callable classification (`_is_gen_callable`, `_is_async_gen_callable`, `_is_coroutine_callable`) is cached with `lru_cache(maxsize=4096)` keyed by object identity (`_CallIdentity`), and looks through `functools.partial`, `inspect.unwrap`, and `__call__`.
- A sync generator dependency runs through `contextmanager_in_threadpool`; a sync plain dependency runs through `run_in_threadpool`.

More on the cleanup timing and streaming traps: [[Yield-Dependencies-AsyncExitStack-Cleanup-Timing-and-Scope]], [[Yield-Dependencies-Inside-StreamingResponse-and-Resource-Lifecycle-Traps]], [[Dependency-Injection-Engine-DAG-Resolution-and-Use-Cache-Mechanics]].

### 9. What the scope looks like on each server

Measured on 2026-11-28 on Darwin 27.3.0 arm64 (macOS 27.3) with the pinned packages and CPython 3.14.6, probe app returning `scope["asgi"]`, `sorted(scope["extensions"])`, `scope["state"]`, and the lifespan scope's `asgi`; re-run by the verifier with `uvicorn --http h11`, `uvicorn --http httptools`, `hypercorn --bind`, and `granian --interface asgi` on 127.0.0.1, `curl --http1.1` and `curl --http2-prior-knowledge`, with identical results:

| Server | `asgi["spec_version"]` (HTTP) | `extensions` on HTTP/1.1 | `extensions` on HTTP/2 | Evidence |
|---|---|---|---|---|
| uvicorn 0.54.0 `h11` and `httptools` | `"2.3"` | none (key absent) | not applicable | lab test over loopback |
| uvicorn 0.54.0 `zttp` HTTP/2 | `"2.3"` | - | `http.response.early_hint`, `http.response.trailers` | source: `uvicorn/protocols/http/zttp_h2_impl.py` scope literal (line 204 and 216 of the pinned 0.54.0 file; the `zttp` package is not installed, so not run) |
| Hypercorn 0.18.0 | `"2.1"` | `{}` | `http.response.early_hint`, `http.response.push`, `http.response.trailers` | scratch probe with `curl --http2-prior-knowledge` and source `http_stream.py` |
| Granian 2.8.7 | `"2.3"` | `http.response.pathsend`, `websocket.http.response` | same, `http_version` `"2"` | scratch probe |

Lifespan scope: uvicorn reports `spec_version` `"2.0"` and provides `state` (`uvicorn/lifespan/on.py`, `LifespanOn.main`); Granian's `asgi.py` reports `"2.3"` for the lifespan scope literal; Hypercorn reports `"2.0"` in both workers (`hypercorn/asyncio/lifespan.py` and `hypercorn/trio/lifespan.py`); all three provided `state` in the probe.
On WebSocket scopes uvicorn 0.54.0 advertises `spec_version` `"2.4"` in all three implementations (`websockets_impl.py`, `websockets_sansio_impl.py`, `wsproto_impl.py`) and Hypercorn 0.18.0 advertises `"2.3"` plus `websocket.http.response` (`hypercorn/protocol/ws_stream.py`), so the HTTP and WebSocket version of one server can differ (read in the pinned 0.54.0 and 0.18.0 files above; not probed on a live socket).
Starlette treats a server with `spec_version` below `2.4` as one whose `send` does not raise on disconnect, so all three servers above take the listener path for `StreamingResponse` and `FileResponse`.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| ASGI core spec version | 3.0 (2019-03-20 in the header; the Version History lists 2019-03-04) | asgiref 3.13.0 `specs/asgi.rst` |
| HTTP and WebSocket sub-spec | 2.5 (2024-06-05) | `specs/www.rst` |
| Lifespan sub-spec | 2.0 (2019-03-20 in the header; the Version History lists 2019-03-04) | `specs/lifespan.rst` |
| TLS extension | 0.3 (2026-09-15) | `specs/tls.rst` |
| Event types in the lab table | 24 (6 lifespan, 4 HTTP, 6 WebSocket, 2 WebSocket denial, 6 other HTTP extensions) | `event_schemas.py`, asserted by `test_table_covers_exactly_the_canonical_event_types` |
| Events for a plain `Response` | 2 | lab, `test_plain_response_is_one_start_and_one_final_body` |
| Events for a `StreamingResponse` of n chunks | n + 2 | lab, 4 for 2 chunks |
| Integer range inside an event | signed 64-bit | `specs/asgi.rst` "Events" |
| WebSocket close code when none was sent | 1005 (reserved, never on the wire) | RFC 6455 Section 7.1.5, Section 7.4.1 |
| WebSocket abnormal close | 1006 (reserved, never on the wire) | RFC 6455 Section 7.4.1 |
| Starlette form limits | `max_files` 1000, `max_fields` 1000, `max_part_size` 1 MiB | starlette 1.10.0 `starlette/requests.py`, `Request.form` |
| Starlette body limit default | `None` (unlimited); FastAPI 0.162.0 has no such argument | `Starlette.__init__` `max_body_size` |
| SSE keep-alive | `: ping` every `_PING_INTERVAL = 15.0` s idle | fastapi 0.162.0 `fastapi/sse.py` |
| Callable classification cache | `lru_cache(maxsize=4096)` | `fastapi/dependencies/models.py`, `_CALLABLE_CLASSIFICATION_CACHE_SIZE` |
| Dependency exit stacks per request | 2 (`request`, `function`) plus 1 for files | `fastapi/routing.py`, `fastapi/middleware/asyncexitstack.py` |
| Lab suite size | 73 collected tests (39 functions), 2.49 s wall time | verifier run, `uv run --frozen pytest <test> -q -p no:cacheprovider` from `labs/`, CPython 3.14.6, Darwin 27.3.0 arm64 |

`(as of 2026-11)` all values above apply to the pinned releases only.

## Portability

CPython matrix, same test file, same pinned lock file (`uv run --frozen --offline --python <path> python -m pytest <test> -q -p no:cacheprovider`, Darwin 27.3.0 arm64, one venv per interpreter).
Only the workspace 3.14.6 row was re-run by the verifier; the other rows are the drafter's run on 2026-11-28, not re-run because the matrix legs are paused, and their wall times are omitted as unreproduced:

| Interpreter | Result | Note |
|---|---|---|
| CPython 3.12.13 | 73 passed (drafter) | the matrix names 3.12.16; 3.12.13 is what `uv` provides here |
| CPython 3.13.18 | 73 passed (drafter) | |
| CPython 3.14.10 | 73 passed (drafter) | |
| CPython 3.14.6 (workspace `.venv`) | 73 passed in 2.49 s (verifier) | |
| CPython 3.15.2 | 73 passed (drafter) | |
| CPython 3.15.0b3 free-threaded (`3.15t`) | 72 of 73 passed, then a segmentation fault on the 73rd test (drafter) | the matrix names 3.15.2t, which is not installed; this beta build could not install the full lock (`psycopg-binary` has no wheel for it), so a minimal venv with the same pins for the packages this test imports was used; the crash is in `uvicorn/protocols/http/httptools_impl.py` `data_received` during the `httptools` socket test, the `h11` test before it passed, and I did not investigate the cause |

Library and server cells:

| Dimension | Cell | Proof |
|---|---|---|
| Starlette 1.10.0 vs older | `on_startup` and `on_shutdown` are gone from `Starlette`; FastAPI re-implements them | source reading of both packages |
| Starlette `max_body_size` | exists at 1.10.0 on `Starlette`, `Router`, `Route`, and `Mount`; `FastAPI` 0.162.0 has no such parameter | source reading (`starlette/applications.py`, `starlette/routing.py`), lab test, `TypeError` probe |
| uvicorn 0.54.0 `h11`, `httptools` | spec 2.3, no extensions, per-request state copy | lab socket test, both parametrizations passed on 3.14.6 |
| Hypercorn 0.18.0, Granian 2.8.7 | table in section 9 | scratch probes re-run by the verifier, not gated by the lab |
| HTTP/1.1 | `http_version` `"1.1"` observed on all three servers | probes |
| HTTP/2 | `http_version` `"2"` observed on Hypercorn and Granian with prior knowledge; uvicorn needs the `zttp` protocol and `http2` setting (`uvicorn/config.py`, `Config.load`) | probes, source |
| HTTP/3 over QUIC | Hypercorn lists `"3"` in `TRAILERS_VERSIONS`, `PUSH_VERSIONS`, `EARLY_HINTS_VERSIONS` | `hypercorn/protocol/http_stream.py` 0.18.0 lines 34-36 and 104-111 add the three extensions whenever `event.http_version` is in the set; no QUIC listener was run |
| Alpine musl, Debian containers | not run | brief paused container legs |

## Worked example

The lab is [implementation](../labs/src/api_labs/f27_reference/asgi_drivers.py), with companions `event_schemas.py`, `fastapi_reference.py`, and `starlette_reference.py` in the same package, and the test is [test](../labs/tests/f27_reference/test_fastapi_starlette_and_asgi_3_0_lifecycle_and_event_reference.py).
The drivers play the server side of ASGI without a socket and record every event dictionary; `validate_event` then checks each captured event against the spec table.

Simplified excerpt of `run_http` in `asgi_drivers.py` (the real function also builds the full scope and supports `disconnect_after_sent`):

```python
async def receive() -> Message:
    if chunks:
        body = chunks.pop(0)
        message = {"type": "http.request", "body": body, "more_body": bool(chunks)}
    else:
        await finished.wait()          # block until the response completes
        message = {"type": "http.disconnect"}
    exchange.received.append(message)
    return message

async def send(message: Message) -> None:
    if gone:
        raise ClientGone("client disconnected")   # spec 2.4 behavior
    exchange.sent.append(dict(message))
    if message["type"] == "http.response.body" and not message.get("more_body", False):
        finished.set()
```

Simplified excerpt of the scope-order tracer in `fastapi_reference.py`:

```python
async def function_scoped() -> AsyncIterator[str]:
    trace.add("function:enter")
    try:
        yield "F"
    finally:
        trace.add("function:exit")

@app.get("/ok")
async def ok(
    f: Annotated[str, Depends(function_scoped, scope="function")],
    r: Annotated[str, Depends(request_scoped)],
) -> dict[str, str]:
    trace.add("endpoint")
    return {"f": f, "r": r}
```

Simplified excerpt of the test that pins the ordering:

```python
exchange = await run_http(trace.wrap(build_scope_app(trace)), path="/ok")
assert trace.events == [
    "function:enter", "request:enter", "endpoint", "function:exit",
    "send:start", "send:body", "request:exit",
]
```

Captured run, command from `labs/`, workspace CPython 3.14.6, Darwin 27.3.0 arm64 (the verifier's run on the final lab files):

```text
$ uv run --frozen pytest tests/f27_reference/test_fastapi_starlette_and_asgi_3_0_lifecycle_and_event_reference.py -q -p no:cacheprovider
........................................................................ [ 98%]
.                                                                        [100%]
73 passed in 2.49s
```

Scratch probes outside the lab produced the results quoted above and are labelled as such: the server scope dumps in section 9, the `BaseHTTPMiddleware` trailers and FastAPI `max_body_size` results, the bare `list[str]` inference, and the observations in the first, third, and last pitfalls; the verifier re-ran each of them on CPython 3.14.6.
`ruff`, `mypy`, `pyright`, and mutation checks were not run for this note by the drafter or the verifier; those checks are paused by instruction.

## Pitfalls

> [!warning] A `yield` dependency without `try/finally` skips cleanup on error
> Trigger: `async def dep(): resource = open_it(); yield resource; close_it()`, and the endpoint raises `HTTPException`.
> Symptom: the exception is thrown into the generator at the `yield`, so `close_it()` never runs; in a scratch probe on CPython 3.14.6 the trace after a `404` was only `["req:enter"]`, with no `req:exit` and no error surfaced.
> Fix: wrap the `yield` in `try/finally`, as the lab's `request_scoped` does; with it, the trace shows `request:exit` before `send:start` (lab: `test_request_scope_cleanup_runs_before_an_error_response_is_sent`).

> [!warning] Request-scoped cleanup runs after the response, so it cannot change the response
> Trigger: committing a database session in the code after `yield`, expecting a commit failure to turn into a `500`.
> Symptom: the client already received `200`, the failure becomes an exception in the ASGI task, logged by the server.
> Fix: commit inside the endpoint, or use `scope="function"` so the commit happens before `http.response.start` (lab: `test_function_scope_exits_before_the_response_and_request_scope_after`).

> [!warning] A local dependency plus `from __future__ import annotations` silently becomes a query parameter
> Trigger: a test or factory function defines `async def counter()` locally and declares `a: Annotated[int, Depends(counter)]` in a module that uses `from __future__ import annotations`.
> Symptom: in a scratch run on CPython 3.14.6, `GET /ok` returned `422` with `missing` errors for `query.a` and `query.b`, because FastAPI evaluates the string annotation against the function's `__globals__` and cannot see the local name (`fastapi/dependencies/utils.py`, `_get_signature`, `get_typed_annotation`).
> Fix: define dependencies at module level, or drop the future import in that module; the lab modules that build apps inside functions omit it on purpose.

> [!warning] Assuming `send` raises after a disconnect
> Trigger: relying on `OSError` from `send` to stop a long stream on uvicorn 0.54.0.
> Symptom: the server advertises `spec_version` `"2.3"` and its `h11` `send` returns silently when disconnected, so no exception tells the app the client left; Starlette relies on the listener task instead.
> Fix: gate on `scope["asgi"]["spec_version"]` as Starlette does, and keep a disconnect listener for versions below 2.4 (lab: `test_spec_2_4_send_oserror_becomes_client_disconnect`).

> [!warning] Extension events sent without checking `scope["extensions"]`
> Trigger: sending `http.response.pathsend` or `websocket.http.response.start` unconditionally.
> Symptom: uvicorn's `h11` `send` raises `RuntimeError("Expected ASGI message ...")` for any event other than `http.response.start` and `http.response.body` (`h11_impl.py`, `RequestResponseCycle.send`), and Starlette's `send_denial_response` raises on a server without the extension.
> Fix: branch on the key being present, as `FileResponse` and `Request.send_early_hints` do.

> [!warning] Raising after the response started
> Trigger: a `StreamingResponse` generator that raises `HTTPException` after the first chunk.
> Symptom: `RuntimeError: Caught handled exception, but response already started.`, because the status line is already sent and cannot be replaced by the `4xx` (lab: `test_handled_exception_after_response_start_is_a_runtime_error`).
> Fix: validate and fetch what can fail before returning the response, or emit an in-band error event.

> [!warning] Unbounded multipart and range parsing in older Starlette
> Trigger: serving `multipart/form-data` or `FileResponse` on old releases.
> Symptom: CVE-2024-47874 (Starlette before 0.40.0 buffered form parts without a `filename` with no size limit) and CVE-2025-62727 (Starlette 0.39.0 up to before 0.49.1 had quadratic-time `Range` header processing in `FileResponse`) are both CPU or memory denial of service; CVE-2024-24762 (python-multipart before 0.0.7, `Content-Type` option ReDoS) stalls the event loop; CVE-2023-29159 (Starlette 0.13.5 up to before 0.27.0) was directory traversal (NVD descriptions).
> Fix: stay on the pinned releases or later (`python-multipart` is pinned at 0.0.33), set `max_body_size` (on FastAPI, by adding `RequestBodyLimitMiddleware` as user middleware, see section 6), and pass the `max_files`, `max_fields`, `max_part_size` arguments to `Request.form`.

> [!warning] `use_cache=False` does not keep a result out of the cache
> Trigger: `b: Annotated[int, Depends(counter, use_cache=False)]` declared before `c: Annotated[int, Depends(counter)]`.
> Symptom: `solve_dependencies` skips the lookup for `b` but still stores its result when the key is empty, so `c` reads it; in a scratch probe on CPython 3.14.6 the pair returned `[1, 1]` with one call, and with `a` (cached) first the triple `a, b, c` returned `[1, 2, 1]` with two calls.
> Fix: treat `use_cache=False` as "do not read the cache for this use", not as isolation, and use separate callables when two uses must never share a value; the lab pins only the simple cases (`{"a":1,"b":1}` and `{"a":2,"b":3}`).

## Security and robustness

- Threat model: the ASGI boundary is where untrusted bytes become Python objects, so the threats are resource exhaustion (body size, part count, header count, range parsing), confusion (header duplication, path decoding, `root_path` mismatch), and lifecycle abuse (slow clients holding exit stacks open).
- OWASP API Security 2023: API4 Unrestricted Resource Consumption maps to `max_body_size`, the form limits, and the `413` behavior in section 5; API8 Security Misconfiguration maps to `debug=True`, which makes `ServerErrorMiddleware` return tracebacks; API2 Broken Authentication and API5 Broken Function Level Authorization map to `Security` dependencies, whose OAuth2 scopes are part of the dependency cache key so two different scope sets never share a cached result.
  The checklist lives in [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]].
- Header handling: the spec preserves duplicate header lines and says `Cookie` may repeat on HTTP/2 and HTTP/3 while on HTTP/1.1 it is a single `; `-joined line; `Set-Cookie` cannot be comma-combined (RFC 9110 Section 5.3 and its note on `Set-Cookie`).
  FastAPI reads a sequence-typed `Header()` with `Headers.getlist`, so duplicate header lines reach the validator as a list (`_get_multidict_value`).
- `path` is percent-decoded and `raw_path` may be missing, so authorization based on `path` must account for decoded dot segments and encoded slashes; use the route match, not string prefixes.
- Trailers: the server may send trailer fields only when the request carried `TE: trailers` (extensions.rst "HTTP Trailers", RFC 9110 Section 6.5), so a client integrity check on trailers must not assume delivery.
- Early hints and push: `103 Early Hints` fields are only hints that must not affect how the final response is processed (RFC 8297 Section 2), and the ASGI extension lets the server ignore the event (extensions.rst "Early Hints"); HTTP/2 server push is described by RFC 9113 Section 8.4 as difficult to use effectively, and Starlette keeps `send_push_promise` only as an extension hook.
- Defense in depth: cap the body at the proxy and in `RequestBodyLimitMiddleware` (`max_body_size`), validate with Pydantic at the marker, cap concurrent connections in the server, and make cleanup `try/finally` so slow or aborted clients cannot leak connections.

## The principal's view

The architectural decision is how much of the ASGI contract your application and your platform code are allowed to depend on directly.
Pure-ASGI middleware that checks `spec_version` and `extensions` is portable across servers, and it is cheap to test with a driver like the lab's; middleware built on `BaseHTTPMiddleware` is easier to write but silently drops trailers (section 3), and its other costs are in [[Why-BaseHTTPMiddleware-Hurts-Performance-Streaming-and-ContextVars]].
The organizational trade-off is a platform team owning the three lifecycle decisions - lifespan resources, dependency scope for shared resources, and body and form limits - as one library, versus every service re-deciding them; the first is a single point of review and the second is where the incidents come from.
For database sessions I would default to `scope="function"` for transactional work that must be able to fail the request, and `scope="request"` only for resources that a streaming response needs while it is still producing bytes.
Choose a different stack when the application is mostly CPU-bound (the event loop becomes the bottleneck), when you need protocol features ASGI does not model (raw HTTP/2 stream control, QUIC datagrams), or when hot-path overhead of Python parameter classification matters more than developer speed; see [[FastAPI-Architectural-Limits-and-Comparison-with-Litestar-and-Raw-Starlette]].

## Interview questions

> [!question] L5: What are the three ASGI scope types, and how often is the application called for each?
>
> > [!success]- Answer
> > The scope types are `lifespan`, `http`, and `websocket`.
> > The app is called once per event loop for `lifespan`, once per request for `http`, and once per socket for `websocket`.
> > Each call receives `(scope, receive, send)` and lasts as long as that connection scope.
> >
> > Follow-up: Why does the spec say an app must raise on a scope type it does not understand?

> [!question] L5: Which of `q: str`, `item: Item`, `f: UploadFile`, and a parameter named like a path template variable becomes `Query`, `Body`, `File`, and `Path` in FastAPI 0.162.0?
>
> > [!success]- Answer
> > A scalar becomes `Query`, a `BaseModel` becomes `Body`, `UploadFile` becomes `File`, and a name in the path template becomes `Path`.
> > This is `analyze_param` in `fastapi/dependencies/utils.py`, and the lab's `param_table` reads the compiled result.
> > An explicit `Annotated` marker overrides the inference, and the last FastAPI marker wins.
> >
> > Follow-up: How would you accept a Pydantic model in the query string instead of the body?

> [!question] L5: What is the difference between `lifespan.startup.failed` and an exception during startup, from the server's point of view?
>
> > [!success]- Answer
> > `lifespan.startup.failed` is the app reporting a clean failure with a `message`, so the server logs it and exits.
> > A bare exception makes a `lifespan="auto"` uvicorn conclude the app does not support lifespan and continue, while `lifespan="on"` makes it fatal.
> > Starlette's `Router.lifespan` sends `startup.failed` with the traceback and then re-raises, so both signals occur.
> >
> > Follow-up: What happens to requests if a server continues without lifespan and your app relied on `request.state.db`?

> [!question] L6: Predict the output of this route, where `counter()` increments a global starting from 0 and returns it
> ```python
> @app.get("/p")
> async def p(
>     a: Annotated[int, Depends(counter)],
>     b: Annotated[int, Depends(counter, use_cache=False)],
>     c: Annotated[int, Depends(counter)],
> ): return [a, b, c]
> ```
>
> > [!success]- Answer
> > The response is `[1, 2, 1]` and `counter` was called twice.
> > `a` calls it and stores the result under `(counter, (), "")`, `b` skips the lookup because of `use_cache=False` and calls it again, and `c` reads the stored `1`.
> > The drafter and the verifier each ran this in a scratch probe on CPython 3.14.6; the lab pins the simpler cases.
> >
> > Follow-up: How does the answer change if `b` is declared with `scope="function"` on a generator dependency?

> [!question] L6: Debug this API - a `yield` dependency opens a DB connection and closes it after `yield`, yet connections leak whenever the endpoint raises `HTTPException`, so why and what is the fix?
>
> > [!success]- Answer
> > FastAPI throws the exception into the generator at `yield`, so the code after `yield` does not run unless it is in a `finally`.
> > Wrap the `yield` in `try/finally`.
> > The lab trace for `GET /boom` shows `request:exit` before `send:start` only because `request_scoped` uses `try/finally`.
> >
> > Follow-up: If the cleanup raises a different exception, which one does the client see?

> [!question] L6: When does a `scope="function"` dependency exit relative to the first `http.response.start`, and why would you choose it?
>
> > [!success]- Answer
> > It exits after the endpoint returns and before the response events are sent.
> > Choose it when the cleanup can fail and must be able to fail the request, such as a commit.
> > A request-scoped dependency exits after the response is sent, so the client has already seen the status.
> >
> > Follow-up: Why does `get_dependant` forbid a request-scoped generator depending on a function-scoped one?

> [!question] L6: Why does `StreamingResponse` behave differently on a server that reports `spec_version` `"2.3"` and one that reports `"2.4"`?
>
> > [!success]- Answer
> > From 2.4 the spec lets `send` raise an `OSError` subclass on a closed connection, so Starlette just streams and converts `OSError` to `ClientDisconnect`.
> > Below 2.4 `send` may silently no-op, so Starlette runs the stream and a `receive`-based disconnect listener in a task group.
> > The lab shows `http.disconnect` in the received events at 2.3 and no `receive` call at 2.4.
> >
> > Follow-up: Which servers in this note advertise 2.3, and which advertises 2.1?

> [!question] L7+: Design the shared-resource policy for a platform of fifty FastAPI services: database sessions, HTTP client pools, and per-request locks.
>
> > [!success]- Answer
> > Pools and clients belong in the lifespan and travel through `scope["state"]`, because the spec guarantees lifespan and requests share an event loop and a shallow copy of state per request.
> > Per-request sessions are `yield` dependencies; use `scope="function"` when the commit must be able to fail the request, and `scope="request"` only when a streaming response still reads from the session.
> > Enforce `try/finally` and a body limit in a shared library, and test them with an in-process driver like the lab's, because uvicorn, Hypercorn, and Granian differ in `spec_version` and extensions.
> > The cost is that `scope="function"` sessions cannot be used by `StreamingResponse` generators after the endpoint returns.
> >
> > Follow-up: What breaks if two lifespans yield the same state key through `include_router`?

> [!question] L7+: Where should a request-size limit live - the proxy, the server, Starlette's `max_body_size`, or the route - and what does each layer fail to catch?
>
> > [!success]- Answer
> > Enforce it at every layer with decreasing trust: the proxy rejects before bytes reach Python, the server bounds connections, `max_body_size` (on FastAPI, added as `RequestBodyLimitMiddleware`) bounds total body bytes by `Content-Length` and by running total, and the route bounds form parts with `max_part_size`.
> > `Content-Length` rejection happens before any body is read, but a chunked body is only caught by the running total.
> > A limit in the route alone fails to protect the parser and middleware that read the body first.
> >
> > Follow-up: Why does the middleware replace the response with `413` when the app responds without reading, but re-raise if the response already started?

> [!question] L7+: A team wants to send `http.response.trailers` for a checksum from a FastAPI endpoint, so what must be true and where will it break?
>
> > [!success]- Answer
> > The server must advertise `http.response.trailers`, the app must set `trailers: True` in `http.response.start` and send the trailers event after the last body event, and the client must have sent `TE: trailers`.
> > Hypercorn advertises it on HTTP/2 and uvicorn's `zttp` HTTP/2 implementation does too, but uvicorn `h11` and Hypercorn HTTP/1.1 do not, and any `BaseHTTPMiddleware` in the stack drops the event and the `trailers` flag without an error.
> > FastAPI has no endpoint-level API for it, so it needs a pure-ASGI wrapper or a custom response class.
> >
> > Follow-up: What is your fallback for clients and servers that do not support trailers?

## Related

Prerequisites: [[Pydantic-v2-ConfigDict-Validators-Serializers-and-Types-Cheat-Sheet]]

Next: [[SQLAlchemy-2-x-Async-Query-Loading-Locking-and-Pool-Reference]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/04-FastAPI]]

See also (this book): [[ASGI-3-0-Callable-Contract-Scope-Receive-and-Send]], [[ASGI-HTTP-and-Disconnect-Event-Lifecycle]], [[ASGI-Lifespan-Protocol-Startup-Shutdown-and-Scope-State]], [[ASGI-WebSockets-Lifecycle-Subprotocols-and-Backpressure]], [[Starlette-Exception-Hierarchy-ServerErrorMiddleware-vs-ExceptionMiddleware]], [[Starlette-Responses-StreamingResponse-FileResponse-and-Background-Execution]], [[Uvicorn-Internals-Server-Lifecycle-Protocols-and-Flow-Control]], [[Hypercorn-Internals-HTTP-2-HTTP-3-QUIC-and-AnyIO-Trio-Workers]], [[Granian-Internals-Rust-Tokio-Hyper-Engine-and-RSGI-vs-ASGI]], [[HTTP-Methods-Status-Codes-and-Headers-Complete-Reference-RFC-9110-to-RFC-10008]], [[OpenAPI-3-0-vs-3-1-vs-3-2-and-JSON-Schema-2020-12-Syntax-Reference]], [[API-Engineering-Glossary]], [[Numbers-Every-API-Engineer-Should-Know-Latencies-Limits-and-Throughput]]

- Lab: `labs/tests/f27_reference/test_fastapi_starlette_and_asgi_3_0_lifecycle_and_event_reference.py`

## Further reading

- [ASGI specification 3.0](https://raw.githubusercontent.com/django/asgiref/3.13.0/specs/asgi.rst) - the callable contract, event rules, and extension mechanism.
- [ASGI HTTP and WebSocket message format 2.5](https://raw.githubusercontent.com/django/asgiref/3.13.0/specs/www.rst) - every HTTP and WebSocket scope key and event.
- [ASGI Lifespan 2.0](https://raw.githubusercontent.com/django/asgiref/3.13.0/specs/lifespan.rst) - startup, shutdown, and `state`.
- [ASGI extensions](https://raw.githubusercontent.com/django/asgiref/3.13.0/docs/extensions.rst) - push, zero copy, pathsend, early hints, trailers, debug, WebSocket denial.
- [ASGI TLS extension 0.3](https://raw.githubusercontent.com/django/asgiref/3.13.0/specs/tls.rst) - the reduced TLS scope data.
- [RFC 6455 The WebSocket Protocol](https://www.rfc-editor.org/rfc/rfc6455.txt) - Sections 7.1.5 and 7.4.1 for close codes 1005 and 1006.
- [RFC 8297 An HTTP Status Code for Indicating Hints](https://www.rfc-editor.org/rfc/rfc8297.txt) - Section 2 for `103 Early Hints`.
- [RFC 9110 HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.txt) - Sections 5.3, 6.5, and 15.5.14 for field combining, trailers, and `413`.
- [RFC 9113 HTTP/2](https://www.rfc-editor.org/rfc/rfc9113.txt) - Section 8.4 for server push.
- [Starlette 1.10.0 source](https://github.com/Kludex/starlette) - `routing.py`, `requests.py`, `websockets.py`, `responses.py`, `middleware/body_limit.py`.
- [FastAPI 0.162.0 source](https://github.com/fastapi/fastapi) - `routing.py`, `dependencies/utils.py`, `dependencies/models.py`, `params.py`, `sse.py`.
- [NVD CVE-2024-47874](https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-47874) - Starlette multipart field buffering without a limit.
