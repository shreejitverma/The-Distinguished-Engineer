---
type: case-study
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc7540.html"
  - "https://portswigger.net/research/http2"
  - "https://bishopfox.com/blog/h2c-smuggling-request"
  - "https://cveawg.mitre.org/api/cve/CVE-2021-33193"
  - "https://cveawg.mitre.org/api/cve/CVE-2021-21295"
  - "https://cveawg.mitre.org/api/cve/CVE-2021-21409"
  - "https://nginx.org/en/docs/http/websocket.html"
  - "https://raw.githubusercontent.com/golang/net/v0.63.0/http2/h2c/h2c.go"
  - "https://pkg.go.dev/golang.org/x/net/http2/h2c"
  - "https://www.rfc-editor.org/rfc/rfc9113.txt"
  - "https://github.com/BishopFox/h2csmuggler"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
---

# Case Study: HTTP/2-to-HTTP/1.1 Downgrade Request Smuggling (H2.CL and H2.TE) and Unauthorized H2C Upgrade Tunneling Across Reverse Proxies

> [!summary] Claim
> HTTP/2 frames its messages itself, so a front end that downgrades to HTTP/1.1 without enforcing RFC 9113 Section 8.1.1, 8.2.1, 8.2.2, and 10.3 hands the origin a byte stream whose message boundaries the front end did not compute, and a front end that forwards `Upgrade: h2c` lets a client replace the HTTP/1.1 the proxy polices with a tunnel it cannot see into.

