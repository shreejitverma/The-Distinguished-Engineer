---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://www.rfc-editor.org/rfc/rfc7541.html"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://www.rfc-editor.org/rfc/rfc8446.html"
  - "https://www.rfc-editor.org/rfc/rfc5246.html"
  - "https://www.rfc-editor.org/rfc/rfc9000.html"
  - "https://www.rfc-editor.org/rfc/rfc9001.html"
  - "https://www.rfc-editor.org/rfc/rfc9002.html"
  - "https://www.rfc-editor.org/rfc/rfc9293.html"
  - "https://www.rfc-editor.org/rfc/rfc5681.html"
  - "https://www.rfc-editor.org/rfc/rfc6928.html"
  - "https://www.rfc-editor.org/rfc/rfc7413.html"
  - "https://www.rfc-editor.org/rfc/rfc8259.html"
  - "https://www.rfc-editor.org/rfc/rfc7493.html"
  - "https://www.rfc-editor.org/rfc/rfc4648.html"
  - "https://www.rfc-editor.org/rfc/rfc9106.html"
  - "https://docs.python.org/3/library/stdtypes.html"
  - "https://docs.python.org/3/library/timeit.html"
  - "https://gist.githubusercontent.com/jboner/2841832/raw/latency.txt"
  - "https://norvig.com/21-days.html"
  - "https://nginx.org/en/docs/http/ngx_http_core_module.html"
  - "https://httpd.apache.org/docs/2.4/mod/core.html"
  - "https://www.envoyproxy.io/docs/envoy/latest/api-v3/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto.html"
  - "https://www.postgresql.org/docs/current/runtime-config-connection.html"
  - "https://docs.aws.amazon.com/lambda/latest/dg/gettingstarted-limits.html"
  - "https://docs.aws.amazon.com/apigateway/latest/developerguide/limits.html"
  - "https://cloud.google.com/blog/products/identity-security/how-it-works-the-novel-http2-rapid-reset-ddos-attack"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://www.iana.org/assignments/tls-parameters/tls-parameters.xhtml#tls-parameters-8"
  - "https://raw.githubusercontent.com/ijl/orjson/3.13.0/README.md"
---

# Numbers Every API Engineer Should Know: Network/TLS/DB Latencies, Serialization Costs, Header/Payload Limits, and Worker Throughput Ceilings

> [!summary] Claim
> Every API capacity and limit decision reduces to a small set of numbers (the speed of light, round trips per handshake, initial congestion windows, default size caps, per-operation CPU costs, and queueing arithmetic), and each is either fixed by a specification, readable from the pinned library source, or measurable in one command; this note gives all of them with their provenance and the lab that re-derives them.

Part of [Reference](README.md) in [API Engineering](../README.md).

This is a reference note: it states numbers and shows where each one comes from.
Mechanisms live in sibling notes and are linked rather than repeated.
Three kinds of number appear, and every table row says which kind it is.
A specified number comes from an RFC or vendor documentation and carries its section or URL.
A source-read number comes from the pinned library defaults, which the lab asserts on every run, so a dependency bump that changes one fails the build.
A measured number comes from one run of the lab on one machine and is a statement about that machine, not about yours.

## TL;DR

- Mechanism: latency is `round trips x RTT` plus per-operation CPU plus queueing; round trips are fixed by protocol (TCP+TLS 1.2 needs 4 before the first response byte, TCP+TLS 1.3 needs 3, QUIC needs 2, and 0-RTT or TCP Fast Open removes one), and queueing makes latency diverge as utilization approaches 1.
- Contract rule: every tier must agree on size limits, because a request that fits one tier and not the next fails with a different status (`400`, `413`, `414`, `431`, `503`) depending on which tier says no; the RFCs only recommend that URIs and request lines of 8000 octets be supported (RFC 9112 Section 3, RFC 9110 Section 4.1).
- Trap: the numbers people quote from memory are 10 to 15 years old, are not API-shaped, or describe a different bottleneck; the pinned stack's defaults (a 40-token thread limiter, a 16 KiB `h11` incomplete-event cap, a 1 MiB Starlette form part cap) bind long before the hardware does.
- Portability: the lab's 42 tests pass on CPython 3.12.13, 3.13.18, 3.14.6, 3.14.10, and 3.15.2; one cell differs by build (`json.loads` of a 100,000-deep array raises `RecursionError` on 3.12, 3.13, and 3.14.6 but parses on the Homebrew 3.14.10 and 3.15.2 main thread, and raises again on those builds in an 8 MiB thread), and 3.15t could not run here.
- When not to use: do not size production from this note's measured rows; they are single-machine microbenchmarks with no network, no contention, and no real handlers, so use them to rank options and to sanity-check a load test, then measure the real service.

## Mental model

```mermaid
flowchart LR
    C["Client"] -->|"RTT x round trips<br/>DNS + TCP + TLS + request"| E["Edge / proxy<br/>header + body caps"]
    E -->|"RTT + cap check"| S["ASGI server<br/>backlog, flow control"]
    S -->|"dispatch cost"| A["App worker<br/>1 event loop, 40 threads"]
    A -->|"serialize + validate<br/>CPU per byte"| A
    A -->|"pool wait + DB RTT"| D[("Database<br/>max_connections")]
    A -.->|"queueing: W = S / (1 - rho)"| S
```

Read the diagram left to right as a budget.
The first arrow is pure physics and protocol design: distance sets the floor of one RTT and the handshake sets how many RTTs are paid before the first byte comes back.
The next two arrows are admission: every hop has a size cap and a connection cap, and a request either passes all of them or dies at the first with that hop's own status code.
Inside the worker the cost is CPU per operation (dispatch, serialize, validate, hash), which sets the service time `S` of one request, and a worker with `c` execution slots saturates at `c / S` requests per second.
The last arrows are the database round trip and the pool that bounds it; the dotted arrow is the feedback that matters most, because as utilization `rho` approaches 1 the mean wait grows as `S / (1 - rho)`, so the system fails by latency before it fails by throughput.

## How it works

### The physical floor: distance and fiber

Light travels at 299,792.458 km/s in vacuum and slower in glass.
The lab models fiber as `c / 1.5`, about 200,000 km/s, which is a stated modelling assumption, not a datasheet value (`FIBER_INDEX` in `api_numbers.py`).
`min_rtt_ms` returns `2 x distance / (c / n)`, which for 1000 km is 10.007 ms and for vacuum-speed propagation 6.671 ms (asserted in `test_min_rtt_is_set_by_glass_not_vacuum`).
Real paths are longer than the great-circle arc and add router and queueing delay, so this is a floor that no engineering removes.
The lab computes the great-circle distance by the haversine formula with a mean Earth radius of 6371 km.
The rows below are `great_circle_km` and `min_rtt_ms` applied to rounded city-center coordinates stated here as inputs (New York 40.7128, -74.0060; London 51.5074, -0.1278; Frankfurt 50.1109, 8.6821; San Francisco 37.7749, -122.4194; Sydney -33.8688, 151.2093), so they are illustrative rather than surveyed; the formula itself is tested against exact arcs (a quarter and a half of the equator).

| Pair | Great-circle km | RTT floor in fiber (n=1.5) |
|---|---:|---:|
| New York - London | 5,570 | 55.7 ms |
| Frankfurt - New York | 6,203 | 62.1 ms |
| New York - San Francisco | 4,129 | 41.3 ms |
| San Francisco - Sydney | 11,948 | 119.6 ms |

Computed with the lab's functions in a one-off run on 2026-11-29 (CPython 3.14.6); the module's `main` does not print these rows.
The practical consequence: an API called across an ocean pays at least 50 to 120 ms per round trip, so the number of round trips, not bandwidth, dominates small-request latency.

### Round trips before the first byte

A new request on a cold connection pays DNS, then transport setup, then cryptographic setup, then the request itself.
The lab's `round_trips_to_first_byte` counts only propagation round trips (no DNS, no server time, no serialization), from the client's first packet to the first response byte.

- TCP needs one round trip for the three-way handshake (RFC 9293 Section 3.5) before the server can see the request.
- TLS 1.2 needs two round trips for a full handshake (ClientHello to ServerHelloDone, then client Finished to server Finished, RFC 5246 Section 7.3 Figure 1) and one for an abbreviated (resumed) handshake (RFC 5246 Section 7.3, "abbreviated handshake").
- TLS 1.3 needs one round trip for a full handshake and adds a 0-RTT mode, "saving a round trip at connection setup for some application data, at the cost of certain security properties" (RFC 8446 Section 1.2, Section 2.3).
- TCP Fast Open lets data ride the SYN, removing one round trip for repeat connections (RFC 7413 Section 1, which describes the 3WHS as adding "one RTT to network latency").
- QUIC combines the cryptographic and transport handshakes, so setup takes one round trip, and resumed connections can send 0-RTT data (RFC 9000 Section 7, RFC 9001 Section 2.1 "A full 1-RTT handshake, in which the client is able to send application data after one round trip", RFC 9001 Section 4.6).

