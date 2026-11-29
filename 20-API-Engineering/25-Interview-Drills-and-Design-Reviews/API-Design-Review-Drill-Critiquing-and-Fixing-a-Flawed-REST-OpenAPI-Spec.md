---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://www.rfc-editor.org/rfc/rfc8594.html"
  - "https://www.rfc-editor.org/rfc/rfc9745.html"
  - "https://www.rfc-editor.org/rfc/rfc7396.html"
  - "https://www.rfc-editor.org/rfc/rfc6902.html"
  - "https://www.rfc-editor.org/rfc/rfc3339.html"
  - "https://www.rfc-editor.org/rfc/rfc6750.html"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://www.rfc-editor.org/rfc/rfc8259.html"
  - "https://www.rfc-editor.org/rfc/rfc9700.html"
  - "https://spec.openapis.org/oas/latest.html"
  - "https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/"
  - "https://www.ietf.org/archive/id/draft-ietf-httpapi-idempotency-key-header-09.txt"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa1-broken-object-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa2-broken-authentication/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa3-broken-object-property-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa5-broken-function-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa7-server-side-request-forgery/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa8-security-misconfiguration/"
  - "https://opensource.zalando.com/restful-api-guidelines/"
  - "https://github.blog/news-insights/company-news/public-key-security-vulnerability-and-mitigation/"
---

# Staff API Design Review Drill: Find and Fix 25 Architectural, Security, and Evolvability Flaws in a Realistic E-Commerce OpenAPI Specification

> [!summary] Claim
> A structurally valid OpenAPI 3.2.1 document can still ship 25 distinct design defects, and a staff-level review turns each defect into a mechanical rule with a fix and an owner, so the review can run in CI instead of in a meeting.

