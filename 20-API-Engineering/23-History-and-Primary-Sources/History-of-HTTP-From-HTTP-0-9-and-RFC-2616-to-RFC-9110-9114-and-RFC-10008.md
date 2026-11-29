---
type: paper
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
  - "https://www.rfc-editor.org/rfc/rfc10008.html"
  - "https://www.rfc-editor.org/rfc/rfc7230.html"
  - "https://www.rfc-editor.org/rfc/rfc2616.html"
  - "https://www.rfc-editor.org/rfc/rfc1945.html"
  - "https://www.rfc-editor.org/rfc/rfc7540.html"
  - "https://www.rfc-editor.org/rfc/rfc7541.html"
  - "https://www.rfc-editor.org/rfc/rfc9000.html"
  - "https://www.rfc-editor.org/rfc/rfc9204.html"
  - "https://www.w3.org/Protocols/HTTP/AsImplemented.html"
  - "https://www.rfc-editor.org/rfc/rfc2068.html"
  - "https://www.rfc-editor.org/info/rfc2616"
  - "https://www.rfc-editor.org/rfc/rfc9218.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2005-2090"
  - "https://nvd.nist.gov/vuln/detail/CVE-2021-22959"
  - "https://nvd.nist.gov/vuln/detail/CVE-2023-44487"
  - "https://www.cgisecurity.com/lib/HTTP-Request-Smuggling.pdf"
  - "https://portswigger.net/research/http2"
  - "https://blog.cloudflare.com/technical-breakdown-http2-rapid-reset-ddos-attack/"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://fetch.spec.whatwg.org/"
  - "https://httpd.apache.org/docs/2.4/mod/core.html#limitrequestfieldsize"
  - "https://nginx.org/en/docs/http/ngx_http_core_module.html#large_client_header_buffers"
  - "https://www.rfc-editor.org/rfc/rfc9651.html"
  - "https://www.rfc-editor.org/rfc/rfc2616.json"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2023-44487"
---

# Thirty-Five Years of HTTP: From Tim Berners-Lee's 1991 HTTP/0.9 and RFC 1945/2616 to RFC 7230-7235, the 2022 RFC 9110-9114 Core Reorganization, and RFC 10008 (2026)

> [!summary] Claim
> Across thirty-five years of standards evolution, HTTP matured from a raw one-line ASCII document transfer protocol into an abstract, transport-independent semantic contract whose separation of semantics (RFC 9110) from transport framing (RFC 9112, RFC 9113, RFC 9114) culminated in RFC 10008, reconciling the long-standing divide between safe, cacheable queries and payload-bearing requests.

Part of [History and Primary Sources](README.md) in [API Engineering](../README.md).

## TL;DR

- The fundamental architecture of HTTP evolved from transport-coupled ASCII stream framing into an abstract semantic state machine (RFC 9110 STD 97) cleanly separated from wire bindings: HTTP/1.1 text framing over TCP (RFC 9112 STD 99), binary multiplexed framing over TCP (RFC 9113), and QUIC streams (RFC 9114).
- The contract rule established in RFC 9110 Section 9 dictates that request methods are classified strictly by safety, idempotency, and cacheability, completely decoupled from underlying wire serialization.
- The most dangerous operational trap across HTTP generations is message boundary ambiguity between multi-tier intermediaries, where discrepancy between `Content-Length` and `Transfer-Encoding: chunked` creates HTTP request smuggling vulnerabilities (CVE-2005-2090 in Tomcat, CVE-2021-22959 in llhttp).
- Portability (as of 2026-11): the lab passes on CPython 3.14.6, and `QUERY` reaches application code because ASGI carries the method as a plain string in `scope["method"]` and `h11 0.16.0` accepts any `token` as a method; the rest of the CPython matrix was not rerun.
- Do not use custom pseudo-RPC verbs or payload-less `GET` mutations when standardized semantic contracts exist; adopt RFC 10008 `QUERY` whenever complex filtering or privacy considerations preclude URI query encoding.

## Mental model

```mermaid
flowchart TD
    subgraph S1991["1991: The Raw Stream Era"]
        H09["HTTP/0.9<br/>Single-line ASCII<br/>GET /path<br/>No headers, connection close = EOF"]
    end

    subgraph S1996_1999["1996-1999: The Monolithic Era"]
        H10["RFC 1945 HTTP/1.0 (1996)<br/>Status line, RFC 822 headers<br/>Content-Length, close per request"]
        H11_Mono["RFC 2616 HTTP/1.1 (1999)<br/>Mandatory Host header, persistent TCP<br/>Chunked encoding, ETags, pipelining"]
    end

    subgraph S2014_2015["2014-2015: Modularization & Multiplexing"]
        H11_Bis["RFC 7230-7235 HTTP/1.1 Bis (2014)<br/>Six modular RFCs, obs-fold rejected<br/>TE overrides CL codified, pipelining still optional"]
        H2["RFC 7540 HTTP/2 (2015)<br/>Binary framing layer, multiplexed streams<br/>HPACK (RFC 7541), pseudo-headers"]
    end

    subgraph S2022["2022: The Great Semantic Decoupling"]
        RFC9110["RFC 9110 (STD 97) HTTP Semantics<br/>Universal protocol abstraction<br/>Safe, Idempotent, Cacheable invariants<br/>HTTP Fields: headers vs trailers"]
        RFC9111["RFC 9111 (STD 98)<br/>HTTP Caching"]
        RFC9112["RFC 9112 (STD 99)<br/>HTTP/1.1 TCP Wire"]
        RFC9113["RFC 9113<br/>HTTP/2 TCP Wire"]
        RFC9114["RFC 9114<br/>HTTP/3 QUIC Wire"]
    end

    subgraph S2026["2026: Safe Payload Retrieval"]
        RFC10008["RFC 10008 (June 2026)<br/>The HTTP QUERY Method<br/>Safe, Idempotent, Cacheable<br/>Carries request body, Accept-Query"]
    end

    H09 --> H10
    H10 --> H11_Mono
    H11_Mono --> H11_Bis
    H11_Mono --> H2
    H11_Bis --> RFC9110
    H11_Bis --> RFC9111
    H11_Bis --> RFC9112
    H2 --> RFC9113
    H2 --> RFC9114
    RFC9110 -.-> RFC9112
    RFC9110 -.-> RFC9113
    RFC9110 -.-> RFC9114
    RFC9110 ==> RFC10008
```

The diagram traces thirty-five years of protocol evolution along two distinct axes: wire serialization efficiency and semantic abstraction purity.
The early web (HTTP/0.9 and RFC 1945 HTTP/1.0) coupled the transmission mechanism directly to a single TCP socket lifecycle, terminating responses by closing the underlying transport connection.
RFC 2616 established persistent connections and virtual hosting via the mandatory `Host` header, but conflated transport routing, caching, authentication, and application semantics within a single 176-page monolithic document (rfc-editor.org metadata).
The RFC 7230-7235 modularization in 2014 resolved ambiguities in message parsing and request smuggling, while HTTP/2 (RFC 7540) introduced binary framing and stream multiplexing to overcome the application-layer head-of-line blocking of HTTP/1.1 pipelining (RFC 9113 Section 1).
The definitive turning point arrived in June 2022 with the RFC 9110-9114 core reorganization, which elevated HTTP Semantics (RFC 9110 STD 97) to an independent layer, enabling identical semantic behavior across HTTP/1.1 text framing (RFC 9112), HTTP/2 binary multiplexing (RFC 9113), and HTTP/3 over QUIC streams (RFC 9114).
In June 2026, RFC 10008 completed this semantic progression by formalizing the `QUERY` method and `Accept-Query` header, providing a standards-track solution for safe, idempotent, cacheable data retrieval with arbitrary request payloads.

## How it works

### 1. HTTP/0.9 (1991): The Original Minimalist Hypertext Transfer Protocol