| Stack | Setup | Request | Round trips to first byte | Lab-tested |
|---|---|---|---:|---|
| Cleartext HTTP/1.1 over TCP | 1 | 1 | 2 | yes |
| Cleartext with TCP Fast Open | 0 | 1 | 1 | yes |
| TCP + TLS 1.2, full | 1 + 2 | 1 | 4 | yes |
| TCP + TLS 1.2, resumed | 1 + 1 | 1 | 3 | yes |
| TCP + TLS 1.3, full or resumed without early data | 1 + 1 | 1 | 3 | yes |
| TCP + TLS 1.3, 0-RTT early data | 1 + 0 | 1 | 2 | yes |
| TCP Fast Open + TLS 1.3 + 0-RTT | 0 + 0 | 1 | 1 | yes |
| QUIC (HTTP/3), full | 1 | 1 | 2 | yes |
| QUIC (HTTP/3), 0-RTT | 0 | 1 | 1 | yes |

At 100 ms RTT the difference between TLS 1.2 (400 ms) and QUIC 0-RTT (100 ms) before the first byte is 300 ms that no server optimization can recover.
The 0-RTT rows carry a replay risk that only idempotent, safe requests may take; see [[TLS-Session-Resumption-0-RTT-Early-Data-and-425-Too-Early]] and [[TLS-1-3-Handshake-Cipher-Suites-and-ALPN-RFC-9846]].
Resumption lifetimes are bounded: a TLS 1.3 `ticket_lifetime` is at most 604800 seconds, 7 days (RFC 8446 Section 4.6.1), and RFC 5246 suggests an upper limit of 24 hours for session ID lifetimes (RFC 5246 Appendix F.1.4).
`test_round_trips_to_first_byte` pins every row, and `test_round_trips_rejects_impossible_combinations` pins the illegal ones (early data without resumption, early data on TLS 1.2, Fast Open on QUIC).

### Initial window and slow start

A fresh connection cannot send a large response in one flight; the congestion window starts small and doubles each round trip while ACKs arrive.
The TCP initial window is `min(10 x MSS, max(2 x MSS, 14600))` bytes (RFC 6928 Section 2, equation 1), which for a 1460-byte MSS is 14,600 bytes, while RFC 5681 Section 3.1 had capped it at 2 to 4 segments depending on SMSS (3 segments, 4,380 bytes, at an SMSS of 1460).
QUIC uses ten datagrams, limited to the larger of 14,720 bytes or twice the maximum datagram size (RFC 9002 Section 7.2), so with the 1200-byte minimum datagram (RFC 9000 Section 14) the initial window is 12,000 bytes and with 1472-byte datagrams it is 14,720.
The lab models loss-free doubling: round `k` carries `IW x 2^(k-1)` bytes.

```python
# simplified excerpt of api_numbers.py
def slow_start_rounds(payload_bytes: int, initial_window: int) -> int:
    rounds, sent, window = 0, 0, initial_window
    while sent < payload_bytes:
        sent += window
        window *= 2
        rounds += 1
    return rounds
```

| Response size | TCP rounds (IW 14,600) | QUIC rounds (IW 12,000) |
|---|---:|---:|
| 1 KiB | 1 | 1 |
| 14,600 bytes | 1 | 2 |
| 14,601 bytes | 2 | 2 |
| 100 KiB | 4 | 4 |
| 1 MiB | 7 | 7 |
| 10 MiB | 10 | 10 |

The boundary rows are the point: a response of exactly 14,600 bytes finishes in one flight over TCP and one byte more costs a whole extra RTT, which is why trimming a JSON payload below the initial window is a latency optimization and trimming it by 5 percent elsewhere is not.
For a 100 KiB response on a new TLS 1.3 connection at 50 ms RTT the model gives the first byte at 3 RTT (150 ms) and the last round three RTTs later, about 300 ms; it ignores delayed ACKs, which slow the doubling (RFC 5681 Section 3.1 grows the window by at most one SMSS per ACK), pacing, loss, a receiver window that binds, and a server that reuses a cached window across connections.
The tests `test_initial_windows_follow_rfc_equations` and `test_slow_start_rounds_step_at_window_boundaries` pin the equations and the byte boundaries.

### TLS: bytes, CPU, and the QUIC amplification limit

The lab runs a real handshake between two `ssl.SSLObject` peers joined by `ssl.MemoryBIO` pairs, with a self-signed ECDSA P-256 certificate (305 bytes DER in the verification run; the length varies by a byte or two with the DER signature), so no sockets are involved and the cost is pure CPU plus the bytes each side emitted.
A TLS 1.3 record carries at most 2^14 bytes of plaintext (RFC 8446 Section 5.1) and a protected record at most 2^14 + 256 bytes (RFC 8446 Section 5.2).

Handshake bytes per direction from `TlsHarness.handshake` (three full-plus-resumed pairs per version, identical within the run), CPython 3.14.6 `ssl` with OpenSSL 3.5.7 (9 Jun 2026 build), macOS 27.3 arm64, 2026-11-29:

| Handshake | Client to server | Server to client |
|---|---:|---:|
| TLS 1.3 full (`TLS_AES_256_GCM_SHA384`) | 1,549 | about 2,274 |
| TLS 1.3 resumed | 1,820 | 1,584 |
| TLS 1.2 full (`ECDHE-ECDSA-AES256-GCM-SHA384`) | 276 | about 761 |
| TLS 1.2 resumed | 568 | 141 |