Part of [API Failure Case Studies](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: the front end reads an HTTP/2 request using stream and DATA framing, then writes HTTP/1.1 text, and the origin re-derives the body length from `Content-Length` or `Transfer-Encoding` text the client chose (H2.CL, H2.TE), or from a delimiter the client smuggled inside a field value, field name, or pseudo-header (request splitting).
- Contract rule: an intermediary MUST NOT forward a malformed message, MUST treat `content-length` that differs from the DATA sum, any connection-specific field, and any CR, LF, or NUL in a field as malformed, MUST validate fields per Section 8.2 before translating to another HTTP version, and is warned that concatenating pseudo-headers into a request line "is not secure unless the input values are fully validated" (RFC 9113 Section 8.1.1, 8.2.1, 8.2.2, 10.3).
- Trap: the origin is correct (an unmodified h11 server in the lab), so no back-end patch helps, and the access control sits on the HTTP/2 view of the request while the damage happens in the HTTP/1.1 view.
- Portability: the validation is a property of the front end, not of HTTP/2; the Python `h2` 4.4.1 state machine rejects every attack in this note, which means exploitation needs a non-validating parser, and `Upgrade: h2c` is deprecated in RFC 9113 but still lives in servers that implement RFC 7540 Section 3.2.
- When not to use: do not downgrade at all if the origin can speak HTTP/2 (or gRPC) end to end, and do not forward `Upgrade` or `HTTP2-Settings` from clients to any origin unless the value is the allowlisted `websocket`.

## Mental model

```mermaid
sequenceDiagram
    participant A as Attacker (HTTP/2)
    participant F as Front end<br/>ACL on :path
    participant B as Origin (HTTP/1.1)
    participant V as Victim (HTTP/2)
    A->>F: HEADERS content-length 4, DATA 43 bytes, END_STREAM
    Note over F: one stream, one request<br/>ACL sees /public
    F->>B: POST /public, Content-Length 4, then 39 more bytes
    Note over B: request 1 ends after 4 bytes<br/>39 bytes parse as request 2
    B-->>F: response for /public
    B-->>F: response for /admin
    F-->>A: first response
    V->>F: GET /account
    F->>B: GET /account
    F-->>V: second response, which is the /admin response
```

The attacker sends one HTTP/2 stream and the front end counts one request, checks `/public` against its access list, and forwards HTTP/1.1 text whose `Content-Length` is the attacker's number.
The origin obeys that number, finishes request 1 four bytes in, and parses the remaining bytes as a second request that no ACL ever saw.
The origin answers twice, but the front end read one response for one forwarded request, so the second response waits in the pooled connection and is delivered to whichever client the front end serves next.
The h2c variant skips the byte arithmetic: the client asks the HTTP/1.1 edge for `Upgrade: h2c`, the origin answers `101`, and the proxy then relays opaque bytes, so HTTP/2 streams for `/admin` cross the tunnel without a single ACL evaluation.

## How it works

### Message length in two protocols

HTTP/2 carries a message as one HEADERS frame (plus CONTINUATION), zero or more DATA frames, and an optional trailing HEADERS frame, and the last frame bears `END_STREAM` (RFC 9113 Section 8.1).
Every frame starts with a fixed 9-octet header: a 24-bit length, an 8-bit type, 8 bits of flags, and a 31-bit stream identifier (RFC 9113 Section 4.1).
The default and minimum maximum frame payload is 16,384 octets (RFC 9113 Section 6.5.2, `SETTINGS_MAX_FRAME_SIZE`), so a body is a sequence of length-prefixed chunks and the end of the message is a flag, not a count in a header.
The `content-length` field is therefore redundant in HTTP/2, and the RFC makes a mismatch an error: a request is malformed if `content-length` does not equal the sum of the DATA payload lengths (RFC 9113 Section 8.1.1).

HTTP/1.1 has no such out-of-band boundary.
The body length comes from `Transfer-Encoding: chunked` when present, which overrides `Content-Length`, else from a valid `Content-Length`, else it is zero for a request (RFC 9112 Section 6.3).
A message with both fields "might indicate an attempt to perform request smuggling" and an intermediary that forwards it MUST first remove `Content-Length` (RFC 9112 Section 6.3), and a sender MUST NOT send `Content-Length` with `Transfer-Encoding` (RFC 9112 Section 6.2).
An origin that finishes a message early treats the leftover bytes as the start of the next message on a persistent connection; RFC 9112 Section 9.3 states the same hazard from the server side, requiring a server to read the whole body or close, "otherwise, the remaining data on a persistent connection would be misinterpreted as the next request", which is what makes any framing disagreement a desync.

The downgrade is the step where the two worlds meet.
Kettle's 2021 paper states it directly: front ends speaking HTTP/2 "almost always use HTTP/2's built-in message length", while the back end receiving the downgraded request "must use the CL or TE header", giving H2.CL and H2.TE (PortSwigger Research, "HTTP/2: The Sequel is Always Worse", published 2021-08-05).

### H2.CL

The front end accepts a stream with `content-length: 4` and a 43-byte DATA payload without comparing them, then copies the field into the HTTP/1.1 request.
The lab reproduces the shape of Kettle's Netflix case, where a front end performed downgrading "without verifying the content-length" and the origin stopped reading after the declared bytes (PortSwigger Research, same paper).
Netflix traced it through Zuul to Netty, tracked as CVE-2021-21295: in `netty-codec-http2` before 4.1.60.Final, a `Content-Length` in the original HTTP/2 request was not validated by `Http2MultiplexHandler` as it was propagated up to the HTTP/1.1 conversion, and CVE-2021-21409 covered the case the first fix missed, a request that uses only a single `Http2HeaderFrame` with `endStream` set to true, fixed in 4.1.61.Final (CVE-2021-21295 and CVE-2021-21409 CNA records at cveawg.mitre.org, as of 2026-11).
The reported bounty was $20,000 (Kettle, same paper).

Downgraded bytes captured from the lab (command in Worked example):

```text
POST /public HTTP/1.1\r\nHost: api.example\r\ncontent-length: 4\r\n\r\nabcdGET /admin HTTP/1.1\r\nHost: internal\r\n\r\n
```

The origin parses `abcd` as the body of the first request and `GET /admin ...` as a second one.
A variant leaves the smuggled request unfinished, for example ending in `X-Pad: `.
The origin then buffers that prefix and the next request on the pooled connection completes it, so the victim's own `Host` and headers are glued onto the attacker's request line; the lab test `test_h2_cl_partial_prefix_hijacks_the_next_request` shows the origin answering the victim with the attacker's target.
If the declared `content-length` is larger than the payload, the origin waits for bytes that never arrive; that stall is the timing probe, and the lab reports it as a `504` from the gateway.

### H2.TE

`Transfer-Encoding` is a connection-specific field and RFC 9113 Section 8.2.2 requires any message containing one to be treated as malformed.
A front end that forwards it keeps the client's `transfer-encoding: chunked` and adds its own `Content-Length` because it knows the DATA length, so the origin sees both fields and, correctly, lets `chunked` win (RFC 9112 Section 6.3).
The body begins `0\r\n\r\n`, which the origin reads as the terminating chunk, and everything after it is the next request.
Kettle reports the AWS Application Load Balancer accepted `Transfer-Encoding` in HTTP/2, that the issue was reported to Amazon and patched, and that Imperva Cloud WAF was also affected (same paper).
The paper does not state a CVE for the ALB case, and neither does this note.

### Injection: when the delimiter comes from the field

HTTP/1.1 cannot carry CR, LF, or a colon inside a field name, but HPACK can, and the lab proves it with a round trip (`test_hpack_carries_crlf_that_http1_forbids`).
RFC 9113 Section 8.2.1 therefore requires every endpoint to reject a field name containing 0x00-0x20, 0x41-0x5a, 0x7f-0xff, or a colon (other than the leading colon of a pseudo-header), and a value containing NUL, LF, or CR, or starting or ending with SP or HTAB, and says "Failure to validate fields can be exploited for request smuggling attacks".
Kettle's cases map to these checks:

| Variant | Where the delimiter hides | RFC 9113 rule it violates | Reported example |
| --- | --- | --- | --- |
| H2.TE via header value | `\r\n` in a value starts a new HTTP/1.1 field | Section 8.2.1 | Netlify CDN |
| H2.TE via header name | `:` and `\r\n` inside a name | Section 8.2.1 | Atlassian hotfix bypass |
| Request line injection | spaces or CRLF in `:method` or `:path` | Section 10.3 | Apache `mod_proxy`, CVE-2021-33193 |
| Bare LF | `\n` without `\r` | Section 8.2.1 | filter that blocked only `\r\n` |

Sources for the examples: Kettle's paper for Netlify, Atlassian, and the "classic mistake of blocking '\r\n' but not '\n'"; the CVE-2021-33193 record for Apache HTTP Server 2.4.17 to 2.4.48, "A crafted method sent through HTTP/2 will bypass validation and be forwarded by mod_proxy, which can lead to request splitting or cache poisoning".
RFC 9113 Section 10.3 notes that "Section 8.2 does not include specific rules for validation of pseudo-header fields", and separately warns that concatenating `:scheme`, `:authority`, `:path`, and `:method` is "not secure unless the input values are fully validated".
The lab's `DowngradePolicy.validate_pseudo_headers` implements that and `test_method_injection_splits_the_request_line` shows a `:method` that splits one HTTP/2 request into `GET /admin` and `GET /public`.

Host handling is the sixth control.
An intermediary that needs to generate a `Host` field MUST use the `:authority` value, unless it also changes the request target, and "This replaces any existing Host field to avoid potential vulnerabilities in HTTP routing" (RFC 9113 Section 8.3.1).
In the lab, a client `host` field forwarded next to the synthesised one makes h11 reject the request (`Found multiple Host: headers`), while a more tolerant origin could pick the attacker's value.

### What the strict libraries do

The Python `h2` 4.4.1 inbound path rejects each attack above before the application sees a request:

- Field characters: `_reject_illegal_characters` raises `ProtocolError` for uppercase or non-visible name octets, a colon after the first octet, NUL, LF, CR, and edge whitespace in values (h2 4.4.1 h2/utilities.py, _reject_illegal_characters).
- Connection-specific fields: `_reject_connection_header` raises for `connection`, `proxy-connection`, `keep-alive`, `transfer-encoding`, and `upgrade` (`CONNECTION_HEADERS` in the same file), and `_reject_te` allows `te` only with `trailers` (h2 4.4.1 h2/utilities.py, _reject_connection_header and _reject_te).
- Length: `H2Stream._track_content_length` in `h2/stream.py` raises `InvalidBodyLengthError` when the DATA total exceeds or, at `END_STREAM`, differs from `content-length` (h2 4.4.1 h2/stream.py, H2Stream._track_content_length).

The back end in the lab is h11 0.16.0, which implements the RFC precedence rules: `_body_framing` checks `transfer-encoding` first, then `content-length` (h11 0.16.0 h11/_connection.py, _body_framing); `normalize_and_validate` rejects conflicting `Content-Length` values, and rejects a repeated `Transfer-Encoding` or any value other than `chunked` with a `501` hint (h11 0.16.0 h11/_headers.py, normalize_and_validate); and `ChunkedReader` reads a zero-size chunk as the start of the trailer section (h11 0.16.0 h11/_readers.py, ChunkedReader).
So a "wrong" back end is not required for any of these desyncs, which is why the fix lives in the front end.

### h2c upgrade tunnelling

RFC 7540 Section 3.2 let an HTTP/1.1 client start cleartext HTTP/2 by sending `Connection: Upgrade, HTTP2-Settings`, `Upgrade: h2c`, and exactly one `HTTP2-Settings` field whose value is the base64url (padding removed) payload of a SETTINGS frame (RFC 7540 Section 3.2.1).
A server that accepts replies `101 Switching Protocols`, the original request becomes stream 1, and HTTP/2 frames follow on the same connection.
`Upgrade` and `HTTP2-Settings` are hop-by-hop: a sender MUST list `Upgrade` in `Connection`, and an intermediary MUST remove every field named in `Connection` and SHOULD remove `Upgrade` (RFC 9110 Section 7.6.1 and Section 7.8).
RFC 9113 deprecated this mechanism: the `h2c` string "was previously used as a token for use in the HTTP Upgrade mechanism's Upgrade header field" and "This usage was never widely deployed and is deprecated by this document" (RFC 9113 Section 3.1), the change log says "The HTTP/1.1 Upgrade mechanism is deprecated and no longer specified in this document" (RFC 9113 Appendix B), and Section 11.2 records the token as obsolete in the HTTP Upgrade Token Registry.
Servers that implemented RFC 7540 Section 3.2 can still accept it, and clients on TLS cannot legitimately use it, since in TLS ALPN the `h2c` protocol identifier "MUST NOT be sent by a client or selected by a server" (RFC 9113 Section 3.2).

The attack is a proxy that forwards `Upgrade` and `Connection` unmodified, as it would for WebSocket.
nginx documents the reason it normally does not: since `Upgrade` "is a hop-by-hop header, it is not passed from a client to proxied server", so the documented recipe sets `proxy_set_header Upgrade $http_upgrade` and `proxy_set_header Connection "upgrade"` explicitly, and after a `101` nginx sets up a tunnel between client and proxied server (nginx documentation, "WebSocket proxying", as of 2026-11).
Once the proxy sees the `101` it relays bytes without parsing them, so path ACLs, header rewriting, authentication, and logging apply only to the single upgrade request, and Bishop Fox's `h2cSmuggler` showed that an edge doing TLS termination could be made to carry a cleartext h2c upgrade to a back end that supported it, then multiplex requests to a path the proxy blocked; the proof of concept was an nginx edge terminating TLS on port 443 in front of an h2c-capable back end, driven by a custom client because cURL will not send an h2c upgrade over TLS (Jake Miller, Bishop Fox, "h2c Smuggling: Request Smuggling Via HTTP/2 Cleartext (h2c)", 2020; the page's date metadata now reads 2026-11-19, and the `BishopFox/h2csmuggler` repository was created 2020-08-21).
The same article lists defaults as of 2020: HAProxy, Traefik, and Nuster forwarded `Upgrade` and `Connection` during proxy-pass by default, while AWS ALB and CLB, NGINX, Apache, Squid, Varnish, Kong, Envoy, and Apache Traffic Server did not by default but could be configured insecurely; the recommended mitigations were to allow only the value `websocket` or to not forward `Upgrade` at all.
Those defaults are a 2020 observation; this note makes no claim about the same products' defaults as of 2026-11.

