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
  - "https://www.rfc-editor.org/rfc/rfc9651.html"
  - "https://www.rfc-editor.org/rfc/rfc9745.html"
  - "https://www.rfc-editor.org/rfc/rfc10008.html"
  - "https://www.rfc-editor.org/rfc/rfc8594.html"
  - "https://www.rfc-editor.org/rfc/rfc5789.html"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://www.rfc-editor.org/rfc/rfc8297.html"
  - "https://www.rfc-editor.org/rfc/rfc8470.html"
  - "https://www.rfc-editor.org/rfc/rfc7725.html"
  - "https://www.rfc-editor.org/rfc/rfc4918.html"
  - "https://www.rfc-editor.org/rfc/rfc5842.html"
  - "https://www.rfc-editor.org/rfc/rfc3229.html"
  - "https://www.rfc-editor.org/rfc/rfc8288.html"
  - "https://www.rfc-editor.org/rfc/rfc9211.html"
  - "https://www.rfc-editor.org/rfc/rfc9209.html"
  - "https://www.rfc-editor.org/rfc/rfc9218.html"
  - "https://www.rfc-editor.org/rfc/rfc9530.html"
  - "https://www.rfc-editor.org/rfc/rfc9421.html"
  - "https://www.iana.org/assignments/http-status-codes/http-status-codes-1.csv"
  - "https://www.iana.org/assignments/http-methods/methods.csv"
  - "https://www.iana.org/assignments/http-fields/field-names.csv"
  - "https://www.rfc-editor.org/rfc/rfc7538.html"
  - "https://www.rfc-editor.org/rfc/rfc7234.html"
  - "https://www.rfc-editor.org/rfc/rfc6265.html"
  - "https://www.rfc-editor.org/rfc/rfc2295.html"
  - "https://www.rfc-editor.org/rfc/rfc2518.html"
  - "https://www.rfc-editor.org/rfc/rfc2774.html"
  - "https://github.com/emmett-framework/granian/tree/v2.8.7"
  - "https://github.com/hyperium/hyper/blob/v1.12.0/src/proto/h1/role.rs"
  - "https://github.com/hyperium/http/blob/v1.5.0/src/status.rs"
---

# HTTP Methods, Status Codes, and Standard API Headers Complete Reference Table (RFC 9110-9114, RFC 9457, RFC 9651, RFC 9745, RFC 10008)

> [!summary] Claim
> Every method, status code, and standard field in this table is a row in an executable lab that is checked against the IANA registries, the RFC sections it cites, and the Python stack that serves it, so the table fails a test when a spec, a registry, or a library release moves.

