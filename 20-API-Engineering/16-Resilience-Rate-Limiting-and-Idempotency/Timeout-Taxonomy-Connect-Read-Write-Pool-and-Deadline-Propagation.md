---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc5482.html"
  - "https://raw.githubusercontent.com/grpc/grpc/master/doc/PROTOCOL-HTTP2.md"
  - "https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/router_filter"
  - "https://www.w3.org/TR/baggage/"
  - "https://github.com/encode/httpx/tree/0.28.1"
  - "https://github.com/encode/httpcore/tree/1.0.9"
  - "https://www.rfc-editor.org/rfc/rfc9000.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/networking/ip-sysctl.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/net/tcp.h"
  - "https://man7.org/linux/man-pages/man7/tcp.7.html"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/config/route/v3/route_components.proto"
  - "https://nginx.org/en/docs/http/ngx_http_core_module.html"
  - "https://api-security.owasp.org/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2007-6750"
  - "https://blog.cloudflare.com/how-and-why-the-leap-second-affected-cloudflare-dns/"
  - "https://aws.amazon.com/message/5467D2/"
  - "https://sre.google/sre-book/addressing-cascading-failures/"
  - "https://docs.python.org/3/library/time.html#time.monotonic"
  - "https://docs.python.org/3/library/asyncio-task.html#asyncio.timeout"
  - "https://docs.python.org/3.14/using/cmdline.html#cmdoption-X"
  - "https://peps.python.org/pep-0567/"
  - "https://grpc.io/docs/guides/deadlines/"
  - "https://docs.aiohttp.org/en/stable/client_reference.html"
  - "https://curl.se/docs/manpage.html"
  - "https://stripe.com/blog/idempotency"
---

# Timeouts Across the API Call Graph: Connect, Read, Write, Pool Timeouts in httpx (0.28.1) and End-to-End Deadline Budget Propagation

> [!summary] Claim
> `httpx` (0.28.1) decomposes socket lifecycle delays into four distinct phase timeouts (`connect`, `read`, `write`, `pool`), but because its `read` timeout is an idle per-read timer rather than a total transaction cap, unpropagated per-hop timeouts across a distributed call graph allow trickle attacks and orphaned downstream execution; bounding end-to-end latency requires propagating remaining deadline budgets through async `ContextVar` storage, dynamically clamping downstream timeouts, and short-circuiting expired requests before dispatch.

Part of [Resilience Rate Limiting and Idempotency](README.md) in [API Engineering](../README.md).

## TL;DR

`httpx` (0.28.1) defaults to a 5.0-second timeout across `connect`, `read`, `write`, and `pool` phases, packaging them in `request.extensions["timeout"]` for `httpcore` (1.0.9) to enforce via `anyio.fail_after` (`trio.fail_after` under Trio).
In a distributed call graph, every ingress boundary must establish or inherit an absolute monotonic deadline budget, propagate remaining duration in outbound headers (`X-Request-Deadline-Ms`), and clamp downstream timeouts to `min(configured_timeout, remaining_deadline)`.
The HTTP client `read` timeout is an idle timer between consecutive socket reads rather than a total transaction cap, which allows slowloris trickle responses to hang clients indefinitely unless an enclosing deadline also covers the body read, which `httpx` performs after the transport has returned.
`ConnectTimeout` and `PoolTimeout` are unconditionally safe to retry because no request bytes reached the server application, whereas `ReadTimeout` and `WriteTimeout` on non-idempotent methods (`POST`, `PATCH`) cannot be retried safely without an idempotency key.
Do not propagate deadline budgets or use aggressive socket timeouts for inherently unbounded connections such as Server-Sent Events, WebSockets, or multi-gigabyte chunked export streams.

## Mental model

```mermaid
sequenceDiagram
    autonumber
    participant Client
    participant Gateway as API Gateway<br/>(Deadline: 500ms)
    participant SvcA as Service A<br/>(Budget: 480ms)
    participant SvcB as Service B<br/>(Budget: 260ms)
    participant SvcC as Service C<br/>(Downstream)

    Client->>Gateway: POST /orders<br/>X-Request-Deadline-Ms: 500
    Note over Gateway: Monotonic deadline set.<br/>Elapsed: 15ms. Transit buffer: 5ms.
    Gateway->>SvcA: POST /internal/orders<br/>X-Request-Deadline-Ms: 480
    Note over SvcA: ContextVar stores remaining budget.<br/>Processing takes 215ms. Transit buffer: 5ms.
    SvcA->>SvcB: POST /payments/authorize<br/>X-Request-Deadline-Ms: 260
    Note over SvcB: SvcB stalls on DB lock.<br/>Clock advances past 500ms.
    Gateway-->>Client: 504 Gateway Timeout (at t = 500ms)
    Note over SvcB: Remaining deadline <= 0ms.<br/>Short-circuit: reject call to SvcC!
    SvcB--xSvcC: Dispatch aborted (No orphaned execution)
```

The sequence illustrates a distributed call graph operating under end-to-end deadline budget propagation.
When an incoming request reaches the API Gateway, the gateway extracts the inbound budget or initializes a monotonic deadline timestamp from its service-level agreement.
Before issuing any outbound request to Service A, the gateway calculates its remaining budget, subtracts a network transit safety buffer, injects the reduced budget into `X-Request-Deadline-Ms`, and clamps its client socket timeouts.
Service A receives the request, binds the remaining budget into an async `ContextVar`, performs internal computation, and repeats the decrement and clamping process before calling Service B.
When Service B encounters a delay that exhausts the remaining budget, the gateway reaches its deadline and immediately returns `504 Gateway Timeout` to the external client.
Critically, because Service B continuously checks the monotonic deadline in its async context, it aborts further downstream dispatches to Service C, preventing cascading queue congestion and orphaned resource consumption across the back half of the system.

## How it works

### The Four Dimensions of Client Timeouts in httpx 0.28.1

HTTP clients historically treated timeout configuration as a single scalar floating-point value.
Under `requests` (2.34.2), passing `timeout=5.0` applies the same 5.0 seconds separately to the connect and to each socket read (a `(connect, read)` tuple sets them apart), and omitting it leaves `timeout=None`, permitting requests to hang indefinitely (requests 2.34.2 requests/sessions.py, Session.request).
In `httpx` (0.28.1), timeout configuration is represented by `httpx.Timeout` (httpx 0.28.1 httpx/_config.py, Timeout), which divides execution into four explicit lifecycle phases:

```python
class Timeout:
    def __init__(
        self,
        timeout: TimeoutTypes | UnsetType = UNSET,
        *,
        connect: None | float | UnsetType = UNSET,
        read: None | float | UnsetType = UNSET,
        write: None | float | UnsetType = UNSET,
        pool: None | float | UnsetType = UNSET,
    ) -> None: ...
```

By default, `DEFAULT_TIMEOUT_CONFIG = Timeout(timeout=5.0)` (httpx 0.28.1 httpx/_config.py, DEFAULT_TIMEOUT_CONFIG) assigns exactly 5.0 seconds to all four phases.
When a request is sent, `BaseClient._set_timeout` (httpx 0.28.1 httpx/_client.py, BaseClient._set_timeout) serializes these values into a dictionary and stores them in the request extensions dictionary, but only if the request does not already carry a `"timeout"` extension:

