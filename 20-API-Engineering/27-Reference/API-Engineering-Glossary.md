---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9111.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://www.rfc-editor.org/rfc/rfc6749.html"
  - "https://www.rfc-editor.org/rfc/rfc6750.html"
  - "https://www.rfc-editor.org/rfc/rfc7636.html"
  - "https://www.rfc-editor.org/rfc/rfc7519.html"
  - "https://www.rfc-editor.org/rfc/rfc8725.html"
  - "https://www.rfc-editor.org/rfc/rfc9700.html"
  - "https://www.rfc-editor.org/rfc/rfc9449.html"
  - "https://www.rfc-editor.org/rfc/rfc6454.html"
  - "https://www.rfc-editor.org/rfc/rfc6797.html"
  - "https://www.rfc-editor.org/rfc/rfc8446.html"
  - "https://www.rfc-editor.org/rfc/rfc9651.html"
  - "https://www.rfc-editor.org/rfc/rfc5789.html"
  - "https://www.rfc-editor.org/rfc/rfc8288.html"
  - "https://www.rfc-editor.org/rfc/rfc9204.html"
  - "https://www.rfc-editor.org/rfc/rfc9000.html"
  - "https://www.rfc-editor.org/rfc/rfc7838.html"
  - "https://www.rfc-editor.org/rfc/rfc8470.html"
  - "https://www.rfc-editor.org/rfc/rfc6066.html"
  - "https://www.rfc-editor.org/rfc/rfc4918.html"
  - "https://www.rfc-editor.org/rfc/rfc7396.html"
  - "https://www.rfc-editor.org/rfc/rfc6902.html"
  - "https://www.rfc-editor.org/rfc/rfc8594.html"
  - "https://www.rfc-editor.org/rfc/rfc9745.html"
  - "https://www.rfc-editor.org/rfc/rfc9727.html"
  - "https://www.rfc-editor.org/rfc/rfc7239.html"
  - "https://www.rfc-editor.org/rfc/rfc7515.html"
  - "https://www.rfc-editor.org/rfc/rfc7516.html"
  - "https://www.rfc-editor.org/rfc/rfc7517.html"
  - "https://google.aip.dev/134"
  - "https://docs.python.org/3/library/asyncio-exceptions.html"
  - "https://www.pgbouncer.org/features.html"
  - "https://aws.amazon.com/blogs/architecture/exponential-backoff-and-jitter/"
  - "https://martinfowler.com/bliki/CircuitBreaker.html"
  - "https://grpc.io/docs/guides/deadlines/"
  - "https://research.google/pubs/the-tail-at-scale/"
  - "https://sre.google/sre-book/service-level-objectives/"
  - "https://sre.google/sre-book/monitoring-distributed-systems/"
  - "https://sre.google/sre-book/handling-overload/"
  - "https://www.ietf.org/archive/id/draft-ietf-httpapi-idempotency-key-header-09.txt"
  - "https://fetch.spec.whatwg.org/"
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://asgi.readthedocs.io/en/latest/specs/lifespan.html"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://ics.uci.edu/~fielding/pubs/dissertation/rest_arch_style.htm"
  - "https://martinfowler.com/articles/richardsonMaturityModel.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2023-44487"
  - "https://html.spec.whatwg.org/multipage/browsers.html"
---

# Glossary of API Engineering, HTTP, REST, ASGI, Pydantic, SQLAlchemy, Security, and Distributed Systems Terms

> [!summary] Claim
> A glossary is only worth trusting if each entry names the layer that owns the term, the specification or source that defines it, and the confusable neighbor it is not, and the entries that make a checkable claim about pinned software should be executable.

Part of [Reference](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: every term below belongs to exactly one layer (wire, semantics, contract, runtime, data, security, or distributed systems), and most production confusion comes from using a term of one layer to reason about another.
- Contract rule: a definition cites its owner (an RFC section, a specification, or a library symbol at a pinned release), and where it states behavior of pinned software, a lab probe in `executable_glossary.py` observes that behavior.
- Trap: near-synonyms that differ in the one property you are about to rely on (`safe` versus `idempotent`, `401` versus `403`, `no-cache` versus `no-store`, `site` versus `origin`, `flush` versus `commit`, `scope` in ASGI versus `scope` in OAuth).
- Portability fact: the vocabulary is protocol-level and version-stable, but defaults are not (Uvicorn, SQLAlchemy, AnyIO, and Starlette numbers below are the pinned releases and were observed on CPython 3.14.6 only).
- When not to use it: do not treat a glossary line as the specification; for the full tables use [[HTTP-Methods-Status-Codes-and-Headers-Complete-Reference-RFC-9110-to-RFC-10008]], [[OpenAPI-3-0-vs-3-1-vs-3-2-and-JSON-Schema-2020-12-Syntax-Reference]], [[Pydantic-v2-ConfigDict-Validators-Serializers-and-Types-Cheat-Sheet]], [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]], [[SQLAlchemy-2-x-Async-Query-Loading-Locking-and-Pool-Reference]], and [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]].

## Mental model

```mermaid
flowchart TD
    Wire["Wire<br/>TCP, TLS, QUIC, HTTP/1.1 framing, HTTP/2 frames"] --> Sem["Semantics<br/>methods, status codes, fields, caching, conditionals"]
    Sem --> Contract["Contract<br/>resources, REST, errors, OpenAPI, versioning"]
    Contract --> Runtime["Runtime<br/>ASGI, Starlette, FastAPI, Pydantic, servers"]
    Runtime --> Data["Data<br/>SQLAlchemy, transactions, pools, migrations"]
    Sem --> Sec["Security<br/>authN, authZ, OAuth, JWT, CORS, OWASP"]
    Runtime --> Sec
    Runtime --> Dist["Distributed systems<br/>retries, idempotency, rate limits, consistency, SLOs"]
    Data --> Dist
    Dist --> Sem
```

The arrows are the direction in which a term's meaning is inherited, not a call graph.
`Safe` is defined at the semantics layer and consumed by the contract layer (a `GET` must not mutate), by the runtime layer (Starlette adds `HEAD` to every `GET` route), and by the distributed layer (a client may retry a safe request blindly).
The last arrow, from distributed systems back to semantics, is the one engineers forget: `idempotent` is an HTTP-semantics property of a method, while `exactly-once` is a delivery property of a system, and the `Idempotency-Key` pattern is the bridge that makes a `POST` behave like the former so a retry layer can provide the appearance of the latter.

## How it works

The glossary is organized by layer; each table row is one term, one sentence, and one owner.
A source in parentheses is a section I read in the fetched RFC or a symbol I read in the pinned package (see `sources:` and `report.md`).
A package owner names the release, the file, and the symbol, and I read that definition and docstring in the pinned release before citing it.
Where a row has no source, it is a widely used engineering term with no single normative owner and I checked it against no primary source, so the definition is the one this vault uses.

### Layer 1: HTTP semantics and messages

| Term | Definition | Owner |
|---|---|---|
| resource | The target of a request; anything that can be identified by a URI, not necessarily a file or a database row. | (RFC 9110 Section 3.1) |
| representation | Information that reflects a past, current, or desired state of a resource, as data plus metadata, in a format negotiated for the exchange. | (RFC 9110 Section 3.2) |
| origin server | The program that can originate authoritative responses for a target resource. | (RFC 9110 Section 3.6) |
| user agent | The client that initiates a request, such as a browser, a CLI, or an SDK. | (RFC 9110 Section 3.5) |
| intermediary | A proxy, gateway, or tunnel that sits between client and origin on a chain of connections. | (RFC 9110 Section 3.7) |
| proxy | A forwarding agent chosen by the client, usually through local configuration. | (RFC 9110 Section 3.7) |
| gateway (reverse proxy) | An intermediary that acts as the origin server on its outbound side and forwards inbound to other servers. | (RFC 9110 Section 3.7) |
| tunnel | A blind relay between two connections that does not change messages and is not a party to the HTTP exchange once active. | (RFC 9110 Section 3.7) |
| upstream and downstream | Directions relative to message flow, where all messages flow from upstream to downstream. | (RFC 9110 Section 3.7) |
| inbound and outbound | Directions relative to the request route; inbound is toward the origin server, outbound is toward the user agent. | (RFC 9110 Section 3.7) |
| message | The unit of communication, a request or a response, made of control data, header fields, optional content, and optional trailer fields. | (RFC 9110 Section 3.4, Section 6) |
| control data | The request method and target, or the response status code, that steer how the rest of the message is processed. | (RFC 9110 Section 6.2) |
| field | A name and value pair carried in a header section or trailer section; "header" and "trailer" name where it appears. | (RFC 9110 Section 5) |
| content | The bytes after the header section, framed by the message-framing rules of the HTTP version in use. | (RFC 9110 Section 6.4) |
| trailer field | A field sent after the content; only usable when the framing allows it (chunked in HTTP/1.1, a trailing `HEADERS` frame in HTTP/2). | (RFC 9110 Section 6.5) |
| safe method | A method whose defined semantics are essentially read-only; `GET`, `HEAD`, `OPTIONS`, and `TRACE` are safe. | (RFC 9110 Section 9.2.1) |
| idempotent method | A method for which the intended effect of N identical requests equals that of one; `PUT`, `DELETE`, and all safe methods. | (RFC 9110 Section 9.2.2) |
| cacheable method | A method whose responses may be stored for reuse; `GET`, `HEAD`, and `POST` (only with explicit freshness information). | (RFC 9110 Section 9.2.3) |
| `POST` | Process the enclosed representation according to the resource's own semantics; neither safe nor idempotent. | (RFC 9110 Section 9.3.3) |
| `PUT` | Replace the target resource's state with the enclosed representation; idempotent. | (RFC 9110 Section 9.3.4) |
| `PATCH` | Apply a set of changes described by a patch document to the target resource; neither safe nor idempotent by definition, though a request can be made idempotent. | (RFC 5789 Section 2) |
| `OPTIONS` | Ask for the communication options of a resource, and the verb a CORS preflight uses. | (RFC 9110 Section 9.3.7) |
| `CONNECT` | Establish a tunnel to the destination named by the request target. | (RFC 9110 Section 9.3.6) |
| status code class | The first digit: 1xx informational, 2xx success, 3xx redirection, 4xx client error, 5xx server error. | (RFC 9110 Section 15) |
| `401 Unauthorized` | The request lacks valid authentication credentials; the response must carry `WWW-Authenticate`. | (RFC 9110 Section 15.5.2) |
| `403 Forbidden` | The server understood the request and refuses to fulfil it; re-authenticating will not help by itself. | (RFC 9110 Section 15.5.4) |
| `404 Not Found` versus `410 Gone` | `404` makes no claim about permanence; `410` says the resource is intentionally and permanently unavailable. | (RFC 9110 Section 15.5.5, Section 15.5.11) |
| `409 Conflict` | The request conflicts with the current state of the target resource. | (RFC 9110 Section 15.5.10) |
| `412 Precondition Failed` | A precondition field such as `If-Match` evaluated false on the server. | (RFC 9110 Section 15.5.13) |
| `422 Unprocessable Content` | The content is syntactically valid for its media type but semantically invalid; FastAPI's default for request validation failure. | (RFC 9110 Section 15.5.21) |
| `428 Precondition Required` | The origin requires the request to be conditional, to prevent the lost-update problem. | (RFC 6585 Section 3) |
| `429 Too Many Requests` | The user sent too many requests in a given time; may carry `Retry-After`. | (RFC 6585 Section 4) |
| `431 Request Header Fields Too Large` | The header section, or one field, exceeds what the server will process. | (RFC 6585 Section 5) |
| `307` versus `308` | Both are redirects that preserve the method and body; `307` is temporary and `308` is permanent. | (RFC 9110 Section 15.4.8, Section 15.4.9) |
| `421 Misdirected Request` | The request was sent to a server that cannot produce a response for the target URI's scheme and authority. | (RFC 9110 Section 15.5.20) |
| `Retry-After` | A delay in seconds or an HTTP-date that a client should wait before a follow-up request, used with `503` and `3xx`, and with `429`. | (RFC 9110 Section 10.2.3; RFC 6585 Section 4) |
| `Allow` | The set of methods the target resource supports, which an origin server must send with a `405` response. | (RFC 9110 Section 10.2.1) |
| `Location` | The URI for a redirect target or for a newly created resource. | (RFC 9110 Section 10.2.2) |
| `Expect: 100-continue` | A request that asks the server to approve the content before the client sends it; the server answers `100 Continue` or a final status. | (RFC 9110 Section 10.1.1) |
| content negotiation | Selecting among multiple representations, proactively by request fields (`Accept`) or reactively by the user agent choosing from a list. | (RFC 9110 Section 12) |
| quality value (`q`) | A weight from 0 to 1 attached to a member of an `Accept` style list. | (RFC 9110 Section 12.4.2) |
| `Vary` | Names the request fields that influenced the selected representation, so a cache keys on them; `*` means unknowable. | (RFC 9110 Section 12.5.5) |
| media type | The `type/subtype` plus parameters in `Content-Type` that tells the recipient how to parse content. | (RFC 9110 Section 8.3.1) |
| `Content-Encoding` | Compression-like codings applied to the representation itself, such as `gzip`, that the recipient reverses to get the media type's data. | (RFC 9110 Section 8.4) |
| `Content-Length` | The decimal byte length of content when no `Transfer-Encoding` applies. | (RFC 9110 Section 8.6) |
| HTTP-date | The preferred timestamp form, IMF-fixdate, always in GMT, for example `Sun, 06 Nov 1994 08:49:37 GMT`. | (RFC 9110 Section 5.6.7) |
| `Via` | A field an intermediary adds to record the protocol and identity of each hop. | (RFC 9110 Section 7.6.3) |
| `Connection` | Lists hop-by-hop fields and connection options for the immediate connection only. | (RFC 9110 Section 7.6.1) |
| hop-by-hop versus end-to-end | A hop-by-hop field applies to one connection and must be removed by a forwarder; an end-to-end field is forwarded and cached. | (RFC 9110 Section 7.6.1) |
| `Upgrade` | A request to switch protocols on the same connection, as in WebSocket or `h2c`. | (RFC 9110 Section 7.8) |
| structured field | A field whose value follows the typed grammar of RFC 9651: list, dictionary, or item of integer, decimal, string, token, byte sequence, boolean, date, or display string. | (RFC 9651 Section 3, Section 3.3) |
| `Link` header | A field carrying a typed web link, used for pagination relations and the API catalog. | (RFC 8288 Section 3) |
| Problem Details | The `application/problem+json` object with members `type`, `title`, `status`, `detail`, and `instance`. | (RFC 9457 Section 3.1) |