Part of [Reference](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: an HTTP response is classified by three independent keys, the method properties (safe, idempotent, cacheable), the status code class (the first digit), and the field rules attached to the code, and each key is a row in a table (RFC 9110 Section 9.2, Section 15, Section 5).
- Contract rule: a client MUST understand the class of any status code and treat an unrecognized code as the `x00` of its class, and a sender MUST include the fields the code obliges, such as `Allow` on `405`, `WWW-Authenticate` on `401`, and `Upgrade` on `101` and `426` (RFC 9110 Section 15, Section 15.5.6, Section 15.5.2, Section 15.2.2, Section 15.5.22).
- Trap: the reason phrase is not part of the contract, and it drifts, so `http.HTTPStatus(413).phrase` is `Request Entity Too Large` on CPython 3.12.13 and `Content Too Large` on 3.13.18 and later, and uvicorn 0.54.0 puts that stdlib phrase on the wire (measured here, see Portability).
- Portability fact: HTTP/2 and HTTP/3 carry only a numeric `:status` and no reason phrase at all, and HTTP/2 forbids `Connection`, `Proxy-Connection`, `Keep-Alive`, `Transfer-Encoding`, and `Upgrade` (RFC 9113 Section 8.3, Section 8.3.2, Section 8.2.2; RFC 9114 Section 4.3.2).
- When not to use it: do not treat the table as a style guide or a status selection tree, because it records what the RFCs require and register; choosing among valid codes belongs to [[HTTP-Status-Code-Taxonomy-and-Selection-Decision-Trees]] and the guideline matrix.

## Mental model

```mermaid
flowchart LR
    Req["Request<br/>method token"] --> MP["Method row<br/>safe, idempotent,<br/>cacheable"]
    MP --> Retry["Automatic retry?<br/>idempotent only"]
    MP --> Cache["Cache rule<br/>GET, HEAD, QUERY<br/>POST, PATCH conditional"]
    Req --> Handler["Origin handler"]
    Handler --> Code["Status code"]
    Code --> Class["Class by first digit<br/>unknown code = x00"]
    Code --> Rules["Field rules<br/>MUST and SHOULD"]
    Rules --> Lint["Response linter<br/>violations"]
    Handler --> Fields["Standard fields<br/>RFC 9110 to RFC 9745"]
    Fields --> Lint
    Code --> Wire["Wire form<br/>status-line or :status"]
```

The method row decides what a client or proxy may do before it sees a response: retry after a connection failure only if the method is idempotent, and store the response only if the method allows caching.
The handler then picks a status code, which carries its own class, its own cacheability, and its own list of fields it must or should come with.
The linter in the lab joins the three: it takes (method, status, fields, content) and reports every requirement that the table attaches to that triple.
The last arrow is the wire form, where HTTP/1.1 prints `HTTP/1.1 204 ` with a trailing space and HTTP/2 and HTTP/3 carry `:status = 204` with no phrase.

## How it works

### Methods

The method is a case-sensitive token, standardized methods are upper-case by convention, and the method is the primary source of request semantics (RFC 9110 Section 9.1).
All general-purpose servers MUST support `GET` and `HEAD`; all other methods are optional (RFC 9110 Section 9.1).
A method that is unrecognized or not implemented SHOULD get `501`, and a method that is recognized and implemented but not allowed for the target resource SHOULD get `405` (RFC 9110 Section 9.1).

| Method | Safe | Idempotent | Cacheable | Request content | Success statuses | Defined in | Note |
|---|---|---|---|---|---|---|---|
| `GET` | yes | yes | yes | none-defined | `200`, `206` | RFC 9110 Section 9.3.1 | All general-purpose servers MUST support it; content has no defined semantics |
| `HEAD` | yes | yes | yes | none-defined | `200` | RFC 9110 Section 9.3.2 | Same header fields as `GET` where possible; MUST NOT send content |
| `POST` | no | no | conditional | expected | `200`, `201` (with `Location`), `202`, `204`, `303` | RFC 9110 Section 9.3.3 | Responses cacheable only with explicit freshness and a matching `Content-Location` |
| `PUT` | no | yes | no | expected | `201` if created, else `200` or `204` (MUST) | RFC 9110 Section 9.3.4 | Replaces state; MUST NOT send a validator unless the content was saved untransformed |
| `DELETE` | no | yes | no | none-defined | `200`, `202`, `204` | RFC 9110 Section 9.3.5 | Removes the target resource's association with its current functionality (a URI-mapping deletion), not necessarily the data |
| `CONNECT` | no | no | no | none (by definition; the lab encodes `forbidden`) | any `2xx` switches to tunnel mode | RFC 9110 Section 9.3.6 | Target is `host:port` with no default port; proxies SHOULD restrict ports |
| `OPTIONS` | yes | yes | no | none-defined | `200` with `Allow` | RFC 9110 Section 9.3.7 | Target `*` applies to the server in general; a body needs a `Content-Type` |
| `TRACE` | yes | yes | no | forbidden | `200` with the reflected message | RFC 9110 Section 9.3.8 | Client MUST NOT send sensitive fields or content; `Max-Forwards` bounds the chain |
| `PATCH` | no | no | conditional | expected | `204` (RFC 5789 example), `200` | RFC 5789 Section 2 | Server MUST apply the whole patch atomically; advertise formats in `Accept-Patch` |
| `QUERY` | yes | yes | yes | expected | `200`; optional `Content-Location` and `Location` | RFC 10008 Section 2 | Content defines the query; cache key MUST include the content; `Accept-Query` advertises formats |

The first eight rows come from RFC 9110 Section 9.3.1 to Section 9.3.8, `PATCH` from RFC 5789 Section 2, and `QUERY` from RFC 10008 Section 2.
The Safe and Idempotent columns for all ten rows equal the IANA HTTP Method Registry, which also lists 30 more registered methods (WebDAV, DeltaV, `LINK`, `UNLINK`, `SEARCH`, `PRI`, and others) and the entry `*` (fetched 2026-11-28).
`CONNECT` and `PATCH` are registered as neither safe nor idempotent; `PRI` (RFC 9113 Section 3.4, the HTTP/2 connection preface) is registered as both.

The three method properties are defined separately and must not be conflated.
**Safe** means the client does not request and does not expect a state change, and "reasonable use" of the method is not expected to cause harm; the defined safe methods are `GET`, `HEAD`, `OPTIONS`, and `TRACE` (RFC 9110 Section 9.2.1).
Safety is about what the client requested, so an access-log write or an ad-impression charge does not make `GET` unsafe (RFC 9110 Section 9.2.1).
**Idempotent** means the intended effect of N identical requests equals the effect of one; `PUT`, `DELETE`, and every safe method are idempotent (RFC 9110 Section 9.2.2).
The consequence is the retry rule: a request with an idempotent method can be repeated automatically after a communication failure before the response is read, a client SHOULD NOT automatically retry a non-idempotent request unless it knows the semantics are idempotent or can detect that the original request was never applied, a proxy MUST NOT automatically retry non-idempotent requests, and a client SHOULD NOT automatically retry a failed automatic retry (RFC 9110 Section 9.2.2).
**Cacheable** means the method definition explicitly allows storing a response; RFC 9110 defines it only for `GET`, `HEAD`, and `POST`, and "the overwhelming majority of cache implementations only support `GET` and `HEAD`" (RFC 9110 Section 9.2.3).
`POST` responses are cacheable only with explicit freshness information and a `Content-Location` equal to the `POST` target URI, and then only to satisfy later `GET` or `HEAD` requests (RFC 9110 Section 9.3.3); `PATCH` has the same rule (RFC 5789 Section 2).
A cache MUST invalidate the target URI when it receives a non-error response to an unsafe method, "including methods whose safety is unknown", and MAY invalidate URIs named in `Location` and `Content-Location` only when their origin matches the target (RFC 9111 Section 4.4).
That is why `QUERY`, being safe, does not purge cached `GET` entries, while a successful `POST` does.

Method details that bite in practice:

- `GET`, `HEAD`, and `DELETE` may carry content on the wire, but it has no generally defined semantics, cannot alter the meaning or target of the request, and "might lead some implementations to reject the request and close the connection because of its potential as a request smuggling attack" (RFC 9110 Section 9.3.1, Section 9.3.2, Section 9.3.5).
- A `HEAD` response SHOULD carry the same header fields as `GET` would, except fields known only while generating content; a `Content-Length` on it MUST equal what `GET` would send (RFC 9110 Section 9.3.2, Section 8.6).
- `PUT` MUST answer `201` when it creates and `200` or `204` when it modifies; a server MUST NOT send a validator (`ETag`, `Last-Modified`) in a successful `PUT` response unless the saved representation is identical to the received content (RFC 9110 Section 9.3.4).
- `DELETE` SHOULD answer `202` if the action will likely succeed but is not yet enacted, `204` if enacted with nothing to say, and `200` if enacted with a status representation (RFC 9110 Section 9.3.5).
- `CONNECT` targets `host:port`, there is no default port, a server MUST reject an empty or invalid port, any `2xx` switches to tunnel mode, and a server MUST NOT send `Transfer-Encoding` or `Content-Length` in a `2xx` to `CONNECT` (RFC 9110 Section 9.3.6).
- The final recipient of a `TRACE` SHOULD reflect the received message as the content of a `200`, `message/http` being one way to do so, the client MUST NOT send content or sensitive fields, and `Max-Forwards` bounds the hops (RFC 9110 Section 9.3.8, Section 7.6.2).
- `PATCH` MUST be applied atomically, and a server advertises accepted patch formats in `Accept-Patch` (RFC 5789 Section 2, Section 3.1); the choice between formats is covered in [[Partial-Updates-JSON-Merge-Patch-RFC-7396-vs-JSON-Patch-RFC-6902]].
- `QUERY` is safe and idempotent and carries the query in the content, so a server MUST fail the request if `Content-Type` is missing or inconsistent with the content, and is not allowed to sniff the media type (RFC 10008 Section 2, Section 2.1).
  The cache key MUST incorporate the request content and related metadata, a cache MAY normalize semantically insignificant differences first, and a `Location` response field names an equivalent resource that clients can switch to with `GET` (RFC 10008 Section 2.4, Section 2.7).
  `301`, `302`, `307`, and `308` redirects of `QUERY` keep the method (the `POST`-to-`GET` exceptions after `301` and `302` do not apply), and only `303` means "now `GET`" (RFC 10008 Section 2.5).
  `Accept-Query` is a List Structured Field of Tokens or Strings naming the media ranges; only `*/*` and `type/*` wildcards are allowed, order is not significant, and it applies to every URI that shares the path, ignoring the query component (RFC 10008 Section 3).
  A browser needs a CORS preflight because `QUERY` is not a CORS-safelisted method (RFC 10008 Section 4).
  The full design discussion is in [[The-HTTP-QUERY-Method-Safe-Requests-with-Bodies-RFC-10008]].

### Status codes

A status code is a three-digit integer in 100 to 599; the first digit is the class, the last two digits have no categorization role, and a client MUST understand the class of any code and treat an unrecognized code as the `x00` of its class, so `471` is handled as `400` (RFC 9110 Section 15).
Values outside 100..599 are invalid, and a client that receives one SHOULD process the response as a `5xx` (RFC 9110 Section 15).
A request can have zero or more interim `1xx` responses followed by exactly one final response (RFC 9110 Section 15).
The reason phrases in the tables are the recommended text and "can be replaced by local equivalents or left out altogether without affecting the protocol" (RFC 9110 Section 15.1).
The column "Heuristic cache" marks the twelve codes RFC 9110 Section 15.1 lists as heuristically cacheable: `200`, `203`, `204`, `206`, `300`, `301`, `308`, `404`, `405`, `410`, `414`, and `501`; all others are not heuristically cacheable, and that set is a test in the lab.
"Defined in" is the section of the specification that defines the code, and the table covers all 64 codes the IANA registry lists as assigned (fetched 2026-11-28).

#### 1xx Informational

| Code | Phrase | Heuristic cache | Fields | Defined in | Note |
|---|---|---|---|---|---|
| `100` | Continue | no | - | RFC 9110 Section 15.2.1 | Used with `Expect: 100-continue`; client discards it |
| `101` | Switching Protocols | no | MUST: `Upgrade` | RFC 9110 Section 15.2.2 | Not supported in HTTP/2 (RFC 9113 Section 8.6); a server MUST NOT send any 1xx to an HTTP/1.0 client (RFC 9110 Section 15.2) |
| `102` | Processing | no | - | RFC 2518 Section 10.1 | Interim WebDAV status |
| `103` | Early Hints | no | - | RFC 8297 Section 2 | Hints only; MUST NOT change how the final response is processed |
| `104` | Upload Resumption Supported | no | - | draft-ietf-httpbis-resumable-upload-05 | Temporary registration (resumable uploads); the registry says it expires 2026-11-13 and still lists it (as of 2026-11) |

A `1xx` response ends at the end of the header section and cannot carry content or trailers, a server MUST NOT send one to an HTTP/1.0 client, a client MUST be able to parse one or more `1xx` before the final response, and a proxy MUST forward them unless it asked for them (RFC 9110 Section 15.2).
Related notes: [[100-Continue-Expect-Header-and-Large-Upload-Admission]] and [[103-Early-Hints-and-Informational-Responses]].

#### 2xx Successful

| Code | Phrase | Heuristic cache | Fields | Defined in | Note |
|---|---|---|---|---|---|
| `200` | OK | yes | - | RFC 9110 Section 15.3.1 | Content meaning depends on the method |
| `201` | Created | no | - | RFC 9110 Section 15.3.2 | `Location` names the primary resource, else the target URI does |
| `202` | Accepted | no | - | RFC 9110 Section 15.3.3 | Noncommittal; HTTP cannot resend a final status later |
| `203` | Non-Authoritative Information | yes | - | RFC 9110 Section 15.3.4 | Content modified by a transforming proxy |
| `204` | No Content | yes | - | RFC 9110 Section 15.3.5 | Ends at the header section; no `Content-Length` |
| `205` | Reset Content | no | - | RFC 9110 Section 15.3.6 | Reset the document view; MUST NOT carry content |
| `206` | Partial Content | yes | - | RFC 9110 Section 15.3.7 | Needs `Content-Range` (single part) or `multipart/byteranges` |
| `207` | Multi-Status | no | - | RFC 4918 Section 11.1 | WebDAV XML body with per-resource statuses |
| `208` | Already Reported | no | - | RFC 5842 Section 7.1 | WebDAV BIND (RFC 5842) |
| `226` | IM Used | no | - | RFC 3229 Section 10.4.1 | Delta encoding (RFC 3229) |

For `206`, a single part needs `Content-Range`, a multipart answer is `multipart/byteranges`, and a server MUST NOT put `Content-Range` in the header section of a multipart `206` (RFC 9110 Section 15.3.7.1, Section 15.3.7.2); see [[Range-Requests-Partial-Content-and-206-Semantics]].
For `207`, see [[Atomic-vs-Partial-Batch-Execution-and-207-Multi-Status]], and for `202` plus an operation resource see [[Long-Running-Operations-202-Accepted-and-Operation-Resources-AIP-151]].

#### 3xx Redirection

| Code | Phrase | Heuristic cache | Fields | Defined in | Note |
|---|---|---|---|---|---|
| `300` | Multiple Choices | yes | SHOULD (if a preferred choice): `Location` | RFC 9110 Section 15.4.1 | SHOULD carry `Location` for a preferred choice |
| `301` | Moved Permanently | yes | SHOULD: `Location` | RFC 9110 Section 15.4.2 | A user agent MAY change `POST` to `GET`; use `308` to forbid |
| `302` | Found | no | SHOULD: `Location` | RFC 9110 Section 15.4.3 | A user agent MAY change `POST` to `GET`; use `307` to forbid |
| `303` | See Other | no | `Location` (by definition; the lab lints it as SHOULD) | RFC 9110 Section 15.4.4 | Follow with `GET` or `HEAD`; the indirect answer to a `POST` |
| `304` | Not Modified | no | - | RFC 9110 Section 15.4.5 | Conditional `GET` or `HEAD` only; MUST resend `ETag`, `Date`, `Vary`, `Cache-Control`, `Expires`, `Content-Location` if a 200 would have |
| `305` | Use Proxy | no | - | RFC 9110 Section 15.4.6 | Deprecated |
| `306` | (Unused) | no | - | RFC 9110 Section 15.4.7 | Reserved, no longer used |
| `307` | Temporary Redirect | no | SHOULD: `Location` | RFC 9110 Section 15.4.8 | MUST NOT change the method on automatic redirection |
| `308` | Permanent Redirect | yes | SHOULD: `Location` | RFC 9110 Section 15.4.9 | Method-preserving and permanent (RFC 9110 Section 15.4 note; RFC 7538) |

The redirect decision is two questions: is it permanent, and may the method change.

| | Method may change to `GET` | Method preserved |
|---|---|---|
| Permanent | `301` | `308` |
| Temporary | `302` | `307` |
| Indirect answer, follow with `GET` or `HEAD` | `303` | - |

A user agent "MAY change the request method from POST to GET" for `301` and `302` for historical reasons (RFC 9110 Section 15.4.2, Section 15.4.3); `307` MUST NOT change it (RFC 9110 Section 15.4.8), and `308` is defined as method-preserving without its own MUST (RFC 9110 Section 15.4 note; RFC 7538).
A client SHOULD detect and intervene in cyclical redirections (RFC 9110 Section 15.4).
`304` is not a redirect to another URI: it tells a conditional `GET` or `HEAD` client to reuse its stored representation, and it MUST regenerate `Content-Location`, `Date`, `ETag`, `Vary`, `Cache-Control`, and `Expires` if a `200` would have carried them (RFC 9110 Section 15.4.5); see [[Conditional-GET-Revalidation-and-304-Not-Modified]].

#### 4xx Client Error

| Code | Phrase | Heuristic cache | Fields | Defined in | Note |
|---|---|---|---|---|---|
| `400` | Bad Request | no | - | RFC 9110 Section 15.5.1 | Malformed syntax, invalid framing, or deceptive routing |
| `401` | Unauthorized | no | MUST: `WWW-Authenticate` | RFC 9110 Section 15.5.2 | MUST send at least one challenge in `WWW-Authenticate` |
| `402` | Payment Required | no | - | RFC 9110 Section 15.5.3 | Reserved for future use |
| `403` | Forbidden | no | - | RFC 9110 Section 15.5.4 | Understood but refused; a server MAY use `404` to hide existence |
| `404` | Not Found | yes | - | RFC 9110 Section 15.5.5 | No current representation, or unwilling to disclose one; `410` if permanent |
| `405` | Method Not Allowed | yes | MUST: `Allow` | RFC 9110 Section 15.5.6 | MUST list current methods in `Allow` (may be empty) |
| `406` | Not Acceptable | no | - | RFC 9110 Section 15.5.7 | No representation acceptable under proactive negotiation |
| `407` | Proxy Authentication Required | no | MUST: `Proxy-Authenticate` | RFC 9110 Section 15.5.8 | A proxy MUST send `Proxy-Authenticate` |
| `408` | Request Timeout | no | - | RFC 9110 Section 15.5.9 | Server did not receive a complete request in time |
| `409` | Conflict | no | - | RFC 9110 Section 15.5.10 | Conflict with current state; the user may be able to resolve it |
| `410` | Gone | yes | - | RFC 9110 Section 15.5.11 | Likely permanent; heuristically cacheable |
| `411` | Length Required | no | - | RFC 9110 Section 15.5.12 | Client may retry with a valid `Content-Length` |
| `412` | Precondition Failed | no | - | RFC 9110 Section 15.5.13 | A precondition evaluated to false |
| `413` | Content Too Large | no | - | RFC 9110 Section 15.5.14 | Server MAY terminate the request or close the connection |
| `414` | URI Too Long | yes | - | RFC 9110 Section 15.5.15 | Often a `POST` converted to a `GET` with a long query |
| `415` | Unsupported Media Type | no | - | RFC 9110 Section 15.5.16 | Unsupported `Content-Type` or `Content-Encoding` |
| `416` | Range Not Satisfiable | no | SHOULD: `Content-Range` | RFC 9110 Section 15.5.17 | SHOULD carry `Content-Range: bytes */length`; also for abusive range sets |
| `417` | Expectation Failed | no | - | RFC 9110 Section 15.5.18 | `Expect` could not be met |
| `418` | (Unused) | no | - | RFC 9110 Section 15.5.19 | Reserved after RFC 2324 jokes were deployed |
| `421` | Misdirected Request | no | - | RFC 9110 Section 15.5.20 | Client MAY retry on a different connection; a proxy MUST NOT generate it |
| `422` | Unprocessable Content | no | - | RFC 9110 Section 15.5.21 | Understood type and syntax, semantically unprocessable |
| `423` | Locked | no | - | RFC 4918 Section 11.3 | WebDAV (RFC 4918) |
| `424` | Failed Dependency | no | - | RFC 4918 Section 11.4 | WebDAV (RFC 4918) |
| `425` | Too Early | no | - | RFC 8470 Section 5.2 | Possible replay of TLS early data; retry after the handshake |
| `426` | Upgrade Required | no | MUST: `Upgrade` | RFC 9110 Section 15.5.22 | MUST send `Upgrade` naming the required protocol |
| `428` | Precondition Required | no | - | RFC 6585 Section 3 | Server requires a conditional request (lost-update guard) |
| `429` | Too Many Requests | no | - | RFC 6585 Section 4 | Rate limiting; MAY carry `Retry-After` |
| `431` | Request Header Fields Too Large | no | - | RFC 6585 Section 5 | Header fields too large, in total or one field |
| `451` | Unavailable For Legal Reasons | no | - | RFC 7725 Section 3 | Legal demand; SHOULD explain it in the body |

Preconditions are evaluated in a fixed order, which decides between `412`, `304`, `206`, and `200` (RFC 9110 Section 13.2.2):

| Step | Condition | If false |
|---|---|---|
| 1 | `If-Match` present (origin server) | `412` unless the state change already succeeded |
| 2 | no `If-Match`, `If-Unmodified-Since` present (origin server) | `412` unless the state change already succeeded |
| 3 | `If-None-Match` present | `304` for `GET` and `HEAD`, else `412` |
| 4 | `GET` or `HEAD`, no `If-None-Match`, `If-Modified-Since` present | `304` |
| 5 | `GET` with `Range` and `If-Range` | `206` if true and the `Range` is applicable; otherwise ignore `Range`, send `200` |
| 6 | otherwise | perform the method |

See [[Optimistic-Concurrency-Control-If-Match-and-412-Precondition-Failed]] for the lost-update pattern that `428` enforces.
For `421`, see [[HTTP-2-Connection-Coalescing-and-421-Misdirected-Request]], and for `425` see [[TLS-Session-Resumption-0-RTT-Early-Data-and-425-Too-Early]].

#### 5xx Server Error

| Code | Phrase | Heuristic cache | Fields | Defined in | Note |
|---|---|---|---|---|---|
| `500` | Internal Server Error | no | - | RFC 9110 Section 15.6.1 | Unexpected condition |
| `501` | Not Implemented | yes | - | RFC 9110 Section 15.6.2 | Method not recognized for any resource; heuristically cacheable |
| `502` | Bad Gateway | no | - | RFC 9110 Section 15.6.3 | Invalid response from an inbound server |
| `503` | Service Unavailable | no | - | RFC 9110 Section 15.6.4 | Temporary overload or maintenance; MAY send `Retry-After` |
| `504` | Gateway Timeout | no | - | RFC 9110 Section 15.6.5 | No timely response from an upstream server |
| `505` | HTTP Version Not Supported | no | - | RFC 9110 Section 15.6.6 | Unsupported major HTTP version |
| `506` | Variant Also Negotiates | no | - | RFC 2295 Section 8.1 | Defined by RFC 2295 (transparent content negotiation) |
| `507` | Insufficient Storage | no | - | RFC 4918 Section 11.5 | WebDAV (RFC 4918) |
| `508` | Loop Detected | no | - | RFC 5842 Section 7.2 | WebDAV BIND (RFC 5842) |
| `510` | Not Extended | no | - | RFC 2774 Section 7 | Marked OBSOLETED in the registry, whose reference is "Status change of HTTP experiments to Historic"; RFC 2774 itself is an Experimental protocol |
| `511` | Network Authentication Required | no | - | RFC 6585 Section 6 | Client must authenticate to gain network access; SHOULD link to a login resource and SHOULD NOT contain a challenge or the login interface itself |

Except for a `HEAD` response, a server SHOULD send a representation that explains the error and whether it is temporary (RFC 9110 Section 15.6).
`503` MAY carry `Retry-After`, and RFC 9110 notes that a server need not use `503` when overloaded because some servers simply refuse the connection (RFC 9110 Section 15.6.4).
Rate-limit signalling for `429` and `503` is in [[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]].

#### Which responses carry content

| Response | Content | Framing rule |
|---|---|---|
| any `1xx` | never | ends at the empty line (RFC 9112 Section 6.3); no `Content-Length` (RFC 9110 Section 8.6) |
| `204` | never | ends at the empty line; no `Content-Length` (RFC 9110 Section 8.6, RFC 9112 Section 6.3) |
| `304` | never | ends at the empty line; `Content-Length` only if it equals the `200` size (RFC 9110 Section 8.6) |
| `205` | MUST NOT generate content | (RFC 9110 Section 15.3.6) |
| any response to `HEAD` | never | `Content-Length` only if equal to the `GET` size (RFC 9110 Section 8.6) |
| `2xx` to `CONNECT` | none, tunnel mode | server MUST NOT send `Content-Length` (RFC 9110 Section 8.6) or `Transfer-Encoding` (RFC 9112 Section 6.1); a client MUST ignore them (RFC 9112 Section 6.3) |
| everything else | present, possibly zero-length | (RFC 9110 Section 6.4.1) |

When both `Transfer-Encoding` and `Content-Length` arrive, `Transfer-Encoding` overrides, the message ought to be handled as an error because it might be smuggling or splitting, and an intermediary that forwards it MUST first remove `Content-Length` (RFC 9112 Section 6.3); the framing attacks are in [[HTTP-Request-Smuggling-CL-TE-and-Desync-Mechanics]].

### Fields

A field name is case-insensitive (RFC 9110 Section 5.1); a sender MUST NOT generate multiple lines of the same name unless the field is defined as a list (`#rule`), whose lines a recipient MAY combine with `, ` in order; `Set-Cookie` is the well-known exception that cannot be combined (RFC 9110 Section 5.3).
The `Grammar` column is the ABNF from the RFC, and the lab derives "list based" from whether it contains a `#` rule, so `If-Match` (`"*" / #entity-tag`) counts as a list.
For the nine Structured Fields the cell is the RFC 9651 top-level type, which the defining RFCs state in prose rather than ABNF.
The table lists 60 fields; the Registry column equals the IANA HTTP Field Name Registry status (fetched 2026-11-28), where `Accept-Charset` and `Pragma` are deprecated and `Warning` is obsoleted.

| Field | Direction | Grammar | Defined in | Registry | Note |
|---|---|---|---|---|---|
| `Accept` | request | `#( media-range [ weight ] )` | RFC 9110 Section 12.5.1 | permanent | Proactive negotiation with `q` weights |
| `Accept-Charset` | request | `#( ( token / "*" ) [ weight ] )` | RFC 9110 Section 12.5.2 | deprecated | Deprecated in the registry |
| `Accept-Encoding` | request | `#( codings [ weight ] )` | RFC 9110 Section 12.5.3 | permanent | Pair with `Vary: Accept-Encoding` |
| `Accept-Language` | request | `#( language-range [ weight ] )` | RFC 9110 Section 12.5.4 | permanent | Pair with `Vary` |
| `Accept-Patch` | response | `1#media-type` | RFC 5789 Section 3.1 | permanent | SHOULD appear in the `OPTIONS` response for a patchable resource; lists the accepted patch media types |
| `Accept-Ranges` | response | `acceptable-ranges` | RFC 9110 Section 14.3 | permanent | Advertises range units |
| `Age` | response | `delta-seconds` | RFC 9111 Section 5.1 | permanent | Set by caches, in seconds |
| `Allow` | response | `#method` | RFC 9110 Section 10.2.1 | permanent | MUST accompany `405`; a proxy MUST NOT modify it |
| `Authorization` | request | `credentials` | RFC 9110 Section 11.6.2 | permanent | Credentials for the origin |
| `Cache-Control` | both | `#cache-directive` | RFC 9111 Section 5.2 | permanent | Directive list, see the directive table |
| `Connection` | both | `#connection-option` | RFC 9110 Section 7.6.1 | permanent | Hop-by-hop; forbidden in HTTP/2 messages |
| `Content-Encoding` | both | `#content-coding` | RFC 9110 Section 8.4 | permanent | Applied codings, in order |
| `Content-Language` | both | `#language-tag` | RFC 9110 Section 8.5 | permanent | Language tags of the representation |
| `Content-Length` | both | `1*DIGIT` | RFC 9110 Section 8.6 | permanent | Forbidden on 1xx, `204`, and 2xx to `CONNECT` |
| `Content-Location` | both | `absolute-URI / partial-URI` | RFC 9110 Section 8.7 | permanent | Identifier for the content just sent; used by `POST` and `QUERY` |
| `Content-Range` | response | `range-unit SP ( range-resp / unsatisfied-range )` | RFC 9110 Section 14.4 | permanent | On `206`, `416`, and partial `PUT` |
| `Content-Type` | both | `media-type` | RFC 9110 Section 8.3 | permanent | Media type; MUST fail a `QUERY` that lacks it |
| `Cookie` | request | `cookie-string` | RFC 6265 Section 4.2 | permanent | `cookie-pair *( ";" SP cookie-pair )`; the registry entry cites the RFC 6265bis draft, and servers SHOULD NOT rely on the order of pairs |
| `Date` | both | `HTTP-date` | RFC 9110 Section 6.6.1 | permanent | Origin time in `IMF-fixdate` |
| `ETag` | response | `entity-tag` | RFC 9110 Section 8.8.3 | permanent | Validator; strong or weak |
| `Expect` | request | `#expectation` | RFC 9110 Section 10.1.1 | permanent | Only `100-continue` is defined |
| `Expires` | response | `HTTP-date` | RFC 9111 Section 5.3 | permanent | Ignored when `max-age` is present, and by shared caches when `s-maxage` is present |
| `From` | request | `mailbox` | RFC 9110 Section 10.1.2 | permanent | Mailbox of the human operator |
| `Host` | request | `uri-host [ ":" port ]` | RFC 9110 Section 7.2 | permanent | Clients MUST send it in HTTP/1.1 requests; `:authority` carries it in HTTP/2 |
| `If-Match` | request | `"*" / #entity-tag` | RFC 9110 Section 13.1.1 | permanent | Evaluated first; false gives `412` |
| `If-Modified-Since` | request | `HTTP-date` | RFC 9110 Section 13.1.3 | permanent | Only for `GET` and `HEAD`; false gives `304` |
| `If-None-Match` | request | `"*" / #entity-tag` | RFC 9110 Section 13.1.2 | permanent | False gives `304` for `GET` and `HEAD`, else `412` |
| `If-Range` | request | `entity-tag / HTTP-date` | RFC 9110 Section 13.1.5 | permanent | Makes a `Range` conditional; false means full `200` |
| `If-Unmodified-Since` | request | `HTTP-date` | RFC 9110 Section 13.1.4 | permanent | Ignored when `If-Match` is present |
| `Last-Modified` | response | `HTTP-date` | RFC 9110 Section 8.8.2 | permanent | Date validator; input to heuristic freshness |
| `Link` | both | `#link-value` | RFC 8288 Section 3 | permanent | Typed links, e.g. `rel="deprecation"` |
| `Location` | response | `URI-reference` | RFC 9110 Section 10.2.2 | permanent | On `201`, `3xx`, and optionally `QUERY` results |
| `Max-Forwards` | request | `1*DIGIT` | RFC 9110 Section 7.6.2 | permanent | Hop limit for `TRACE` and `OPTIONS` |
| `Pragma` | request | `1#pragma-directive` | RFC 9111 Section 5.4 | deprecated | Deprecated; RFC 9111 has no ABNF, the grammar is RFC 7234 Section 5.4 |
| `Proxy-Authenticate` | response | `#challenge` | RFC 9110 Section 11.7.1 | permanent | MUST accompany `407` |
| `Proxy-Authorization` | request | `credentials` | RFC 9110 Section 11.7.2 | permanent | Credentials for the proxy |
| `Range` | request | `ranges-specifier` | RFC 9110 Section 14.2 | permanent | Only `GET` has range handling in RFC 9110; other methods ignore it |
| `Referer` | request | `absolute-URI / partial-URI` | RFC 9110 Section 10.1.3 | permanent | URI of the referring resource |
| `Retry-After` | response | `HTTP-date / delay-seconds` | RFC 9110 Section 10.2.3 | permanent | Seconds or HTTP-date; `503`, `3xx`, and often `429` |
| `Server` | response | `product *( RWS ( product / comment ) )` | RFC 9110 Section 10.2.4 | permanent | Product tokens of the origin software |
| `Set-Cookie` | response | `set-cookie-string` | RFC 6265 Section 4.1 | permanent | Cannot be combined into one line (RFC 9110 Section 5.3; RFC 6265 Section 3); servers SHOULD NOT send two with the same cookie-name |
| `Sunset` | response | `HTTP-date` | RFC 8594 Section 3 | permanent | HTTP-date, not a Structured Field; no earlier than `Deprecation` |
| `TE` | request | `#t-codings` | RFC 9110 Section 10.1.4 | permanent | In HTTP/2 only the value `trailers` is allowed |
| `Trailer` | both | `#field-name` | RFC 9110 Section 6.6.2 | permanent | Names fields sent after the content |
| `Transfer-Encoding` | both | `#transfer-coding` | RFC 9112 Section 6.1 | permanent | Overrides `Content-Length`; forbidden in HTTP/2 messages |
| `Upgrade` | both | `#protocol` | RFC 9110 Section 7.8 | permanent | MUST accompany `101` and `426` |
| `User-Agent` | request | `product *( RWS ( product / comment ) )` | RFC 9110 Section 10.1.5 | permanent | Product tokens |
| `Vary` | response | `#( "*" / field-name )` | RFC 9110 Section 12.5.5 | permanent | Cache key additions; `*` never matches |
| `Via` | both | `#( received-protocol RWS received-by [ RWS comment ] )` | RFC 9110 Section 7.6.3 | permanent | Intermediary trace |
| `Warning` | response | `1#warning-value` | RFC 9111 Section 5.5 | obsoleted | Obsoleted by RFC 9111, which has no ABNF; the grammar is RFC 7234 Section 5.5 |
| `WWW-Authenticate` | response | `#challenge` | RFC 9110 Section 11.6.1 | permanent | MUST accompany `401` |
| `Accept-Query` | response | `sf-list` | RFC 10008 Section 3 | permanent | Advertises `QUERY` media types; List of Tokens or Strings |
| `Cache-Status` | response | `sf-list` | RFC 9211 | permanent | Per-cache hit and forward detail |
| `Content-Digest` | both | `sf-dictionary` | RFC 9530 Section 2 | permanent | Digest of the message content |
| `Deprecation` | response | `sf-item (Date)` | RFC 9745 Section 2 | permanent | Item of type Date, e.g. `@1688169599` |
| `Priority` | both | `sf-dictionary` | RFC 9218 Section 5 | permanent | Extensible priorities `u` and `i` |
| `Proxy-Status` | response | `sf-list` | RFC 9209 | permanent | Proxy error detail |
| `Repr-Digest` | both | `sf-dictionary` | RFC 9530 Section 3 | permanent | Digest of the selected representation |
| `Signature` | both | `sf-dictionary` | RFC 9421 Section 4.2 | permanent | HTTP message signature |
| `Signature-Input` | both | `sf-dictionary` | RFC 9421 Section 4.1 | permanent | Covered components and parameters |

Field size has no predefined limit in HTTP, but a server that receives a field line, value, or section larger than it will process MUST answer with a `4xx`, because silently ignoring it would raise exposure to request smuggling (RFC 9110 Section 5.4).
Pick `431` for header size (RFC 6585 Section 5), `414` for the target URI (RFC 9110 Section 15.5.15), and `413` for content (RFC 9110 Section 15.5.14).

#### Timestamps

`HTTP-date` is `IMF-fixdate` (`Sun, 06 Nov 1994 08:49:37 GMT`), the obsolete RFC 850 form, or the `asctime` form; a recipient MUST accept all three and a sender MUST generate `IMF-fixdate`, the literal is case sensitive, the `IMF-fixdate` and RFC 850 forms end in the literal `GMT`, and `asctime` has no zone and is assumed UTC (RFC 9110 Section 5.6.7).
A two-digit RFC 850 year that appears more than 50 years in the future means the most recent past year with the same last two digits (RFC 9110 Section 5.6.7).
`Retry-After` is `HTTP-date / delay-seconds`, with `delay-seconds` being `1*DIGIT` (RFC 9110 Section 10.2.3).
`Sunset` is an `HTTP-date`, not a Structured Field, so it uses `IMF-fixdate`, while `Deprecation` is an Item of type Date, written `@1688169599` (RFC 8594 Section 3; RFC 9745 Section 2.1).
The `Sunset` timestamp MUST NOT be earlier than the `Deprecation` timestamp (RFC 9745 Section 4).
The RFC 9745 Section 4 example prints `Sunset: Sun, 30 Jun 2024 23:59:59 UTC`, but the grammar needs `GMT`, so a strict parser rejects the RFC's own example; RFC 8594 prints `GMT` in its examples, and the lab test pins both facts.
The sibling note is [[Deprecation-Header-RFC-9745-and-Sunset-Header-RFC-8594]].

#### Structured Field headers

RFC 9651 (which obsoletes RFC 8941) defines the data model: List, Dictionary, and Item at the top, and bare items of type Integer, Decimal, String, Token, Byte Sequence, Boolean, Date, and Display String (RFC 9651 Section 3).
The registry assigns a top-level type to each field that uses it, and the lab asserts the nine in the table.
A parser works on the combined field value, and "if parsing fails, either the entire field value MUST be ignored ... or alternatively the complete HTTP message MUST be treated as malformed" (RFC 9651 Section 4.2).
Receivers must support at least these sizes: a List of 1024 members, an Inner List of 256 members, 256 parameters per item, keys of 64 characters, a Dictionary of 1024 entries, a String of 1024 characters, a Token of 512 characters, and a Byte Sequence of 16384 octets (RFC 9651 Section 3.1, Section 3.1.1, Section 3.1.2, Section 3.2, Section 3.3.3, Section 3.3.4, Section 3.3.5).
An Integer is limited to fifteen digits, -999,999,999,999,999 to 999,999,999,999,999 (RFC 9651 Section 3.3.1).
The deep treatment is [[Structured-Field-Values-for-HTTP-RFC-9651]].

#### Cache-Control directives

| Scope | Directives (RFC 9111 Section 5.2) |
|---|---|
| Request | `max-age`, `max-stale`, `min-fresh`, `no-cache`, `no-store`, `no-transform`, `only-if-cached` (Section 5.2.1.1 to Section 5.2.1.7) |
| Response | `max-age`, `must-revalidate`, `must-understand`, `no-cache`, `no-store`, `no-transform`, `private`, `proxy-revalidate`, `public`, `s-maxage` (Section 5.2.2.1 to Section 5.2.2.10) |

Freshness lifetime is the first match of `s-maxage` (shared caches), `max-age`, then `Expires` minus `Date`, else a heuristic (RFC 9111 Section 4.2.1).
A heuristic is only allowed on responses without explicit freshness whose status is heuristically cacheable or that are explicitly cacheable, and "a typical setting of this fraction might be 10%" of the time since `Last-Modified` (RFC 9111 Section 4.2.2).
The directive semantics are in [[Cache-Control-Directives-and-Freshness-Lifetime-Calculation]].

### Problem Details

An error body can use the `application/problem+json` media type (RFC 9457 Section 3).
The members are `type` (a URI reference, default `about:blank`, the primary identifier), `status` (advisory, but a generator MUST use the same status code in the HTTP response), `title` (SHOULD NOT change between occurrences except for localization), `detail` (occurrence-specific, consumers SHOULD NOT parse it), and `instance` (RFC 9457 Section 3.1.1 to Section 3.1.5).
A member whose value has the wrong type MUST be ignored, and clients MUST ignore extension members they do not recognize (RFC 9457 Section 3.1, Section 3.2).
With `about:blank`, the `title` SHOULD equal the recommended status phrase (RFC 9457 Section 4.2.1).
A new problem type MUST document a type URI, a title, and the status code it is used with (RFC 9457 Section 4).
Generators are encouraged not to expose implementation details such as a stack dump through the HTTP interface (RFC 9457 Section 5).
FastAPI's built-in `422` body is `{"detail": [...]}` with media type `application/json`, which is not a problem document; the lab pins that (fastapi 0.162.0 fastapi/exception_handlers.py, request_validation_exception_handler).
See [[Problem-Details-for-HTTP-APIs-RFC-9457]] and [[Mapping-Pydantic-Validation-Errors-to-RFC-9457-Problem-Details]].

### One status, three wire forms

HTTP/1.1 writes `status-line = HTTP-version SP status-code SP [ reason-phrase ]`, a server MUST send the space after the code even when the phrase is absent, and a client SHOULD ignore the phrase because it can be translated, overwritten by an intermediary, or dropped when forwarded over another version (RFC 9112 Section 4).
HTTP/2 and HTTP/3 carry a single `:status` pseudo-header that MUST be present in every response, and HTTP/3 "does not define a way to carry the version or reason phrase" (RFC 9113 Section 8.3.2; RFC 9114 Section 4.3.2).
HTTP/2 messages containing `Connection`, `Proxy-Connection`, `Keep-Alive`, `Transfer-Encoding`, or `Upgrade` are malformed, and the only `TE` value allowed is `trailers` (RFC 9113 Section 8.2.2).
Uvicorn 0.54.0 fills the HTTP/1.1 phrase from `http.HTTPStatus(code).phrase` and sends an empty phrase for codes the enum lacks (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, `_get_status_phrase`; uvicorn 0.54.0 uvicorn/protocols/http/httptools_impl.py, `_get_status_line`).
Starlette's `HTTPException` default `detail` is `http.client.responses.get(status_code, "")` (starlette 1.10.0 starlette/exceptions.py, `HTTPException.__init__`).
Both are therefore CPython-version dependent.

### How the frameworks implement the rules

Starlette keeps `Route.methods` as a set and adds `HEAD` whenever `GET` is listed, and its `405` handler sends `Allow` built from that set with `", ".join`, so the order of the values is not specified (starlette 1.10.0 starlette/routing.py, `Route.__init__` and `Route.handle`).
Starlette does not answer `OPTIONS` itself, so a `GET`-only route returns `405` to `OPTIONS` (measured in the lab).
`Response.init_headers` skips the automatic `Content-Length` when the status is below 200 or is `204` or `304` (starlette 1.10.0 starlette/responses.py, `Response.init_headers`); it does not stop you from passing content, which is the `204` trap in Pitfalls.
`starlette.status` renamed `HTTP_413_REQUEST_ENTITY_TOO_LARGE`, `HTTP_414_REQUEST_URI_TOO_LONG`, `HTTP_416_REQUESTED_RANGE_NOT_SATISFIABLE`, and `HTTP_422_UNPROCESSABLE_ENTITY` to the RFC 9110 names and keeps the old names behind a module `__getattr__` that warns with `StarletteDeprecationWarning` (starlette 1.10.0 starlette/status.py, `__getattr__`).
h11 0.16.0 treats `204`, `304`, any `HEAD` response, and `2xx` to `CONNECT` as zero-length bodies regardless of headers, refuses to send `Data` for them, and accepts a `1xx` only as `InformationalResponse` (h11 0.16.0 h11/_connection.py, `_body_framing`; h11 0.16.0 h11/_events.py, `InformationalResponse` and `Response`).
It does not strip a `Content-Length` header that you put on a `204`, which RFC 9110 Section 8.6 forbids (measured in the lab).
The framework internals are in [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]].

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Valid status code range | 100 to 599 inclusive | RFC 9110 Section 15 |
| Status codes assigned in the IANA registry | 64 (table rows), plus unassigned ranges | registry snapshot fetched 2026-11-28 |
| Heuristically cacheable codes | 12 | RFC 9110 Section 15.1 |
| Methods in the IANA registry | 40 names plus `*` | registry snapshot fetched 2026-11-28 |
| Methods defined by RFC 9110 | 8 | RFC 9110 Section 9.1 |
| Recommended minimum URI support | 8000 octets | RFC 9110 Section 4.1 |
| Recommended minimum request-line support | 8000 octets | RFC 9112 Section 3 |
| Predefined field size limit | none; server MUST answer `4xx` if over its own limit | RFC 9110 Section 5.4 |
| HTTP/2 header list size overhead | 32 octets per field line | RFC 9113 Section 6.5.2 (`SETTINGS_MAX_HEADER_LIST_SIZE`) |
| Typical heuristic freshness fraction | 10% of time since `Last-Modified` | RFC 9111 Section 4.2.2 |
| Structured Field Integer range | 15 digits, plus or minus | RFC 9651 Section 3.3.1 |
| Structured Field minimum support | List 1024, Inner List 256, parameters 256, key 64, Dictionary 1024, String 1024, Token 512, Byte Sequence 16384 | RFC 9651 Section 3 |
| `http.HTTPStatus` members | 62 on CPython 3.12.13, 3.13.18, 3.14.6, 3.15.0b3, 3.15.0b3 free-threaded, and 3.15.2 (Homebrew) | measured, `uv run --no-project --python <v> python -c 'import http; print(len(http.HTTPStatus))'`, macOS 27.3 arm64 (Darwin 27.3.0), re-run by the fact-check (as of 2026-11) |
| Table codes absent from `http.HTTPStatus` | `104` and `306` | measured with the same command |
| Lab suite | 46 tests pass in 0.38 s on CPython 3.14.6 (0.72 s on a cold first run) | measured by the fact-check, `uv run --frozen pytest <test> -q`, macOS 27.3 arm64 (Darwin 27.3.0) (as of 2026-11); wall time varies run to run |