On the back-end side, support is the precondition.
The Go `golang.org/x/net/http2/h2c` package implements both RFC 7540 Section 3.2 upgrade and Section 3.4 prior knowledge by hijacking the HTTP/1 connection, and in `golang.org/x/net` v0.63.0 (published 2026-11-17, the latest module version as of 2026-11) the package says "Package h2c is deprecated" and `NewHandler` says "Set the [http.Server] Protocols field to use unencrypted HTTP/2 instead", with a doc example calling `SetUnencryptedHTTP2(true)` (golang.org/x/net v0.63.0 http2/h2c/h2c.go, h2cHandler and NewHandler); the lab's `H2CBackend` models a back end with the feature on or off.
Bishop Fox also reports false positives where a server answers `101` but cannot speak HTTP/2, so a `101` alone does not prove a usable tunnel.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| HTTP/2 frame header | 9 octets (24-bit length, 8-bit type, 8-bit flags, 31-bit stream id) | RFC 9113 Section 4.1 |
| Initial `SETTINGS_MAX_FRAME_SIZE` | 16,384 octets (2^14) | RFC 9113 Section 6.5.2 |
| Client connection preface | the 24 octets `PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n`, then SETTINGS | RFC 9113 Section 3.4; lab `H2_PREFACE` |
| Smuggling surface in the lab sample | HTTP/2 wire 116 bytes, 43-byte DATA payload, 106-byte downgraded request, `content-length: 4` | measured 2026-11-28: `uv run --frozen python -I` snippet in Worked example, CPython 3.14.6, macOS 27.3 (Darwin 27.3.0 arm64) |
| h11 `Content-Length` digits | at most 20 | h11 0.16.0 `h11/_headers.py`, `CONTENT_LENGTH_MAX_DIGITS` |
| Declared body vs DATA | must be equal or the stream is malformed | RFC 9113 Section 8.1.1 |
| Tests in the lab | 27 passed in 0.22 s | measured 2026-11-28, command in Worked example, CPython 3.14.6, macOS 27.3 (Darwin 27.3.0 arm64) |
| Desync detection signal | origin waits for missing bytes, front end times out | lab test `test_h2_cl_longer_than_body_stalls_origin_which_is_the_timing_probe`; Kettle calls the timeout technique the usual detection method |
| Reported bounties, 2021 | Netflix $20,000; Verizon $7,000 and $10,000; Netlify $4,000; Atlassian $15,000 | Kettle, same paper |