```python
request.extensions = dict(**request.extensions, timeout=timeout.as_dict())
```

The underlying HTTP engine, `httpcore` (1.0.9), unpacks `request.extensions["timeout"]` during each step of the transport lifecycle.
Understanding where these four timers start and stop is critical to diagnosing distributed failures:

```
+-----------------------------------------------------------------------------------------+
|                                    httpx Request Flow                                   |
+-------------------+-------------------+------------------------+------------------------+
| 1. Pool Timeout   | 2. Connect Timeout| 3. Write Timeout       | 4. Read Timeout        |
| ConnectionPool    | DNS + TCP SYN     | Write Headers +        | Wait for Headers +     |
| Queue Acquisition | + TLS Handshake   | Stream Body Chunks     | Read Body Chunks (Idle)|
+-------------------+-------------------+------------------------+------------------------+
|<-- pool_timeout ->|<-- connect_to. -->|<--- write_timeout ---->|<---- read_timeout ---->|
```

### 1. Pool Timeout (`pool`)

The pool timeout governs the maximum time a request may wait in memory to acquire an active connection slot from `httpcore.ConnectionPool`.
A bare `httpx.Limits()` defaults to `max_connections=None` and `max_keepalive_connections=None` (unlimited) with `keepalive_expiry=5.0` (httpx 0.28.1 httpx/_config.py, Limits); the clients use `DEFAULT_LIMITS = Limits(max_connections=100, max_keepalive_connections=20)` (httpx 0.28.1 httpx/_config.py, DEFAULT_LIMITS).
The 100-connection limit is per pool, that is per client across all origins, not per origin; when every slot is busy, subsequent calls queue in memory.
In `httpcore` (1.0.9), `AsyncConnectionPool.handle_async_request` extracts the pool timeout and waits for a connection (httpcore 1.0.9 httpcore/_async/connection_pool.py, AsyncConnectionPool.handle_async_request; simplified excerpt, three non-adjacent lines):

```python
timeouts = request.extensions.get("timeout", {})
timeout = timeouts.get("pool", None)
connection = await pool_request.wait_for_connection(timeout=timeout)
```

The waiter pauses on an internal `AsyncEvent` (httpcore 1.0.9 httpcore/_synchronization.py, AsyncEvent).
On the asyncio backend, `AsyncEvent.wait` executes `with anyio.fail_after(timeout): await self._anyio_event.wait()` inside `map_exceptions({TimeoutError: PoolTimeout})`; on Trio it uses `trio.fail_after` and maps `trio.TooSlowError`.
If a free connection is not handed to the waiter before the timer expires, `anyio` raises `TimeoutError`, which `httpcore` maps to `httpcore.PoolTimeout`.
In `httpx`, `map_httpcore_exceptions` (httpx 0.28.1 httpx/_transports/default.py, map_httpcore_exceptions) translates this into `httpx.PoolTimeout`.
A pool timeout indicates client-side concurrency saturation; no network packets have been generated, and no TCP handshake has been initiated.

### 2. Connect Timeout (`connect`)

The connect timeout encompasses the complete socket establishment phase prior to transmitting application HTTP bytes.
This includes asynchronous domain name resolution (`getaddrinfo`), the TCP three-way handshake (`SYN`, `SYN-ACK`, `ACK`), and the cryptographic TLS handshake (`ClientHello`, `ServerHello`, certificate verification, and key exchange).
Through an HTTPS-tunnelling proxy the budget splits: the `CONNECT` request and response travel through the proxy connection as an ordinary request carrying the original `timeout` extension, so they are bounded by `write` and `read`, and only the TLS upgrade inside the tunnel uses `connect` (httpcore 1.0.9 httpcore/_async/http_proxy.py, AsyncTunnelHTTPConnection.handle_async_request).
In `httpcore` (1.0.9), `AsyncHTTPConnection._connect` retrieves `timeouts.get("connect", None)` and invokes the network backend (httpcore 1.0.9 httpcore/_async/connection.py, AsyncHTTPConnection._connect):

```python
stream = await self._network_backend.connect_tcp(**kwargs)
```

`AnyIOBackend.connect_tcp` wraps `anyio.connect_tcp`, which performs the `getaddrinfo` lookup and the TCP handshake, in one `anyio.fail_after(timeout)` (httpcore 1.0.9 httpcore/_backends/anyio.py, AnyIOBackend.connect_tcp).
The TLS handshake then runs in `AnyIOStream.start_tls` under a second, separate `anyio.fail_after(timeout)` with the same `connect` value (httpcore 1.0.9 httpcore/_backends/anyio.py, AnyIOStream.start_tls), so DNS plus TCP plus TLS can take up to twice `connect` before `httpcore.ConnectTimeout` fires; that maps to `httpx.ConnectTimeout`.
Without a client-level connect timeout, an unreachable remote IP triggers operating system TCP SYN retransmissions.
On Linux, `net.ipv4.tcp_syn_retries` defaults to 6; `tcp(7)` gives "retrying for up to approximately 127 seconds" (1 + 2 + 4 + 8 + 16 + 32 s of retransmission gaps plus a final 64 s wait), and the current kernel documentation, which adds `tcp_syn_linear_timeouts = 4`, gives a final timeout "after 131seconds" (Linux ip-sysctl.rst, tcp_syn_retries, as of 2026-11).

### 3. Write Timeout (`write`)

The write timeout limits the duration of individual socket write operations when sending request data to the server.
`AsyncHTTP11Connection._send_request_headers` and `AsyncHTTP11Connection._send_request_body` each read `timeouts.get("write", None)` and pass it through `_send_event` to `AsyncNetworkStream.write` (httpcore 1.0.9 httpcore/_async/http11.py, AsyncHTTP11Connection._send_event).
`AnyIOStream.write` wraps each send in `with anyio.fail_after(timeout): await self._stream.send(buffer)` (httpcore 1.0.9 httpcore/_backends/anyio.py, AnyIOStream.write).
A write timeout does not bound the total duration of uploading a massive file.
Instead, it bounds each individual `send` of one serialized event, which stalls only while the socket send buffer cannot accept the bytes.
If network path congestion or server receive window exhaustion (`TCP ZeroWindow`) prevents the client from draining its outbound buffer for longer than `write` seconds, `httpx.WriteTimeout` is raised.

### 4. Read Timeout (`read`)

The read timeout governs waiting for response data from the server.
`AsyncHTTP11Connection._receive_response_headers` and `AsyncHTTP11Connection._receive_response_body` read `timeouts.get("read", None)` and pass it to `_receive_event`, which calls `self._network_stream.read(self.READ_NUM_BYTES, timeout=timeout)` with `READ_NUM_BYTES = 64 * 1024` (httpcore 1.0.9 httpcore/_async/http11.py, AsyncHTTP11Connection._receive_event).
`AnyIOStream.read` runs `with anyio.fail_after(timeout): return await self._stream.receive(max_bytes)` (httpcore 1.0.9 httpcore/_backends/anyio.py, AnyIOStream.read).
The critical mechanism to understand is that `read` is an idle timer, not a total transaction timeout.
A fresh timer is armed for each `receive` call, while waiting for the status line and headers and then for every body chunk.
The header phase is capped in size, not time: `h11` rejects incomplete header data beyond `MAX_INCOMPLETE_EVENT_SIZE = 100 * 1024` bytes (httpcore 1.0.9 httpcore/_async/http11.py, AsyncHTTP11Connection.MAX_INCOMPLETE_EVENT_SIZE), while the body has no cap at all.
If a malicious or degraded server trickles 1 byte every 4.9 seconds against a 5.0-second `read` timeout, each individual socket read completes in 4.9 seconds and the next read arms a new timer.
A 100,000-byte body delivered under this trickle pattern holds the connection, client task, and pool slot for 100000 x 4.9 s = 490000 s, about 136 hours, without ever triggering `httpx.ReadTimeout`.
The lab reproduces this over a real loopback socket: a server sending 10 bytes 50 ms apart completes under `httpx.Timeout(5.0, read=0.2)` in more than 0.4 s, twice the read timeout (`test_real_socket_read_timeout_is_idle_not_total`).