## Portability

Each measured cell is the lab test file run under that interpreter, and each cited cell names its specification or source.

| Axis | Value | Proof |
|---|---|---|
| CPython 3.12.13 | 46 passed; `http.HTTPStatus(413).phrase` is `Request Entity Too Large`; four phrases differ from the registry (`413`, `414`, `416`, `422`) plus `418` | ran `uv run --frozen --python 3.12`, macOS 27.3 arm64 |
| CPython 3.13.18 | 46 passed; 413 phrase is `Content Too Large`; only `418` differs | ran `uv run --frozen --python 3.13` |
| CPython 3.14.6 | 46 passed | ran `uv run --frozen --python 3.14` |
| CPython 3.15.2 | 46 passed (Homebrew build, `--python /opt/homebrew/bin/python3.15`) | ran |
| CPython 3.15.0b3 | the pinned `hypothesis` pytest plugin fails to import (`No module named 'hypothesis._native'`), so the suite did not start; not a lab failure | ran, failed before collection |
| CPython 3.15.0b3 free-threaded | 46 passed with `sys._is_gil_enabled()` false; installed only the packages the test imports, at the pinned versions, because `uv sync` could not build `aioquic` or find a `psycopg-binary` wheel | ran with a partial install |
| starlette 1.10.0, uvicorn 0.54.0, h11 0.16.0, httpx 0.28.1, fastapi 0.162.0 | pinned in `labs/pyproject.toml`; the same versions in every passing run | read and ran |
| Uvicorn h11 and httptools protocol classes | both build the phrase from `http.HTTPStatus` | read the two files above |
| Hypercorn 0.18.0 | HTTP/1.1 status line has an empty phrase (`HTTP/1.1 413 `) on every CPython, because it builds `h11.Response` without `reason` and h11's default is `b""` | read: hypercorn 0.18.0 hypercorn/protocol/h11.py, `H11Protocol.stream_send`; h11 0.16.0 h11/_events.py, `_ResponseBase.__init__`; not run |
| Granian 2.8.7 | HTTP/1.1 phrase comes from the Rust `http` 1.5.0 table, not CPython: `413 Payload Too Large`, `422 Unprocessable Entity`, `418 I'm a teapot`, and `<none>` for a code the table lacks | read: Granian sets no `ReasonPhrase` (src at tag v2.8.7, Cargo.lock pins hyper 1.12.0, http 1.5.0); hyper 1.12.0 src/proto/h1/role.rs, `Server::encode`; http 1.5.0 src/status.rs; not run |
| HTTP/1.1 | status-line with optional phrase and mandatory trailing space | RFC 9112 Section 4 |
| HTTP/2 | `:status` only; `Connection`, `Transfer-Encoding`, `Upgrade` forbidden | RFC 9113 Section 8.3.2, Section 8.2.2 |
| HTTP/3 over QUIC | `:status` only; no reason phrase | RFC 9114 Section 4.3.2 |