## Portability

Only the workspace interpreter was run for this draft, because lab matrix runs were paused by the user on 2026-11-11; every row without a run is cited to a source or stated as not run.

| Axis | Result | Evidence |
| --- | --- | --- |
| CPython 3.14.6 (workspace interpreter), Darwin 27.3.0 arm64 | 27 tests pass | run for this note |
| CPython 3.12, 3.13, 3.15, 3.15t | not run | skipped per the pause instruction; the code uses only `bytes`, `dataclasses`, and `enum`, so no version-specific behavior is expected, but that is not proven |
| `h2` 4.4.1, `hpack` 4.2.0, `hyperframe` 6.1.0, `h11` 0.16.0 | behavior as described here | `labs/pyproject.toml` pins and the installed sources read for this note |
| Other `h2` or `h11` releases | not checked | the 4.4.1 comments in `h2/utilities.py` cite both RFC 7540 and RFC 9113, so the checks track spec revisions; recheck before relying on a different pin |
| Uvicorn, Hypercorn, Granian | not exercised | these terminate HTTP/1.1 or HTTP/2 themselves; whether a given front end validates is a property of that product, not of the ASGI server behind it |
| HTTP/1.1 | RFC 9112 Section 6.3 precedence | lab back end is h11 |
| HTTP/2 | validation required by RFC 9113 Section 8 | lab strict parser is `h2` |
| HTTP/3 over QUIC | not tested in the lab; same downgrade rules by specification | RFC 9114 Section 4.1.2 makes a `Content-Length` that differs from the DATA sum malformed and forbids forwarding it (stream error `H3_MESSAGE_ERROR`), Section 4.2 makes connection-specific fields malformed with the same `TE: trailers` exception, Section 10.3 makes CR, LF, and NUL in values malformed, and Section 4.5 removes HTTP Upgrade and `101`, so h2c-style tunnelling has no HTTP/3 equivalent |

