---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://google.aip.dev/122"
  - "https://google.aip.dev/126"
  - "https://google.aip.dev/133"
  - "https://google.aip.dev/134"
  - "https://google.aip.dev/135"
  - "https://google.aip.dev/136"
  - "https://google.aip.dev/140"
  - "https://google.aip.dev/141"
  - "https://google.aip.dev/142"
  - "https://google.aip.dev/151"
  - "https://google.aip.dev/154"
  - "https://google.aip.dev/155"
  - "https://google.aip.dev/158"
  - "https://google.aip.dev/160"
  - "https://google.aip.dev/185"
  - "https://google.aip.dev/193"
  - "https://google.aip.dev/194"
  - "https://raw.githubusercontent.com/googleapis/googleapis/master/google/rpc/code.proto"
  - "https://protobuf.dev/programming-guides/json/"
  - "https://raw.githubusercontent.com/microsoft/api-guidelines/vNext/azure/Guidelines.md"
  - "https://raw.githubusercontent.com/microsoft/api-guidelines/vNext/Guidelines.md"
  - "https://opensource.zalando.com/restful-api-guidelines/"
  - "https://docs.stripe.com/api.md"
  - "https://docs.stripe.com/api/pagination.md"
  - "https://docs.stripe.com/api/errors.md"
  - "https://docs.stripe.com/api/idempotent_requests.md"
  - "https://docs.stripe.com/api/versioning.md"
  - "https://docs.stripe.com/api/metadata.md"
  - "https://docs.stripe.com/api/expanding_objects.md"
  - "https://docs.stripe.com/api/request_ids.md"
  - "https://docs.stripe.com/api/payment_intents/capture.md"
  - "https://docs.stripe.com/api/customers/delete.md"
  - "https://docs.stripe.com/rate-limits.md"
  - "https://docs.stripe.com/error-low-level.md"
  - "https://docs.stripe.com/error-codes.md"
  - "https://docs.stripe.com/api-v2-overview.md"
  - "https://docs.stripe.com/currencies.md"
  - "https://github.com/googleapis/api-linter"
  - "https://www.rfc-editor.org/rfc/rfc3339.html"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://www.rfc-editor.org/rfc/rfc7396.html"
  - "https://www.rfc-editor.org/rfc/rfc8594.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://www.rfc-editor.org/rfc/rfc9745.html"
---

# API Design Guidelines Cross-Reference Matrix: Side-by-Side Comparison of Google AIPs, Microsoft Azure, Zalando, and Stripe Conventions

> [!summary] Claim
> The four guides agree on very little at the byte level (member case, pagination envelope, error envelope, idempotency carrier, version carrier all differ) but each decision is a fixed point you can look up, so a design review should treat "which guide are we speaking" as the first question and then check every row of the matrix against that one dialect.

Part of [Reference](README.md) in [API Engineering](../README.md).

All four guides are read as of 2026-11: the Azure guidelines change history ends at 2026-Oct-22, the Zalando page footer says `Last updated 2026-09-29`, and the Stripe versioning page names `2026-11-18.endive` as the current version.
The Google AIPs are individually dated; the dates are quoted where they matter.
The matrix describes what the published documents say.
It does not describe how any vendor's production servers actually behave.

## TL;DR

- Mechanism: each guide fixes one concrete wire choice per axis (for example list continuation is `page_token` for Google, `nextLink` for Azure, `cursor` plus `next` for Zalando, `starting_after` plus `has_more` for Stripe), and the choices do not compose across guides.
- Contract rule: pick one dialect per API surface, state it in the contract, and lint against that dialect only; never mix `snake_case` and `camelCase` members, or two pagination envelopes, inside one surface.
- Trap: the same word means different things (`PATCH` with `null` deletes a member under JSON Merge Patch, means "clear to default" only when a mask lists it under Google, and Stripe v1 form encoding has no `null` literal), so porting a client between guides silently changes semantics.
- Portability: the lab module is pure standard library and was run on one interpreter only (CPython 3.14.6, macOS); the guides themselves are transport-neutral except Google (which defines an HTTP/1.1+JSON error mapping next to the gRPC one) and Stripe v1 (form-encoded requests).
- When not to use: this matrix is a lookup aid for design review and migration; it is not a style guide to adopt wholesale, and it says nothing about behavior the guides leave unstated (cells marked `unstated` or `none_documented`).

## Mental model

```mermaid
flowchart LR
    Op["Logical operation<br/>list, create, update, retry, version"] --> D{"Which guide<br/>owns this surface?"}
    D -->|"AIP"| A["page_size and page_token<br/>request_id in body<br/>v1 in the path<br/>error.status NOT_FOUND"]
    D -->|"Azure"| Z["maxpagesize and nextLink<br/>Repeatability headers<br/>api-version query<br/>x-ms-error-code header"]
    D -->|"Zalando"| N["cursor, limit, next<br/>Idempotency-Key header<br/>media type version<br/>application/problem+json"]
    D -->|"Stripe"| S["limit, starting_after, has_more<br/>Idempotency-Key header<br/>Stripe-Version header<br/>error.type and code"]
    A --> W["Wire bytes differ<br/>for the same intent"]
    Z --> W
    N --> W
    S --> W
```

A logical operation (page through a collection, retry a create safely, pin a version, report a missing resource) has one intent and four wire encodings.
The decision node is not a runtime branch: it is the one-time choice of guide for an API surface, after which every arrow on that guide's side is fixed.
The matrix in this note is the table of those arrows, and the lab functions in `guideline_matrix.py` execute each arrow so that the table and the code can disagree in a test.

## How it works

The matrix has twenty dimensions.
Each cell names the rule that was read: an AIP number, a Zalando rule number (the number in the anchor of the published page, for example `#118`), an Azure anchor name from `azure/Guidelines.md`, a Stripe documentation page, or a Google protocol file.
Where the pages read do not take a position the cell says `unstated` (the guide could not be shown to be silent everywhere) or `none_documented` (nothing found on the pages fetched).
Three absences were re-checked on 2026-11-28 by fetching the pages and searching their text: AIP-155 mentions no request-id header (only the `request_id` message field), none of the Stripe API pages fetched (`/api`, `/api/pagination`, `/api/errors`, `/api/idempotent_requests`, `/api/versioning`, `/api/request_ids`, `/api/customers/delete`, `/api/payment_intents/capture`, `/error-codes`) mentions `If-Match`, `ETag`, or a long-running operation resource, and the Stripe delete page says only that a nonexistent customer id "raises an error".
These are statements about those pages on that date, not about every Stripe endpoint.