In 1991, Tim Berners-Lee wrote the original HTTP specification, preserved by the W3C as "The Original HTTP as defined in 1991" (`https://www.w3.org/Protocols/HTTP/AsImplemented.html`), which calls it HTTP 0.9 and a subset of the full protocol as implemented in the prototype WWW software.
The client made a TCP connection to the port in the address (80 if none was given) and sent a single ASCII line terminated by CR LF; the document adds that "a well-behaved server will not require the carriage return character":

```http
GET /hypertext/WWW/TheProject.html\r\n
```

Key wire characteristics of HTTP/0.9:
- The request was the word `GET`, a space, and the document address; no other methods existed.
- The request line carried no protocol version and no header fields; further words on the line "MUST either be ignored, or else treated according to the full HTTP spec".
- The response was an HTML byte stream with no status line, no headers, and no metadata; "the message is terminated by the closing of the connection by the server".
- Errors were human-readable HTML, and "there is no way to distinguish an error response from a satisfactory response except for the content of the text".
- The page already states that "requests are idempotent" and that the server "need not store any information about the request after disconnection".

### 2. HTTP/1.0 (RFC 1945, May 1996): Status Lines, RFC 822 Headers, and Content Typing

As the World Wide Web expanded beyond static ASCII text, diverse media types and operational diagnostics became essential.
Published as Informational RFC 1945 in May 1996 by Tim Berners-Lee, Roy Fielding, and Henrik Frystyk Nielsen, HTTP/1.0 documented "common usage" of a protocol the abstract says had been in use since 1990.

HTTP/1.0 introduced the formal tripartite structure of HTTP communications:
1. Request-Line: `Method SP Request-URI SP HTTP-Version CRLF` (RFC 1945 Section 5.1).
2. Status-Line: `HTTP-Version SP Status-Code SP Reason-Phrase CRLF` (RFC 1945 Section 6.1).
3. MIME-like Headers: Field name, colon, and field value terminated by CRLF, following the RFC 822 field format (RFC 1945 Section 4.2).

HTTP/1.0 defined methods `GET`, `HEAD`, and `POST` (RFC 1945 Section 8), while listing `PUT`, `DELETE`, `LINK`, and `UNLINK` as additional methods in Appendix D.1.
It introduced content typing (`Content-Type: text/html`, RFC 1945 Section 10.5) and message length delimitation (`Content-Length: 3495`, the example in RFC 1945 Section 10.4).
However, HTTP/1.0 retained a fatal performance bottleneck: by default, each request required a fresh TCP three-way handshake (`SYN`, `SYN-ACK`, `ACK`) and closed the connection upon transmission.
Experimental HTTP/1.0 keep-alive via `Connection: Keep-Alive` was faulty: RFC 2068 Section 19.7.1 records that a proxy which did not understand `Connection` forwarded it to the next inbound server, which held the connection open and left the HTTP/1.0 proxy hung waiting for the close.

### 3. HTTP/1.1 (RFC 2068 in 1997, RFC 2616 in June 1999): The Monolithic Standard

RFC 2068 (January 1997) and its successor RFC 2616 (Draft Standard, June 1999) transformed the web into an enterprise application platform.
Authored by Roy Fielding, Jim Gettys, Jeffrey Mogul, Henrik Frystyk Nielsen, Larry Masinter, Paul Leach, and Tim Berners-Lee, RFC 2616 standardized core capabilities:

- **Mandatory Virtual Hosting (`Host` Header)**: RFC 2616 Section 14.23 made the `Host` request header mandatory for all HTTP/1.1 requests, and RFC 9112 Section 3.2 carries the rule today.
  Prior to this, a web server hosting multiple domains on a single IP address could not distinguish which domain the client intended to reach, exhausting IPv4 space.
  RFC 2616 Section 14.23 mandated that servers MUST reject any HTTP/1.1 request lacking a `Host` header with status code `400 Bad Request`; RFC 9112 Section 3.2 extends that to more than one `Host` field line or an invalid value.

- **Persistent Connections by Default**: RFC 2616 Section 8.1 inverted the connection model.
  TCP connections remained open across multiple serial requests unless explicitly terminated with `Connection: close`.

- **Chunked Transfer Coding**: RFC 2616 Section 3.6.1 defined `Transfer-Encoding: chunked`.
  For dynamically generated content whose length could not be precalculated, servers no longer needed to buffer the entire response in memory to compute `Content-Length` or close the connection to indicate completion.
  The sender transmits a sequence of chunks, each beginning with the chunk size in hexadecimal, followed by CRLF, the chunk payload, and CRLF:

```text
HTTP/1.1 200 OK\r\n
Transfer-Encoding: chunked\r\n
\r\n
1A\r\n
abcdefghijklmnopqrstuvwxyz\r\n
10\r\n
0123456789abcdef\r\n
0\r\n
\r\n
```

- **Pipelining and Head-of-Line Blocking**: RFC 2616 Section 8.1.2.2 permitted clients to send multiple requests on a persistent connection without waiting for individual responses.
  However, RFC 2616 strictly required the server to return responses in the exact chronological order the requests were received.
  If request 1 triggered an expensive SQL query taking 5 seconds, and requests 2, 3, and 4 were static assets taking 2 milliseconds, requests 2, 3, and 4 were blocked behind request 1.
  RFC 9113 Section 1 summarizes the result: pipelining "only partially addressed request concurrency and still suffers from application-layer head-of-line blocking", so clients opened multiple connections instead; RFC 9112 Section 9.3.2 still only says a client MAY pipeline.

- **Entity Tags (ETags) and Cache Validation**: RFC 2616 Sections 13.3.3, 14.19, and 14.24 to 14.26 introduced strong and weak entity validators (`ETag: "v1-abc"` vs `ETag: W/"v1-abc"`) and conditional headers (`If-Match`, `If-None-Match`, `If-Modified-Since`), enabling fine-grained cache revalidation without retransmitting unchanged data.

### 4. HTTP/1.1 Bis (RFC 7230-7235, June 2014): Modularization and Rigorous Hardening

By 2007, RFC 2616 was widely recognized as overly dense, ambiguous, and contradictory.
Different software vendors interpreted edge cases differently, creating severe security vulnerabilities.
Edited by Roy Fielding and Julian Reschke, with Mark Nottingham as Working Group Chair (RFC 7230 Section 10), the IETF HTTPbis Working Group spent seven years revising the standard, publishing RFC 7230 through RFC 7235 in June 2014:

1. **RFC 7230**: Message Syntax and Routing (ABNF grammar, message parsing, connection management, request smuggling rules).
2. **RFC 7231**: Semantics and Content (methods, status codes, representations, content negotiation).
3. **RFC 7232**: Conditional Requests (preconditions, validators, evaluation precedence).
4. **RFC 7233**: Range Requests (byte ranges, `206 Partial Content`, `416 Range Not Satisfiable`).
5. **RFC 7234**: Caching (cache architecture, freshness lifetimes, validation, invalidation).
6. **RFC 7235**: Authentication (challenge-response framework, `WWW-Authenticate`, `Authorization`).

Critical technical corrections in RFC 7230:
- **Obsolete Line Folding (`obs-fold`) Deprecation**: RFC 2616 permitted header field values to span multiple lines if continued with space or horizontal tab (RFC 822 style).
  RFC 7230 Section 3.2.4 deprecated line folding outside the `message/http` media type, requiring a server that receives `obs-fold` in a request either to reject it with `400 Bad Request` or to replace each `obs-fold` with one or more SP octets before interpreting the value; RFC 9112 Section 5.2 keeps the same rule.
- **Smuggling Prevention**: RFC 7230 Section 3.3.3 (item 3) codified precedence: if a message has both `Transfer-Encoding` and `Content-Length`, "the Transfer-Encoding overrides the Content-Length", the message "ought to be handled as an error", and a sender MUST remove `Content-Length` before forwarding.
  RFC 9112 Section 6.1 tightened this: a server MAY reject such a request or process it by `Transfer-Encoding` alone, and "regardless, the server MUST close the connection after responding".