## Worked example

Files: [implementation](../labs/src/api_labs/f24_api_failure_case_studies/downgrade_desync.py) and [test](../labs/tests/f24_api_failure_case_studies/test_case_study_http_request_smuggling_and_h2c_h2_downgrade_desync.py).

The lab is in-process and byte-level.
`build_h2_request` writes real frames with hyperframe and hpack, `parse_h2_lenient` decodes them without any check (the vulnerable front end), `parse_h2_strict` runs the `h2` state machine, `downgrade` writes HTTP/1.1 under a `DowngradePolicy`, `BackendConnection` is an h11 origin whose requests and responses are recorded, `Gateway` applies a path ACL on the HTTP/2 view and reads one response per forwarded request, and `EdgeProxy` with `H2CBackend` models the h2c tunnel.

Simplified excerpt of the policy and the downgrader (the full file is linked above):

```python
@dataclass(frozen=True)
class DowngradePolicy:
    field_check: FieldCheck = FieldCheck.NONE
    reject_connection_specific: bool = False
    verify_content_length: bool = False
    validate_pseudo_headers: bool = False
    rewrite_framing: bool = False
    replace_host: bool = False

NAIVE = DowngradePolicy()
HARDENED = DowngradePolicy(FieldCheck.RFC9113, True, True, True, True, True)

def downgrade(message, policy=NAIVE):
    _check_fields(message, policy.field_check)
    if policy.reject_connection_specific: ...   # RFC 9113 Section 8.2.2
    if policy.verify_content_length: ...        # RFC 9113 Section 8.1.1
    if policy.validate_pseudo_headers: ...      # RFC 9113 Section 10.3
    lines = [method + b" " + path + b" HTTP/1.1", b"Host: " + authority]
    ...                                         # copy fields, optionally dropping framing
    if policy.rewrite_framing or not has_length:
        lines.append(b"Content-Length: " + str(len(message.body)).encode("ascii"))
    return b"\r\n".join(lines) + b"\r\n\r\n" + message.body
```

Simplified excerpt of the H2.CL test, showing that the gateway ACL blocks `/admin` directly and not when smuggled:

```python
message = _msg(fields=((b"content-length", b"4"),), body=b"abcd" + SMUGGLED)
gateway = Gateway(NAIVE)
assert gateway.handle(build_h2_request(_msg(path=b"/admin"))).status == 403  # control
reply = gateway.handle(build_h2_request(message))
seen = gateway.backend.requests
assert [r.target for r in seen] == [b"/public", b"/admin"]
assert gateway.backend.responses[0] == (200, b"ADMIN-PANEL")  # never ACL-checked
```

Because the policy switches are independent, the tests show each control blocks exactly its own attack: `verify_content_length` alone stops H2.CL, `reject_connection_specific` alone stops H2.TE, `rewrite_framing` alone neutralizes H2.TE without rejecting it, `FieldCheck.RFC9113` stops the injections, and a `FieldCheck.CRLF_PAIR_ONLY` filter is defeated by a bare `\n`.

Commands run for this note, from the `labs/` directory of the workspace (CPython 3.14.6, pytest 9.2.0, Darwin 27.3.0 arm64):

```sh
uv run --frozen pytest tests/f24_api_failure_case_studies/test_case_study_http_request_smuggling_and_h2c_h2_downgrade_desync.py -v -p no:cacheprovider
```

Captured output (test names shortened, session header trimmed):