### Naming and data formats

| Dimension | Google AIP | Azure | Zalando | Stripe |
|---|---|---|---|---|
| JSON member case | `lowerCamelCase` on the wire, `lower_snake_case` in `.proto` (AIP-140; protobuf JSON mapping) | camel case, do not upper-case acronyms (`json-field-name-casing`) | `snake_case`, regex `^[a-z_][a-z_0-9]*$` (rule 118) | `snake_case`, observed (`has_more`, `starting_after`), no stated rule |
| Query parameter case | remaining request fields map to query parameters (AIP-133), casing unstated | camel case, legacy kebab only for compatibility (`http-query-names-casing`) | `snake_case` (rule 130) | `snake_case`, observed |
| Path segment case | plural collection ids matching `[a-z][a-zA-Z0-9]*` (AIP-122) | kebab-case preferred, camel case allowed, service-defined segments case-sensitive (`http-url-casing`, `http-url-case-sensitivity`) | kebab-case, regex `^[a-z][a-z\-0-9]*$`, plural (rules 129, 134) | `snake_case` plural nouns such as `/v1/payment_intents`, observed |
| Enum values | `UPPER_SNAKE_CASE` (AIP-126) | extensible enums, `x-ms-enum` with `modelAsString` (`versioning-use-extensible-enums`) | `UPPER_SNAKE_CASE` strings (rule 240) | lower snake strings such as `card_error`, observed |
| Timestamps | `google.protobuf.Timestamp`, field suffix `_time`, imperative not past tense (AIP-142); JSON uses RFC 3339 (protobuf JSON mapping) | RFC 3339 (`json-date-time-is-rfc3339`); header dates use IMF-fixdate (`http-header-date-values`) | RFC 3339 `date-time` with upper-case `T` and `Z`; names carry a type word or the `_at` suffix (rules 169, 235) | integer Unix seconds, for example `"created": 1405641735` |
| Money | `google.type.Money` named as the specialized quantity message (AIP-141) | no money or currency rule in `azure/Guidelines.md` (full-text search) | common money object with decimal `amount` and `currency` (rule 173) | integer minor units: `1099` is 10.99 USD, `10` is 10 JPY |
| Null versus absent | not found in the AIPs read | do not send `null`, since a missing field and `null` are identical; accept `null` only in a merge patch, where it deletes (`json-null-response-values`, `json-null-request-values`) | `null` and absent must mean the same, the one exception being JSON Merge Patch where `null` deletes (rule 123); no `null` booleans (rule 122) | nullable attributes are common, for example `"address": null` |
| Request encoding | JSON through HTTP transcoding, `body: "*"` or a resource field (AIP-133, AIP-136) | JSON, `PATCH` with merge patch (`rest-patch-use-merge-patch`) | JSON (rule 167) | v1 form-encoded requests with JSON responses, v2 JSON both ways |

Three of these rows are worth a mechanism note.

Timestamps differ in kind, not just in spelling.
Google, Azure, and Zalando all put an RFC 3339 string in JSON, but they disagree on the details: Zalando requires the upper-case `T` and `Z`, which RFC 3339 lets a specification mandate (RFC 3339 Section 5.6 says the characters "may alternatively be lower case"), discourages numeric timestamps for the precision ambiguity of seconds versus milliseconds (rule 169 hint), and names fields `created_at`.
Google names them `create_time` and says fields should not use the past tense, such as `created_time` or `last_updated_time` (AIP-142).
Stripe uses integer seconds, so a Stripe `created` value is not even a string.
Azure caps query-parameter fractional seconds at three digits (`http-parameter-serialization`).

Null handling is where merge patch (RFC 7396 Section 2) enters: `null` in a patch means "remove this member".
Azure and Zalando land in the same place by different words: Azure says a missing field and `null` are identical and forbids sending `null` except in a merge patch request, and Zalando requires the same semantics for `null` and absent with JSON Merge Patch as "the only exception" (rule 123).
So under both, `null` means "unset" in an ordinary body and "delete" inside `application/merge-patch+json`; the media type, not the value, decides.
Stripe v1 requests are form-encoded, which has no `null` literal; metadata keys are removed with an empty string instead (see partial update below).

