---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc1035.txt"
  - "https://www.rfc-editor.org/rfc/rfc8305.txt"
  - "https://www.rfc-editor.org/rfc/rfc9846.txt"
  - "https://www.rfc-editor.org/rfc/rfc7301.txt"
  - "https://www.rfc-editor.org/rfc/rfc6066.txt"
  - "https://www.rfc-editor.org/rfc/rfc9113.txt"
  - "https://www.rfc-editor.org/rfc/rfc7541.txt"
  - "https://www.rfc-editor.org/rfc/rfc9112.txt"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://man7.org/linux/man-pages/man7/epoll.7.html"
  - "https://docs.libuv.org/en/v1.x/design.html"
  - "https://raw.githubusercontent.com/libuv/libuv/v1.x/src/unix/linux.c"
  - "https://raw.githubusercontent.com/MagicStack/uvloop/v0.23.0/uvloop/loop.pyx"
  - "https://raw.githubusercontent.com/MagicStack/httptools/v0.9.0/httptools/parser/parser.pyx"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/model.rs"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/mod.rs"
  - "https://www.postgresql.org/docs/current/protocol-flow.html"
  - "https://www.postgresql.org/docs/current/protocol-message-formats.html"
  - "https://github.com/MagicStack/uvloop/tree/v0.23.0/vendor"
  - "https://raw.githubusercontent.com/libuv/libuv/1cfa32ff59c076ffb6ed735bbc8c18361558661f/src/unix/linux.c"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/Cargo.toml"
  - "https://www.iana.org/assignments/tls-parameters/tls-parameters.xhtml"
  - "https://www.iana.org/assignments/tls-extensiontype-values/tls-extensiontype-values.xhtml"
  - "https://tldr.fail/"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://github.com/Kludex/starlette/releases/tag/1.6.0"
  - "https://github.com/fastapi/fastapi/releases/tag/0.142.0"
---

# End-to-End Walkthrough: What Happens From curl Enter to DNS, TLS 1.3, HTTP/2 Frame, epoll, uvloop, httptools, Uvicorn, Starlette Middleware, FastAPI DI, pydantic-core, asyncpg, and Back

> [!summary] Claim
> A single `POST` crosses about ten distinct parsers and state machines, and almost every production surprise is a disagreement between two adjacent layers about framing, ordering, or lifetime, so you debug by naming the layer boundary where the bytes or the events stopped matching.