```text
collected 27 items

test_frame_layout_matches_rfc9113_section_4_1 PASSED [  3%]
test_hpack_carries_crlf_that_http1_forbids PASSED [  7%]
test_h2_cl_naive_downgrade_hides_a_second_request PASSED [ 11%]
test_h2_cl_poisons_response_queue_for_next_client PASSED [ 14%]
test_h2_cl_partial_prefix_hijacks_the_next_request PASSED [ 18%]
test_h2_cl_longer_than_body_stalls_origin_which_is_the_timing_probe PASSED [ 22%]
test_h2_cl_blocked_by_verify_content_length_alone PASSED [ 25%]
test_h2_cl_blocked_by_real_h2_library_with_invalid_body_length PASSED [ 29%]
test_h2_te_forwarded_chunked_overrides_synthesised_content_length PASSED [ 33%]
test_h2_te_blocked_by_rejecting_connection_specific_fields_alone PASSED [ 37%]
test_h2_te_neutralised_by_rewriting_framing_even_without_rejection PASSED [ 40%]
test_te_other_than_trailers_is_malformed_but_trailers_is_allowed PASSED [ 44%]
test_header_value_crlf_injects_transfer_encoding_into_the_downgraded_request PASSED [ 48%]
test_bare_lf_defeats_a_crlf_pair_only_filter PASSED [ 51%]
test_header_name_with_colon_and_crlf_injects_a_field PASSED [ 55%]
test_colon_in_field_name_alone_is_rejected_by_rfc9113_check PASSED [ 59%]
test_method_injection_splits_the_request_line PASSED [ 62%]
test_path_with_space_is_rejected_when_pseudo_headers_are_validated PASSED [ 66%]
test_client_host_field_is_replaced_by_authority_when_hardened PASSED [ 70%]
test_hardened_gateway_forwards_one_request_and_one_response_per_stream PASSED [ 74%]
test_lenient_and_strict_parsers_agree_on_a_valid_request PASSED [ 77%]
test_h2c_pass_through_proxy_tunnels_past_its_own_acl PASSED [ 81%]
test_h2c_strip_policy_prevents_the_upgrade PASSED [ 85%]
test_h2c_websocket_only_policy_drops_h2c_but_keeps_websocket PASSED [ 88%]
test_h2c_needs_a_backend_that_enables_it PASSED [ 92%]
test_h2c_requires_exactly_one_http2_settings_field PASSED [ 96%]
test_http2_settings_value_is_unpadded_base64url_of_a_settings_payload PASSED [100%]

============================== 27 passed in 0.22s ==============================
```

The sizes in the Numbers table came from this one-off snippet, run with `uv run --frozen python -I -` from `labs/`:

```text
h2 wire bytes: 116 downgraded bytes: 106 body bytes: 43
b'POST /public HTTP/1.1\r\nHost: api.example\r\ncontent-length: 4\r\n\r\nabcdGET /admin HTTP/1.1\r\nHost: internal\r\n\r\n'
[b'/public', b'/admin'] GatewayReply(status=200, body=b'ok:/public', note='')
```

## Pitfalls

> [!warning] Validating one half of the pair
> Trigger: the front end checks `content-length` or field characters but not `transfer-encoding`, or filters `\r\n` but not `\n`.
> Symptom: an attacker switches variant and the same desync works; Kettle's Atlassian hotfix filtered newlines in values but not names, then pseudo-headers, then bare `\n`.
> Fix: implement all of RFC 9113 Section 8.1.1, 8.2.1, 8.2.2, 8.3.1, and 10.3 as one function, and test each rule with its own lab case.

> [!warning] Fixing the back end
> Trigger: a team patches or swaps the origin after a desync report.
> Symptom: nothing changes, because h11 here behaves per RFC 9112 Section 6.3 and still obeys the `Content-Length` or `chunked` text it receives.
> Fix: rewrite the framing at the front end (drop client framing fields and write one `Content-Length` computed from the DATA bytes), or stop downgrading.

> [!warning] ACL on the HTTP/2 view only
> Trigger: path rules, WAF rules, and authentication run on the parsed HTTP/2 request while the origin reads a different request stream.
> Symptom: the lab's `/admin` is `403` when requested directly and `200` when smuggled, and the response queue delivers it to another client.
> Fix: enforce authorization at the origin or on the downgraded bytes after validation, not only at the edge (see [[Case-Study-Multi-Tenant-BOLA-and-Mass-Assignment-Privilege-Escalation]]).

> [!warning] Forwarding `Upgrade` because WebSocket needs it
> Trigger: a blanket `proxy_set_header Upgrade $http_upgrade` style rule, which is the documented WebSocket recipe.
> Symptom: any client can request `Upgrade: h2c` and, if the origin implements it, obtain an unchecked tunnel.
> Fix: allowlist the value `websocket` per location, strip `Upgrade`, `HTTP2-Settings`, and `Connection` tokens for everything else, and disable h2c on origins that do not need it.

> [!warning] Treating `101` as proof
> Trigger: scanning for h2c by looking for `101` only.
> Symptom: false positives, since some servers answer `101` but never speak HTTP/2 (Bishop Fox).
> Fix: confirm by completing an HTTP/2 exchange, which is also what the lab's `H2CBackend` forces.

## Security and robustness

Threat model: an unauthenticated client who can reach the HTTP/2 front end and choose any HPACK-encodable field bytes, with the goal of bypassing front-end controls, hijacking another user's request, poisoning a cache, or stealing a response.
This maps to OWASP API Security 2023 API8 (Security Misconfiguration), and it defeats API1 and API5 controls that live only at the edge ([[OWASP-API-Security-Top-10-2023-Complete-Threat-Model]]).
Impact classes Kettle documents: hijacking clients, poisoning caches, and stealing credentials, plus response queue poisoning (which the lab reproduces); he also reports that when a front end never reuses back-end connections, request tunnelling remains as the exploit primitive.