The practical rule that falls out of the matrix: assert on numeric codes, never on phrases, and never let a test depend on the stdlib phrase, because the same application prints a different status line on 3.12 and 3.13.

## Worked example

The implementation is [implementation](../labs/src/api_labs/f27_reference/reference_table.py) for the tables and [conformance](../labs/src/api_labs/f27_reference/conformance.py) for the linter and field parsers, and the test is [test](../labs/tests/f27_reference/test_http_methods_status_codes_and_headers_complete_reference_rfc_9110_to_rfc_10008.py).
The table module defines one frozen dataclass per row kind.
These two excerpts are byte-identical to the lab file, the status row and the class fallback:

```python
@dataclass(frozen=True, slots=True)
class Status:
    """One row of the status code table.

    `required` lists fields the status code obliges the sender to include (MUST).
    `expected` lists fields the specification says SHOULD accompany the status code.
    """

    code: int
    phrase: str
    ref: str
    heuristic: bool = False
    no_content: bool = False
    content_length_forbidden: bool = False
    required: tuple[str, ...] = ()
    expected: tuple[str, ...] = ()
    registry: Literal["permanent", "temporary", "obsoleted", "unused"] = "permanent"

    @property
    def final(self) -> bool:
        """A final response is any non-1xx response (RFC 9110 Section 15)."""
        return self.code >= 200
```