Money is the row with the largest consequence for a numeric type: Stripe's `amount` is an integer count of the smallest currency unit, Zalando's is a decimal that the guide warns must not become a `float` (it names Java's `BigDecimal` as the exact alternative), and Google points at a message type.
A client library that handles one of these will mis-handle another.

### Collections and pagination

| | Google AIP-158 | Azure | Zalando | Stripe |
|---|---|---|---|---|
| Request | `page_size`, `page_token` | `maxpagesize`, plus optional `skip`, `top`, `filter`, `orderby`, `select`, `expand` | `cursor`, `limit` (rule 137) | `limit`, `starting_after`, `ending_before` |
| Response | repeated resource field first, `next_page_token` | object with `value` array, `nextLink` | page object `self`, `first`, `prev`, `next`, `last`, `items` (rule 248) | `object: "list"`, `data`, `has_more`, `url` |
| End of collection | `next_page_token` empty "is the only way" | `nextLink` absent; never `null` (`collections-nextlink-value-never-null`) | `next` not provided on the last page | `has_more` is `false` |
| Page size | optional; negative is `INVALID_ARGUMENT`; above the maximum is coerced down; fewer results than asked is allowed | `maxpagesize` may return fewer | `limit` is a client suggestion | `limit` 1 to 100, default 10 |
| Cursor | opaque URL-safe string; Base-64 of a transparent token "is not a sufficient obfuscation mechanism" | absolute URL carrying every query parameter the service needs, including `api-version` (`collections-include-nextlink-for-more-results`, `collections-nextlink-includes-all-query-params`) | opaque, "never to be inspected or constructed by clients" (rule 137) | an object id; no separate token |
| Total count | `total_size` optional | do not return `count` (may be expensive) | avoid a total (rule 254) | not in the list envelope |

The lab turns the first row into code.
`walk_pages(ITEMS, guide, 3)` over seven ids returns the same three pages for all four dialects, but the continuation it extracts is different in each:

| Guide | Continuation the client must read from the response | Last-page signal |
|---|---|---|
| Google | `nextPageToken` (proto field `next_page_token` in JSON) | key absent (proto3 JSON omits default-valued fields: protobuf JSON mapping) |
| Azure | query string of the absolute `nextLink` | `nextLink` key absent |
| Zalando | the `next` cursor | `next` key absent |
| Stripe | the id of the last element of `data`, sent as `starting_after` | `has_more` is `false` |

Stripe is the only guide where the client constructs the cursor, from an object id, which is why Stripe's two directions (`starting_after`, `ending_before`) are mutually exclusive.
Stripe documents `has_more` as "more elements available after this set"; the lab's definition of `has_more` under `ending_before` ("more before this set") is a lab convention, because that page does not define it for the backward direction.

Adding pagination later is breaking in two guides: AIP-158 says RPCs returning collections must provide pagination at the outset "as it is a backwards-incompatible change to add pagination to an existing method", and Azure says "It is a breaking change to add paging in the future".
Azure also tells API authors to document that resources "may be skipped or duplicated across pages" unless the operation takes a snapshot (`collections-document-pagination-reliability`).
Sibling folder notes cover the cost model behind this (see [[Keyset-Seek-Pagination-and-Composite-Tie-Breaker-Cursors]] and [[Opaque-Cursor-Encoding-HMAC-Integrity-and-Filter-Binding]]).

### Errors

| | Google AIP-193 | Azure | Zalando | Stripe |
|---|---|---|---|---|
| Envelope | `{"error": {"code", "message", "status", "details"}}` over HTTP/1.1+JSON | `{"error": {"code", "message", "target", "details", "innererror"}}` | RFC 9457 `application/problem+json` | `{"error": {"type", "code", "message", "param", "doc_url", ...}}` |
| Machine key | `ErrorInfo.reason` plus `domain` | top-level `code`, also in the `x-ms-error-code` header | `type` URI | `type` enum, optional `code` |
| `code` field means | HTTP status in JSON; the canonical RPC code is in `status` | a string, part of the API contract | not a member; `status` is the HTTP status | a short string such as `resource_missing` |
| Extra rules | `ErrorInfo` required; reason matches `[A-Z][A-Z0-9_]+[A-Z0-9]`, at most 63 chars | header and body `code` must be identical (`rest-error-code-header-and-body-match`); should not add top-level codes without a version bump (`rest-add-codes-in-new-api-version`) | no stack traces (rule 177); clients must not rely on a problem body being present (rule 176) | `request_log_url`, `payment_intent`, and other object-specific members |

The Google trap is the dual meaning of `code`: in the JSON representation `code` is the HTTP status (`404`), while `google.rpc.Status.code` is the enum number (`5` for `NOT_FOUND`), and the enum name moves to `status` (AIP-193, "HTTP/1.1+JSON representation").
The status the JSON carries comes from the table in `google/rpc/code.proto`: `INVALID_ARGUMENT` 400, `NOT_FOUND` 404, `ABORTED` 409, `RESOURCE_EXHAUSTED` 429, `UNAVAILABLE` 503.
AIP-154 makes an `etag` mismatch `ABORTED`, so the concurrency failure arrives as `409` in Google and as `412 Precondition Failed` in Azure (`condreq-behavior`; RFC 9110 Section 15.5.13), and Stripe documents no precondition headers in the pages read; its `409 Conflict` is described as a conflict with another request, "perhaps due to using the same idempotent key" (`/api/errors`).
The lab encodes that last fact: `render_error` raises `UnsupportedProblem` for a Stripe precondition failure instead of inventing one.

Stripe's `type` enum has four values: `api_error`, `card_error`, `idempotency_error`, `invalid_request_error`.
HTTP statuses on the Stripe errors page include `402 Request Failed` and `424 External Dependency Failed`; none of the other three guides read uses `402`, and Zalando's status code table lists `424 Failed Dependency` as "do not use".
Detail on the Google model is in [[Google-AIP-193-Error-Model-and-Rich-Error-Details]] and on RFC 9457 in [[Problem-Details-for-HTTP-APIs-RFC-9457]].

### Idempotency and retries

| | Google AIP-155 | Azure | Zalando | Stripe |
|---|---|---|---|---|
| Carrier | optional `request_id` field in the request message, UUID4 format, 36 ASCII characters | `Repeatability-Request-ID` plus `Repeatability-First-Sent` headers (OASIS Repeatable Requests 1.0) | `Idempotency-Key` header (rule 230) | `Idempotency-Key` header |
| Window | "any reasonable timeframe" | tracked window at least 5 minutes | example 24 hours | keys may be removed once at least 24 hours old (API v1); replay within 30 days in the same account or sandbox (API v2) |
| Replay of errors | "the response for the previously successful request" | not stated in the section read | stored "regardless of whether it succeeded or failed" | API v1 returns the saved status and body, "including `500` errors" |
| Changed request | not stated | not stated | service "recommended to reject" with `400` | the idempotency layer errors if parameters differ (`idempotency_error`) |
| Not saved | not stated | not stated | not stated | validation failures and concurrent-execution conflicts are not saved, so they can be retried |
| Scope | any method, standard or custom | POST (all other methods "naturally idempotent") and POST actions | POST and PATCH | all API v1 `POST`, do not send on `GET` or `DELETE`; API v2 `POST` and `DELETE` |

Azure sits apart on the principle: its guideline says "DO ensure that all HTTP methods are idempotent" (`http-all-methods-idempotent`), and its repeatability section names `POST` to create and `POST` to invoke an action as the only methods not naturally idempotent, so repeatability headers are one way to make `POST` comply, not an optional extra.
Zalando's three-pattern table distinguishes concurrency control (a conditional key via `If-Match`, a secondary key in the body) from the `Idempotency-Key` header, whose job is "providing the exact same responses", a stronger requirement than HTTP idempotency (rule 229).
Stripe v2 changes the contract: v2 retries "don't repeat successful operations" and failed work is retried to completion, rather than replaying a stored error, and a replay counts only for the same key, the same API, the same account or sandbox, and within 30 days (`/api/idempotent_requests`, `/api-v2-overview`).

Retry hints also differ.
Stripe sends `Stripe-Should-Retry` with `true`, `false`, or absent (`/error-low-level`), and tags `429` responses with `Stripe-Rate-Limited-Reason`.
AIP-194 retries only `UNAVAILABLE` automatically; `RESOURCE_EXHAUSTED` "may be a signal that quota is exhausted", and `ABORTED` should be retried at a higher level (the whole transaction).
Zalando allows either `Retry-After` (seconds or an HTTP date, seconds preferred) or an `X-RateLimit-Limit` / `-Remaining` / `-Reset` trio where `-Reset` is relative seconds, "different to Github and Twitter" which use epoch seconds (rule 153).
Azure lists `retry-after` in its header table and requires it on a non-terminal status monitor.
The numbers and headers are expanded in [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]] and [[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]].