Part of [Interview Drills and Design Reviews](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: the lab holds one clean 10-operation spec, 25 single-flaw mutators, and a 25-rule linter, so each flaw is injected alone and the linter must report exactly that rule.
- Contract rule: review the contract in this order - blockers (data loss, money, authentication, mass assignment), then majors (semantics, evolvability), then minors (style) - and fix only additively on a published version.
- Trap: `openapi-spec-validator` accepted all 25 flaws, because validity checks structure and a design review checks consequences.
- Portability: the review rules cite HTTP semantics (RFC 9110), which hold on HTTP/1.1, HTTP/2, and HTTP/3, and the lab ran only on CPython 3.14.6 (as of 2026-11); the other legs were not run.
- When not to use it: do not gate on these rules for an internal prototype, a gRPC or GraphQL surface, or a spec you do not own, where the same review belongs in the protocol's own schema language.

## Mental model

```mermaid
flowchart LR
    A["Draft OpenAPI 3.2.1 spec"] --> B["Structural validator<br/>openapi-spec-validator 0.9.0"]
    B -->|"valid: all 25 flaws pass"| C["Design linter<br/>25 rules, JSON Pointer findings"]
    C --> D{"Severity"}
    D -->|"blocker (10)"| E["Fix before publish"]
    D -->|"major (13)"| F["Fix or record an owner and date"]
    D -->|"minor (2)"| G["Ratchet: no new ones"]
    E --> H["Clean spec"]
    F --> H
    H --> I["Breaking-change diff<br/>against the published spec"]
```

The structural validator on the left answers "is this a legal OpenAPI document", and it said yes to every flawed spec in the lab.
The design linter answers a different question, "what will this contract cost once clients depend on it", and attaches each answer to a JSON Pointer such as `#/paths/~1orders~1{orderId}/patch`.
Severity decides the route: a blocker means the first production incident is already written into the spec, a major means the cost is paid at the next change, and a minor means style debt that a ratchet freezes instead of fixing.
The last box matters because every fix that tightens a published contract can itself break a client, so the clean spec must pass through a breaking-change diff before it replaces the old one.

## How it works

### Why a valid spec is not a good spec

OpenAPI describes an HTTP API; it does not judge it.
The specification says so about security: implicit OAuth and basic authentication "are supported for compatibility with existing APIs" and "their inclusion in OpenAPI does not constitute an endorsement of their use" (OpenAPI 3.2.1 Section 6.3).
A validator therefore accepts `flows: {implicit: ...}`, `in: query` API keys, `type: number` prices, and an operation with no `security` at all.
The drill exists because those four are exactly what a review has to catch.

### The lab in five parts

The module `api_design_review.py` is small enough to read in one sitting and has five parts.

1. `clean_spec()` builds the redesigned "Shopfront" API: 7 paths, 10 operations, one OAuth 2.0 scheme with four scopes, and 16 component schemas (measured: `len(clean_spec()["paths"])` is 7 and `len(clean_spec()["components"]["schemas"])` is 16).
2. `FLAWS` maps `DR01` to `DR25` to a mutator that injects exactly one flaw into a copy of the clean spec.
3. `RULES` maps the same codes to a `Rule` (category, severity, standard cited) and a generator function that yields `Finding(code, pointer, message)`.
4. `lint()` runs all rules, deduplicates findings, and sorts by code and pointer, so output is deterministic.
5. `flawed_spec()` applies all 25 mutators and adds three operations, which gives a realistic 13-operation spec.

Two helpers carry most of the mechanism.
`deref()` follows local `$ref` chains and refuses remote, dangling, and circular references, which matches the tooling guidance that external references "may be hosted on different domains that may be untrusted" and that "Tooling must detect and handle cycles" (OpenAPI 3.2.1 Sections 6.5 and 6.6).
`schemas_in()` walks every schema reachable from a request body or a response, following `$ref`, `properties`, `items`, and `allOf`, `anyOf`, `oneOf`, with a visited set keyed by pointer, so a self-referential schema terminates.
Reachability matters because several flaws are directional: a closed `enum` is a defect in a response (clients must tolerate new values) and fine in a request (the server validates it).

### The 25 flaws

Each entry gives the flawed spec, the mechanism of harm with its source, the fix, and the rule's exact logic and limits.
Categories and severities are the lab's `Rule` metadata; the split is 8 architecture, 12 security, and 5 evolvability, and 10 blocker, 13 major, 2 minor (measured with `collections.Counter` over `RULES`).

#### A. Resource model and HTTP semantics (DR01 to DR07)

**DR01 verb in path** (architecture, major).
- Flawed: `POST /createOrder`.
- The method already carries the verb: `POST` "requests that the target resource process the representation enclosed in the request" and is the method for "Creating a new resource that has yet to be identified by the origin server" (RFC 9110 Section 9.3.3).
- A verb URL duplicates the method, multiplies the URL space (`/createOrder`, `/cancelOrder`, `/getOrders`), and gives caches and generic tooling nothing to key on.
- Fix: a noun collection, `POST /orders`.
- Rule: split each literal segment into camelCase, kebab, and snake tokens and flag a first token in `CRUD_VERBS` (`get`, `create`, `update`, `delete`, `remove`, `set`, `add`, `fetch`, `list`).
- Limit: `/settings` passes because the token is `settings`; a synonym such as `makeOrder` also passes, so the lexicon needs the team's own verbs.

**DR02 unsafe GET** (architecture, blocker).
- Flawed: `GET /orders/{orderId}/cancel`.
- `GET` is safe: the client "does not request, and does not expect, any state change", and "cannot be held accountable" for side effects it did not request (RFC 9110 Section 9.2.1).
- The purpose of the distinction is to allow "automated retrieval processes (spiders) and cache performance optimization (pre-fetching) to work without fear of causing harm" (RFC 9110 Section 9.2.1), so a link prefetcher or a crawler that follows this URL cancels an order.
- Fix: `POST /orders/{orderId}/cancellation` creating a cancellation resource that answers `201` with `Location`, which also gives the cancellation an identity and an audit trail.
- Rule: a `GET` or `HEAD` whose last literal segment starts with an action verb in `ACTION_VERBS` (`cancel`, `refund`, `activate`, `approve`, `ship`, `capture`, `send`, `reset`, `confirm`).
- Limit: the lexicon is a heuristic; a `GET /orders/{orderId}/invoice` that generates and emails an invoice passes, which is why the review still reads the description.

**DR03 create answers 200 without a Location** (architecture, major).
- Flawed: `POST /orders` documents only `200`.
- "If one or more resources has been created ... the origin server SHOULD send a 201 (Created) response containing a Location header field" (RFC 9110 Section 9.3.3); the primary resource is "identified by either a Location header field in the response or, if no Location header field is received, by the target URI" (RFC 9110 Section 15.3.2), and for a `201` the `Location` "refers to the primary resource created" (RFC 9110 Section 10.2.2).
- `202` is the honest answer when creation is asynchronous, because processing "has not been completed" (RFC 9110 Section 15.3.3).
- FastAPI makes the flaw the default: a route declared without `status_code` documents `200` (measured with FastAPI 0.162.0: `sorted(op["responses"])` is `['200', '422']` for a plain `@app.post`).
- Fix: `201` with a `Location` header schema `{type: string, format: uri-reference}`.
- Rule: a `POST` whose last segment is a plural literal must answer `202`, or `201` with a `Location` header; a `201` without the header is flagged at the response.
- Limit: "plural" is `endswith("s")`, so `POST /orders/{orderId}/status` is not treated as a collection.

**DR04 PATCH with a plain JSON body** (evolvability, major).
- Flawed: a `PATCH` request body declared as `application/json`.
- A plain JSON body has no defined patch semantics: is `{"note": null}` "clear the note" or "leave it alone", and does a missing key mean "unchanged"?
- `application/merge-patch+json` is registered by RFC 7396 (Section 4), where a `null` member removes the key, so it suits documents that "do not make use of explicit null values" and "is not appropriate for all JSON syntaxes" (RFC 7396 Section 1).
- `application/json-patch+json` is the operation-list alternative (RFC 6902 Abstract), which can express an explicit `null` and array edits.
- Fix: declare one of the two patch media types, and say which in the schema description.
- Rule: every media type under a `PATCH` request body, after stripping parameters, must be one of the two.
- Limit: it checks the type name, not that the schema matches the type's semantics; a merge-patch body schema should make every property optional, which a human still reviews.

**DR05 deep nesting** (architecture, minor).
- Flawed: `GET /customers/{customerId}/orders/{orderId}/items/{itemId}/reviews`.
- Each level forces the client to carry every ancestor identifier, couples the child's URL to the parent's identity, and lengthens URLs; Zalando's guideline says to use at most 3 sub-resource levels and notes that "more levels increase API complexity and url path length" (Zalando RESTful API Guidelines, "SHOULD limit number of sub-resource levels", as of 2026-11).
- Fix: expose a globally unique child under its own root (`/order-items/{itemId}/reviews`) and keep the parent link as a filter or a field.
- Rule: more than `MAX_COLLECTION_SEGMENTS = 3` literal path segments.
- Limit: the unit is literal segments, not Zalando's sub-resource levels, so the two thresholds are not the same number; treat 3 as a house choice and tune it.

**DR06 integer path identifier** (security, major).
- Flawed: `OrderId` is `{type: integer, format: int64}`.
- A counter is enumerable: an attacker who owns order 1042 tries 1041 and 1043, which is the probing step of broken object level authorization.
- OWASP's prevention list for API1:2023 says "Prefer the use of random and unpredictable values as GUIDs for records' IDs" (OWASP API Security Top 10 2023, API1).
- This is defense in depth, not the fix: the fix is the object-level authorization check, and opaque identifiers only make blind enumeration expensive.
- Fix: `{type: string, format: uuid}` or another opaque public identifier.
- Rule: any `in: path` parameter whose resolved schema type includes `integer`, reported once at the parameter definition.

**DR07 lost update** (architecture, blocker).
- Flawed: `PATCH` and `DELETE` on `/orders/{orderId}` with no `If-Match`, and a `GET` that returns no `ETag`.
- Two clients read an order, both patch it, and the second silently overwrites the first.
- `If-Match` "is most often used with state-changing methods (e.g., POST, PUT, DELETE) to prevent accidental overwrites ... (i.e., to prevent the 'lost update' problem)", and the server MUST use the strong comparison function and "MUST NOT perform the requested method if the condition evaluates to false" (RFC 9110 Section 13.1.1); a failed precondition is `412` (RFC 9110 Section 15.5.13).
- A server that wants to force clients to send it answers `428 Precondition Required`, whose stated purpose is to avoid the lost update problem (RFC 6585 Section 3).
- The validator comes from `ETag`, "an opaque validator for differentiating between multiple representations" (RFC 9110 Section 8.8.3).
- Fix: a required `If-Match` header parameter on `PUT`, `PATCH`, and `DELETE` of an item path, and an `ETag` header on its `GET` and on the write responses.
- Rule: on a path ending in a parameter, a write method without a header parameter named `if-match` is flagged at the operation, and a `GET` `200` without an `etag` response header is flagged at the response.
- Limit: it does not require `412` or `428` to be documented, because the clean spec routes them through the `default` Problem Details response.

#### B. Data contract (DR08 to DR13)

**DR08 money as a binary float** (architecture, blocker).
- Flawed: `Order.total` is `{type: number, format: double}`.
- JSON numbers have no fixed precision, and "good interoperability can be achieved by implementations that expect no more precision or range than" IEEE 754 binary64 provides (RFC 8259 Section 6).
- Binary64 cannot represent most decimal fractions: `sum([0.1] * 3)` is `0.30000000000000004` in CPython 3.14.6 (measured), and `float(2**53 + 1) == float(2**53)` is `True` (measured), so an integer amount above 2^53 is silently rounded by a binary64 consumer.
- Fix: a `Money` object with a decimal `amount` string (`^-?[0-9]{1,15}(\.[0-9]{1,4})?$`) and an ISO 4217 `currency`, so the wire form is exact and the unit is never implicit; `Decimal("19.99") * 3 == Decimal("59.97")` holds exactly (measured).
- Trade-off: Zalando's standard money object uses `amount` as `type: number` with `format: decimal` and an example of `99.95` (Zalando RESTful API Guidelines, "MUST use the common money object", as of 2026-11), which is exact only if every consumer parses the number as a decimal; a string removes that dependency at the cost of a parse step.
- Rule: a property named like `price`, `amount`, `total`, `subtotal`, `cost`, `fee`, `tax`, or `balance` that is `type: number`, or an `integer` whose object has no `currency` or `currency_code` sibling.
- Limit: integer minor units with a sibling currency pass, which is a deliberate allowance; the full money contract (rounding, scale per currency) belongs to [[Monetary-Quantities-Timestamps-Timezones-and-Locale-Contracts]].

**DR09 timestamp that is not RFC 3339** (architecture, major).
- Flawed: `created_at` is `{type: integer, format: int64}`.
- An epoch integer hides its unit (seconds or milliseconds), carries no offset, and cannot be read in a log.
- RFC 3339 Section 5.6 defines the `date-time` profile (`full-date "T" full-time`, with `time-offset` of `Z` or a numeric offset) that "SHOULD be used in new protocols on the Internet".
- Fix: `{type: string, format: date-time}`.
- Rule: a property named like `*_at`, `*_on`, `*_date`, `*_time`, `timestamp`, or camelCase `*At`, `*Date`, `*Time` whose `format` is not `date-time` or `date`.
- Limit: `format` is only as strong as the validator that enforces it, so the server must parse and reject malformed values itself.

**DR10 bare array response** (evolvability, major).
- Flawed: `GET /orders` answers `{type: array, items: Order}`.
- A JSON text may be any value, including an array (RFC 8259 Section 2), but an array has nowhere to put `next_cursor`, a count, or a warning, so the first pagination requirement is a breaking change.
- Zalando states the rule directly: "MUST always return JSON objects as top-level data structures" (Zalando RESTful API Guidelines, as of 2026-11).
- Fix: an envelope `{items: [...], next_cursor: string-or-null}`.
- Rule: a `2xx` response with a JSON media type whose resolved schema type includes `array`.

**DR11 unbounded collection** (security, blocker).
- Flawed: `GET /products` has no `cursor`, and `Limit` has no `maximum`.
- OWASP lists "Number of records per page to return in a single request-response" among the limits an API must set, and calls an API vulnerable when "at least one of the following limits is missing or set inappropriately" (OWASP API Security Top 10 2023, API4).
- One request that asks for `limit=10000000` is a cheap resource-exhaustion call.
- Fix: `limit` with `minimum: 1`, `maximum: 100`, `default: 25`, and an opaque `cursor`; the mechanism is in [[Keyset-Seek-Pagination-and-Composite-Tie-Breaker-Cursors]].
- Rule: a `GET` on a plural collection path needs a `cursor` query parameter and a `limit` query parameter whose schema has `maximum`; a missing `maximum` is reported once at the parameter definition.
- Limit: the numbers (`100`, `25`) are house choices, and adding a `maximum` to a published parameter is itself breaking for clients that send more.

**DR12 closed enum in a response** (evolvability, major).
- Flawed: `Order.status` is `{type: string, enum: [pending, paid, shipped]}`.
- The enum is a promise that no other value will ever appear, so adding `refunded` breaks every strict consumer.
- Measured with Pydantic 2.14.3: validating `{"status": "refunded"}` against a model whose field is a two-member `Enum` (`pending`, `paid`) raises a `ValidationError` of type `enum` with the message `Input should be 'pending' or 'paid'`.
- Zalando's guidance is an open-ended list of values via `examples` for enumeration types (rule 112), and its event compatibility rule 209 lists "Adding new values to extensible enum fields" as a backward compatible change, pointing to rules 112 and 108 (Zalando RESTful API Guidelines, as of 2026-11).
- Fix: `{type: string, examples: [pending, paid, shipped]}` and a client rule to treat an unknown value as "other".
- Rule: any schema reachable from a response that has an `enum` keyword.
- Limit: a request-side `enum` is fine (the server validates it), and a response enum is sometimes genuinely closed, so a real rollout needs a reviewed opt-out.

**DR13 errors that are not Problem Details** (evolvability, major).
- Flawed: `components.responses.Problem` serves `application/json` with `{error: string}`.
- RFC 9457 defines `application/problem+json` with the members `type`, `title`, `status`, `detail`, and `instance` (RFC 9457 Section 3.1), and says clients "MUST ignore any such extensions that they don't recognize", which is what lets an error type grow (RFC 9457 Section 3.2).
- The `status` member is advisory and "Generators MUST use the same status code in the actual HTTP response" (RFC 9457 Section 3.1.2), and problem generators are warned against exposing "a stack dump" (RFC 9457 Section 5).
- Frameworks do not do this for you: FastAPI 0.162.0 documents its automatic `422` as `application/json` with `HTTPValidationError` (measured).
- Fix: one shared `Problem` response under `application/problem+json`, referenced by `default`; see [[Problem-Details-for-HTTP-APIs-RFC-9457]] and [[Mapping-Pydantic-Validation-Errors-to-RFC-9457-Problem-Details]].
- Rule: each operation needs at least one `4xx`, `5xx`, or `default` response, and each such response must offer an `application/problem+json` media type; findings are deduplicated at the response definition.

#### C. Operational contract (DR14, DR15, DR25)

**DR14 rate limit with no Retry-After** (security, major).
- Flawed: `GET /products` documents no `429`, and the shared `TooManyRequests` response has no `Retry-After` header.
- `429 Too Many Requests` "indicates that the user has sent too many requests in a given amount of time" and the response "MAY include a Retry-After header" (RFC 6585 Section 4); `Retry-After` is an HTTP-date or `delay-seconds`, a non-negative decimal integer (RFC 9110 Section 10.2.3).
- Without the header, every client invents its own backoff and the herd retries together.
- Fix: a shared `429` response with a `Retry-After` header of `{type: integer, minimum: 0}` on every operation; the quota design is in [[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]].
- Rule: every operation must document `429`, and the resolved response must have a `retry-after` header.
- Limit: the RFC says "MAY"; requiring it is house policy, justified because the spec is the only place a client learns the header exists.

**DR15 POST without an Idempotency-Key** (architecture, blocker).
- Flawed: `POST /orders/{orderId}/payments` has no `Idempotency-Key` parameter.
- `POST` is not idempotent: "PUT, DELETE, and safe request methods are" (RFC 9110 Section 9.2.2), and "A client SHOULD NOT automatically retry a request with a non-idempotent method unless it has some means" to know the retry is safe (RFC 9110 Section 9.2.2).
- A timeout after the server committed the charge leaves the client choosing between a lost payment and a double charge.
- The IETF draft `draft-ietf-httpapi-idempotency-key-header-09` (November 2026, expires 25 May 2027, still a draft) defines `Idempotency-Key` as an Item Structured Header Field whose value "MUST be a String" (draft-09 Section 2.1), and its error handling section maps a missing key to `400`, a reused key with a different payload to `422`, and a retry while the first request is in flight to `409`, each as a SHOULD (draft-09 Section 2.7).
- Fix: a required header parameter, `{name: Idempotency-Key, in: header, required: true, schema: {type: string, maxLength: 255}}`, on every `POST`; the state machine is in [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]] (written against draft-08) and the payment design is in [[System-Design-Drill-Ledger-and-Payment-Processing-API-with-Idempotency-and-Webhooks]].
- Rule: every `POST` needs a header parameter named `Idempotency-Key` (case-insensitive) with `required: true`; an operation parameter overrides a path-item parameter of the same name and location, which the lab tests.
- Limit: the draft leaves it to the resource whether the key is mandatory, so "every `POST`" is a policy.