```python
def effective_status(code: int) -> int:
    """How a client must treat a code it does not recognize (RFC 9110 Section 15).

    An unregistered code is equivalent to the x00 code of its class, and a value outside
    100..599 is processed as 5xx; 500 is the canonical 5xx.
    """
    if code in STATUS_BY_CODE:
        return code
    cls = status_class(code)
    return 500 if cls is None else cls * 100
```

The linter joins method, status, fields, and content, and returns only requirements the RFCs state.
This is the full function, byte-identical to the lab file:

```python
def lint_response(
    method: str,
    status: int,
    headers: Sequence[tuple[str, str]],
    body: bytes,
) -> list[Violation]:
    """Report the requirements a response breaks, from the table rows for its status code."""
    out: list[Violation] = []
    fields = _names(headers)
    if status_class(status) is None:
        return [Violation("status outside 100..599", "MUST", "RFC 9110 Section 15")]
    row = STATUS_BY_CODE.get(status)
    tunnel = method == "CONNECT" and 200 <= status < 300
    if body and (
        (row is not None and row.no_content) or method == "HEAD" or tunnel or status < 200
    ):
        out.append(Violation("content in a contentless response", "MUST", _ref(status)))
    if "content-length" in fields and (
        (row is not None and row.content_length_forbidden) or tunnel or status < 200
    ):
        out.append(Violation("Content-Length forbidden", "MUST", "RFC 9110 Section 8.6"))
    if "transfer-encoding" in fields and tunnel:
        out.append(Violation("Transfer-Encoding on CONNECT 2xx", "MUST", "RFC 9110 Section 9.3.6"))
    if row is not None:
        out.extend(
            Violation(f"missing {name}", "MUST", row.ref)
            for name in row.required
            if name.lower() not in fields
        )
        out.extend(
            Violation(f"missing {name}", "SHOULD", row.ref)
            for name in row.expected
            if name.lower() not in fields and not (status == 416 and method != "GET")
        )
    multipart = "multipart/byteranges" in fields.get("content-type", "")
    if status == 206 and "content-range" not in fields and not multipart:
        out.append(Violation("206 without Content-Range", "MUST", "RFC 9110 Section 15.3.7.1"))
    if status == 201 and method == "POST" and "location" not in fields:
        out.append(Violation("missing Location", "SHOULD", "RFC 9110 Section 9.3.3"))
    return out
```