### Total Timers in Other Clients, and What `httpx` Lacks

The idle-versus-total distinction is a property of each client, so check it before porting a timeout value between libraries (quotes below as of 2026-11).
`curl` separates the two: `--connect-timeout` "only limits the connection phase" and is complete once "the DNS lookup and requested TCP, TLS or QUIC handshakes are done", while `-m, --max-time` sets "the maximum time in seconds that you allow each transfer to take" and is reset each time the transfer is retried under `--retry` (curl manual, `curl.se/docs/manpage.html`).
`aiohttp` exposes `ClientTimeout(total=None, connect=None, sock_connect=None, sock_read=None)`: `total` is the "total number of seconds for the whole request", `sock_read` is the "maximal number of seconds for reading a portion of data from a peer" (an idle timer like `httpx` `read`), and `connect` also counts waiting for a free pooled connection, which `httpx` reports separately as `pool` (aiohttp client reference, `ClientTimeout`).
`httpx` 0.28.1 has four per-phase timers and no `total`, because `httpx.Timeout` only accepts `timeout`, `connect`, `read`, `write`, and `pool` (httpx 0.28.1 httpx/_config.py, Timeout).
An overall bound therefore lives outside the client, in an enclosing `asyncio.timeout` or `anyio.fail_after`, as the lab does below.
`asyncio.timeout(delay)` was added in Python 3.11 and cancels the current task, converting the `CancelledError` into `TimeoutError` (Python docs, `asyncio-task`, `asyncio.timeout`).

### The Distributed Call Graph Dilemma: Cascading Orphaned Execution

When microservices communicate across an internal call graph without end-to-end deadline propagation, static per-hop timeouts cause catastrophic failure cascades during upstream latency spikes.
Consider an edge gateway with a client SLA timeout of 1000 milliseconds calling Service A, which calls Service B with a static 2000-millisecond timeout:

```
[Client] ---> (t=0ms) ---> [Gateway (timeout=1000ms)]
                               |
                               v (t=10ms)
                           [Service A (timeout=2000ms)]
                               |
                               v (t=20ms)
                           [Service B (timeout=2000ms)]
                               |
                               v (t=30ms)
                           [Slow Database Query (takes 1800ms)]
```

At `t = 1000ms`, the edge gateway reaches its SLA timeout, closes the client connection, and returns `504 Gateway Timeout` to the external user.
However, Service A and Service B have no visibility into the gateway's timeout.
Service B continues executing its database query until `t = 1830ms`, consumes database connection pool slots, processes the result, and returns a response to Service A.
Service A then processes the payload and attempts to return it to the gateway at `t = 1850ms`, only to find the gateway connection severed.
All CPU cycles, memory allocations, network bandwidth, and database transaction locks consumed between `t = 1000ms` and `t = 1850ms` represent orphaned execution.
Under load, this phenomenon triggers a death spiral: clients timeout and retry, while backend services remain backlogged processing abandoned requests, multiplying system load until total collapse occurs.

### Wire Protocols and Deadline Propagation Standards

To eliminate orphaned execution, distributed systems propagate a shared deadline budget across every network boundary.
Industry architectures employ four primary header formats:

1. `X-Request-Deadline-Ms` (an in-house convention used by this note's lab; no IETF or W3C specification defines it):
Carries the integer or floating-point duration in milliseconds remaining before the request must be abandoned.
Propagating remaining duration rather than an absolute UNIX timestamp (`time.time()`) avoids fatal clock skew errors caused by Network Time Protocol (NTP) drift between independent server clocks.

2. `x-envoy-expected-rq-timeout-ms` (Envoy Proxy Service Mesh):
Envoy's router sets this header so "the upstream host receiving the request can make decisions based on the request timeout"; it "is set on internal requests and is either taken from the" `x-envoy-upstream-rq-timeout-ms` header or the route timeout, "in that order" (Envoy router filter documentation, as of 2026-11).
Receiving services inspect this header to configure internal timeouts and cancel work when the expected budget has already elapsed.

3. `grpc-timeout` (gRPC over HTTP/2 Specification):
Defined in the gRPC HTTP/2 protocol specification (`doc/PROTOCOL-HTTP2.md`), the header takes the form `TimeoutValue TimeoutUnit`.
`TimeoutValue` is a positive integer of at most 8 ASCII decimal digits, and `TimeoutUnit` is one of `H` (hours), `M` (minutes), `S` (seconds), `m` (milliseconds), `u` (microseconds), or `n` (nanoseconds).
For example, `grpc-timeout: 250m` specifies a 250-millisecond deadline.
"If Timeout is omitted a server should assume an infinite timeout" (gRPC `doc/PROTOCOL-HTTP2.md`, Requests).
The gRPC deadlines guide adds the runtime behavior: a server "automatically cancelling a call (`CANCELLED` status) once a deadline set by the client has passed", yet "the server application is responsible for stopping any activity it has spawned", and because a deadline is a point in time, gRPC "converts the deadline to a timeout from which the already elapsed time is already deducted", which "shields your system from any clock skew issues" (gRPC guide, Deadlines, as of 2026-11).
The same guide says automatic propagation from an incoming RPC to an outgoing one is on by default in Java and Go and must be enabled explicitly in C++.

4. W3C Baggage (`baggage`):
The W3C Baggage specification (`https://www.w3.org/TR/baggage/`, a Candidate Recommendation Snapshot dated 30 May 2024, as of 2026-11) defines the `baggage` header for propagating cross-cutting context key-value pairs (`baggage: request-deadline-ms=250`).
No specification defines a deadline key, so `request-deadline-ms` is a local name, and every hop must rewrite the value because baggage is otherwise forwarded unchanged.

### In-Process Budget Management via ContextVars and Dynamic Clamping

In asynchronous Python runtimes (Starlette, FastAPI, AnyIO), deadline budgets must be stored without cross-task state contamination.
Standard global variables corrupt concurrent requests running on the same event loop.
`contextvars.ContextVar` provides task-local isolation because each asyncio task runs in a copy of the context captured when it was created (PEP 567).

Internal deadline calculations must strictly use `time.monotonic()` rather than `time.time()`.
The system wall-clock (`time.time()`) is subject to discontinuous step adjustments from NTP synchronizations, leap seconds, or manual administrator updates, which can cause a deadline to instantly appear expired or jump into the distant future.
The Python documentation defines `time.monotonic()` as "a clock that cannot go backwards" that "is not affected by system clock updates"; it does not promise a perfectly steady rate.

When making outbound calls with `httpx`, a custom transport wrapper calculates the remaining monotonic deadline and dynamically clamps the outbound request timeouts:

```python
remaining = max(0.0, deadline.expires_at - time.monotonic())
clamped_timeout = min(configured_per_call_timeout, remaining)
```

To account for serialization overhead, kernel scheduling latency, and network transit time between nodes, services subtract a transit buffer before transmitting `X-Request-Deadline-Ms` to downstream dependencies; the lab uses 5 ms, a heuristic rather than a standardized value.
Furthermore, the transport wraps the inner `handle_async_request` in `asyncio.timeout(remaining)` (added in Python 3.11) or `anyio.fail_after(remaining)`.
That wrapper alone ends when the response headers arrive: `AsyncClient.send` calls `await response.aread()` only after the transport has returned (httpx 0.28.1 httpx/_client.py, AsyncClient.send).
The lab therefore also replaces `response.stream` with a `DeadlineBoundStream` that applies the same deadline to every body chunk, which is what closes the Slowloris idle-read gap.

### Idempotency and Timeout Retry Safety

When an `httpx` timeout exception occurs, determining whether the request can be automatically retried depends strictly on the timeout taxonomy and the HTTP method semantics defined in RFC 9110 Section 9.2.2.

`PoolTimeout` and `ConnectTimeout` indicate that no HTTP request line, headers, or body bytes were transmitted to the remote server application: `httpcore` writes the request only after `connect_tcp` and `start_tls` return (httpcore 1.0.9 httpcore/_async/connection.py, AsyncHTTPConnection.handle_async_request).
Consequently, both exceptions are safe to retry across all HTTP methods, including non-idempotent operations (`POST`, `PATCH`), without risk of duplicate execution; whether a retry is wise under overload is a separate retry-budget question.

`WriteTimeout` and `ReadTimeout` indicate that the TCP connection was established and request bytes were dispatched into the network.
A `ReadTimeout` frequently occurs when the server has fully received the request, processed the business transaction (such as charging a credit card), and stalled only while formatting or transmitting the response.
Under RFC 9110 Section 9.2.2, methods defined as idempotent (`GET`, `HEAD`, `PUT`, `DELETE`, `OPTIONS`, `TRACE`) guarantee that multiple identical requests have the same intended effect as a single request, making them safe for automated retries.
RFC 9110 Section 9.2.2 states that "A client SHOULD NOT automatically retry a request with a non-idempotent method unless it has some means to know that the request semantics are actually idempotent", and that "A proxy MUST NOT automatically retry non-idempotent requests"; RFC 9112 Section 9.3.1 defers to that section for when a client can retry after a closed connection.
Retrying a `ReadTimeout` or `WriteTimeout` on a non-idempotent method (`POST`, `PATCH`) without an `Idempotency-Key` header can therefore cause duplicate charges, repeated balance deductions, or corrupted state.

One timeout is never worth retrying: the overall budget running out.
The lab raises `DeadlineExceeded`, a subclass of `httpx.TimeoutException` (so existing handlers still catch it), when the deadline has passed before dispatch, at the response headers, or mid-body, and `is_timeout_retryable` returns `False` for it for every method and key, because a retry would start with an exhausted budget.
A bare `httpx.TimeoutException` of unknown phase is treated like `ReadTimeout`, the conservative choice.

## Numbers and limits

The following table summarizes protocol defaults, configuration limits, and operational bounds governing HTTP timeouts across operating systems, libraries, and specifications:

| Parameter / Metric | Scope / Layer | Default Value | Hard Bound / Specification Limit | Source / Citation |
|---|---|---|---|---|
| `DEFAULT_TIMEOUT_CONFIG` | `httpx` (0.28.1) | `5.0s` (`all phases`) | `None` for a phase disables that timer | (httpx 0.28.1 httpx/_config.py, DEFAULT_TIMEOUT_CONFIG) (as of 2026-11) |
| `DEFAULT_LIMITS.max_connections` | `httpx` (0.28.1) | `100` per client pool, all origins | A bare `Limits()` is `None` (unlimited); bounded in practice by `RLIMIT_NOFILE` | (httpx 0.28.1 httpx/_config.py, DEFAULT_LIMITS) (as of 2026-11) |
| `DEFAULT_LIMITS.max_keepalive_connections` | `httpx` (0.28.1) | `20` | `httpcore` clamps it to `min(max_connections, max_keepalive_connections)` | (httpcore 1.0.9 httpcore/_async/connection_pool.py, AsyncConnectionPool.__init__) (as of 2026-11) |
| `requests` default timeout | `requests` (2.34.2) | `None` (`unbounded`) | Unbounded (hangs indefinitely) | (requests 2.34.2 requests/sessions.py, Session.request) (as of 2026-11) |
| Linux `tcp_syn_retries` | Linux kernel TCP | `6` retransmissions | Max `127` (`MAX_TCP_SYNCNT`); default gives ~127 s per `tcp(7)`, 131 s per current ip-sysctl.rst | Linux `ip-sysctl.rst`, `include/net/tcp.h`, `tcp(7)` (as of 2026-11) |
| Linux `tcp_retries2` | Linux kernel TCP | `15` retransmissions | Default "yields a hypothetical timeout of 924.6 seconds and is a lower bound for the effective timeout"; `tcp(7)`: "approximately between 13 to 30 minutes" | Linux `ip-sysctl.rst`, `tcp(7)` (as of 2026-11) |
| `TCP_USER_TIMEOUT` socket option | Linux socket API (since Linux 2.6.37) | `0` (use the system default) | `unsigned int` milliseconds of unacknowledged or untransmitted data before `ETIMEDOUT` | `tcp(7)`; the wire option of RFC 5482 Section 3.3 is a 15-bit value in seconds or minutes |
| Envoy `RouteAction.timeout` | Envoy router | `15s` | `0` disables; spans from end of downstream request to end of upstream response, including retries; `x-envoy-upstream-rq-timeout-ms` overrides it | Envoy `route_components.proto` (as of 2026-11) |
| `grpc-timeout` value | gRPC over HTTP/2 | Omitted means infinite | `TimeoutValue` at most 8 ASCII digits (`99999999` of the unit) | gRPC `doc/PROTOCOL-HTTP2.md`, Requests |
| Transit buffer | This note's lab | `5ms` (`transit_buffer_ms=5.0`) | Heuristic; no specification | `DeadlineAwareTransport.__init__` in the lab |
| Lab run time | Local pytest | `1.54s` for 13 tests, including a 0.5 s loopback socket test | Wall time of one run, not a benchmark | `uv run --frozen pytest ... -v` on macOS 27.3 (Darwin 27.3.0) arm64, CPython 3.14.6, 2026-11-21 |

## Portability

Timeout behavior, non-blocking I/O primitives, and socket options exhibit subtle variations across Python runtimes, HTTP protocol versions, and ASGI application servers:

| Dimension | Variant / Target | Support Status | Wire / Runtime Mechanism | Portability Caveat |
|---|---|---|---|---|
| CPython Matrix | CPython `3.12.13` | Not run here | `asyncio` event loop + `ContextVar` | `asyncio.timeout` exists since 3.11 (Python docs, `asyncio-task`), so the lab's mechanism is available; the drafter reported 10/10 on the earlier 10-test lab, which was not re-run (matrix paused 2026-11-11). |
| CPython Matrix | CPython `3.13.18` | Not run here | `asyncio` event loop + `ContextVar` | `asyncio.timeout` exists since 3.11 (Python docs, `asyncio-task`), so the lab's mechanism is available; the drafter reported 10/10 on the earlier 10-test lab, which was not re-run (matrix paused 2026-11-11). |
| CPython Matrix | CPython `3.14.6` | Supported | `asyncio` event loop + `ContextVar` | Workspace interpreter; 13/13 pass (verification run, 2026-11-21). |
| CPython Matrix | CPython `3.15.0b3` | Reported failing | Pre-release interpreter | Drafter reported collection failing on a missing `hypothesis._native` extension; not re-run. |
| Threading Model | Free-threaded (3.14t, 3.15t) | Not run | Per-thread `Context` objects | Not tested; on free-threaded builds `threading.Thread` starts with a copy of the caller's context because `-X thread_inherit_context` "defaults to 1 on free-threaded builds" (Python 3.14 command line docs). |
| Wire Protocol | HTTP/1.1 | Supported | One request at a time per connection | On any error before the exchange is complete `httpcore` closes the connection (httpcore 1.0.9 httpcore/_async/http11.py, AsyncHTTP11Connection._response_closed). |
| Wire Protocol | HTTP/2 | Supported, with a caveat | Multiplexed streams over one connection | The protocol can cancel one stream with `RST_STREAM` (RFC 9113 Section 6.4) and `CANCEL` (RFC 9113 Section 7), but `httpcore` 1.0.9 never sends `RST_STREAM`, and a read timeout or error on the shared socket marks the whole connection errored and fails every pending stream (httpcore 1.0.9 httpcore/_async/http2.py, AsyncHTTP2Connection._read_incoming_data). |
| Wire Protocol | HTTP/3 (QUIC) | Not supported | n/a | `httpx` 0.28.1 and `httpcore` 1.0.9 speak HTTP/1.1 and HTTP/2 only; a QUIC client cancels with `RESET_STREAM` and `STOP_SENDING` (RFC 9000 Sections 19.4 and 19.5) and `H3_REQUEST_CANCELLED` (RFC 9114 Section 8.1). |
| ASGI Server | Uvicorn `0.54.0` | Server side | `timeout_keep_alive=5` via an `asyncio.TimerHandle` | No per-request deadline; a client disconnect surfaces as `{"type": "http.disconnect"}` from `receive` (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, RequestResponseCycle.receive). |
| ASGI Server | Granian `2.8.7` | Server side | `--http1-header-read-timeout` (default `30_000` ms) | Bounds only the request-header read; no per-request deadline (granian 2.8.7 granian/http.py, HTTP1Settings). |

## Worked example

The worked example consists of a production-ready implementation module, `timeout_propagation.py`, and an accompanying pytest suite located at [implementation](../labs/src/api_labs/f16_resilience_rate_limiting_and_idempotency/timeout_propagation.py) and [test](../labs/tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py).

The module implements the core components: monotonic `Deadline` management, Starlette-compatible `DeadlineMiddleware` (inbound parsing, a `max_deadline_ms` ceiling, and a `504` short-circuit), `DeadlineAwareTransport` with `DeadlineBoundStream` for `httpx`, a `DeadlineExceeded` error that is never retried, and idempotency-aware retry classification.
The excerpt below is the transport half, copied byte for byte from the lab file:

```python
# Simplified excerpt: lines 213-309 of labs/src/api_labs/f16_resilience_rate_limiting_and_idempotency/timeout_propagation.py
class DeadlineExceeded(httpx.TimeoutException):
    """The caller's overall deadline budget ran out; retrying cannot succeed.

    Subclasses httpx.TimeoutException so existing handlers still catch it, but it is
    not one of httpcore's phase timeouts, and is_timeout_retryable never retries it.
    """


class DeadlineBoundStream(httpx.AsyncByteStream):
    """Response body stream that fails once the overall deadline passes.

    httpx calls transport.handle_async_request, which returns after the response
    headers, and only then reads the body; a wrapper around handle_async_request alone
    does not bound a body that trickles in under the per-read idle timer.
    """

    def __init__(self, inner: httpx.AsyncByteStream, deadline: Deadline, url: httpx.URL) -> None:
        self._inner = inner
        self._deadline = deadline
        self._url = url

    async def __aiter__(self) -> AsyncIterator[bytes]:
        chunks = self._inner.__aiter__()
        while True:
            remaining = self._deadline.remaining_seconds()
            if remaining <= 0.0:
                msg = f"Overall request deadline exceeded while reading body: {self._url}"
                raise DeadlineExceeded(msg)
            try:
                async with asyncio.timeout(remaining):
                    chunk = await anext(chunks)
            except StopAsyncIteration:
                return
            except TimeoutError as exc:
                msg = f"Overall request deadline exceeded while reading body: {self._url}"
                raise DeadlineExceeded(msg) from exc
            yield chunk

    async def aclose(self) -> None:
        await self._inner.aclose()


def _clamp_phase(configured: float | None, remaining: float) -> float:
    """Clamp one phase timeout; None (unbounded) becomes the remaining budget."""
    if configured is None:
        return remaining
    return min(configured, remaining)


class DeadlineAwareTransport(httpx.AsyncBaseTransport):
    """Transport wrapper that clamps httpx timeouts and injects deadline headers."""

    def __init__(
        self,
        transport: httpx.AsyncBaseTransport,
        transit_buffer_ms: float = 5.0,
    ) -> None:
        self.inner_transport = transport
        self.transit_buffer_ms = transit_buffer_ms

    async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
        deadline = get_current_deadline()
        if deadline is None:
            return await self.inner_transport.handle_async_request(request)

        remaining = deadline.remaining_seconds()
        if remaining <= 0.0 or deadline.is_expired():
            raise DeadlineExceeded(
                f"Overall request deadline exceeded before dispatch: {request.url}"
            )

        # Inject remaining budget to downstream hop
        downstream_ms = max(0, int((remaining - (self.transit_buffer_ms / 1000.0)) * 1000))
        request.headers[DEADLINE_HEADER] = str(downstream_ms)

        # Clamp individual operation timeouts in extensions
        raw_timeouts = request.extensions.get("timeout", {})
        request.extensions["timeout"] = {
            phase: _clamp_phase(raw_timeouts.get(phase), remaining)
            for phase in ("connect", "read", "write", "pool")
        }

        # Bound the phase up to the response headers as one total deadline
        try:
            async with asyncio.timeout(remaining):
                response = await self.inner_transport.handle_async_request(request)
        except TimeoutError as exc:
            msg = f"Overall request deadline ({remaining:.3f}s) exceeded: {request.url}"
            raise DeadlineExceeded(msg) from exc

        # Bound the body too: httpx reads it after this method returns
        if isinstance(response.stream, httpx.AsyncByteStream):
            response.stream = DeadlineBoundStream(response.stream, deadline, request.url)
        return response

    async def aclose(self) -> None:
        await self.inner_transport.aclose()
```

The test suite exercises taxonomy parsing, header extraction and grammar, the inbound ceiling, short-circuiting on depleted budgets, transport clamping, the header-phase and body-phase deadline, a real loopback socket proving that `read` is an idle timer, multi-tier call graph propagation, and retry safety classification, including that an exhausted budget is never retried.
The following output was captured during verification on macOS 27.3 (Darwin 27.3.0) arm64 using CPython 3.14.6 on 2026-11-21:

```text
$ uv run --frozen pytest tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py -v
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation/verify/labs/.venv/bin/python
cachedir: .pytest_cache
hypothesis profile 'default'
rootdir: /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation/verify/labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 13 items

tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py::test_httpx_timeout_taxonomy_and_defaults PASSED [  7%]
tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py::test_clamp_timeout_matrix PASSED [ 15%]
tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py::test_deadline_header_parsing PASSED [ 23%]
tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py::test_deadline_middleware_inbound_budget PASSED [ 30%]
tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py::test_deadline_middleware_exhausted_budget_short_circuit PASSED [ 38%]
tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py::test_deadline_aware_transport_clamping_and_propagation PASSED [ 46%]
tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py::test_deadline_exceeded_before_dispatch PASSED [ 53%]
tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py::test_slowloris_trickle_guard PASSED [ 61%]
tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py::test_multi_hop_end_to_end_propagation PASSED [ 69%]
tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py::test_is_timeout_retryable_classification PASSED [ 76%]
tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py::test_deadline_middleware_caps_untrusted_budget PASSED [ 84%]
tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py::test_deadline_bounds_trickled_response_body PASSED [ 92%]
tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py::test_real_socket_read_timeout_is_idle_not_total PASSED [100%]

============================== 13 passed in 1.54s ==============================
```

## Pitfalls

> [!warning] Pitfall 1: The Slowloris Trickle Trap (Idle Read vs Total Deadline)
> **Trigger:** Relying exclusively on `httpx.Timeout(read=5.0)` without an overarching total transaction deadline when consuming untrusted or degraded upstreams.
> **Symptom:** Upstream servers trickle 1 byte every 4.8 seconds; `ReadTimeout` never fires, worker tasks remain pinned, and connection pool slots exhaust over hours.
> **Fix:** Enclose the whole exchange, including `aread()` of the body, in a deadline using `asyncio.timeout(total_seconds)` or `anyio.fail_after(total_seconds)`; a wrapper around `handle_async_request` alone stops at the response headers, so the lab also wraps `response.stream`.
> **Incident Citation:** CVE-2007-6750 is the server-side mirror of this trap: "The Apache HTTP Server 1.x and 2.x allows remote attackers to cause a denial of service (daemon outage) via partial HTTP requests, as demonstrated by Slowloris, related to the lack of the mod_reqtimeout module in versions before 2.2.15" (NVD).

> [!warning] Pitfall 2: Orphaned Execution Death Spirals under Upstream Latency
> **Trigger:** Setting static, uncoordinated timeouts at each hop in a microservice chain (e.g., Gateway 1s -> Service A 2s -> Service B 5s).
> **Symptom:** Gateway returns `504 Gateway Timeout` to users; downstream microservices and databases continue running expensive queries for abandoned requests, causing 100% CPU utilization and outage extension.
> **Fix:** Propagate `X-Request-Deadline-Ms` on every hop, check `deadline.is_expired()` prior to invoking downstream operations, and abort early.
> **Incident Citation:** In the DynamoDB `us-east-1` event of Sunday, September 20 (2015), "a portion of the metadata service responses exceeded the retrieval and transmission time allowed by storage servers", and "Unavailable servers continued to retry requests for membership data, maintaining high load on the metadata service" (AWS summary 5467D2); Google's SRE book prescribes the fix: "servers should employ deadline propagation" and "check the deadline left at each stage before attempting to perform any more work on the request" (Site Reliability Engineering, Chapter 22).

> [!warning] Pitfall 3: Duplicate Mutations from Blind Timeout Retries on Non-Idempotent Methods
> **Trigger:** Catching `httpx.TimeoutException` indiscriminately and triggering exponential backoff retries on `POST /payments` or `POST /transfers`.
> **Symptom:** The initial request succeeded on the server but timed out on the client during response transmission (`ReadTimeout`); the retry executes a second mutation, resulting in double billing.
> **Fix:** Restrict automatic timeout retries to `ConnectTimeout` and `PoolTimeout`, or require an `Idempotency-Key` header (`[[Atomic-Idempotency-Phases-and-Failure-Recovery-Across-Network-Drops]]`) before retrying `ReadTimeout` or `WriteTimeout`.
> **Incident Citation:** No public postmortem of this exact failure was found, so none is cited; the normative rule is RFC 9110 Section 9.2.2: "A client SHOULD NOT automatically retry a request with a non-idempotent method unless it has some means to know that the request semantics are actually idempotent", and the API operator's own design rationale is Stripe's idempotency write-up: for a charge endpoint, "accidentally calling it twice would lead to the customer being double-charged, which is very bad", which is why the client "retries the request with the same ID" (Stripe engineering blog, "Designing robust and predictable APIs with idempotency", as of 2026-11).

> [!warning] Pitfall 4: Clock Skew Failures from Absolute Timestamp Propagation
> **Trigger:** Transmitting absolute wall-clock UNIX epoch timestamps (`X-Request-Deadline: 1763428900.500`) across distributed servers with unsynchronized clocks.
> **Symptom:** Server B has an NTP clock skew of +200ms relative to Server A; Server B immediately marks incoming requests as expired and rejects them with 504, causing 100% false-positive failure rates.
> **Fix:** Propagate relative remaining duration in milliseconds (`X-Request-Deadline-Ms: 350`) over the wire, and convert to monotonic time (`time.monotonic()`) inside the local process boundary.
> **Incident Citation:** Cloudflare's 2017-01-01 leap second outage: RRDNS code assumed that "time cannot go backwards", a wall-clock duration went negative, and "rand.Int63n promptly panics if its argument is negative", failing some DNS resolutions (Cloudflare blog, "How and why the leap second affected Cloudflare DNS").

## Security and robustness

Timeout architecture serves as the first line of defense against distributed denial-of-service and resource exhaustion attacks.
From an OWASP API Security perspective, API4:2023 Unrestricted Resource Consumption lists missing or inappropriate "Execution timeouts" among the limits whose absence makes an API vulnerable, because such endpoints let malicious actors monopolize server concurrency.

### Threat Modeling: Slowloris and Socket Starvation

Attackers open hundreds of concurrent connections and transmit request body bytes or consume response body bytes at excruciatingly slow intervals (e.g. 1 byte every 4 seconds).
Because standard socket read/write timeouts are re-armed on every read or write, client and server worker pools remain exhausted.
Robust architectures enforce three defensive boundaries:
- Low-level TCP user timeouts via the Linux `TCP_USER_TIMEOUT` socket option make the kernel close a connection whose transmitted data stays unacknowledged, or whose buffered data stays untransmitted behind a zero window, for longer than the given milliseconds (`tcp(7)`); it catches dead peers, not a peer that slowly acknowledges.
- Ingress proxies: nginx `client_body_timeout` and `send_timeout` (both default `60s`) are idle timers too (`client_body_timeout` is set "only for a period between two successive read operations", `send_timeout` "only between two successive write operations, not for the transmission of the whole response"), so they need a total bound beside them; Envoy's route `timeout` (default `15s`) is such a total bound from end of request to end of upstream response, and because `x-envoy-upstream-rq-timeout-ms` overrides it, an edge should not accept that header from untrusted clients.
- Client-side total deadline wrappers, as verified in the lab, wrap `AsyncBaseTransport.handle_async_request` with `asyncio.timeout(remaining)` and the response body stream with the same deadline, so cumulative execution time cannot exceed the SLA budget.

### Input Validation of Inbound Deadline Headers

Inbound headers cannot be trusted blindly.
An external attacker could send `X-Request-Deadline-Ms: 99999999` (about 27.8 hours) to trick downstream services into holding connections open for over a day, send `inf` to remove the bound entirely, or send negative values to force immediate 504 errors.
The lab's `DeadlineMiddleware` enforces these bounds (`test_deadline_header_parsing`, `test_deadline_middleware_caps_untrusted_budget`):
- Negative or zero values: Rejected immediately with `504 Gateway Timeout` and `x-deadline-exceeded: true`, before the application runs.
- Excessively large values: Clamped to the service ceiling `max_deadline_ms` (for example `15000`) when it is configured; with the default `None`, no ceiling applies.
- Malformed inputs: Non-numeric and non-finite values (`nan`, `inf`, `1e999`) and `grpc-timeout` values outside the 1-to-8-digit integer grammar are treated as absent, so `default_deadline_ms` applies.

## The principal's view

From the perspective of a Staff or Principal Engineer, timeout management is not an isolated client configuration choice; it is a system-wide distributed contract that defines how an architecture degrades under stress.

### The Fallacy of Static Client Timeouts

Teams commonly spend days debating whether downstream dependency timeouts should be 2 seconds or 5 seconds.
This framing is fundamentally flawed.
Static timeouts hardcode assumptions about a dynamic topology.
If an upstream user experience times out after 1.5 seconds, configuring a 3-second downstream timeout guarantees that any downstream work running between 1.5 and 3 seconds is wasted.
Distinguished engineers establish a strict architectural mandate: every distributed transaction is governed by a single, continuously diminishing deadline budget.
Dynamic timeout clamping (`clamped = min(configured, remaining)`) transforms static configuration into an upper bound while allowing the real-time budget to govern execution.

### Protocol Architectural Trade-offs: REST vs gRPC

When designing multi-tier microservice architectures, gRPC provides an inherent advantage over REST because deadline propagation was designed into the wire protocol from its inception (`grpc-timeout`).
In HTTP/REST architectures, deadline propagation is fragmented across custom headers (`X-Request-Deadline-Ms`), proxy-specific headers (`x-envoy-expected-rq-timeout-ms`), and W3C Baggage.
Staff engineers operating REST environments must standardize on a single header specification across the organization, mandate middleware injection across all service templates, and ensure API gateways translate edge deadlines into internal mesh headers.

### When to Decouple from Synchronous Request-Response

As a rule of thumb (a heuristic, not a measured threshold), if a business capability requires an HTTP call graph deeper than three hops, or if cumulative deadline budgets regularly exceed 3000 milliseconds, synchronous HTTP request-response is the wrong shape.
By Little's Law (in-flight requests = arrival rate x latency), every added second of latency in a synchronous chain holds proportionally more concurrent requests, connections, and pool slots at every hop, which compounds the risk of cascading failures.
Principals steer such workloads toward asynchronous event-driven patterns:
- Immediate 202 Accepted response returning a status polling URL or webhook subscription (`[[06-Bulk-Long-Running-and-Error-Contracts]]`).
- Durable queues (Kafka topics, or Celery tasks over a broker) where processing time is decoupled from client socket lifecycles.
- Asynchronous orchestration sagas with compensating transactions.

## Interview questions

> [!question] L5: Predict whether `httpx.get()` raises `ReadTimeout` when given `httpx.Timeout(5.0)` and an upstream that trickles 10 chunks separated by 3.0-second pauses.
>
> > [!success]- Answer
> > No, `client.get()` will not raise `ReadTimeout`; it will complete successfully after approximately 30 seconds.
> > In `httpx` (0.28.1), the `read` timeout is an idle socket timer that bounds the maximum delay between consecutive chunk reads, not the total duration of the HTTP response.
> > Because each 3.0-second pause is strictly less than the 5.0-second idle read threshold, every arriving chunk resets the timer.
> > `httpx` 0.28.1 has no total-timeout option, so to bound total response transfer time the caller must use `httpx.AsyncClient` inside an overarching deadline such as `asyncio.timeout(5.0)` that also covers reading the body, as the lab's real-socket test demonstrates.
> >
> > Follow-up: How would you configure `httpx` if you specifically wanted to enforce a 2.0-second connect timeout and a 10.0-second read timeout while leaving pool acquisition unbounded?

> [!question] L5: What is the architectural difference between `ConnectTimeout` and `PoolTimeout` in `httpx`?
>
> > [!success]- Answer
> > A `ConnectTimeout` occurs when attempting to establish a network socket to the remote host, covering DNS resolution, the TCP three-way handshake, or TLS negotiation.
> > A `PoolTimeout` occurs entirely inside the client process before any network socket is opened, triggered when all connections in `httpx.Limits(max_connections=N)` are in use and the request exceeds its wait time in the internal acquisition queue.
> > Therefore, a `PoolTimeout` indicates internal client concurrency exhaustion rather than network or upstream server degradation.
> > Both exceptions are safe to retry because no request data reached the remote server.
> >
> > Follow-up: If an application experiences sudden spikes in `PoolTimeout` but zero `ConnectTimeout` errors, what configuration parameters and dependency patterns should you inspect?

> [!question] L6: Debug this API: Why does downstream database CPU remain pegged at 100% after an edge gateway experiences 504 timeouts, and how does deadline propagation resolve the outage?
>
> > [!success]- Answer
> > The root cause is orphaned downstream execution resulting from the absence of end-to-end deadline budget propagation.
> > When the gateway times out after 1000ms, it severs the client connection and logs a 504, but Service A and Service B continue running under independent static timeouts (e.g. 5 seconds) to completion.
> > The database becomes congested with orphaned queries whose results will be immediately discarded upon return to the disconnected gateway.
> > The fix requires three changes: first, the gateway must inject `X-Request-Deadline-Ms` containing the remaining SLA budget; second, downstream services must store this budget in an async `ContextVar` and clamp outbound HTTP/DB timeouts; third, Service B and the database driver must check cancellation tokens and abort query execution immediately if the deadline has elapsed.
> >
> > Follow-up: How would you propagate cancellations at the transport layer in HTTP/2 compared to HTTP/1.1?

> [!question] L6: Why is it unconditionally safe to retry a `ConnectTimeout` on a `POST` request, but unsafe to retry a `ReadTimeout` without an idempotency key?
>
> > [!success]- Answer
> > A `ConnectTimeout` fails during DNS, TCP handshake, or TLS negotiation before any HTTP request line, headers, or payload bytes are transmitted onto the wire, ensuring the server has executed zero application logic.
> > A `ReadTimeout` occurs after the client has written the request and is waiting for the response; the server may have fully received the payload, processed the state mutation, and stalled only while committing the database transaction or writing the response.
> > Under RFC 9110 Section 9.2.2, `POST` is non-idempotent, meaning re-transmitting the request can cause duplicate mutations (such as double credit card charges).
> > Without an `Idempotency-Key` header allowing the server to recognize and deduplicate the retry, retrying a `ReadTimeout` is unsafe.
> >
> > Follow-up: Are `PUT` and `DELETE` requests safe to retry following a `ReadTimeout`?

> [!question] L6: Why must distributed deadline propagation across network hops transmit remaining duration in milliseconds rather than absolute UNIX epoch timestamps (`time.time()`)?
>
> > [!success]- Answer
> > Distributed servers experience clock drift and out-of-sync system clocks due to variable NTP synchronization latency and network jitter.
> > If Server A transmits an absolute epoch timestamp (`1763428900.500`) to Server B, but Server B's local clock is skewed 200ms ahead, Server B will evaluate the deadline as already expired and immediately reject valid requests with 504 errors.
> > Transmitting a relative duration (`X-Request-Deadline-Ms: 300`) isolates each server from remote clock skew.
> > Within each individual process, the duration is converted to a local monotonic timestamp (`time.monotonic()`), which guarantees steady forward progress immune to NTP step adjustments.
> >
> > Follow-up: Why is a transit safety buffer (e.g. 5ms-15ms) subtracted when formatting outbound deadline headers?

> [!question] L7: What occurs at the wire framing level when an `httpx` client cancels a request due to a deadline timeout under HTTP/2 versus HTTP/1.1?
>
> > [!success]- Answer
> > In HTTP/2, multiplexed streams share a single underlying TCP connection.
> > The protocol lets a client cancel one request by sending an `RST_STREAM` frame (RFC 9113 Section 6.4) with error code `CANCEL` (`0x8`, RFC 9113 Section 7) for that stream identifier, which leaves the connection and other streams usable.
> > `httpcore` 1.0.9 does not do this: on cancellation it only releases the stream locally (`AsyncHTTP2Connection._response_closed`), so the server is not told to stop that stream, and a `ReadTimeout` on the shared socket marks the whole connection errored and fails every pending stream (`AsyncHTTP2Connection._read_incoming_data`).
> > In HTTP/1.1, because a connection can only service one serial request at a time, timing out and abandoning an active request forces the client to close the entire TCP connection via `FIN` or `RST`, destroying keepalive efficiency and forcing a costly three-way handshake and TLS renegotiation for subsequent requests.
> >
> > Follow-up: How do HTTP/3 QUIC stream resets (`RESET_STREAM`) differ from HTTP/2 `RST_STREAM` in terms of packet loss and head-of-line blocking?

> [!question] L7: How should deadline propagation be architected in a Scatter-Gather fan-out pattern where a service queries five downstream dependencies in parallel?
>
> > [!success]- Answer
> > In a Scatter-Gather pattern, all fan-out requests inherit the parent task's remaining monotonic deadline budget simultaneously.
> > Each outbound call injects the remaining duration into its headers, and all five coroutines are gathered via `asyncio.gather` wrapped in an overall `asyncio.timeout(remaining_budget)`.
> > If one slow dependency stalls, the overall deadline fires and cancels the remaining pending tasks; an HTTP/2 client that sends `RST_STREAM` tells the slow providers to stop, but `httpcore` 1.0.9 does not, so the downstream services must also enforce the propagated deadline themselves.
> > For graceful degradation, the aggregator can consume `asyncio.as_completed` and return partial results if a minimum quorum is reached before the deadline expires.
> >
> > Follow-up: If speculative hedging is introduced (e.g. sending a redundant duplicate request after the 95th percentile latency), how must deadline clamping be adjusted for the hedged attempt?

> [!question] L7: Design an admission control and load-shedding mechanism for an ASGI application that utilizes inbound deadline headers to protect overloaded backends.
>
> > [!success]- Answer
> > The admission controller operates as the outermost ASGI middleware.
> > Upon receiving an HTTP request, it extracts `X-Request-Deadline-Ms` and measures the queue delay (the elapsed time between reverse-proxy ingress timestamp, e.g. `X-Request-Start`, and ASGI middleware invocation).
> > If the remaining budget minus queue delay is less than or equal to zero (or less than the historical minimum execution time of the target endpoint), the middleware immediately sheds the load by returning `504 Gateway Timeout` with `x-deadline-exceeded: true`, completely bypassing database connections, JSON parsing, and application business logic.
> > This ensures server CPU and thread concurrency are strictly reserved for requests that still have a mathematical chance of completing within the client's SLA window.
> >
> > Follow-up: How does LIFO (Last-In, First-Out) queue scheduling interact with deadline-based load shedding during extreme overload?

## Related

Prerequisites: [[Atomic-Idempotency-Phases-and-Failure-Recovery-Across-Network-Drops]]

Next: [[Retries-Exponential-Backoff-Full-vs-Decorrelated-Jitter-and-Stamina]]

See also: [[HTTP-Retries-and-Timeouts-with-curl]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/16-Asyncio-Deep-Dive]], [[Circuit-Breakers-State-Machines-Half-Open-Probing-and-When-Not-to-Use-Them]], [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]]