### Versioning and deprecation

| | Google AIP-185 | Azure | Zalando | Stripe |
|---|---|---|---|---|
| Carrier | major version first in the URI path: `v1`, `v1beta`, `v1alpha` | required `api-version` query parameter on every operation | media type parameter, `application/x.zalando.cart+json;version=2` (rule 114) | `Stripe-Version` header |
| Format | major only; no `v1.1` | `YYYY-MM-DD`, `-preview` suffix | integer sequence | `YYYY-MM-DD.name` since `2024-09-30.acacia` |
| URL versioning | required | forbidden: "DO NOT include a version number segment in any operation path" | forbidden (rule 115) | `/v1` and `/v2` are namespaces, not versions |
| Policy | stable channel plus alpha and beta channels updated in place | no breaking changes; review by the Azure API Stewardship Board | avoid versioning (rule 113); prefer a new resource or a new service | monthly releases with no breaking changes; majors twice a year (as of 2026-11) |
| Deprecation signal | `deprecated` annotation; beta removal after "a sufficient period; we recommend 180 days" | `azure-deprecating` header, semicolon-delimited `<description> will retire on <date> (<url>)` entries, informational and "not part of an API contract" (`deprecation-header`, `deprecation-header-value`) | `Deprecation` and `Sunset` headers (rule 189; RFC 9745 Section 2, RFC 8594) | pinned version plus changelog |

Azure's two documented version errors are executable in the lab: a missing `api-version` is `400` with code `MissingApiVersionParameter` and message `The api-version query parameter (?api-version=) is required for all requests`; an unknown value is `400` with `UnsupportedApiVersionValue` and the message `Unsupported api-version '{0}'. The supported api-versions are '{1}'.`
Azure also says clients must send the version "in every request... even requests to an `Operation-Location` or `nextLink` URL", which is why the lab's Azure `nextLink` carries `api-version`.
A GA version must use a later date than the preview it graduates from (`versioning-use-later-date-2`), and a preview feature may not stay in preview more than one year (`versioning-preview-goes-ga-within-one-year`).

The Zalando deprecation rule carries a wrinkle that is easy to miss: `Deprecation` and `Sunset` "use different time formats due to historic reasons", with `Deprecation: @1758095283` (a structured-field date, RFC 9745) and `Sunset: Wed, 31 Dec 2025 23:59:59 GMT` (an HTTP date, RFC 8594).
Zalando also allows `Deprecation: true`, a form RFC 9745 does not define: RFC 9745 Section 2.1 says the value "MUST be a Date" structured field, so a strict RFC 9745 parser rejects `true`.
The deeper comparison is in [[API-Versioning-Strategies-URI-Header-Media-Type-and-Channel-AIP-185]], [[Stripe-Date-Based-Versioning-and-Version-Change-Gates]], and [[Deprecation-Header-RFC-9745-and-Sunset-Header-RFC-8594]].

### Actions, updates, deletes, concurrency, long-running work

| | Google | Azure | Zalando | Stripe |
|---|---|---|---|---|
| Action on one resource | `POST /v1/{name}:archive`; `GET` or `POST` only (AIP-136) | `POST .../<id>:<action>`, verb in the path (`actions-url-pattern-for-resource-action`) | "MUST avoid actions"; model a letter-box sub-resource such as `cancellations` (rules 138, 141) | `POST /v1/payment_intents/{id}/capture` |
| Partial update | `PATCH` with `update_mask`; omitted mask means populated fields; empty mask is a no-op; `*` is full replacement (AIP-134) | `PATCH` with JSON Merge Patch; `PUT` replaces (`rest-patch-use-merge-patch`) | `PATCH` preferring `application/merge-patch+json`, then JSON Patch, then `POST` (rule 148) | `POST` the changed parameters; `metadata` key removed with an empty string (API v1), `null` in v2 |
| Delete of a missing resource | `NOT_FOUND`: "succeed if and only if a resource was present", unless the request sets the optional `allow_missing` flag (AIP-135) | `204`, "even if the URL identifies a resource that does not exist" (`http-delete-returns-204`) | usually `404`, or `410` if traceably deleted (rule 148) | "raises an error"; status not stated on the page read |
| Optimistic concurrency | `etag` field; mismatch is `ABORTED` (AIP-154) | honor `If-Match` and `If-None-Match`, `412` on mismatch; hash ETag preferred | MAY support `ETag` with `If-Match` (rule 182) | none documented in the pages read |
| Long-running | `google.longrunning.Operation`; rule of thumb 10 s; operations may expire, rule of thumb 30 days (AIP-151) | `202` plus `operation-location`; status monitor with `NotStarted`, `Running`, `Succeeded`, `Failed`, `Canceled`; keep at least 24 h | MAY support async; recommends a separate job resource (`POST /report-jobs` returns `201`), alternatively `202` plus `Location` (rule 253) | no generic operation resource in the pages read |

AIP-134 deserves the closest reading, because it is the only guide that makes the field set explicit.
With no mask, the server must treat the mask as "all fields that are populated (have a non-empty value)", so a field the client wants to set to its default (`pages: 0`) is silently ignored.
That is why the lab's `apply_aip_update(BOOK, {"title": "New", "pages": 0}, None)` returns `pages: 300` while the same body with `mask=["pages"]` sets `pages` to `0`.
The wildcard `*` is "an API-level convention": standard protobuf field-mask helpers do not recognize it, so services must implement full replacement themselves.

The DELETE row is the sharpest contradiction in the matrix.
Google (absent `allow_missing`) and Zalando treat "not found" on delete as an error, Azure forbids it, and a client written to the Azure rule retries blindly where a client written to the Google rule would raise.
The retry-safety argument for Azure is that the operation is idempotent in effect; the argument for Google is that the response tells the caller whether this call did the work.

### Observability and rate limits

| | Google | Azure | Zalando | Stripe |
|---|---|---|---|---|
| Request id | none in the AIPs read | `x-ms-request-id` on every response, `traceparent` accepted | `X-Flow-ID` MUST be supported (rule 233) | `Request-Id` response header |
| Throttle status | `RESOURCE_EXHAUSTED`, mapped to `429` | `retry-after` response header | `429` with `Retry-After` or the `X-RateLimit` trio (rule 153; RFC 6585 Section 4) | `429`; `Stripe-Rate-Limited-Reason`; global 100 requests per second live and 25 in a sandbox (as of 2026-11) |

## Numbers and limits

Every number is quoted from the source named, as of 2026-11, unless the last column says it was measured here.