The date parser is strict by design, which is how the RFC 9745 example is caught:

```python
def parse_http_date(text: str, *, now: datetime) -> datetime:
    """Parse an HTTP-date, accepting all three formats (RFC 9110 Section 5.6.7).

    The match is case sensitive and the zone must be the literal `GMT`, so the `UTC` suffix
    printed in the RFC 9745 Section 4 example is rejected.
    `now` resolves the two-digit year of the obsolete RFC 850 format.
    """
    if m := _IMF.fullmatch(text):
        day, mon, year, h, mi, s = m.group(2, 3, 4, 5, 6, 7)
        return _build(int(year), mon, day, h, mi, s)
    if m := _ASCTIME.fullmatch(text):
        mon, day, h, mi, s, year = m.group(2, 3, 4, 5, 6, 7)
        return _build(int(year), mon, day.strip(), h, mi, s)
    if m := _RFC850.fullmatch(text):
        day, mon, yy, h, mi, s = m.group(2, 3, 4, 5, 6, 7)
        year = (now.year // 100) * 100 + int(yy)
        candidate = _build(year, mon, day, h, mi, s)
        limit = (now.year + 50, now.month, now.day, now.hour, now.minute, now.second)
        stamp = (candidate.year, candidate.month, candidate.day)
        if (*stamp, candidate.hour, candidate.minute, candidate.second) > limit:
            candidate = _build(year - 100, mon, day, h, mi, s)
        return candidate
    raise FieldSyntaxError(f"not an HTTP-date: {text!r}")
```

The 46 tests are grouped by what they prove:

| Test group | What breaks it |
|---|---|
| table equals IANA snapshot (status, method flags, field status, Structured types) | any edited phrase, flag, or registry status |
| stdlib comparison keyed by CPython version | a new `http.HTTPStatus` rename or a table phrase edit |
| class fallback, date formats, `Retry-After`, `Sunset` versus `Deprecation` | a lenient parser that accepts `UTC` |
| `QUERY`: `Accept-Query` matching, retryability, cache key, normalization hazard | a cache key that ignores content |
| linter rules (13 parametrized violations, conforming responses, MUST versus SHOULD) | a dropped rule or a wrong level |
| Starlette, FastAPI, uvicorn, h11 behavior | a library change in `Allow`, `204`, `422`, phrase, or framing |

Captured output, run from the `labs/` workspace by the fact-check (CPython 3.14.6, macOS 27.3 arm64, Darwin 27.3.0, as of 2026-11):

```text
$ cd labs && uv run --frozen pytest tests/f27_reference/test_http_methods_status_codes_and_headers_complete_reference_rfc_9110_to_rfc_10008.py -q
..............................................                           [100%]
46 passed in 0.38s
```

