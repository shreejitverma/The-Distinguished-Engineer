---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://asgi.readthedocs.io/en/latest/specs/main.html"
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://asgi.readthedocs.io/en/latest/specs/lifespan.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.txt"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://www.rfc-editor.org/rfc/rfc6585.txt"
  - "https://docs.python.org/3/library/asyncio-protocol.html"
  - "https://github.com/advisories/GHSA-vqfr-h8mv-ghfj"
  - "https://raw.githubusercontent.com/python-hyper/h11/v0.16.0/h11/_connection.py"
  - "https://raw.githubusercontent.com/Kludex/uvicorn/0.54.0/uvicorn/protocols/http/h11_impl.py"
  - "https://raw.githubusercontent.com/Kludex/uvicorn/0.54.0/uvicorn/lifespan/on.py"
  - "https://raw.githubusercontent.com/Kludex/starlette/1.10.0/starlette/routing.py"
  - "https://raw.githubusercontent.com/julienschmidt/httprouter/master/README.md"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://docs.python.org/3/library/asyncio-eventloop.html"
---

# Project 1: Build a Spec-Compliant ASGI 3.0 HTTP/1.1 Server, Lifespan Manager, and Radix-Tree Router from Raw asyncio Sockets and h11 (0.16.0)

> [!summary] Claim
> An ASGI server is one `asyncio.Protocol` per TCP connection that turns h11 events into `scope`, `receive`, and `send`, plus a lifespan driver, a drain sequence, and a router; every behavior that is not a byte-level parse (keep-alive, chunking, disconnect, backpressure, early responses, SIGTERM) is a decision you must make explicitly, and this project makes each one and pins it with a test that fails when the decision is reversed.

Part of [Capstone Projects](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: `Http11Protocol` feeds `data_received` bytes to `h11.Connection(h11.SERVER)`, turns a `Request` event into an ASGI `http` scope and one task, maps `Data` and `EndOfMessage` to `http.request` messages, and maps `http.response.start` and `http.response.body` back to `h11.Response`, `h11.Data`, and `h11.EndOfMessage`; `Server` wraps that in lifespan startup, a listener, and a drain-then-cancel shutdown; `Router` dispatches through a compressed prefix tree.
- Contract rule: `send()` after the client is gone raises an `OSError` subclass (ASGI HTTP spec 2.4), `receive()` returns `http.disconnect` once the response is complete or the socket is gone, and the lifespan `shutdown` runs only after the listener and every connection are closed.
- Trap: h11 0.16.0 accepts a request that carries both `Transfer-Encoding: chunked` and `Content-Length` and lets the first win, so a server that does not refuse it (RFC 9112 Section 6.3 item 3) hands the app two contradictory framings; likewise an app that ignores the `lifespan` scope instead of raising hangs server startup forever.
- Portability: all 87 lab tests pass on CPython 3.14.6 (re-run in verification), and the drafter reported passes on 3.12.13, 3.13.18, 3.14.10, and 3.15.2 with the pinned lock and on 3.15.0b3 free-threaded in a minimal environment; only HTTP/1.1 is implemented, and HTTP/2 and HTTP/3 need a different protocol class (`h2`, `aioquic`) behind the same ASGI surface.
- When not to use it: do not run this in production in place of Uvicorn, Hypercorn, or Granian, which add TLS, HTTP/2, access logs, worker supervision, and years of hardening; build it to learn the contract, to embed a tiny server, or to own a test double.

## Mental model

```mermaid
flowchart TD
    C["TCP client"] -->|"bytes"| P["Http11Protocol<br/>data_received / eof_received"]
    P -->|"receive_data, next_event"| H["h11.Connection(SERVER)<br/>Request, Data, EndOfMessage<br/>NEED_DATA, PAUSED"]
    H -->|"Request"| T["one task per request<br/>scope, receive, send"]
    T -->|"scope path, method"| R["Router<br/>RadixTree.lookup"]
    R -->|"handler or 404 / 405"| T
    T -->|"http.response.start, body"| H
    H -->|"response bytes"| W["transport.write<br/>pause_writing / resume_writing"]
    W --> C
    S["Server<br/>lifespan.startup, listener"] --> P
    D["SIGTERM -> request_shutdown<br/>close listener, begin_drain<br/>wait, cancel after grace<br/>lifespan.shutdown"] --> P
```

Bytes arrive at `data_received`, and h11 turns them into events without ever touching a socket.
A `Request` event creates the scope and one task that runs the application; `Data` and `EndOfMessage` wake that task's `receive()`, and the task's `send()` calls drive h11 in the other direction and write the resulting bytes to the transport.
The router is just an ASGI application: it looks up `(method, path)` in the radix tree, puts captured parameters in `scope["path_params"]`, and calls the handler, or answers `404` or `405` itself.
The `Server` owns everything around the connections: it runs lifespan startup before it binds, and on a signal it closes the listener, tells each connection to drain, waits (cancelling stragglers after a grace period), and only then runs lifespan shutdown.
`pause_writing` and `pause_reading` are the two backpressure arrows: the first blocks `send()`, the second stops the socket when the app is not consuming the request body.

## How it works

### The contract being implemented

An ASGI 3.0 application is one async callable `application(scope, receive, send)` (ASGI main spec, version 3.0; the page header dates it 2019-03-20 while its Version History lists 2019-03-04, as of 2026-11).
Events are dicts with a `type` key and only serializable values, and for HTTP the connection scope lives for exactly one request even when the socket carries many (ASGI HTTP spec, "HTTP Connection Scope", version 2.5 dated 2024-06-05).
The `http` scope this server fills in is `type`, `asgi` (`version` `"3.0"`, `spec_version` `"2.5"`), `http_version`, `method`, `scheme`, `path` (percent-decoded), `raw_path` (bytes as received), `query_string` (still percent-encoded bytes), `root_path`, `headers` (lowercased `(bytes, bytes)` pairs, order and duplicates preserved), `client`, `server`, and `state` (ASGI HTTP spec, "HTTP Connection Scope").
The spec makes the server responsible for chunked framing in both directions: a chunked request "should be automatically de-chunked by the server" and a response "given to the server with no `Content-Length` may be chunked as the server sees fit" (ASGI HTTP spec, "HTTP Connection Scope"), and of a `Transfer-Encoding` header sent by the app in `http.response.start` the spec says "the server must ignore it" (ASGI HTTP spec, "Response Start - send event").
Spec version 2.4 added that `send()` on a closed connection should raise a server-specific subclass of `OSError`, and servers "should not log it as an error"; the `http.disconnect` message is delivered to `receive()` "if receive is called after a response has been sent or after the HTTP connection has been closed" (ASGI HTTP spec, "Disconnected Client - send exception" and "Disconnect - receive event").
Uvicorn 0.54.0 advertises `spec_version` `"2.3"` and its `RequestResponseCycle.send` returns silently when `self.disconnected` is set instead of raising, so it predates or ignores the 2.4 rule (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, H11Protocol.handle_events and RequestResponseCycle.send); this lab raises `ClientDisconnected`, an `OSError` subclass, and a mutation that returns silently fails two tests.

The lifespan protocol (spec version 2.0) is a second scope type, `lifespan`, whose single call lasts for the event loop: the server sends `lifespan.startup`, "must wait for" `lifespan.startup.complete` "before it starts processing connections", and sends `lifespan.shutdown` "when the server has stopped accepting connections and closed all active connections" (ASGI lifespan spec, "Startup Complete - send event" and "Shutdown - receive event").
If the app raises when called with a `lifespan` scope, "the server must continue but not send any lifespan events", which is how apps without lifespan support keep working, and `lifespan.startup.failed` is the explicit way to refuse to start (ASGI lifespan spec, "Scope").
The `state` dict in the lifespan scope is the app's namespace, and the server must pass "a shallow copy of the namespace" into every request scope (ASGI lifespan spec, "Lifespan State").

### asyncio as the I/O layer

`loop.create_server(factory, host, port)` calls the factory once per accepted connection, and the returned `asyncio.Protocol` receives `connection_made`, `data_received`, `eof_received`, `pause_writing`, `resume_writing`, and `connection_lost` (Python docs, asyncio Transports and Protocols).
Three contract details matter here.
`eof_received` runs at most once, after which `data_received` is never called again, and "this method may return a false value (including None), in which case the transport will close itself"; returning true leaves the close decision to the protocol (Python docs, `Protocol.eof_received`).
`pause_writing` fires when the transport's write buffer reaches the high watermark and `resume_writing` when it falls to the low watermark, and "the defaults are implementation-specific" (Python docs, `WriteTransport.set_write_buffer_limits`; the same page's Flow Control section says the buffer must go strictly over the high watermark, so the boundary case is documented inconsistently, as of 2026-11); on CPython 3.14.6 on macOS 27.3 arm64 a real server-side `create_server` transport reported `(16384, 65536)` from `get_write_buffer_limits()` (re-measured in verification with a scratch script).
`transport.write_eof()` half-closes the write side and `can_write_eof()` says whether the transport supports it, which is the tool for the staged close in RFC 9112 Section 9.6.