**DR25 deprecated operation without Sunset** (evolvability, minor).
- Flawed: `deprecated: true` on `GET /orders/{orderId}/receipt`, with no `Sunset` response header.
- `deprecated` is a flag only: "Consumers SHOULD refrain from usage of the declared operation" (OpenAPI 3.2.1 Section 4.10.1), and it names no date.
- `Sunset` carries the HTTP-date when the resource is "expected to become unresponsive" (RFC 8594 Section 3), and `Deprecation` carries the date it was or will be deprecated as a Structured Field Date such as `Deprecation: @1688169599` (RFC 9745 Section 2.1).
- Fix: both headers on the success responses of a deprecated operation; the programme around them is in [[Deprecation-Header-RFC-9745-and-Sunset-Header-RFC-8594]].
- Rule: for a deprecated operation, every `2xx` response must declare `deprecation` and `sunset` headers, reported one finding per missing header.
- Limit: it checks presence in the spec, not that the server sends the header or that the date is real.

#### D. Security (DR16 to DR24)

**DR16 unauthenticated operation** (security, blocker).
- Flawed: `GET /orders/{orderId}/items` with `security: []`.
- The spec makes anonymity easy to write and hard to see: the operation `security` overrides the top-level one, an empty list means none, and "An empty Security Requirement Object ({}) indicates anonymous access is supported" (OpenAPI 3.2.1 Section 4.30); the top-level list "can be incomplete, up to being empty or absent" (OpenAPI 3.2.1 Section 4.1.1).
- This is the first question of OWASP API2:2023, Broken Authentication, and a public endpoint should be a decision, not an omission.
- Fix: an explicit requirement with scopes on every protected operation, and a house extension `x-public: true` (extension names must start with `x-`, OpenAPI 3.2.1 Section 5) on the few operations that are deliberately anonymous, such as `GET /products`.
- Rule: the effective requirement (the operation's `security`, else the document's) must be a non-empty list with no empty `{}` entry, unless the operation carries `x-public: true`.
- Limit: `x-public` is a convention the linter itself defines, so its use must be reviewed like any exemption.

**DR17 API key in the query string** (security, major).
- Flawed: a security scheme `{type: apiKey, in: query, name: api_key}`.
- URLs are logged by proxies, load balancers, and browsers, and RFC 6750 says the query-parameter method SHOULD NOT be used unless the token cannot travel in the `Authorization` request header field or the HTTP request entity-body, citing "the high likelihood that the URL containing the access token will be logged" (RFC 6750 Section 2.3).
- OWASP lists "Sends sensitive authentication details, such as auth tokens and passwords in the URL" as a vulnerable API2 condition (OWASP API Security Top 10 2023, API2).
- Fix: a header-borne credential, either `type: http` with `scheme: bearer`, or `oauth2`.
- Rule: any `apiKey` scheme with `in: query`, reported at the scheme definition whether or not an operation uses it.