Defense in depth, in order of strength:

1. Do not downgrade: speak HTTP/2 or HTTP/1.1 consistently to the origin, or use a front end that re-encodes the request from a parsed model instead of concatenating strings.
2. Validate on receipt, per RFC 9113: reject (stream error `PROTOCOL_ERROR`, response `400` where possible) any malformed message and never forward it (RFC 9113 Section 8.1.1, 8.2.1).
3. Normalize on send: write framing yourself, one `Content-Length`, no `Transfer-Encoding` unless you generate the chunks, and `Host` from `:authority`.
4. Close the connection after any request that carried both framing fields (RFC 9112 Section 6.1).
5. Use one back-end connection per client stream where throughput allows, which limits cross-user impact (Kettle notes some front ends already do).
6. Edge Upgrade policy: forward only allowlisted `Upgrade` values, strip `HTTP2-Settings`, and run an authorization check at the origin for anything reachable through a tunnel.
7. Detect: log requests where the origin sees more requests than the front end forwarded, and alert on `400` rates from the origin on a pooled connection.

The `h2cSmuggler` precondition is also a control: if no origin in the pool enables h2c, a forwarding proxy is not exploitable this way, but that is an inventory fact that drifts, so do not rely on it alone.

## The principal's view

The decision is where protocol translation happens and who owns its correctness.
Every downgrade is a parser boundary, and the cheapest durable position is to remove it: HTTP/2 or gRPC end to end inside the trust boundary, with `Upgrade` unsupported at the edge.
The trade-off is organizational: origins that still speak only HTTP/1.1 (legacy services, some third-party appliances) keep the boundary alive, and the front-end team owns a validation obligation for every origin they protect.
Make the contract testable: a conformance suite of the RFC 9113 malformed-message cases (this lab's matrix is a starting point) run against every front-end release, and a shared policy for hop-by-hop fields across [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]].
Choose a different architecture when multi-tier proxies from different vendors are unavoidable: terminate and re-originate at each tier with a request model, not text, and prefer mTLS between tiers over relying on the edge ACL.
The cost of the safe design is a stricter edge that rejects some previously accepted traffic, so ship it behind a measured `400` rate and a rollback, as in [[Case-Study-HTTP-2-Rapid-Reset-DDoS-CVE-2023-44487]] where edge behavior also had to be changed fast.

## Interview questions

> [!question] L5: Why is HTTP/2 request smuggling possible when HTTP/2 has no ambiguous message length?
>
> > [!success]- Answer
> > HTTP/2 delimits a body with DATA frames and `END_STREAM`, so the front end has a reliable length.
> > The ambiguity appears only when the front end downgrades to HTTP/1.1, because the origin must then recompute the length from `Content-Length` or `Transfer-Encoding` text.
> > If the front end forwards a client-chosen value that differs from the DATA length, the two sides disagree about where the request ends.
> >
> > Follow-up: Which RFC 9113 sentence makes the mismatch an error and who must enforce it?

> [!question] L5: What do RFC 9113 Section 8.2.2 and 8.1.1 require of an intermediary about `Transfer-Encoding` and `content-length`?
>
> > [!success]- Answer
> > Any message containing `Transfer-Encoding` (or `Connection`, `Keep-Alive`, `Proxy-Connection`, `Upgrade`) MUST be treated as malformed, and `TE` may only carry `trailers`.
> > A `content-length` that differs from the DATA sum makes the message malformed.
> > An intermediary MUST NOT forward a malformed request, and it handles it as a stream error of type `PROTOCOL_ERROR`.
> >
> > Follow-up: What does the lab's `rewrite_framing` do that makes it safe even when `reject_connection_specific` is off?

> [!question] L6: Predict the output: the lab's naive gateway receives an HTTP/2 stream with `content-length: 4` and a DATA payload of `abcd` followed by `GET /admin HTTP/1.1\r\nHost: internal\r\n\r\n`. What do `gateway.backend.requests` targets and `gateway.handle` return?
>
> > [!success]- Answer
> > The targets are `[b'/public', b'/admin']` and `handle` returns status `200` with body `ok:/public`.
> > The captured output above shows exactly this.
> > The `/admin` response is left in the pooled connection's queue and a following client receives it.
> >
> > Follow-up: What changes if the declared `content-length` is `50` instead of `4`?

> [!question] L6: Debug this API: a front end blocks `/admin` for HTTP/2 clients, yet an audit shows the origin served `/admin` to an anonymous user and all requests arrived as HTTP/2 on one pooled HTTP/1.1 connection, so where do you look first and what is the fix?
>
> > [!success]- Answer
> > Look at the downgrade step, not at the ACL: compare the number of requests the front end forwarded with the number the origin parsed on that connection.
> > A mismatch means a `Content-Length` or `Transfer-Encoding` the client chose survived the downgrade, or a field contained a CR or LF.
> > Fix by enforcing RFC 9113 Section 8.1.1, 8.2.1, 8.2.2, and 10.3 in the front end, regenerating framing, and adding authorization at the origin.
> >
> > Follow-up: How would you detect this class in production before an attacker does?

> [!question] L6: Why does a filter that rejects `\r\n` in header values still fail?
>
> > [!success]- Answer
> > Recipients may accept a bare LF as a line terminator (RFC 9112 Section 2.2 allows it), and h11 splits on it in the lab test `test_bare_lf_defeats_a_crlf_pair_only_filter`.
> > RFC 9113 Section 8.2.1 forbids LF, CR, and NUL individually.
> > Kettle reports a real hotfix that missed this case.
> >
> > Follow-up: Why must header names be checked as well as values?

> [!question] L7+: A WebSocket-capable reverse proxy sets `Upgrade` and `Connection` from the client for every location; what can an attacker do, what is required of the origin, and what do you change?
>
> > [!success]- Answer
> > They send `Upgrade: h2c` with one `HTTP2-Settings` field, and if an origin implements RFC 7540 Section 3.2 it answers `101` and the proxy tunnels, so later HTTP/2 streams bypass proxy ACLs, as in the lab's `test_h2c_pass_through_proxy_tunnels_past_its_own_acl`.
> > The origin must have h2c enabled and must see both headers; the lab shows `H2CBackend(h2c_enabled=False)` yields no tunnel.
> > Allowlist `websocket` per location, strip `Upgrade` and `HTTP2-Settings` elsewhere, disable h2c on origins, and enforce authorization at the origin.
> >
> > Follow-up: Why is RFC 9113's deprecation of h2c not a defense?

> [!question] L7+: Design the validation layer for a multi-vendor proxy chain (CDN, WAF, load balancer, service mesh) that terminates HTTP/2 and speaks HTTP/1.1 internally.
>
> > [!success]- Answer
> > Define one malformed-message contract from RFC 9113 Section 8 and 10.3, enforce it at the first hop, and make every later hop treat the previous hop as untrusted for framing.
> > Regenerate framing and `Host` at each hop, close on conflicts, and prefer HTTP/2 or gRPC between tiers.
> > Run the lab-style matrix (each control alone and combined) as a release gate and alert on origin versus front-end request count drift.
> >
> > Follow-up: What do you give up by regenerating framing at every hop?

> [!question] L7+: CVE-2021-21295 and CVE-2021-21409 are two Netty fixes for one flaw class; what does the pair teach about validating `content-length`?
>
> > [!success]- Answer
> > The first fix missed the case where one HEADERS frame carried `endStream`, so the check must cover every path that produces a message, not the common one.
> > The CVE records say the second was fixed in 4.1.61.Final after the first in 4.1.60.Final.
> > Tests should generate the frame combinations (HEADERS only, HEADERS plus DATA, CONTINUATION) for each rule.
> >
> > Follow-up: Which lab tests would you add for CONTINUATION frames?

## Related

Prerequisites: [[Case-Study-Multi-Tenant-BOLA-and-Mass-Assignment-Privilege-Escalation]]

Next: [[Case-Study-CDN-Cache-Leak-of-Authenticated-PII-Responses]]

See also: [[HTTP-Evolution-HTTP1-HTTP2-HTTP3]], [[HTTP-Request-Smuggling-CL-TE-and-Desync-Mechanics]], [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]], [[HTTP-2-Binary-Framing-and-Stream-State-Machine]], [[HPACK-Header-Compression-and-Dynamic-Table-Security]], [[HTTP-1-1-Framing-Keep-Alive-and-Chunked-Encoding]], [[Case-Study-HTTP-2-Rapid-Reset-DDoS-CVE-2023-44487]]