| Quantity | Value | Source |
|---|---|---|
| AIP `page_size` example default and maximum | 50 and 1000, larger values coerced down | AIP-158 (example in the field comments) |
| AIP `request_id` length | 36 ASCII characters | AIP-155 |
| AIP long-running rule of thumb, operation expiry | 10 seconds, 30 days | AIP-151 |
| AIP beta removal after deprecation | 180 days recommended | AIP-185 |
| AIP `ErrorInfo.reason` | at most 63 chars, `[A-Z][A-Z0-9_]+[A-Z0-9]` | AIP-193 |
| AIP `ErrorInfo.metadata` key | at most 64 chars, `[a-z][a-zA-Z0-9-_]+` | AIP-193 |
| Azure URL length before `414` | 2083 characters | `http-url-length` |
| Azure integer range in JSON | -2^53+1 to 2^53-1 | `http-parameter-serialization` |
| Azure LRO threshold | p99 response time above 1 second | `lro-response-time` |
| Azure repeatability window | at least 5 minutes | `repeatability-headers` |
| Azure status monitor retention | at least 24 hours | `lro-status-monitor-retention` |
| Azure preview limits | retire previous previews after at least 90 days notice; GA within 1 year | `versioning-use-later-date`, `versioning-preview-goes-ga-within-one-year` |
| Zalando key-cache example | 24 hours | rule 230 |
| Stripe `limit` | 1 to 100, default 10 | `/api/pagination` |
| Stripe idempotency key | up to 255 chars; v1 keys prunable after at least 24 hours | `/api/idempotent_requests` |
| Stripe v2 idempotent replay window | 30 days, same account or sandbox | `/api-v2-overview` |
| Stripe live-mode global concurrency | 50 in-progress requests | `/rate-limits` |
| Stripe `metadata` | 50 keys, key 40 chars, value 500 chars, no `[` or `]` in keys | `/api/metadata` |
| Stripe global rate limit | 100 requests per second live, 25 sandbox; 25 per endpoint unless noted | `/rate-limits` |
| Stripe current version | `2026-11-18.endive` | `/api/versioning` |
| Lab: tests in the module | 70 passed in 0.33 s (pytest-reported wall time; earlier runs reported 1.03 s cold, 0.30 s, and 0.23 s) | measured here with `uv run --frozen pytest tests/f27_reference/test_google_aip_microsoft_zalando_and_stripe_guidelines_cross_reference_matrix.py -q`, CPython 3.14.6, macOS 27.3 arm64 (Darwin 27.3.0) |

## Portability

| Leg | Result | Basis |
|---|---|---|
| CPython 3.14.6 (workspace interpreter, macOS arm64) | 70 passed | `uv run --frozen pytest`, run here |
| CPython 3.12, 3.13, 3.15, 3.15t (free-threaded) | not run | the matrix legs were paused by the 2026-11-11 instruction; the module uses only `re`, `base64`, `dataclasses`, `datetime`, `email.utils`, `enum`, `urllib.parse`, so no known version dependency, but that is an argument, not a proof |
| Debian Trixie, Alpine musl containers | not run | same pause |
| Third-party libraries | none imported by the module; the test imports `pytest` only | `labs/pyproject.toml` pins `pytest==9.2.0` |
| ASGI servers (Uvicorn, Hypercorn, Granian) | not applicable | the module has no server; the dialects are bytes in and out |
| HTTP/1.1 | Google defines the JSON error "HTTP/1.1+JSON representation" (AIP-193) | AIP-193 |
| HTTP/2 and HTTP/3 | the guides do not distinguish them | a full-text search of `azure/Guidelines.md`, the Zalando guideline page, the AIPs listed in `sources:`, and the Stripe pages listed finds no mention of HTTP/2, HTTP/3, or QUIC (as of 2026-11); the rules are stated in HTTP semantics, which RFC 9110 defines independently of the HTTP version |
| gRPC | Google AIP errors are `google.rpc.Status` with the canonical codes; JSON mapping differs (`code` is HTTP status) | AIP-193 |

A CPython-specific detail: `date.fromisoformat("2024-02-31")` raises `ValueError` worded `day 31 must be in range 1..29 for month 2 in year 2024` on 3.14.6 (re-checked here), so the test asserts the exception type and not the message text, which is the portable behavior.

## Worked example

Implementation: [implementation](../labs/src/api_labs/f27_reference/guideline_matrix.py).
Test: [test](../labs/tests/f27_reference/test_google_aip_microsoft_zalando_and_stripe_guidelines_cross_reference_matrix.py).

The module has the `MATRIX` data (20 dimensions x 4 guides = 80 `Stance` cells) and one adapter per row that can be run.
The tests check three kinds of thing: structure (every cell exists and cites a rule), consistency (the `choice` token in the table equals what the adapter emits), and behavior (the adapters do what the rule says).

Consistency is the discriminating idea.
This test fails if someone edits the table to say Zalando uses `camelCase` without changing the adapter, or the reverse:

```python
@pytest.mark.unit
@pytest.mark.parametrize("guide", list(Guide))
def test_field_case_choice_in_the_table_matches_what_the_adapter_emits(guide: Guide) -> None:
    emitted = detect_case(json_field_name("page_token", guide))
    assert emitted == stance(Dimension.JSON_FIELD_CASE, guide).choice
```

The idempotency store models the three policies as data (simplified excerpt, copied from the module):

```python
POLICIES: Final[dict[Guide, ReplayPolicy]] = {
    Guide.STRIPE: ReplayPolicy(
        timedelta(hours=24), True, True, "stripe /api/idempotent_requests (API v1)"
    ),
    Guide.ZALANDO: ReplayPolicy(
        timedelta(hours=24), True, True, "Zalando 230 (24 hours is the guide's example)"
    ),
    Guide.AIP: ReplayPolicy(
        timedelta(hours=1), False, False, "AIP-155 (any reasonable timeframe; 1 hour is a lab pick)"
    ),
}


class ReplayCache:
    def submit(
        self, key: str, fingerprint: str, now: datetime, execute: Callable[[], Reply]
    ) -> tuple[Outcome, Reply | None]:
        entry = self._entries.get(key)
        if entry is not None and now - entry[0] >= self._policy.retention:
            del self._entries[key]
            entry = None
        if entry is not None:
            _, saved_fingerprint, saved = entry
            if saved_fingerprint != fingerprint and self._policy.reject_mismatch:
                return Outcome.REJECTED_MISMATCH, None
            return Outcome.REPLAYED, saved
        reply = execute()
        if reply.status < 400 or self._policy.replay_errors:
            self._entries[key] = (now, fingerprint, reply)
        return Outcome.EXECUTED, reply
```