### Layer 2: HTTP wire, TLS, and transport

| Term | Definition | Owner |
|---|---|---|
| request target forms | `origin-form`, `absolute-form`, `authority-form` (for `CONNECT`), and `asterisk-form` (for server-wide `OPTIONS`). | (RFC 9112 Section 3.2) |
| message framing | How a recipient knows where a message body ends: `Content-Length`, chunked coding, or connection close for responses only. | (RFC 9112 Section 6.3) |
| chunked transfer coding | A body sent as hex-sized chunks ending in a zero-size chunk, optionally followed by a trailer section. | (RFC 9112 Section 7.1) |
| chunk extension | An optional per-chunk `;name=value` annotation; a recipient must ignore extensions it does not recognize. | (RFC 9112 Section 7.1.1) |
| persistent connection | An HTTP/1.1 connection reused for further requests unless closed; the default in HTTP/1.1. | (RFC 9112 Section 9.3) |
| pipelining | Sending requests without waiting for responses on one connection; responses return in order, so one slow response blocks the rest. | (RFC 9112 Section 9.3.2) |
| head-of-line blocking | A stalled item delays everything queued behind it; at HTTP/1.1 it is per connection, at TCP it is per byte stream under HTTP/2, and QUIC removes it between streams. | (RFC 9113 Section 1; RFC 9114 Section 1.1, Section 2) |
| request smuggling | An attack that exploits disagreement between two HTTP parsers over where one message ends and the next begins. | (RFC 9112 Section 11.2) |
| `CL.TE` and `TE.CL` | The front-end honors `Content-Length` and the back-end honors `Transfer-Encoding`, or the reverse; the RFC says `Transfer-Encoding` overrides `Content-Length` and the message ought to be treated as an error. | (RFC 9112 Section 6.3) |
| response splitting | Injecting CR and LF into a field value so one response is parsed as two. | (RFC 9112 Section 11.1) |
| stream (HTTP/2) | An independent, bidirectional sequence of frames within a connection, identified by an unsigned 31-bit integer; clients use odd identifiers and servers use even. | (RFC 9113 Section 5.1.1) |
| frame (HTTP/2) | The unit of HTTP/2: a 9-octet header (length, type, flags, reserved bit, 31-bit stream identifier) plus payload. | (RFC 9113 Section 4.1) |
| `SETTINGS_MAX_CONCURRENT_STREAMS` | The limit on streams the sender will let its peer open; initially unlimited, with 100 as the recommended floor. | (RFC 9113 Section 6.5.2) |
| `RST_STREAM` | Immediately terminates one stream; the frame abused by Rapid Reset. | (RFC 9113 Section 6.4) |
| `GOAWAY` | Tells the peer to stop creating streams and names the last stream the sender may have processed, for graceful shutdown. | (RFC 9113 Section 6.8) |
| `WINDOW_UPDATE` | Grants more flow-control credit, per stream or for the whole connection. | (RFC 9113 Section 6.9) |
| flow control (HTTP/2) | Credit-based back-pressure for `DATA` frames only, applied per stream and per connection, starting at 65,535 octets. | (RFC 9113 Section 5.2, Section 6.5.2) |
| `CONTINUATION` | A frame that continues a field block; a field block has no hard size limit and `SETTINGS_MAX_HEADER_LIST_SIZE` is only advisory, so a receiver needs its own cap, and a server may answer `431`. | (RFC 9113 Section 6.10, Section 10.5.1) |
| pseudo-header field | An HTTP/2 or HTTP/3 field starting with `:` that carries control data, such as `:method`, `:path`, `:scheme`, and `:authority`. | (RFC 9113 Section 8.3.1) |
| connection-specific field | `Connection`, `Keep-Alive`, `Proxy-Connection`, `Transfer-Encoding`, and `Upgrade` must not appear in an HTTP/2 message; `TE` may appear only with the value `trailers`. | (RFC 9113 Section 8.2.2) |
| server push | A `PUSH_PROMISE` that lets a server send a response the client did not request; a client turns it off with `SETTINGS_ENABLE_PUSH` set to 0. | (RFC 9113 Section 8.4) |
| HPACK | The HTTP/2 field compression format with a static table and a dynamic table, initially 4,096 octets. | (RFC 9113 Section 6.5.2; HPACK is RFC 7541) |
| QPACK | The HTTP/3 field compression format designed to avoid head-of-line blocking between streams. | (RFC 9204 Section 1) |
| QUIC | A UDP-based, multiplexed, encrypted transport with per-stream delivery and connection migration, the substrate of HTTP/3. | (RFC 9000 Section 1, Section 9) |
| HTTP/3 | HTTP semantics mapped onto QUIC streams, with a framing layer for `HEADERS`, `DATA`, and `SETTINGS`. | (RFC 9114 Section 6, Section 7) |
| `h2c` | The identifier for cleartext HTTP/2 without TLS, started by prior knowledge; the `Upgrade: h2c` mechanism is deprecated. | (RFC 9113 Section 3.1, Section 3.3) |
| ALPN | A TLS extension where client and server agree on an application protocol during the handshake; `h2` is the HTTP/2 over TLS identifier. | (RFC 9113 Section 3.1, Section 3.2) |
| `Alt-Svc` | A response field advertising an alternative endpoint and protocol, the usual route from HTTP/2 to HTTP/3. | (RFC 7838 Section 3; RFC 9114 Section 3.1.1) |
| TLS 1.3 | The current TLS version: a full handshake takes one round trip, and (EC)DHE key exchange gives forward secrecy, which a PSK-only resumption gives up. | (RFC 8446 Section 2, Section 2.2) |
| 0-RTT early data | Application data sent with the first flight on a resumed TLS 1.3 session; it is replayable, so only idempotent requests are safe. | (RFC 8446 Section 2.3, Section 8) |
| `425 Too Early` | A server's refusal to process a request that might be replayed from early data. | (RFC 8470 Section 5.2) |
| SNI | The TLS extension that carries the requested hostname so one IP can serve many certificates. | (RFC 6066 Section 3) |
| mTLS | Mutual TLS: the client also presents a certificate that the server validates. | (RFC 8446) |

### Layer 3: URIs, origins, and browsers

| Term | Definition | Owner |
|---|---|---|
| origin | The triple of scheme, host, and port; two URIs are same-origin only if all three match. | (RFC 6454 Section 4, Section 5; RFC 9110 Section 4.3.1) |
| site | The pair of scheme and registrable domain (or the host when it has none), coarser than an origin because port and subdomain are ignored; "same-site" is defined on it in the HTML Standard, not in RFC 6454. | (HTML Standard, "obtain a site" and "same site") |
| same-origin policy | Browsers let script read a response only from the same origin unless the server opts in. | (RFC 6454 Section 3.4) |
| CORS | A server opt-in, expressed in `Access-Control-*` response fields, that relaxes the same-origin policy for reads; it is not an access control mechanism for the server itself. | (Fetch Standard) |
| CORS-safelisted method | `GET`, `HEAD`, and `POST`; a request using another method needs a preflight. | (Fetch Standard, definition of CORS-safelisted method) |
| preflight | An `OPTIONS` request with `Origin` and `Access-Control-Request-Method` that the browser sends before a non-simple request. | (Fetch Standard; observed in the lab probe `preflight`) |
| `Access-Control-Max-Age` | How long a browser may cache a preflight result; the Fetch algorithm uses 5 seconds when the field is absent and clamps to an implementation limit. | (Fetch Standard, CORS-preflight fetch) |
| CORS check with credentials | When credentials are included, `Access-Control-Allow-Origin: *` is not accepted; the response must echo the exact origin. | (Fetch Standard, CORS check) |
| CSRF | A cross-site request that rides the browser's ambient credentials, defeated by tokens, `SameSite`, or non-cookie authentication. | (RFC 6749 Section 10.12 for the OAuth case) |
| `HSTS` | `Strict-Transport-Security`, which pins a host to HTTPS for `max-age` seconds. | (RFC 6797 Section 6.1) |
| percent-encoding | The `%HH` escape for octets outside a component's allowed set; the source of double-decoding and normalization bugs. | (RFC 3986) |