### 5. HTTP/2 (RFC 7540, May 2015) and HPACK (RFC 7541): Binary Framing and Multiplexing

Originating from Google's experimental SPDY protocol, RFC 7540 (authored by Mike Belshe, Roberto Peon, and Martin Thomson) replaced ASCII text stream framing with a binary framing layer over a single persistent TCP connection.

The HTTP/2 binary framing layer divides communications into discrete, numbered streams:
- Every frame begins with a fixed 9-octet header (RFC 7540 Section 4.1 / RFC 9113 Section 4.1):
  - Length: 24 bits (unsigned integer specifying payload length, max default 16,384 octets).
  - Type: 8 bits (e.g., `0x00` DATA, `0x01` HEADERS, `0x02` PRIORITY, `0x03` RST_STREAM, `0x04` SETTINGS, `0x06` PING, `0x07` GOAWAY, `0x08` WINDOW_UPDATE).
  - Flags: 8 bits (boolean flags specific to the frame type, e.g., `END_STREAM` `0x01`, `END_HEADERS` `0x04`).
  - Reserved: 1 bit (MUST remain unset when sending and MUST be ignored when receiving).
  - Stream Identifier: 31 bits (unsigned integer identifying the stream; client-initiated streams are odd-numbered, server-initiated streams are even-numbered, stream 0 is reserved for connection-level control).

```text
+-----------------------------------------------+
|                 Length (24)                   |
+---------------+---------------+---------------+
|   Type (8)    |   Flags (8)   |
+-+-------------+---------------+-------------------------------+
|R|                     Stream Identifier (31)                  |
+=+=============================================================+
|                   Frame Payload (0...)                      ...
+---------------------------------------------------------------+
```

Key architectural advancements in HTTP/2:
- **True Application-Level Multiplexing**: Multiple bidirectional streams interleave frames across a single TCP connection, eliminating HTTP/1.1 application head-of-line blocking.
- **Pseudo-Header Fields**: Replaced the ASCII request-line with pseudo-headers beginning with a colon: `:method`, `:scheme`, `:authority`, `:path`, and `:status` for responses.
- **HPACK Header Compression (RFC 7541)**: Eliminates redundant header overhead by maintaining a static table of 61 predefined entries (RFC 7541 Appendix A, for example index 2 `:method: GET` and index 31 `content-type` with an empty value), a FIFO dynamic table updated during the connection lifetime, and a static Huffman code (Appendix B).

### 6. The 2022 Core Reorganization: RFC 9110 to RFC 9114

In June 2022, the IETF completed the most ambitious architectural reorganization in HTTP history, publishing RFC 9110 through RFC 9114.
The primary insight was that the definition of HTTP as a protocol had become fragmented and conflated with its underlying transport mechanisms.
HTTP Semantics was extracted into an independent, unified standard valid across all transport wire formats:

- **RFC 9110 (STD 97) HTTP Semantics**:
  Obsoletes RFC 2818, RFC 7230 (semantics portions), RFC 7231, RFC 7232, RFC 7233, RFC 7235, RFC 7538, RFC 7615, and RFC 7694.
  Defines the universal protocol concepts: Resources, Representations, Methods, Status Codes, HTTP Field Syntax, Content Negotiation, Conditional Requests, and Authentication.
  Uses "fields" as the generic term for name/value metadata "sent and received within the header and trailer sections of messages" (RFC 9110 Section 5), with header fields (Section 6.3) and trailer fields (Section 6.5) as the two placements.
  Defines the invariant method matrix:
  - Safe Methods (RFC 9110 Section 9.2.1): `GET`, `HEAD`, `OPTIONS`, `TRACE` (read-only, no server state mutation requested).
  - Idempotent Methods (RFC 9110 Section 9.2.2): `GET`, `HEAD`, `PUT`, `DELETE`, `OPTIONS`, `TRACE` (multiple identical requests have the same intended effect as a single request).
  - Cacheable Methods (RFC 9110 Section 9.2.3): `GET`, `HEAD`, and `POST`; a `POST` response is cacheable only with explicit freshness and a `Content-Location` equal to the target URI, and only satisfies a later `GET` or `HEAD` (RFC 9110 Section 9.3.3).

- **RFC 9111 (STD 98) HTTP Caching**:
  Obsoletes RFC 7234.
  Standardizes caching architectures, cache key generation, freshness lifetimes, and revalidation rules across HTTP/1.1, HTTP/2, and HTTP/3.

- **RFC 9112 (STD 99) HTTP/1.1**:
  Obsoletes RFC 7230 wire framing rules.
  Focuses exclusively on serializing RFC 9110 semantics over TCP streams using ASCII request/status lines and chunked transfer coding.

- **RFC 9113 HTTP/2**:
  Obsoletes RFC 7540 and RFC 8740.
  Deprecates the RFC 7540 priority signaling, which "was not widely adopted" (RFC 9113 Section 5.3.2), and encourages an alternative such as the RFC 9218 Extensible Prioritization Scheme (`priority: u=5, i`).
  Hardens HTTP/2 to HTTP/1.1 translation: Section 8.2.1 requires minimal field validation (no NUL, LF, or CR in values) because unvalidated fields "can be exploited for request smuggling attacks", Section 8.1.1 makes a message whose `content-length` does not equal the DATA frame payload malformed, and Section 8.2.2 forbids connection-specific fields such as `Transfer-Encoding`.

- **RFC 9114 HTTP/3 (HTTP over QUIC)**:
  Defines HTTP semantics mapped over the QUIC transport protocol (RFC 9000).
  While HTTP/2 solved application head-of-line blocking, it remained vulnerable to transport head-of-line blocking: if a single TCP packet dropped on the network, all multiplexed HTTP/2 streams stalled in the operating system socket buffer until the dropped packet was retransmitted.
  HTTP/3 solves this by delegating connection management, congestion control, and loss recovery to QUIC over UDP.
  Each HTTP/3 request runs on its own client-initiated bidirectional QUIC stream (IDs 0, 4, 8, ... per RFC 9000 Section 2.1); a lost packet carrying stream 0 data does not stall delivery on stream 4.
  HTTP/3 replaces HPACK with QPACK (RFC 9204), using dedicated unidirectional encoder and decoder streams to prevent head-of-line blocking in header decompression.

### 7. RFC 10008 (June 2026): The HTTP `QUERY` Method

Until 2026, HTTP lacked a general-purpose method for safe, idempotent retrieval whose query lives in the request content; the registered safe and idempotent alternatives `PROPFIND`, `REPORT`, and `SEARCH` come from WebDAV and use a generic XML request body (RFC 10008 Appendix B).
API designers faced an unacceptable architectural compromise:
- `GET`: Safe, idempotent, and natively cacheable, but according to RFC 9110 Section 9.3.1, content in a `GET` request "has no generally defined semantics" and "might lead some implementations to reject the request and close the connection because of its potential as a request smuggling attack".
  Encoding complex filters into the URI runs into size limits that "often are not known ahead of time" (RFC 10008 Section 1; RFC 9110 Section 4.1 only recommends supporting at least 8000 octets), and URIs "are more likely to be logged than request content".
- `POST`: Supports arbitrary payload bodies, but is semantically non-safe, non-idempotent, and non-cacheable by default.
  A client SHOULD NOT automatically retry a non-idempotent request (RFC 9110 Section 9.2.2), and a cached `POST` response can never satisfy a later `POST` (RFC 9110 Section 9.3.3).

Published as a Standards Track RFC in June 2026 by Julian Reschke (greenbytes), James M. Snell (Cloudflare), and Mike Bishop (Akamai), RFC 10008 resolved this compromise by defining the `QUERY` method and the `Accept-Query` header field:

1. **Semantic Properties (RFC 10008 Section 2)**:
   - Safe: the client "does not request or expect any change to the state of the target resource", though the server may create additional resources for results.
   - Idempotent: `QUERY` requests "can be retried or repeated when needed, for instance, after a connection failure".
   - Cacheable: "The response to a QUERY method is cacheable" (RFC 10008 Section 2.7).
   - Payload Expectation: "The content of the request and its media type define the query."