Two flags separate the guides: `replay_errors` (Stripe v1 and Zalando store failures; AIP-155 speaks of the "previously successful request") and `reject_mismatch` (Stripe and Zalando refuse a reused key with different parameters).
The `1 hour` retention for Google is a lab choice because AIP-155 only says "any reasonable timeframe".
An `execute` that raises `NotStarted` is not stored, which models Stripe's rule that a request failing validation, or conflicting with a concurrent request, saves no result and can be retried.

Captured output of a one-off script (CPython 3.14.6, macOS 27.3 arm64, `labs/` workspace, removed afterwards; re-run by the fact-check with identical bytes) that rendered an Azure `NOT_FOUND`, a Zalando rate limit, and then a Stripe and a Google first page of two out of three ids:

```text
404 {'x-ms-error-code': 'ResourceNotFound'} {"error": {"code": "ResourceNotFound", "message": "Book not found.", "target": "books/1"}}
429 {'content-type': 'application/problem+json', 'retry-after': '30'} {"type": "https://api.example.com/problems/too-many-requests", "title": "Too Many Requests", "status": 429, "detail": "Slow down.", "instance": "books"}
{"object": "list", "url": "/v1/customers", "has_more": true, "data": [{"id": "a", "object": "customer"}, {"id": "b", "object": "customer"}]}
{"books": [{"name": "books/a"}, {"name": "books/b"}], "nextPageToken": "bzoy"}
```

The pytest run, from `20-API-Engineering/labs/`, on macOS 27.3 arm64 (Darwin 27.3.0), CPython 3.14.6:

```text
$ uv run --frozen pytest tests/f27_reference/test_google_aip_microsoft_zalando_and_stripe_guidelines_cross_reference_matrix.py -q
......................................................................   [100%]
70 passed in 0.33s
```

The tests were not mutation-tested for this draft (the lab checks were paused), so "every test fails if its behavior is absent" is the design intent, not a demonstrated property.

## Pitfalls

> [!warning] Porting a client by renaming parameters
> Trigger: a Stripe-style client (`starting_after`, `has_more`) is pointed at a Google-style API by mapping `starting_after` to `page_token`.
> Symptom: Stripe continues from an object id and stops on `has_more: false`; Google continues from an opaque `next_page_token` and stops when the field is empty or absent.
> A loop that tests `has_more` never ends or ends early; one that tests `"nextLink" in body` against a server that sends `"nextLink": null` never ends.
> Fix: adapt the continuation and termination rule per dialect, as `next_params` does, and test the last page explicitly.
> Source: Azure `collections-nextlink-value-never-null`; AIP-158 "This is the only way to communicate end-of-collection".

> [!warning] A mask-less update that cannot set a default
> Trigger: AIP-134 `PATCH` with no `update_mask`, body `{"pages": 0}`.
> Symptom: the server treats `0` as not populated and leaves `pages` unchanged, with a `200`.
> Fix: send an explicit `update_mask` for any field that can legitimately hold its default value.
> Source: AIP-134 (omitted mask equals all populated fields).

> [!warning] `null` that means three things
> Trigger: one client library is generated for APIs under Azure, Zalando, and Stripe rules and serializes an unset optional as `null`.
> Symptom: under Azure and Zalando a `null` in an ordinary body means the same as absent, but the same `null` inside a merge patch deletes the member, so a client that sends `null` for "unset" on a `PATCH` erases data; under Stripe v1 form encoding has no `null`, and metadata keys are removed with `""` instead (v2 uses `null`).
> Fix: serialize "unset" per dialect and per media type, and keep a tri-state (absent, null, value) in the client model.
> Source: RFC 7396 Section 2; Azure `json-null-response-values`, `json-null-request-values`; Zalando rule 123; `/api-v2-overview`.

> [!warning] ETag built from a version counter breaks retries
> Trigger: `ETag` is the resource's revision number and a client retries a conditional update after a lost response.
> Symptom: the first attempt succeeded and advanced the revision, so the retry carries a stale `If-Match` and gets `412`, though it asked for the change that already happened.
> Fix: derive the `ETag` from a hash of the representation, as Azure recommends (`condreq-etag-is-hash`), so the retry's precondition is judged against content and not a counter.
> Source: Azure "Computing ETags".

> [!warning] Treating idempotency windows as interchangeable
> Trigger: a client library copies Stripe's "retry within 24 hours" rule onto an Azure operation.
> Symptom: the Azure contract only guarantees a tracked window of at least 5 minutes, so a retry after that may re-execute where the client assumed replay.
> Fix: read the window from the target guide and operation, and record "outcome unknown" instead of retrying beyond it, as Stripe's own guidance does after 24 hours (`/error-low-level`).
> Source: Azure `repeatability-headers`; Stripe `/error-low-level`.

> [!warning] Documented absence read as permission
> Trigger: concluding "Stripe has no `ETag`" or "Azure has no money rule" from a matrix cell that says `none_documented` or `unstated`.
> Symptom: a design decision rests on a gap in the pages read, not a statement by the guide.
> Fix: the cell means "not found in the sections the lab read"; confirm against the full guide before relying on it.
> This note cites no production incident, because none was fetched and verified; a claim about an outage would need a primary postmortem as its source.

## Security and robustness

- Treat pagination tokens as untrusted input in every dialect.
  AIP-158 warns that Base-64 of a transparent token "is not a sufficient obfuscation mechanism" and that tokens must provide "an indication of where to continue" only.
  The lab's `encode_cursor` is exactly that anti-pattern (Base-64 of an offset) and exists to show the shape; `decode_cursor` rejects malformed input with `INVALID_ARGUMENT`, but it provides no integrity.
  Signed cursors are covered in [[Opaque-Cursor-Encoding-HMAC-Integrity-and-Filter-Binding]].
- Error bodies are an information channel.
  Zalando forbids stack traces because they "can leak sensitive information" (rule 177); Azure says to return `403` unless that would reveal that a resource exists, in which case `404` is allowed (`http-return-403-vs-404`); Zalando warns to be careful when interpreting `404` (rule 257).
  Stripe tells clients not to use sensitive data (emails, personal identifiers) as idempotency keys and not to put sensitive data in `metadata` or `description`.