### Layer 4: REST, resource design, and contracts

| Term | Definition | Owner |
|---|---|---|
| REST | An architectural style defined by constraints, not a protocol or a naming convention. | (Fielding, dissertation Chapter 5) |
| REST constraints | Client-server, stateless, cache, uniform interface, layered system, and optional code-on-demand. | (Fielding, Sections 5.1.2 to 5.1.7) |
| uniform interface | Identification of resources, manipulation through representations, self-descriptive messages, and hypermedia as the engine of application state. | (Fielding, Section 5.1.5) |
| HATEOAS | Clients discover available transitions from links in representations rather than from out-of-band documentation. | (Fielding, Section 5.1.5) |
| Richardson Maturity Model | A four-step ladder: level 0 one endpoint, level 1 resources, level 2 HTTP verbs, level 3 hypermedia controls. | (Fowler, Richardson Maturity Model) |
| collection and singleton | A resource that contains a list of children, and a resource that exists exactly once. | Google AIP style (see [[Google-AIP-Microsoft-Zalando-and-Stripe-Guidelines-Cross-Reference-Matrix]]) |
| custom method | An action that does not map to a standard method, modeled as `POST` on `:verb` in AIP style or as a sub-resource elsewhere. | Google AIP style, same note |
| offset pagination | `LIMIT n OFFSET m`; cost grows with the offset because the database still walks the skipped rows. | (database behavior; see [[SQLAlchemy-2-x-Async-Query-Loading-Locking-and-Pool-Reference]]) |
| keyset (seek) pagination | Resume after the last seen sort key with a `WHERE (k) > (last)` predicate on an index, so cost is independent of depth. | same |
| opaque cursor | A page token the client must not parse, which lets the server change its encoding without a breaking change. | Google AIP-158 style |
| long-running operation | A request that returns `202 Accepted` and an operation resource to poll or subscribe to. | (RFC 9110 Section 15.3.3) |
| `207 Multi-Status` | A WebDAV status that provides status for multiple independent operations, with the per-operation statuses in the body; some batch APIs reuse it. | (RFC 4918 Section 11.1, Section 13) |
| JSON Merge Patch | A patch document where a present member replaces and `null` deletes; cannot express array edits or set a value to `null`. | (RFC 7396 Section 1, Section 2) |
| JSON Patch | An ordered array of operations (`add`, `remove`, `replace`, `move`, `copy`, `test`) addressed by JSON Pointer. | (RFC 6902 Section 3, Section 4) |
| field mask | A list of paths naming which fields an update or read applies to; AIP-134 requires an optional `update_mask` of type `google.protobuf.FieldMask` on partial updates, and treats an omitted mask as all populated fields. | (Google AIP-134, https://google.aip.dev/134) |
| `Idempotency-Key` | A client-generated unique value, carried as an Item Structured Header Field String, that lets a server recognize a retry of the same request. | (draft-ietf-httpapi-idempotency-key-header-09 Section 2, Section 2.1; an Internet-Draft, not an RFC, as of 2026-11-21) |
| `Sunset` and `Deprecation` | Response fields that announce the date after which a resource goes away and that it is deprecated. | (RFC 8594 Section 3; RFC 9745 Section 2) |
| wire compatibility | An old client still parses a new server's bytes; adding an optional field is compatible and renaming one is not. | |
| semantic compatibility | An old client still gets the meaning it relied on, even when bytes still parse; changing a default is breaking though no schema changed. | |
| OpenAPI | A machine-readable description of an HTTP API; 3.1 aligned its schema dialect with JSON Schema 2020-12. | see [[OpenAPI-3-0-vs-3-1-vs-3-2-and-JSON-Schema-2020-12-Syntax-Reference]] |
| `$ref` | A JSON Schema reference to another schema location, resolved against a base URI. | same |
| `discriminator` | An OpenAPI hint naming the property that selects one schema of a `oneOf`. | same |
| API catalog | A well-known URI and link relation that lists a publisher's APIs. | (RFC 9727 Section 2, Section 3) |
| API governance | The policy, lint, and review machinery that keeps many teams' APIs consistent. | see [[Google-AIP-Microsoft-Zalando-and-Stripe-Guidelines-Cross-Reference-Matrix]] |

### Layer 5: HTTP caching and conditional requests

| Term | Definition | Owner |
|---|---|---|
| shared cache versus private cache | A shared cache (CDN, proxy) serves many users; a private cache serves one, so `private` forbids storing in the former. | (RFC 9111 Section 5.2.2.7) |
| freshness lifetime | How long a stored response may be reused without validation, from `s-maxage`, `max-age`, `Expires`, or heuristics. | (RFC 9111 Section 4.2.1) |
| heuristic freshness | A cache-chosen lifetime when no explicit one exists, commonly a fraction of the age since `Last-Modified`. | (RFC 9111 Section 4.2.2) |
| validation | Asking the origin whether a stored response is still valid, using `If-None-Match` or `If-Modified-Since`. | (RFC 9111 Section 4.3) |
| `no-cache` | The cache may store the response but must revalidate before every reuse. | (RFC 9111 Section 5.2.2.4) |
| `no-store` | The cache must not store any part of the request or response. | (RFC 9111 Section 5.2.2.5) |
| `max-age` and `s-maxage` | Freshness lifetime in seconds for any cache, and for shared caches only (overriding `max-age`). | (RFC 9111 Section 5.2.2.1, Section 5.2.2.10) |
| `must-revalidate` | Once stale, a cache must not serve the response without successful validation. | (RFC 9111 Section 5.2.2.2) |
| stale response | A stored response past its freshness lifetime; it may be served only under the rules for serving stale. | (RFC 9111 Section 4.2.4) |
| cache key | At a minimum the request method and target URI, extended by the fields named in the stored response's `Vary`. | (RFC 9111 Section 2, Section 4.1) |
| validator | Metadata that identifies a representation version: `ETag` or `Last-Modified`. | (RFC 9110 Section 8.8) |
| strong versus weak `ETag` | A strong tag changes whenever any octet changes; a weak tag, prefixed `W/`, says only that the representations are semantically equivalent. | (RFC 9110 Section 8.8.1, Section 8.8.3) |
| strong and weak comparison | Strong needs both tags non-weak with equal opaque tags; weak compares only the opaque tags; `If-Match` uses strong and `If-None-Match` uses weak. | (RFC 9110 Section 8.8.3.2, Section 13.1.1, Section 13.1.2) |
| precondition | A request field (`If-Match`, `If-None-Match`, `If-Modified-Since`, `If-Unmodified-Since`, `If-Range`) that makes the request conditional. | (RFC 9110 Section 13.1) |
| lost update | Two clients read, modify, and write the same resource, and the second write silently discards the first; `If-Match` with a `428` requirement prevents it. | (RFC 6585 Section 3) |
| `304 Not Modified` | A conditional `GET` or `HEAD` found the stored representation still valid; the response has no content. | (RFC 9110 Section 15.4.5) |
| range request | A request for part of a representation using `Range`, answered `206 Partial Content`. | (RFC 9110 Section 14) |
| cache poisoning | Making a cache store an attacker-influenced response under a key honest users will hit, often through an unkeyed field. | (RFC 9111 Section 7.1) |
| cache stampede | Many concurrent misses for one expiring key all reach the origin; fixed by single-flight, jittered expiry, or serving stale during revalidation. | |

### Layer 6: ASGI, Starlette, FastAPI, and servers

| Term | Definition | Owner |
|---|---|---|
| ASGI | The asynchronous successor to WSGI: an application is one `async` callable taking `scope`, `receive`, and `send`. | ASGI 3.0 specification |
| scope | A dict describing one connection; its `type` is `http`, `websocket`, or `lifespan`, and it lives for the whole connection. | ASGI 3.0 specification; observed in the probe `scope` |
| `receive` and `send` | Awaitables that exchange event dicts with the server, such as `http.request` and `http.response.start`. | ASGI 3.0 specification |
| `http.response.start` then `http.response.body` | The two-step response: status and headers first, then one or more body events, the last with `more_body` false. | ASGI 3.0 specification |
| `http.disconnect` | The event `receive` returns when called after the response was sent or the connection closed, the cue to stop work and clean up. | ASGI 3.0 specification |
| lifespan | A pseudo-connection whose `lifespan.startup` and `lifespan.shutdown` events let an app set up and release shared resources. | ASGI 3.0 specification |
| `root_path` | The mount prefix stripped by a reverse proxy or `Mount`, so `path` and `root_path` together give the external path. | ASGI 3.0 specification; observed as the empty string in the probe `scope` |
| `raw_path` | The request path as bytes before percent-decoding, as sent on the wire. | ASGI 3.0 specification; observed in the probe `scope` |
| pure ASGI middleware | A class wrapping the app callable and passing events through, at most rewriting `http.response.start` headers, with no buffering of the body. | (starlette 1.10.0 starlette/middleware/cors.py, `CORSMiddleware.__call__`) |
| `BaseHTTPMiddleware` | A Starlette convenience that exposes `call_next` and a `Request`, at the cost of extra tasks and known context and streaming pitfalls. | see [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]] |
| `Route`, `Mount`, `Router` | A single path and endpoint, a path-prefix sub-application, and the dispatcher that tries routes in order. | (starlette 1.10.0 starlette/routing.py, `Route`, `Mount`, `Router.app`) |
| `redirect_slashes` | When no route matches and adding or removing a trailing slash would, the router answers a redirect to the other form. | (starlette 1.10.0 starlette/routing.py, `Router.app`); observed as `307` in the probe `safe method` |
| partial match | A route that matches the path but not the method; it produces the `405` with an `Allow` header. | (starlette 1.10.0 starlette/routing.py, `Route.handle`) |
| `Depends` | A FastAPI marker that makes a callable's return value an injected parameter; the frozen dataclass has `use_cache` true by default. | (fastapi 0.162.0 fastapi/params.py, `Depends`) |
| dependency `scope` | `Depends` accepts `scope` of `"function"`, `"request"`, or `None`; it selects when a `yield` dependency's exit code runs, which I did not verify beyond the field's existence. | (fastapi 0.162.0 fastapi/params.py, `Depends`) |
| `RequestValidationError` | The exception FastAPI raises for failed request parameters; its default handler returns `422` with a `detail` list. | observed in the probe `unprocessable content` |
| `response_model` | The type FastAPI validates and serializes the return value into, filtering fields not in it. | see [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]] |
| threadpool offload | A plain `def` endpoint runs in a worker thread through `anyio.to_thread.run_sync`, limited by a default of 40 concurrent threads. | (starlette 1.10.0 starlette/concurrency.py, `run_in_threadpool`; observed in the probe `default limits`) |
| event loop | The single-threaded scheduler that runs coroutines; any blocking call inside a coroutine stalls every other request on that loop. | |
| structured concurrency | Child tasks cannot outlive the scope that spawned them; AnyIO task groups implement it. | (anyio 4.16.0 anyio/abc/_tasks.py, `TaskGroup`) |
| cancellation | Delivering `CancelledError` into a task; in almost all situations the exception must be re-raised, and cleanup belongs in `finally`. | (Python docs, asyncio exceptions, `asyncio.CancelledError`) |
| back-pressure | A slow consumer slows the producer through bounded buffers or credit, rather than unbounded queuing. | |
| worker (process) | One server process; Uvicorn `--workers`, Gunicorn, and Granian run several for CPU parallelism, since one loop uses one core. | |
| `--limit-concurrency` | A Uvicorn cap: when the count of connections or of tasks is at or above it, a new request gets a `503`; unset by default. | (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, `H11Protocol.handle_events`; uvicorn/config.py, `Config.__init__`) |
| `backlog` | The listen-queue length passed to the kernel; Uvicorn's default is 2048. | (uvicorn 0.54.0 uvicorn/config.py, `Config.__init__`) |
| keep-alive timeout | How long an idle persistent connection stays open; Uvicorn's default is 5 seconds. | (uvicorn 0.54.0 uvicorn/config.py, `Config.__init__`) |
| `proxy_headers` and `forwarded_allow_ips` | Uvicorn trusts `X-Forwarded-*` only from listed peers; `proxy_headers` defaults to true and the trusted list defaults to the `FORWARDED_ALLOW_IPS` environment variable or `127.0.0.1,::1`. | (uvicorn 0.54.0 uvicorn/config.py, `Config.__init__`) |
| `Forwarded` and `X-Forwarded-For` | The standard and the de facto field recording the original client address across proxies; trustworthy only from a trusted hop. | (RFC 7239 Section 4, Section 5.2, Section 7) |
| graceful shutdown | Stop accepting, finish in-flight requests within a timeout, then exit; in HTTP/2 signaled with `GOAWAY`. | (RFC 9113 Section 6.8) |
| uvloop and httptools | A libuv-based event loop and a C HTTP/1.1 parser; Uvicorn's `auto` HTTP protocol imports `httptools` when it is installed. | (uvicorn 0.54.0 uvicorn/protocols/http/auto.py; uvicorn/config.py, `HTTP_PROTOCOLS`) |
| `zttp` | The optional HTTP protocol implementation Uvicorn 0.54.0 requires for HTTP/2; the package is not pinned in this workspace. | (uvicorn 0.54.0 uvicorn/config.py, `Config.load`) |