2. **`Content-Type` and Media Negotiation (RFC 10008 Sections 2 and 2.1)**:
   - Servers MUST fail the request if `Content-Type` is missing or inconsistent with the content (Section 2); a request lacking media type information "needs to fail with a 4xx status code such as 400" (Section 2.1).
   - If the media type is not supported by the resource, `415 Unsupported Media Type` "is appropriate", and the `Accept-Query` response field "can be used" to list supported types.
   - If the declared media type is inconsistent with the content, `400 Bad Request` can be returned, and the server must not sniff a replacement type.
   - If the content is consistent with its type but cannot be processed because of what it asks for (the RFC's example is a syntactically correct SQL query naming a non-existent table), `422 Unprocessable Content` can be used.
   - An unsupported `Accept` response type gets `406 Not Acceptable`.

3. **The `Accept-Query` Header Field (RFC 10008 Section 3)**:
   A resource signals `QUERY` support and its accepted query media ranges with `Accept-Query`, a List Structured Field of Tokens or Strings (RFC 9651) whose value applies to every URI sharing the same path; the third line below is the example from RFC 10008 Section 3, inside a `204` reply shaped like the lab's `OPTIONS` response:
   ```http
   HTTP/1.1 204 No Content\r\n
   Allow: OPTIONS, GET, QUERY\r\n
   Accept-Query: "application/jsonpath", application/sql;charset="UTF-8"\r\n
   \r\n
   ```

4. **Deterministic Cache Key Generation (RFC 10008 Section 2.7)**:
   The primary cache key already contains the method and target URI (RFC 9111 Section 2); for `QUERY` it MUST also incorporate:
   - The request content (Section 6 of RFC 9111).
   - Related metadata (Section 8 of RFC 9110), such as the `Content-Type` media type.
   - Caches MAY first remove semantically insignificant differences (content codings, `+json` normalization), solely for the key; hashing the content is an implementation choice, as in the lab.

5. **Resource Equivalence and Redirection (RFC 10008 Sections 2.2-2.5)**:
   A `2xx` response can carry `Content-Location` naming a resource for the result just produced (Section 2.3), or `Location` naming the "equivalent resource" so a later `GET` repeats the query without resending the content (Section 2.4).
   A `303 See Other` tells the client to fetch the `Location` URI with `GET`, while `301`, `302`, `307`, and `308` keep the method as `QUERY`; the POST-to-GET rewrite exception does not apply (Section 2.5).

## Numbers and limits

The operational boundaries of HTTP framing, header limits, and frame sizes across all protocol generations:

| Protocol Era | Specification | Parameter / Mechanism | Default / Boundary Value | Failure Mode if Exceeded |
|---|---|---|---|---|
| HTTP/0.9 | 1991 CERN Spec | Request line syntax | `GET <path>\r\n` only | Connection closed by server |
| HTTP/1.0 | RFC 1945 (1996) | TCP Connection reuse | 0 requests reused (close per message) | Socket exhaustion (`TIME_WAIT` saturation) |
| HTTP/1.1 | RFC 2616 / RFC 9112 | Recommended minimum URI length | 8,000 octets (RFC 9110 Section 4.1) | `414 URI Too Long` |
| HTTP/1.1 | Apache httpd 2.4 and nginx docs (as of 2026-11) | Max request header field | `LimitRequestFieldSize 8190` (Apache); `large_client_header_buffers 4 8k` (nginx) | `400 Bad Request` (nginx returns `414` for an oversized request line) |
| HTTP/1.1 | RFC 9112 Section 7.1 | Last chunk | `0\r\n` then optional trailers and a final CRLF | Missing terminator: recipient waits (timeout) |
| HTTP/2 | RFC 9113 Section 4.1 | Fixed binary frame header | 9 octets (72 bits) | Frame too small for mandatory data: `FRAME_SIZE_ERROR` (Section 4.2) |
| HTTP/2 | RFC 9113 Section 4.2 | Default max frame payload | 16,384 octets (2^14 bytes) | Connection error `FRAME_SIZE_ERROR` |
| HTTP/2 | RFC 9113 Section 4.2 | Maximum configurable frame payload | 16,777,215 octets (2^24 - 1 bytes) | Advertised value out of range: connection error `PROTOCOL_ERROR` (Section 6.5.2) |
| HTTP/2 | RFC 9113 Section 5.1.1 | Stream identifier space | 31 bits (odd = client, even = server) | Stream exhaustion requires `GOAWAY` |
| HTTP/2 | RFC 9113 Section 6.5.2 | Initial flow control window | 65,535 octets (2^16 - 1 bytes) | Stream stall until `WINDOW_UPDATE` |
| HTTP/2 | RFC 7541 Appendix A | HPACK static table entries | 61 predefined index entries | Index past both tables: decoding error (RFC 7541 Section 2.3.3), `COMPRESSION_ERROR` |
| HTTP/2 | RFC 9113 Section 6.5.2 | Default header table size | 4,096 octets (`SETTINGS_HEADER_TABLE_SIZE`) | Dynamic table eviction |
| HTTP/3 | RFC 9000 Section 16, used by RFC 9114 Section 7.1 | QUIC variable-length integer (varint) | 1, 2, 4, or 8 octets (max 2^62 - 1) | Malformed frame: `H3_FRAME_ERROR` |
| HTTP/3 | RFC 9204 Appendix A | QPACK static table entries | 99 predefined index entries (0 to 98) | Field decoding error `QPACK_DECOMPRESSION_FAILED` |
| RFC 10008 | RFC 10008 Sections 2 and 2.1 | `QUERY` missing `Content-Type` | Server MUST fail the request | `4xx`, such as `400 Bad Request` |
| RFC 10008 | RFC 10008 Section 2.1 | `QUERY` unsupported media type | Type not supported by the resource | `415 Unsupported Media Type` ("appropriate"), optionally with `Accept-Query` |
| RFC 10008 | RFC 10008 Section 2.1 | `QUERY` content cannot be processed | Type understood, content consistent, query not processable | `422 Unprocessable Content` ("can be used") |

## Portability

The table below records what was actually checked (as of 2026-11); the lab ran once on the workspace interpreter, and the other CPython legs, the Debian Trixie and Alpine containers, and the HTTP/2 and HTTP/3 server paths were not run, because lab checks were paused by the user on 2026-11-11.

| Runtime / Engine / Protocol | Version | HTTP/1.1 | HTTP/2 | HTTP/3 over QUIC | RFC 10008 `QUERY` |
|---|---|---|---|---|---|
| CPython 3.14 (macOS 27.3 arm64) | `3.14.6` | Lab passes (9 tests, 5 of them HTTP/0.9 and HTTP/1.1 parser tests) | Not exercised by this lab | Not exercised by this lab | Lab passes via Starlette and `httpx.ASGITransport` |
| CPython 3.12, 3.13 | `3.12.16`, `3.13.18` (pinned matrix) | Not run in this verification | Not run | Not run | Not run |
| CPython 3.15, 3.15t | `3.15.2`, `3.15.2t` (pinned matrix) | Not run in this verification | Not run | Not run | Not run; `hypothesis 6.170.14` ships a compiled `hypothesis/_native` extension, so collection depends on a matching wheel |
| Uvicorn | `0.54.0` | `h11 0.16.0`, `httptools`, or `zttp` (uvicorn 0.54.0 uvicorn/config.py, HTTPProtocolType) | Opt-in: `http2=True` (`--http2`) raises `ValueError` unless `http="zttp"`, then loads `AutoZttpProtocol` (uvicorn 0.54.0 uvicorn/config.py, Config.load); `zttp` is not installed in the lab, so not exercised | Unsupported: no QUIC protocol under `uvicorn/protocols/http/` in 0.54.0 | `h11` accepts any `token` as a method (h11 0.16.0 h11/_abnf.py, method); not exercised by this lab |
| Hypercorn | `0.18.0` | `h11` (hypercorn 0.18.0 hypercorn/protocol/h11.py) | `h2` (hypercorn/protocol/h2.py) | `aioquic` (hypercorn 0.18.0 hypercorn/protocol/quic.py, QuicProtocol) | Not exercised by this lab |
| Granian | `2.8.7` | Supported (`HTTPModes.http1`) | Supported (`HTTPModes.http2`) | Unsupported: modes are only `auto`, `1`, `2` (granian 2.8.7 granian/constants.py, HTTPModes) | Not exercised by this lab |
| Starlette | `1.10.0` | Transport-agnostic ASGI | Transport-agnostic ASGI | Transport-agnostic ASGI | Lab passes with `Route(..., methods=["OPTIONS", "QUERY"])` |
| HTTPX | `0.28.1` | Supported | Opt-in `http2=True` via `httpcore 1.0.9` (httpx 0.28.1 httpx/_client.py, AsyncClient) | Unsupported | Lab passes with `client.request("QUERY", ...)` |

`Request.method` is `self.scope["method"]` (starlette 1.10.0 starlette/requests.py, Request.method), so an ASGI framework sees `QUERY` as an ordinary string without patching; whether the server in front forwards it depends on its HTTP/1.1 parser.

## Worked example

The runnable implementation in [implementation](../labs/src/api_labs/f23_history_and_primary_sources/http_evolution.py) and its test in [test](../labs/tests/f23_history_and_primary_sources/test_history_of_http_from_http_0_9_and_rfc_2616_to_rfc_9110_9114_and_rfc_10008.py) prove wire parsing, smuggling protection, and RFC 10008 `QUERY` execution.

```python
# [implementation](../labs/src/api_labs/f23_history_and_primary_sources/http_evolution.py) (simplified excerpt)

from dataclasses import dataclass, field
import hashlib
import re
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route


def parse_http_1_1_request(wire: bytes) -> HTTP11ParsedRequest:
    """Parse HTTP/1.1 wire framing strictly enforcing RFC 9112 / RFC 7230 rules."""
    header_end = wire.find(b"\r\n\r\n")
    if header_end == -1:
        raise HTTPProtocolError("Incomplete HTTP/1.1 message: no header termination CRLF CRLF")

    header_block = wire[:header_end]
    body_stream = wire[header_end + 4 :]

    # Reject obs-fold (CRLF followed by SP or HTAB) in header fields (RFC 9112 Section 5.2)
    if re.search(rb"\r\n[ \t]", header_block):
        raise HTTPProtocolError(
            "Obsolete line folding (obs-fold) rejected under RFC 9112 Section 5.2",
            status_code=400,
        )

    lines = header_block.split(b"\r\n")
    start_line_parts = lines[0].split(b" ")
    method, target, version = (
        start_line_parts[0].decode("ascii"),
        start_line_parts[1].decode("ascii"),
        start_line_parts[2].decode("ascii"),
    )

    headers: dict[str, str] = {}
    host_count = 0
    for raw_line in lines[1:]:
        field_name, field_val = raw_line.split(b":", 1)
        name_str = field_name.decode("ascii").strip().lower()
        val_str = field_val.decode("ascii").strip()
        if name_str == "host":
            host_count += 1
            if host_count > 1:
                raise HTTPProtocolError(
                    "Duplicate Host headers rejected under RFC 9112 Section 3.2", status_code=400
                )
        headers[name_str] = val_str

    if "host" not in headers:
        raise HTTPProtocolError("Missing mandatory Host header per RFC 9112 Section 3.2", status_code=400)

    # RFC 9112 Section 6.3 item 3: Transfer-Encoding overrides Content-Length
    if "transfer-encoding" in headers:
        body, trailers, _ = decode_chunked_body(body_stream)
    elif "content-length" in headers:
        cl = int(headers["content-length"])
        body = body_stream[:cl]
    else:
        body = b""

    return HTTP11ParsedRequest(
        method=method, target=target, version=version, headers=headers, body=body
    )


def compute_rfc10008_cache_key(target_uri: str, content_type: str, query_body: bytes) -> str:
    """Compute an RFC 10008 Section 2.7 deterministic cache key for a QUERY request."""
    normalized_media_type = content_type.split(";")[0].strip().lower()
    body_digest = hashlib.sha256(query_body).hexdigest()
    canonical_descriptor = f"QUERY|{target_uri}|{normalized_media_type}|{body_digest}"
    return hashlib.sha256(canonical_descriptor.encode("utf-8")).hexdigest()
```

The excerpt omits the request-line, version, `Transfer-Encoding` value, and `Content-Length` validation present in the lab, and it does not model the RFC 9112 Section 6.1 requirement to close the connection after a request that carried both framing headers.
The lab accepts an empty `Host` value, because RFC 9112 Section 3.2 requires a client to send `Host` with an empty value when the target URI has no authority component; `test_http_1_1_mandatory_host_header` asserts this.
Output captured on 2026-11-28 on macOS 27.3 (Darwin 27.3.0, arm64) with CPython 3.14.6 from uv; absolute paths are shortened to `labs/`:

```text
$ uv run --frozen pytest tests/f23_history_and_primary_sources/test_history_of_http_from_http_0_9_and_rfc_2616_to_rfc_9110_9114_and_rfc_10008.py -v -p no:cacheprovider
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- labs/.venv/bin/python
hypothesis profile 'default'
rootdir: labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 9 items

tests/f23_history_and_primary_sources/test_history_of_http_from_http_0_9_and_rfc_2616_to_rfc_9110_9114_and_rfc_10008.py::test_http_0_9_wire_parsing_and_response PASSED [ 11%]
tests/f23_history_and_primary_sources/test_history_of_http_from_http_0_9_and_rfc_2616_to_rfc_9110_9114_and_rfc_10008.py::test_http_1_1_mandatory_host_header PASSED [ 22%]
tests/f23_history_and_primary_sources/test_history_of_http_from_http_0_9_and_rfc_2616_to_rfc_9110_9114_and_rfc_10008.py::test_http_1_1_obs_fold_rejection PASSED [ 33%]
tests/f23_history_and_primary_sources/test_history_of_http_from_http_0_9_and_rfc_2616_to_rfc_9110_9114_and_rfc_10008.py::test_http_1_1_chunked_transfer_encoding_and_trailers PASSED [ 44%]
tests/f23_history_and_primary_sources/test_history_of_http_from_http_0_9_and_rfc_2616_to_rfc_9110_9114_and_rfc_10008.py::test_http_1_1_transfer_encoding_overrides_content_length PASSED [ 55%]
tests/f23_history_and_primary_sources/test_history_of_http_from_http_0_9_and_rfc_2616_to_rfc_9110_9114_and_rfc_10008.py::test_rfc_9110_method_semantics_matrix PASSED [ 66%]
tests/f23_history_and_primary_sources/test_history_of_http_from_http_0_9_and_rfc_2616_to_rfc_9110_9114_and_rfc_10008.py::test_rfc_10008_query_validation PASSED [ 77%]
tests/f23_history_and_primary_sources/test_history_of_http_from_http_0_9_and_rfc_2616_to_rfc_9110_9114_and_rfc_10008.py::test_rfc_10008_cache_key_determinism PASSED [ 88%]
tests/f23_history_and_primary_sources/test_history_of_http_from_http_0_9_and_rfc_2616_to_rfc_9110_9114_and_rfc_10008.py::test_rfc_10008_asgi_endpoint_execution PASSED [100%]

============================== 9 passed in 0.25s ===============================
```

## Pitfalls

> [!warning] HTTP/1.1 Request Smuggling via CL.TE and TE.CL Framing Desync
> **Trigger**: A front-end reverse proxy and a back-end application server disagree on which header field defines request body boundaries when both `Content-Length` and `Transfer-Encoding: chunked` are present, or when `Transfer-Encoding` contains obfuscated whitespace (e.g., `Transfer-Encoding: [tab]chunked`).
> **Symptom**: The front-end forwards what it believes is a single request, while the back-end parses the trailing chunk data as the start of a second, unauthorized request, enabling credential theft, request hijacking, and cache poisoning.
> **Fix**: Enforce RFC 9112 Sections 6.1 and 6.3: let `Transfer-Encoding` override `Content-Length` (or reject the request), close the connection after responding, remove `Content-Length` before forwarding, answer `400` when `chunked` is not the final coding, reject whitespace before the colon (Section 5.1), or move the edge-to-backend hop to HTTP/2.
> **Primary Source**: Linhart, Klein, Heled, and Orrin, "HTTP Request Smuggling", Watchfire, 2005; CVE-2005-2090 (Tomcat with both `Transfer-Encoding: chunked` and `Content-Length`); CVE-2021-22959 (llhttp accepted a space between header name and colon); RFC 9112 Section 11.2.

> [!warning] HTTP/2 Rapid Reset Denial of Service (CVE-2023-44487)
> **Trigger**: A malicious client opens hundreds of thousands of concurrent HTTP/2 streams using `HEADERS` frames and immediately cancels each stream with a `RST_STREAM` frame before the server can finish processing.
> **Symptom**: Massive server CPU exhaustion and thread starvation caused by continuous stream allocation and deallocation, bypassing `SETTINGS_MAX_CONCURRENT_STREAMS` limits because reset streams immediately transition to the `closed` state.
> **Fix**: Track stream resets per connection against a budget; when a client exceeds it, send `GOAWAY` with error code `ENHANCE_YOUR_CALM` (RFC 9113 Section 7) and close the connection (connection error handling, RFC 9113 Section 5.4.1).
> **Primary Source**: CVE-2023-44487 (NVD, published 2023-10-10, exploited in the wild August through October 2023); Cloudflare, "HTTP/2 Rapid Reset: deconstructing the record-breaking attack", 2023-10-10, one of the coordinated Cloudflare, Google, and AWS disclosures.

> [!warning] HTTP/2 to HTTP/1.1 Downgrade Translation Attacks (H2.CL / H2.TE)
> **Trigger**: An ingress gateway receives an HTTP/2 request whose `content-length` header disagrees with the DATA frames, or whose field values embed CR or LF, and translates it into a plain-text HTTP/1.1 byte stream forwarded to upstream microservices over a shared keep-alive connection.
> **Symptom**: Upstream HTTP/1.1 parsers desynchronize, interpreting smuggled text as subsequent HTTP requests.
> **Fix**: Enforce RFC 9113 Section 8.2.1 (field values MUST NOT contain NUL, LF, or CR; field names MUST NOT contain uppercase, controls, SP, or a non-leading colon), Section 8.1.1 (treat a `content-length` that differs from the DATA payload as malformed), and Section 8.2.2 (reject connection-specific fields such as `Transfer-Encoding`) before re-serializing as HTTP/1.1.
> **Primary Source**: James Kettle, "HTTP/2: The Sequel is Always Worse", PortSwigger Research, Black Hat USA 2021; RFC 9113 Sections 8.1.1, 8.2.1, and 10.3.

> [!warning] Caching RFC 10008 `QUERY` Responses Without Request Body Folding
> **Trigger**: An intermediary reverse proxy or CDN enables caching for the `QUERY` method but generates cache keys solely from `Method + Host + Target URI`, ignoring request content and media type metadata.
> **Symptom**: User A performs an authenticated search for private data; User B submits a completely different query to the same endpoint and receives User A's cached search results, causing catastrophic data leaks.
> **Fix**: Implement RFC 10008 Section 2.7: on top of the method and target URI (RFC 9111 Section 2), the cache key MUST incorporate the request content and related metadata such as `Content-Type`; normalize only where the resource treats the difference as insignificant, because a wrong normalization returns an incorrect response (RFC 10008 Section 4); alternatively, return `Location` (Section 2.4) or `303 See Other` (Section 2.5) so clients switch to `GET` on a distinct URI.
> **Primary Source**: RFC 10008 Sections 2.7 and 4; RFC 9111 Section 2.

> [!warning] WAF Drops and False Positives on RFC 10008 `QUERY` Requests
> **Trigger**: Legacy Web Application Firewalls (WAFs) and ingress controllers configured with rigid method allowlists (`GET`, `POST`, `PUT`, `DELETE`, `PATCH`) encounter incoming `QUERY` traffic.
> **Symptom**: Legitimate query requests are rejected (for example `405 Method Not Allowed` with an `Allow` field, the fallback RFC 10008 Appendix A.2 describes), while inspection engines configured only to inspect `POST` bodies may skip `QUERY` content entirely.
> **Fix**: Add `QUERY` (registered in the IANA HTTP Method Registry, RFC 10008 Section 5.1) to edge allowlists, inspect `QUERY` content with the same profiles as `POST` bodies, and allow the CORS preflight that browsers send because `QUERY` is not CORS-safelisted (RFC 10008 Section 4).
> **Primary Source**: RFC 10008 Sections 4 and 5.1 and Appendix A.2; no published incident report was found (as of 2026-11), so this is a predicted failure mode, not a documented one.

## Security and robustness

The evolution of HTTP over thirty-five years represents a continuous hardening against parser ambiguities, state confusion, and transport exhaustion attacks.

### 1. Threat Models and Intermediary Disagreement

In a modern distributed architecture, a single HTTP transaction travels across multiple architectural boundaries: an Anycast CDN, an edge TLS termination gateway (Envoy, Nginx), an API gateway, and internal ASGI microservice workers.
Each hop possesses its own parser implementation.
Security vulnerabilities in HTTP almost never stem from cryptographic weaknesses; they stem from **syntactic disagreement between parsers**.

Under RFC 9112 Sections 2.2, 5.1, and 6.3, parsers must maintain invariant boundaries:
- **Line Terminators**: RFC 9112 Section 2.2 says a recipient MAY recognize a single LF as a line terminator, and that a bare CR MUST be treated as invalid or replaced with SP.
  Because that leniency is optional, two hops can split the same bytes differently, which is the parsing difference request smuggling exploits (RFC 9112 Section 11.2); a strict back end rejects what its front end does not normalize.
- **Header Field Normalization**: Field names must be ASCII tokens without whitespace (RFC 9110 Section 5.1).
  A server MUST reject a request with whitespace between a field name and the colon (`Host : example.com`) with `400 Bad Request`, because such differences "have led to security vulnerabilities in request routing and response handling" (RFC 9112 Section 5.1).

### 2. OWASP API Security Risks Alignment

- **API4:2023 Unrestricted Resource Consumption**: In HTTP/2 and HTTP/3, resource allocation attacks occur at the stream layer.
  RFC 9113 Section 10.5 lists `SETTINGS`, `PING`, and `PRIORITY` floods and similar frames as denial-of-service vectors.
  Servers must bound memory per connection and advertise `SETTINGS_MAX_CONCURRENT_STREAMS`, which is initially unlimited and recommended to be "no smaller than 100" (RFC 9113 Section 6.5.2).
- **API8:2023 Security Misconfiguration**: Misconfigured proxies forwarding `QUERY` requests without CORS updates.
  Under the WHATWG Fetch standard, `QUERY` is not a CORS-safelisted method (only `GET`, `HEAD`, and `POST` are), so a cross-origin browser `QUERY` requires an `OPTIONS` preflight (RFC 10008 Section 4).
  Origin servers must return `Access-Control-Allow-Methods: GET, POST, QUERY, OPTIONS`.
- **API10:2023 Unsafe Consumption of APIs**: A service consuming a third-party `QUERY` endpoint must validate its responses as strictly as any other upstream data, including results served from a shared cache keyed on content.
  Separately, RFC 10008 Section 4 notes that moving query data out of the URI reduces logging exposure, and that a server-assigned result URI SHOULD NOT include sensitive portions of the original content.

### 3. Boundary Enforcement and Defense in Depth

To establish end-to-end resilience:
1. **Edge Normalization**: Terminate public traffic at an HTTP/2 or HTTP/3 edge proxy.
   HTTP/2 and HTTP/3 use explicit binary frame lengths rather than delimiter-based parsing, which removes HTTP/1.1 framing ambiguity on that hop, but not on any HTTP/1.1 hop behind it.
2. **Strict Ingress Translation**: When edge gateways downgrade HTTP/2 traffic to HTTP/1.1 for internal microservices, ensure the proxy validates fields per RFC 9113 Section 8.2.1 and emits HTTP/1.1 that follows RFC 9112 Section 6.3 (one framing header, never both).
3. **Structured Query Validation**: In ASGI applications implementing RFC 10008 `QUERY`, parse the body through strict Pydantic models or JSON Schema validators, immediately returning `422 Unprocessable Content` if schema validation fails.

## The principal's view

From the perspective of a Principal or Staff API Engineer, the thirty-five-year history of HTTP offers a masterclass in socio-technical systems engineering, protocol lifecycle management, and architectural trade-offs:

1. **The Decoupling Principle as an Enterprise Asset**:
   The greatest achievement of the RFC 9110-9114 reorganization was the deliberate separation of semantic intent from transport mechanics.
   When designing enterprise APIs, never bind business semantics to the transport serialization.
   Your API contracts must be defined in terms of resource states, representations, and idempotent transformations.
   Transport protocols change: code that depended on HTTP/1.1-specific behavior (connection-specific fields, connection-scoped state, close-delimited bodies) needed changes for HTTP/2, while contracts written against RFC 9110 semantics carry over to HTTP/3 because RFC 9114 maps the same semantics.

2. **The Strategic Role of RFC 10008 in Enterprise Architecture**:
   For two decades, enterprise engineering teams built non-RESTful workarounds for complex queries: GraphQL endpoints, `/search` RPC endpoints over `POST`, or bloated URL query strings that failed intermittently across corporate proxy firewalls.
   Adopting RFC 10008 `QUERY` restores semantic hygiene to the API portfolio.
   It restores idempotency guarantees to data fetching, permits caching keyed on content (RFC 10008 Section 2.7), keeps query data out of URIs that are more likely to be logged, and removes the dependency on unknown URI length limits.
   However, the Staff engineer must plan for the transition period: WAFs and egress proxies with fixed method allowlists can reject `QUERY` until rulesets are updated.
   The recommended migration strategy is dual-stack capability: advertise `Accept-Query` on endpoints, accept `QUERY` from modern clients, while supporting `POST /query` fallback via shared controller logic.

3. **When to Choose Alternative Protocols**:
   HTTP is the universal substrate of public web APIs, but it is not optimal for all workloads:
   - **Internal High-Throughput Microservice Meshes**: Prefer gRPC with Protocol Buffers over HTTP/2.
     Protobuf offers schema-generated types and a compact binary encoding; the trade-off is weaker human debuggability and no browser support without a gRPC-Web proxy.
   - **Real-Time Cellular and High-Packet-Loss Environments**: Mandate HTTP/3 over QUIC.
     Removing TCP head-of-line blocking and supporting QUIC connection migration across address changes (RFC 9000 Section 9) can reduce tail latency; the cost is UDP blocking on some networks and higher CPU per byte than kernel TCP.
   - **High-Frequency Market Data and Streaming**: Use raw WebSockets (RFC 6455) or WebTransport over HTTP/3 for low-latency bidirectional messaging where HTTP request-response framing introduces unacceptable overhead.

## Interview questions

> [!question] L5: Explain why HTTP/1.1 made the `Host` header mandatory, and what status code a compliant server must return if it is omitted.
>
> > [!success]- Answer
> > In HTTP/1.0, requests did not require a `Host` header, which meant web servers hosting multiple virtual domains on a single IP address could not determine which domain the client intended to reach without dedicating a unique IP address to each website.
> > RFC 2616 Section 14.23 and RFC 9112 Section 3.2 made the `Host` header mandatory in all HTTP/1.1 request messages to enable name-based virtual hosting on shared IPv4 infrastructure.
> > If an HTTP/1.1 request is received without a `Host` header, with more than one `Host` field line, or with an invalid `Host` value, the server MUST respond with `400 Bad Request` (RFC 9112 Section 3.2).
> >
> > Follow-up: How did the introduction of TLS Server Name Indication (SNI) in RFC 6066 complement the `Host` header during connection setup?

> [!question] L6: Predict the output for an RFC 9112 server receiving a stream with both `Transfer-Encoding` and `Content-Length`.
>
> A client transmits the following raw HTTP/1.1 byte stream to an RFC 9112-compliant server.
> What is the parsed request body, and what happens to the remaining bytes?
> ```http
> POST /api/v1/telemetry HTTP/1.1\r\n
> Host: metrics.internal\r\n
> Content-Length: 12\r\n
> Transfer-Encoding: chunked\r\n
> \r\n
> 4\r\n
> data\r\n
> 0\r\n
> \r\n
> SMUGGLED
> ```
>
> > [!success]- Answer
> > The parsed request body is `b"data"`.
> > Under RFC 9112 Section 6.3 (item 3) and RFC 7230 Section 3.3.3, when both `Transfer-Encoding` and `Content-Length` are present, "the Transfer-Encoding overrides the Content-Length".
> > The chunked decoder parses chunk size `4` (`data`) followed by the last chunk `0` and the empty trailer section, completing the message.
> > RFC 9112 Section 6.1 lets the server either reject the request or process it by `Transfer-Encoding` alone, and "regardless, the server MUST close the connection after responding", so the trailing `b"SMUGGLED"` is discarded rather than parsed as a next request.
> > A pre-RFC 9112 server that kept the connection open would treat `SMUGGLED` as the start of the next request, which is exactly the desync primitive smuggling relies on; the lab parser returns `b"data"` and does not model the connection close.
> >
> > Follow-up: Why does discrepancy between a front-end proxy honoring `Content-Length` and a back-end honoring `Transfer-Encoding` lead to HTTP request smuggling?

> [!question] L6: Debug this API: cache deception and collision on an edge CDN handling RFC 10008 `QUERY` requests.
>
> An engineering team deploys RFC 10008 `QUERY /api/v1/analytics` behind an edge CDN.
> Users report that when User A queries status `active` and User B queries status `archived`, User B receives User A's cached `active` results.
> Inspect the CDN configuration and diagnose the failure.
>
> > [!success]- Answer
> > The CDN has been configured to treat `QUERY` responses as cacheable, but the CDN's cache key rule only hashes the request target URI: `cache_key = hash(request.method, request.uri)`.
> > Because both requests targeted `/api/v1/analytics` with the same method (`QUERY`), the CDN produced identical cache keys despite having completely different request payloads.
> > Under RFC 10008 Section 2.7, the cache key for a `QUERY` request MUST incorporate the request content and related metadata such as `Content-Type`; a SHA-256 digest of the content, as in the lab, is one way to do it.
> > The fix is to configure the CDN edge worker to include the body digest in the cache key, or have the origin server issue a `303 See Other` response redirecting each unique query to a dedicated, `GET`-cacheable URI specified in the `Location` header.
> >
> > Follow-up: What performance penalty does body-based cache key generation introduce on an intermediary proxy?

> [!question] L6: What was the primary motivation for obsoleting RFC 2616 in 2014 and splitting it into RFC 7230-7235?
>
> > [!success]- Answer
> > RFC 2616 was a massive monolithic document that combined transport framing, application semantics, caching, conditional evaluation, and authentication in an interwoven structure with numerous ambiguities.
> > Different browser and server implementations resolved these ambiguities differently, resulting in widespread interoperability failures and security vulnerabilities such as HTTP request smuggling.
> > The RFC 7230-7235 modularization disentangled these domains into six focused specifications, deprecated obsolete line folding (`obs-fold`) outside `message/http`, and clarified message body length precedence (RFC 7230 Section 3.3.3); pipelining remained permitted (RFC 7230 Section 6.3.2).
> >
> > Follow-up: Why did RFC 7230 Section 3.2.4 deprecate obsolete line folding (`obs-fold`) instead of keeping it as optional syntax?

> [!question] L6: Why could HPACK from HTTP/2 (RFC 7541) not be used directly over QUIC in HTTP/3?
>
> > [!success]- Answer
> > HPACK assumes a total order of field blocks across all streams, which a single TCP connection provides, so encoder and decoder apply dynamic table updates in the same sequence.
> > QUIC delivers each stream independently, so field blocks on different streams can arrive in any order.
> > If HTTP/3 used HPACK, a field block that depends on a not-yet-received table update would be decoded against the wrong table state, and forcing order would reintroduce head-of-line blocking.
> > QPACK (RFC 9204) moves table updates onto a dedicated unidirectional encoder stream, has the decoder confirm them with Section Acknowledgment and Insert Count Increment instructions on the decoder stream, and lets the encoder choose whether a field block may reference unacknowledged entries, bounded by `SETTINGS_QPACK_BLOCKED_STREAMS`.
> >
> > Follow-up: What is the maximum size of the HPACK static table versus the QPACK static table?

> [!question] L7: Explain how the 2022 RFC 9110-9114 reorganization redefined the architectural relationship between HTTP semantics and wire protocols.
>
> > [!success]- Answer
> > Prior to 2022, HTTP specifications conflated message semantics with wire syntax: RFC 7230 defined both HTTP/1.1 framing and generic message rules, while RFC 7540 defined HTTP/2 by adapting RFC 7230 semantics to binary frames.
> > The 2022 reorganization created RFC 9110 (STD 97) as the authoritative, transport-agnostic specification of HTTP Semantics, defining core invariants such as resource models, method safety/idempotency, status codes, and HTTP field definitions.
> > RFC 9112, RFC 9113, and RFC 9114 became wire-binding mappings that describe how RFC 9110 semantics are serialized as HTTP/1.1 text over TCP, HTTP/2 binary frames over TCP, and HTTP/3 frames over QUIC streams respectively.
> > This architectural separation ensures that new methods like RFC 10008 `QUERY` require only a single semantic definition to function consistently across all past, present, and future wire transports.
> >
> > Follow-up: Why does RFC 9110 define fields once and then let them appear in either the header section or the trailer section?

> [!question] L7: How does RFC 10008 `QUERY` fundamentally differ from a `POST` request with identical payload when evaluated by an automated resilience or retry engine?
>
> > [!success]- Answer
> > Under RFC 9110 Section 9.2.2, `POST` is non-idempotent; an automated HTTP client, proxy, or service mesh (like Envoy) cannot safely retry a timed-out `POST` request because the server may have already committed a non-reversible state mutation.
> > RFC 10008 Section 2 defines `QUERY` as explicitly safe (RFC 9110 Section 9.2.1) and idempotent (RFC 9110 Section 9.2.2).
> > If a `QUERY` request fails due to a network disconnect, TCP reset, or gateway timeout, resilient clients and proxies can automatically retry the request without risk of duplicate side effects.
> > Furthermore, `QUERY` responses are cacheable and can satisfy later `QUERY` requests with the same content-inclusive cache key (RFC 10008 Section 2.7), whereas a cached `POST` response needs explicit freshness and a matching `Content-Location` and can only satisfy a later `GET` or `HEAD`, never another `POST` (RFC 9110 Section 9.3.3).
> >
> > Follow-up: What response status code must a server return if an incoming `QUERY` request omits the `Content-Type` header?

> [!question] L7: How does the HTTP/2 Rapid Reset vulnerability (CVE-2023-44487) exploit the HTTP/2 stream state machine, and why was `SETTINGS_MAX_CONCURRENT_STREAMS` ineffective in mitigating it?
>
> > [!success]- Answer
> > In the HTTP/2 stream state machine (RFC 9113 Section 5.1), sending a `HEADERS` frame opens a stream, which increments the active stream counter governed by `SETTINGS_MAX_CONCURRENT_STREAMS`.
> > Immediately sending a `RST_STREAM` frame transitions the stream to the `closed` state, which frees its slot in the concurrency limit at once.
> > Attackers weaponized this transition in a continuous loop, opening and resetting hundreds of thousands of streams per second on a single TCP connection.
> > Because streams were closed instantaneously, the active concurrent stream count never exceeded `SETTINGS_MAX_CONCURRENT_STREAMS`, yet the server still paid to decode each field block, allocate request state, and often dispatch work to the application before seeing the reset (CVE-2023-44487).
> >
> > Follow-up: How do modern proxies like Envoy and Cloudflare now protect against stream reset amplification?

## Related

Prerequisites: [[Socio-Technical-API-Ownership-Conways-Law-and-Domain-Boundary-Antipatterns]]

Next: [[Reading-Fieldings-2000-Dissertation-Why-REST-Was-Written-for-the-Web-and-Where-JSON-APIs-Diverged]]

See also: [[HTTP-Evolution-HTTP1-HTTP2-HTTP3]], [[Annotated-Primary-Source-Reading-Canon-for-Distinguished-API-Engineers]], [[History-of-Python-Web-Interfaces-CGI-Mod-Python-WSGI-PEP-333-3333-and-ASGI]], [[The-Enterprise-RPC-Cycle-CORBA-XML-RPC-SOAP-WSDL-and-What-gRPC-Learned]], [[History-of-JSON-JSON-Schema-and-the-OpenAPI-Specification-Swagger-to-3-2]]

- Lab: `labs/tests/f23_history_and_primary_sources/test_history_of_http_from_http_0_9_and_rfc_2616_to_rfc_9110_9114_and_rfc_10008.py`

## Further reading

- Tim Berners-Lee (1991), "The Original HTTP as defined in 1991", W3C, `https://www.w3.org/Protocols/HTTP/AsImplemented.html` - the one-line ASCII protocol later called HTTP/0.9.
- RFC 1945 (May 1996), "Hypertext Transfer Protocol -- HTTP/1.0", Berners-Lee, Fielding, Frystyk - Informational RFC codifying status lines, MIME-like headers, `Content-Type`, and `Content-Length`.
- RFC 2616 (June 1999), "Hypertext Transfer Protocol -- HTTP/1.1", Fielding et al. - the monolithic Draft Standard defining virtual hosting (`Host`), chunked encoding, persistent connections, and ETags.
- RFC 7230 (June 2014), "Hypertext Transfer Protocol (HTTP/1.1): Message Syntax and Routing", Fielding, Reschke - deconstructs RFC 2616, deprecating obsolete line folding and codifying smuggling mitigations.
- RFC 7540 (May 2015), Belshe, Peon, Thomson, and RFC 9113 (June 2022), Thomson, Benfield, "HTTP/2" - replaces ASCII streaming with binary framing, stream multiplexing, and flow control.
- RFC 7541 (May 2015), "HPACK: Header Compression for HTTP/2", Peon, Ruellan - defines static tables, sliding dynamic tables, and canonical Huffman coding.
- RFC 9110 (June 2022), "HTTP Semantics" (STD 97), Fielding, Nottingham, Reschke - the definitive standard separating HTTP application semantics from transport wire bindings.
- RFC 9111 (June 2022), "HTTP Caching" (STD 98), Fielding, Nottingham, Reschke - unifies caching architecture, freshness calculation, and validation across all HTTP versions.
- RFC 9112 (June 2022), "HTTP/1.1" (STD 99), Fielding, Nottingham, Reschke - strict specification for serializing RFC 9110 semantics over TCP streams.
- RFC 9114 (June 2022), "HTTP/3", Bishop - defines HTTP over QUIC streams, eliminating transport head-of-line blocking.
- RFC 10008 (June 2026), "The HTTP QUERY Method", Reschke, Snell, Bishop - the Standards Track specification defining the safe, idempotent, cacheable `QUERY` method and `Accept-Query` header field.