**DR18 implicit and password OAuth flows** (security, major).
- Flawed: `flows.implicit` added to the OAuth scheme.
- The implicit grant issues the access token in the authorization response, where it leaks and replays, and "clients SHOULD NOT use the implicit grant" (RFC 9700 Section 2.1.2); the resource owner password grant "MUST NOT be used" (RFC 9700 Section 2.4).
- Fix: `authorizationCode` with PKCE, since "Public clients MUST use PKCE" (RFC 9700 Section 2.1.1), and `clientCredentials` for service-to-service calls; OpenAPI 3.2.1 also defines a `deviceAuthorization` field for the OAuth Device Authorization flow (OpenAPI 3.2.1 Section 4.28.1), for input-constrained devices.
- Rule: any scheme with a `flows` key named `implicit` or `password`.
- Related: [[OAuth-2-0-to-OAuth-2-1-and-RFC-9700-Security-BCP]].

**DR19 scope-less OAuth requirement** (security, blocker).
- Flawed: `GET /orders` requires `shopfront_oauth: []`.
- For `oauth2` and `openIdConnect` the requirement value is "a list of scope names required for the execution, and the list MAY be empty" (OpenAPI 3.2.1 Section 4.30.1), so an empty list documents that any valid token, including one issued for a different purpose, may call the operation.
- That is broken function level authorization in spec form, which OWASP describes as a regular user reaching administrative functions (OWASP API Security Top 10 2023, API5).
- Fix: least-privilege scopes per operation: `orders:read`, `orders:write`, and `orders:admin` for `DELETE`.
- Rule: any requirement entry, top-level or per operation, that names an `oauth2` or `openIdConnect` scheme with an empty scope list.
- Limit: scopes are function-level; which order a caller may touch is an object-level check the spec cannot express.

**DR20 mass assignment** (security, blocker).
- Flawed: `OrderCreate` gains writable `status` and `is_admin` properties and loses `additionalProperties: false`.
- A client that can send `status: "paid"` or `is_admin: true` writes fields the server meant to own; OWASP API3:2023 covers a user who can "change, add/or delete the value of a sensitive object's property" (formerly "Mass Assignment").
- A real instance: on 2012-03-04 a GitHub user used a flaw in the public key update form to add a key to the `rails` organization; GitHub's post gives the root cause as "a failure to properly check incoming form parameters, a problem known as the mass-assignment vulnerability" (GitHub blog, "Public Key Security Vulnerability and Mitigation").
- `readOnly` is not a defense: it is an annotation, and a resource "MAY either ignore a readOnly field or treat it as an error" (OpenAPI 3.2.1 Section 4.24.5.2, citing JSON Schema 2020-12 Section 9.4).
- Fix: a dedicated request schema (`OrderCreate`) without server-controlled fields, closed with `additionalProperties: false`; with Pydantic, `ConfigDict(extra="forbid")` emits `"additionalProperties": false` (measured with Pydantic 2.14.3 through FastAPI 0.162.0).
- Trap in the fix: `additionalProperties: false` beside `allOf` rejects the properties the `allOf` branches declare, because `additionalProperties` sees only its own sibling `properties`; `unevaluatedProperties: false` is the composition-safe form (measured with jsonschema 4.26.0 in the lab test).
- Rule: every request schema with `properties` must be closed (`unevaluatedProperties: false`, or `additionalProperties: false` without `allOf`), and no property named `id`, `status`, `total`, `created_at`, `updated_at`, `owner_id`, `role`, or `is_admin` may be writable unless `readOnly: true`.
- Related: [[Defeating-BOPLA-and-Mass-Assignment-API3-2023-Strict-Input-Output-Schemas]] and [[Case-Study-Multi-Tenant-BOLA-and-Mass-Assignment-Privilege-Escalation]].

**DR21 excessive data exposure** (security, blocker).
- Flawed: `Order` responses include `internal_cost`.
- The other half of API3:2023: "The API endpoint exposes properties of an object that are considered sensitive and should not be read by the user" (previously "Excessive Data Exposure").
- Fix: the response schema is an allow-list the server enforces, so a column added to the database does not appear on the wire by default.
- Rule: any property of a response-reachable schema whose name matches `password`, `passwd`, `secret`, `ssn`, `card_number`, `cvv`, `internal_`, `margin`, or `salt`; the finding points at the property, not at the shared schema it references.
- Limit: a name regex finds obvious cases only; it cannot know that `notes` holds a customer's private text.

**DR22 cleartext server** (security, blocker).
- Flawed: `servers` contains `http://api.shopfront.example/v1`.
- Cleartext exposes credentials and bodies to every hop; OWASP lists a missing TLS among the security misconfiguration conditions (OWASP API Security Top 10 2023, API8), and OpenAPI itself requires TLS for the `oauth2MetadataUrl` (OpenAPI 3.2.1 Section 4.27.1).
- Fix: `https://` only, with HSTS at the edge.
- Rule: a document-level `servers[].url` that starts with `http://`.
- Limit: the lab scans only the top-level `servers` list; Path Item and Operation `servers` overrides are not scanned.

**DR23 unbounded request input** (security, major).
- Flawed: `OrderCreate.items` has no `maxItems` and `note` has no `maxLength`.
- A schema without bounds validates a 50 MB string; OWASP's API4 limit list includes "Maximum upload file size" and "Number of operations to perform in a single API client request" (OWASP API Security Top 10 2023, API4).
- Fix: `maxItems: 100` on arrays and `maxLength` on strings, so the gateway or the model validator rejects oversize input before business logic; see [[Unrestricted-Resource-Consumption-API4-2023-Payload-Depth-and-Limit-Guards]].
- Rule: any request-reachable string without `maxLength`, unless it has `enum`, `const`, or a `format` of `uuid`, `date-time`, or `date`, and any request-reachable array without `maxItems`.
- Limit: a `pattern` that happens to bound length is not recognized; declare `maxLength` as well.

**DR24 SSRF-able URL field** (security, major).
- Flawed: `WebhookSubscriptionCreate.url` has `format: uri` but no `pattern`.
- OWASP API7:2023 describes SSRF as an API "fetching a remote resource without validating the user-supplied URL", and names webhooks as a common cause (OWASP API Security Top 10 2023, API7).
- Fix in the spec: `pattern: ^https://` and `maxLength: 2048`; this is documentation and a first filter only, because `https://169.254.169.254/` matches the pattern.
- The real defense is at fetch time: DNS pinning and a private-range socket guard, covered in [[Preventing-SSRF-API7-2023-DNS-Pinning-and-Private-CIDR-Socket-Guards]] and the delivery design in [[System-Design-Drill-High-Fan-Out-Webhook-and-Event-Delivery-Platform]].
- Rule: a request-reachable string property whose name matches `url`, `uri`, `callback`, `endpoint`, or `webhook` and whose `pattern` does not start with `^https://`.

### Running a review in the right order

A staff review is triage, not a checklist walk.
The lab ranks by three questions, in order.

1. Is the harm silent and irreversible: money rounded (`DR08`), a duplicate charge (`DR15`), an overwritten update (`DR07`), a leaked field (`DR21`)?
2. Is the harm exploitable by an outsider with no special access: anonymous operations (`DR16`), mass assignment (`DR20`), cleartext (`DR22`), unbounded pages (`DR11`)?
3. Is the harm paid later at the first change: closed enums (`DR12`), bare arrays (`DR10`), plain JSON `PATCH` (`DR04`)?

The 10 blockers are the first two groups: the eight examples above plus `DR02` (a state-changing `GET`) and `DR19` (scope-less OAuth); the 13 majors are the third group plus semantic mistakes that clients can work around; the 2 minors (`DR05`, `DR25`) are cheap to defer.
A published API changes the order: the cheapest additive fixes (a `Location` header, `ETag`, `Retry-After`, an `x-public` annotation, scopes on a new version) go first, and fixes that break clients (`DR06` identifier type, `DR08` money shape, a new required `Idempotency-Key`) need a versioning plan; see [[Anatomy-of-Breaking-Changes-in-HTTP-and-JSON-APIs]] and [[System-Design-Drill-Ten-Year-API-Versioning-and-Zero-Downtime-Schema-Evolution-Engine]].

### What a spec linter cannot see