### Layer 7: Pydantic

| Term | Definition | Owner |
|---|---|---|
| `BaseModel` | A class whose annotations become a schema compiled once into a `pydantic-core` validator and serializer. | (pydantic 2.14.3 pydantic/main.py, `BaseModel`) |
| `pydantic-core` | The Rust engine that executes validation and serialization from a core schema. | (pydantic-core 2.50.4 pydantic_core/__init__.py, `SchemaValidator`; pydantic_core/core_schema.py) |
| lax mode | The default: compatible inputs are coerced, so `"1"` validates as `1` for an `int` field. | observed in the probe `strict mode` |
| strict mode | Types must match exactly, so `"1"` for an `int` raises error type `int_type`; set per call with `strict=True` or per model with `ConfigDict(strict=True)`. | observed in the probe `strict mode` |
| `extra` | What to do with unknown input keys: `ignore` by default, `allow`, or `forbid`, which raises error type `extra_forbidden`. | observed in the probe `strict mode` |
| `model_validate` and `model_validate_json` | Validate a Python object or a JSON string; the JSON form takes `str`, `bytes`, or `bytearray` and validates it directly. | (pydantic 2.14.3 pydantic/main.py, `BaseModel.model_validate`, `BaseModel.model_validate_json`) |
| `model_dump` and `model_dump_json` | Serialize a model to a dict or JSON; `mode`, `by_alias`, `exclude_unset`, and `exclude_none` shape the output. | (pydantic 2.14.3 pydantic/main.py, `BaseModel.model_dump`, `BaseModel.model_dump_json`) |
| `TypeAdapter` | Validation and serialization for a type that is not a model, such as `list[int]`. | (pydantic 2.14.3 pydantic/type_adapter.py, `TypeAdapter`); observed with `TypeAdapter(list[int]).validate_python(["1", 2])` returning `[1, 2]` in an ad hoc run, not a lab probe |
| `ConfigDict` | The typed dict of model options; 48 keys in 2.14.3, including `extra`, `strict`, `frozen`, `validate_assignment`, and `from_attributes`. | counted from `ConfigDict.__annotations__` in the lab venv |
| validator modes | `before` runs on raw input, `after` on the validated value, `wrap` surrounds the inner validator, and `plain` replaces it. | (pydantic 2.14.3 pydantic/functional_validators.py, `FieldValidatorModes`, `field_validator`) |
| discriminated union | A union where a tag field selects the member, giving a single error instead of one per member. | (pydantic-core 2.50.4 pydantic_core/core_schema.py, `tagged_union_schema`); in an ad hoc run (not a lab probe) a bad `B` payload gave 3 errors under a plain `Union[A, B]` and 1 error `('v', 'b', 'y')` under `Field(discriminator="kind")` |
| smart-mode union | The default union strategy that tries all members and picks the closest match instead of the first success; `left_to_right` is the alternative. | (pydantic-core 2.50.4 pydantic_core/core_schema.py, `union_schema`; pydantic 2.14.3 pydantic/fields.py, `union_mode`) |
| alias, `validation_alias`, `serialization_alias` | Alternative external names for a field on input, on input only, and on output only. | (pydantic 2.14.3 pydantic/fields.py, `FieldInfo.validation_alias`, `FieldInfo.serialization_alias`) |
| `model_fields_set` | The set of field names explicitly provided at construction, the basis of `exclude_unset` and `PATCH` semantics. | (pydantic 2.14.3 pydantic/main.py, `BaseModel.model_fields_set`); an ad hoc run gave `{'a'}` for `P(a=5)` |
| `model_construct` | Build a model without validation; the caller owns correctness. | (pydantic 2.14.3 pydantic/main.py, `BaseModel.model_construct`); an ad hoc run kept `a="not-int"` for an `int` field |
| `ValidationError` | An exception whose `errors()` entries have `type`, `loc`, `msg`, and `input`, plus `url` by default and `ctx` when the error type carries context. | (pydantic-core 2.50.4 pydantic_core/__init__.py, `ErrorDetails`); observed in the probe `unprocessable content` |
| `SecretStr` | A string type whose `repr()`, `str()`, and JSON serialization show `**********`; `model_dump()` in Python mode still returns the `SecretStr` object, and `get_secret_value()` returns the plain text. | (pydantic 2.14.3 pydantic/types.py, `SecretStr`); observed in an ad hoc run, not a lab probe |
| `pydantic-settings` | Loads and validates configuration from environment variables and files into a model. | (pydantic-settings 2.16.2 pydantic_settings/main.py, `BaseSettings`) |

### Layer 8: SQLAlchemy and database terms