The server-to-client counts vary by a byte or two between harness instances because each generates a new key and a DER ECDSA signature has a variable length, so the lab asserts only the structure (resumed sends fewer server bytes than full), not exact values.
The client column is the whole client flight: the TLS 1.3 ClientHello record alone is 1,469 bytes, against 276 bytes for the entire TLS 1.2 client side of a full handshake.
Parsing that ClientHello shows why: its `key_share` extension carries an `X25519MLKEM768` share (group `0x11ec`, 1,216 bytes) next to an `X25519` share (32 bytes), and `0x11ec` (4588) is the hybrid X25519 plus ML-KEM-768 group in the IANA TLS Supported Groups registry (RFC 10024).
It matters because a QUIC client must pad each Initial datagram to at least 1200 bytes (RFC 9000 Section 14.1) and a ClientHello this size no longer fits one 1200-byte datagram (Python's `ssl` ClientHello is not a QUIC ClientHello, so this indicates the size, not a measurement of any QUIC stack).
Before it validates the client's address a QUIC server may send at most three times the data it received (RFC 9000 Section 8), so with a 1200-byte Initial the server's first flight is capped at 3,600 bytes; a real certificate chain of several KiB can exceed that and costs an extra round trip, which `test_server_flight_must_fit_three_times_the_client_initial` demonstrates with a 3,000-byte margin on the lab's small chain.

### Header, URI, and body limits

The RFCs set recommendations, not maxima.
It is RECOMMENDED that all senders and recipients support at least 8000 octets in URIs (RFC 9110 Section 4.1) and request lines (RFC 9112 Section 3), and recipients may enforce stricter limits: `414 URI Too Long` (RFC 9110 Section 15.5.15), `413 Content Too Large` (RFC 9110 Section 15.5.14), and `431 Request Header Fields Too Large` (RFC 6585 Section 5).

HTTP/2 and HTTP/3 account header size differently from HTTP/1.1.
`SETTINGS_MAX_HEADER_LIST_SIZE` is advisory and counts the uncompressed size of each field line as name octets plus value octets plus 32 octets of overhead (RFC 9113 Section 6.5.2).
HPACK table entries use the same formula (RFC 7541 Section 4.1), and HTTP/3 has the parallel `SETTINGS_MAX_FIELD_SECTION_SIZE` (RFC 9114 Section 4.2.2, Section 7.2.4.1).
Because the limit is advisory and per hop, a request may meet a lower unknown limit at an intermediary, and a server that receives a larger field block than it is willing to handle "can send" `431` (RFC 9113 Section 10.5.1; RFC 9114 Section 4.2.2 says the same for HTTP/3).
The lab's `field_section_size` implements the formula and `http1_head_size` counts HTTP/1.1 head octets including the final blank line.

The compressed block is a poor proxy for what the receiver must hold.
HPACK bounds the dynamic table by `SETTINGS_HEADER_TABLE_SIZE` (RFC 7541 Section 7.3), but an encoder can insert a field once and then refer to it with a one-byte index, so a small block expands into a large header list that the table limit does not bound.
`test_hpack_amplifies_repeated_fields_until_the_list_limit_trips` encodes the same 4,000-byte field 17 times: the wire block is 3,522 bytes (the test asserts under 4,100; the Huffman-coded value is about 3,500 bytes and each repeat costs one byte), the decoded list is 17 x 4,033 = 68,561 bytes, the `hpack` 4.2.0 decoder's default `max_header_list_size` of 65,536 (`DEFAULT_MAX_HEADER_LIST_SIZE = 2 ** 16`, hpack 4.2.0 hpack/hpack.py, `Decoder.__init__`) rejects it with `OversizedHeaderListError`, and sixteen copies (64,528 bytes, 3,521 wire bytes) pass.
That is an amplification of about 19x (68,561 / 3,522; the test asserts more than 15x), which is why the header list limit, not the compressed size, is the number to configure; see [[HPACK-Header-Compression-and-Dynamic-Table-Security]].

HTTP/1.1 limits are enforced by whichever parser sees the bytes first.
`h11` 0.16.0 caps only an incomplete event: `DEFAULT_MAX_INCOMPLETE_EVENT_SIZE = 16 * 1024` and `Connection.next_event` raises `RemoteProtocolError("Receive buffer too long", error_status_hint=431)` when the buffer exceeds the cap without a complete event (h11 0.16.0 h11/_connection.py, `Connection.next_event`).
`test_h11_caps_only_incomplete_events_at_16_kib` shows the consequence: a 16,384-byte prefix returns `NEED_DATA`, a 16,385-byte prefix raises with hint `431`, and a 17,000-byte head whose terminating blank line arrives in the same chunk is accepted as a `Request`.
So when Uvicorn runs on `h11`, its effective header cap depends on how the kernel chunks the bytes.
Uvicorn passes `h11_max_incomplete_event_size` to `h11.Connection` and on any `RemoteProtocolError` answers a generic `400` "Invalid HTTP request received." rather than `431` (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, `H11Protocol.__init__` and `handle_events`).
Uvicorn runs on `h11` only with `--http h11` or when `httptools` is not importable: the default `--http auto` selects `HttpToolsProtocol` whenever `import httptools` succeeds (uvicorn 0.54.0 uvicorn/protocols/http/auto.py, `AutoHTTPProtocol`), and this lab workspace installs httptools 0.9.0.
The `httptools` parser (llhttp) has no head-size cap of its own: a one-off check on 2026-11-29 (CPython 3.14.6) fed `HttpRequestParser.feed_data` a 1,000,000-byte header value in 100 chunks of 10,000 bytes and it completed the headers without error; its parse errors get the same generic `400` (uvicorn 0.54.0 uvicorn/protocols/http/httptools_impl.py, `HttpToolsProtocol.data_received`).
Gunicorn 26.2.0 enforces explicit limits: `limit_request_line` 4094 (0 means unlimited, maximum 8190), `limit_request_fields` 100 (maximum 32768), and `limit_request_field_size` 8190 (0 means unlimited) (gunicorn 26.2.0 gunicorn/config.py, `LimitRequestLine`, `LimitRequestFields`, `LimitRequestFieldSize`; gunicorn/http/message.py, `MAX_REQUEST_LINE = 8190`).

Body limits are mostly the proxy's job, because Uvicorn 0.54.0 has no request-body size option (its `uvicorn/config.py` contains no body limit); the framework sees the stream.
Starlette 1.10.0 caps form parsing: each part at 1 MiB (`max_part_size`), 1000 fields, 1000 files, and spools a file to disk past 1 MiB (`SpooledTemporaryFile(max_size=self.spool_max_size)`) (starlette 1.10.0 starlette/requests.py, `Request.form`; starlette/formparsers.py, `MultiPartParser`).
`test_starlette_form_part_cap_is_one_mebibyte` shows a form part of exactly 1,048,576 bytes returns `200` and one byte more returns `400`, and `test_starlette_form_field_count_cap_is_one_thousand` shows the same boundary at 1000 and 1001 fields.

### Serialization, parsing, and number limits

JSON is a text format with sharp numeric edges.
RFC 8259 Section 6 allows implementations to limit the range and precision of numbers and says good interoperability comes from expecting no more than IEEE 754 binary64, and I-JSON warns that a sender "cannot expect a receiver to treat an integer whose absolute value is greater than 9007199254740991" (outside -(2^53) + 1 to (2^53) - 1) "as an exact value" (RFC 7493 Section 2.2).
`exceeds_ijson_range` encodes that, and the test shows `float(2**53 + 1) == float(2**53)`, so a 64-bit identifier serialized as a JSON number silently changes in any double-based peer such as a JavaScript client.
Python keeps the exact integer, which hides the bug in Python-only tests.
Base64 expands data by 4/3 rounded up to a multiple of four characters (RFC 4648 Section 4); `base64_size(n) = 4 x ceil(n / 3)` is asserted against the standard library for 0 to 63 bytes.
Encoded size for 100 sample records (`sample_records(100)`, a typical list endpoint shape) is exact and deterministic:

| Encoder | Bytes | Note |
|---|---:|---|
| `json.dumps` default separators | 13,002 | `", "` and `": "` add one byte each |
| `json.dumps` compact | 11,703 | |
| `orjson.dumps` 3.13.0 | 11,703 | identical to compact JSON |
| `msgspec.json.encode` 0.22.0 | 11,703 | identical to compact JSON |
| `msgspec.msgpack.encode` | 9,203 | binary, 21 percent smaller than compact JSON |

`test_encoder_sizes_differ_by_exactly_the_separator_bytes` asserts that the default-separator overhead equals the count of `", "` and `": "` tokens (1,299 bytes), so the 11 percent default overhead is exactly the spaces.
Gzip level 6 compresses 500 such records from 59,303 to 5,547 bytes (9.4 percent), and random bytes grow when compressed (`test_gzip_helps_repetitive_json_and_cannot_help_random_bytes`); see [[HTTP-Compression-Gzip-Brotli-Zstandard-and-BREACH]] for why compressing secrets next to attacker input is unsafe.

Parsers have depth and size limits that differ by library and by CPython build.
CPython 3.12 and later cap integer-string conversion at 4300 digits by default, which Python's documentation introduces "to avoid CVE 2020-10735" (Python docs, Built-in Types, "Integer string conversion length limitation"; `sys.int_info.default_max_str_digits`), so `json.loads("1" * 4301)` raises `ValueError` while 4300 digits parse (`test_python_int_digit_limit_applies_to_json_numbers`).
`orjson` 3.13.0 rejects arrays nested deeper than 1024 with `JSONDecodeError: depth limit exceeded` (bisected on 3.14.6: depth 1024 parses and depth 1025 raises; its README says it raises "if a combination of array or object recurses 1024 levels deep"), while `json` and `msgspec` rely on the interpreter's recursion protection; the portability table shows that protection is not uniform.

### Hashing, signing, and key exchange

Password hashing is the one place an API should be slow on purpose.
`argon2-cffi` 25.1.0 defaults to Argon2id with `time_cost=3`, `memory_cost=65536` KiB (64 MiB), `parallelism=4`, a 32-byte hash and a 16-byte salt (argon2-cffi 25.1.0 argon2/profiles.py, `RFC_9106_LOW_MEMORY`; argon2/_password_hasher.py, `PasswordHasher`), which is the RFC 9106 "SECOND RECOMMENDED" option of `t=3`, `p=4`, 64 MiB, the "uniformly safe option" when "much less memory is available"; the "FIRST RECOMMENDED" option is `t=1`, `p=4`, 2 GiB (RFC 9106 Section 4, Section 7.4).
Each hash therefore reserves 64 MiB for its duration; 100 concurrent logins reserve 6.4 GiB, which is the resource-consumption lever OWASP API4:2023 describes under "Unrestricted Resource Consumption".
Measured costs are in the table below; the checks `test_suite_orders_hashing_and_signing_costs` assert only coarse ratios (Argon2 at least 1000x SHA-256, SHA-256 cheaper than Ed25519, RSA-2048 signing slower than ECDSA P-256 and Ed25519, X25519 cheaper than RSA-2048 signing).

### ASGI dispatch and worker throughput ceilings

Sync endpoints run in AnyIO's default worker-thread limiter, which holds 40 tokens (anyio 4.16.0 anyio/_backends/_asyncio.py, `AsyncIOBackend.current_default_thread_limiter`, `CapacityLimiter(40)`).
Starlette's `request_response` wraps a non-async endpoint with `run_in_threadpool` (starlette 1.10.0 starlette/routing.py, `request_response`) and FastAPI does the same for sync endpoints (fastapi 0.162.0 fastapi/routing.py, `run_endpoint_function`) and sync dependencies (fastapi 0.162.0 fastapi/dependencies/utils.py, `solve_dependencies`).
`test_default_thread_limiter_is_forty_and_caps_sync_concurrency` launches 50 blocking calls through `anyio.to_thread.run_sync` and asserts the observed peak concurrency is exactly 40.
So a sync endpoint that blocks for 100 ms saturates one process at `40 / 0.1 = 400` requests per second regardless of core count, and with the GIL the real ceiling for CPU-bound handlers is lower.

Three formulas bound every worker pool, and the lab implements and tests each:
- Saturation throughput of `c` independent slots is `c / S` (`max_rps`): 4 workers at 20 ms service time give 200 requests per second.
- Little's law `L = lambda x W` gives the average requests in flight (`littles_law_concurrency`): 200 requests per second at 50 ms latency means 10 in flight, which is also how big a database pool must be to avoid queueing on it.
- An M/M/1 queue has mean response time `S / (1 - rho)` (`mm1_response_time`), so at utilization 0.5, 0.7, 0.8, 0.9, 0.95, and 0.99 the response time is 2.0, 3.3, 5.0, 10, 20, and 100 times the service time.
- Pooling servers helps more than the arithmetic of `c / S` suggests: Erlang C (`erlang_c`) gives the probability an arrival waits in an M/M/c queue, and at 70 percent utilization 8 servers pooled behind one queue give a mean response of 1.113 service times against 3.33 for a single server (`mmc_response_time(8, 1.0, 5.6)` against `mm1_response_time(1.0, 0.7)`; `test_erlang_c_known_values_and_pooling_effect` pins `C(1, 0.8) = 0.8`, `C(2, 1) = 1/3`, the M/M/1 reduction, and that 8 pooled servers at 80 percent respond in under half the single-server time).
- To stay at or below 70 percent utilization at 1000 requests per second with 20 ms service time you need `ceil(1000 x 0.02 / 0.7) = 29` execution slots (`workers_for`).

Gunicorn's own guidance for `workers` is "generally in the `2-4 x $(NUM_CORES)` range" (gunicorn 26.2.0 gunicorn/config.py, `Workers`), a starting point to be revised by the queueing numbers above; topology trade-offs are in [[Multi-Process-Worker-Topologies-Gunicorn-Uvicorn-Workers-vs-Kubernetes-Replicas]] and capacity method in [[Capacity-Planning-with-Littles-Law-and-the-Universal-Scalability-Law]].

## Numbers and limits

All measured rows come from one run of `.venv/bin/python -m api_labs.f27_reference.api_numbers` run from `labs/` on 2026-12-06, on an Apple M3 Pro (arm64, 6 performance and 6 efficiency cores), macOS 27.3 (Darwin 27.3.0), CPython 3.14.6 (uv-managed), `ssl` on OpenSSL 3.5.7 and `cryptography` 50.0.2 on its bundled OpenSSL 4.0.3, while other jobs held the host at a load average of about 24.
`run_suite` sizes each operation's batch until the fastest of three timings lasts 5 ms (`min_seconds=0.005`), then times one batch of every operation in turn for 40 rounds and keeps each operation's fastest batch, following the `timeit` guidance that "the min() of the result is probably the only number you should be interested in" (Python docs, `timeit`); interleaving the rounds spreads host load over every operation instead of letting it land on whichever one is being timed.
A second run will differ: the drafting run on the same machine measured some rows far higher (for example RSA-2048 signing at 1.29 ms against 0.44 ms here), and the 2026-11-29 run of the earlier harness, which timed each operation's five batches back to back, measured Argon2id at 49.1 ms and Pydantic validation at 98,653 ns against 35.1 ms and 62,302 ns here, so treat the ratios as more stable than the absolutes and neither as a constant.
Nothing was measured over a real network, so no row below is a network latency measured here.

### Network and hardware reference points

| Number | Value | Kind and source |
|---|---|---|
| L1 cache reference | 0.5 ns | specified, Dean gist (c. 2012), also on the Norvig page |
| Main memory reference | 100 ns | specified, Dean gist (c. 2012) |
| Mutex lock/unlock | 25 ns | specified, Dean gist (c. 2012), also on the Norvig page |
| Read 4 KiB randomly from SSD | 150 us | specified, Dean gist (c. 2012, "SSD*" row) |
| Round trip within same datacenter | 500 us | specified, Dean gist (c. 2012) |
| Disk seek | 10 ms | specified, Dean gist (c. 2012) |
| Packet CA to Netherlands to CA | 150 ms | specified, Dean gist (c. 2012) |
| Frontier LLM time to first token | 1,000 ms | specified, Dean gist 2026 additions ("Short prompt, no cache (2026)", fetched 2026-11-29) |
| Loopback TCP ping-pong, 1 byte, median of 2000 | 21.79 us | measured, 2026-12-06, M3 Pro, macOS 27.3, CPython 3.14.6 |
| In-memory SQLite `SELECT` by primary key | 630 ns | measured, same run |
| Fiber RTT floor per 1000 km | 10.0 ms (n=1.5) | computed, lab assumption |

The hardware rows are folklore-grade: the gist's header says "~2012 except when noted" and its 2026 rows are the maintainers' estimates, so use them for orders of magnitude only.
Compare the in-memory SQLite lookup (630 ns) with the datacenter round trip (500 us): a database over a network pays roughly 790 times the engine's own lookup cost just in the round trip, which is why N+1 query patterns dominate; see [[Eliminating-N-Plus-1-Queries-Selectinload-Joinedload-Subqueryload-and-Raiseload]].

### Protocol and header limits

| Limit | Value | Kind and source |
|---|---|---|
| Minimum recommended URI / request-line support | 8000 octets | specified, RFC 9110 Section 4.1, RFC 9112 Section 3 |
| HTTP/2 default `SETTINGS_HEADER_TABLE_SIZE` | 4,096 | specified, RFC 9113 Section 6.5.2 |
| HTTP/2 `SETTINGS_MAX_CONCURRENT_STREAMS` | unlimited initially, "recommended" no smaller than 100 | specified, RFC 9113 Section 6.5.2 |
| HTTP/2 default stream and connection window | 65,535 | specified, RFC 9113 Section 6.5.2, Section 6.9.2 |
| HTTP/2 default and minimum `SETTINGS_MAX_FRAME_SIZE` | 16,384 (max 16,777,215) | specified, RFC 9113 Section 6.5.2 |
| Field line overhead for header list size | name + value + 32 | specified, RFC 9113 Section 6.5.2, RFC 7541 Section 4.1 |
| TLS record plaintext maximum | 16,384 | specified, RFC 8446 Section 5.1 |
| TLS 1.3 ticket lifetime maximum | 604,800 s (7 days) | specified, RFC 8446 Section 4.6.1 |
| QUIC minimum datagram / Initial padding | 1,200 bytes | specified, RFC 9000 Section 14, Section 14.1 |
| QUIC anti-amplification factor | 3x | specified, RFC 9000 Section 8 |
| TCP initial window | 10 segments, 14,600 bytes at MSS 1460 | specified, RFC 6928 Section 2 |
| QUIC initial window | min(10 x datagram, max(14,720, 2 x datagram)) | specified, RFC 9002 Section 7.2 |
| I-JSON integer range | +/- (2^53 - 1) | specified, RFC 7493 Section 2.2 |
| CPython int-to-str digit limit | 4,300 | specified, Python docs; source-read, `sys.int_info` |
| `h11` incomplete event cap | 16,384 | source-read, h11 0.16.0 |
| `h2` 4.4.1 local defaults | table 4,096; streams 100; window 65,535; frame 16,384; header list 65,536 | source-read, lab-asserted |
| `hpack` 4.2.0 decoder header list cap | 65,536 | source-read, lab-asserted |

### Server, proxy, and platform defaults

| Component | Setting and default | Kind and source |
|---|---|---|
| Uvicorn 0.54.0 | `backlog` 2048, `timeout_keep_alive` 5 s, `ws_max_size` 16 MiB, flow-control `HIGH_WATER_LIMIT` 65,536 (lab-asserted); `limit_concurrency` none (503 when set and reached), `--http auto` picks `httptools` when importable (source-read only) | source-read, uvicorn/config.py `Config.__init__`, uvicorn/protocols/http/flow_control.py, uvicorn/protocols/http/auto.py |
| Hypercorn 0.18.0 | `backlog` 100, `keep_alive_timeout` 5 s, `graceful_timeout` 3 s, `h11_max_incomplete_size` 16 KiB, `h2_max_concurrent_streams` 100, `h2_max_header_list_size` 65,536, `h2_max_inbound_frame_size` 16,384, `max_app_queue_size` 10 | source-read, hypercorn/config.py `Config`, lab-asserted |
| Gunicorn 26.2.0 | `backlog` 2048, `timeout` 30 s, `graceful_timeout` 30 s, `keepalive` 2 s, `worker_connections` 1000 (`gthread` and `gevent` only), `limit_request_line` 4094, `limit_request_fields` 100, `limit_request_field_size` 8190 (lab-asserted); `workers` 1 unless `WEB_CONCURRENCY` is set (source-read only) | source-read, gunicorn/config.py |
| Granian 2.8.7 | HTTP/1 header read timeout 30,000 ms, HTTP/1 buffer 417,792 (`8192 + 4096 * 100`), HTTP/2 streams 200, frame 16,384, stream window 1 MiB (lab-asserted, granian/http.py `HTTP1Settings`, `HTTP2Settings`); `backlog` 1024, minimum 128 (source-read only, granian/cli.py and granian/server/common.py) | source-read |
| Starlette 1.10.0 forms | part 1 MiB, 1000 fields, 1000 files, spool 1 MiB | source-read, lab-asserted and boundary-tested |
| AnyIO 4.16.0 | default thread limiter 40 | source-read, lab-asserted and concurrency-tested |
| SQLAlchemy 2.1.8 `QueuePool` | `pool_size` 5, `max_overflow` 10, `timeout` 30 s | source-read, lab-asserted |
| asyncpg 0.32.0 `create_pool` | `min_size` 10, `max_size` 10, `max_queries` 50,000 | source-read, lab-asserted |
| nginx | `client_max_body_size` 1m (413), `large_client_header_buffers` 4 8k (414/400), `client_header_buffer_size` 1k, `keepalive_timeout` 75s, `keepalive_requests` 1000 | specified, nginx core module docs, fetched 2026-11-29 |
| Apache httpd 2.4 | `LimitRequestFields` 100, `LimitRequestFieldSize` 8190, `LimitRequestLine` 8190, `LimitRequestBody` 1,073,741,824 | specified, mod_core docs, fetched 2026-11-29 |
| Envoy HTTP connection manager | `max_request_headers_kb` 60 KiB default (431), `stream_idle_timeout` 5 minutes | specified, Envoy API docs, fetched 2026-11-29 |
| PostgreSQL | `max_connections` default typically 100 | specified, PostgreSQL docs (current), fetched 2026-11-29 |
| AWS Lambda | synchronous payload 6 MB request and 6 MB response, 200 MB streamed response, 1 MB asynchronous, 1 MB request line plus headers; 1,769 MB memory is one vCPU | specified, Lambda quotas page (as of 2026-11) |
| AWS API Gateway | account throttle 10,000 requests per second with a 5,000-request burst bucket; 2,500 requests per second with a 1,250 burst in 13 listed Regions (for example Africa (Cape Town) and Europe (Milan)) | specified, API Gateway quotas page (as of 2026-11) |

### Measured CPU costs (single run, one machine)

| Operation | Time per call | Derived |
|---|---:|---|
| `json.dumps`, 100 records (default separators, 13,002 bytes out) | 59,166 ns | 220 MB/s |
| `orjson.dumps`, same records (11,703 bytes out) | 9,277 ns | 1.26 GB/s, 6.4x faster than `json.dumps` |
| `msgspec.json.encode`, same records (11,703 bytes out) | 12,837 ns | 912 MB/s |
| `msgspec.msgpack.encode`, same records (9,203 bytes out) | 9,064 ns | |
| `json.loads` of the 13,002-byte `json.dumps` text | 47,537 ns | 274 MB/s |
| `orjson.loads`, same 13,002-byte input | 24,309 ns | 535 MB/s |
| `msgspec` typed decode (`list[Item]`), same input | 21,379 ns | 608 MB/s |
| Pydantic `TypeAdapter(list[Model]).validate_json`, same input | 62,302 ns | 209 MB/s |
| SHA-256, 1 KiB | 585 ns | 1.75 GB/s |
| HMAC-SHA256, 1 KiB (`hmac.digest`) | 1,154 ns | |
| Argon2id, `PasswordHasher()` defaults | 35,112,875 ns (35.1 ms) | about 60,000x SHA-256; about 28 sequential hashes per second on this machine |
| ECDSA P-256 sign | 15,635 ns | |
| Ed25519 sign | 24,000 ns | |
| RSA-2048 PKCS#1 v1.5 sign | 435,427 ns (0.44 ms) | 28x ECDSA P-256 |
| X25519 exchange | 24,162 ns | |
| TLS 1.2 full handshake, both peers, in memory | 253,255 ns | 3,949 per second |
| TLS 1.3 full handshake, both peers, in memory | 412,750 ns | 2,423 per second |
| TLS 1.3 resumed handshake, both peers, in memory | 313,122 ns | not reliably cheaper than full across runs |
| Raw ASGI app (one start, one body) | 379 ns | upper bound 2.6 M/s |
| Starlette route, prebuilt `Response` | 4,254 ns | upper bound 235 k/s |
| FastAPI route returning a `dict` | 19,069 ns | upper bound 52 k/s |
| FastAPI route with `response_model` | 19,789 ns | upper bound 51 k/s |
| `httpx.AsyncClient` + `ASGITransport` GET to Starlette | 70,976 ns | 17x the Starlette dispatch alone |
| `await asyncio.sleep(0)` | 13,419 ns | |
| `await create_task(sleep(0))` | 40,994 ns | |

Read the table with these cautions.
The "upper bound" figures are `1e9 / ns`, the dispatch cost alone: they exclude the HTTP parser, the socket, the handler, serialization, and the kernel, so a real server delivers a fraction of them.
The `httpx` row shows why in-process test clients are not capacity tools: the client's own work is about seventeen times the server dispatch it measures.
The TLS handshake rows time both peers on one core, so they are not a server-only figure, and the in-memory handshake has a single self-signed certificate, no chain, no OCSP, and no network.
The resumed TLS 1.3 handshake measured 313,122 ns against 412,750 ns for a full one in this run, but the drafter reported runs of the same suite with the resumed handshake slower (one at 851,992 ns against 538,894 ns, and the ordering failing in 4 of 7 runs), so the lab does not assert that ordering; what resumption reliably saves is round trips and bytes (the byte table above), not CPU.
In this run the Ed25519 sign (24,000 ns) and X25519 exchange (24,162 ns) cost more than ECDSA P-256 signing (15,635 ns) with `cryptography` 50.0.2 on OpenSSL 4.0.3, the opposite of common folklore; this is an observation of one build, and the cause was not investigated, so do not generalize it.
The `asyncio.sleep(0)` cost of 13 us is high for a loop iteration and was not investigated; treat the two asyncio rows as an observation of this run only.

## Portability

Every cell was produced on 2026-11-29 on macOS 27.3 arm64, unless a source is cited.
The suite row comes from the drafting run (`uv run --frozen --python <interpreter> pytest <test file> -q`, each in its own environment); the verification pass re-ran it only on the workspace 3.14.6, because the lab matrix is paused by the user's 2026-11-11 instruction.
The verification pass re-executed the behavior rows on every interpreter with two one-off scripts that are not part of the lab: the main-thread `json`, `msgspec`, `orjson`, and digit-limit rows under `uv run --no-project --python <interpreter> --with msgspec==0.22.0 --with orjson==3.13.0 python -I <script>`, where every drafted cell matched, and the two thread-stack rows, which it added, by calling `json.loads` inside `threading.Thread` after `threading.stack_size(n)`.

| Behavior | 3.12.13 | 3.13.18 | 3.14.6 (workspace) | 3.14.10 (Homebrew) | 3.15.2 (Homebrew) | 3.15.0b3 free-threaded |
|---|---|---|---|---|---|---|
| Lab suite, 42 tests | pass | pass | pass | pass | pass | not run |
| `json.loads` of 100,000 nested arrays, main thread | `RecursionError` ("maximum recursion depth exceeded") | `RecursionError` (same message) | `RecursionError` ("Stack overflow (used 8144 kB)") | parsed | parsed | not run |
| Same, in a thread with `threading.stack_size(8 MiB)` | `RecursionError` | `RecursionError` | `RecursionError` | `RecursionError` ("Stack overflow (used 8172 kB)") | `RecursionError` (same message) | not run |
| Same, in a thread with `threading.stack_size(16 MiB)` | `RecursionError` | `RecursionError` | `RecursionError` ("Stack overflow (used 16364 kB)") | parsed | parsed | not run |
| `msgspec.json.decode`, same input, main thread | `RecursionError` | `RecursionError` | `RecursionError` ("Stack overflow (used 8144 kB)") | `RecursionError` ("Stack overflow (used 16352 kB)") | `RecursionError` (same message) | not run |
| `orjson.loads`, same input | `JSONDecodeError` ("depth limit exceeded") | `JSONDecodeError` | `JSONDecodeError` | `JSONDecodeError` | `JSONDecodeError` | not run |
| `sys.int_info.default_max_str_digits` | 4300 | 4300 | 4300 | 4300 | 4300 | not run |

The 3.12.13 and 3.14.6 builds are uv-managed standalone builds and the 3.13.18, 3.14.10, and 3.15.2 builds are Homebrew builds.
On 3.12 and 3.13 the failure is the recursion-limit counter, so thread stack size does not matter; from 3.14 the check is a stack-overflow guard, so the outcome depends on the stack of the thread doing the parse.
Two separate effects are visible: the Homebrew builds' main thread has about 16 MiB of stack (the `msgspec` overflow reports 16352 kB used) against about 8 MiB on the uv build (8144 kB), and in an equal 16 MiB thread 3.14.6 still overflows while 3.14.10 and 3.15.2 parse, so 3.14.6 also uses more stack per nesting level.
A one-off bisection on 2026-11-29 (`python -I <script>` on macOS 27.3 arm64, `json.loads` of `"[" * n + "]" * n` inside a thread after `threading.stack_size`) measured the largest depth that parses: in a 16 MiB thread 74,799 on the uv-managed 3.14.6, 116,353 on Homebrew 3.14.10, and 130,897 on Homebrew 3.15.2; in a 32 MiB thread 149,698, 232,861, and 261,970.
That is about 224, 144, and 128 bytes of stack per nesting level, and the ratio holds at both thread sizes, so the per-level cost is a property of the interpreter build and not of the guard threshold.
These are three builds, not a controlled comparison: the 3.14.6 build and the two Homebrew builds differ in release and in toolchain at once, and `sysconfig` reports the compiler as `cc` for the uv build and `clang` for the Homebrew builds, so this note attributes the difference to the build and does not say which factor causes it.
The portable consequence is stated by `test_deeply_nested_json_never_returns_a_wrong_answer`: a parse either fails with `RecursionError` or returns the correct structure, but an API that relies on `RecursionError` to reject hostile depth is relying on interpreter behavior that varies; enforce depth and size at the edge (see Security and robustness).
The free-threaded leg could not run: `uv sync --frozen` for 3.15.0b3 free-threaded failed to build `aioquic`, `pylsqpack`, and `orjson` and found no `psycopg-binary` wheel, and the `hypothesis` pytest plugin failed to import `hypothesis._native`; the matrix targets 3.15.2t but only 3.15.0b3t was available.
The uv-resolved `3.15` selector also picked the same 3.15.0b3 non-free-threaded build, where the `hypothesis` plugin failed identically, so the 3.15.2 column uses `/opt/homebrew/bin/python3.15`.
The matrix versions in `STYLE.md` are 3.12.16, 3.13.18, 3.14.10, 3.15.2, and 3.15.2t; the interpreters here were 3.12.13 (not 3.12.16), and no container leg (Debian Trixie, Alpine musl) was run.

| Dimension | Status |
|---|---|
| Servers (Uvicorn, Hypercorn, Granian, Gunicorn) | defaults read from source, most of them asserted (the server defaults table marks the source-read-only ones); no server was started |
| HTTP/1.1 | `h11` 0.16.0 buffer semantics tested in process; the `httptools` 0.9.0 parser that Uvicorn's default `auto` picks here was checked by one one-off call, not by the lab |
| HTTP/2 | `h2` 4.4.1 and `hpack` 4.2.0 defaults asserted; HPACK amplification tested |
| HTTP/3 over QUIC | arithmetic from RFC 9000, 9001, 9002 only; `aioquic` not exercised |
| Library point releases | pinned in `labs/pyproject.toml`; a bump that changes any default in `DOCUMENTED_LIMITS` fails `test_documented_limits_equal_installed_library_defaults` |

## Worked example

The implementation is [implementation](../labs/src/api_labs/f27_reference/api_numbers.py) and the test is [test](../labs/tests/f27_reference/test_numbers_every_api_engineer_should_know_latencies_limits_and_throughput.py).
The module has four parts: pure functions for the arithmetic (`great_circle_km`, `round_trips_to_first_byte`, `initial_window_tcp`, `slow_start_rounds`, `field_section_size`, `mm1_response_time`, `erlang_c`, `workers_for`), a registry (`DOCUMENTED_LIMITS` and `observed_limits`) that reads the pinned libraries, a measurement harness (`measure_interleaved_ns`, `measure_interleaved_async_ns`, `measure_ns`, `run_suite`), and an in-memory TLS harness (`TlsHarness`).

The limits registry is the part that keeps this note honest.
This is a simplified excerpt:

```python
# simplified excerpt of api_numbers.py
def _signature_default(obj: Any, parameter: str) -> Any:
    return inspect.signature(obj).parameters[parameter].default

def observed_limits() -> dict[str, int]:
    h11_conn = importlib.import_module("h11._connection")
    uvicorn_cfg = importlib.import_module("uvicorn.config").Config
    gun = importlib.import_module("gunicorn.config").Config().settings
    ...
    return {
        "h11.max_incomplete_event_size": h11_conn.DEFAULT_MAX_INCOMPLETE_EVENT_SIZE,
        "uvicorn.backlog": _signature_default(uvicorn_cfg.__init__, "backlog"),
        "gunicorn.limit_request_line": gun["limit_request_line"].default,
        ...
    }
```

The test compares it to the documented table key by key:

```python
# simplified excerpt of the test file
def test_documented_limits_equal_installed_library_defaults() -> None:
    observed = n.observed_limits()
    assert set(observed) == set(n.DOCUMENTED_LIMITS)
    mismatches = {k: (observed[k], v) for k, v in n.DOCUMENTED_LIMITS.items() if observed[k] != v}
    assert mismatches == {}
```

The `h11` boundary test is the clearest example of a number that is a byte-exact fact:

```python
# simplified excerpt of the test file
def test_h11_caps_only_incomplete_events_at_16_kib() -> None:
    limit = n.DOCUMENTED_LIMITS["h11.max_incomplete_event_size"]
    at_limit = h11.Connection(h11.SERVER)
    at_limit.receive_data(_prefix(limit))
    assert at_limit.next_event() is h11.NEED_DATA
    over = h11.Connection(h11.SERVER)
    over.receive_data(_prefix(limit + 1))
    with pytest.raises(h11.RemoteProtocolError, match="Receive buffer too long") as info:
        over.next_event()
    assert info.value.error_status_hint == 431
    whole = h11.Connection(h11.SERVER)
    whole.receive_data(_prefix(limit + 1000) + b"\r\n\r\n")
    assert isinstance(whole.next_event(), h11.Request)
```

Captured on 2026-12-06, after the harness change, macOS 27.3 arm64 (Apple M3 Pro), CPython 3.14.6, from `labs/`:

```text
$ uv run --frozen pytest tests/f27_reference/test_numbers_every_api_engineer_should_know_latencies_limits_and_throughput.py -q
..........................................                               [100%]
42 passed in 15.10s
```

The drafting run reported the same file on the other interpreters (each `uv run --frozen --python <interpreter> pytest <file> -q`): 3.12.13 `42 passed in 7.93s`, 3.13.18 `42 passed in 7.13s`, 3.14.10 `42 passed in 7.60s`, 3.15.2 `42 passed in 11.52s`; the verification did not repeat those runs (lab matrix paused).

The measured table came from the module's `main`, run once on 2026-12-06:

```text
$ .venv/bin/python -m api_labs.f27_reference.api_numbers
python 3.14.6 on darwin
asgi.fastapi_dict_route                    19,069 ns
asgi.fastapi_response_model                19,789 ns
asgi.httpx_client_starlette                70,976 ns
asgi.raw                                      379 ns
asgi.starlette_route                        4,254 ns
asyncio.create_task_await                  40,994 ns
asyncio.sleep0                             13,419 ns
db.sqlite_memory_select_pk                    630 ns
decode.json_loads_100                      47,537 ns
decode.msgspec_typed_100                   21,379 ns
decode.orjson_loads_100                    24,309 ns
decode.pydantic_validate_json_100          62,302 ns
encode.json_dumps_100                      59,166 ns
encode.msgspec_json_100                    12,837 ns
encode.msgspec_msgpack_100                  9,064 ns
encode.orjson_dumps_100                     9,277 ns
hash.argon2id_default                  35,112,875 ns
hash.hmac_sha256_1KiB                       1,154 ns
hash.sha256_1KiB                              585 ns
kex.x25519_exchange                        24,162 ns
net.loopback_tcp_rtt_median                21,791 ns
sign.ecdsa_p256                            15,635 ns
sign.ed25519                               24,000 ns
sign.rsa2048_pkcs1v15                     435,427 ns
tls.handshake_tls12_full                  253,255 ns
tls.handshake_tls13_full                  412,750 ns
tls.handshake_tls13_resumed               313,122 ns
```

The ordering tests (`test_suite_orders_serialization_and_validation_costs`, `..._hashing_and_signing_costs`, `..._tls_handshake_costs`, `..._dispatch_costs`) assert only ratios with wide margins, so they survive noise; the drafter reports that the first version of the suite asserted that a resumed TLS 1.3 handshake costs less CPU than a full one and failed on 4 of 7 runs, and that its dispatch-ordering test failed once for an unidentified reason, so the drafter removed the resumed-versus-full assertion and the `asyncio.sleep(0)` ordering, lengthened each timing batch from 0.01 s to 0.03 s, and did not loosen any threshold.
The drafter reports ten consecutive passing runs on 3.14.6 after the timing assertions were revised (about 7 to 9 seconds each); the nested-JSON test was rewritten after those runs.
That harness still timed each operation's batches back to back, so a burst of host load could land on one side of a comparison: on this host at a load average of 100 to 300 the serialization test failed in 10 of 30 runs (`orjson.loads` read up to 2.4 times `json.loads`, against about 0.5 when idle) and the TLS test failed when ECDSA signing was the operation hit.
Interleaving five rounds of 30 ms batches cut that to 5 failures in 54 runs, because an operation could still stay slowed for longer than a round; 40 rounds of 5 ms batches, with each batch sized from the fastest of three timings so that a preempted timing cannot leave a batch of a few cold calls, passed 100 of 100 runs at a load average of 33 to 320 and 100 of 100 in an Ubuntu 24.04 container capped at 4 CPUs.
The tests that need a socket carry `@pytest.mark.socket` (only the loopback round-trip test); everything else is `unit`.

## Pitfalls

> [!warning] Quoting a memorized latency table as if it were API data
> Trigger: a design review cites "round trip within a datacenter is 500 us" or "disk seek is 10 ms".
> Symptom: capacity and timeout numbers inherit a 2012 hardware profile; the same gist now needs 2026 rows for LLM time to first token (1,000 ms for a frontier model with no cache) because the old rows say nothing about the dominant cost of modern APIs.
> Fix: use the table to rank orders of magnitude, then measure the real hop with a histogram (see [[Latency-Histograms-Percentiles-DDSketch-and-Why-Averaging-Percentiles-Is-Wrong]]) and record the machine and date.

> [!warning] A response that is one byte over the initial window
> Trigger: a list endpoint grows from 14,600 to 14,601 bytes on a cold connection.
> Symptom: p50 on new connections steps up by one full RTT with no code change; warm keep-alive connections do not show it because their window has already grown.
> Fix: paginate or trim fields so common responses fit the initial window (see [[HTTP-Compression-Gzip-Brotli-Zstandard-and-BREACH]]), and test cold-connection latency separately from warm.

> [!warning] Mismatched limits across tiers produce five different failures
> Trigger: nginx at its default `client_max_body_size 1m` in front of an app that accepts 5 MiB uploads, or a CDN with a header cap below the app's.
> Symptom: the browser sees `413` while the app logs show nothing, because nginx answered; with a header block over the proxy's buffers it sees `414` or `400` (nginx `large_client_header_buffers 4 8k`), over Envoy's 60 KiB it sees `431`, behind Uvicorn on `h11` an oversized incomplete head gets a generic `400`, not `431`, and behind Uvicorn on its default `httptools` path there is no head cap from Uvicorn at all.
> Fix: write the limit once as a number with an owner, set every tier at or above the inner tier's value in the direction of the request, and test the boundary byte at each tier as `test_h11_caps_only_incomplete_events_at_16_kib` does.

> [!warning] Sync endpoints are capped by 40 threads, not by cores
> Trigger: a FastAPI service with `def` endpoints calling a 100 ms downstream.
> Symptom: throughput flattens near 400 requests per second per process while CPU sits idle, and the 41st concurrent call queues in the limiter; see [[Case-Study-Blocking-Call-Inside-Async-Def-Freezing-the-Entire-Worker-Fleet]] for the related event-loop failure.
> Fix: use async clients for I/O, raise the limiter deliberately if the work really is blocking, or add processes; compute the ceiling as `tokens / service_time` first.

> [!warning] Defaults that differ per server on the same app
> Trigger: moving the same ASGI app from Uvicorn to Hypercorn or Granian.
> Symptom: the listen `backlog` changes from 2048 (Uvicorn) to 100 (Hypercorn) to 1024 (Granian), HTTP/2 concurrent streams from 100 (Hypercorn) to 200 (Granian), and bursts of new connections behave differently under the same load test.
> Fix: pin the settings explicitly in config, not by default, and re-run the defaults assertion when bumping a server.

> [!warning] The HTTP/2 Rapid Reset class of attack ignores the stream cap
> Trigger: relying on `SETTINGS_MAX_CONCURRENT_STREAMS` alone to bound HTTP/2 work.
> Symptom: Google reported the largest attack "surpassing 398 million requests per second", built on opening streams and immediately sending `RST_STREAM`, which cancels the request on the client side but leaves the server doing the work (Google Cloud blog, which also says CVE-2023-44487 was reserved to track fixes).
> Fix: rate-limit resets and total streams per connection at the edge and keep the cap as one control of several; the mechanism and mitigations are in [[Case-Study-HTTP-2-Rapid-Reset-DDoS-CVE-2023-44487]] and [[HTTP-2-Binary-Framing-and-Stream-State-Machine]].

> [!warning] 64-bit identifiers as JSON numbers
> Trigger: a service returns `{"id": 9007199254740993}` and a browser client parses it.
> Symptom: the client sees `9007199254740992`; lookups hit the wrong record or none.
> Fix: serialize identifiers above 2^53 - 1 as strings (RFC 7493 Section 2.2 names the safe range) and test with `exceeds_ijson_range`.

## Security and robustness

- Enforce size and depth at the edge, not in the parser's recursion limit.
  `json.loads` of a 100,000-deep array raised `RecursionError` on 3.12, 3.13, and 3.14.6 and returned a result on the main thread of 3.14.10 and 3.15.2, and from 3.14 the outcome also depends on the stack of the thread doing the parse (an 8 MiB thread raised on every 3.14 and 3.15 build here), so a service that treats `RecursionError` as its depth control behaves differently by interpreter build and by which thread parses.
  Cap body bytes and nesting depth before parsing, or use a parser with a hard documented depth (`orjson` rejects depth 1025 and accepts 1024).
- Treat every cap as a resource-consumption control.
  OWASP API4:2023 Unrestricted Resource Consumption lists the limits whose absence makes an API vulnerable: execution timeouts, maximum allocable memory, maximum file descriptors, maximum processes, maximum upload file size, operations per request, records per page, and third-party spending limits.
  Map each of your caps to one of these and verify the one that fails first under attack; see [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]].