- Secrets in responses: Azure says not to return secret fields via `GET` and permits them via `POST` "if absolutely necessary" (`rest-no-secrets-in-get-response`, `rest-secrets-allowed-in-post-response`).
- Input validation edge cases that differ by guide: Azure requires `400` for an unknown JSON field and an error for an unsupported list query parameter (`rest-fail-for-unknown-fields`, `collections-error-on-unknown-parameter`), while Zalando tells clients to be "prepared to accept compatible API extensions" and treats the OpenAPI as open for extension (rules 108, 111).
  A gateway that rejects unknown fields in front of a Zalando-style service breaks forward compatibility; a gateway that tolerates them in front of an Azure-style service hides typos.
- Idempotency stores are a state-exhaustion and replay surface.
  A key store keyed only by client-chosen strings, without the principal in the key, lets one tenant replay another's response if keys collide; the guides do not specify tenant scoping (Stripe v1 guidance asks for keys that "unambiguously identify a single operation within your account" (`/error-low-level`), and API v2 makes the account or sandbox part of the replay match (`/api-v2-overview`)), so the design must.
- Rate-limit headers differ in unit: Zalando's `X-RateLimit-Reset` is relative seconds and GitHub and Twitter use epoch seconds (rule 153), so a shared client that assumes epoch will wait decades or not at all.
- Defense in depth: validate against exactly one dialect at the edge, and map errors from other dialects at an adapter, not in business logic.
  The OWASP API Security verification list is in [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]].

## The principal's view

The architectural decision is not "which guide is best" but "which guide do we adopt per surface, and who enforces it".
Three real positions exist.
Adopt one guide wholesale (Google's AIPs have a published linter, `googleapis/api-linter` and a resource-oriented model that suits gRPC transcoding; Zalando's is the most explicit about REST maturity level 2 and about events).
Adopt a house guide that cites one guide per row.
Or tolerate several dialects behind a gateway that normalizes them.

The organizational trade-offs:

- A single guide gives consistent tooling and review, and costs migration debt for every API that predates it; Zalando states the rule plainly: existing APIs need not change, new APIs must follow the current guideline, and a public API is re-reviewed against it.
- Mixing guides per row looks flexible and almost always fails at the seams: page token style from one, error envelope from another, and a client SDK that can no longer be generated from one template.
- A normalizing gateway moves the cost to a team that now owns a lossy translation (for example Google `ABORTED` `409` versus Azure `412`), and `null` semantics cannot be translated at all.

When to choose a different shape: if the surface is internal and RPC-shaped, gRPC with the AIP resource model removes the HTTP mapping questions; if payments-style retry safety dominates, Stripe's key-replay contract (saved response, parameter fingerprint, 24-hour retention) is the one most documented; if the audience is a cloud control plane, Azure's `api-version` plus status monitor is the most operationally detailed.
The organization-scale mechanics (review boards, lint gates, golden paths) live in the governance folder, starting from [[Synthesizing-an-Organizational-API-Style-Guide]].

## Interview questions

> [!question] L5: Which of the four guides specifies `snake_case` JSON members, and what does the other camp do?
>
> > [!success]- Answer
> > Zalando requires `snake_case` (rule 118) and Stripe uses it in practice without a stated rule.
> > Azure requires camel case (`json-field-name-casing`) and Google fields are `lower_snake_case` in `.proto` but `lowerCamelCase` in JSON (AIP-140; protobuf JSON mapping).
> > So the split is two against two, and the Google case is a serialization mapping, not a free choice.
> >
> > Follow-up: how does a protobuf JSON parser treat a `snake_case` member name it receives?

> [!question] L5: What does DELETE return for a resource that does not exist under each guide?
>
> > [!success]- Answer
> > Google: `NOT_FOUND`, because a delete "should succeed if and only if a resource was present" (AIP-135), unless the method offers and the client sets `allow_missing`.
> > Azure: `204 No Content`, "even if the URL identifies a resource that does not exist".
> > Zalando: usually `404`, or `410` if the resource was traceably deleted (rule 148).
> > Stripe: an error is raised for a nonexistent customer id (`/api/customers/delete`); that page does not state the status, and `/api/errors` lists `404` for a resource that does not exist.
> >
> > Follow-up: which of these makes a blind client retry safe, and what does the caller lose?

> [!question] L5: Predict the output of `list_page(["a", "b", "c"], Guide.STRIPE, {"limit": "2"})`.
>
> > [!success]- Answer
> > It returns `{"object": "list", "url": "/v1/customers", "has_more": true, "data": [{"id": "a", "object": "customer"}, {"id": "b", "object": "customer"}]}`.
> > `has_more` is `true` because `c` remains, and the next request would be `starting_after=b`.
> > The Google call with `{"page_size": "2"}` returns `{"books": [{"name": "books/a"}, {"name": "books/b"}], "nextPageToken": "bzoy"}`, where the token is Base-64 of `o:2`.
> >
> > Follow-up: why is that Google token a bad token even though it is opaque to a casual reader?

> [!question] L6: A paginated Azure-style endpoint returns `{"value": [...], "nextLink": null}` on the last page and some clients never stop.
> Debug this API.
>
> > [!success]- Answer
> > Azure says `nextLink` must be absent on the last page and must never be `null` (`collections-no-nextlink-on-last-page`, `collections-nextlink-value-never-null`).
> > A client that tests key presence (`"nextLink" in body`) sees a present key holding `null`, treats it as another link, and requests it again.
> > A client that tests the value (`body.get("nextLink") is not None`) stops correctly.
> > The server-side fix is to omit the key; the client-side fix is to treat both a missing key and a `null` value as the end of the collection.
> >
> > Follow-up: which other guide signals the end by a field being absent and which by a boolean?

> [!question] L6: How does each guide let a client retry a failed `POST` safely, and where do they disagree?
>
> > [!success]- Answer
> > Google puts an optional `request_id` (UUID4, 36 ASCII characters) in the request message (AIP-155).
> > Azure uses `Repeatability-Request-ID` and `Repeatability-First-Sent` with a tracked window of at least 5 minutes.
> > Zalando and Stripe use an `Idempotency-Key` header, with a 24-hour example window in Zalando, removal of v1 keys after at least 24 hours in Stripe, and a 30-day replay window in Stripe API v2.
> > They disagree on error replay: Stripe v1 and Zalando store failures (Stripe including `500`s), Google speaks of the previously successful request, and Stripe v2 retries failed work to completion.
> >
> > Follow-up: what must the server do when the key matches but the parameters differ?