- Lab: `labs/tests/f24_api_failure_case_studies/test_case_study_http_request_smuggling_and_h2c_h2_downgrade_desync.py`

## Further reading

- RFC 9113 Section 8.1.1, 8.2.1, 8.2.2, 8.3.1, 10.3, 3.1, 11.2, Appendix B: the malformed-message and translation rules this note implements, and the h2c deprecation.
- RFC 9112 Section 6.1 to 6.3, 11.2: how an HTTP/1.1 recipient derives message length and the stated smuggling risk.
- RFC 9110 Section 7.6.1 and 7.8: hop-by-hop `Connection` and `Upgrade` semantics.
- RFC 7540 Section 3.2, 3.2.1, 8.1.2.2, 8.1.2.6: the original h2c upgrade and the earlier, weaker validation text.
- James Kettle, "HTTP/2: The Sequel is Always Worse" (PortSwigger Research, 2021): the case studies for H2.CL, H2.TE, injection, and tunnelling.
- Jake Miller, "h2c Smuggling: Request Smuggling Via HTTP/2 Cleartext (h2c)" (Bishop Fox, 2020): the proxy-tunnel attack and mitigations.
- CVE-2021-21295, CVE-2021-21409 (Netty) and CVE-2021-33193 (Apache HTTP Server): concrete advisories for the classes above.