A spec describes the contract; it does not prove the implementation.
Broken object level authorization lives in the query that fetches the row, so `DR06` can only lower the odds; [[Defeating-BOLA-API1-2023-Tenant-Scoped-Queries-and-PostgreSQL-RLS]] is the real control.
Business-logic abuse (a coupon applied 1000 times) has no spec signature at all; see [[Protecting-Sensitive-Business-Flows-API6-2023-Anti-Automation-and-Bot-Defense]].
Drift is the third gap: the spec and the running service disagree unless a gate compares them, which is the subject of [[Design-First-vs-Code-First-OpenAPI-and-CI-Drift-Gates]].

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Rules, mutators | 25 each, `DR01` to `DR25` | lab: `len(FLAWS)` is `25` |
| Categories | 8 architecture, 12 security, 5 evolvability | lab: `Counter` over `RULES`, CPython 3.14.6, macOS 27.3 arm64 |
| Severities | 10 blocker, 13 major, 2 minor | lab: same run |
| Clean spec | 7 paths, 10 operations, 0 findings | lab: `lint(clean_spec()) == []` |
| Flawed spec | 10 paths, 13 operations, 32 findings, 25 distinct rules | lab: `python -m ...api_design_review` output below |
| Validator verdict | `openapi-spec-validator` 0.9.0 accepts every flawed spec, including `"openapi": "3.2.1"` | lab: `validate(doc)` in every test |
| Test count and time | 39 passed in 2.21 s | lab: `uv run --frozen pytest ... -v`, CPython 3.14.6, macOS 27.3 arm64 (Darwin 27.3.0), rerun by the verifier on 2026-11-29 |
| OpenAPI 3.2.1 release | 2026-09-10 | OpenAPI 3.2.1 Appendix A |
| `Limit` bounds | `minimum` 1, `maximum` 100, `default` 25 | house choice in `clean_spec()` |
| Path depth threshold | 3 literal segments | house constant `MAX_COLLECTION_SEGMENTS` |
| Zalando sub-resource guidance | at most 3 levels | Zalando guidelines (as of 2026-11) |
| Binary64 integer limit | `float(2**53 + 1) == float(2**53)` is `True` | lab test, CPython 3.14.6 |
| Float sum | `sum([0.1] * 3)` is `0.30000000000000004` | lab test, CPython 3.14.6 |
| FastAPI default OpenAPI version | `3.1.0` | measured with FastAPI 0.162.0; `fastapi/applications.py`, `FastAPI.__init__` docstring for `openapi_version` |
| FastAPI default responses for a plain `POST` | `200` and `422` (`application/json`) | measured with FastAPI 0.162.0 |
| Idempotency-Key draft | `-09`, November 2026, expires 25 May 2027 | datatracker page (as of 2026-11) |
| `Retry-After` value | HTTP-date or `delay-seconds` (`1*DIGIT`) | RFC 9110 Section 10.2.3 |

## Portability

| Dimension | Result | Proof |
| --- | --- | --- |
| CPython 3.14.6 (workspace venv) | 39 passed | ran `uv run --frozen pytest` once, macOS 27.3 arm64 |
| CPython 3.12.16, 3.13.18, 3.14.10, 3.15.2, 3.15.2t | not run | lab checks were paused by the user on 2026-11-11, so no `uv run --python <v>` leg was executed |
| Debian Trixie and Alpine musl containers | not run | same pause; the lab is pure Python with no C extension of its own, which is a prediction, not a result |
| `openapi-spec-validator` 0.9.0 | accepts `openapi: 3.1.0`, `3.2.0`, and `3.2.1` on a minimal document (`info` and empty `paths`); `3.2` maps to its own `openapi_v32_spec_validator` | ran `validate()` in this environment; `openapi_spec_validator/validation/__init__.py` |
| FastAPI 0.162.0 | emits OpenAPI `3.1.0` by default and documents `422` as `application/json` | ran a probe app and read `app.openapi()` |
| Pydantic 2.14.3 | `extra="forbid"` emits `additionalProperties: false`; an `Enum` field rejects an unknown value with error type `enum` | ran a probe |
| jsonschema 4.26.0 | `additionalProperties: false` beside `allOf` rejects the branch's own property; `unevaluatedProperties: false` accepts it | `test_additional_properties_false_beside_allof_closes_the_wrong_door` |
| Uvicorn, Hypercorn, Granian | not applicable | the lab lints a static document and starts no server |
| HTTP/1.1, HTTP/2, HTTP/3 | rules cite version-independent semantics | HTTP/1.1, HTTP/2, and HTTP/3 "rely on the semantics defined by" RFC 9110 (RFC 9110 Section 1.2) |

## Worked example

Implementation: [implementation](../labs/src/api_labs/f25_interview_drills_and_design_reviews/api_design_review.py).
Test: [test](../labs/tests/f25_interview_drills_and_design_reviews/test_api_design_review_drill_critiquing_and_fixing_a_flawed_rest_openapi_spec.py).

The excerpts below are simplified excerpts of `api_design_review.py`: they are copied from the file, with the other 20 rules, the clean spec literal, and most mutators omitted.

The closure test that makes `DR20` correct for composed schemas:

```python
def is_closed(schema: Mapping[str, Any]) -> bool:
    """`additionalProperties: false` beside `allOf` rejects every property the branches declare."""
    if schema.get("unevaluatedProperties") is False:
        return True
    return schema.get("additionalProperties") is False and "allOf" not in schema
```

Three rules, one per group: a status code and header check (`DR03`), a precondition check (`DR07`), and a request-schema check (`DR20`):

```python
def dr03(doc: Doc) -> Iterator[Finding]:
    for op in operations(doc):
        if op.method != "post" or not is_collection(op.template):
            continue
        rs = op_responses(doc, op)
        if "202" in rs:
            continue
        if "201" not in rs:
            yield Finding("DR03", op.where, "POST to a collection must answer 201 (or 202)")
        elif "location" not in header_names(doc, rs["201"][0], rs["201"][1]):
            yield Finding("DR03", f"{op.where}/responses/201", "201 must carry a Location header")
```

```python
def dr07(doc: Doc) -> Iterator[Finding]:
    for op in operations(doc):
        if not op.template.rstrip("/").endswith("}"):
            continue
        if op.method in ("put", "patch", "delete"):
            names = {
                str(p.get("name", "")).lower()
                for p, _w in op_parameters(doc, op)
                if p.get("in") == "header"
            }
            if "if-match" not in names:
                yield Finding(
                    "DR07", op.where, "no If-Match: concurrent writers overwrite each other"
                )
        if op.method == "get":
            ok = op_responses(doc, op).get("200")
            if ok and "etag" not in header_names(doc, ok[0], ok[1]):
                yield Finding(
                    "DR07", f"{op.where}/responses/200", "no ETag: clients have no validator"
                )
```

```python
def dr20(doc: Doc) -> Iterator[Finding]:
    for schema, where in request_schemas(doc):
        if "properties" not in schema:
            continue
        if not is_closed(schema):
            yield Finding("DR20", where, "request object accepts unknown properties")
        for name, prop, prop_where in properties(doc, schema, where):
            if name.lower() in SERVER_CONTROLLED and prop.get("readOnly") is not True:
                yield Finding("DR20", prop_where, f"client can write server-controlled {name!r}")
```

Each mutator is a few lines that turn the clean spec into the flawed one for one rule; these are the before-and-after of the drill:

```python
def f03(d: Doc) -> None:
    post = _paths(d)["/orders"]["post"]
    post["responses"]["200"] = {
        "description": "OK.",
        "content": post["responses"].pop("201")["content"],
    }
```

```python
def f07(d: Doc) -> None:
    item = _paths(d)["/orders/{orderId}"]
    del item["get"]["responses"]["200"]["headers"]
    del item["patch"]["parameters"], item["delete"]["parameters"]
```

```python
def f20(d: Doc) -> None:
    create = _comp(d, "schemas")["OrderCreate"]
    create["properties"]["status"] = _str(32)
    create["properties"]["is_admin"] = {"type": "boolean"}
    del create["additionalProperties"]
```

The tests prove four things.
First, the clean spec validates and has zero findings.
Second, the flawed spec validates yet trips all 25 rules with 32 findings.
Third, for each code, `with_flaws(code)` alone is valid OpenAPI, yields exactly `{code}`, and points at the flaw location (`WHERE[code]` is a substring of a finding pointer), which makes each test fail if its rule stops firing and also if it starts firing on another flaw.
Fourth, edge cases: `security: [{}]` versus `x-public`, operation parameters overriding path-item parameters, `202` versus `201`, unit-less integer money, the `allOf` closure trap, `readOnly` fields, and `$ref` cycles.