Two observations from real runs that shaped the tests.
First, `Route` in Starlette 1.10.0 produced `Allow: HEAD, GET` for a `GET`-only route in one run, so the test compares the set and not the string.
Second, `Response("x", status_code=204)` reaches the ASGI server with the body intact, and the lab linter flags it; only the server layer refuses it (h11 raises `LocalProtocolError: Too much data for declared Content-Length`).

## Pitfalls

> [!warning] A `204` or `304` that carries content or `Content-Length`
> Trigger: a handler returns `Response("x", status_code=204)` or sets `Content-Length: 0` on a `204`.
> Symptom: h11 0.16.0 raises `LocalProtocolError: Too much data for declared Content-Length` when the data is sent, and it also writes a `Content-Length: 1` header on a `204` without complaint, which RFC 9110 Section 8.6 forbids; the lab pins both.
> Fix: return `Response(status_code=204)` with no content, and lint every response against the table in tests (RFC 9110 Section 6.4.1, Section 8.6).

> [!warning] Asserting on reason phrases
> Trigger: a test or client compares `resp.reason_phrase` or `HTTPException(413).detail` to a literal.
> Symptom: the same code prints `Request Entity Too Large` on CPython 3.12.13 and `Content Too Large` on 3.13.18, and starlette 1.10.0 and uvicorn 0.54.0 pass the stdlib text through; the lab pins both.
> Fix: assert on integers, and treat the phrase as decoration, as RFC 9112 Section 4 tells clients to.

> [!warning] A strict parser rejects the RFC 9745 `Sunset` example
> Trigger: copying `Sunset: Sun, 30 Jun 2024 23:59:59 UTC` from RFC 9745 Section 4.
> Symptom: the value does not match `IMF-fixdate`, whose zone is the literal `GMT` (RFC 9110 Section 5.6.7), so a strict client drops the sunset date; RFC 8594 uses `GMT` in its examples.
> Fix: emit `GMT`, and parse `Sunset` as an `HTTP-date` and `Deprecation` as a Structured Date, never the other way round.

> [!warning] `405` without `Allow`, `401` without `WWW-Authenticate`, `426` without `Upgrade`
> Trigger: a hand-written handler returns the code with a JSON body but no required field.
> Symptom: RFC 9110 says the server MUST send the field, so generic clients and caches cannot act on the response; Starlette's router sends `Allow` for you, a custom `405` does not (RFC 9110 Section 15.5.6, Section 15.5.2, Section 15.5.22).
> Fix: build these responses through one helper that the linter covers.

> [!warning] Redirecting a `POST` with `301` or `302`
> Trigger: an API moves an endpoint and answers `301` to `POST /orders`.
> Symptom: a user agent MAY change the method to `GET`, so the order body is dropped and the retry is a read (RFC 9110 Section 15.4.2).
> Fix: use `308` or `307` to preserve the method, and `303` only when you want the client to `GET` a result.

> [!warning] Heuristic caching of a `404` or `405`
> Trigger: a `404` with no `Cache-Control`, followed by a deploy that creates the resource.
> Symptom: `404`, `405`, `410`, `414`, and `501` are heuristically cacheable, so a shared cache may keep serving the error (RFC 9110 Section 15.1; RFC 9111 Section 4.2.2).
> Fix: send `Cache-Control: no-store` or an explicit short `max-age` on error responses that must not stick.

> [!warning] Treating `422` and `400` as interchangeable for a body that parses
> Trigger: a `QUERY` or `POST` whose JSON is well formed but whose query cannot run.
> Symptom: RFC 10008 Section 2.1 separates a missing media type (`4xx`), an unsupported one (`415`), content inconsistent with its type (`400`), and a well-typed but unprocessable query (`422`); collapsing them removes the client's only machine-readable signal.
> Fix: follow that decision list, and publish `Accept-Query` so `415` is actionable.

> [!warning] Normalizing `QUERY` content in a cache
> Trigger: a cache canonicalizes `application/json` bodies before keying.
> Symptom: `{"a":1,"a":2}` and `{"a":2}` get the same key in the lab's normalizer, but a resource that rejects duplicate keys would answer them differently, which is the false-positive RFC 10008 Section 4 warns about.
> Fix: normalize only what the resource's own parser also treats as equal, or key on the exact bytes.

## Security and robustness

- **Method confusion.** Safe methods must not change state, because crawlers, prefetchers, and link checkers call them without asking (RFC 9110 Section 9.2.1); an action selected by a query parameter such as `page?do=delete` MUST be disabled when reached by a safe method (RFC 9110 Section 9.2.1).
- **`TRACE` and `CONNECT`.** `TRACE` reflects the request, so credentials and cookies must never be sent in it (RFC 9110 Section 9.3.8); `CONNECT` to an arbitrary port can relay spam to port 25, so a proxy SHOULD restrict it to known ports (RFC 9110 Section 9.3.6).
- **Content on `GET`, `HEAD`, and `DELETE`.** Some implementations reject such requests as a smuggling vector, so do not rely on a body there (RFC 9110 Section 9.3.1); use `QUERY` or `POST` instead.
- **Existence hiding.** A server may answer `404` instead of `403` to hide a forbidden resource (RFC 9110 Section 15.5.4); decide per resource class and apply it consistently, because a mixed policy is itself an oracle.
  The authorization angle is in [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]].
- **Oversized input.** A `4xx` is mandatory for fields over your limit (RFC 9110 Section 5.4), `416` is also the answer for abusive range sets (RFC 9110 Section 15.5.17), and `431`, `414`, and `413` name the three size classes.
- **Cache invalidation scope.** A cache MUST NOT invalidate a URI whose origin differs from the target, which blocks a denial of service through `Location` (RFC 9111 Section 4.4).
- **Problem details.** RFC 9457 Section 5 encourages generators not to expose implementation details such as stack dumps, so keep stack traces and internal identifiers out of `detail` and extensions, and keep `status` equal to the real status (RFC 9457 Section 3.1.2).
- **`QUERY` secrets.** If a server assigns a URI to a temporary resource holding `QUERY` results (for `Location` or `Content-Location`) and the request contains sensitive information that cannot be logged, that URI SHOULD NOT include any sensitive portions of the request content (RFC 10008 Section 4).
- **Early data.** A `425` lets an origin refuse a request that might be a replay of TLS early data (RFC 8470 Section 5.2), see [[TLS-Session-Resumption-0-RTT-Early-Data-and-425-Too-Early]].
- **Framing.** A server MAY reject a request carrying both `Transfer-Encoding` and `Content-Length`, and MUST close the connection after responding either way (RFC 9112 Section 6.1); a request with an invalid `Content-Length` MUST get `400` and a close, and a proxy that receives a response with an invalid `Content-Length` MUST close the upstream connection and send `502` (RFC 9112 Section 6.3).
- **Defense in depth.** Run the linter in contract tests, in a gateway canary, and against the OpenAPI examples, so a missing `Allow` or a stray `204` body is a failed build, not a customer report.

## The principal's view

The decision a staff-plus engineer makes about this topic is where the table lives and who may deviate from it.
The RFC 9110 table is the floor that every client, proxy, and cache already assumes, so an API that deviates (a `200` with an error body, a `POST` used for a pure read, a `404` that means "forbidden" only sometimes) pays for it in every intermediary that now guesses.
The organizational choice is one shared status and header profile, enforced by a linter in CI and a response canary in production, instead of one profile per team.
The trade-off is rigidity: the table says nothing about business errors, so teams still need a problem-type registry (RFC 9457) and a retry contract, and those are the places to spend design effort.
For reads that cannot fit a URI, adopt `QUERY` where the clients and intermediaries are yours and fall back to `POST` with an explicit `Content-Location` elsewhere, accepting that caches key on content and that a browser needs a preflight (RFC 10008 Section 2.7, Section 4).
Choose a different paradigm when the status code is not carrying the meaning: gRPC maps errors to its own status space ([[gRPC-and-Protocol-Buffers]]), and a GraphQL endpoint answers `200` for partial failures by design, so a table-driven linter is the wrong tool there.
Pin the Python minor version of the serving image, because wire phrases and exception defaults change between 3.12 and 3.13 even though the protocol does not.
The cross-guideline view of which codes to prefer is in [[Google-AIP-Microsoft-Zalando-and-Stripe-Guidelines-Cross-Reference-Matrix]].

## Interview questions

> [!question] L5: Why is `PUT` idempotent but not safe, and does a second `DELETE` returning `404` violate idempotency?
>
> > [!success]- Answer
> > Safe means the client does not request or expect a state change, and `PUT` requests one, so it is not safe (RFC 9110 Section 9.2.1).
> > Idempotent means the intended effect of N identical requests equals that of one, and replacing a state with the same state again has the same intended effect (RFC 9110 Section 9.2.2).
> > The property is about the effect the client asked for, not the response, so the second `DELETE` may get `404` and the method is still idempotent (RFC 9110 Section 9.2.2: "though the response might differ").
> > Idempotency is what allows an automatic retry after a connection failure before the response is read.
> >
> > Follow-up: which proxies may retry a `POST`, and what does an `Idempotency-Key` change?

> [!question] L5: A client gets `471`.
> What must it do?
>
> > [!success]- Answer
> > It must understand the class from the first digit and treat the response as the `x00` of that class, so `400` here (RFC 9110 Section 15).
> > The lab's `effective_status(471)` returns `400`, and `effective_status(600)` returns `500` because a value outside 100..599 is invalid and is processed as a `5xx`.
> >
> > Follow-up: what should a gateway do with a `299` that it does not recognize?

> [!question] L5: What is the difference between `401` and `403`, and which header is mandatory?
>
> > [!success]- Answer
> > `401` means the request lacks valid credentials, and the server MUST send `WWW-Authenticate` with at least one challenge (RFC 9110 Section 15.5.2).
> > `403` means the server understood the request and refuses it, and the client SHOULD NOT automatically repeat it with the same credentials (RFC 9110 Section 15.5.4).
> > A `403` may be disguised as `404` to hide existence (RFC 9110 Section 15.5.4).
> >
> > Follow-up: what should a proxy send instead of `401`?