Part of [Interview Drills and Design Reviews](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: the client resolves a name (RFC 1035 message), completes one TLS 1.3 round trip with ALPN, sends HTTP/2 frames to an edge that rewrites them as HTTP/1.1 for Uvicorn's httptools protocol, which runs one ASGI task per request through Starlette middleware, FastAPI dependency injection, pydantic validation, and a pooled asyncpg query, then unwinds the same path in reverse.
- Contract rule: every hop has a framing authority (`Content-Length` or chunked in RFC 9112 Section 6.3, frame length in RFC 9113 Section 4.1, length-prefixed messages in the PostgreSQL protocol), and a request is only as safe as the weakest hop that disagrees about where a message ends.
- Trap: assuming the order you wrote the code in is the order things run; here a `yield` dependency opens before body validation fails (so an invalid request still borrows a connection) and tears down only after the response body was sent (so a slow client holds it).
- Portability: the readiness API is `epoll` on Linux and `kqueue` on macOS, Uvicorn 0.54.0 speaks HTTP/1.1 natively and HTTP/2 only through the optional `zttp` package, and this lab ran on CPython 3.14.6 only (the matrix was paused by the user on 2026-11-11).
- When not to use this model: for QUIC/HTTP/3, gRPC, or a server that terminates TLS and HTTP/2 itself (Hypercorn, Granian), the middle of the diagram changes; use the sibling server notes instead of this walkthrough.

## Mental model

```mermaid
sequenceDiagram
    participant C as curl
    participant R as DNS resolver
    participant E as Edge proxy
    participant U as Uvicorn + httptools
    participant A as Starlette + FastAPI
    participant P as pydantic-core
    participant D as asyncpg + PostgreSQL
    C->>R: UDP query (RFC 1035)
    R-->>C: A and AAAA answers
    C->>E: TCP SYN then TLS 1.3 ClientHello (SNI, ALPN h2)
    E-->>C: ServerHello ... Finished (1 RTT)
    C->>E: HTTP/2 preface, SETTINGS, HEADERS, DATA
    E->>U: HTTP/1.1 request bytes, Host from :authority
    U->>U: epoll or kqueue wakes loop, llhttp callbacks build scope
    U->>A: task runs app(scope, receive, send)
    A->>A: middleware, route match, json.loads, dependencies
    A->>P: validate_python(dict) per field
    A->>D: Parse+Describe+Flush once, then Bind+Execute+Sync
    D-->>A: DataRow, CommandComplete, ReadyForQuery
    A->>P: validate and dump_json(response_model)
    A-->>U: http.response.start and http.response.body
    U-->>E: HTTP/1.1 201 plus body
    E-->>C: HEADERS and DATA frames
    A->>A: yield dependencies tear down after the send
```

The diagram reads top to bottom as time.
The first four arrows are the network setup that happens once per connection and is amortized by keep-alive, while everything from "task runs app" down repeats for every request.
The edge hop is drawn explicitly because Uvicorn 0.54.0 does not speak HTTP/2 unless the optional `zttp` package is installed, so the frames the client sent never reach your code.
The last arrow is the one most people draw in the wrong place: a dependency with `yield` finishes after the response was sent, not before.

## How it works

### 1. Name resolution: a 34-byte UDP message

A resolver query is a 12-octet header followed by one question (RFC 1035 Section 4.1.1 and Section 4.1.2).
The header carries a 16-bit `ID`, a flags word with `QR`, a 4-bit `OPCODE`, and the recursion-desired bit `RD`, and four 16-bit counts.
The question is `QNAME` (length-prefixed labels ending in a zero-length root label), a 16-bit `QTYPE`, and a 16-bit `QCLASS`.
The lab builds the query for `api.example.test` with `QTYPE=A`, `RD=1` and `ID=0x1234`, and the result is 34 bytes: `12340100000100000000000003617069076578616d706c6504746573740000010001` (measured, `dns_query` in the lab).
Labels are limited to 63 octets and names to 255 octets (RFC 1035 Section 2.3.4), and the lab rejects a 64-octet label.
Messages over UDP are limited to 512 octets without extensions (RFC 1035 Section 4.2.1), which is why large answers set the `TC` bit and force a TCP retry.

A dual-stack client sends `A` and `AAAA` queries and does not simply wait for both.
Happy Eyeballs version 2 says to wait a "Resolution Delay" of 50 ms for the `AAAA` answer after a positive `A` answer arrives first (RFC 8305 Section 3), and to start the next connection attempt after a "Connection Attempt Delay" whose recommended default is 250 ms (RFC 8305 Section 5).
The consequence for latency work is that the first request to a name is bounded by resolver latency plus up to 50 ms of deliberate waiting, and a broken `AAAA` path costs one Connection Attempt Delay before the fallback address is tried: 250 ms with the recommended default, never less than 10 ms, with a recommended minimum of 100 ms and a recommended maximum of 2 seconds (RFC 8305 Section 5).

### 2. TCP accept and the listen queue

Uvicorn calls `loop.create_server(create_protocol, sock=sock, ssl=config.ssl, backlog=config.backlog)` and the default `backlog` is 2048 (uvicorn 0.54.0 uvicorn/server.py, `Server.startup`; uvicorn 0.54.0 uvicorn/config.py, `Config.__init__`).
The kernel completes the TCP handshake for connections in the accept queue before Python ever sees them, so a full queue shows up as client-side connect timeouts and not as application errors.
See [[TCP-Connection-Lifecycle-Keep-Alive-and-TIME-WAIT]] for the state machine.

### 3. TLS 1.3: one round trip, then ALPN decides the protocol

TLS 1.3 reaches an encrypted channel after one round trip: the `ClientHello` carries a key share, the server answers with `ServerHello`, `EncryptedExtensions`, `Certificate`, `CertificateVerify`, and `Finished`, and the client sends its own `Finished` and can send application data in the same flight (RFC 9846 Section 2, Figure 1).
RFC 9846 (July 2026) obsoletes RFC 8446, and the vault note [[TLS-1-3-Handshake-Cipher-Suites-and-ALPN-RFC-9846]] is the deep treatment.
The lab runs a real handshake between two `ssl.MemoryBIO` endpoints and records every flight.

Measured on CPython 3.14.6, macOS 27.3 arm64, OpenSSL 3.5.7, three calls of `tls13_handshake` with both sides offering `["h2", "http/1.1"]` from a throwaway script run with `uv run --frozen python` on 2026-11-28 (negotiated `TLSv1.3`, `TLS_AES_256_GCM_SHA384`, ALPN `h2`):

| Flight | Direction | Bytes | Content |
|---|---|---:|---|
| 1 | client to server | 1494 (all three runs) | `ClientHello` record |
| 2 | server to client | 1813 to 1814 (three runs) | `ServerHello`, `EncryptedExtensions`, `Certificate`, `CertificateVerify`, `Finished` |
| 3 | client to server | 80 (all three runs) | `Finished` (after which the client may send HTTP) |
| 4 | server to client | 510 to 526 (three runs) | post-handshake `NewSessionTicket` (RFC 9846 Section 4.7.1) |

The one-byte spread in flight 2 is consistent with the variable-length DER encoding of the fresh ECDSA P-256 signature in `CertificateVerify` (derived, not isolated in the lab).

What the `ClientHello` contains, parsed by the lab's `parse_client_hello` (RFC 9846 Section 4.2.2):

- Record header `0x16 0x0301`: content type handshake, and a `legacy_record_version` of `0x0301`, which RFC 9846 Section 5.1 permits only for an initial `ClientHello` (where it SHOULD be `0x0301`; every other record MUST use `0x0303`).
- `legacy_version = 0x0303` and a 32-byte `legacy_session_id`, because the client runs in middlebox compatibility mode (RFC 9846 Section 4.2.2 and Appendix E.4).
- Cipher suites `0x1302`, `0x1303`, `0x1301`; `TLS_AES_128_GCM_SHA256` (`0x1301`) is the one every implementation MUST implement (RFC 9846 Section 9.1), but OpenSSL lists `TLS_AES_256_GCM_SHA384` (`0x1302`) first and that is what the lab negotiates.
- Extensions `0, 11, 10, 35, 16, 22, 23, 13, 43, 45, 51` in the order this OpenSSL 3.5.7 emits them (measured; IANA names in that order: `server_name`, `ec_point_formats`, `supported_groups`, `session_ticket`, `application_layer_protocol_negotiation`, `encrypt_then_mac`, `extended_main_secret`, `signature_algorithms`, `supported_versions`, `psk_key_exchange_modes`, `key_share`).
- `server_name` (0) holds `api.example.test` in clear text (RFC 6066 Section 3), so SNI is visible to every on-path observer unless Encrypted Client Hello is used (not covered here).
- `application_layer_protocol_negotiation` (16) holds `h2` then `http/1.1` in descending preference (RFC 7301 Section 3.1).
- `supported_versions` (43) carries `0x0304`, and `key_share` (51) carries two groups, `0x11ec` and `0x001d`, measured here with OpenSSL 3.5.7; the IANA TLS Supported Groups registry lists 4588 (`0x11ec`) as `X25519MLKEM768` ("Combining X25519 ECDH with ML-KEM-768") and 29 (`0x001d`) as `x25519` (as of 2026-11).

The hybrid key share is why the `ClientHello` is 1494 bytes.
A 1494-byte TLS record plus 40 bytes of IPv4 and TCP headers exceeds a 1500-byte Ethernet MTU (derived arithmetic, not measured on a wire), so on a standard path this one flight is split across two TCP segments, which matters to middleboxes that assume the whole `ClientHello` arrives in the first segment.

ALPN is how the TLS layer chooses the HTTP version.
The server picks one protocol from the client's list, and the choice is definitive for the connection (RFC 7301 Section 3.2).
With a server list of `["h2", "http/1.1"]` the lab negotiates `h2`; with a server list of `["http/1.1"]` it negotiates `http/1.1`.
RFC 7301 Section 3.2 says that a server with no protocol in common SHALL send a fatal `no_application_protocol` alert, but CPython's `ssl` module over OpenSSL completes the handshake with no ALPN result instead (measured, `test_alpn_without_overlap_completes_without_protocol_in_python_ssl`), so a client must check the negotiated value itself.
A client making a request to an `https` URI uses TLS with ALPN and the identifier `h2`, and once TLS completes both sides MUST send a connection preface (RFC 9113 Section 3.2); the TLS floor for HTTP/2 is version 1.2, not 1.3 (RFC 9113 Section 9.2), so the lab's `minimum_version = TLSv1_3` is a deployment choice and not a protocol requirement.

### 4. HTTP/2 on the wire

After the handshake the client's first application bytes are the 24-octet preface `PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n` followed by a `SETTINGS` frame (RFC 9113 Section 3.4).
Every frame has a 9-octet header: a 24-bit length, an 8-bit type, 8 bits of flags, one reserved bit, and a 31-bit stream identifier (RFC 9113 Section 4.1).
The default maximum payload is 2^14 = 16,384 octets (RFC 9113 Section 4.1 and Section 6.5.2), the initial flow-control window for both the connection and each stream is 65,535 octets (RFC 9113 Section 6.9.2), and `SETTINGS_HEADER_TABLE_SIZE` starts at 4,096 octets (RFC 9113 Section 6.5.2).

The lab drives a real `h2` client into a real `h2` server (`h2_request`) for `POST /orders/42?dry_run=true` with a 21-byte JSON body.
The client emitted 166 bytes (measured): the 24-byte preface, then these frames.

| Frame | Flags | Stream | Payload bytes | Notes |
|---|---|---:|---:|---|
| `SETTINGS` | none | 0 | 42 | seven settings of 6 octets each from the `h2` defaults |
| `HEADERS` | `END_HEADERS` | 1 | 52 | no `END_STREAM`, because a body follows (RFC 9113 Section 6.2) |
| `DATA` | `END_STREAM` | 1 | 21 | the JSON body (RFC 9113 Section 6.1) |

Header compression is HPACK.
The first two bytes of the `HEADERS` payload are `0x83 0x87`, which are indexed fields (RFC 7541 Section 6.1: a leading 1 bit and a 7-bit index) for static-table entries 3 (`:method POST`) and 7 (`:scheme https`) (RFC 7541 Appendix A), so the two most common request fields cost one byte each.
See [[HPACK-Header-Compression-and-Dynamic-Table-Security]] and [[HTTP-2-Binary-Framing-and-Stream-State-Machine]].

Requests carry the target in pseudo-header fields: `:method`, `:scheme`, `:authority`, and `:path` (RFC 9113 Section 8.3.1).
A recipient MUST NOT use `Host` to determine the target URI if `:authority` is present, and a client MUST NOT send a `Host` that differs from `:authority` (RFC 9113 Section 8.3.1).

#### The edge hop: where HTTP/2 stops

A typical deployment terminates TLS and HTTP/2 at a proxy or ingress and speaks HTTP/1.1 to Uvicorn.
RFC 9113 Section 8.3.1 requires an intermediary that must build a `Host` header to use the `:authority` value, replacing any existing `Host` "to avoid potential vulnerabilities in HTTP routing".
The lab's `h2_to_http11` performs that rewrite and drops every pseudo-header, producing the 138-byte HTTP/1.1 request that the rest of the walkthrough feeds to Uvicorn:

```text
POST /orders/42?dry_run=true HTTP/1.1\r\n
Host: api.example.test\r\n
content-type: application/json\r\n
Content-Length: 21\r\n
\r\n
{"sku":"A-1","qty":3}
```

Uvicorn 0.54.0 selects `httptools` when it is importable and `h11` otherwise (uvicorn 0.54.0 uvicorn/protocols/http/auto.py, `AutoHTTPProtocol`).
Its `HTTP_PROTOCOLS` registry also lists `zttp`, and `Config(http2=True)` raises ``ValueError("HTTP/2 requires the `zttp` HTTP protocol. Install it with `pip install zttp`, ...")`` unless `http="zttp"` (uvicorn 0.54.0 uvicorn/config.py, `Config.load`; measured in `test_uvicorn_selects_httptools_and_needs_zttp_for_http2`).
`zttp` is not among the pinned lab dependencies, so the HTTP/2 path inside Uvicorn is read from `uvicorn/protocols/http/auto_zttp_impl.py` (`AutoZttpProtocol`, which picks HTTP/1.1 or HTTP/2 from the ALPN result or the cleartext preface) and was not executed here.
Feeding the HTTP/2 preface to the HTTP/1.1 protocol yields `400 Bad Request` with the body `Invalid HTTP request received.` and `connection: close`, and the ASGI app is never invoked (measured).
For servers that terminate HTTP/2 themselves see [[Hypercorn-Internals-HTTP-2-HTTP-3-QUIC-and-AnyIO-Trio-Workers]] and [[Granian-Internals-Rust-Tokio-Hyper-Engine-and-RSGI-vs-ASGI]].

### 5. The kernel wakes the event loop

An event loop sleeps in one blocking call on the OS readiness API and wakes when a socket becomes readable.
On Linux that call is `epoll_wait`, on macOS and the BSDs it is `kevent`; Python's `selectors.DefaultSelector` is `KqueueSelector` where `kqueue` exists and `EpollSelector` where `epoll` exists (CPython 3.14.6 Lib/selectors.py, `DefaultSelector`), and the lab reports `KqueueSelector` on this machine.
`epoll` supports level-triggered and edge-triggered delivery, and the manual page warns that an edge-triggered descriptor you read only partially can leave `epoll_wait` blocked while data remains (epoll(7), "Level-triggered and edge-triggered").
uvloop 0.23.0 vendors libuv 1.52.1 (submodule `vendor/libuv` at commit `1cfa32ff59c076ffb6ed735bbc8c18361558661f`, 2026-03-06), whose `uv__io_poll` registers every descriptor level-triggered, contains no `EPOLLET` at all, and reads up to 1024 events per `epoll_pwait` call (`struct epoll_event events[1024]`) (libuv 1cfa32ff src/unix/linux.c, `uv__io_poll`).
The libuv `v1.x` branch (commit `de4c8602`, as of 2026-11) differs: it sets `EPOLLET` on one descriptor only, the internal wake-up `eventfd` (`async_io_watcher`), to avoid a `read` per wakeup, and keeps everything else level-triggered (libuv v1.x src/unix/linux.c, `uv__io_poll`); a uvloop release that vendors that code inherits the change.
A libuv iteration runs timers, pending callbacks, idle and prepare handles, then blocks for I/O, then runs check and close handles, and the poll timeout is 0 whenever an idle handle is active (libuv design overview, "The I/O loop").

uvloop replaces the `asyncio` selector loop with libuv.
Its ready queue is drained by an idle handle: `Loop._on_idle` snapshots `ntodo = len(self._ready)` and runs exactly that many callbacks, so callbacks scheduled during the drain wait for the next iteration (uvloop 0.23.0 uvloop/loop.pyx, `Loop._on_idle`).
Because that idle handle stays started while `_ready` is non-empty and is stopped when it empties, libuv polls with a zero timeout while callbacks are pending and blocks only when there is nothing to run (same file, `Loop._on_idle` and `Loop._call_soon_handle`; libuv design overview).
The lab proves the structural difference: both loops wake on a readable `socketpair`, the `asyncio` loop's `_selector` has the same class name as `selectors.DefaultSelector`, and the uvloop loop has no `_selector` attribute at all (measured, `test_asyncio_and_uvloop_both_wake_on_readable_socket_but_only_asyncio_has_a_selector`).
`--loop auto` imports `uvloop` and falls back to `asyncio` (uvicorn 0.54.0 uvicorn/loops/auto.py, `auto_loop_factory`); 0.54.0 also lists a `zuvloop` loop that is not installed here.
Internals of the CPython loop are in [[CPython-Asyncio-Event-Loop-Internals-Selectors-Ready-Queue-and-Timers]] and the C parser stack is in [[Uvloop-and-Httptools-Internals-Libuv-and-C-HTTP-Parsing]].

### 6. Uvicorn and httptools build the ASGI scope

When the loop reports the socket readable, the transport reads up to its buffer size and calls `HttpToolsProtocol.data_received(data)`, which calls `parser.feed_data(data)` (uvicorn 0.54.0 uvicorn/protocols/http/httptools_impl.py, `HttpToolsProtocol.data_received`).
The parser is httptools' binding of llhttp, and it calls back in wire order (httptools 0.9.0 httptools/parser/parser.pyx, `cb_on_message_begin`, `cb_on_url`, `cb_on_header_field`, `cb_on_header_value`, `cb_on_headers_complete`, `cb_on_body`, `cb_on_message_complete`).
The lab records the order for the request above: `on_message_begin`, `on_url /orders/42?dry_run=true`, three `on_header` calls (`host`, `content-type`, `content-length`), `on_headers_complete`, `on_body 21`, `on_message_complete`.

Uvicorn's callbacks turn that into an ASGI scope (all in `HttpToolsProtocol`):

- `on_message_begin` creates the `scope` dict with `type="http"`, `asgi={"version": ..., "spec_version": "2.3"}`, `http_version="1.1"`, `scheme`, `root_path`, `state`, and an empty header list.
- `on_url` appends bytes to `self.url`, because a URL can arrive in several callbacks.
- `on_header` lower-cases the name, sets `expect_100_continue` for `Expect: 100-continue`, and appends `(name, value)` as bytes.
- `on_headers_complete` sets `method`, runs `httptools.parse_url`, percent-decodes `path` while keeping `raw_path` raw, sets `query_string`, and, if `limit_concurrency` is set and exceeded, swaps the app for a `503` responder.
  Then it builds a `RequestResponseCycle` and, in the normal case, calls `_start_asgi_task`, which runs `self.loop.create_task(cycle.run_asgi(app))` (in a fresh `contextvars.Context()` when `reset_contextvars` is configured).
  If the previous response is not complete (HTTP/1.1 pipelining, RFC 9112 Section 9.3.2) it pauses reading and queues the cycle.
- `on_body` appends to `cycle.body`, calls `flow.pause_reading()` once the buffer exceeds `HIGH_WATER_LIMIT = 65536` (uvicorn 0.54.0 uvicorn/protocols/http/flow_control.py), and sets `message_event`.
- `on_message_complete` sets `more_body = False`.

That is one `asyncio.Task` per request, created from inside a parser callback, which is why a slow endpoint never blocks the parser for other connections but a blocking call inside an `async def` stalls every connection on the loop.
The ASGI contract for the scope keys is in the ASGI HTTP specification: `http_version` is one of `"1.0"`, `"1.1"`, `"2"`, or `"3"`, `path` is percent-decoded, `raw_path` is the original bytes, and `query_string` is the percent-encoded remainder (ASGI HTTP and WebSocket protocol specification, "HTTP Connection Scope").
For this request the lab's outermost wrapper records `asgi.scope POST /orders/42 http/1.1 query='dry_run=true'`.

`RequestResponseCycle.receive()` resumes reading, waits on `message_event`, and then returns `{"type": "http.request", "body": ..., "more_body": ...}` with the buffered bytes (or `http.disconnect` once the client is gone or the response is complete); if the client sent `Expect: 100-continue` it writes `HTTP/1.1 100 Continue\r\n\r\n` on the first `receive()` call (uvicorn 0.54.0 uvicorn/protocols/http/httptools_impl.py, `RequestResponseCycle.receive`).
For the 21-byte body, the whole body arrived in one read, so the app sees one `http.request` event with `more_body=False`.
`RequestResponseCycle.send()` validates header names and values against `HEADER_RE` and `HEADER_VALUE_RE`, infers framing, and writes.
If the app supplies `content-length`, the server tracks `expected_content_length` and raises `RuntimeError("Response content longer than Content-Length")` or `("Response content shorter than Content-Length")` on a mismatch; if the app supplies neither `content-length` nor `transfer-encoding`, the server adds `transfer-encoding: chunked` unless the method is `HEAD` or the status is `204` or `304` (uvicorn 0.54.0 uvicorn/protocols/http/httptools_impl.py, `RequestResponseCycle.send`; compare RFC 9112 Section 6.3 items 1 and 6 and Section 7.1).
In a real server the default headers come from `Server.on_tick`, which once per second sets `server_state.default_headers` to a fresh `date` header plus `Config.encoded_headers`, and `Config.load` seeds those with `server: uvicorn` (uvicorn 0.54.0 uvicorn/server.py, `Server.on_tick`; uvicorn 0.54.0 uvicorn/config.py, `Config.load`); the lab's memory protocol sets only `server: uvicorn`.
After the response completes, `on_response_complete` arms the keep-alive timer with `loop.call_later(timeout_keep_alive, ...)`, and the default `timeout_keep_alive` is 5 seconds (uvicorn 0.54.0 uvicorn/config.py, `Config.__init__`).
The default framing choices are explained in [[HTTP-1-1-Framing-Keep-Alive-and-Chunked-Encoding]] and the server lifecycle in [[Uvicorn-Internals-Server-Lifecycle-Protocols-and-Flow-Control]].

### 7. Middleware: a stack of ASGI callables

`FastAPI.__call__` handles `lifespan` through its telemetry runtime, calls Starlette's `__call__` directly when the scope is not `http` or `websocket`, when telemetry is already applied, or when native telemetry is disabled, and otherwise calls Starlette's `__call__` wrapped in the native telemetry wrapper; Starlette's `__call__` lazily builds `middleware_stack` once (fastapi 0.162.0 fastapi/applications.py, `FastAPI.__call__`; starlette 1.10.0 starlette/applications.py, `Starlette.__call__`).
FastAPI overrides `build_middleware_stack` (fastapi 0.162.0 fastapi/applications.py, `FastAPI.build_middleware_stack`).
The lab walks the `.app` attributes of the built stack and measures, outermost first:

1. `ServerErrorMiddleware`
2. `ExceptionTelemetryMiddleware` (fastapi 0.162.0 fastapi/telemetry/_asgi.py, `ExceptionTelemetryMiddleware`; it arrived with the native OpenTelemetry support of FastAPI 0.142.0, PR #16403, and is absent from 0.141.0)
3. your middleware, in the order you passed it (`NamedMiddleware` twice in the lab)
4. `ExceptionMiddleware`
5. `AsyncExitStackMiddleware`
6. `APIRouter`

Two ordering facts matter.
User middleware sits outside `ExceptionMiddleware`, so an `HTTPException` raised in an endpoint becomes a response before your middleware sees it, while an exception raised in your own middleware reaches only `ServerErrorMiddleware`.
`AsyncExitStackMiddleware` sits inside all user middleware on purpose: a source comment in `build_middleware_stack` says it must come after user middleware "because those create a new contextvars context copy by using a new AnyIO task group", and that it now only closes files, because `yield` dependencies have their own exit stacks (fastapi 0.162.0 fastapi/applications.py, `FastAPI.build_middleware_stack`).
The cost and traps of the class-based alternative are in [[Why-BaseHTTPMiddleware-Hurts-Performance-Streaming-and-ContextVars]] and [[Pure-ASGI-Middleware-Onion-Architecture-and-Send-Receive-Wrapping]].

Starlette has a `max_body_size` argument and a `RequestBodyLimitMiddleware` that responds `413` `Content Too Large`; `Starlette.build_middleware_stack` inserts it right inside `ServerErrorMiddleware` when the argument is set (starlette 1.10.0 starlette/applications.py, `Starlette.__init__` and `Starlette.build_middleware_stack`; starlette 1.10.0 starlette/middleware/body_limit.py, `RequestBodyLimitMiddleware`), and the feature dates from Starlette 1.6.0 (release notes, PR #3431; absent from 1.5.0).
FastAPI 0.162.0 does not forward that argument: `FastAPI(max_body_size=10)` raises `TypeError: FastAPI.__init__() got an unexpected keyword argument 'max_body_size'` (measured), so the limit is only active if you add `Middleware(RequestBodyLimitMiddleware, max_body_size=...)` yourself, which the lab shows turning a 21-byte body into `413` with the endpoint never called.

The measured trace shows the two user middlewares entering outer then inner before the first `receive`, and exiting inner then outer at the very end, after dependency teardown.

### 8. Routing: a linear scan of compiled regexes

FastAPI 0.162.0 overrides the router loop in `APIRouter.app`, which mirrors Starlette's `Router.app` and adds a `_route_selected` telemetry hook (fastapi 0.162.0 fastapi/routing.py, `APIRouter.app`; starlette 1.10.0 starlette/routing.py, `Router.app`).
Both loop over `self.routes` and call `route.matches(scope)` on each; the first `Match.FULL` wins and gets `scope.update(child_scope)` and `route.handle(...)`, the first `Match.PARTIAL` (path matches, method does not) is remembered and handled after the scan, which yields the `405`, and otherwise the router tries a slash redirect and then the default `404`.
`Route.matches` runs the compiled `path_regex`, converts each captured string with its path convertor, and builds `child_scope` with `endpoint` and `path_params` (starlette 1.10.0 starlette/routing.py, `Route.matches`; `compile_path` builds the regex from `{name:type}` templates).
Because the scan is linear, route order matters and cost is O(number of routes) per request; see [[Starlette-Routing-Internals-Regex-Compilation-and-Mount-Dispatch]].
`APIRoute.handle` answers `405` with an `Allow` header when the method is not accepted (fastapi 0.162.0 fastapi/routing.py, `APIRoute.handle`).

### 9. FastAPI's request handler, step by step

`request_response` in FastAPI wraps the route handler (fastapi 0.162.0 fastapi/routing.py, `request_response`).
It creates the request, enters an `AsyncExitStack` stored as `scope["fastapi_inner_astack"]` (request scope), enters a nested `AsyncExitStack` stored as `scope["fastapi_function_astack"]` (function scope), awaits the handler, exits only the function stack, sends the response, and exits the request stack last.
That nesting is why a dependency declared with `Depends(..., scope="function")` tears down before the response is sent and a default dependency tears down after.

`get_request_handler` returns the coroutine that does the work, in this order (fastapi 0.162.0 fastapi/routing.py, `get_request_handler`):

1. Read the body if the route has a body field: `await request.body()` concatenates every `http.request` chunk (starlette 1.10.0 starlette/requests.py, `Request.stream` and `Request.body`).
2. Decide whether it is JSON: with a `Content-Type`, the handler parses it with `email.message.Message` and treats `application/json` and `application/*+json` as JSON; with no `Content-Type` and the default `strict_content_type=True`, it keeps the body as raw bytes (read in source, not run in the lab).
3. Decode with `await request.json()`, which is `json.loads(body)` from the CPython standard library (starlette 1.10.0 starlette/requests.py, `Request.json`).
   Malformed JSON becomes a `RequestValidationError` of type `json_invalid` with `loc=("body", <offset>)` and a `422` response, before any dependency runs (measured: `test_malformed_json_gets_422_before_any_dependency_runs`).
4. `solve_dependencies` (fastapi 0.162.0 fastapi/dependencies/utils.py): for each sub-dependency, depth first, recurse; then use the per-request cache; or run a generator dependency through `_solve_generator` on the request or function stack; or `await` an async callable; or `run_in_threadpool` a plain `def`.
   Only after sub-dependencies does it validate path, query, header, and cookie parameters through `request_params_to_args`, and then the body through `request_body_to_args`.
5. Every parameter and the body go through `ModelField.validate`, which calls `TypeAdapter.validate_python(value, from_attributes=True)` and converts a `ValidationError` into FastAPI's error list (fastapi 0.162.0 fastapi/_compat/v2.py, `ModelField.validate`).
   Errors accumulate in a list; after the endpoint-call branch the handler raises `RequestValidationError(errors, ...)` if the list is non-empty.
   The endpoint is not called when `errors` is non-empty, but the dependencies already ran, including the ones with `yield`.
6. Call the endpoint: `await dependant.call(**values)` for `async def`, or `run_in_threadpool(_run_sync_endpoint, ...)` for `def`.
7. Serialize: with a `response_model` and the default response class, `serialize_response` validates the returned value against the response field and then calls `TypeAdapter.dump_json`, producing JSON bytes in Rust in one pass, and wraps them in a plain `Response(media_type="application/json")`; otherwise it uses `jsonable_encoder` and the response class (fastapi 0.162.0 fastapi/routing.py, `serialize_response` and the `use_dump_json` branch).
   `JSONResponse.render` is `json.dumps(..., ensure_ascii=False, allow_nan=False, separators=(",", ":"))` (starlette 1.10.0 starlette/responses.py, `JSONResponse.render`).
8. `Response.__call__` sends one `http.response.start` and one `http.response.body` (starlette 1.10.0 starlette/responses.py, `Response.__call__`).

FastAPI 0.162.0 also wraps three of these steps in native telemetry spans named `fastapi.dependencies`, `fastapi.endpoint`, and `fastapi.serialization` when a tracer is configured (fastapi 0.162.0 fastapi/routing.py, `get_request_handler`; fastapi 0.162.0 fastapi/telemetry/_api.py, `_operation`).
Deeper treatments: [[APIRoute-Compilation-Signature-Inspection-and-Dependant-Construction]], [[Dependency-Injection-Engine-DAG-Resolution-and-Use-Cache-Mechanics]], [[Yield-Dependencies-AsyncExitStack-Cleanup-Timing-and-Scope]], and [[Async-Def-vs-Def-Endpoints-and-AnyIO-Threadpool-Limiter-Semantics]].

The lab's exact event sequence for one successful request (measured, 21 events) is the ground truth for the order above, and it is asserted in `test_one_request_produces_this_exact_event_sequence_across_all_layers`.

### 10. pydantic-core: where Rust runs and where it does not

A `BaseModel` validates through a `SchemaValidator` built from a core schema; for a model class the top validator is `ModelValidator`, whose `validate` hands a call from `BaseModel.__init__` to `validate_init`, then checks whether the input is already an instance of the class (returning it, or revalidating it per `revalidate_instances`), and otherwise builds a new instance through `validate_construct`, which runs the inner fields validator first (pydantic-core 2.50.4 src/validators/model.rs, `ModelValidator::validate`; source tree `pydantic-core/` at pydantic tag `v2.14.3`).
The JSON entry point is separate: `validate_json` parses with `jiter::JsonValue::parse_with_config` and then validates the parsed value with the same validator tree (pydantic-core 2.50.4 src/validators/mod.rs, `SchemaValidator::validate_json` and `_validate_json`).

The mechanism that surprises most readers: FastAPI 0.162.0 does not use `validate_json` for request bodies.
Starlette decodes JSON with the standard library, and FastAPI hands the resulting `dict` to `validate_python`.
The lab proves it by spying on both entry points for one request: `json.loads` is called once from `starlette.requests`, `ModelField.validate` is called with `input=dict` for the body, and `TypeAdapter.validate_json` is never called (measured, `test_request_json_uses_stdlib_json_and_never_pydantic_validate_json`).
Rust still does the field validation and the response `dump_json`, but the request-side JSON parse is CPython's `json`, which is a measurable share of CPU for large bodies; see [[Single-Pass-JSON-Validation-Model-Validate-JSON-vs-JSON-Loads]].

Path and query values arrive as strings, so the lab's trace shows `ModelField.validate loc=('path', 'customer_id') input=str` and `loc=('query', 'dry_run') input=str`, and `"42"` and `"true"` become `42` and `True` through lax-mode coercion; see [[Lax-vs-Strict-Validation-Modes-and-Coercion-Tables]] and the sibling drill [[Predict-the-Output-Pydantic-v2-Coercion-Validators-and-Serialization-Edge-Cases]].

### 11. asyncpg: pool, prepared statements, and the extended query protocol

The endpoint's `pool.fetchrow(...)` acquires a connection from the pool, runs the query, and releases it.
`asyncpg.create_pool` defaults are `min_size=10`, `max_size=10`, `max_queries=50000`, and `max_inactive_connection_lifetime=300.0` (measured through `inspect.signature`, asyncpg 0.32.0); `PoolConnectionHolder.acquire` reconnects a closed or expired connection before handing out a proxy (asyncpg 0.32.0 asyncpg/pool.py, `PoolConnectionHolder.acquire`).

`Connection._get_statement` looks up `(query, record_class, ignore_custom_codec)` in a statement cache and, on a miss, prepares a named statement called `__asyncpg_stmt_<hex id>__` generated by `_get_unique_id('stmt')` (asyncpg 0.32.0 asyncpg/connection.py, `Connection._get_statement` and `_get_unique_id`).
The cache defaults are `statement_cache_size=100`, `max_cached_statement_lifetime=300` seconds, and `max_cacheable_statement_size=15360` (documented as 15KiB), and longer queries are never cached (measured through `inspect.signature` on `asyncpg.connect`); the check in `_get_statement` is `len(query) <= max_cacheable_statement_size` on the Python `str`, so the limit is in characters, not encoded bytes.

On the wire, a cache miss and a cache hit are different round trips (asyncpg 0.32.0 asyncpg/protocol/coreproto.pyx):

- A miss runs `_prepare_and_describe`: a `Parse` message (`P`), a `Describe` message for the statement (`D` with kind `S`), and a `Flush` (`H`), written in one packet.
- Every execution then runs `_send_bind_message`: `Bind` (`B`), `Execute` (`E`) with a maximum row count, and `Sync` (`S`), again in one packet, so a cached statement costs one round trip.
  The row count is whatever the caller passed: `Connection.fetchrow` calls `_execute(query, args, 1, timeout, ...)`, so `fetchrow` sends a limit of 1, while 0 means "no limit" (asyncpg 0.32.0 asyncpg/connection.py, `Connection.fetchrow`; PostgreSQL documentation, "Message Formats", `Execute`).

Message layouts come from the PostgreSQL protocol documentation: each message is a one-byte tag, then an `Int32` length that counts itself and the payload but not the tag, then the payload (PostgreSQL documentation, "Message Formats").
`Parse` holds a statement name, a query string, and a count of parameter type OIDs; `Bind` holds a portal name, a statement name, format-code counts, length-prefixed parameter values (length `-1` means `NULL`), and result format codes; `Execute` holds a portal name and a maximum row count; `Sync` and `Flush` have no payload, so their length field is `Int32(4)` and each message is 5 bytes on the wire.
The server answers with `ParseComplete` (`1`), `BindComplete` (`2`), `DataRow` (`D`), `CommandComplete` (`C`), and `ReadyForQuery` (`Z`) whose status byte is `I`, `T`, or `E` (idle, in transaction, or failed transaction).
The lab's `parse_describe_flush` and `bind_execute_sync` build those bytes by hand and the trace shows lengths `P 48`, `D 24`, `H 4`, then `B 42`, `E 9`, `S 4` for `INSERT INTO orders ...` with two text parameters (measured), and its `fetchrow` model sends `Execute` with limit 1 like asyncpg (asserted in `test_second_call_of_the_same_sql_reuses_the_named_statement`).
Real asyncpg `Bind` lengths differ, because its codecs mostly send parameters in binary format (format code 1; asyncpg 0.32.0 asyncpg/protocol/prepared_stmt.pyx, `PreparedStatementState._encode_bind_msg`), while the lab uses text so the bytes stay readable.
The lab's `FakePostgres` is a model of this behavior and not a database: it proves the framing and the one-versus-two round-trip rule, not server-side planning.

Pool sizing, PgBouncer interactions with named statements, and driver comparisons are in [[Sizing-Connection-Pools-Across-Workers-Pods-and-PgBouncer-Transaction-Mode]] and [[Async-PostgreSQL-Drivers-Compared-Asyncpg-vs-Psycopg-3]].

### 12. The return path

The endpoint returns a `dict`, FastAPI validates it as `OrderOut`, `dump_json` produces `{"id":7,"sku":"A-1","qty":3}` (28 bytes), and Starlette sends two ASGI messages.
Uvicorn writes `HTTP/1.1 201 Created`, the default headers, `content-length: 28`, `content-type: application/json`, a blank line, and the body (measured response bytes in the worked example).
Writing goes through the asyncio or uvloop transport; when its write buffer passes the high-water mark the transport calls `pause_writing` on the protocol, Uvicorn's `FlowControl` clears an `asyncio.Event`, and the next `await send(...)` blocks in `drain()` until the buffer drains (uvicorn 0.54.0 uvicorn/protocols/http/flow_control.py, `FlowControl.pause_writing` and `drain`).
The default asyncio high-water mark is 64 KiB and the low-water mark is a quarter of it (CPython 3.14.6 Lib/asyncio/transports.py, `_set_write_buffer_limits`), and the end-to-end consequences are in [[End-to-End-Backpressure-TCP-Windows-ASGI-Send-Await-and-Bounded-Queues]].
After the last `http.response.body`, the request-scope exit stack closes, which runs the `finally` of the `yield` dependency (event 19 in the trace), then the middleware stack unwinds, then `run_asgi` returns and `on_response_complete` arms the keep-alive timer.
The edge re-frames the HTTP/1.1 response as HTTP/2 `HEADERS` and `DATA`, encrypts it into TLS records, and the client prints the body.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| DNS label, name, UDP message | 63 octets, 255 octets, 512 octets | RFC 1035 Section 2.3.4 and Section 4.2.1 |
| Happy Eyeballs delays | 50 ms resolution delay, 250 ms connection attempt delay (recommended) | RFC 8305 Section 3 and Section 5 |
| TLS 1.3 round trips before client data | 1 | RFC 9846 Section 2; flight order measured in the lab |
| `ClientHello` size, OpenSSL 3.5.7 hybrid key share | 1494 bytes | measured, CPython 3.14.6, macOS arm64 |
| Server first flight, self-signed P-256 leaf | 1813 to 1814 bytes (three runs) | measured, same runs; a real chain adds kilobytes |
| TLS record plaintext limit | 2^14 octets | RFC 9846 Section 5.1 |
| HTTP/2 frame header | 9 octets | RFC 9113 Section 4.1 |
| HTTP/2 default max frame payload, flow-control window, HPACK table | 16,384; 65,535; 4,096 octets | RFC 9113 Section 6.5.2 and Section 6.9.2 |
| Client bytes for the lab request over HTTP/2 | 166 (24 preface + 3 frames) | measured, `h2` library defaults |
| Same request as HTTP/1.1 after the edge rewrite | 138 bytes | measured |
| `epoll_pwait` events per libuv poll | 1024 | libuv 1.52.1 (commit `1cfa32ff`, vendored by uvloop 0.23.0) and libuv `v1.x` as of 2026-11, `uv__io_poll` |
| Uvicorn `backlog`, `timeout_keep_alive` | 2048, 5 s | uvicorn 0.54.0 `Config.__init__` |
| Uvicorn read-pause threshold | 65,536 bytes of buffered body | uvicorn 0.54.0 `flow_control.py`, `HIGH_WATER_LIMIT` |
| asyncio write buffer high and low water | 64 KiB, 16 KiB | CPython 3.14.6 `Lib/asyncio/transports.py` |
| ASGI events for one request in the lab | 21 trace events, 4 ASGI messages | measured |
| asyncpg statement cache | 100 statements, 300 s, queries up to 15,360 characters | measured with `inspect.signature`, asyncpg 0.32.0; `len(query)` check in `_get_statement` |
| asyncpg pool | 10 min, 10 max, 50,000 queries per connection, 300.0 s inactive lifetime | measured with `inspect.signature`, asyncpg 0.32.0 |
| Round trips to PostgreSQL, first vs repeated query | 2 vs 1 | asyncpg 0.32.0 `coreproto.pyx`; framing measured in the lab |

Machine for every measured row: Apple silicon Mac, macOS 27.3 (arm64, `uname -r` = `27.3.0`), CPython 3.14.6, OpenSSL 3.5.7, `uv run --frozen`, re-measured by the fact-checker on 2026-11-28 with one throwaway script that called the lab functions (since deleted).
No latency or throughput figure is claimed: the lab is deterministic and in-process, so it proves ordering and framing, not speed.

## Portability

Every cell is either a test I ran (all on CPython 3.14.6, macOS arm64, 25 tests passing) or a citation, and cells that depend on a leg I did not run say so.
The CPython matrix (3.12.16, 3.13.18, 3.14.10, 3.15.2, 3.15.2t) and the container legs were not run: the user paused lab checks on 2026-11-11, so the matrix does not gate this note.

| Dimension | Variant | Result | Proof |
|---|---|---|---|
| CPython | 3.14.6 | 25 tests pass | ran here, `uv run --frozen pytest` |
| CPython | 3.12, 3.13, 3.14.10, 3.15.2, 3.15.2t | not run | lab matrix paused on 2026-11-11; `uvloop` and `h2` behavior on 3.15.2t is unknown |
| Readiness API | Linux `EpollSelector`, macOS `KqueueSelector` | `selectors.DefaultSelector` follows the platform | macOS leg ran; Linux leg from CPython 3.14.6 `Lib/selectors.py`; uvloop's Linux `epoll` path read in vendored libuv 1.52.1, not run |
| Event loop | asyncio selector loop, uvloop 0.23.0 | both wake on a readable socket; only asyncio exposes `_selector` | ran here |
| Windows | uvloop absent | the lab pins `uvloop==0.23.0; sys_platform != 'win32'` | `labs/pyproject.toml` |
| HTTP parser in Uvicorn | `httptools` 0.9.0, `h11` 0.16.0, `zttp` | `auto` prefers `httptools`; `http2=True` requires `zttp` | `auto.py` and `Config.load`, ran the `ValueError` path; `zttp` not installed, not run |
| HTTP/2 server | Uvicorn 0.54.0 with `zttp`, Hypercorn 0.18.0, Granian 2.8.7 | native h2 exists in each | source reading only for Uvicorn; sibling notes for the others, not run here |
| HTTP/3 | QUIC | out of scope for this path | RFC 9113 covers h2 only; see [[HTTP-3-Framing-and-QPACK-Header-Compression-RFC-9114]] |
| TLS library | OpenSSL 3.5.7 `ClientHello` has a hybrid ML-KEM key share | 1494-byte `ClientHello` | ran here; other TLS libraries and OpenSSL versions emit different sizes, not run |
| ALPN mismatch | CPython `ssl` | handshake completes with no protocol | ran here; RFC 7301 Section 3.2 requires an alert |
| FastAPI request JSON | 0.162.0 uses `json.loads` then `validate_python` | spy trace | ran here; other FastAPI releases not run |
| FastAPI `max_body_size` | 0.162.0 rejects the argument; Starlette supports it since 1.6.0 (1.10.0 pinned) | `TypeError` | ran here; Starlette 1.6.0 release notes, PR #3431 |
| Yield dependency scope | `scope="request"` default, `scope="function"` | teardown after or before the response | source reading of `request_response`; default behavior ran here |

## Worked example

The implementation is [implementation](../labs/src/api_labs/f25_interview_drills_and_design_reviews/request_life_trace.py) and the test is [test](../labs/tests/f25_interview_drills_and_design_reviews/test_what_happens_when_a_client_calls_your_fastapi_endpoint_end_to_end.py).
The module is about 770 lines of typed Python with no sockets, so the excerpts below are labelled "simplified excerpt" and are trimmed for length.

Simplified excerpt: the app under trace (dependencies are module-level so FastAPI can resolve their annotations).

```python
async def get_db(request: Request) -> AsyncIterator[FakePostgres]:
    """A ``yield`` dependency: setup before the endpoint, teardown after the response is sent."""
    trace: Trace = request.app.state.trace
    trace.add("dependency.get_db.setup")
    try:
        yield request.app.state.db
    finally:
        trace.add("dependency.get_db.teardown")


def build_stack() -> Stack:
    trace = Trace()
    db = FakePostgres(trace)
    middleware = [
        Middleware(NamedMiddleware, name="outer", trace=trace),
        Middleware(NamedMiddleware, name="inner", trace=trace),
    ]
    app = FastAPI(middleware=middleware)
    app.state.trace = trace
    app.state.db = db

    @app.post("/orders/{customer_id}", response_model=OrderOut, status_code=201)
    async def create_order(
        customer_id: int,
        order: OrderIn,
        pool: Annotated[FakePostgres, Depends(get_db)],
        tenant: Annotated[str, Depends(current_tenant)],
        dry_run: bool = False,
    ) -> dict[str, object]:
        ...
        return await pool.fetchrow("INSERT INTO orders ...", order.sku, order.qty)

    return Stack(app=app, entry=TracingASGI(app, trace), trace=trace, db=db)
```

Simplified excerpt: feeding raw bytes to Uvicorn's real `HttpToolsProtocol` over a memory transport.

```python
async def serve_bytes(app: ASGIApp, request_bytes: bytes) -> bytes:
    loop = asyncio.get_running_loop()
    config = Config(app=app, http="httptools", lifespan="off", log_level="critical")
    config.load()
    state = ServerState()
    state.default_headers = [(b"server", b"uvicorn")]  # Server.on_tick also adds ``date``
    protocol = HttpToolsProtocol(config=config, server_state=state, app_state={}, _loop=loop)
    transport = MemoryTransport(loop)
    transport.set_protocol(protocol)
    protocol.connection_made(transport)
    protocol.data_received(request_bytes)
    ...  # await state.tasks under asyncio.timeout(SERVE_LIMIT_S), then drain close callbacks
    return bytes(transport.output)
```

Simplified excerpt: the central assertion (the full test also asserts the status, body, and headers).

```python
@pytest.mark.unit
@pytest.mark.asyncio
async def test_one_request_produces_this_exact_event_sequence_across_all_layers() -> None:
    stack = rlt.build_stack()
    wire = await run_through_uvicorn(stack, http1_request())
    status, headers, body = rlt.parse_http1_response(wire)
    assert (status, body) == (201, b'{"id":7,"sku":"A-1","qty":3}')
    assert stack.trace.events == EXPECTED_TRACE
```

Captured output of the trace for `POST /orders/42?dry_run=true` (CPython 3.14.6, macOS 27.3 arm64, a throwaway script run with `uv run --frozen python -I`, deleted afterwards, that called `build_stack`, `spy_on_parsing`, and `serve_bytes` from the lab module; the fact-checker's rerun on 2026-11-28 printed these lines byte for byte):

```text
 1 asgi.scope POST /orders/42 http/1.1 query='dry_run=true'
 2 middleware.outer.enter
 3 middleware.inner.enter
 4 asgi.receive http.request body=21 more=False
 5 starlette.Request.json json.loads (CPython json module)
 6 dependency.get_db.setup
 7 dependency.current_tenant
 8 fastapi.ModelField.validate loc=('path', 'customer_id') input=str
 9 fastapi.ModelField.validate loc=('query', 'dry_run') input=str
10 fastapi.ModelField.validate loc=('body',) input=dict
11 endpoint customer_id=42 order=OrderIn(sku='A-1', qty=3) tenant=tenant-a dry_run=True
12 db.fetchrow args=('A-1', 3)
13 db.wire Parse+Describe+Flush (round trip 1)
14 db.wire Bind+Execute+Sync (round trip)
15 fastapi.ModelField.validate loc=('response',) input=dict
16 fastapi.ModelField.serialize_json value=OrderOut
17 asgi.send http.response.start status=201
18 asgi.send http.response.body body=28 more=False
19 dependency.get_db.teardown
20 middleware.inner.exit
21 middleware.outer.exit
{'current_tenant': 'AnyIO worker thread', 'endpoint': 'MainThread'}
['ServerErrorMiddleware', 'ExceptionTelemetryMiddleware', 'NamedMiddleware', 'NamedMiddleware', 'ExceptionMiddleware', 'AsyncExitStackMiddleware', 'APIRouter']
b'HTTP/1.1 201 Created\r\nserver: uvicorn\r\ncontent-length: 28\r\ncontent-type: application/json\r\n\r\n{"id":7,"sku":"A-1","qty":3}'
```

Read the trace against the source: the body is read (event 4) and decoded (event 5) before any dependency, dependencies resolve before the path, query, and body fields are validated (6 to 10), the endpoint runs after all validation (11), the response is validated and dumped (15 and 16), and the `yield` dependency finishes after both ASGI send events (19).
The `async def` endpoint ran on `MainThread` (the loop thread in this test) and the plain `def` dependency ran on `AnyIO worker thread`.

Command and result (run from `labs/`, CPython 3.14.6 on macOS 27.3 arm64):

```text
$ uv run --frozen pytest tests/f25_interview_drills_and_design_reviews/test_what_happens_when_a_client_calls_your_fastapi_endpoint_end_to_end.py -v
test_dns_query_matches_rfc1035_byte_layout PASSED [  4%]
test_dns_label_longer_than_63_octets_is_rejected PASSED [  8%]
test_tls13_full_handshake_is_one_round_trip_and_selects_h2 PASSED [ 12%]
test_client_hello_carries_sni_alpn_and_tls13_extensions PASSED [ 16%]
test_alpn_falls_back_to_http11_when_server_lacks_h2 PASSED [ 20%]
test_alpn_without_overlap_completes_without_protocol_in_python_ssl PASSED [ 24%]
test_h2_client_stream_is_preface_settings_headers_data PASSED [ 28%]
test_hpack_encodes_method_and_scheme_as_single_static_table_bytes PASSED [ 32%]
test_edge_proxy_rewrites_authority_to_host_and_drops_pseudo_headers PASSED [ 36%]
test_default_selector_matches_the_platform_readiness_api PASSED [ 40%]
test_asyncio_and_uvloop_both_wake_on_readable_socket_but_only_asyncio_has_a_selector PASSED [ 44%]
test_httptools_fires_callbacks_in_wire_order PASSED [ 48%]
test_uvicorn_selects_httptools_and_needs_zttp_for_http2 PASSED [ 52%]
test_http2_connection_preface_is_a_400_for_the_http11_protocol PASSED [ 56%]
test_one_request_produces_this_exact_event_sequence_across_all_layers PASSED [ 60%]
test_middleware_stack_nests_user_middleware_between_error_handlers_and_router PASSED [ 64%]
test_request_json_uses_stdlib_json_and_never_pydantic_validate_json PASSED [ 68%]
test_yield_dependency_tears_down_after_the_response_body_is_sent PASSED [ 72%]
test_sync_dependency_runs_in_a_worker_thread_and_async_endpoint_on_the_loop PASSED [ 76%]
test_invalid_field_gets_422_after_yield_dependency_setup_and_before_endpoint PASSED [ 80%]
test_malformed_json_gets_422_before_any_dependency_runs PASSED [ 84%]
test_body_limit_is_explicit_middleware_because_fastapi_rejects_max_body_size PASSED [ 88%]
test_first_query_is_parse_describe_flush_then_bind_execute_sync PASSED [ 92%]
test_second_call_of_the_same_sql_reuses_the_named_statement PASSED [ 96%]
test_asyncpg_statement_cache_defaults PASSED [100%]
============================== 25 passed in 0.85s ==============================
```

The test names were shortened by removing the file path prefix; the counts, results, and time are the real output of the fact-checker's run on 2026-11-28, after the `Execute` limit fix described in section 11.
Mutation testing of these tests was not run (paused by the user on 2026-11-11), so "discriminating" here rests on each test asserting an exact value or exact order, not on a recorded mutation.

## Pitfalls

> [!warning] A dependency with `yield` borrows its resource even for requests that will fail validation
> Trigger: a database session or pooled connection is opened in a `Depends(get_db)` generator and the body has an invalid field.
> Symptom: the lab shows `dependency.get_db.setup` and `dependency.get_db.teardown` in the trace of a `422` response while neither the endpoint nor any `db.` event ran, because `solve_dependencies` resolves sub-dependencies before collecting body errors (fastapi 0.162.0 fastapi/dependencies/utils.py, `solve_dependencies`; measured in `test_invalid_field_gets_422_after_yield_dependency_setup_and_before_endpoint`).
> A flood of invalid requests therefore consumes pool checkouts at the rate it consumes parser time.
> Fix: acquire lazily inside the endpoint or a lighter dependency, validate cheap things first, and use `Depends(..., scope="function")` so release happens before the response is sent (fastapi 0.162.0 fastapi/routing.py, `request_response`).
> Related drill: [[Predict-the-Output-FastAPI-Dependencies-Yield-Scopes-and-Starlette-Middleware]].

> [!warning] Request-scope teardown runs after the response body, so a slow client holds the resource
> Trigger: the default dependency scope plus a client that reads a large or streamed response slowly.
> Symptom: the connection stays checked out until `dependency.get_db.teardown`, which the lab places after the last `asgi.send` (event 19 after event 18), and `send` itself can block in `drain()` when the transport buffer is full.
> Fix: bound the response time at the proxy, release early with `scope="function"`, and size the pool for p99 response-write time and not only for query time.
> See [[Yield-Dependencies-Inside-StreamingResponse-and-Resource-Lifecycle-Traps]].

> [!warning] "It runs on Uvicorn, so HTTP/2 reaches my app" is false by default
> Trigger: a client or load balancer is configured for HTTP/2 to the origin and Uvicorn is started without `zttp`.
> Symptom: the HTTP/2 preface gets `400 Bad Request` and `Invalid HTTP request received.` with `connection: close`, and nothing appears in application logs because the app was never called (measured, `test_http2_connection_preface_is_a_400_for_the_http11_protocol`).
> Fix: terminate HTTP/2 at the edge and use HTTP/1.1 upstream, or run a server that implements it, and verify the negotiated version with the ASGI `scope["http_version"]` (`"1.1"` versus `"2"`, per the ASGI HTTP specification).

> [!warning] Python's `ssl` does not enforce ALPN agreement
> Trigger: a custom TLS-terminating service built on `ssl` with `set_alpn_protocols` and a client that offers only protocols the server lacks.
> Symptom: RFC 7301 Section 3.2 says the server SHALL send a fatal `no_application_protocol` alert, but the lab's handshake completes and `selected_alpn_protocol()` returns `None`, so the connection continues with an unspecified application protocol.
> Fix: after the handshake, read `selected_alpn_protocol()` and close the connection yourself if it is `None` and you require a protocol.

> [!warning] FastAPI does not apply Starlette's request body limit
> Trigger: running Starlette 1.6.0 or later (1.10.0 here) and expecting its `max_body_size` to protect a FastAPI app.
> Symptom: `FastAPI(max_body_size=...)` raises `TypeError` (measured), and without explicit middleware a client can send a body of any size that `Request.body()` concatenates in memory after Uvicorn buffers it.
> Fix: add `Middleware(RequestBodyLimitMiddleware, max_body_size=...)` through `FastAPI(middleware=[...])`, and enforce the same limit at the proxy; the lab shows `413` with the endpoint never called.

> [!warning] A 5-second keep-alive default races any upstream with a longer idle timeout
> Trigger: a proxy keeps idle upstream connections for longer than Uvicorn's `timeout_keep_alive`, which defaults to 5 seconds (uvicorn 0.54.0 uvicorn/config.py, `Config.__init__`).
> Symptom: the proxy reuses a connection that Uvicorn is closing, and the client sees an intermittent `502` or connection reset on the first request after an idle period.
> Fix: set Uvicorn's keep-alive longer than the proxy's idle timeout (not shorter), and follow [[Keep-Alive-Timeout-Races-Between-Reverse-Proxies-and-Origins]].

> [!warning] A 1494-byte `ClientHello` is no longer one packet
> Trigger: a client library with a hybrid post-quantum key share, as OpenSSL 3.5.7 sends here, talking to a server, load balancer, or middlebox that expects one `read()` or one TCP segment to hold the whole `ClientHello`.
> Symptom: handshakes are rejected or reset only for new clients while older clients pass; the 1494-byte record plus 40 bytes of minimal IPv4 and TCP headers exceeds a 1500-byte MTU (derived arithmetic), so it is split.
> Evidence: the tldr.fail write-up (https://tldr.fail/) documents this exact bug class during the post-quantum rollout: buggy servers that do not call `read()` more than once reject the larger `ClientHello` instead of negotiating a classical group.
> Fix: test through the real middlebox path with a current client, and do not assume SNI-based routing sees the whole `ClientHello` in one segment.

## Security and robustness

Threat model: an unauthenticated client controls every byte from the first DNS query to the last JSON field, and each layer is a parser with its own failure behavior.

| Layer | Attack or failure | Defense | Evidence |
|---|---|---|---|
| DNS | spoofed or stale answers, resolver outage | validated resolvers, short client-side timeouts, connection pools that re-resolve (see [[Outbound-Connection-Pools-Limits-and-DNS-TTL-Staleness]]) | RFC 1035 has a 16-bit `ID` only (Section 4.1.1) |
| TLS | SNI exposure, downgrade, ALPN mismatch | TLS 1.3 minimum, check `selected_alpn_protocol()`, consider Encrypted Client Hello | `server_name` is clear text (RFC 6066 Section 3); lab sets `minimum_version = TLSv1_3` |
| HTTP/2 edge | request smuggling through h2-to-h1 translation, `Host` and `:authority` disagreement | rewrite `Host` from `:authority`, drop pseudo-headers, reject connection-specific fields | RFC 9113 Section 8.3.1 and Section 8.2.2; see [[HTTP-Request-Smuggling-CL-TE-and-Desync-Mechanics]] |
| HTTP/1.1 framing | `Content-Length` and `Transfer-Encoding` both present, invalid `Content-Length` | `Transfer-Encoding` overrides `Content-Length` and the message "ought to be handled as an error"; a request with non-final chunked or an invalid `Content-Length` gets `400` and the connection closes | RFC 9112 Section 6.3 items 3 to 5 |
| Uvicorn | connection floods, slow readers | `limit_concurrency` returns `503`, read pausing at 65,536 buffered bytes, keep-alive timer, `backlog` | `on_headers_complete`, `HIGH_WATER_LIMIT` |
| Response headers | CRLF injection from app values | Uvicorn rejects names and values matching `HEADER_RE` and `HEADER_VALUE_RE` with `RuntimeError` | `RequestResponseCycle.send` |
| App | oversized bodies, deep JSON | body limit middleware, field constraints, response models that omit secrets | measured `413`; see [[Request-Parameter-Validation-Path-Query-Header-Cookie-and-Body-Models]] |
| Authorization | object-level access: a valid `customer_id` is not proof of ownership | check ownership in the endpoint or a dependency | the lab validates `customer_id` as an `int` only, by design |
| Database | injection, plan-cache surprises | parameters travel in `Bind`, never in the SQL string | `Parse` carries only the query text; `Bind` carries values (PostgreSQL message formats) |

Boundary enforcement is layered: no single layer's limit is trustworthy alone, because a proxy limit is bypassed by any path that reaches the origin directly, and an app limit does not stop the kernel and parser from buffering the bytes first.
The OWASP API Security Top 10 (2023) risk `API4:2023 Unrestricted Resource Consumption` covers the body, concurrency, and pool limits above, and the object-level ownership row is `API1:2023 Broken Object Level Authorization` (OWASP API Security Top 10 2023 list).

Defense in depth for this path: terminate TLS 1.3 only; normalize `Host` at the edge; cap header size, body size, and concurrency at both edge and origin; validate at the model boundary with `response_model` so internal fields cannot leak; keep the database role least-privileged; and trace every hop with the same request ID so a failure at layer N can be located by layer.

## The principal's view

The decision is where each responsibility lives, because each hop you add is a parser you operate and a place where two components can disagree.
The default recommendation is: terminate TLS and HTTP/2 at a managed edge, speak HTTP/1.1 with keep-alive to Uvicorn workers, keep one event loop per worker process, validate with pydantic at the boundary, and use a small asyncpg pool per worker sized from the database's connection budget.
The trade-off is organizational as well as technical: an edge owned by a platform team gives you uniform TLS, `Host` normalization, and limits, but it also means the app team cannot see frame-level behavior and must rely on edge metrics when a request vanishes before the ASGI scope.

Measure per hop and not end to end only.
The four numbers that localize most incidents are: edge-to-origin connect and TLS time, Uvicorn queue time (accept to first `receive`), time in dependency resolution (`fastapi.dependencies` span in 0.162.0), and pool acquire wait; with those, "slow" becomes a named layer within minutes.

Choose a different shape when the evidence points elsewhere.
If you need end-to-end HTTP/2 or HTTP/3 to the origin, choose Hypercorn or Granian, or accept Uvicorn with `zttp` after your own tests, because this lab did not run `zttp`.
If request JSON parsing dominates CPU, the cost sits in `json.loads` and not in pydantic-core in FastAPI 0.162.0, so measure before swapping validation libraries ([[Pydantic-v2-Performance-Engineering-vs-MsgSpec-and-ORJSON]]).
If connection counts exceed what PostgreSQL can hold, put a pooler in transaction mode and reconsider named prepared statements, which are session state.
If you need Python-free hot paths, the walkthrough shows you where: TLS and framing at the edge, parsing in llhttp, validation in Rust, and everything else in your coroutines.

## Interview questions

> [!question] L5: Name, in order, the layers a `POST` crosses between `curl` and a row in PostgreSQL, and say which of them is per-connection and which is per-request.
>
> > [!success]- Answer
> > Per connection: DNS resolution, TCP, the TLS 1.3 handshake with ALPN, and the HTTP/2 preface and `SETTINGS`.
> > Per request: the HTTP/2 stream or HTTP/1.1 message, llhttp callbacks, one ASGI task, middleware, routing, dependency resolution, validation, the endpoint, the asyncpg query, serialization, and the response.
> > Keep-alive and connection pooling exist to amortize the per-connection layers across many requests.
> >
> > Follow-up: which per-connection layer is skipped on a reused connection, and which resumption mechanism can shorten the TLS part for a new one?

> [!question] L5: Why does the lab's ALPN test with a server list of `["http/1.1"]` still end in a working connection?
>
> > [!success]- Answer
> > ALPN lets the server pick the first protocol in its own preference that the client also offered, so the choice falls back to `http/1.1`.
> > The negotiated value is definitive for the connection (RFC 7301 Section 3.2), and HTTP/2 over TLS is only used if `h2` is selected (RFC 9113 Section 3.2).
> >
> > Follow-up: what does RFC 7301 say should happen when there is no overlap, and what did Python's `ssl` do in the lab?

> [!question] L6: Predict the output: in the lab's app, the client sends `{"sku":"A-1","qty":"x"}` to `POST /orders/42`. Does `dependency.get_db.setup` appear in the trace, does `dependency.get_db.teardown`, does `endpoint`, and what is the status?
>
> > [!success]- Answer
> > The status is `422` with a body error at `loc` `["body","qty"]`.
> > `dependency.get_db.setup` and `dependency.get_db.teardown` both appear, and `endpoint` and every `db.` event are absent.
> > FastAPI resolves sub-dependencies first, then validates parameters and body and accumulates errors, and only then raises `RequestValidationError`, so the `yield` dependency has already run (fastapi 0.162.0 `solve_dependencies` and `get_request_handler`).
> >
> > Follow-up: what changes if the body is not valid JSON at all, and why? (The `json_invalid` `422` is raised before any dependency runs.)

> [!question] L6: Debug this API: after a deploy, p99 latency doubled and `asyncpg.exceptions.TooManyConnectionsError` appears under load, but average query time is unchanged. The endpoint uses `Depends(get_db)` with a `yield`, and a mobile client on slow links downloads a 4 MB response. What is the mechanism and the fix?
>
> > [!success]- Answer
> > The default dependency scope releases the connection only after the response body was fully sent, and `send` can block in `drain()` while the slow client reads, so connection hold time includes the client's download time.
> > With a pool of 10 per worker, ten slow downloads exhaust the pool even though queries are fast.
> > Fix by releasing before the response is written (use `Depends(get_db, scope="function")` or acquire the connection inside the endpoint and return plain data), bound response write time at the proxy, and size the pool for p99 hold time.
> >
> > Follow-up: which trace event order in the lab proves the hold extends past the last `http.response.body`?

> [!question] L6: A teammate says "FastAPI parses my JSON in Rust through `model_validate_json`, so the body parse is free." Is that right for FastAPI 0.162.0, and how would you prove it in five minutes?
>
> > [!success]- Answer
> > No: Starlette's `Request.json` calls CPython's `json.loads`, and FastAPI passes the resulting `dict` to `TypeAdapter.validate_python`.
> > Prove it by spying on `json.loads` in `starlette.requests` and on `TypeAdapter.validate_json`, which the lab does: one `json.loads` event, `validate_python` with `input=dict`, and no `validate_json` event.
> > The response side differs: with a `response_model` and the default response class, `dump_json` serializes in Rust in one pass.
> >
> > Follow-up: what would you change to feed raw bytes to `validate_json`, and what would you lose (error shape, `Request.json` caching, content-type handling)?

> [!question] L6: A client sends HTTP/2 with `:authority: api.example.test` and a `Host: attacker.example`. What does the edge do before Uvicorn sees the request, and what does the app see?
>
> > [!success]- Answer
> > RFC 9113 Section 8.3.1 forbids a `Host` that differs from `:authority` and says the recipient MUST NOT use `Host` for the target URI when `:authority` is present, and an intermediary building an HTTP/1.1 request MUST use `:authority` as `Host`, replacing any existing value.
> > The lab's `h2_to_http11` does exactly that, so the app sees `Host: api.example.test` and no pseudo-headers.
> > An edge that forwards both values lets virtual-host routing and cache keys disagree between layers.
> >
> > Follow-up: which downstream features (trusted-host checks, absolute URL generation, cache keys) read `Host`, and what do they do with a mismatch?

> [!question] L7+: Uvicorn returns `400 Invalid HTTP request received.` for an HTTP/2 client, but nothing is in your application logs. Where do you look, in what order, and what does the lab tell you about the expected symptoms?
>
> > [!success]- Answer
> > First confirm the negotiated protocol at the client and edge (ALPN result and upstream protocol configuration), because Uvicorn 0.54.0 speaks only HTTP/1.1 unless `zttp` is installed and selected.
> > Then look at Uvicorn's own warning log, since the `400` is produced in `data_received` when llhttp raises `HttpParserError`, before any ASGI scope exists, which is why application middleware never logs it.
> > The lab reproduces the exact response: `HTTP/1.1 400 Bad Request`, `connection: close`, body `Invalid HTTP request received.`, with an empty trace.
> >
> > Follow-up: how would you make this failure visible in the edge's metrics rather than only in origin logs?

> [!question] L7+: Design the minimum instrumentation that lets an on-call engineer name the failing layer for any slow or failed request on this path, and say what you would not add.
>
> > [!success]- Answer
> > Record one request ID at the edge and propagate it, then capture per-hop timings: edge TLS and connect time, origin accept-to-first-`receive` queue time, middleware time, dependency time (the `fastapi.dependencies` span), endpoint time, serialization time, and pool acquire wait plus query time.
> > Add counters for `400` from the HTTP parser, `503` from `limit_concurrency`, `413`, `422` by `loc` prefix, and pool wait queue length.
> > Do not add per-field logging of request bodies or full SQL parameters, because that creates a data-exposure path and a cardinality problem.
> >
> > Follow-up: how do you sample so tail requests are kept without paying full tracing cost?

> [!question] L7+: Argue for or against moving this service from Uvicorn behind an HTTP/2-terminating proxy to a server that terminates HTTP/2 itself, using only what the walkthrough shows.
>
> > [!success]- Answer
> > For: removes the h2-to-h1 rewrite, and with it the `Host` and framing translation risk class, and lets the app observe the real stream behavior (`http_version` of `"2"`).
> > Against: you give up uniform edge policy (limits, WAF, TLS config) and take on a less-tested path; this lab proved the Uvicorn side only for HTTP/1.1 and the `zttp` path was not run.
> > Decision rule: keep the edge unless you need origin-visible HTTP/2 semantics or end-to-end multiplexing, and then run a canary with frame-level metrics before cutting over.
> >
> > Follow-up: which failure modes does multiplexing add that HTTP/1.1 keep-alive did not have (stream resets, flow-control windows, head-of-line blocking at the TCP layer)?

## Related

Prerequisites: [[Case-Study-GraphQL-Batching-and-Circular-Fragment-DoS-Outage]]

Next: [[Predict-the-Output-Pydantic-v2-Coercion-Validators-and-Serialization-Edge-Cases]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/04-FastAPI]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/16-Asyncio-Deep-Dive]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/17-Concurrency-in-Web-Services-and-Coding]], [[curl-in-Depth]]

More in this book: [[TLS-1-3-Handshake-Cipher-Suites-and-ALPN-RFC-9846]], [[HTTP-2-Binary-Framing-and-Stream-State-Machine]], [[HPACK-Header-Compression-and-Dynamic-Table-Security]], [[Uvicorn-Internals-Server-Lifecycle-Protocols-and-Flow-Control]], [[Uvloop-and-Httptools-Internals-Libuv-and-C-HTTP-Parsing]], [[Dependency-Injection-Engine-DAG-Resolution-and-Use-Cache-Mechanics]], [[Yield-Dependencies-AsyncExitStack-Cleanup-Timing-and-Scope]], [[Pydantic-v2-Architecture-CoreSchema-and-Rust-Pydantic-Core]], [[Async-PostgreSQL-Drivers-Compared-Asyncpg-vs-Psycopg-3]], [[Debug-This-API-Production-Incident-Exercises-in-FastAPI-and-SQLAlchemy]], [[Predict-the-Output-FastAPI-Dependencies-Yield-Scopes-and-Starlette-Middleware]], [[The-Staff-Principal-and-Distinguished-API-Engineering-Bar]]

- Lab: `labs/tests/f25_interview_drills_and_design_reviews/test_what_happens_when_a_client_calls_your_fastapi_endpoint_end_to_end.py`

## Further reading

- RFC 1035, Domain Names - Implementation and Specification: the exact header, question, and size limits used by the lab's DNS encoder.
- RFC 8305, Happy Eyeballs Version 2: the 50 ms and 250 ms timers that shape first-request latency on dual-stack hosts.
- RFC 9846, The Transport Layer Security (TLS) Protocol Version 1.3 (obsoletes RFC 8446): the handshake, `ClientHello` layout, and record rules.
- RFC 7301, TLS Application-Layer Protocol Negotiation: how `h2` versus `http/1.1` is chosen, and the mismatch rule that Python's `ssl` does not follow.
- RFC 6066, TLS Extensions: Extension Definitions: the `server_name` extension that exposes the host in clear text.
- RFC 9113, HTTP/2: preface, frame format, settings defaults, flow control, and the pseudo-header and `Host` rules.
- RFC 7541, HPACK: static table and indexed representation behind the `0x83 0x87` bytes.
- RFC 9112, HTTP/1.1: message body length, chunked coding, and persistence, which Uvicorn implements.
- RFC 9110, HTTP Semantics: `Host` and the target URI.
- ASGI HTTP and WebSocket protocol specification: the scope, `receive`, and `send` event contract Uvicorn and Starlette implement.
- epoll(7) manual page: level-triggered versus edge-triggered delivery.
- libuv design overview and `src/unix/linux.c`: the loop phases and the `epoll_pwait` call under uvloop.
- uvloop 0.23.0 `uvloop/loop.pyx` and httptools 0.9.0 `httptools/parser/parser.pyx`: the ready-queue drain and the parser callbacks.
- pydantic `v2.14.3` `pydantic-core/src/validators/model.rs` and `mod.rs`: the model validator and the JSON entry point.
- PostgreSQL documentation, "Message Flow" and "Message Formats": the extended query protocol framing that asyncpg writes.