Command and environment: run from `labs/` on CPython 3.14.6, macOS 27.3 arm64, pytest 9.2.0:

```sh
uv run --frozen pytest tests/f25_interview_drills_and_design_reviews/test_api_design_review_drill_critiquing_and_fixing_a_flawed_rest_openapi_spec.py -v
```

Captured output (the test file path prefix is elided, and the 25 parametrized lines are shown for `DR01`, `DR12`, and `DR25` only):

```text
collected 39 items

test_clean_spec_is_valid_openapi_and_passes_every_rule PASSED [  2%]
test_flawed_spec_is_valid_openapi_yet_trips_all_25_rules PASSED [  5%]
test_each_flaw_alone_triggers_exactly_its_own_rule_at_the_flaw[DR01] PASSED [  7%]
test_each_flaw_alone_triggers_exactly_its_own_rule_at_the_flaw[DR12] PASSED [ 35%]
test_each_flaw_alone_triggers_exactly_its_own_rule_at_the_flaw[DR25] PASSED [ 69%]
test_rule_registry_matches_the_mutators_and_the_category_split PASSED [ 71%]
test_lint_is_deterministic_and_never_mutates_the_document PASSED [ 74%]
test_render_puts_code_severity_category_and_pointer_on_one_line PASSED [ 76%]
test_anonymous_access_needs_x_public_and_inherits_the_global_requirement PASSED [ 79%]
test_operation_parameter_overrides_the_path_item_parameter PASSED [ 82%]
test_post_to_a_collection_may_answer_202_but_201_needs_location PASSED [ 84%]
test_unit_less_integer_money_is_flagged_but_a_currency_sibling_clears_it PASSED [ 87%]
test_binary_float_and_json_number_range_are_why_money_is_a_string PASSED [ 89%]
test_additional_properties_false_beside_allof_closes_the_wrong_door PASSED [ 92%]
test_server_controlled_field_is_allowed_only_when_read_only PASSED [ 94%]
test_refs_must_be_local_acyclic_and_resolvable PASSED [ 97%]
test_schema_walk_terminates_on_a_self_referential_schema PASSED [100%]

============================== 39 passed in 2.21s ==============================
```

The linter's report on the flawed spec, from `uv run --frozen python -m api_labs.f25_interview_drills_and_design_reviews.api_design_review` (same machine and interpreter; the message column is cut at 70 characters here for width, the pointer is complete):

```text
DR01 major   architecture #/paths/~1createOrder
DR02 blocker architecture #/paths/~1orders~1{orderId}~1cancel/get
DR03 major   architecture #/paths/~1orders/post
DR04 major   evolvability #/paths/~1orders~1{orderId}/patch/requestBody/content/application/json
DR05 minor   architecture #/paths/~1customers~1{customerId}~1orders~1{orderId}~1items~1{itemId}~1reviews
DR06 major   security     #/components/parameters/OrderId
DR07 blocker architecture #/paths/~1orders~1{orderId}/delete
DR07 blocker architecture #/paths/~1orders~1{orderId}/get/responses/200
DR07 blocker architecture #/paths/~1orders~1{orderId}/patch
DR08 blocker architecture #/components/schemas/Order/properties/total
DR09 major   architecture #/components/schemas/Order/properties/created_at
DR10 major   evolvability #/paths/~1orders/get/responses/200/content/application/json
DR11 blocker security     #/components/parameters/Limit
DR11 blocker security     #/paths/~1products/get
DR12 major   evolvability #/components/schemas/Order/properties/status
DR13 major   evolvability #/components/responses/Problem
DR14 major   security     #/components/responses/TooManyRequests
DR14 major   security     #/paths/~1products/get/responses
DR15 blocker architecture #/paths/~1orders~1{orderId}~1payments/post
DR16 blocker security     #/paths/~1orders~1{orderId}~1items/get
DR17 major   security     #/components/securitySchemes/legacy_key
DR18 major   security     #/components/securitySchemes/shopfront_oauth/flows/implicit
DR19 blocker security     #/paths/~1orders/get/security/0
DR20 blocker security     #/components/schemas/OrderCreate
DR20 blocker security     #/components/schemas/OrderCreate/properties/is_admin
DR20 blocker security     #/components/schemas/OrderCreate/properties/status
DR21 blocker security     #/components/schemas/Order/properties/internal_cost
DR22 blocker security     #/servers/1
DR23 major   security     #/components/schemas/OrderCreate/properties/items
DR23 major   security     #/components/schemas/OrderCreate/properties/note
DR24 major   security     #/components/schemas/WebhookSubscriptionCreate/properties/url
DR25 minor   evolvability #/paths/~1orders~1{orderId}~1receipt/get/responses/200
32 findings, 25 distinct rules
```

Read the pointers as the fix list: `DR13`, `DR14`, and `DR06` point at shared components, so one edit in `components` fixes every operation that references them, while `DR07` and `DR15` point at operations, so each needs its own edit.

## Pitfalls

> [!warning] Treating `readOnly` as write protection
> Trigger: the spec marks `id` and `status` as `readOnly: true` and reuses one schema for create and read.
> Symptom: a client sends `status: "paid"` and the server stores it, because `readOnly` is an annotation that a resource "MAY either ignore ... or treat ... as an error" (OpenAPI 3.2.1 Section 4.24.5.2).
> Fix: separate request and response schemas, close the request schema, and have the server reject or strip server-controlled fields; FastAPI has a `separate_input_output_schemas` application option (`fastapi/applications.py`, `FastAPI.__init__`, FastAPI 0.162.0) for this split.
> Incident: GitHub, 2012-03-04, root cause "a failure to properly check incoming form parameters", the mass-assignment vulnerability (GitHub blog, "Public Key Security Vulnerability and Mitigation").

> [!warning] `additionalProperties: false` next to `allOf`
> Trigger: a request schema is built as `allOf: [Base, Extra]` and closed with `additionalProperties: false` to stop mass assignment.
> Symptom: every legitimate field is rejected, because the keyword only sees its own sibling `properties`; the lab test shows `{"a": 1}` fails against that schema and passes against `unevaluatedProperties: false`.
> Fix: use `unevaluatedProperties: false` when composing, or flatten the schema; `is_closed()` in the lab encodes the rule.

> [!warning] Fixing a published contract by tightening it
> Trigger: a review adds `maximum: 100` to `limit`, `maxLength` to a string, or a required `Idempotency-Key` header on a live API.
> Symptom: clients that sent `limit=500`, long notes, or no header now get `400`, and a green linter ships an outage.
> Fix: run the breaking-change diff against the published spec ([[Breaking-Change-Detection-and-Semantic-OpenAPI-Diffing]]), enforce the new limit in warn mode first, and use a brownout schedule before the hard cut.

> [!warning] Frameworks emit the flaws by default
> Trigger: a code-first FastAPI service generates its own spec.
> Symptom: a `POST` documents `200` instead of `201` (`DR03`), validation errors are `application/json` `HTTPValidationError` instead of `application/problem+json` (`DR13`), and no `429`, `ETag`, or `Idempotency-Key` appears (`DR07`, `DR14`, `DR15`); all measured with FastAPI 0.162.0.
> Fix: set `status_code=201`, register a Problem Details exception handler, and add the shared responses and parameters through `responses=` and dependencies, then lint the generated document in CI.

> [!warning] Closed enums in responses, open enums in requests
> Trigger: one enum is shared between a request and a response schema.
> Symptom: the response side breaks consumers on the first new value; Pydantic 2.14.3 raises an error of type `enum` for an unknown member.
> Fix: define the response field as an open string with `examples`, keep a closed `enum` on the request side, and tell clients to map unknown values to a default.

> [!warning] An exemption extension that nobody audits
> Trigger: `x-public: true` is added to silence `DR16`.
> Symptom: a protected operation becomes anonymous with a one-line diff that the linter accepts.
> Fix: require a code owner approval on any diff that adds `x-public`, and list the current set of public operations in the review output.