Across the vault: [[Timeouts-in-Scripts]].

- Lab: `labs/tests/f16_resilience_rate_limiting_and_idempotency/test_timeout_taxonomy_connect_read_write_pool_and_deadline_propagation.py`

## Further reading

- RFC 9110 (HTTP Semantics): Section 9.2.2 defines idempotency contracts governing timeout retry safety; Section 15.5.9 and 15.6.5 define 408 and 504 status codes.
- RFC 9112 (HTTP/1.1): Section 9.5 (Failures and Timeouts) covers closing idle and timed-out connections, and Section 9.3.1 (Retrying Requests) defers retry rules to RFC 9110 Section 9.2.2.
- RFC 9113 (HTTP/2): Section 6.4 defines `RST_STREAM`, Section 7 the `CANCEL` (`0x8`) error code, and Section 5.4.2 stream error handling.
- RFC 9000 (QUIC) Sections 19.4 and 19.5 and RFC 9114 (HTTP/3) Section 8.1: `RESET_STREAM`, `STOP_SENDING`, and `H3_REQUEST_CANCELLED` for per-request cancellation over QUIC.
- RFC 5482 (TCP User Timeout Option): Defines the TCP option that advertises a user timeout to the peer (Section 3.3 format: a 15-bit value in seconds or minutes); the Linux `TCP_USER_TIMEOUT` socket option in `tcp(7)` is the local timer it relates to.
- Site Reliability Engineering, Chapter 22 (Addressing Cascading Failures): The primary source for deadline propagation and cancellation propagation across a call stack.
- gRPC over HTTP/2 Specification (`doc/PROTOCOL-HTTP2.md`): Defines the authoritative `grpc-timeout` header grammar and unit multipliers.
- Envoy Proxy Router Filter Documentation: Details `x-envoy-upstream-rq-timeout-ms` and `x-envoy-expected-rq-timeout-ms` service mesh timeout mechanics.
- W3C Baggage Specification: Specifies cross-cutting distributed context propagation headers used by OpenTelemetry for trace-level deadline transport.
- Encode httpx (0.28.1) Source Code: `httpx/_config.py` and `httpx/_client.py` define timeout data structures and request extension injection.
- Encode httpcore (1.0.9) Source Code: `httpcore/_async/connection_pool.py`, `httpcore/_async/http11.py`, `httpcore/_async/http2.py`, and `httpcore/_backends/anyio.py` implement the pool wait, per-read and per-write timers, and HTTP/2 error handling.