> [!question] L6: Why does Azure require `api-version` on `nextLink` and `Operation-Location` URLs, and what does that imply for the server?
>
> > [!success]- Answer
> > Because "clients specify the version of the API to be used in every request to the service", including polls of a status monitor and next-page links, and because the client that polls may not be the client that started the operation.
> > The server should include `api-version` in the link it emits and should accept any valid version on the status monitor (`lro-status-monitor-accepts-any-api-version`).
> > A client may change the version in the link, so the server cannot assume the version in the link equals the original request's.
> >
> > Follow-up: how does this differ from a `Stripe-Version` header pinned per account?

> [!question] L6: Under AIP-134, what is the result of `PATCH` with body `{"title": "New", "pages": 0}` and no mask on a book with `pages: 300`?
>
> > [!success]- Answer
> > `title` becomes `"New"` and `pages` stays `300`, because an omitted mask means "all fields that are populated (have a non-empty value)" and `0` is not populated.
> > With `update_mask` `["pages"]` the same body sets `pages` to `0`.
> > With `["*"]` it replaces the whole resource, keeping `name`.
> > An empty mask is a no-op that returns the existing resource.
> >
> > Follow-up: what does a merge-patch server do with `{"pages": null}`?

> [!question] L7+: You must publish one API surface consumed by teams that know Stripe, Azure, and Google conventions.
> What do you decide, and what do you refuse to mix?
>
> > [!success]- Answer
> > Pick one guide per surface and encode it in a linter, because the seams (member case, continuation, error envelope, retry key, version carrier) cannot be bridged inside one SDK template.
> > Take the guide whose operational model matches the service: `api-version` plus status monitors for a control plane, key replay for payments, AIP resource names for an RPC-first service.
> > Refuse mixed continuation styles and mixed `null` semantics most firmly, since both change client control flow.
> > Document the unstated cells (for example concurrency under Stripe-style APIs) as design decisions rather than inheriting a silence.
> >
> > Follow-up: how would you migrate an existing `camelCase` surface to a `snake_case` guide without breaking clients?

> [!question] L7+: Google returns `409` for a stale `etag` and Azure returns `412`.
> Which is right, and what breaks if a gateway translates one to the other?
>
> > [!success]- Answer
> > Both follow their own guide: AIP-154 says a mismatched `etag` must produce `ABORTED`, which `google/rpc/code.proto` maps to `409 Conflict`; Azure follows HTTP preconditions, where `If-Match` failure is `412 Precondition Failed` (RFC 9110 Section 15.5.13).
> > Neither is wrong; the difference is that Google's `etag` is a body field and Azure's is a header precondition.
> > A translator that maps `412` to `409` loses the signal that a precondition, not an arbitrary conflict, failed, and `ABORTED` is also what AIP-194 says to retry only at transaction level.
> >
> > Follow-up: why does Azure say a service must honor precondition headers instead of ignoring them?

> [!question] L7+: Zalando says to avoid API versioning and prefer a new resource; Azure forbids path versions and Google requires one.
> Defend one position for a public payments API.
>
> > [!success]- Answer
> > A defensible answer is Stripe's: pin each account to a dated version, release monthly with no breaking changes, and issue breaking changes only in a twice-yearly major, as of 2026-11 (`/api/versioning`).
> > It trades server complexity (the server translates between versions) for client stability, which suits integrators who cannot schedule upgrades.
> > Google's path major version trades the opposite way: a clean break at `v2`, side by side, with deprecation windows.
> > Zalando's "new resource or new service" avoids multi-version servers but pushes migration onto every client at once.
> >
> > Follow-up: what telemetry do you need to retire a version safely?

## Related

Prerequisites: [[HTTP-Methods-Status-Codes-and-Headers-Complete-Reference-RFC-9110-to-RFC-10008]]

Next: [[OpenAPI-3-0-vs-3-1-vs-3-2-and-JSON-Schema-2020-12-Syntax-Reference]]

See also: [[API-Fundamentals]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]], [[Google-AIP-System-Architecture-and-Core-Tenets]], [[Microsoft-Azure-REST-API-Guidelines-in-Depth]], [[Zalando-RESTful-API-and-Event-Guidelines-in-Depth]], [[Stripe-Date-Based-Versioning-and-Version-Change-Gates]], [[Synthesizing-an-Organizational-API-Style-Guide]], [[Google-AIP-193-Error-Model-and-Rich-Error-Details]], [[Idempotent-Request-Identification-and-Request-ID-Correlation-AIP-155]], [[Long-Running-Operations-202-Accepted-and-Operation-Resources-AIP-151]], [[Numbers-Every-API-Engineer-Should-Know-Latencies-Limits-and-Throughput]], [[API-Engineering-Glossary]]

- Lab: `labs/tests/f27_reference/test_google_aip_microsoft_zalando_and_stripe_guidelines_cross_reference_matrix.py`

## Further reading

- [AIP-134 Standard methods: Update](https://google.aip.dev/134): the field-mask rules, including `*`, an omitted mask, and an empty mask.
- [AIP-155 Request identification](https://google.aip.dev/155): the `request_id` contract and the stale-success-response allowance.
- [AIP-158 Pagination](https://google.aip.dev/158): page size coercion, end-of-collection signal, and the opacity warning.
- [AIP-193 Errors](https://google.aip.dev/193): `google.rpc.Status`, `ErrorInfo`, and the HTTP/1.1+JSON representation.
- [AIP-185 API versioning](https://google.aip.dev/185): channel-based versioning and the 180-day beta recommendation.
- [Microsoft Azure REST API Guidelines](https://github.com/microsoft/api-guidelines/blob/vNext/azure/Guidelines.md): the source of every Azure anchor cited here.
- [Zalando RESTful API and Event Guidelines](https://opensource.zalando.com/restful-api-guidelines/): the source of every numbered Zalando rule cited here.
- [Stripe API: Idempotent requests](https://docs.stripe.com/api/idempotent_requests): the v1 and v2 replay contract.
- [Stripe: Low-level error handling](https://docs.stripe.com/error-low-level): `Stripe-Should-Retry` and the 24-hour retry boundary.
- [RFC 7396 JSON Merge Patch](https://www.rfc-editor.org/rfc/rfc7396.html): Section 2 defines `null` as member removal.
- [RFC 9457 Problem Details for HTTP APIs](https://www.rfc-editor.org/rfc/rfc9457.html): Section 3.1 defines `type`, `status`, `title`, `detail`, `instance`.
- [RFC 9110 HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.html): Section 15.5.13 defines `412 Precondition Failed`.
- [RFC 9745 The Deprecation HTTP Response Header Field](https://www.rfc-editor.org/rfc/rfc9745.html): Section 2 defines the header Zalando adopts.