> [!warning] A pattern mistaken for an SSRF defense
> Trigger: `url` has `pattern: ^https://`, and the team closes the SSRF ticket.
> Symptom: `https://169.254.169.254/` and a DNS name that resolves to a private address both pass.
> Fix: validate at fetch time with DNS pinning and a private-range guard, as in [[Preventing-SSRF-API7-2023-DNS-Pinning-and-Private-CIDR-Socket-Guards]].

## Security and robustness

Threat model: the attacker reads the published spec (it is often public) and uses it as a map, so every flaw above is also reconnaissance.
The OWASP mapping used by the rules is API1 (`DR06`), API2 (`DR16`, `DR17`), API3 (`DR20`, `DR21`), API4 (`DR11`, `DR23`), API5 (`DR19`), API7 (`DR24`), and API8 (`DR22`); the whole list and its ranking are in [[OWASP-API-Security-Top-10-2023-Complete-Threat-Model]].
The three OWASP categories not mapped here need runtime evidence: API6 (business flows), API9 (inventory, partly visible through [[Improper-Inventory-Management-API9-2023-and-Unsafe-Consumption-of-APIs-API10-2023]]), and API10 (unsafe consumption of upstream APIs); the spec lint is silent on them by design.

Defense in depth for each class has three layers, and the spec is only the first.

- Spec layer: this linter, run on every pull request, which turns policy into a failing check.
- Edge layer: a gateway that validates requests against the spec (bounds, closed objects, content types, body size) before the service sees them.
- Runtime layer: authorization on the object, rate limits keyed by principal, idempotency storage, and SSRF-safe fetchers.

Robustness of the linter itself matters because it parses untrusted documents.
It never fetches (`deref()` raises `RefError` on any `$ref` not starting with `#/`), it detects reference cycles, and its schema walk is bounded by a visited set, so a hostile spec cannot make CI fetch an internal URL or loop forever; this follows OpenAPI 3.2.1 Sections 6.5 and 6.6.
It does not mutate the input (tested with a deep copy comparison), and its output is sorted, so a diff of two reports is a diff of two specs.
Input validation edge cases it handles: operations whose `parameters` mix `$ref` and inline entries, path-item parameters overridden at the operation, media types with parameters (`application/merge-patch+json; charset=utf-8`), and `default` responses.
OpenAPI also says a header parameter named `Accept`, `Content-Type`, or `Authorization` "SHALL be ignored" (OpenAPI 3.2.1 Section 4.12.2.1), so a spec cannot document bearer authentication as a header parameter; it must use a security scheme, which is why `DR17` and `DR19` read `securitySchemes` and `security` rather than parameters.

## The principal's view

The decision is where the design review lives: in a weekly meeting, in a document, or in the build.
Meetings do not scale past a handful of services and do not remember; documents rot; a linter with severity levels runs on every spec change and records what was accepted.
The staff move is to put the 10 blockers in CI as hard failures from day one, put the 13 majors in as warnings with a ratchet (the count per repository may not increase), and treat the 2 minors as report-only, so the organization improves monotonically without a flag day.
The cost is a rule set someone must own: each rule needs an owner, a rationale citing a standard, a fix that is additive where possible, and an exemption path with an expiry; rolling it across hundreds of repositories is the subject of [[Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories]], and the human side is [[Running-an-API-Design-Review-Board-Lightweight-AIPs-and-Review-Checklists]].

Three judgments separate levels here.

- Rule count: 25 rules is a drill, not a target; every rule added is a rule teams must learn, and a rule with a 30 percent false-positive rate trains people to ignore the gate.
- Protocol choice: some flaws are properties of REST over HTTP and disappear elsewhere; a gRPC service has no verb-in-path or `GET` side effect, and a GraphQL service moves `DR11` into query-cost limits, so pick the protocol first and the review second; see [[Case-Study-GraphQL-Batching-and-Circular-Fragment-DoS-Outage]] under the case studies for the failure mode on that side.
- Source of truth: a design-first spec reviewed before code makes every fix cheap, while a code-first spec makes the linter a drift detector; choose per team and record it ([[Design-First-vs-Code-First-OpenAPI-and-CI-Drift-Gates]]).

Where this approach is wrong: an internal prototype with three known clients, a spec generated from a legacy system you cannot change, and any contract where the cost of a rule (a new version) exceeds the risk it removes.
Say so in the review rather than failing the gate silently.

## Interview questions

> [!question] L5: Why is `GET /orders/{orderId}/cancel` a design error, and what do you replace it with?
>
> > [!success]- Answer
> > `GET` is a safe method, so the client neither requests nor expects a state change (RFC 9110 Section 9.2.1).
> > Crawlers, prefetchers, and link previews follow `GET` links freely, so any of them can cancel an order.
> > Replace it with `POST /orders/{orderId}/cancellation`, which creates a cancellation resource and answers `201` with a `Location` header (RFC 9110 Section 9.3.3).
> > The `POST` also gets an `Idempotency-Key` so a retry cannot cancel twice.
> >
> > Follow-up: When would a state-changing operation legitimately be modelled as `PUT` instead of `POST`?

> [!question] L5: A create endpoint returns `200` with the new object in the body. What is missing, and why does it matter?
>
> > [!success]- Answer
> > RFC 9110 Section 9.3.3 says the server SHOULD send `201 Created` with a `Location` header when it creates a resource.
> > The `Location` is the identity of the new resource (RFC 9110 Section 10.2.2), so a client or a generated SDK can follow it without knowing the body's field names.
> > If creation is asynchronous, `202 Accepted` with a status-monitor link is the honest answer (RFC 9110 Section 15.3.3).
> > FastAPI documents `200` for a plain `@app.post`, so the flaw is the default.
> >
> > Follow-up: What should the `Location` header contain when the resource is created under a different host?

> [!question] L5: Why is `total: {type: number}` wrong for money, and what do you use instead?
>
> > [!success]- Answer
> > JSON numbers interoperate only up to IEEE 754 binary64 precision (RFC 8259 Section 6), and binary64 cannot hold most decimal fractions.
> > In CPython 3.14.6, `sum([0.1] * 3)` is `0.30000000000000004`, and an integer above 2^53 is rounded.
> > Use an object with a decimal `amount` string and an ISO 4217 `currency`, or integer minor units plus a currency.
> > The currency is part of the value, so the type must carry it.
> >
> > Follow-up: Zalando's standard money object uses a `number` with `format: decimal`; what must every consumer then do?

> [!question] L6: Predict the output: which validator calls print `False` and `True`?
>
> Simplified excerpt of `test_additional_properties_false_beside_allof_closes_the_wrong_door`, with `from jsonschema import Draft202012Validator`:
>
> ```python
> branch = {"properties": {"a": {"type": "integer"}}}
> naive = {"allOf": [branch], "additionalProperties": False}
> correct = {"allOf": [branch], "unevaluatedProperties": False}
> print(Draft202012Validator(naive).is_valid({"a": 1}))
> print(Draft202012Validator(correct).is_valid({"a": 1}))
> ```
>
> > [!success]- Answer
> > The first call prints `False` and the second prints `True` (jsonschema 4.26.0, the lab test).
> > `additionalProperties` looks only at the `properties` next to it, so `a`, declared inside the `allOf` branch, counts as additional.
> > `unevaluatedProperties` sees properties evaluated by the branches, so `a` is accepted and `{"a": 1, "is_admin": true}` is rejected.
> > A mass-assignment fix built on the naive form therefore breaks the endpoint instead of protecting it.
> >
> > Follow-up: Which keyword do you use when the schema uses `$ref` to a base schema in OpenAPI 3.1 or 3.2?

> [!question] L6: Two clients patch the same order and one change vanishes. What does the spec need, and what does the server do?
>
> > [!success]- Answer
> > The `GET` must return an `ETag` (RFC 9110 Section 8.8.3), and the `PATCH` and `DELETE` must take a required `If-Match` header (RFC 9110 Section 13.1.1).
> > The server compares with the strong function and answers `412 Precondition Failed` when the tag no longer matches (RFC 9110 Section 15.5.13).
> > To force clients to send the header, answer `428 Precondition Required` when it is absent (RFC 6585 Section 3).
> > Lint rule `DR07` checks both halves.
> >
> > Follow-up: Why is a `Last-Modified` timestamp a weaker validator than an `ETag` for this purpose?