- Password hashing is a bounded-resource attack surface.
  At 35.1 ms (this run) and 64 MiB per Argon2id hash, an unauthenticated login endpoint is a memory and CPU amplifier; rate-limit per account and per source, cap concurrent hashes with a semaphore, and run hashing off the event loop (`argon2-cffi` calls are blocking).
- Compressed size is not decoded size.
  The HPACK experiment expands 3,522 wire bytes to a 68,561-byte header list (about 19x), and gzip bombs expand more; enforce limits on the decoded stream (`SETTINGS_MAX_HEADER_LIST_SIZE`, `Content-Length` and decompressed-byte caps), and keep `431` for header fields (RFC 6585 Section 5, RFC 9113 Section 10.5.1).
- Inconsistent limits between a proxy and an origin are a desync enabler, not just an annoyance, because two parsers that disagree on where a head ends can disagree on where a request ends; the mechanism is in [[HTTP-Request-Smuggling-CL-TE-and-Desync-Mechanics]].
- Large uploads: a `100-continue` handshake lets the origin refuse before the body is sent (see [[100-Continue-Expect-Header-and-Large-Upload-Admission]]), which turns a 6 MB rejection into a header exchange.
- Backlog and concurrency caps bound memory under floods: Uvicorn answers `503` ("Exceeded concurrency limit.") once `limit_concurrency` is set and reached by open connections or tasks (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, `H11Protocol.handle_events`; uvicorn/protocols/http/httptools_impl.py, `HttpToolsProtocol.on_headers_complete`), but the default is no limit, so set it per deployment and shed load deliberately (see [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]]).