| Term | Definition | Owner |
|---|---|---|
| `Engine` | The factory for connections plus a pool and a dialect; one per database URL per process. | (sqlalchemy 2.1.8 sqlalchemy/engine/base.py, `Engine`); the one-per-URL rule is this vault's guidance, not a library requirement |
| `AsyncSession` | The ORM session whose I/O methods are awaitable; it adapts a synchronous session through `greenlet_spawn`. | (sqlalchemy 2.1.8 sqlalchemy/ext/asyncio/session.py, `AsyncSession.__init__`, `AsyncSession.sync_session`) |
| identity map | The per-session map from primary key to loaded object, so one row is one object per session. | (sqlalchemy 2.1.8 sqlalchemy/orm/session.py, `Session.identity_map`) |
| unit of work | The session collects changes and writes them in dependency order at `flush`. | (sqlalchemy 2.1.8 sqlalchemy/orm/session.py, `Session.flush`; sqlalchemy/orm/unitofwork.py, `UOWTransaction`) |
| flush versus commit | `flush` emits pending SQL inside the transaction; `commit` flushes, then ends the transaction and makes it durable. | (sqlalchemy 2.1.8 sqlalchemy/orm/session.py, `Session.flush`, `Session.commit`) |
| `expire_on_commit` | By default a commit expires loaded attributes so the next access reloads them, which asyncio code cannot reload implicitly, so the access fails unless `expire_on_commit=False`. | (sqlalchemy 2.1.8 sqlalchemy/orm/session.py, `Session.commit`, `Session.__init__`) |
| lazy load | An attribute access that triggers a `SELECT` implicitly. | (sqlalchemy 2.1.8 sqlalchemy/orm/strategy_options.py, `lazyload`) |
| `MissingGreenlet` | The error raised when a lazy load runs outside `greenlet_spawn`; in 2.1.8 it surfaces wrapped in `StatementError` with code `xd2s`. | (sqlalchemy 2.1.8 sqlalchemy/exc.py, `MissingGreenlet`); observed in the probe `MissingGreenlet` |
| `selectinload` | A loader that fetches a relationship for many parents with one extra `SELECT ... WHERE parent_id IN (...)`. | observed in the probe `MissingGreenlet` |
| `joinedload` versus `selectinload` | One joined query that multiplies rows for collections, versus one extra query that does not. | (sqlalchemy 2.1.8 sqlalchemy/orm/strategy_options.py, `joinedload`, `selectinload`); the row-multiplication claim is the usual join semantics, observed for `selectinload` in the probe `MissingGreenlet` |
| `raiseload` | Make any lazy load raise, to find N+1 queries in tests; it raises `InvalidRequestError` on access. | (sqlalchemy 2.1.8 sqlalchemy/orm/strategy_options.py, `Load.raiseload`) |
| N+1 query | One query for N parents plus N queries for their children. | |
| `QueuePool` | The default pool class for a server database engine; `pool_size` 5, `max_overflow` 10, `timeout` 30 seconds, inherited by the async `AsyncAdaptedQueuePool`. | (sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, `QueuePool.__init__`); observed in the probe `default limits` |
| `pool_pre_ping` | Test a connection with a cheap round trip on checkout and replace it if dead. | (sqlalchemy 2.1.8 sqlalchemy/pool/base.py, `Pool.__init__`, parameter `pre_ping`; `create_engine` spells it `pool_pre_ping`) |
| `pool_recycle` | Close and replace a connection older than N seconds, to dodge server-side idle timeouts; the check happens at checkout and the default is `-1`, meaning never. | (sqlalchemy 2.1.8 sqlalchemy/pool/base.py, `Pool.__init__`, parameter `recycle`) |
| isolation level | How much a transaction sees of concurrent ones: `READ COMMITTED`, `REPEATABLE READ`, `SERIALIZABLE`. | ISO SQL; engine specifics differ |
| write skew | Two transactions read overlapping data, write disjoint rows, and together violate an invariant; allowed under snapshot isolation. | |
| `SELECT ... FOR UPDATE` | Lock the selected rows until the transaction ends; `SKIP LOCKED` and `NOWAIT` change what a blocked reader does. | SQL feature; SQLAlchemy exposes it as `with_for_update` (not read for this note) |
| optimistic concurrency | Detect a conflicting write with a version column or `ETag` and fail the loser, instead of holding a lock. | (RFC 9110 Section 8.8.3, Section 13.1.1; the `ETag` form prevents the "lost update" problem) |
| MVCC | Readers see a snapshot, so they do not block writers. | |
| Alembic revision | A migration script with `upgrade` and `downgrade`, chained by `down_revision`. | (alembic 1.20.1 alembic/templates/generic/script.py.mako, `revision`, `down_revision`, `upgrade`, `downgrade`) |
| expand and contract | A zero-downtime migration order: add the new shape, dual-write, backfill, switch reads, then remove the old shape. | |
| transaction pooling | A pooler mode (PgBouncer) that reassigns server connections per transaction, which breaks session-based features such as `SET`, `LISTEN`, and SQL-level `PREPARE`; protocol-level prepared plans are marked supported with a footnote. | (PgBouncer features page, "SQL feature map for pooling modes"; https://www.pgbouncer.org/features.html, read 2026-11-28) |

### Layer 9: Authentication, authorization, OAuth, and tokens

| Term | Definition | Owner |
|---|---|---|
| authentication versus authorization | Proving who the caller is, versus deciding what that caller may do; HTTP `401` and `403` map to the two. | (RFC 9110 Section 15.5.2, Section 15.5.4) |
| OAuth roles | Resource owner, client, authorization server, and resource server. | (RFC 6749 Section 1.1) |
| authorization code grant | The redirect flow where the client exchanges a short-lived code for tokens at the token endpoint. | (RFC 6749 Section 4.1) |
| PKCE | A per-request `code_verifier` whose `S256` hash is sent as `code_challenge`, binding the code to the client that started the flow. | (RFC 7636 Section 4.1, Section 4.2) |
| `state` and `nonce` | `state` correlates request and redirect to stop CSRF; `nonce` is an OpenID Connect value that binds an ID token to the session. | (RFC 6749 Section 10.12; RFC 9700 Section 4.7, Section 4.5.3.2) |
| client credentials grant | A confidential client authenticates as itself with no user. | (RFC 6749 Section 4.4) |
| implicit grant | Returned tokens in the redirect fragment; clients should not use it. | (RFC 9700 Section 2.1.2) |
| resource owner password credentials grant | The client collects the user's password; it must not be used. | (RFC 9700 Section 2.4) |
| bearer token | A token usable by anyone who holds it, sent in `Authorization: Bearer`. | (RFC 6750 Section 2.1) |
| `WWW-Authenticate` | The challenge that accompanies a `401` and names a scheme and parameters. | (RFC 9110 Section 11.6.1) |
| sender-constrained token | A token bound to a key or certificate so theft of the string is not enough; DPoP and mTLS are the two forms. | (RFC 9449 Section 4) |
| DPoP | A proof JWT in the `DPoP` header, signed with a client key, that is bound to one request method and URI. | (RFC 9449 Section 4.1, Section 4.2) |
| JWT | A compact, signed set of claims, three base64url parts separated by dots. | (RFC 7519) |
| registered claims | `iss`, `sub`, `aud`, `exp`, `nbf`, `iat`, and `jti`. | (RFC 7519 Section 4.1) |
| JWS, JWE, JWK, JWKS | The signed form, the encrypted form, a key as JSON, and a set of keys served for verification. | (RFC 7515 Section 2, RFC 7516 Section 2, RFC 7517 Section 2, Section 5) |
| `alg: none` | An unsecured JWT; a verifier must pin allowed algorithms so a forged `none` token is refused. | (RFC 8725 Section 3.1); observed in the probe `alg none` |
| algorithm confusion | Verifying an `RS256` token with the public key treated as an `HS256` secret; prevented by pinning algorithm per key. | (RFC 8725 Section 3.1) |
| audience restriction | A token is valid only for the `aud` that names the verifying service. | (RFC 8725 Section 3.9) |
| explicit typing | A `typ` or similar claim that stops one JWT kind being accepted as another. | (RFC 8725 Section 3.11) |
| scope (OAuth) | A space-delimited permission string on a token; unrelated to ASGI `scope`. | (RFC 6749 Section 3.3) |
| RBAC, ABAC, ReBAC | Authorization by role, by attributes of subject, resource, and context, or by relationship graph (Zanzibar style). | see [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]] |
| BOLA | Broken Object Level Authorization: the server fails to check that this caller may touch this object ID. | OWASP API1:2023 |
| BOPLA | Broken Object Property Level Authorization: excessive data exposure plus mass assignment. | OWASP API3:2023 |
| BFLA | Broken Function Level Authorization: a caller reaches an administrative function. | OWASP API5:2023 |
| mass assignment | Binding client-supplied fields to internal properties the client should not set. | OWASP API3:2023 |
| SSRF | Server-Side Request Forgery: the server fetches an attacker-chosen URL, reaching internal networks or metadata endpoints. | OWASP API7:2023 |
| confused deputy | A privileged service is tricked into using its own authority on behalf of a less privileged caller. | |

### Layer 10: Resilience and distributed systems