> [!question] L6: Debug this API: customers report double charges after mobile timeouts. The spec for `POST /orders/{orderId}/payments` is below.
>
> ```yaml
> /orders/{orderId}/payments:
>   post:
>     operationId: createPayment
>     requestBody: {$ref: '#/components/requestBodies/PaymentCreate'}
>     responses:
>       '200': {description: OK}
> ```
>
> > [!success]- Answer
> > The operation has no `Idempotency-Key`, so a client that times out after the server committed the charge cannot tell whether to retry, and a retry creates a second payment (`POST` is not idempotent, RFC 9110 Section 9.2.2).
> > Add a required `Idempotency-Key` header parameter, store the key with a hash of the request, and return the stored result on a retry.
> > The IETF draft (draft-09) maps a missing key to `400`, a key reused with a different payload to `422`, and a concurrent duplicate to `409`.
> > The response should also be `201` with `Location`, and the rules `DR15` and `DR03` flag both defects.
> >
> > Follow-up: What do you store so that a crash between charging the card and recording the key cannot double charge?

> [!question] L6: `OrderCreate` is marked `readOnly: true` on `id` and `status`. Is the endpoint protected against mass assignment?
>
> > [!success]- Answer
> > No: `readOnly` is an annotation, and a resource may ignore it or treat it as an error (OpenAPI 3.2.1 Section 4.24.5.2).
> > Protection needs a request schema without those fields, closed with `additionalProperties: false` (or `unevaluatedProperties: false` when composed), and a server that rejects unknown fields.
> > With Pydantic, `ConfigDict(extra="forbid")` does both the validation and the schema keyword.
> > GitHub's 2012 incident was this class: "a failure to properly check incoming form parameters".
> >
> > Follow-up: How do you keep one source of truth for the order shape while having separate input and output schemas?

> [!question] L7+: A published v1 has 15 of these flaws. Which can you fix in place, and which need a new version?
>
> > [!success]- Answer
> > Additive fixes ship in place: a `Location` header, `ETag`, `Retry-After`, `Deprecation` and `Sunset` headers, scopes on a new scope name while the old one stays valid, and an `x-public` marker.
> > Tightening fixes are breaking for some client: `maximum` on `limit`, `maxLength`, a required `Idempotency-Key` or `If-Match`, `application/problem+json` replacing `application/json`, and any change of money or identifier type.
> > Stage them: advertise in the spec and headers, warn server-side, brown out, then enforce; replace shapes (money, identifiers, bare arrays) only in a new version with a bounded overlap.
> > Run the breaking-change diff on the cleaned spec, because a fix that passes the design linter can still break a client.
> >
> > Follow-up: How do you find which clients still send `limit=500` before you enforce the cap?

> [!question] L7+: Design the rollout of these 25 rules across 300 services without stopping feature work.
>
> > [!success]- Answer
> > Run the linter in report-only mode first and store a per-repository baseline of findings.
> > Fail CI on new blockers immediately, and on any increase in majors (a ratchet), while minors stay report-only.
> > Put exemptions in the spec (`x-public`-style annotations with an owner and an expiry date) so they are reviewed in the same diff.
> > Publish the false-positive rate per rule, and retire or tune any rule that exceeds a threshold, so the gate keeps its credibility.
> > Measure time-to-fix for blockers and the count of public operations, and review both monthly.
> >
> > Follow-up: A team argues `DR05` is wrong for their domain; what evidence changes the rule instead of exempting the team?

> [!question] L7+: Argue against one rule in this set and say what you would do instead.
>
> > [!success]- Answer
> > `DR12` (no closed enums in responses) is the weakest: some enums are genuinely closed (a currency code list, a protocol state machine), and an open string loses type safety and documentation.
> > The better rule is to require every closed response enum to carry a reviewed marker and a stated compatibility policy, which keeps the intent without forbidding the keyword.
> > The same reasoning applies to `DR05`, whose threshold of 3 literal segments is a house choice rather than a protocol limit.
> > A rule belongs in the blocker set only when the harm is silent or exploitable; style and taste rules belong in report-only mode.
> >
> > Follow-up: Which rules would you promote from major to blocker after one production incident, and what incident would justify it?

## Related

Prerequisites: [[Debug-This-API-Production-Incident-Exercises-in-FastAPI-and-SQLAlchemy]]

Next: [[System-Design-Drill-Ledger-and-Payment-Processing-API-with-Idempotency-and-Webhooks]]

See also: [[REST-APIs]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]]

Cross-links in this folder: [[The-Staff-Principal-and-Distinguished-API-Engineering-Bar]], [[System-Design-Drill-Multi-Tenant-Global-Rate-Limiter-and-Quota-Gateway]], [[System-Design-Drill-Ten-Year-API-Versioning-and-Zero-Downtime-Schema-Evolution-Engine]].

Cross-links elsewhere: [[OpenAPI-Linting-and-Automated-Style-Governance-with-Vacuum-and-Spectral]], [[Resource-Oriented-Design-Collections-Resources-and-Subresources]], [[HTTP-Method-Semantics-Safety-and-Idempotency-Invariants]], [[Optimistic-Concurrency-Control-If-Match-and-412-Precondition-Failed]], [[Partial-Updates-JSON-Merge-Patch-RFC-7396-vs-JSON-Patch-RFC-6902]], [[Resource-Identifiers-UUIDv4-vs-UUIDv7-ULID-and-Public-IDs]], [[Defeating-BFLA-API5-2023-Function-Level-Guards-and-Deny-By-Default-Routers]], [[Additive-Schema-Evolution-and-Tolerant-Reader-Patterns]].

- Lab: `labs/tests/f25_interview_drills_and_design_reviews/test_api_design_review_drill_critiquing_and_fixing_a_flawed_rest_openapi_spec.py`

## Further reading

- [RFC 9110, HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.html): Sections 9.2 (safe and idempotent methods), 9.3.3 (`POST`), 13.1.1 (`If-Match`), and 15.3.2 (`201`) are the basis of `DR02`, `DR03`, `DR07`, and `DR15`.
- [RFC 9457, Problem Details for HTTP APIs](https://www.rfc-editor.org/rfc/rfc9457.html): the error contract behind `DR13`, including the extension-member rule in Section 3.2.
- [RFC 6585, Additional HTTP Status Codes](https://www.rfc-editor.org/rfc/rfc6585.html): `428` (Section 3) and `429` (Section 4).
- [RFC 7396, JSON Merge Patch](https://www.rfc-editor.org/rfc/rfc7396.html) and [RFC 6902, JSON Patch](https://www.rfc-editor.org/rfc/rfc6902.html): the two patch media types `DR04` accepts.
- [RFC 8259, JSON](https://www.rfc-editor.org/rfc/rfc8259.html): Section 6 explains why money must not be a bare JSON number.
- [RFC 3339, Date and Time on the Internet](https://www.rfc-editor.org/rfc/rfc3339.html): the `date-time` profile in Section 5.6.
- [RFC 6750, Bearer Token Usage](https://www.rfc-editor.org/rfc/rfc6750.html) and [RFC 9700, OAuth 2.0 Security Best Current Practice](https://www.rfc-editor.org/rfc/rfc9700.html): the basis of `DR17` and `DR18`.
- [RFC 8594, The Sunset HTTP Header Field](https://www.rfc-editor.org/rfc/rfc8594.html) and [RFC 9745, The Deprecation HTTP Response Header Field](https://www.rfc-editor.org/rfc/rfc9745.html): the headers `DR25` requires.
- [OpenAPI Specification 3.2.1](https://spec.openapis.org/oas/latest.html): Sections 4.24.5.2 (`readOnly`), 4.30 (security requirements), and 6 (security considerations) govern several rules.
- [The Idempotency-Key HTTP Header Field, draft-ietf-httpapi-idempotency-key-header](https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/): the status-code mapping for `DR15`; a draft, so re-check before citing as final.
- [OWASP API Security Top 10 2023](https://owasp.org/API-Security/editions/2023/en/0x11-t10/): the threat taxonomy used for the security rules.
- [Zalando RESTful API and Event Guidelines](https://opensource.zalando.com/restful-api-guidelines/): a worked house style for nesting, top-level objects, money, and extensible enums.
- [GitHub, Public Key Security Vulnerability and Mitigation](https://github.blog/news-insights/company-news/public-key-security-vulnerability-and-mitigation/): a primary account of a real mass-assignment incident.