## The principal's view

The decision is to own a small, versioned budget of numbers per API tier and make CI re-derive them, because the failures this note describes are all disagreements between tiers that nobody wrote down.
Concretely: one table per service listing the round-trip budget for the p99 client geography, the response-size budget against the initial window, the header, URI, body, and form caps at each hop with a named owner, the worker model with its execution slots and service time, and the pool sizes with the Little's-law arithmetic that justifies them.
The organizational trade-off is cost against surprise: a strict budget costs a review gate and occasionally blocks a feature (a field that pushes a hot response past 14,600 bytes), while an absent budget costs incidents at the boundary where one tier's silent default meets another's.
The lab's `DOCUMENTED_LIMITS` pattern, which fails the build when a dependency bump changes a default, is the cheap mechanism; it should be adopted for the limits that matter in your stack, not copied wholesale.
Choose a different shape when the numbers say the constraint is structural: if the dominant cost is round trips across oceans, move compute or caches to the edge or use HTTP/3 with 0-RTT for idempotent reads rather than tuning serializers; if the dominant cost is per-request CPU in Python, a Rust-backed serializer (the 6.2x `orjson` row) buys more than a faster framework until dispatch itself (5 to 22 us here) is a visible share; if the ceiling is the 40-thread limiter or the GIL with CPU-bound handlers, change the concurrency model (processes, a process pool, or the free-threaded build per [[Offloading-CPU-Bound-Work-ProcessPoolExecutor-vs-Free-Threaded-Python-3-15t]]) instead of adding workers blindly.
Never size from a single microbenchmark; use these numbers to predict, then confirm with an open-model load test (see [[Load-Testing-APIs-with-Locust-and-Open-vs-Closed-Workload-Models]]).