> [!question] L5: Predict the output.
> What does this print, and why?
>
> ```python
> from api_labs.f27_reference.conformance import lint_response
> print(lint_response("GET", 204, [("Content-Length", "0")], b""))
> ```
>
> > [!success]- Answer
> > It prints `[Violation(rule='Content-Length forbidden', level='MUST', ref='RFC 9110 Section 8.6')]`, which I captured by running it.
> > A `204` ends at the end of the header section and a server MUST NOT send `Content-Length` in a `1xx` or `204` response, even a zero one.
> > The body is empty, so the content rule does not fire.
> >
> > Follow-up: what changes if the status is `304` and the value equals the size of the `200` representation?

> [!question] L6: Debug this API.
> `POST /orders` returns `405` with a JSON body and no `Allow`, `DELETE /orders/1` returns `204` with `{}`, a successful `POST /orders` returns `201` with no `Location`, and `Sunset` is `Sun, 30 Jun 2024 23:59:59 UTC`.
> What is wrong?
>
> > [!success]- Answer
> > The `405` MUST carry `Allow`, and an empty value is valid when the resource allows nothing (RFC 9110 Section 15.5.6, Section 10.2.1).
> > The `204` must not carry content, and the lab linter reports `content in a contentless response` for it; h11 would also refuse to send it (RFC 9110 Section 6.4.1).
> > The `201` to a `POST` SHOULD carry `Location` for the primary resource (RFC 9110 Section 9.3.3), which the linter reports as a `SHOULD`.
> > The `Sunset` value must be an `HTTP-date`, whose zone is the literal `GMT`, so `UTC` makes it invalid (RFC 8594 Section 3; RFC 9110 Section 5.6.7).
> > Route all four through one response helper and lint it in tests.
> >
> > Follow-up: which of the four is a `MUST` violation and which is a `SHOULD`?

> [!question] L6: Why can a `301` break a `POST` API and what do you use instead?
>
> > [!success]- Answer
> > For historical reasons a user agent MAY turn the `POST` into a `GET` after `301` or `302`, so the body is lost (RFC 9110 Section 15.4.2, Section 15.4.3).
> > `307` forbids the method change (RFC 9110 Section 15.4.8), and `308` is its method-preserving permanent sibling (RFC 9110 Section 15.4; RFC 7538).
> > `303` is the correct answer when the server wants the client to `GET` a result resource (RFC 9110 Section 15.4.4).
> > RFC 10008 Section 2.5 states that the `POST` exceptions do not apply to `QUERY`.
> >
> > Follow-up: which of the five redirect codes are heuristically cacheable?

> [!question] L6: Which status codes can a shared cache reuse without any `Cache-Control`, and why is that dangerous for error pages?
>
> > [!success]- Answer
> > The heuristically cacheable set is `200`, `203`, `204`, `206`, `300`, `301`, `308`, `404`, `405`, `410`, `414`, and `501` (RFC 9110 Section 15.1).
> > A cache may assign a heuristic lifetime, typically a fraction such as 10% of the time since `Last-Modified`, only when no explicit expiry exists (RFC 9111 Section 4.2.2).
> > A bare `404` can therefore outlive the deploy that fixes it, so error responses that must not stick need `no-store` or a short `max-age`.
> >
> > Follow-up: how does `Vary: *` change what a cache can do?

> [!question] L6: The same FastAPI app reports `Request Entity Too Large` in staging and `Content Too Large` in production.
> What explains it?
>
> > [!success]- Answer
> > Uvicorn 0.54.0 and Starlette 1.10.0 take the phrase and the default `detail` from the stdlib, and CPython 3.13 changed those strings to the RFC 9110 names, so the two images run different minor versions (measured: 3.12.13 versus 3.13.18).
> > The phrase is not part of the protocol, HTTP/2 and HTTP/3 have none, and clients SHOULD ignore it (RFC 9112 Section 4; RFC 9113 Section 8.3.2).
> > Fix the tests to use the number and pin one Python minor.
> >
> > Follow-up: how would you detect a change like this before production?

> [!question] L7: Should the organization adopt `QUERY` for search endpoints?
>
> > [!success]- Answer
> > Yes where you control the client and the intermediaries, because it makes a read with a body safe, idempotent, retryable, and cacheable (RFC 10008 Section 1, Section 2).
> > The costs are a cache key that includes the content, so a cache must read the body first (RFC 10008 Section 2.7), a CORS preflight in browsers (RFC 10008 Section 4), and servers that do not implement it, which SHOULD answer `501` (or `405` if the method is recognized but not allowed for the resource) (RFC 9110 Section 9.1).
> > Keep a `POST` fallback with `Content-Location`, advertise the media types with `Accept-Query`, and return a `Location` URI so repeat reads can use `GET` (RFC 10008 Section 2.4, Section 3).
> >
> > Follow-up: what normalization is safe for a JSON `QUERY` cache key?

> [!question] L7: How would you make this reference table an enforced standard instead of a wiki page?
>
> > [!success]- Answer
> > Encode rows as data, check them against the IANA registries and the pinned frameworks in a test, and generate the human table from the data, as this lab does.
> > Run a response linter in contract tests and in a gateway canary, with `MUST` violations failing the build and `SHOULD` violations as warnings.
> > Version the profile, because registries and library defaults move: this lab has a `104` row whose registry entry says it expires 2026-11-13 and is still listed (as of 2026-11), and CPython renamed four phrases between 3.12 and 3.13.
> > Own exceptions explicitly, with an owner and an expiry, instead of letting each team drift.
> >
> > Follow-up: what would the linter need to check for `207` and `202`, which have no fixed fields?

## Related

Prerequisites: [[Project-6-Contract-First-Governance-CI-Pipeline-Linter-Breaking-Diff-and-Schemathesis-Harness]]

Next: [[Google-AIP-Microsoft-Zalando-and-Stripe-Guidelines-Cross-Reference-Matrix]]

See also: [[REST-APIs]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]], [[HTTP-Message-Abstraction-RFC-9110]], [[HTTP-Method-Semantics-Safety-and-Idempotency-Invariants]], [[HTTP-Status-Code-Taxonomy-and-Selection-Decision-Trees]], [[The-HTTP-QUERY-Method-Safe-Requests-with-Bodies-RFC-10008]], [[Problem-Details-for-HTTP-APIs-RFC-9457]], [[Structured-Field-Values-for-HTTP-RFC-9651]], [[Deprecation-Header-RFC-9745-and-Sunset-Header-RFC-8594]], [[Conditional-GET-Revalidation-and-304-Not-Modified]], [[Range-Requests-Partial-Content-and-206-Semantics]], [[Hop-by-Hop-vs-End-to-End-Headers-and-Connection-Header-Abuse]], [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]], [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]], [[Numbers-Every-API-Engineer-Should-Know-Latencies-Limits-and-Throughput]], [[API-Engineering-Glossary]], [[OpenAPI-3-0-vs-3-1-vs-3-2-and-JSON-Schema-2020-12-Syntax-Reference]], [[Pydantic-v2-ConfigDict-Validators-Serializers-and-Types-Cheat-Sheet]], [[SQLAlchemy-2-x-Async-Query-Loading-Locking-and-Pool-Reference]], [[API-Engineering-Study-Plans-and-Reading-Paths-by-Role-and-Level]]

- Lab: `labs/tests/f27_reference/test_http_methods_status_codes_and_headers_complete_reference_rfc_9110_to_rfc_10008.py`

## Further reading

- [RFC 9110: HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.html): Section 9 (methods), Section 15 (status codes), and Section 5.6.7 (timestamps) are the source of most rows.
- [RFC 9111: HTTP Caching](https://www.rfc-editor.org/rfc/rfc9111.html): freshness, heuristics, invalidation, and the `Cache-Control` directives.
- [RFC 9112: HTTP/1.1](https://www.rfc-editor.org/rfc/rfc9112.html): status-line, message body length, and request smuggling considerations.
- [RFC 9113: HTTP/2](https://www.rfc-editor.org/rfc/rfc9113.html): `:status`, forbidden connection-specific fields, and header list size.
- [RFC 9114: HTTP/3](https://www.rfc-editor.org/rfc/rfc9114.html): response pseudo-headers with no reason phrase.
- [RFC 9457: Problem Details for HTTP APIs](https://www.rfc-editor.org/rfc/rfc9457.html): the error body members and the type registry.
- [RFC 9651: Structured Field Values for HTTP](https://www.rfc-editor.org/rfc/rfc9651.html): the typed field grammar and the parse-failure rule.
- [RFC 9745: The Deprecation HTTP Response Header Field](https://www.rfc-editor.org/rfc/rfc9745.html): lifecycle signalling and its relation to `Sunset`.
- [RFC 8594: The Sunset HTTP Header Field](https://www.rfc-editor.org/rfc/rfc8594.html): the `HTTP-date` based retirement signal.
- [RFC 10008: The HTTP QUERY Method](https://www.rfc-editor.org/rfc/rfc10008.html): the safe, idempotent method with content and `Accept-Query`.
- [RFC 5789: PATCH Method for HTTP](https://www.rfc-editor.org/rfc/rfc5789.html): atomic partial update and `Accept-Patch`.
- [RFC 6585: Additional HTTP Status Codes](https://www.rfc-editor.org/rfc/rfc6585.html): `428`, `429`, `431`, and `511`.
- [IANA HTTP Status Code Registry](https://www.iana.org/assignments/http-status-codes/http-status-codes.xhtml), [HTTP Method Registry](https://www.iana.org/assignments/http-methods/http-methods.xhtml), and [HTTP Field Name Registry](https://www.iana.org/assignments/http-fields/http-fields.xhtml): the registries the lab snapshot was taken from.