| Term | Definition | Owner |
|---|---|---|
| retry with backoff and jitter | Wait an increasing, randomized delay between attempts so synchronized clients do not retry in lockstep. | (AWS Architecture Blog, "Exponential Backoff and Jitter", names the Full Jitter and Equal Jitter variants) |
| retry storm | Retries at several layers multiply load on a struggling dependency, so a small failure becomes an outage; a retry budget caps it. | |
| circuit breaker | A guard that stops calling a failing dependency after a threshold, and probes it with a few calls after a cooldown. | (Fowler, "CircuitBreaker": once failures reach a threshold the breaker trips and further calls return an error without the protected call being made; https://martinfowler.com/bliki/CircuitBreaker.html) |
| bulkhead | Isolate resources (pools, queues) per dependency so one failure cannot exhaust a shared resource. | |
| deadline propagation | Pass the remaining time budget downstream so no hop works on a request the caller has abandoned. | (gRPC deadlines guide, "Deadline Propagation": a server that also acts as a client should honor the original client's deadline; https://grpc.io/docs/guides/deadlines/) |
| load shedding | Reject excess work early and cheaply, typically with `503` or `429`, to protect goodput. | (RFC 9110 Section 15.6.4 for `503`, RFC 6585 Section 4 for `429`; Google SRE book, "Handling Overload", on dropping sheddable traffic) |
| hedged request | Send a duplicate request after a delay to cut tail latency, at the cost of extra load and a need for idempotency. | |
| token bucket | A bucket refilled at a steady rate with a burst capacity; a request spends a token. | the lab class `TokenBucket` |
| leaky bucket | A queue drained at a constant rate; it smooths output where a token bucket permits bursts. | |
| GCRA | Generic Cell Rate Algorithm: keep one value, the theoretical arrival time, and admit a request when it is within the burst tolerance of that time; makes the same decisions as a token bucket. | the lab class `Gcra`, tested against `TokenBucket` |
| fixed versus sliding window | A counter reset on a clock boundary allows up to twice the limit across a boundary; a sliding window does not. | |
| `RateLimit` fields | The IETF draft family that lets a server report quota and reset time to clients. | IETF draft, covered in folder 16 |
| idempotency | Repeating an operation has the effect of doing it once; HTTP defines it for `PUT` and `DELETE`, and an application must implement it for `POST`. | (RFC 9110 Section 9.2.2) |
| at-most-once, at-least-once, exactly-once | Delivery guarantees; the third is achieved as at-least-once delivery plus an idempotent consumer. | |
| outbox pattern | Write the event in the same database transaction as the state change, and publish it from the table afterwards. | |
| saga | A sequence of local transactions with compensating actions in place of a distributed transaction. | |
| two-phase commit | A coordinator asks participants to prepare, then commit; it blocks if the coordinator fails at the wrong moment. | |
| CAP and PACELC | During a partition choose consistency or availability; otherwise choose latency or consistency. | |
| linearizability versus serializability | The first is a single-object real-time ordering guarantee; the second is a multi-object transaction ordering with no real-time requirement. | |
| quorum | A majority (or a configured count) of replicas whose agreement is required, so read and write sets overlap. | |
| fencing token | A monotonically increasing number issued with a lease so a stale holder's writes are rejected. | |
| thundering herd | Many waiters wake or retry at the same instant. | |
| tail latency | The high percentiles of a latency distribution (p99, p99.9), which dominate user experience under fan-out. | (Dean and Barroso, "The Tail at Scale", CACM 2013, abstract: it is challenging to keep the tail of the latency distribution short; https://research.google/pubs/the-tail-at-scale/) |
| Little's law | In a stable system the average number in the system equals the arrival rate times the average time in the system. | |
| SLI, SLO, error budget | A measured indicator, a target for it, and the allowed shortfall that gates risky change. | (Google SRE book, "Service Level Objectives": SLI is a service level indicator, and an error budget is a rate at which the SLOs can be missed; https://sre.google/sre-book/service-level-objectives/) |
| golden signals | Latency, traffic, errors, and saturation. | (Google SRE book, "Monitoring Distributed Systems", The Four Golden Signals; https://sre.google/sre-book/monitoring-distributed-systems/) |
| trace context | The `traceparent` field that carries trace and span identifiers across services. | W3C Trace Context |
| cardinality | The number of distinct label combinations on a metric; unbounded labels such as user IDs break time-series stores. | |

### Confusable pairs

| Pair | The difference that matters in production |
|---|---|
| `safe` versus `idempotent` | `DELETE` is idempotent and not safe; a prefetcher may call safe methods and a retry layer may repeat idempotent ones (RFC 9110 Section 9.2.1, Section 9.2.2). |
| `401` versus `403` | `401` means credentials are missing or invalid and carries a challenge; `403` means they were understood and the answer is no (RFC 9110 Section 15.5.2, Section 15.5.4). |
| `400` versus `422` | `400` for malformed syntax; `422` for well-formed content that fails semantic validation, which FastAPI uses for parameter errors. |
| `no-cache` versus `no-store` | `no-cache` allows storing with mandatory revalidation; `no-store` forbids storing (RFC 9111 Section 5.2.2.4, Section 5.2.2.5). |
| `Content-Encoding` versus `Transfer-Encoding` | The first is a property of the representation and survives end to end; the second is a hop-by-hop framing property (RFC 9110 Section 8.4, RFC 9112 Section 6.1). |
| origin versus site | Scheme, host, and port, versus registrable domain; `https://a.example.com` and `https://b.example.com` are cross-origin and same-site. |
| CORS versus CSRF | CORS governs whether a page may read a cross-origin response; CSRF is a write sent with ambient credentials that CORS does not stop for simple requests. |
| authN token versus session | A session is server state keyed by a cookie; a token carries claims the verifier checks, and revocation is the hard part. |
| OAuth `scope` versus ASGI `scope` | A permission string on a token versus a connection dict in the server interface. |
| `flush` versus `commit` | `flush` sends SQL and keeps the transaction open; `commit` ends it. |
| `joinedload` versus `selectinload` | A joined query that duplicates parent columns per child versus a second `IN` query that does not. |
| validation versus serialization | Input checking and coercion into a typed model, versus output encoding of a typed model into bytes; Pydantic applies different rules to each. |
| lax versus strict | Compatible inputs coerced versus exact types required. |
| process versus thread versus task | Parallelism across cores, preemptive shared-memory concurrency under the GIL or free-threading, and cooperative concurrency on one loop. |
| latency versus throughput versus goodput | Time per request, requests per second, and useful completed requests per second after errors and timeouts. |
| exactly-once delivery versus effectively-once processing | Delivery cannot be guaranteed once in a lossy network; a deduplicating consumer gives the same visible effect. |
| `Retry-After` versus `RateLimit` fields | One tells a client when to try again after a refusal; the other reports quota before the refusal. |

### Executable entries

Nine entries make claims about pinned software, so the lab observes them.
Each probe lives in [implementation](../labs/src/api_labs/f27_reference/executable_glossary.py) and is registered in `PROBES` with the source that defines the term.

| Probe term | What it observes | Source cited by the probe |
|---|---|---|
| `request smuggling` | `h11` 0.16.0 accepts a request with both `Content-Length` and `Transfer-Encoding: chunked`, frames the body as chunked, and leaves the next request in `trailing_data`. | (RFC 9112 Section 6.3; h11 0.16.0 h11/_connection.py, `_body_framing`) |
| `strict mode` | Lax coerces `"1"` to `1`; strict fails with `int_type`; default `extra` ignores and `forbid` fails with `extra_forbidden`. | pydantic 2.14.3 |
| `safe method` | Starlette 1.10.0 adds `HEAD` to a `GET` route, answers `405` with `Allow`, and redirects `/a/` to `/a` with `307`. | (starlette 1.10.0 starlette/routing.py, `Route`, `Router.app`) |
| `unprocessable content` | FastAPI 0.162.0 answers `422` with `type` `int_parsing` and `loc` `["path", "n"]`. | (RFC 9110 Section 15.5.21) |
| `preflight` | `CORSMiddleware` answers an allowed preflight with `200` and a disallowed one with `400`, and a bare `OPTIONS` is not a preflight. | (starlette 1.10.0 starlette/middleware/cors.py, `preflight_response`) |
| `alg none` | PyJWT refuses an unsecured token when `algorithms` is pinned, and reads it only with `verify_signature` off. | (RFC 8725 Section 3.1) |
| `MissingGreenlet` | A lazy load in async SQLAlchemy 2.1.8 fails; `selectinload` loads both children. | (sqlalchemy 2.1.8 sqlalchemy/exc.py, `MissingGreenlet`) |
| `scope` | `httpx.ASGITransport` sends only an `http` scope whose `asgi` dict holds `version` `3.0` and no `spec_version` key, and never starts lifespan. | ASGI HTTP connection scope specification |
| `default limits` | AnyIO default thread limiter is 40; `QueuePool` defaults are 5, 10, and 30.0. | anyio 4.16.0, sqlalchemy 2.1.8 |

Three pure algorithms are also in the lab: `etag_match` (RFC 9110 Section 8.8.3.2), `http_date` (RFC 9110 Section 5.6.7), and the `TokenBucket` and `Gcra` pair.

## Numbers and limits

| Number | Value | Source and date |
|---|---|---|
| HTTP/2 initial stream flow-control window | 65,535 octets | (RFC 9113 Section 6.5.2) |
| HTTP/2 maximum flow-control window | 2^31 - 1 octets | (RFC 9113 Section 6.5.2) |
| HTTP/2 `SETTINGS_MAX_FRAME_SIZE` range (largest payload a receiver accepts) | 16,384 (initial value and floor) to 16,777,215 octets, plus a 9-octet frame header | (RFC 9113 Section 4.1, Section 4.2, Section 6.5.2) |
| HTTP/2 recommended minimum for `SETTINGS_MAX_CONCURRENT_STREAMS` | 100 | (RFC 9113 Section 6.5.2) |
| HPACK initial dynamic table size | 4,096 octets | (RFC 9113 Section 6.5.2) |
| HTTP/2 stream identifier space | unsigned 31-bit; client streams odd, server streams even | (RFC 9113 Section 5.1.1) |
| CORS preflight cache default | 5 seconds when `Access-Control-Max-Age` is absent | (Fetch Standard, CORS-preflight fetch; fetched 2026-11-29) |
| CVE-2023-44487 (HTTP/2 Rapid Reset) | CVSS v3.1 base score 7.5 in the NVD record; added to the CISA known exploited list on 2023-10-10 | NVD record fetched 2026-11-29 |
| OWASP API Security Top 10 edition | 2023, ten entries API1 to API10 | OWASP page fetched 2026-11-29 |
| AnyIO default worker threads | 40 | measured: probe `default limits`, anyio 4.16.0, CPython 3.14.6, macOS 27.3 arm64 |
| SQLAlchemy `QueuePool` defaults | `pool_size` 5, `max_overflow` 10, `timeout` 30.0 | measured: probe `default limits`, sqlalchemy 2.1.8, same machine |
| Uvicorn `backlog` default | 2048 | read from `Config.__init__` in uvicorn 0.54.0, same venv |
| Uvicorn keep-alive timeout default | 5 seconds | same |
| Uvicorn `ws_max_size` default | 16,777,216 bytes | same |
| Pydantic `ConfigDict` keys | 48 | counted in pydantic 2.14.3, same venv |
| Lab suite | 18 tests, 2.34 s wall time | measured 2026-11: `uv run --frozen pytest tests/f27_reference/test_api_engineering_glossary.py -v` from `labs/`, CPython 3.14.6, macOS 27.3 arm64 (Darwin 27.3.0) |

For latency and throughput figures, use [[Numbers-Every-API-Engineer-Should-Know-Latencies-Limits-and-Throughput]]; this glossary deliberately carries only limits that a definition depends on.

## Portability

Lab checks were paused by the user on 2026-11-11, so I ran the lab on one interpreter only.
No other CPython, no container, and no other server was run; those cells say so rather than inheriting the 3.14.6 result.

| Axis | Cell | Status |
|---|---|---|
| CPython 3.14.6 (workspace `.python-version` 3.14), Darwin arm64 | all 18 tests pass | ran |
| CPython 3.12, 3.13, 3.15, 3.15t | the matrix legs `3.12.16`, `3.13.18`, `3.15.2`, and `3.15.2t` | not run (lab checks paused) |
| Debian Trixie and Alpine musl containers | no container images are checked in | not run |
| SQLAlchemy 2.1.8 versus 2.0.57 | `MissingGreenlet` wrapping in `StatementError` was observed on 2.1.8 only | 2.0.57 not run; do not assume the same wrapper |
| Starlette 1.10.0 | `HEAD` added for `GET`, `Allow` on `405`, `307` slash redirect | ran on 1.10.0 |
| h11 0.16.0 versus httptools 0.9.0 | the framing probe uses `h11`; Uvicorn picks `httptools` when installed, and its behavior on both headers was not run | not run |
| HTTP/1.1 | `Transfer-Encoding` overrides `Content-Length`, smuggling applies | (RFC 9112 Section 6.3) |
| HTTP/2 | no `Transfer-Encoding`, so `CL.TE` cannot occur on the HTTP/2 hop, but downgrade to HTTP/1.1 reintroduces it | (RFC 9113 Section 8.2.2) |
| HTTP/3 over QUIC | QUIC removes cross-stream head-of-line blocking at the transport; header compression is QPACK | (RFC 9114 Section 1.1, Section 2; RFC 9204 Section 1) |
| Uvicorn, Hypercorn, Granian | numbers above are Uvicorn 0.54.0 only; Uvicorn's HTTP/2 needs the unpinned `zttp` package | not run for Hypercorn or Granian |

## Worked example

The lab is [implementation](../labs/src/api_labs/f27_reference/executable_glossary.py) with its [test](../labs/tests/f27_reference/test_api_engineering_glossary.py).
Run from the workspace root, on CPython 3.14.6, Darwin 27.3 arm64:

```sh
uv run --frozen pytest tests/f27_reference/test_api_engineering_glossary.py -v
```

The `request smuggling` entry is the clearest example of a glossary row backed by a test.
Simplified excerpt of the probe (the real function also returns the header names and the `ended_by` event type):

```python
def probe_framing_precedence() -> Facts:
    smuggled = b"GET /smuggled HTTP/1.1\r\nHost: x\r\n\r\n"
    raw = (
        b"POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\nTransfer-Encoding: chunked\r\n\r\n"
        b"3\r\nabc\r\n0\r\n\r\n" + smuggled
    )
    conn = h11.Connection(h11.SERVER)
    conn.receive_data(raw)
    request = conn.next_event()
    body = b""
    event = conn.next_event()
    while isinstance(event, h11.Data):
        body += bytes(event.data)
        event = conn.next_event()
    leftover, _ = conn.trailing_data
    return {"body": body, "leftover_is_next_request": leftover == smuggled}
```

A front end that honored `Content-Length: 5` would consume the first five body bytes and treat the rest as the next request, while `h11` consumes the chunked body `abc` and hands back the `GET /smuggled` request as a separate message.
That disagreement is the whole attack.
`h11` does not reject the message, so rejection is the application server's or proxy's job.

The two rate-limit classes make the claim that GCRA and a token bucket are the same limiter, and the test compares their decisions on 2,000 pseudo-random arrivals.
Simplified excerpt:

```python
@dataclass
class Gcra:
    interval_ns: int
    burst: int
    tat_ns: int = 0

    def allow(self, now_ns: int) -> bool:
        tolerance = (self.burst - 1) * self.interval_ns
        if self.tat_ns - now_ns > tolerance:
            return False
        self.tat_ns = max(self.tat_ns, now_ns) + self.interval_ns
        return True
```

Captured output; I elided the `rootdir`, `configfile`, `hypothesis profile`, and `plugins` header lines, the interpreter path on the `platform` line, and the source-line, `tracemalloc`, and documentation-link lines of the warning, and changed nothing else:

```text
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 18 items

tests/f27_reference/test_api_engineering_glossary.py::test_etag_comparison_matches_rfc_9110_table_3[W/"1"-W/"1"-False-True] PASSED [  5%]
tests/f27_reference/test_api_engineering_glossary.py::test_etag_comparison_matches_rfc_9110_table_3[W/"1"-W/"2"-False-False] PASSED [ 11%]
tests/f27_reference/test_api_engineering_glossary.py::test_etag_comparison_matches_rfc_9110_table_3[W/"1"-"1"-False-True] PASSED [ 16%]
tests/f27_reference/test_api_engineering_glossary.py::test_etag_comparison_matches_rfc_9110_table_3["1"-"1"-True-True] PASSED [ 22%]
tests/f27_reference/test_api_engineering_glossary.py::test_http_date_is_imf_fixdate_in_gmt_for_any_offset PASSED [ 27%]
tests/f27_reference/test_api_engineering_glossary.py::test_gcra_admits_a_burst_then_denies_then_recovers_one_interval_later PASSED [ 33%]
tests/f27_reference/test_api_engineering_glossary.py::test_gcra_and_token_bucket_make_identical_decisions PASSED [ 38%]
tests/f27_reference/test_api_engineering_glossary.py::test_gcra_idle_time_does_not_bank_more_than_burst PASSED [ 44%]
tests/f27_reference/test_api_engineering_glossary.py::test_request_smuggling_probe_shows_transfer_encoding_beats_content_length PASSED [ 50%]
tests/f27_reference/test_api_engineering_glossary.py::test_pydantic_probe_separates_lax_strict_and_extra_policy PASSED [ 55%]
tests/f27_reference/test_api_engineering_glossary.py::test_starlette_probe_get_implies_head_and_405_names_allowed_methods PASSED [ 61%]
tests/f27_reference/test_api_engineering_glossary.py::test_fastapi_probe_validation_failure_is_422_with_loc PASSED [ 66%]
tests/f27_reference/test_api_engineering_glossary.py::test_cors_probe_preflight_needs_origin_and_request_method PASSED [ 72%]
tests/f27_reference/test_api_engineering_glossary.py::test_jwt_probe_pinned_algorithms_reject_none_but_unverified_decode_reads_it PASSED [ 77%]
tests/f27_reference/test_api_engineering_glossary.py::test_sqlalchemy_probe_async_lazy_load_is_missing_greenlet_and_selectinload_fixes PASSED [ 83%]
tests/f27_reference/test_api_engineering_glossary.py::test_asgi_probe_transport_sends_http_scope_and_skips_lifespan PASSED [ 88%]
tests/f27_reference/test_api_engineering_glossary.py::test_default_limits_probe_matches_the_numbers_the_glossary_quotes PASSED [ 94%]
tests/f27_reference/test_api_engineering_glossary.py::test_registry_terms_are_unique_cited_and_runnable PASSED [100%]

=============================== warnings summary ===============================
tests/f27_reference/test_api_engineering_glossary.py::test_registry_terms_are_unique_cited_and_runnable
  .../site-packages/sqlalchemy/orm/loading.py:964: RuntimeWarning: coroutine 'Connection.cursor' was never awaited
======================== 18 passed, 1 warning in 2.34s =========================
```

The warning is real and the probe `MissingGreenlet` triggers it: running that probe alone outside pytest also emits it, while the `alg none` probe does not, because the failed lazy load leaves the driver coroutine `Connection.cursor` unawaited.
The file and line it names is wherever the abandoned coroutine is garbage-collected, not where it was created: `sqlalchemy/orm/loading.py:964` under pytest above and `sqlalchemy/engine/result.py:284` in a standalone run, so do not match on it.
Pytest attributes it to the registry test because that test reruns every probe.
I did not trace why that coroutine is abandoned in SQLAlchemy's source.

## Pitfalls

> [!warning] Using the vocabulary of the wrong layer
> Trigger: an incident review says "the retry was idempotent" about a `POST` that the server never deduplicated.
> Symptom: duplicate side effects after a timeout, because `POST` is not idempotent in HTTP terms (RFC 9110 Section 9.2.2) and only an `Idempotency-Key` implementation makes it so.
> Fix: name the layer in the sentence ("the method is not idempotent; the endpoint is deduplicated by key") and record which layer enforces it.

> [!warning] `ASGITransport` does not run lifespan
> Trigger: a FastAPI test with `httpx.AsyncClient(transport=httpx.ASGITransport(app=app))` for an app that opens a database pool in its lifespan.
> Symptom: the probe `scope` records `scope_types == ["http"]` and `lifespan_ran` false, so startup code never ran and the endpoint fails on a missing resource.
> Fix: wrap the app in `asgi_lifespan.LifespanManager` (pinned in this workspace as `asgi-lifespan` 2.1.0) so startup and shutdown events are sent.

> [!warning] Lazy loading inside an async session
> Trigger: reading a relationship attribute that was not eager-loaded, or reading any attribute after a commit with the default `expire_on_commit`.
> Symptom: `StatementError` wrapping `MissingGreenlet` (code `xd2s`) in SQLAlchemy 2.1.8, often with an unawaited-coroutine `RuntimeWarning`, as captured above.
> Fix: load what the response needs with `selectinload`, set `expire_on_commit=False` on `async_sessionmaker`, or use `raiseload` in tests to find the access.

> [!warning] `alg: none` and unpinned verification
> Trigger: a verifier that reads the algorithm from the token header.
> Symptom: a forged unsigned token is accepted; the probe `alg none` shows PyJWT refusing it only because `algorithms=["HS256"]` was passed.
> Fix: pin the allowed algorithms per key, as RFC 8725 Section 3.1 requires verifiers to do, and never decode with `verify_signature` off on an authorization path.

> [!warning] HTTP/2 Rapid Reset
> Trigger: a client that opens streams and cancels them with `RST_STREAM` at a high rate.
> Symptom: server resource consumption; the NVD description of CVE-2023-44487 says request cancellation "can reset many streams quickly, as exploited in the wild in August through October 2023".
> Fix: rate-limit stream resets per connection and close abusive connections with `GOAWAY`; the denial-of-service considerations are in RFC 9113 Section 10.5.

> [!warning] Treating CORS as authorization
> Trigger: a team "secures" an internal API by restricting `Access-Control-Allow-Origin`.
> Symptom: `curl`, a server-side script, or a simple cross-site `POST` still reaches the endpoint, because CORS only governs whether a browser lets a page read the response.
> Fix: authenticate and authorize on the server for every request; use CORS only to widen what browsers may read.

> [!warning] Wildcard origin with credentials
> Trigger: `Access-Control-Allow-Origin: *` on an endpoint that the page calls with credentials included.
> Symptom: the browser rejects the response, because the CORS check only returns success for `*` when the credentials mode is not `include`.
> Fix: echo the exact allowed origin, add `Vary: Origin`, and keep an allow-list; Starlette's preflight responses carry `Vary: Origin, Access-Control-Request-Method, Access-Control-Request-Headers, Access-Control-Request-Private-Network` (starlette 1.10.0 starlette/middleware/cors.py, `CORSMiddleware.__init__`), which the lab's `preflight` probe does not assert.

## Security and robustness

- Threat model for the vocabulary itself: a misunderstood term becomes a vulnerability when it sits in a security control, so treat `401` versus `403` handling, token validation, and trust of `Forwarded` fields as places where the exact definition is the control.
- Framing terms are security terms: `Content-Length`, `Transfer-Encoding`, and chunk extensions are where request smuggling and response splitting live (RFC 9112 Section 11.1, Section 11.2), so a proxy that forwards both framing fields must remove `Content-Length` first (RFC 9112 Section 6.3).
- Authorization terms map to OWASP API Security Top 10 2023: BOLA is API1, Broken Authentication is API2, BOPLA is API3, Unrestricted Resource Consumption is API4, BFLA is API5, Unrestricted Access to Sensitive Business Flows is API6, SSRF is API7, Security Misconfiguration is API8, Improper Inventory Management is API9, and Unsafe Consumption of APIs is API10 (OWASP page fetched 2026-11-29).
- Input validation edge cases that the glossary terms hide: lax coercion accepts `"1"` for an `int`, so a signature or hash computed over the raw string and the parsed value can disagree; use strict mode or `extra="forbid"` at trust boundaries, as the probe `strict mode` shows.
- Token terms: validate `iss`, `aud`, `exp`, and the algorithm, and use explicit typing so a token minted for one purpose is not accepted for another (RFC 8725 Section 3.8, Section 3.9, Section 3.11).
- OAuth profile: implicit and password grants should not be used (RFC 9700 Section 2.1.2, Section 2.4), PKCE with `S256` is the default for code flows (RFC 7636 Section 4.2), and sender-constrained tokens reduce the value of theft (RFC 9449).
- Early data: any 0-RTT request may be replayed, so non-idempotent requests must not be processed from early data without an anti-replay control (RFC 8446 Section 8).
- Defense in depth: validate at the edge (size, header count, method allow-list), at the schema (Pydantic), at authorization (object-level check per request), and in the data layer (parameterized queries, least-privilege roles).
- Robustness: cap request and header sizes (`431`, `413`), set deadlines, bound the thread pool and connection pool, and shed load before queues grow.

## The principal's view

A glossary is an organizational control, not a reference nicety.
The decision a staff-plus engineer makes is to pin the team's vocabulary to specifications and to make a short list of terms non-negotiable in design reviews: the method properties, the cache directives, the status codes the platform uses for each error class, and the delivery guarantees each queue offers.
The trade-off is rigidity versus speed: a strict vocabulary slows an urgent design review and removes whole classes of "we meant different things" incidents.
Decide which terms go in the platform's lint rules (for example, an API linter that rejects a `GET` with a body or a `POST` without an idempotency strategy) and which stay in review.
Keep the executable part small and honest: only entries that assert behavior of a pinned library earn a probe, and each probe is a tripwire for an upgrade, because the numbers (pool sizes, thread limits, defaults) are the ones that change between releases.
Choose a different tool when the question is not vocabulary: use the sibling reference notes for tables, the OpenAPI note for contract syntax, and the capstones for architecture.
A glossary cannot replace the specification; when two terms collide in an incident, go to the RFC section, not to this table.

## Interview questions

> [!question] L5: What is the difference between a safe and an idempotent method, and why does a retry layer care?
>
> > [!success]- Answer
> > A safe method is defined as essentially read-only; an idempotent method has the same intended effect when repeated (RFC 9110 Section 9.2.1, Section 9.2.2).
> > `GET`, `HEAD`, `OPTIONS`, and `TRACE` are safe; `PUT` and `DELETE` are idempotent but not safe; `POST` is neither.
> > A client or proxy may automatically retry an idempotent request after a connection failure, but must not blindly retry a `POST`.
> >
> > Follow-up: How do you make a `POST` retry-safe?

> [!question] L5: What does a client learn from a `401` on one endpoint and a `403` on another?
>
> > [!success]- Answer
> > `401` says the request lacks valid credentials and the response carries a `WWW-Authenticate` challenge (RFC 9110 Section 15.5.2).
> > `403` says the server understood the request and refuses it; credentials were processed and the answer is no (RFC 9110 Section 15.5.4).
> > Returning `404` instead of `403` to hide the existence of an object is a deliberate choice, not a protocol rule.
> >
> > Follow-up: When is `404` the better answer for an unauthorized object?

> [!question] L5: Why does a FastAPI validation failure return `422` rather than `400`?
>
> > [!success]- Answer
> > FastAPI maps `RequestValidationError` to `422 Unprocessable Content`, meaning the content parsed but is semantically invalid (RFC 9110 Section 15.5.21).
> > The `detail` list has `type`, `loc`, `msg`, and `input` per error, as the probe `unprocessable content` observed with `loc` `["path", "n"]`.
> > Malformed JSON is a different failure and is reported by the body parser.
> >
> > Follow-up: How would you change the shape to RFC 9457 Problem Details?

> [!question] L6: Predict the output.
>
> ```python
> from pydantic import BaseModel, ConfigDict, ValidationError
>
> class M(BaseModel):
>     model_config = ConfigDict(extra="forbid")
>     n: int
>
> print(M(n="1").n)
> try:
>     M.model_validate({"n": "1"}, strict=True)
> except ValidationError as exc:
>     print(exc.errors()[0]["type"])
> try:
>     M.model_validate({"n": 1, "x": 2})
> except ValidationError as exc:
>     print(exc.errors()[0]["type"], exc.errors()[0]["loc"])
> ```
>
> > [!success]- Answer
> > It prints `1`, then `int_type`, then `extra_forbidden ('x',)`.
> > Lax mode coerces the string `"1"`, strict mode refuses it, and `extra="forbid"` rejects the unknown key `x`; this matches the probe `strict mode` on pydantic 2.14.3.
> > I ran this exact snippet on CPython 3.14.6 with pydantic 2.14.3 and it printed those three lines.
> >
> > Follow-up: What changes if `extra` is left at its default?

> [!question] L6: How do `no-cache` and `no-store` differ, and which do you use for a response with personal data?
>
> > [!success]- Answer
> > `no-cache` lets a cache store the response but requires revalidation before reuse; `no-store` forbids storing any part of it (RFC 9111 Section 5.2.2.4, Section 5.2.2.5).
> > For personal data in a shared-cache path, use `no-store`, and `private` where only the user's own cache may keep it (RFC 9111 Section 5.2.2.7).
> > `no-cache` still leaves a copy on disk or in a CDN, which may matter for a regulated response.
> >
> > Follow-up: What does `Vary: Authorization` do to a shared cache's hit rate?

> [!question] L6: Debug this API: a page on `https://app.example` calls `https://api.example/items` with `fetch(..., {credentials: "include"})` and the browser blocks the response although `curl` works and the server sends `Access-Control-Allow-Origin: *`, so why and what is the fix?
>
> > [!success]- Answer
> > The Fetch CORS check returns success for `*` only when the request's credentials mode is not "include", so a credentialed request needs the exact origin echoed.
> > The server must send `Access-Control-Allow-Origin: https://app.example`, `Access-Control-Allow-Credentials: true`, and `Vary: Origin`, and answer the preflight (an `OPTIONS` with `Origin` and `Access-Control-Request-Method`) with `200`.
> > `curl` works because CORS is enforced by the browser, not by the server.
> >
> > Follow-up: Why is reflecting any `Origin` value back, with credentials, a vulnerability?

> [!question] L6: Why does an `async` endpoint using SQLAlchemy 2.1 raise `MissingGreenlet` in production but not in unit tests?
>
> > [!success]- Answer
> > A relationship or an expired attribute was accessed outside a greenlet context, which triggers an implicit lazy load that cannot await I/O; in 2.1.8 it surfaces as `StatementError` wrapping `MissingGreenlet`.
> > Tests often pass because objects are created in memory and never expired, or because a fixture sets `expire_on_commit=False` that production does not.
> > Fix with `selectinload`, align the session factory, and add `raiseload` in tests.
> >
> > Follow-up: Why is `joinedload` a worse default than `selectinload` for collections?

> [!question] L7+: Two services disagree about where a request ends and an attacker receives another user's response, so what is the attack class, the RFC rule, and two defenses?
>
> > [!success]- Answer
> > This is HTTP request smuggling, a parser disagreement over framing (RFC 9112 Section 11.2).
> > RFC 9112 Section 6.3 says `Transfer-Encoding` overrides `Content-Length`, that such a message ought to be handled as an error, and that a forwarding intermediary must first remove `Content-Length`.
> > Defenses: reject any request with both fields at the edge, and use HTTP/2 or HTTP/3 end to end so no HTTP/1.1 downgrade exists; `h11` 0.16.0 accepts both and chooses chunked, as the probe `request smuggling` shows.
> >
> > Follow-up: Why does an HTTP/2-to-HTTP/1.1 downgrade at the proxy reintroduce the risk?

> [!question] L7+: Show that GCRA and a token bucket make the same decisions and say what you would store in Redis.
>
> > [!success]- Answer
> > A token bucket tracks credit that refills at a steady rate up to a burst cap; GCRA tracks one value, the theoretical arrival time (TAT), and admits a request when `TAT - now` is at most `(burst - 1) * interval`, then sets `TAT = max(TAT, now) + interval`.
> > The lab runs both on 2,000 pseudo-random arrivals with integer nanosecond arithmetic and asserts identical decisions.
> > In Redis, store only the TAT per key and do the compare and set atomically in one Lua script, so there is no read-modify-write race and one key per client.
> >
> > Follow-up: What breaks if two application servers use unsynchronized clocks to compute `now`?

> [!question] L7+: Is exactly-once delivery achievable, and how would you design the effectively-once alternative for a `POST /payments` endpoint?
>
> > [!success]- Answer
> > Over a network that can lose acknowledgments, a sender cannot know whether a message was processed, so delivery is at-most-once or at-least-once; exactly-once is at-least-once delivery plus a deduplicating, idempotent consumer.
> > For `POST /payments`, require an `Idempotency-Key`, store the key with the request fingerprint and the response in the same transaction as the payment row, and on a repeat return the stored response; a repeat with a different fingerprint is an error.
> > Pair it with the outbox pattern so the event publish is also at-least-once with a deduplicating consumer.
> >
> > Follow-up: What happens when the key row exists but the first request is still in flight?

## Related

Prerequisites: [[Numbers-Every-API-Engineer-Should-Know-Latencies-Limits-and-Throughput]]

Next: [[API-Engineering-Study-Plans-and-Reading-Paths-by-Role-and-Level]]

See also: [[HTTP-Methods-Status-Codes-and-Headers-Complete-Reference-RFC-9110-to-RFC-10008]], [[Google-AIP-Microsoft-Zalando-and-Stripe-Guidelines-Cross-Reference-Matrix]], [[OpenAPI-3-0-vs-3-1-vs-3-2-and-JSON-Schema-2020-12-Syntax-Reference]], [[Pydantic-v2-ConfigDict-Validators-Serializers-and-Types-Cheat-Sheet]], [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]], [[SQLAlchemy-2-x-Async-Query-Loading-Locking-and-Pool-Reference]], [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]]

- Lab: `labs/tests/f27_reference/test_api_engineering_glossary.py`

## Further reading

- [RFC 9110 HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.html): the owner of resource, representation, method, status, and field terms.
- [RFC 9111 HTTP Caching](https://www.rfc-editor.org/rfc/rfc9111.html): freshness, validation, `Cache-Control` directives, and cache poisoning.
- [RFC 9112 HTTP/1.1](https://www.rfc-editor.org/rfc/rfc9112.html): message framing, chunked coding, and the smuggling and splitting sections.
- [RFC 9113 HTTP/2](https://www.rfc-editor.org/rfc/rfc9113.html): streams, frames, flow control, and denial-of-service considerations.
- [RFC 9114 HTTP/3](https://www.rfc-editor.org/rfc/rfc9114.html): HTTP semantics over QUIC streams.
- [RFC 9457 Problem Details for HTTP APIs](https://www.rfc-editor.org/rfc/rfc9457.html): the standard error body.
- [RFC 6585 Additional HTTP Status Codes](https://www.rfc-editor.org/rfc/rfc6585.html): `428`, `429`, `431`, and `511`.
- [RFC 6749 OAuth 2.0](https://www.rfc-editor.org/rfc/rfc6749.html): roles, grants, and the original security considerations.
- [RFC 7636 PKCE](https://www.rfc-editor.org/rfc/rfc7636.html): the code verifier and challenge.
- [RFC 9700 OAuth 2.0 Security Best Current Practice](https://www.rfc-editor.org/rfc/rfc9700.html): which grants to drop and which attacks to expect.
- [RFC 8725 JWT Best Current Practices](https://www.rfc-editor.org/rfc/rfc8725.html): algorithm pinning, audience, and typing.
- [RFC 9449 DPoP](https://www.rfc-editor.org/rfc/rfc9449.html): sender-constrained access tokens.
- [RFC 6454 The Web Origin Concept](https://www.rfc-editor.org/rfc/rfc6454.html): the definition of origin.
- [RFC 8446 TLS 1.3](https://www.rfc-editor.org/rfc/rfc8446.html): handshake and 0-RTT anti-replay.
- [Fetch Standard](https://fetch.spec.whatwg.org/): the normative CORS algorithms.
- [OWASP API Security Top 10 2023](https://owasp.org/API-Security/editions/2023/en/0x11-t10/): the risk names used above.
- [Fielding dissertation, Chapter 5](https://ics.uci.edu/~fielding/pubs/dissertation/rest_arch_style.htm): the source of the REST constraints.
- [NVD record for CVE-2023-44487](https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2023-44487): the Rapid Reset record.
- [HTML Standard, browsers](https://html.spec.whatwg.org/multipage/browsers.html): the definitions of origin, site, and same-site that RFC 6454 does not give.
- [ASGI HTTP and WebSocket specification](https://asgi.readthedocs.io/en/latest/specs/www.html): the `scope` and event dictionaries behind the runtime terms.
- [RFC 5789 PATCH](https://www.rfc-editor.org/rfc/rfc5789.html) and [RFC 7396 JSON Merge Patch](https://www.rfc-editor.org/rfc/rfc7396.html): why `PATCH` is not idempotent by definition and what merge patch cannot express.
- [RFC 8594 Sunset](https://www.rfc-editor.org/rfc/rfc8594.html) and [RFC 9745 Deprecation](https://www.rfc-editor.org/rfc/rfc9745.html): the two lifecycle response fields.
- [Idempotency-Key header Internet-Draft](https://www.ietf.org/archive/id/draft-ietf-httpapi-idempotency-key-header-09.txt): the in-progress standard for retry deduplication, still a draft as of 2026-11-21.
- [Google SRE book, Service Level Objectives](https://sre.google/sre-book/service-level-objectives/): the origin of the SLI, SLO, and error budget vocabulary.