## Interview questions

> [!question] L5: How many round trips does a new HTTPS/1.1 request over TLS 1.2 pay before the first response byte, and what does TLS 1.3 change?
>
> > [!success]- Answer
> > TCP needs one round trip for the handshake, a full TLS 1.2 handshake needs two (RFC 5246 Section 7.3), and the request needs one more, so four before the first byte.
> > TLS 1.3 folds the key exchange into one round trip (RFC 8446 Section 2), so three, and 0-RTT early data on a resumed session removes the handshake wait entirely for two.
> > QUIC merges transport and TLS setup, so two, and one with 0-RTT.
> >
> > Follow-up: Why must 0-RTT requests be limited to safe, idempotent operations?

> [!question] L5: Why did a client upload of 2 MB to your API return `413` with nothing in the application logs?
>
> > [!success]- Answer
> > A proxy answered before the app saw the request; nginx's `client_max_body_size` defaults to 1m and returns `413` when the declared or streamed body exceeds it.
> > Check every tier in front of the app (nginx, Envoy, CDN, API gateway, Lambda's 6 MB synchronous payload), because each has its own cap and its own status code.
> > Fix it by setting the limit explicitly and equally on each tier that should accept the request.
> >
> > Follow-up: How would you let the origin reject the body before the client sends it?

> [!question] L5: Predict the output: `slow_start_rounds(14600, 14600)` and `slow_start_rounds(14601, 14600)`.
>
> > [!success]- Answer
> > The first is 1 and the second is 2.
> > Round one carries exactly the initial window, 14,600 bytes; one more byte needs a second round whose window has doubled to 29,200.
> > That one byte costs a full RTT on a cold connection, which is why response size boundaries matter.
> >
> > Follow-up: What changes for QUIC with a 12,000-byte initial window?

> [!question] L6: Why does a pod running sync FastAPI endpoints that each call a 100 ms backend plateau near 400 requests per second at 10 percent CPU, and what are your options?
>
> > [!success]- Answer
> > Sync endpoints run in AnyIO's default thread limiter, which has 40 tokens, so concurrency is capped at 40 and throughput at `40 / 0.1 = 400` requests per second (anyio 4.16.0 `CapacityLimiter(40)`).
> > The CPU is idle because the threads are blocked on I/O.
> > Use an async client so the event loop multiplexes the waits, raise the limiter if the calls truly must block, or add pods; apply Little's law to confirm the new in-flight count.
> >
> > Follow-up: What breaks if you raise the limiter to 1,000 threads?

> [!question] L6: Debug this API, where a request that works against Uvicorn (`--http h11`) locally returns `400 Invalid HTTP request received.` behind a proxy in production only for users with large cookies, so what do you check?
>
> > [!success]- Answer
> > Total request-head size, because `h11` raises `RemoteProtocolError` with hint `431` when more than 16,384 bytes sit in the buffer without a complete event, and Uvicorn turns every such error into a generic `400`.
> > Locally the whole head arrived in one chunk, which `h11` accepts at any size, while a proxy that sends the head in smaller writes crosses the incomplete-event cap.
> > Confirm by reproducing with split writes, then raise `h11_max_incomplete_event_size` or shrink the cookies, and make the proxy cap match; also check which protocol production runs, because under the default `--http auto` with `httptools` installed this `h11` cap does not apply at all.
> >
> > Follow-up: Why is the failure dependent on TCP chunking rather than on header size alone?

> [!question] L6: How can an HTTP/2 request that is 3.5 KB on the wire be rejected by the decoder, and what limit applies?
>
> > [!success]- Answer
> > HPACK lets a field inserted into the dynamic table be referenced with one byte, so a repeated 4,000-byte field decodes to 4,033 bytes per copy (name, value, plus 32 octets of overhead).
> > Seventeen copies are 68,561 bytes, above the 65,536 default of the `hpack` decoder's `max_header_list_size`, so it raises `OversizedHeaderListError`.
> > The governing number is the uncompressed header list size (`SETTINGS_MAX_HEADER_LIST_SIZE`, RFC 9113 Section 6.5.2), not the compressed block.
> >
> > Follow-up: Why is `SETTINGS_MAX_HEADER_LIST_SIZE` only advisory, and what does a server do when a peer ignores it?

> [!question] L7+: Size a worker fleet for 1000 requests per second where the handler takes 20 ms, and justify the headroom.
>
> > [!success]- Answer
> > The offered load is `1000 x 0.02 = 20` erlangs, so at least 20 slots are needed just to avoid infinite queue growth.
> > An M/M/1 response time is `S / (1 - rho)`, so at 70 percent utilization the mean is 3.3x service time and at 90 percent it is 10x, and the tail is worse; the lab's `workers_for(1000, 0.020, 0.7)` returns 29 slots.
> > Pooling slots behind one queue (Erlang C) cuts the mean wait sharply versus separate queues, so prefer fewer, larger worker pools over many single-slot ones where the runtime allows, then validate with an open-model load test.
> >
> > Follow-up: Which assumption of M/M/c is most violated by real API traffic, and which way does it bias the answer?

> [!question] L7+: Where does the time go when p99 across an ocean is 400 ms and the server takes 20 ms, and what are the options?
>
> > [!success]- Answer
> > At a 100 ms RTT, TCP + TLS 1.2 + request is four round trips, 400 ms, before the response, so nearly all the latency is protocol, not server work.
> > Options in order of leverage: terminate TLS and cache at an edge near the user, move to TLS 1.3 (three round trips) or HTTP/3 (two, one with 0-RTT for idempotent requests), reuse connections so the handshake is amortized, and shrink responses under the initial window.
> > Optimizing the 20 ms server path cannot recover more than 5 percent.
> >
> > Follow-up: Which requests may take the 0-RTT path, and who enforces that?

> [!question] L7+: Argue for or against raising `argon2` memory cost from 64 MiB to 256 MiB on a login endpoint.
>
> > [!success]- Answer
> > RFC 9106 prefers more memory when the budget allows (the first recommended option is 2 GiB at `t=1`), and higher memory raises attacker cost on GPUs and ASICs.
> > The cost is on you: at 64 MiB and about 35 ms per hash in this note's run, 100 concurrent logins reserve 6.4 GiB and one caller completes only about 28 hashes per second, so 256 MiB quadruples the reservation and hurts availability under credential stuffing.
> > Decide from the threat (offline cracking after a breach versus online flooding), cap concurrent hashes with a semaphore, rate-limit, and measure on production hardware.
> >
> > Follow-up: How would you migrate existing hashes to the new parameters without a flag day?

## Related

Prerequisites: [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]]