### h11 as the sans-I/O parser

h11 is a state machine with two roles, so `h11.Connection(h11.SERVER, max_incomplete_event_size=...)` tracks a client state and a server state (`IDLE`, `SEND_RESPONSE`, `SEND_BODY`, `DONE`, `MUST_CLOSE`, `CLOSED`, `ERROR`, plus the protocol-switch states) and never reads or writes a socket (h11 0.16.0 h11/_state.py).
`receive_data(bytes)` buffers, and `next_event()` returns one event (`Request`, `Data`, `EndOfMessage`, `ConnectionClosed`), or `NEED_DATA` when it needs more bytes, or `PAUSED` "usually because the peer has finished their part of the current request/response cycle, and you have not yet called `start_next_cycle`" (h11 0.16.0 h11/_connection.py, Connection.next_event).
Only the request line and header block are buffered: if `NEED_DATA` is about to be returned while the buffer holds more than `max_incomplete_event_size` bytes (default `16 * 1024`, `DEFAULT_MAX_INCOMPLETE_EVENT_SIZE`), it raises `RemoteProtocolError` with `error_status_hint=431` (h11 0.16.0 h11/_connection.py, next_event); RFC 6585 Section 5 defines `431 Request Header Fields Too Large`.
Protocol violations surface as `RemoteProtocolError` with a status hint, which the server turns into a one-line error response and a close; the lab confirms `400` for conflicting `Content-Length` values, a negative `Content-Length`, a missing or duplicated `Host`, and whitespace before the colon, and `501` for `Transfer-Encoding: gzip, chunked` (h11 rejects every transfer coding other than exactly `chunked`; `identity` also got `501` in a scratch measurement).

The framing rules are RFC 9112 Section 6.3 in order of precedence, and h11 implements them in `_body_framing`: a response to `HEAD`, a `204`, a `304`, or a `2xx` to `CONNECT` has no body whatever the headers say (RFC 9112 Section 6.3 items 1 and 2; h11 never sees `1xx` here because those are `InformationalResponse` events); otherwise `Transfer-Encoding` wins over `Content-Length`; otherwise `Content-Length`; otherwise a request has no body and a response is delimited by connection close (RFC 9112 Section 6.3 items 3, 6, 7, and 8; h11 0.16.0 h11/_connection.py, `_body_framing`).
On the way out, `Connection._clean_up_response_headers_for_sending` fixes the headers for you: for a response of unknown length it removes `Content-Length`, adds `Transfer-Encoding: chunked` to an HTTP/1.1 peer, and for an HTTP/1.0 peer sends no framing header and forces `Connection: close`; any response on a connection that cannot persist gets `Connection: close` (h11 0.16.0 h11/_connection.py, `_clean_up_response_headers_for_sending`).
A scratch driver over the lab's `Http11Protocol` and the test module's `FakeTransport` (`ServerConfig(clock=lambda: 0.0)`, CPython 3.14.6, h11 0.16.0) captured these bytes; the chunked body bytes are also asserted by `test_unknown_length_response_is_chunked_with_exact_wire_bytes`:

```text
fixed:   HTTP/1.1 200 OK\r\ncontent-type: text/plain; charset=utf-8\r\ncontent-length: 5\r\ndate: Thu, 01 Jan 1970 00:00:00 GMT\r\n\r\nhello
chunked: HTTP/1.1 200 OK\r\ncontent-type: text/plain\r\ndate: Thu, 01 Jan 1970 00:00:00 GMT\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6\r\n world\r\n0\r\n\r\n
http/1.0: HTTP/1.1 200 OK\r\ncontent-type: text/plain\r\ndate: Thu, 01 Jan 1970 00:00:00 GMT\r\nConnection: close\r\n\r\nhello world
```

A chunk costs its hex size, CRLF, the data, and CRLF, so `hello` (5 bytes) is 10 bytes on the wire (`5\r\nhello\r\n`), and the terminating chunk with no trailers is the 5 bytes `0\r\n\r\n` (RFC 9112 Section 7.1, chunked-body grammar; measured on the wire in `test_unknown_length_response_is_chunked_with_exact_wire_bytes`).
Two details are visible in those captures: h11 writes the header name `Transfer-Encoding` with its own capitalization, and it replies `HTTP/1.1` even to an `HTTP/1.0` request.

### Request side: scope, body, and the request target

`_start_cycle` builds the scope from the `Request` event.
The request target is split at the first `?`; `path` is `urllib.parse.unquote` of the raw path and `raw_path` is the untouched bytes, so `/a%20b/%E2%82%AC` becomes the path `/a b/` followed by the euro sign, and a `%2F` becomes a real `/` before routing ever sees it.
The three other target forms are handled explicitly: origin-form is the normal case; absolute-form with the `http` scheme (`GET http://real.test:8080/x HTTP/1.1`) must be accepted by an origin server, which "MUST ignore the received Host header field (if any)" and use the target's host information (RFC 9112 Section 3.2.2), so the server removes any `host` header and puts `(b"host", authority)` first in `scope["headers"]`, as the ASGI spec says to do for `:authority`; `OPTIONS *` gets the path `*`; anything else gets `400`, and `CONNECT` gets `501`.
Before creating a task the server refuses a request that has both `Transfer-Encoding` and `Content-Length` with `400` and closes: RFC 9112 Section 6.3 item 3 says such a message "might indicate an attempt to perform request smuggling" and "ought to be handled as an error", but h11 0.16.0 returns `Request`, `EndOfMessage` for it and leaves both headers visible to the app (measured with a scratch script on CPython 3.14.6, h11 0.16.0, and re-measured in verification: the event list is `Request`, `EndOfMessage` with headers `host`, `transfer-encoding`, `content-length`; the lab test is `test_ambiguous_framing_is_refused_before_any_app_code_runs[te-and-cl]`).