Next: [[API-Engineering-Glossary]]

See also: [[HTTP-Methods-Status-Codes-and-Headers-Complete-Reference-RFC-9110-to-RFC-10008]], [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]], [[SQLAlchemy-2-x-Async-Query-Loading-Locking-and-Pool-Reference]], [[Pydantic-v2-ConfigDict-Validators-Serializers-and-Types-Cheat-Sheet]], [[API-Engineering-Study-Plans-and-Reading-Paths-by-Role-and-Level]], [[Google-AIP-Microsoft-Zalando-and-Stripe-Guidelines-Cross-Reference-Matrix]], [[OpenAPI-3-0-vs-3-1-vs-3-2-and-JSON-Schema-2020-12-Syntax-Reference]], [[HPACK-Header-Compression-and-Dynamic-Table-Security]], [[HTTP-2-Flow-Control-and-Window-Update-Mechanics]], [[QUIC-Transport-Streams-and-Connection-Migration-RFC-9000]], [[TCP-Connection-Lifecycle-Keep-Alive-and-TIME-WAIT]], [[Uvicorn-Internals-Server-Lifecycle-Protocols-and-Flow-Control]], [[Sizing-Connection-Pools-Across-Workers-Pods-and-PgBouncer-Transaction-Mode]], [[Connection-Pooling-Internals-QueuePool-AsyncAdaptedQueuePool-and-Pre-Ping]], [[Pydantic-v2-Performance-Engineering-vs-MsgSpec-and-ORJSON]], [[Single-Pass-JSON-Validation-Model-Validate-JSON-vs-JSON-Loads]], [[Adaptive-Concurrency-Limits-Littles-Law-Vegas-and-Gradient2]], [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]], [[gRPC-Keepalive-Flow-Control-and-Max-Message-Size-Tuning]], [[Protobuf-Wire-Format-TLV-Tags-Varints-and-ZigZag-Encoding]]

- Lab: `labs/tests/f27_reference/test_numbers_every_api_engineer_should_know_latencies_limits_and_throughput.py`

## Further reading

- RFC 9112 Section 3 and RFC 9110 Section 4.1: the 8000-octet minimum that all size limits are measured against.
- RFC 9113 Section 6.5.2 and Section 10.5.1: HTTP/2 default settings, header list accounting, and the limits-on-field-block-size security consideration.
- RFC 7541 Section 4.1 and Section 7.3: HPACK entry size and the memory-consumption considerations behind the amplification test.
- RFC 6585 Section 5: the `431` status code and when to use it.
- RFC 8446 Section 1.2, Section 2, Section 4.6.1, and Section 5.1: TLS 1.3 round trips, 0-RTT, ticket lifetime, and record size.
- RFC 5246 Section 7.3: the TLS 1.2 full and abbreviated handshake message flows.
- RFC 9000 Section 8 and Section 14, RFC 9001 Section 2.1, RFC 9002 Section 7.2: QUIC amplification limit, datagram size, one-round-trip handshake, and initial window.
- RFC 6928 and RFC 5681 Section 3.1: the TCP initial window of 10 and slow start.
- IANA TLS Supported Groups registry: identifies group `0x11ec` (4588) as `X25519MLKEM768`, the hybrid key share that makes the TLS 1.3 ClientHello 1,469 bytes.
- RFC 7413 Section 1: TCP Fast Open and the round trip it removes.
- RFC 7493 Section 2.2 and RFC 8259 Section 6: the integer range and number interoperability limits of JSON.
- RFC 9106 Section 4 and Section 7.4: Argon2 parameter recommendations.
- Python documentation, `timeit` and Built-in Types (integer string conversion length limitation): measurement methodology and the 4300-digit limit.
- OWASP API Security Top 10 2023, API4:2023 Unrestricted Resource Consumption: the list of resource limits an API should enforce.
- Google Cloud, "How it works: The novel HTTP/2 Rapid Reset DDoS attack": the primary account of the attack that bypassed stream concurrency caps.
- nginx `ngx_http_core_module`, Apache `mod_core`, Envoy `http_connection_manager`, PostgreSQL `runtime-config-connection`, AWS Lambda and API Gateway quota pages: the vendor defaults quoted above, each dated as of 2026-11.