The body path is a small producer-consumer pair.
`Data` events append to `cycle.body` and set an `asyncio.Event`; `EndOfMessage` sets `more_body = False` and wakes the app; `receive()` waits on the event, then returns `{"type": "http.request", "body": bytes(...), "more_body": ...}` and clears the buffer.
If `cycle.body` grows past `max_buffered_body` (64 KiB by default) the protocol calls `transport.pause_reading()`, and `receive()` resumes it after draining the buffer, which bounds server memory to roughly one socket read plus the limit when the app is slow (`test_request_body_buffer_over_the_limit_pauses_reading_until_the_app_reads`).
A request with `Expect: 100-continue` (RFC 9110 Section 10.1.1) gets its `100 Continue` interim response only when the app first calls `receive()`, because that is the moment the server knows the app wants the body; if the app answers with a final status first, no `100` is sent and the response carries `connection: close`, since the client never sent the body (RFC 9110 Section 10.1.1, "A server that responds with a final status code before reading the entire request content SHOULD indicate whether it intends to close the connection").

Pipelining is handled by the h11 state machine rather than by queues.
When a second request is already in the buffer while the first response is still being produced, `next_event()` returns `PAUSED`, the protocol sets `_pipeline_blocked`, pauses reading, and does nothing more; when the first response completes, `response_complete()` calls `start_next_cycle()`, resumes reading, and calls `_handle_events()`, which now yields the second `Request`.
So requests on one connection run strictly one at a time and responses leave in request order, which RFC 9112 Section 9.3.2 requires of every server ("it MUST send the corresponding responses in the same order that the requests were received"), whether or not it processes safe pipelined requests in parallel (`test_pipelined_requests_run_one_at_a_time_and_answer_in_order`).

### Response side: `send()` and connection reuse

`send()` is a three-state machine: first message must be `http.response.start`, then `http.response.body` messages until one has `more_body` false, then nothing.
At `start` it validates the status (`200` to `599`), requires `bytes` for header names and values, drops the app's `transfer-encoding`, lowercases names, adds a `date` header from the injected clock if the app did not (RFC 9110 Section 6.6.1: an origin server with a clock MUST send `Date` on `2xx`, `3xx`, and `4xx`), and adds `connection: close` when the server is draining.
For a `HEAD` request it never passes body bytes to h11, so the response keeps its framing headers and drops the body.
Any `h11.LocalProtocolError` (a body longer than the declared `Content-Length`, a header value containing CR LF) becomes a `RuntimeError` in the app; if h11's own state went to `ERROR`, the connection is aborted because nothing more can be framed on it, and if it did not (a bad header caught before anything was sent), the server can still produce a clean `500` (`test_header_value_with_crlf_cannot_split_the_response`; RFC 9112 Section 11.1 describes response splitting).

When the response completes, `response_complete()` decides what happens to the connection, following RFC 9112 Section 9.3:

Verbatim excerpt of `src/api_labs/f26_capstone_projects/minimal_asgi_server.py`, lines 722 to 741 (`Http11Protocol.response_complete`):

```python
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
```

The four reasons to close are: h11 says the server side `MUST_CLOSE` (a `Connection: close` request, HTTP/1.0, or a client that already closed), the client side is `CLOSED` or `MUST_CLOSE`, the request body was not fully read (`their_state is SEND_BODY`), or the server is draining.
The third is RFC 9112 Section 9.3: "A server MUST read the entire request message body or close the connection after sending its response; otherwise, the remaining data on a persistent connection would be misinterpreted as the next request."
Uvicorn 0.54.0 takes the other branch of that sentence and keeps reading and discarding the body (`if self.conn.our_state is h11.DONE: continue` in its `Data` handler), which keeps the connection alive but lets a client stream an unbounded body into a response that has already been sent; closing is the choice made here (`test_unread_request_body_closes_the_connection_instead_of_misparsing_it`).

`close(linger=True)` is the staged close that RFC 9112 Section 9.6 prescribes to avoid the TCP reset problem: "the server performs a half-close by closing only the write side", keeps reading until the peer closes or a timer expires, and then closes fully.
Implementation: `transport.write_eof()`, then arm a `close_linger` timer (1.0 s default) that calls `transport.close()`, while `data_received` discards whatever arrives.
If the peer's FIN has already been seen (`_peer_eof`), nothing is left to drain and the transport closes at once.
Without the half-close, closing a socket that still has unread bytes in its receive queue makes the kernel send a reset, and the reset can destroy a response the client has not read yet; the lab's `test_early_response_to_a_large_upload_is_delivered_before_the_close` uploads 3 MiB to a server that answered `413` immediately and checks that the client still reads the `413` and then a clean EOF.
Removing the unread-body rule fails it and `test_unread_request_body_closes_the_connection_instead_of_misparsing_it`.

### Disconnect, half-close, and errors

`connection_lost` marks the active cycle disconnected and wakes it, so a `receive()` blocked after the request body returns `http.disconnect`, and the next `send()` raises `ClientDisconnected`.
`eof_received` is the harder case, because a TCP FIN cannot tell a full close from `shutdown(SHUT_WR)`.
RFC 9112 Section 9.6 says "a TCP connection that is half-closed by the client does not delimit a request message, nor does it imply that the client is no longer interested in a response", which argues for serving the response; ASGI apps that wait on `receive()` for a disconnect (long polls, SSE) need the FIN to count as a disconnect, because the server may never write again to learn about a dead peer.
The default here is the second (EOF means gone, and `eof_received` returns false so the transport closes, like Uvicorn's `eof_received` that does nothing and so returns `None`), and `ServerConfig(honor_half_close=True)` selects the first; with the default, `printf 'GET / ...' | nc host port` style clients that send a request and immediately half-close can lose the response, which is the same trade Uvicorn makes (`test_client_eof_is_a_disconnect_by_default_and_the_transport_closes` and `test_client_half_close_still_receives_the_full_response`).

Application errors follow ASGI's only honest options.
If the app raises (or returns) before `http.response.start`, the server sends `500 Internal Server Error` with `connection: close`; if the response already started, the status line is already on the wire, so the server closes the transport without the terminating chunk, and a chunked client sees an incomplete message instead of a truncated body presented as complete (RFC 9112 Section 8; `test_app_exception_after_response_start_truncates_instead_of_lying`).
`ClientDisconnected` raised out of the app is swallowed silently, as the spec requires, and every other exception is appended to `server.errors` so tests can assert on it.

### Timers and request-head limits

Two timers guard the connection state before the app is involved.
The idle timer (`keep_alive_timeout`, 5.0 s) is armed at accept and after each response, cancelled by any received byte, and closes the connection silently when it fires, which RFC 9112 Section 9.5 allows ("a client, server, or proxy MAY close the transport connection at any time").
The header timer (`header_timeout`, 10.0 s) is armed at the first byte of a request and cancelled when h11 produces the `Request` event; if it fires, the server answers `408 Request Timeout` and closes (RFC 9110 Section 15.5.9), and the matching test also proves that a prompt request is not hit by a stale timer.
There is no body timer and no maximum body size in this server: a client that sends the head and then trickles a body holds a task and a connection, and size limits belong in the application or a proxy (see Security and robustness).

### Lifespan manager

`LifespanManager.startup()` queues `{"type": "lifespan.startup"}`, starts a task that calls the app with the `lifespan` scope, and waits until the app sends `startup.complete` or `startup.failed` or the task ends.

Verbatim excerpt of `src/api_labs/f26_capstone_projects/minimal_asgi_server.py`, lines 342 to 354 (`LifespanManager.startup`):

```python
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
```

Three outcomes follow the spec: a failure message raises `LifespanError` and `Server.start()` never binds a socket (`test_failed_startup_raises_and_never_opens_the_listener`), a clean `startup.complete` marks the lifespan supported, and an app that raised or returned without answering is treated as lacking lifespan support and the server carries on, unless `ServerConfig(lifespan_required=True)` is set.
`shutdown()` queues `lifespan.shutdown`, waits for `shutdown.complete` or `shutdown.failed`, and joins the task.
The request-scope `state` is `dict(self.server.lifespan.state)`, a shallow copy, which the lab proves by letting a handler add a top-level key (it must not appear in the shared dict) and mutate a nested dict (it must be shared) (`test_each_request_gets_a_shallow_copy_of_the_lifespan_state`).
The `Router` implements the app side the same way Starlette's `Router.lifespan` does: receive `startup`, enter the lifespan context manager, `update` the scope's `state` with its yielded mapping when it yields one, send `startup.complete`, receive `shutdown`, exit the context, send `shutdown.complete`; any exception becomes `startup.failed` or `shutdown.failed` whose `message` is `traceback.format_exc()`, and is re-raised (starlette 1.10.0 starlette/routing.py, Router.lifespan).
The independent `asgi_lifespan.LifespanManager` 2.1.0 drives this router in `test_router_lifespan_is_compatible_with_the_asgi_lifespan_library`, so the app side is checked against a second implementation of the server side.

### Graceful shutdown and SIGTERM

`install_signal_handlers(server)` registers `server.request_shutdown` with `loop.add_signal_handler` for `SIGTERM` and `SIGINT`, which is async-signal-safe because the loop runs the handler on the loop thread, not inside the signal handler; `request_shutdown` only sets an `asyncio.Event`.
`Server.serve()` wakes on that event and calls `shutdown(grace)`:

Verbatim excerpt of `src/api_labs/f26_capstone_projects/minimal_asgi_server.py`, lines 892 to 913 (`Server.shutdown`):

```python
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
```

The order is deliberate and matches the lifespan spec's "stopped accepting connections and closed all active connections":

1. `listener.close()`: the port stops accepting, so a new connect gets `ConnectionRefusedError` (asserted in the SIGTERM test).
2. `begin_drain()` on every connection: an idle keep-alive connection (no active cycle) is closed immediately and an in-flight one is flagged so its response carries `connection: close` and the connection closes right after it.
3. `wait_for(_quiesce(), grace)` waits until the connection set is empty and every request task has finished; `grace` defaults to `None`, which waits forever.
4. On timeout, every task is cancelled and every connection aborted; `_Cycle.run` converts the cancellation into `protocol.abort()` and re-raises, so the client sees a reset instead of a half-written answer.
5. `listener.wait_closed()`, then `lifespan.shutdown()`.

Steps 2 and 5 are what the SIGTERM test pins: an idle client sees EOF, the in-flight `/slow` request completes with `connection: close`, `serve()` returns, and the recorded event list is `["slow.done", "lifespan.shutdown connections=0"]`.
The drain also waits for the staged close of step 2: a connection that finished its response half-closes and lingers until the client closes or `close_linger` expires, which is why that test takes about 1.00 s (the slowest in the file) when the client does not close until the server is done.

### The radix-tree router

A route template is static text plus two token kinds: `{name}` matches one non-empty path segment (it cannot contain `/`), and `{name:path}` matches the remainder of the path, including slashes and the empty string, and must be last.
A parameter must fill a whole segment, so `/a{id}` and `/a/{id}x` are rejected at registration, as are unbalanced braces, templates that do not start with `/`, and a catch-all that is not last.
Every method shares one tree: a node holds a dict `handlers` from method to ASGI app.

The tree is a compressed prefix tree (a radix tree): each static edge stores a string, and registering a path that shares a prefix with an existing edge splits the edge.
For the six routes in `test_prefix_compression_shares_nodes_and_splits_edges` the lab prints this tree (`RadixTree.describe()`):

```text
<root>
  /
    files/
      {rest:path} [GET]
    user
      -groups [GET]
      s [GET]
        /
          me [GET]
          {id} [GET]
            /posts [GET]
```

`/users` and `/user-groups` share the edge `user`, and the parameter node `{id}` hangs under `/users/` next to the static `me`.
Insertion walks the template tokens and splits an edge when only part of it matches:

Verbatim excerpt of `src/api_labs/f26_capstone_projects/minimal_asgi_server.py`, lines 139 to 159 (`RadixTree._insert_static`):

```python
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
```

Lookup tries, at each node, the static child chosen by the next character, then the `{param}` child, then the catch-all, and it backtracks when a branch dead-ends:

Verbatim excerpt of `src/api_labs/f26_capstone_projects/minimal_asgi_server.py`, lines 172 to 210 (`RadixTree._walk`):

```python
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
```

This is deliberately more permissive than the router that inspired the structure.
The httprouter README describes "a compressing dynamic trie (radix tree)" in which "a request can only match exactly one or no route", so it refuses overlapping patterns; this router allows `/users/me` next to `/users/{id}` and resolves the overlap by priority (static, then parameter, then catch-all), and backtracks so `GET /a/b/d` finds `/a/{x}/d` even though the static prefix `/a/b/` matched first and failed at `d` (`test_lookup_backtracks_from_a_dead_end_static_branch_into_the_param_branch`).
The price of backtracking is that "exactly one match" no longer holds structurally, so priority order is the contract, and the tree rejects the one ambiguity that cannot be resolved by order: two different parameter names at the same position (`/u/{id}` and `/u/{uid}`), two catch-all names, and a duplicate `(method, template)`.
Each node is entered at most once per lookup, because the structure is a tree, so the worst case is the size of the tree and the typical case is the length of the path in compressed edges.

Method handling is separate from path matching.
A lookup collects `allowed`, the union of the method sets of every node whose path matched, and `HEAD` falls back to a `GET` handler; if no handler matches the method but `allowed` is non-empty the router answers `405` with an `allow` header, and if no path matched it answers `404`.
RFC 9110 Section 15.5.6 requires the origin server to generate an `Allow` header in every `405` response, and the router sorts the methods so the header is deterministic and includes `HEAD` whenever `GET` is allowed: `allow: GET, HEAD, POST` in the captured `405` response.
Starlette 1.10.0 builds the same header with `", ".join(self.methods)` over a `set` (starlette 1.10.0 starlette/routing.py, Route.handle), so its order is unspecified.
A method fall-through also works across nodes: with `GET /u/me` and `DELETE /u/{id}` registered, `DELETE /u/me` reaches the `{id}` handler with `id="me"`, and `PATCH /u/me` gets `405` with `allow: DELETE, GET, HEAD` (`test_method_fallthrough_finds_the_param_route_when_the_static_node_lacks_the_method`).

Three behaviors are deliberate and documented as pitfalls: a trailing slash is a different route with no redirect (Starlette's `redirect_slashes` redirects, and httprouter redirects by default); the router matches the already-decoded `scope["path"]`, so `/files/a%2Fb` against `/files/{name}` is a `404`; and a catch-all does not normalize dot segments, so `/files/%2e%2e/%2e%2e/etc/passwd` delivers the parameter `../../etc/passwd` to the handler.

For cost, Starlette's `Router.app` loops over `self.routes` and calls each route's `matches`, which runs a compiled regex per route until one fully matches (starlette 1.10.0 starlette/routing.py, Router.app and Route.matches).
`test_lookup_cost_does_not_grow_with_route_count_unlike_a_linear_scan` registers 1000 routes of the form `/r{i}/{id}` in both and looks up the last one: Starlette calls `Route.matches` exactly 1000 times, while the radix tree enters 6 nodes.

## Numbers and limits

| Quantity | Value | Source or measurement |
| --- | --- | --- |
| h11 request-head cap | `16384` bytes, then `431` | h11 0.16.0 `DEFAULT_MAX_INCOMPLETE_EVENT_SIZE`; lab uses `max_header_bytes=1024` with a 2000-byte header and gets `431` |
| Buffered request body before `pause_reading()` | `65536` bytes (`max_buffered_body`) | lab `ServerConfig`; test with limit `10` pauses once and resumes once |
| asyncio server transport write watermarks (low, high) | `(16384, 65536)` | measured with `get_write_buffer_limits()` on CPython 3.14.6, macOS 27.3 arm64 |
| Idle keep-alive timeout | `5.0` s, silent close | lab `ServerConfig.keep_alive_timeout` |
| Request-head timeout | `10.0` s, `408` and close | lab `ServerConfig.header_timeout` |
| Linger after a staged close | `1.0` s, skipped if the peer's FIN is in | lab `ServerConfig.close_linger` |
| Drain grace | `None` (forever) by default | lab `Server.shutdown(grace)` |
| Chunk framing cost | 5 bytes for `hello` plus 5 bytes for the terminator | wire bytes `5\r\nhello\r\n` and `0\r\n\r\n` captured in the lab |
| Radix lookup, 1000 routes `/r{i}/{id}` | 4 to 6 node entries (`/r0/x` 4, `/r5/x` 5, `/r999/x` 6); 2101 nodes in the tree | `RadixTree.visits` and `node_count()`, re-measured with a scratch script on CPython 3.14.6, macOS 27.3 arm64 |
| Starlette 1.10.0 linear scan, same 1000 routes | 1000 `Route.matches` calls to reach the last route | counted by the lab test |
| Lab tests | 87 passed in 2.29 s (verification run, 2026-11-29) | `uv run --frozen pytest ... -q --durations=3`, CPython 3.14.6, macOS 27.3 arm64 (Darwin 27.3.0) |
| Mutations applied | 26 of 26 detected by at least one failing or hanging test | reported by the drafter in `report.md`; not re-run in verification, because lab checks were paused |
| ASGI versions | ASGI 3.0, HTTP spec 2.5, lifespan 2.0 | ASGI specification pages (as of 2026-11) |

Two numbers are worth reading rather than memorizing.
The 64 KiB read bound is per connection and the 16 KiB head bound is also per connection, so memory in the worst case grows with the connection count; there is no cap on connections in this server (Uvicorn has `--limit-concurrency`, which the sibling note [[Uvicorn-Internals-Server-Lifecycle-Protocols-and-Flow-Control]] dissects).
The lookup count is a property of the tree, not of a benchmark: the test counts node entries and `matches` calls, not microseconds, so it does not depend on the machine.

## Portability

| Dimension | Result | Evidence |
| --- | --- | --- |
| CPython 3.12.13 | 87 passed (drafter's run) | `uv run --frozen --python 3.12` in a private environment; 3.12.13 was the newest 3.12 available here, not the matrix's 3.12.16 |
| CPython 3.13.18 | 87 passed (drafter's run) | `uv run --frozen --python 3.13` |
| CPython 3.14.6 | 87 passed, 2.29 s | the workspace interpreter, `uv run --frozen pytest` from `labs/`, re-run in verification |
| CPython 3.14.10 | 87 passed (drafter's run) | `uv run --frozen --python 3.14.10` |
| CPython 3.15.2 | 87 passed (drafter's run) | `uv run --frozen --python 3.15.2` |
| CPython 3.15 free-threaded | 87 passed on 3.15.0b3 (GIL disabled: 1) (drafter's run) | `uv run --no-project --python 3.15t` with only the seven pinned packages the test imports; the full lock cannot be installed because `psycopg-binary==3.3.8` has no free-threaded wheel, and 3.15.2t was not available here |
| h11 0.16.0 | all pass; rejects a malformed chunk terminator | `test_chunk_terminator_garbage_is_rejected_cve_2025_43859`; the advisory lists versions before 0.16.0 as affected |
| h11 before 0.16.0 | not run | not installed; the GitHub advisory text says "Fixed in h11 0.15.0" while its metadata says patched in 0.16.0, so the exact first fixed release is inconsistent in the advisory (as of 2026-11) |
| Starlette 1.10.0, httpx 0.28.1, asgi-lifespan 2.1.0 | pass | the in-process router tests and the lifespan interoperability test |
| Uvicorn 0.54.0 | not executed against this lab; differences read from source | no spec 2.4 `OSError` on `send`, `spec_version` `"2.3"`, `eof_received` returns `None`, reads and discards an unread body; the installed file is byte-identical to the 0.54.0 tag on GitHub (checked 2026-11-29) |
| Hypercorn, Granian | not examined | see [[Hypercorn-Internals-HTTP-2-HTTP-3-QUIC-and-AnyIO-Trio-Workers\|Hypercorn]] and [[Granian-Internals-Rust-Tokio-Hyper-Engine-and-RSGI-vs-ASGI\|Granian]] |
| HTTP/1.0 | request closes the connection; unknown-length response is close-delimited | `test_http_1_0_request_gets_close_delimited_body_and_no_chunking`; h11 does not keep HTTP/1.0 connections alive even with `Connection: keep-alive` (h11 0.16.0 `_keep_alive`) |
| HTTP/2, HTTP/3 | not implemented | the ASGI scope allows `http_version` `"2"` and `"3"` (ASGI HTTP spec); a new protocol class on `h2` or `aioquic` would feed the same `receive` and `send` |
| uvloop, Windows, Linux, containers | not run | only macOS 27.3 arm64 with the stdlib loop; the Debian and Alpine legs were paused by the job brief; on Windows `install_signal_handlers` raises `NotImplementedError`, because only `_UnixSelectorEventLoop` overrides `add_signal_handler` (docstring "UNIX only") and the base `AbstractEventLoop.add_signal_handler` raises `NotImplementedError` (CPython 3.14.6 Lib/asyncio/unix_events.py and Lib/asyncio/events.py, read not run) |

## Worked example

The [implementation](../labs/src/api_labs/f26_capstone_projects/minimal_asgi_server.py) is one 934-line module with no dependency beyond `h11`: `RadixTree`, `Router`, `LifespanManager`, `ServerConfig`, `_Cycle`, `Http11Protocol`, `Server`, and `install_signal_handlers`.
The [test](../labs/tests/f26_capstone_projects/test_project_1_minimal_asgi_3_0_server_and_router_from_asyncio_sockets_and_h11.py) has 87 collected tests: 77 `unit` tests that use a loop-driven `FakeTransport` or `httpx.ASGITransport` (no sockets), and 10 `socket` tests that bind `127.0.0.1:0`.
The excerpts below are copied verbatim from those files by line range.

The acceptance test for the seed's plan is the SIGTERM drain: it covers keep-alive (an idle connection that gets a clean EOF), a request in flight at the signal, the closed listener, `Connection: close` on the last response, and the lifespan shutdown ordering, against a real loopback socket and a real `SIGTERM` delivered with `signal.raise_signal`.

Verbatim excerpt of `tests/f26_capstone_projects/test_project_1_minimal_asgi_3_0_server_and_router_from_asyncio_sockets_and_h11.py`, lines 1558 to 1617 (`test_sigterm_drains_in_flight_requests_and_runs_lifespan_shutdown_last`):

```python
@pytest.mark.socket
@pytest.mark.asyncio
async def test_sigterm_drains_in_flight_requests_and_runs_lifespan_shutdown_last() -> None:
    events: list[str] = []
    started = asyncio.Event()
    release = asyncio.Event()
    holder: list[Server] = []

    @asynccontextmanager
    async def lifespan(app: Router) -> AsyncGenerator[None]:
        yield
        events.append(f"lifespan.shutdown connections={len(holder[0].connections)}")

    router = Router(lifespan=lifespan)

    async def fast(scope: Scope, receive: Receive, send: Send) -> None:
        await respond(send, 200, b"fast")

    async def slow(scope: Scope, receive: Receive, send: Send) -> None:
        started.set()
        await release.wait()
        events.append("slow.done")
        await respond(send, 200, b"slow")

    router.add_route("/fast", fast)
    router.add_route("/slow", slow)
    server = Server(router)
    holder.append(server)
    ready = asyncio.Event()
    serve_task = asyncio.create_task(server.serve(ready, grace=5.0))
    await asyncio.wait_for(ready.wait(), 3)
    remove = install_signal_handlers(server)
    try:
        idle_reader, idle_writer = await connect(server)
        idle_writer.write(get("/fast"))
        assert (await read_response(idle_reader)).body == b"fast"
        busy_reader, busy_writer = await connect(server)
        busy_writer.write(get("/slow"))
        await asyncio.wait_for(started.wait(), 3)

        signal.raise_signal(signal.SIGTERM)

        assert await asyncio.wait_for(idle_reader.read(), 3) == b""
        with pytest.raises(ConnectionRefusedError):
            await asyncio.open_connection("127.0.0.1", server.port)
        assert not serve_task.done()
        release.set()
        resp = await read_response(busy_reader)
        assert (resp.status, resp.body, resp.header("connection")) == (200, b"slow", "close")
        assert await asyncio.wait_for(busy_reader.read(), 3) == b""
        await asyncio.wait_for(serve_task, 3)
        assert events == ["slow.done", "lifespan.shutdown connections=0"]
        await close(idle_writer)
        await close(busy_writer)
    finally:
        remove()
        if not serve_task.done():
            server.request_shutdown()
            release.set()
            await asyncio.wait_for(serve_task, 5)
```

Run from `labs/` on CPython 3.14.6, macOS 27.3 (Darwin 27.3.0, arm64):

```text
$ uv run --frozen pytest tests/f26_capstone_projects/test_project_1_minimal_asgi_3_0_server_and_router_from_asyncio_sockets_and_h11.py -q --durations=3
........................................................................ [ 82%]
...............                                                          [100%]
============================= slowest 3 durations ==============================
1.00s call     ...::test_sigterm_drains_in_flight_requests_and_runs_lifespan_shutdown_last
0.20s call     ...::test_grace_timeout_cancels_a_stuck_handler_and_still_runs_lifespan_shutdown
0.17s call     ...::test_slow_request_head_gets_408_and_a_prompt_head_does_not
87 passed in 2.29s
```

The module path in the `--durations` lines is abbreviated to `...` here; everything else is the captured output, and the run took place on the interpreter and operating system named above.

The drafter reports that each of these single-line mutations to the implementation was applied, the file was run, and the named tests failed (full list in `report.md`); the mutations were not re-run in verification, because lab checks were paused.

| Mutation | Tests that fail |
| --- | --- |
| Close after every response | keep-alive reuse, `HEAD` keep-alive, lifespan state, and others (9 of 87 fail) |
| Never pause reading on a large body | `test_request_body_buffer_over_the_limit_pauses_reading_until_the_app_reads` |
| Accept `Transfer-Encoding` with `Content-Length` | the `te-and-cl` case |
| `send()` after disconnect returns silently | the disconnect tests |
| Lifespan shutdown before the drain | the lifespan-order and SIGTERM tests |
| Grace timeout does not cancel tasks | `test_grace_timeout_cancels_a_stuck_handler_and_still_runs_lifespan_shutdown` hangs |
| No prefix split in the radix insert | tree shape, backtracking, the 1000-route cost test, and others |

## Pitfalls

> [!warning] An app that ignores the lifespan scope hangs startup
> Trigger: an ASGI app that does `await receive()` and treats every scope as `http`, run by a server that starts lifespan before it binds.
> Symptom: the process starts, logs nothing, never opens the port; this lab's own test apps hit it while the tests were being written: an app that awaits `receive()` on the `lifespan` scope never answers, and the manager keeps waiting for `startup.complete`.
> Fix: raise on any scope type you do not handle (the lifespan spec tells the server to continue without lifespan events when the app raises), and give the server a startup timeout if you cannot trust the app; this server has none, like the spec.

> [!warning] `Transfer-Encoding` plus `Content-Length` passes the parser
> Trigger: a request with both headers, behind a proxy that frames by `Content-Length` while the origin follows `Transfer-Encoding`.
> Symptom: h11 0.16.0 returns the `Request` and treats the body as chunked, so the two hops disagree about where the request ends, the classic request smuggling precondition (RFC 9112 Section 11.2).
> Fix: refuse the combination with `400` and close the connection, as `_start_cycle` does; RFC 9112 Section 6.3 item 3 says to treat it as an error.

> [!warning] A malformed chunk terminator was accepted before h11 0.16.0
> Trigger: a chunked body whose chunk is followed by two arbitrary bytes instead of CRLF, in front of a proxy that parses chunk terminators differently (CVE-2025-43859, GHSA-vqfr-h8mv-ghfj, published 2025-04-24).
> Symptom: h11 and the proxy accept the same bytes but see different request boundaries, so a request such as `GET /two` can ride inside the body of `/one` (the advisory's own example) and bypass proxy path rules.
> Fix: run h11 0.16.0 or later, which this lab pins and tests (`400` and no dispatch of `/two`); note that the advisory says both "fixed in 0.15.0" and "patched versions 0.16.0", so pin 0.16.0.

> [!warning] Closing with unread input resets the connection and loses the response
> Trigger: answering `413`, `401`, or any early final status to a large upload and then calling `close()`.
> Symptom: the client reports `connection reset` and never sees the status, because the kernel sends a reset when a socket closes with unread data (RFC 9112 Section 9.6, "the reset packet might erase the client's unacknowledged input buffers").
> Fix: half-close with `write_eof()`, keep reading and discarding until the peer closes or a timer expires, then close, as `close(linger=True)` does.

> [!warning] Treating a client FIN as a disconnect loses `shutdown(SHUT_WR)` clients
> Trigger: a client that sends its request and immediately half-closes, such as `nc` or some scripted probes, against a server whose `eof_received` returns false.
> Symptom: the app is told `http.disconnect` and the transport closes before the response, so the client gets an empty reply; the opposite choice leaves a dead long-poll client undetected until the next write fails.
> Fix: choose per deployment (`honor_half_close`); behind a proxy that never half-closes, treat FIN as disconnect.

> [!warning] A percent-encoded slash is a path separator by the time you route
> Trigger: a route like `/files/{name}` and a request for `/files/a%2Fb`.
> Symptom: `scope["path"]` is already decoded to `/files/a/b`, so the parameter does not match and the router answers `404`, while a proxy in front may have routed on the encoded form.
> Fix: route on `raw_path` and decode each segment after matching if segment boundaries matter, and never let a decoded parameter reach a file system call.

> [!warning] A trailing slash is a different route
> Trigger: registering `/items` and receiving `GET /items/`.
> Symptom: `404` with no redirect, where Starlette 1.10.0 answers with a redirect when `redirect_slashes` is on (starlette 1.10.0 starlette/routing.py, Router.app) and httprouter redirects by default.
> Fix: register both forms or add a redirect middleware; the router here keeps one rule so a path never has two meanings.

## Security and robustness

Threats, mapped to what this server does and does not do (OWASP API4:2023, Unrestricted Resource Consumption, calls an API vulnerable when limits such as execution timeouts, maximum allocable memory, maximum number of file descriptors, maximum number of processes, or maximum upload file size are missing or set inappropriately):

| Threat | Defense here | Gap |
| --- | --- | --- |
| Request smuggling (RFC 9112 Section 11.2) | h11 0.16.0 framing; refuse `Transfer-Encoding` with `Content-Length`; `501` for other transfer codings; `400` for conflicting `Content-Length`; close after every framing error | h11 accepts bare LF line endings and unfolds obsolete line folding (RFC 9112 Sections 2.2 and 5.2 allow both for recipients), measured by `test_h11_unfolds_obsolete_line_folding_and_accepts_bare_lf_terminators`; a proxy that disagrees on those is still a risk, so keep the front proxy strict |
| Response splitting (RFC 9112 Section 11.1) | h11 validates every header value; CR LF in a value raises and yields `500` | none known |
| Slowloris on the request head | `header_timeout` with `408`, `max_header_bytes` with `431` | no body timeout, no per-IP or total connection limit |
| Large or endless bodies | `max_buffered_body` pauses the socket | no maximum body size; enforce `Content-Length` limits (`413`) in the app or a proxy |
| Slow reader of a large response | `send()` blocks while the transport is above its high watermark, so the task cannot buffer without bound | no write timeout |
| Resource exhaustion by idle connections | `keep_alive_timeout` closes silent connections | no connection cap, so file descriptors are the limit |
| Path traversal through a catch-all | none by design | `{rest:path}` delivers `../../etc/passwd` unnormalized; the handler must resolve and check the path against its root |
| Lifespan misuse | `startup.failed` aborts before the port opens | no startup timeout |
| Cancellation on grace expiry | tasks cancelled and sockets aborted | `CancelledError` handling in apps is covered in [[Cancellation-Semantics-CancelledError-Swallowing-and-Shielded-Cleanup]] |

Defense in depth means this server sits behind a strict proxy that terminates TLS, normalizes the request, bounds body sizes, and limits connections; the server's own checks are the second layer, not the first.
Every refusal path closes the connection (`connection: close`, then the staged close), because after a framing error the server can no longer trust where the next request starts.
The `server.errors` list is the testing seam: nothing application-level is logged or swallowed except `ClientDisconnected`.

## The principal's view

The decision is whether to own an HTTP server at all, and for almost every service the answer is no.
Uvicorn, Hypercorn, and Granian carry TLS, HTTP/2, access logs, worker models, signal choreography, and security fixes that this project deliberately omits; owning a server means owning its CVEs, and the framing CVE in the dependency this project uses (CVE-2025-43859) shows how a small parsing leniency becomes a security incident.
What the exercise buys is the ability to evaluate those servers: you can read an incident like "clients see `502` during deploys" and know it is a drain-ordering or a `Connection: close` problem, you can tell whether an ASGI app handles `http.disconnect` and lifespan correctly, and you can write a deterministic in-process server double for contract tests.
The organizational trade-off is review surface versus control: a 934-line server is auditable in a day, but it carries your team's on-call burden for every protocol detail, while a managed server moves that burden to maintainers who ship fixes you must still track.
Choose differently when you need HTTP/2 or HTTP/3 (use `h2` or `aioquic` through Hypercorn or Granian, or put a proxy such as Envoy in front), when throughput is the constraint (a C or Rust parser and a native event loop; the sibling note [[Uvloop-and-Httptools-Internals-Libuv-and-C-HTTP-Parsing]] covers the first, [[Granian-Internals-Rust-Tokio-Hyper-Engine-and-RSGI-vs-ASGI]] the second), or when the workload is not request-response at all (streaming RPC, where gRPC's framing over HTTP/2 is the better protocol).
The router decision is separate: a radix tree wins when route count is large and lookups dominate; for tens of routes a regex list like Starlette's is simpler and its cost is invisible, so the tree is a scale or a latency decision, not a default.

## Interview questions

> [!question] L5: What are the three things an ASGI server must do for one HTTP request, and what is the lifetime of the `scope`?
>
> > [!success]- Answer
> > It builds a `scope` dict from the request head, calls `app(scope, receive, send)` once, and translates between ASGI messages and HTTP/1.1 bytes in both directions.
> > The `scope` lives for exactly one request even when the TCP connection carries many.
> > `receive()` yields `http.request` messages until `more_body` is false and then `http.disconnect`; `send()` takes `http.response.start` and then `http.response.body` messages.
> >
> > Follow-up: Which part of that translation does h11 do for you, and which parts are left to the server?

> [!question] L5: A client sends two requests on one connection; what decides whether the connection stays open after the first response?
>
> > [!success]- Answer
> > RFC 9112 Section 9.3: a `Connection: close` option closes it, HTTP/1.1 persists by default, and HTTP/1.0 closes unless keep-alive is negotiated (h11 simply never keeps HTTP/1.0 connections).
> > The server must also have read the whole request body, or it must close, and a draining server closes after the current response.
> > In this lab `response_complete()` checks h11's `MUST_CLOSE`, the client state, `SEND_BODY`, and `draining`, in that order of reasons.
> >
> > Follow-up: Why does the server add `connection: close` to the response when it is draining?

> [!question] L6: Predict the output when routes `GET /u/me` and `DELETE /u/{id}` are registered: what do `DELETE /u/me` and `PATCH /u/me` return?
>
> > [!success]- Answer
> > `DELETE /u/me` runs the `DELETE /u/{id}` handler with `scope["path_params"] == {"id": "me"}`, because the static node `me` has no `DELETE` handler and the lookup falls through to the parameter node.
> > `PATCH /u/me` returns `405 Method Not Allowed` with `allow: DELETE, GET, HEAD`, the sorted union over both matching nodes plus the implied `HEAD`.
> > `test_method_fallthrough_finds_the_param_route_when_the_static_node_lacks_the_method` asserts both.
> >
> > Follow-up: What changes if the lookup returned at the first path match without checking methods?

> [!question] L6: Debug this API: after a refactor the service starts, logs nothing, and never binds its port, so what do you check first?
>
> > [!success]- Answer
> > Whether the app handles the `lifespan` scope: an app that awaits `receive()` for every scope type waits for a `startup` message that the manager already sent, answers nothing, and the server waits for `lifespan.startup.complete` before it binds.
> > The spec says an app that does not support lifespan should raise on that scope so the server continues; apps that block instead hang startup.
> > Confirm with a dump of the running task's stack, then fix the app to raise or to complete the handshake.
> >
> > Follow-up: What startup timeout would you add, and what should the server do when it fires?

> [!question] L6: Debug this API: clients uploading large files to an endpoint that rejects them with `413` sometimes see `connection reset by peer` and never the status, and the server calls `transport.close()` right after writing the response; why, and what is the fix?
>
> > [!success]- Answer
> > Closing a TCP socket that still has unread bytes in its receive queue makes the kernel send a reset, and the reset can discard the response the client has not yet read (RFC 9112 Section 9.6).
> > The fix is the staged close: `write_eof()` to half-close, keep reading and discarding until the peer closes or a timer expires, then close fully.
> > `test_early_response_to_a_large_upload_is_delivered_before_the_close` pins it with a 3 MiB upload.
> >
> > Follow-up: What does the linger timer cost during a graceful drain, and how does the `_peer_eof` shortcut limit it?

> [!question] L6: Why does this server refuse a request with both `Transfer-Encoding` and `Content-Length`, when h11 accepts it?
>
> > [!success]- Answer
> > The two headers give two framings, and RFC 9112 Section 6.3 item 3 says `Transfer-Encoding` overrides `Content-Length` but that the message "ought to be handled as an error" because it can be a smuggling attempt.
> > h11 0.16.0 follows the override and leaves both headers visible to the app, so a proxy that frames by `Content-Length` and this origin disagree on where the request ends.
> > Refusing with `400` and closing removes the disagreement at the cost of rejecting some broken but harmless clients.
> >
> > Follow-up: Which other shapes does the lab refuse, and which does it accept on purpose (bare LF, obsolete line folding)?

> [!question] L6: Describe the SIGTERM sequence and say why lifespan shutdown must come last.
>
> > [!success]- Answer
> > Close the listener, close idle connections and mark in-flight ones to close after their response, wait for connections and request tasks, cancel and abort after a grace period, then run lifespan shutdown.
> > Handlers may still use the resources the lifespan owns (a connection pool) until their responses finish, and the spec defines `lifespan.shutdown` as sent after the server has stopped accepting and closed active connections.
> > Running it earlier lets handlers that are still in flight use resources the lifespan has already released; the lab's lifespan-order and SIGTERM tests fail when shutdown is moved before the drain.
> >
> > Follow-up: What happens to a request that takes longer than the grace period, and what does the client see?

> [!question] L7: Starlette matches routes with a list of regexes and this project uses a radix tree; when is the tree worth it, and what does backtracking cost you?
>
> > [!success]- Answer
> > The tree enters about the number of compressed edges on the path (6 nodes among 1000 routes in the lab), while Starlette 1.10.0 calls `Route.matches` for each route until one matches (1000 calls for the last).
> > It is worth it when route count is large or lookups dominate; for tens of routes the regex scan is simpler and fast enough.
> > Backtracking lets static and parameter routes overlap, but it replaces the structural guarantee of one match with an ordered priority (static, parameter, catch-all), and every overlap becomes a rule you must document and test.
> >
> > Follow-up: What registration conflicts must still be rejected, and why can they not be resolved by priority?

> [!question] L7: How would you extend this server to HTTP/2, and which parts of the ASGI surface change?
>
> > [!success]- Answer
> > Add a second protocol class on `h2` (sans-I/O like h11) that maps each stream to one scope with `http_version` `"2"`, removes pseudo-headers, and puts `:authority` first as `host`; the app-facing `receive` and `send` stay identical.
> > The server-level pieces (lifespan, drain, router) are unchanged, but flow control becomes per stream and per connection, `Connection: close` becomes `GOAWAY`, and pipelining ordering no longer applies because streams are concurrent.
> > ALPN or `Alt-Svc` selects the protocol, and Hypercorn and Granian already do this.
> >
> > Follow-up: How would a single slow stream be kept from blocking the connection's flow-control window?

> [!question] L7: A team wants to ship this server to production because it is only 934 lines; what do you say?
>
> > [!success]- Answer
> > The line count measures the happy path; the cost is the protocol surface it omits (TLS, HTTP/2, body limits, connection limits, access logging, worker supervision) and the ongoing security maintenance of parser behavior such as CVE-2025-43859.
> > Keep the project as a test double and a teaching tool, and run a maintained ASGI server behind a strict proxy.
> > If a custom server is truly needed, list the decisions this lab makes explicit (half-close, unread bodies, framing refusals) and write each as a test before shipping.
> >
> > Follow-up: What would you require in a pre-production review of a custom HTTP server?

## Related

Prerequisites: [[The-Staff-Principal-and-Distinguished-API-Engineering-Bar]]

Next: [[Project-2-Google-AIP-Compliant-Resource-API-with-Cursors-Filtering-ETags-and-RFC-9457]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/04-FastAPI]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/16-Asyncio-Deep-Dive]], [[ASGI-3-0-Callable-Contract-Scope-Receive-and-Send]], [[ASGI-HTTP-and-Disconnect-Event-Lifecycle]], [[ASGI-Lifespan-Protocol-Startup-Shutdown-and-Scope-State]], [[Starlette-Routing-Internals-Regex-Compilation-and-Mount-Dispatch]], [[In-Process-Testing-of-ASGI-Apps-with-HTTPX-ASGITransport]], [[Uvicorn-Internals-Server-Lifecycle-Protocols-and-Flow-Control]], [[Graceful-Shutdown-SIGTERM-Drain-Windows-and-Kubernetes-PreStop-Hooks]], [[End-to-End-Backpressure-TCP-Windows-ASGI-Send-Await-and-Bounded-Queues]], [[Cancellation-Semantics-CancelledError-Swallowing-and-Shielded-Cleanup]], [[HTTP-1-1-Framing-Keep-Alive-and-Chunked-Encoding]], [[HTTP-1-1-Pipelining-and-Head-of-Line-Blocking]], [[HTTP-Request-Smuggling-CL-TE-and-Desync-Mechanics]], [[CPython-Asyncio-Event-Loop-Internals-Selectors-Ready-Queue-and-Timers]], [[Project-3-Stripe-Grade-Versioned-API-and-Multi-Phase-Idempotency-Engine]], [[Project-4-Zero-Trust-OAuth-2-1-DPoP-and-Tenant-Isolated-Resource-Server]]

- Lab: `labs/tests/f26_capstone_projects/test_project_1_minimal_asgi_3_0_server_and_router_from_asyncio_sockets_and_h11.py`

## Further reading

- [ASGI specification](https://asgi.readthedocs.io/en/latest/specs/main.html): the single-callable contract, scope lifetime, and the allowed message value types.
- [ASGI HTTP and WebSocket spec](https://asgi.readthedocs.io/en/latest/specs/www.html): the `http` scope keys, chunking responsibilities, the 2.4 `OSError` rule, and `http.disconnect` semantics.
- [ASGI lifespan spec](https://asgi.readthedocs.io/en/latest/specs/lifespan.html): startup, shutdown, the "continue if the app raises" rule, and `state` as a shallow copy.
- [RFC 9112](https://www.rfc-editor.org/rfc/rfc9112.html): Sections 2.2, 3.2.2, 5.2, 6.3, 7.1, 8, 9.3, 9.3.2, 9.5, 9.6, and 11 are the ones this project implements.
- [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html): Sections 6.6.1 (`Date`), 10.1.1 (`Expect`), 15.2.1 (`100 Continue`), 15.5.6 (`405` and `Allow`), and 15.5.9 (`408`).
- [RFC 6585](https://www.rfc-editor.org/rfc/rfc6585.html): Section 5 defines `431 Request Header Fields Too Large`.
- [asyncio Transports and Protocols](https://docs.python.org/3/library/asyncio-protocol.html): `eof_received`, write watermarks, `write_eof`, and the callback contract the protocol class implements.
- [h11 0.16.0 `_connection.py`](https://github.com/python-hyper/h11/blob/v0.16.0/h11/_connection.py): `_body_framing`, `_keep_alive`, `next_event`, and the response header clean-up.
- [GHSA-vqfr-h8mv-ghfj](https://github.com/advisories/GHSA-vqfr-h8mv-ghfj): CVE-2025-43859, the h11 chunk-terminator leniency that enables request smuggling behind a mismatched proxy.
- [uvicorn 0.54.0 `h11_impl.py`](https://github.com/Kludex/uvicorn/blob/0.54.0/uvicorn/protocols/http/h11_impl.py): the reference implementation compared throughout, including `RequestResponseCycle` and shutdown.
- [starlette 1.10.0 `routing.py`](https://github.com/Kludex/starlette/blob/1.10.0/starlette/routing.py): `Router.app`, `Route.matches`, `Route.handle`, and `Router.lifespan`.
- [httprouter README](https://github.com/julienschmidt/httprouter): the radix-tree router design (priorities, catch-all parameters, one match per request) this project adapts.
- [OWASP API4:2023](https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/): the resource limits a server and an API are expected to set.
