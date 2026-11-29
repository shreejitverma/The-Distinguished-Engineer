---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/standard-webhooks/standard-webhooks/3d65b1824b6697f05a5a4584e7062bd23512fc8e/spec/standard-webhooks.md"
  - "https://raw.githubusercontent.com/standard-webhooks/standard-webhooks/3d65b1824b6697f05a5a4584e7062bd23512fc8e/spec/extensions/endpoint-verification.md"
  - "https://raw.githubusercontent.com/standard-webhooks/standard-webhooks/3d65b1824b6697f05a5a4584e7062bd23512fc8e/libraries/python/standardwebhooks/webhooks.py"
  - "https://docs.stripe.com/webhooks/signatures"
  - "https://docs.stripe.com/webhooks"
  - "https://raw.githubusercontent.com/stripe/stripe-python/v17.1.0/stripe/_webhook.py"
  - "https://docs.github.com/en/webhooks/using-webhooks/validating-webhook-deliveries"
  - "https://docs.github.com/en/webhooks/using-webhooks/best-practices-for-using-webhooks"
  - "https://docs.github.com/en/webhooks/webhook-events-and-payloads"
  - "https://docs.github.com/en/webhooks/using-webhooks/handling-failed-webhook-deliveries"
  - "https://github.blog/news-insights/company-news/github-availability-report-august-2023/"
  - "https://www.rfc-editor.org/rfc/rfc2104.html"
  - "https://www.rfc-editor.org/rfc/rfc4648.html"
  - "https://www.rfc-editor.org/rfc/rfc6234.html"
  - "https://www.rfc-editor.org/rfc/rfc8259.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://www.rfc-editor.org/rfc/rfc9421.html"
  - "https://www.rfc-editor.org/rfc/rfc9530.html"
  - "https://docs.python.org/3/library/hmac.html"
  - "https://docs.python.org/3/library/functions.html#int"
  - "https://docs.python.org/3.14/library/stdtypes.html#integer-string-conversion-length-limitation"
  - "https://docs.python.org/3.14/library/time.html#time.time"
  - "https://docs.python.org/3/library/sqlite3.html"
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://raw.githubusercontent.com/python/cpython/v3.14.6/Lib/hmac.py"
  - "https://raw.githubusercontent.com/python/cpython/v3.14.6/Modules/_operator.c"
  - "https://raw.githubusercontent.com/python/cpython/v3.14.6/Modules/_hashopenssl.c"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/serializers/mod.rs"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic/main.py"
  - "https://raw.githubusercontent.com/Kludex/starlette/1.10.0/starlette/requests.py"
  - "https://raw.githubusercontent.com/Kludex/starlette/1.10.0/starlette/datastructures.py"
  - "https://raw.githubusercontent.com/fastapi/fastapi/0.162.0/fastapi/routing.py"
  - "https://raw.githubusercontent.com/fastapi/fastapi/0.162.0/fastapi/exception_handlers.py"
  - "https://raw.githubusercontent.com/encode/httpx/0.28.1/httpx/_transports/asgi.py"
  - "https://raw.githubusercontent.com/python-hyper/h11/v0.16.0/h11/_connection.py"
  - "https://raw.githubusercontent.com/encode/uvicorn/0.54.0/uvicorn/config.py"
  - "https://raw.githubusercontent.com/encode/uvicorn/0.54.0/uvicorn/protocols/http/h11_impl.py"
  - "https://raw.githubusercontent.com/pgjones/hypercorn/0.18.0/src/hypercorn/config.py"
  - "https://raw.githubusercontent.com/pgjones/hypercorn/0.18.0/src/hypercorn/protocol/h11.py"
  - "https://raw.githubusercontent.com/pgjones/hypercorn/0.18.0/src/hypercorn/protocol/h2.py"
  - "https://raw.githubusercontent.com/emmett-framework/granian/v2.8.7/granian/http.py"
  - "https://sqlite.org/lang_upsert.html"
  - "https://www.postgresql.org/docs/19/sql-insert.html"
  - "https://www.postgresql.org/docs/19/transaction-iso.html#XACT-READ-COMMITTED"
  - "https://www.postgresql.org/docs/19/sql-select.html#SQL-FOR-UPDATE-SHARE"
  - "https://www.postgresql.org/docs/19/runtime-config-wal.html#GUC-SYNCHRONOUS-COMMIT"
  - "https://redis.io/docs/latest/commands/set/"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://nvd.nist.gov/vuln/detail/CVE-2024-21491"
  - "https://nvd.nist.gov/vuln/detail/CVE-2026-70658"
  - "https://nvd.nist.gov/vuln/detail/CVE-2026-41351"
  - "https://nvd.nist.gov/vuln/detail/CVE-2026-41395"
  - "https://nvd.nist.gov/vuln/detail/CVE-2026-3109"
  - "https://rustsec.org/advisories/RUSTSEC-2024-0010.html"
  - "https://github.com/pay-rails/pay/security/advisories/GHSA-mjgf-xj26-9qf9"
  - "https://github.com/openclaw/openclaw/security/advisories/GHSA-37v6-fxx8-xjmx"
  - "https://github.com/openclaw/openclaw/security/advisories/GHSA-8689-gm9g-jgr6"
---

# Receiving Webhooks Safely: Raw-Bytes HMAC Verification Before JSON Parsing, 5-Minute Timestamp Replay Windows, and Event-ID Deduplication

> [!summary] Claim
> A webhook receiver checks freshness, authenticates the signed metadata and raw body, and commits the event under a unique key before answering `202`, with dedup retention covering the full freshness window and the sender's retry horizon.

Part of [Resilience Rate Limiting and Idempotency](README.md) in [API Engineering](../README.md).

## TL;DR

- Cap the body, parse `webhook-id`, `webhook-timestamp`, and `webhook-signature`, check freshness and the raw-byte MAC, and commit to a unique inbox key before returning `202`.
- Verify the signed body bytes before JSON parsing or reserialization can change them.
- A 5-minute TTL on `webhook-id` expires within a symmetric 10-minute acceptance span and well before a days-long retry schedule.
- Skip non-ASCII signature tokens before encoding them as `bytes`, because `hmac.compare_digest` raises `TypeError` on non-ASCII `str` arguments.
- Choose asymmetric signatures when the receiver needs verification-only keys, and use a sequenced feed or reconciliation when correctness requires completeness or ordering.

## Mental model

```mermaid
flowchart LR
    S["Sender<br/>(retries, same webhook-id)"] -->|"POST bytes"| C["Capped read<br/>413 over limit"]
    C --> H["Parse 3 headers<br/>400 if malformed"]
    H --> W["Window check<br/>403 stale or future"]
    W --> M["HMAC over raw bytes<br/>403 on mismatch"]
    M --> I[("Inbox<br/>INSERT ON CONFLICT<br/>DO NOTHING")]
    I -->|"new or same body"| A["202 Accepted"]
    I -->|"same ID, changed body"| F["409 Conflict"]
    I -->|"db error"| E["503 + Retry-After"]
    I -.-> Q["Worker<br/>handler must be idempotent"]
```

The receiver caps the bytes it accumulates, then checks header shape and freshness before computing the MAC.
Only an authenticated delivery reaches the inbox, where the event row and its dedup key are committed together before `202`.
A Standard Webhooks retry carries a fresh `webhook-timestamp` and signature with the same `webhook-id`, so the inbox can acknowledge it with `202` while retaining a single row.
The inbox reports an authenticated same-ID body change as `409` and a storage failure as `503`.
The worker processes accepted rows asynchronously, and a handler failure leaves the row pending.

## How it works

### The wire contract (Standard Webhooks v1)

The Standard Webhooks specification (version 1.0.0, "Webhook headers") defines `webhook-id` for the event, `webhook-timestamp` for the delivery attempt in integer Unix seconds, and `webhook-signature` for a space-delimited list of `version,base64` signatures.
This simplified excerpt reproduces the specification's example header list.

```text
webhook-id: msg_2KWPBgLlAfxdpx2AI54pPJ85f4W
webhook-timestamp: 1674087231
webhook-signature: v1,K5oZfzN95Z9UVu1EsfQmfVNQhnkZ2pj9o9NDN/H/pI4= v2a,kG9XaxZjAEpKB8KeQQb5G1Xp73YH5Rf5gxoWe7cg1kYMiyspdtZXe9w+dAwKeOurAwxfqmlOG/QR4m9s37DzAg==
```

The signed content for the symmetric `v1` scheme is the message ID, timestamp, and payload joined with full stops (specification, "Signature scheme").
This simplified excerpt shows the protocol's formula and byte layout.

```text
signature = base64(HMAC-SHA256(key=secret, msg="msg_id.timestamp.payload"))
bytes:  <msg_id> 0x2E <ascii decimal timestamp> 0x2E <body bytes exactly as received>
```

The signing key is the base64-decoded part after the `whsec_` prefix and must be between 24 and 64 bytes (specification, signature table).
The attempt timestamp changes on retry, while the event ID stays stable (specification, "Webhook metadata").
The receiver therefore uses the timestamp for freshness and the ID for deduplication.

HMAC computes `H((K0 XOR opad) || H((K0 XOR ipad) || text))`, with a block-sized normalized key `K0`, `ipad = 0x36` repeated `B` times, and `opad = 0x5C` repeated `B` times (RFC 2104 Section 2).
RFC 2104 Section 3 discourages keys shorter than the hash output, so generate 32 random bytes for SHA-256 while accepting the Standard Webhooks range of 24 to 64 bytes (RFC 6234 Section 6.2).
The 32-byte MAC encodes as 44 base64 characters with one `=` pad, or 64 hexadecimal digits before GitHub's `sha256=` prefix (RFC 4648 Sections 4 and 8).

### Why the bytes, not the JSON

JSON permits multiple byte representations of the same value, including whitespace, escapes, and alternate number spellings (RFC 8259 Sections 2, 6, and 7).
Standard Webhooks and Stripe both specify verification over the original payload (Standard Webhooks, "Signature scheme", and Stripe signature verification documentation, as of 2026-11).
If the sender signs compressed content, a proxy or middleware that decompresses it before verification changes the MAC input (RFC 9110 Section 8.4).
Agree on the signed representation at the ingress boundary and enforce a separate decompressed-size limit if the worker inflates it.
The lab tests whitespace, a `\u00e9` escape, and an exponent-form number `1e2` against a handler that serializes its parsed model with `BaseModel.model_dump_json` (pydantic 2.14.3 `pydantic/main.py`, `BaseModel.model_dump_json`).
That method defaults to compact output and `ensure_ascii=False`, delegating to the JSON serializer (pydantic-core 2.50.4 `src/serializers/mod.rs`, `SchemaSerializer.to_json`, under the Pydantic `v2.14.3` tag).
`stripe-python` decodes byte payloads with `payload.decode("utf-8")` before comparing the MAC (stripe-python 17.1.0 `stripe/_webhook.py`, `WebhookSignature.verify_header`).
The Standard Webhooks Python verifier accepts bytes for MAC verification, and its default `json_parse=True` then calls `json.loads(payload)` (standardwebhooks `3d65b18` `libraries/python/standardwebhooks/webhooks.py`, `_payload_bytes` and `Webhook.verify`).
Use `json_parse=False` when the verification step must accept signed non-JSON bytes without parsing them.

### Where the bytes live in FastAPI and Starlette

`Request.stream` yields nonempty body chunks from `http.request` messages and a final empty chunk at end of stream, or raises `ClientDisconnect` on `http.disconnect` during the read (starlette 1.10.0 `starlette/requests.py`, `Request.stream`).
`Request.body` joins chunks into the unbounded `_body` cache, which stays available after a call to `Request.json` (starlette 1.10.0 `starlette/requests.py`, `Request.body` and `Request.json`).
For a nonempty, non-form body field, FastAPI reads `request.body()` before dependencies and calls `request.json()` for `application/json` or an `application` subtype ending in `+json` (fastapi 0.162.0 `fastapi/routing.py`, `get_request_handler`).
Malformed JSON can produce a `422` before dependencies execute (fastapi 0.162.0 `fastapi/exception_handlers.py`, `request_validation_exception_handler`).
Schema validation also precedes the handler, so a signature check inside `def hook(event: Event)` runs after both parsing and validation.
With `strict_content_type=True`, the default, a nonempty non-form body with no `Content-Type` reaches validation as raw `bytes` (fastapi 0.162.0 `fastapi/routing.py`, `get_request_handler`).
The receiver in this note therefore declares no body parameter, takes `request: Request`, and reads `request.stream()` itself.

### The verification algorithm

1. Refuse a decimal `Content-Length` above the cap before reading and reject a stream as soon as a chunk takes the total over the cap (lab `read_capped_body`).
   Strip leading zeros for the comparison, then compare digit count and equal-width decimal text to avoid converting an unbounded numeral (RFC 9110 Section 8.6 and CPython 3.14 built-in types, "Integer string conversion length limitation").
   `413` is "Content Too Large" (RFC 9110 Section 15.5.14).
2. Read the duplicate-preserving header pairs from `request.headers.items()` and refuse duplicated `webhook-id`, `webhook-timestamp`, or `webhook-signature` with `400` (starlette 1.10.0 `starlette/datastructures.py`, `Headers.items`).
   A proxy that combines repeated field lines can hide their original shape, so enforce the same duplicate policy at ingress (RFC 9110 Sections 5.2 and 5.3).
3. Full-match the ID against `[A-Za-z0-9_:-]{1,255}` and the timestamp against `[1-9][0-9]{0,11}`.
   These are lab policies that exclude dots from IDs and restrict timestamps to positive canonical ASCII decimal seconds with at most 12 digits.
4. Compute `age = now - timestamp` and return `403` if `age > past` or `-age > future`.
5. Compute the expected MAC once per configured key and compare every ASCII `v1,` candidate with `hmac.compare_digest` on `bytes`, without an early exit on a match.
   Skip unimplemented schemes such as `v2a` and skip non-ASCII candidates.
6. On success hand `(source, webhook-id, body)` to the inbox.

Ordinary equality has no content-independent timing guarantee, which is why Standard Webhooks calls for a constant-time comparison ("Verifying signatures").
The Rails `pay` gem before 11.6.2 used Ruby `String#==` for `Paddle-Signature` verification (CVE-2026-70658, NVD publication 2026-09-14).
Python documents `hmac.compare_digest` for two bytes-like operands or two ASCII `str` operands and warns that types and lengths may leak on errors or length mismatches.
CPython 3.14.6 binds `compare_digest` to `_hashopenssl.compare_digest` when `_hashlib` imports, with `_operator._compare_digest` as the fallback (CPython 3.14.6 `Lib/hmac.py`, module-level `compare_digest` binding).
The OpenSSL path uses `CRYPTO_memcmp`, which the Python docs date to 3.10, and the fallback uses `volatile` locals in `_tscmp` and forces inequality for unequal lengths (CPython 3.14.6 `Modules/_hashopenssl.c` and `Modules/_operator.c`, `_tscmp`).

### Signature lists, rotation, and truncation

During an overlap, a Standard Webhooks producer sends signatures under the current and previous key in one header (specification, "Webhook headers").
Stripe generates one signature per active secret and lets the operator delay expiry of the previous secret for up to 7 days (Stripe documentation, as of 2026-11).
A consumer therefore holds a list of keys and accepts if any candidate matches any key.
Rust `svix` before 1.17.0 failed to require equal lengths before comparing signature prefixes (CVE-2024-21491, NVD publication 2024-02-13).
The lab compares the whole canonical base64 value as ASCII bytes and tests that shortened and alternate encodings are refused.
For a 32-byte MAC, the final data symbol has two zero pad bits, and base64url uses a different alphabet at two positions (RFC 4648 Sections 3.5, 4, and 5).
Use the authenticated event ID as the replay key, since signature spellings can vary under rotation or decoding and raw URLs can differ when the verifier normalizes them.
The OpenClaw Telnyx and Plivo advisories document these replay-key mismatches (CVE-2026-41351 and CVE-2026-41395, NVD publications 2026-04-23 and 2026-04-28).

### The dot-boundary splice

The signed string `msg_id.timestamp.payload` can represent distinct field boundaries if `msg_id` can contain the delimiter `.`.
Standard Webhooks calls out control of the ID and timestamp and exclusion of dots as defenses ("Signature scheme").
The lab rejects `.` in `webhook-id` before the MAC check and treats the payload as arbitrary bytes.
JSON permits top-level scalars and leading whitespace, so a parser assumption about the first byte cannot enforce the signed metadata grammar (RFC 8259 Sections 2 and 3).

### The replay window and what it actually bounds

The timestamp window limits when a signed delivery is acceptable, and the inbox suppresses repeated use within that interval.
Stripe Python's `Webhook.construct_event` defaults to `Webhook.DEFAULT_TOLERANCE = 300`, whereas `WebhookSignature.verify_header` defaults to `tolerance=None` (stripe-python 17.1.0 `stripe/_webhook.py`, `Webhook.construct_event` and `WebhookSignature.verify_header`).
The helper checks `if tolerance and timestamp < time.time() - tolerance` after checking the MAC, so a positive tolerance rejects old timestamps only and `0` or `None` disables that check.
Stripe uses `t=` and `v1=` entries in `Stripe-Signature` and signs the timestamp and payload rather than a separate event ID header (Stripe manual verification documentation, as of 2026-11).
Read Stripe's deduplication ID from the verified event payload.
Stripe also documents distinct event objects representing a duplicate, for which it recommends checking the object ID in `data.object` and the `event.type` (as of 2026-11).
Apply that second check where the operation's semantics permit it, because collapsing all events of the same type for one object can discard legitimate repeated transitions.
The Standard Webhooks Python library uses `timedelta(minutes=5)` in both directions (standardwebhooks `3d65b18` `libraries/python/standardwebhooks/webhooks.py`, `_verify_timestamp`, commit 2026-11-18).
Its timestamp parser goes through `float` and reserializes the result as floored integer seconds for the MAC, while the lab requires canonical integer text at ingress (same source, `_verify_timestamp` and `_timestamp_str`).
GitHub's `X-Hub-Signature-256` covers only the body, using `sha256=` followed by a hex HMAC, and provides no signed freshness or delivery identifier (GitHub validating-deliveries documentation, as of 2026-11).
Use `X-GitHub-Delivery` to correlate redeliveries, which reuse the same GUID, and use a stable authenticated business key or idempotent operation when captured requests are in scope (GitHub webhook events and best practices, as of 2026-11).

### Deduplication: retention is derived, not remembered

Standard Webhooks recommends using `webhook-id` for idempotency and gives a five-minute Redis example ("Verifying signatures").
A message with timestamp `T` is acceptable at any receiver time in `[T - future, T + past]`.
If first accepted at `T - future`, the record must still exist at `T + past`, a span of `past + future` or 600 s with 300 s in each direction.
With inclusive freshness and an integer clock, expiry at equality opens the last accepted second, so the lab prunes only when `expires_at < now`.
The lab shows a 300 s record missing a replay at `T + 100` and a 600 s record suppressing a replay at `T + 300`.
`ConsumerConfig` rejects retention shorter than the span, and the app assembly must pass that retention to its `Inbox`.
Freshly signed retries extend the dedup horizon to 3 days in Stripe live mode or 75:35:05 in the Standard Webhooks example (Stripe event delivery documentation, as of 2026-11, and Standard Webhooks, "Deliverability and reliability").
The lab keeps completed rows for 7 days by default, which covers those examples but falls short of Stripe's manual resend periods of 15 days in the Dashboard and 30 days in the CLI, measured from event creation (as of 2026-11).
The 600 s calculation assumes a common, advancing wall clock.
If replicas disagree about time, budget for the difference between the fastest verifier's earliest acceptance and the slowest verifier's last acceptance, plus any skew in the clock used to expire rows.
A wall clock that steps backward after cleanup can reopen a freshness window, so monitor clock corrections and keep dedup records across the skew you allow (Python 3.14 `time.time` documentation).

### The inbox: dedup and enqueue in one statement

A Redis `SET key value NX EX seconds` guard sets the key only if absent and attaches a TTL (Redis `SET` documentation, as of 2026-11).
Writing the guard first can suppress retries before the event is queued, and publishing first can enqueue the same event twice after a crash.
The inbox instead writes the body and `PRIMARY KEY (source, event_id)` in one `INSERT ... ON CONFLICT (source, event_id) DO NOTHING` (SQLite UPSERT documentation).
Python's `Cursor.rowcount` reports the modified rows for this `INSERT`, so `rowcount == 1` identifies a new inbox row (Python `sqlite3` documentation).
On conflict, a matching stored body digest yields `DUPLICATE`, and a different digest yields `CONFLICT`.
Scope `source` to the configured sender or endpoint and agree with the sender on whether retries preserve body bytes, because a formatting change also changes the body digest.
Rows progress from `pending` to `done`, and only completed rows past retention are pruned.
A failed handler increments `attempts` and leaves the row pending for a subsequent worker pass.
PostgreSQL 19 supports the same conflict target and `DO NOTHING` syntax (PostgreSQL `INSERT` reference).
Under PostgreSQL `READ COMMITTED`, `ON CONFLICT DO NOTHING` can skip an insert even when the competing row is invisible to the statement's snapshot.
If the receiver needs the existing digest, read it in a subsequent statement with a fresh snapshot and account for any concurrent expiry before classifying the delivery (PostgreSQL 19 Section 13.2.1).
The lab uses a single SQLite connection and an in-memory database, so it demonstrates transaction ordering and duplicate handling.
For crash recovery, use persistent storage with a commit durability guarantee, claim work atomically when there are multiple workers, and make downstream side effects idempotent across a crash between the effect and `mark done`.
For example, a PostgreSQL worker can select pending rows with `FOR UPDATE SKIP LOCKED` and record the claim in the same transaction, then reclaim expired claims if a worker dies (PostgreSQL 19 `SELECT`, "The Locking Clause").
For an external side effect, pass a stable operation key to the downstream system and verify its dedup horizon covers the worker's retries and any operator replay.

### Status codes: what the sender will do with them

Standard Webhooks treats `2xx` as success and other responses as failures, suggests disabling the endpoint on `410 Gone`, recommends throttling on `429`, `502`, or `504`, and asks senders to consider `Retry-After` ("Delivery success and failure").
Each sender has its own retry policy, and GitHub leaves failed-delivery retries to the operator or automation (GitHub failed-delivery documentation, as of 2026-11).
The lab answers `202 Accepted` for both a new row and a duplicate, meaning the event was accepted for processing (RFC 9110 Section 15.3.3).
The production contract adds the guarantee that the row has committed to durable storage before acknowledgment.
In PostgreSQL, `synchronous_commit=off` can acknowledge a database commit before its write-ahead log reaches durable storage, so check the durability settings against the crash and failover guarantees the webhook contract promises (PostgreSQL 19 Section 19.5.1).
The lab returns `400` for missing or malformed required metadata and `403` for failed verification (RFC 9110 Sections 15.5.1 and 15.5.4).
A `401` requires a `WWW-Authenticate` challenge, which this receiver does not define (RFC 9110 Section 15.5.2).
Stripe's examples return `400` for failed verification, and GitHub's Python example returns `403` for signature failure (as of 2026-11).
The lab returns `503` with `Retry-After: 30` on SQLite errors, suggesting a wait of 30 seconds (RFC 9110 Sections 15.6.4 and 10.2.3).
It returns `409` for a reused ID with a different body, surfacing the conflict at the cost of additional attempts from senders that retry it (RFC 9110 Section 15.5.10).

### Endpoint verification (the challenge)

The Standard Webhooks extension checks endpoint consent and key configuration using a dedicated `POST` with `webhook-challenge`, recommending the base64 encoding of 32 fresh random bytes ("The challenge").
For `v1`, derive `verification_key = HMAC-SHA256(endpoint_key, "wev-v1")` from the raw signing key and compute `base64(HMAC-SHA256(verification_key, challenge))` over the encoded header value as received ("Calculating the response").
Use the newest configured key and return the single `webhook-challenge-response: v1,<base64>` value with a `2xx`, such as `204 No Content` (RFC 9110 Section 15.3.5).
Answer even if delivery verification would fail, and leave the challenge request out of the inbox.
For `v2a`, the same response calculation derives its key from the raw public key followed by `.` and the provisioned endpoint ID, and labels the response `v2a` (extension, "Calculating the response").
The lab verifies its response against the extension's published `v1` test vector ("Examples").

### HTTP version notes

Field names are case-insensitive in HTTP semantics, and HTTP/2 and HTTP/3 require lowercase field names on the wire (RFC 9110 Section 5.1, RFC 9113 Section 8.2.1, and RFC 9114 Section 4.2).
The parser lowercases application-visible pairs, which the mixed-case test feeds directly because HTTPX already lowercases names before ASGI dispatch.
Sign the message content after removal of transfer framing, such as HTTP/1.1 chunk boundaries, and preserve the sender's signed bytes when proxies apply content encoding (RFC 9110 Sections 6.4 and 8.4 and RFC 9112 Section 7.1).
The ASGI server removes HTTP/1.1 chunk framing before it constructs `http.request` body fields, so the MAC input is independent of where server or proxy boundaries fall (ASGI HTTP and WebSocket Message Format, "Request - receive event").
`h11.Connection.next_event` raises `RemoteProtocolError` with a `431` hint if it still needs data and the incomplete-event buffer exceeds the default of `16 * 1024` bytes (h11 0.16.0 `h11/_connection.py`, `DEFAULT_MAX_INCOMPLETE_EVENT_SIZE` and `Connection.next_event`).
Uvicorn exposes `h11_max_incomplete_event_size` for the `h11` backend, and that backend maps the protocol error to `400` (uvicorn 0.54.0 `uvicorn/config.py`, `Config.__init__`, and `uvicorn/protocols/http/h11_impl.py`, `H11Protocol.__init__` and `H11Protocol.handle_events`).
Apply the receiver cap to accumulated body bytes and set independent header, timeout, and connection limits at ingress.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Stripe Python construction tolerance | 300 s by default | `Webhook.construct_event` in 17.1.0 (as of 2026-11) |
| Standard Webhooks library tolerance | 5 min in each direction | standardwebhooks `3d65b18` (2026-11-18), `_verify_timestamp` |
| Stripe Python helper tolerance | past only when positive, disabled by `0` or `None` | `WebhookSignature.verify_header` in 17.1.0 |
| Symmetric key size | 24 to 64 bytes | Standard Webhooks specification, signature table |
| Recommended minimum HMAC key length | `L` bytes (32 for SHA-256) | RFC 2104 Sections 2 and 3, RFC 6234 Section 6.2 |
| `HMAC-SHA256` output | 32 bytes, 44 base64 characters, 64 hex digits | RFC 2104 Section 2, RFC 6234 Section 6.2, RFC 4648 Sections 4 and 8 |
| Minimum replay dedup retention | `past + future` = 600 s for 300/300, through the last accepted second | Window derivation and `test_retention_equal_to_the_window_span_covers_the_last_accepted_second` |
| Automatic retry horizon | Up to 3 days (Stripe live), 75:35:05 (Standard Webhooks example) | Stripe documentation (as of 2026-11) and Standard Webhooks "Deliverability and reliability" |
| Stripe manual resend horizon | 15 days (Dashboard), 30 days (CLI) from event creation | Stripe event delivery documentation (as of 2026-11) |
| Stripe secret rotation overlap | up to 7 days | Stripe documentation (as of 2026-11) |
| Response timing | GitHub deadline 10 s, Standard Webhooks suggested sender timeout 15 to 30 s | GitHub best practices (as of 2026-11) and Standard Webhooks "Request timeouts" |
| Payload size | Typically below `20kb` in Standard Webhooks wording, GitHub cap 25 MB | Standard Webhooks "Payload size" and GitHub webhook-events-and-payloads (as of 2026-11) |
| `h11` incomplete-event buffer | 16 KiB default | h11 0.16.0 `DEFAULT_MAX_INCOMPLETE_EVENT_SIZE` |
| Lab body cap and retention | 1 MiB and 7 days | `ConsumerConfig` policy defaults |
| CPython decimal conversion limit | 4300 digits by default | Python 3.14 built-in types, "Integer string conversion length limitation" |
| Lab suite | 60 passed in 0.31 s | Command below, CPython 3.14.6 on an Apple M3 Pro with macOS 27.3 arm64 (Darwin 27.3.0) |

For a fixed algorithm, MAC work scales with body length times the number of keys, plus one digest comparison for each eligible key-candidate pair.

## Portability

| Axis | Result | Evidence |
|---|---|---|
| CPython 3.14.6 (workspace) | 60 passed | Single run captured below |
| CPython 3.12.16, 3.13.18, 3.14.10, 3.15.2, and 3.15.2t | Matrix paused | Lab brief dated 2026-11-11 |
| Debian Trixie and Alpine musl | Container checks paused | Lab brief dated 2026-11-11 |
| `hmac.compare_digest` | Non-ASCII `str` raises `TypeError` | Python `hmac` docs and lab on 3.14.6 |
| `int()` | Accepts decimal Unicode digits and grouping underscores | Python `int` docs and lab on 3.14.6 |
| ASGI HTTP request body | Server removes HTTP/1.1 chunk framing | ASGI HTTP and WebSocket Message Format, "Request - receive event" |
| Starlette request and header handling | Unbounded `_body` cache, duplicate-preserving `Headers.items()` | starlette 1.10.0 source cited above |
| FastAPI body handling | Parses JSON before dependencies when applicable, defaults `strict_content_type` to `True` | fastapi 0.162.0 source cited above |
| `httpx.ASGITransport` | Declares an ASGI HTTP `1.1` scope and feeds one `http.request` per chunk plus an empty terminator | httpx 0.28.1 `httpx/_transports/asgi.py`, `ASGITransport.handle_async_request` |
| Uvicorn 0.54.0 | `h11_max_incomplete_event_size` applies to its `h11` backend | uvicorn 0.54.0 source cited above |
| Hypercorn 0.18.0 | Separate HTTP/1.1 incomplete-event and HTTP/2 field-list settings | hypercorn 0.18.0 `hypercorn/config.py`, `Config.h11_max_incomplete_size` and `Config.h2_max_header_list_size` |
| Granian 2.8.7 | Separate HTTP/1 buffer and HTTP/2 header settings | granian 2.8.7 `granian/http.py`, `HTTP1Settings.max_buffer_size` and `HTTP2Settings.max_headers_size` |
| HTTP/1.1 | Case-insensitive names and chunked transfer coding | RFC 9110 Section 5.1 and RFC 9112 Section 7.1 |
| HTTP/2 | Lowercase names, message content carried in `DATA` frames | RFC 9113 Sections 6.1 and 8.2.1 |
| HTTP/3 over QUIC | Lowercase names, message content carried in `DATA` frames | RFC 9114 Sections 2, 4.1, and 4.2 |
| SQLite 3.53.1 | `ON CONFLICT DO NOTHING` supported | Local `sqlite3.sqlite_version`, SQLite UPSERT docs, and lab run |

The server and protocol rows describe source and wire contracts, and the local suite exercises the app through ASGI without opening sockets.

## Worked example

The module takes an injected clock and uses in-memory `sqlite3` in the test suite, which runs without sockets. [Implementation](../labs/src/api_labs/f16_resilience_rate_limiting_and_idempotency/webhook_consumer.py) and [tests](../labs/tests/f16_resilience_rate_limiting_and_idempotency/test_webhook_consumer_engineering_signature_verification_replay_windows_and_idempotency.py).

The simplified excerpt omits validation and type annotations from the verification path.

```python
@dataclass(frozen=True, slots=True)
class ReplayWindow:
    past_seconds: int = 300
    future_seconds: int = 300

    @property
    def span_seconds(self) -> int:
        return self.past_seconds + self.future_seconds

    def check(self, timestamp: int, now: int) -> None:
        age = now - timestamp
        if age > self.past_seconds:
            raise Rejection(403, Reason.STALE_TIMESTAMP)
        if -age > self.future_seconds:
            raise Rejection(403, Reason.FUTURE_TIMESTAMP)


def signature_matches(keys: Sequence[bytes], delivery: Delivery, body: bytes) -> bool:
    matched = False
    for key in keys:
        expected = compute_signature(key, delivery.msg_id, delivery.timestamp, body).encode("ascii")
        for candidate in delivery.signatures:
            if candidate.isascii():
                matched |= hmac.compare_digest(expected, candidate.encode("ascii"))
    return matched


def verify(pairs, body, keys, window, now) -> Delivery:
    delivery = parse_headers(pairs)
    window.check(delivery.timestamp, now)
    if not signature_matches(keys, delivery, body):
        raise Rejection(403, Reason.BAD_SIGNATURE)
    return delivery
```

The simplified excerpt shows the inbox write and its transaction boundary.

```python
def accept(self, source: str, event_id: str, body: bytes, now: int) -> Outcome:
    digest = hashlib.sha256(body).digest()
    with self._db:
        self._db.execute("DELETE FROM inbox WHERE state = 'done' AND expires_at < ?", (now,))
        cursor = self._db.execute(
            "INSERT INTO inbox (source, event_id, body_sha256, body, received_at)"
            " VALUES (?, ?, ?, ?, ?) ON CONFLICT (source, event_id) DO NOTHING",
            (source, event_id, digest, body, now),
        )
        if cursor.rowcount == 1:
            return Outcome.ACCEPTED
        row = self._db.execute(
            "SELECT body_sha256 FROM inbox WHERE source = ? AND event_id = ?", (source, event_id)
        ).fetchone()
    return Outcome.DUPLICATE if hmac.compare_digest(row[0], digest) else Outcome.CONFLICT
```

The simplified excerpt shows the route, which declares only the `Request` parameter.

```python
@app.post("/webhook")
async def receive(request: Request) -> Response:
    # (the webhook-challenge branch answers endpoint verification and returns 204)
    try:
        body = await read_capped_body(request, config.max_body_bytes)
        now = int(clock())
        delivery = verify(request.headers.items(), body, config.keys, config.window, now)
    except Rejection as rejection:
        return JSONResponse({"error": rejection.reason.value}, status_code=rejection.status)
    try:
        outcome = inbox.accept(config.source, delivery.msg_id, body, now)
    except sqlite3.Error:
        return JSONResponse({"error": "inbox_unavailable"}, status_code=503,
                            headers={"Retry-After": "30"})
    if outcome is Outcome.CONFLICT:
        return JSONResponse({"error": "event_id_reused"}, status_code=409)
    return JSONResponse({"status": outcome.value}, status_code=202)
```

The 60 test cases include these checks.

- The primitives match the published GitHub `Hello, World!` and Standard Webhooks endpoint-verification vectors.
- The raw-byte verifier accepts signed non-UTF-8 bytes and rejects a body with an added byte.
- All three JSON fixtures pass the raw handler and fail the reserializing handler with `403`, while unsigned malformed JSON produces `422` in the naive handler and `400` with `missing_header` in the raw handler.
- The signature cases cover rotation, ignored schemes, truncated signatures, non-ASCII suffixes, alternate base64 forms, and delimiter validation.
- The comparison spy observes 6 `compare_digest` calls for 2 keys and 3 candidates.
- The parser rejects each missing header, duplicate `webhook-id`, and malformed timestamps.
- The symmetric window accepts offsets of 300 s and rejects 301 s, and a completed row retained for 600 s still covers the last accepted second.
- The inbox checks cover duplicate `202`, same-ID retries with a fresh signature, changed-body `409`, source scoping, handler failure, and storage-error `503` with `Retry-After`.
- The HTTP checks cover `413` before the app reads an oversized declared body, including a decimal value beyond CPython's conversion limit.
- The checks also cover a zero-padded length exactly at the body cap, early cutoff for an oversized stream, and an unsigned challenge response.

The captured run used CPython 3.14.6 and SQLite 3.53.1 on an Apple M3 Pro with macOS 27.3 arm64 (Darwin 27.3.0).
The command ran from `labs/` with `TMPDIR` pointed at the verification scratch directory.

```text
$ .venv/bin/python -B -X int_max_str_digits=4300 -m pytest -p no:cacheprovider tests/f16_resilience_rate_limiting_and_idempotency/test_webhook_consumer_engineering_signature_verification_replay_windows_and_idempotency.py -q
............................................................             [100%]
60 passed in 0.31s
```

## Pitfalls

> [!warning] Parsing then re-serializing before verifying
> Parsing a Pydantic body parameter or calling `request.json()` and then serializing for the MAC can change whitespace, escapes, or number spellings.
> The result is a mismatch for a valid delivery, and unsigned malformed JSON can reach FastAPI's `422` path before the handler.
> Declare no body parameter, verify the bytes from `request.stream()`, and parse after verification.
> See the Standard Webhooks signature scheme, Stripe signature troubleshooting, and `test_reserialising_parsed_json_breaks_a_valid_signature`.

> [!warning] Variable-time and prefix comparisons
> A variable-time comparison may disclose information about a MAC, as documented for the Rails `pay` verifier before 11.6.2 (CVE-2026-70658).
> A partial comparison may accept a truncated signature, as documented for Rust `svix` before 1.17.0 (CVE-2024-21491).
> Compare the full encoded value using `hmac.compare_digest` on `bytes` and test that truncated input fails.

> [!warning] Replay cache keyed on something the attacker can respell
> If a verifier accepts equivalent representations of a request, using the raw signature or URL as the dedup key can admit duplicate processing (OpenClaw CVE-2026-41351 and CVE-2026-41395).
> Use a trusted `source` from configuration and the MAC-protected `webhook-id` as the pair, and validate metadata encodings before verification.

> [!warning] No freshness check at all
> Ignoring timestamp validation lets captured requests stay eligible while the key remains trusted.
> CVE-2026-3109 records that missing webhook timestamp validation could allow replay to corrupt Mattermost's Zoom meeting state (NVD publication 2026-03-26).
> Enforce a signed freshness window where available, and for body-only MACs use idempotent processing based on authenticated payload data where possible.

> [!warning] A 5-minute dedup TTL
> Five minutes may expire while a signed delivery is still fresh or before a freshly signed retry arrives.
> For completion-based retention with inclusive expiry, use the larger of the full freshness span and the sender's retry horizon plus margin, including any manual redelivery policy.
> `ConsumerConfig` validates the freshness bound, and the operator supplies the retry bound and configures the inbox to match.

> [!warning] Acknowledging before the event is durable
> Setting a Redis `NX` key and returning `200` before a separate queue publish can lose the event on a crash while the key still suppresses retries.
> Commit deduplication and enqueue together before returning `202`, and report an unavailable inbox with `503`.
> Make the handler idempotent so it can retry safely after a crash between a side effect and `mark done`.

> [!warning] Conflating transport deduplication with an idempotent handler
> A retry after a worker crash can resume a side effect whose first execution completed, and a producer can describe the same effect with distinct event IDs.
> The result can be duplicate fulfillment even when every inbox key appears only once.
> Record a stable business operation key with the effect in the same transaction where possible, or use the downstream system's idempotency contract.
> Stripe documents distinct event objects for some duplicates (as of 2026-11).

> [!warning] Hostile header bytes become a `500`
> Starlette decodes headers as `latin-1`, allowing a non-ASCII `str` to reach `hmac.compare_digest` and raise `TypeError`.
> Skip non-ASCII tokens and compare ASCII tokens as `bytes`, preserving the requirement that the entire token match.
> The lab verifies that a non-ASCII suffix is refused, because lossy decoding could silently erase it.

> [!warning] Slow work inside the request
> Running business logic before replying can miss the sender deadline, such as GitHub's 10 seconds (as of 2026-11).
> The sender records a failure and may retry, so a completed side effect can run again.
> Verify, store, and acknowledge within the deadline, then process from the inbox.
> Sender-side queueing can delay a delivery before the receiver sees it, as in GitHub's August 15, 2023 incident, when a sustained volume spike delayed webhooks by up to 4.5 hours.
> Track queue age separately from request latency, and use the signed attempt timestamp for freshness rather than an event creation timestamp.

## Security and robustness

- The threat model covers forgery, tampering, replay, resource exhaustion, timing leakage, key compromise, and event-ID reuse.
  The MAC authenticates ID, timestamp, and body, the window and inbox bound replay, and full-value comparison reduces content-dependent timing leakage.
  The body digest detects authenticated ID reuse with changed bytes, while removal of a compromised key ends trust in signatures under it.
- Use TLS for confidentiality and transport integrity (Standard Webhooks, "Enforcing HTTPS").
  Source IP allow-lists can supplement signature verification when the sender publishes its ranges, as GitHub does (as of 2026-11).
- A symmetric verifier holds signing capability, so Standard Webhooks recommends asymmetric `v2a` when producer and consumer have separate trust boundaries.
  Under `v2a`, include the provisioned endpoint ID in the signed content to bind delivery to its destination, and load that ID and trusted public keys from configuration.
- OWASP API Security Top 10 2023 maps weak verification to API2 Broken Authentication, unbounded reads and candidate counts to API4 Unrestricted Resource Consumption, accidental verification disablement to API8 Security Misconfiguration, and blindly trusting a verified payload to API10 Unsafe Consumption of APIs.
  The sender-side SSRF risk (API7) from subscriber-controlled callback URLs is covered in [[Webhook-Sender-Architecture-Standard-Webhooks-Signatures-and-Fan-Out]].
- Reject duplicates, dotted IDs, and malformed timestamps, and skip non-ASCII tokens and signatures for unsupported schemes.
  Return `403` when no supported signature matches, and bound candidate counts and active keys to cap work beyond the raw body size.
  Bound header size and read time at ingress, and keep `Content-Length` and transfer-framing validation at the HTTP server (RFC 9110 Section 8.6 and RFC 9112 Section 6.3).
- Generate 32 random bytes per endpoint (RFC 2104 Section 3) and keep them in a secret manager (see [[Structured-Log-Redaction-and-Preventing-PII-and-Token-Leaks]]).
  Coordinate planned overlap with rollout and in-flight delivery validity, and revoke a compromised key promptly.
- Log a rejection reason and use verified, approved identifiers for correlation, keeping raw bodies and signatures out of operational logs.
  Monitor freshness failures separately from invalid MACs to help diagnose clock drift and key rollout errors.
- Parse and validate signed event bodies in the worker, with bounded attempts and a dead-letter policy for persistent failures.
- Synchronize the receiver clock with NTP, as Stripe advises (as of 2026-11), and inject the clock in tests.

## The principal's view

Decide whether this integration consumes every transition or uses webhooks as notifications about current state.
Stripe warns that events can arrive out of order and advises using event IDs for duplicate detection, while finite retries leave a possibility of missed deliveries (as of 2026-11).
Fetching current state on a thin notification reduces dependence on arrival order at the cost of API traffic, and periodic reconciliation or a cursor-based feed recovers objects whose notifications never arrive.
A shared receiver can own verification, freshness, the size cap, and the inbox while product teams own idempotent handlers and provider-specific event semantics.
Set retention and key custody centrally, and define escalation and recovery for a persistent `403` or a sender-side suspension.
Use a sequenced feed when every transition matters, or HTTP Message Signatures when the contract needs to authenticate selected HTTP components alongside a covered content digest (RFC 9421 Sections 2 and 4, RFC 9530 Section 6.3, and [[HTTP-Message-Signatures-RFC-9421-and-Content-Digests-RFC-9530]]).
A managed queue can replace the inbox if its atomic acceptance and dedup horizon meet the sender contract.
Acknowledging after commit adds storage latency and availability to the HTTP path, and a temporary storage failure becomes `503` so a sender with retries has another chance to deliver.

## Interview questions

> [!question] L5: Why must the HMAC be computed over the raw request body, and where in FastAPI do you get it?
>
> > [!success]- Answer
> > The sender signed specific bytes, and a JSON round trip can change whitespace, escapes, number spellings, or key order and break the MAC.
> > Declare only `request: Request` and stream the signed bytes under a cap with `request.stream()`.
> > Verify first, parse afterward.
> >
> > Follow-up: What do you lose by using `await request.body()` instead of `stream()` when a client sends a 2 GB body?

> [!question] L5: Which comparison do you use for the signature and why does a plain `==` matter?
>
> > [!success]- Answer
> > Use `hmac.compare_digest` on `bytes`, because ordinary equality may take different amounts of time depending on the data.
> > CVE-2026-70658 documents a Rails receiver affected by this comparison choice.
> > Compare the full encoded value so a shorter or longer candidate is simply unequal (CVE-2024-21491 accepted a truncated signature).
> >
> > Follow-up: `compare_digest` also leaks something about lengths; why is that acceptable here?

> [!question] L5: What do you return for a duplicate event, and why?
>
> > [!success]- Answer
> > Return `202`, the same acknowledgment as for a new event, when the authenticated key and body digest match an existing row.
> > Standard Webhooks classifies `2xx` as a successful delivery, so the acknowledgment ends retries for that delivery.
> > The first copy already committed, and the conflict-handling insert leaves it available for the worker.
> >
> > Follow-up: When is a non-`2xx` for a duplicate the right answer?

> [!question] L6: Predict the output.
>
> The simplified excerpt exercises the comparison behavior covered by the lab.
>
> ```python
> import hmac
> print(hmac.compare_digest(b"abc", b"abcd"))
> try:
>     hmac.compare_digest("caf\u00e9", "caf\u00e9")
> except TypeError as exc:
>     print(type(exc).__name__)
> ```
>
> > [!success]- Answer
> > Different lengths yield `False` on the first line, and the second comparison raises `TypeError` because `str` operands must be ASCII.
> > A webhook handler can encounter non-ASCII strings when its framework decodes header bytes as `latin-1`.
> >
> > Follow-up: What exactly would `value.encode("ascii", errors="ignore")` do to a signature header with a trailing non-ASCII character?

> [!question] L6: A teammate sets the dedup TTL on `webhook-id` to 5 minutes, citing the Standard Webhooks specification; what do you say?
>
> > [!success]- Answer
> > The specification's five-minute example can cover a 300 s past-only window if the record survives the last accepted second.
> > With 300 s on both sides, keep the record through `past + future` = 600 s after the earliest acceptance.
> > Freshly signed retries require a longer horizon, such as Stripe's 3-day live retry schedule, plus margin and any manual resend period you intend to suppress.
> >
> > Follow-up: Which record is safe to expire, a pending one or a done one?

> [!question] L6: Debug this API and rank the problems by severity.
>
> The simplified excerpt shows a flawed webhook handler for review.
>
> ```python
> @app.post("/webhook")
> async def hook(event: Event, x_signature: str = Header()):
>     expected = hmac.new(KEY, json.dumps(event.model_dump()).encode(), "sha256").hexdigest()
>     if expected != x_signature:
>         raise HTTPException(status_code=401)
>     await fulfil_order(event)
>     return {"ok": True}
> ```
>
> > [!success]- Answer
> > Verification runs over reserialized JSON, so valid deliveries can fail, and FastAPI can return an unauthenticated parse or schema error before the handler runs.
> > Ordinary `!=` has no content-independent timing guarantee.
> > A captured valid request has no signed freshness limit, and the handler lacks event-ID deduplication before fulfillment.
> > Work before the `200` risks a sender timeout and a repeat side effect.
> > The `401` requires `WWW-Authenticate` (RFC 9110 Section 15.5.2).
> >
> > Follow-up: Write the minimal fix and say which of the problems it leaves open.

> [!question] L6: Why is the inbox write one statement instead of "check a cache, then enqueue"?
>
> > [!success]- Answer
> > Two concurrent deliveries of one event both pass a check-then-act, and a crash between "mark seen" and "enqueue" loses the event while the mark makes every retry a no-op.
> > `INSERT ... ON CONFLICT DO NOTHING` on `(source, event_id)` couples deduplication and enqueue, with `rowcount` identifying the new row in this SQLite example.
> >
> > Follow-up: How does that change if the store is Redis and the queue is Kafka?

> [!question] L7+: Design the retention and rotation policy for a receiver of a sender with a 3-day retry schedule and 7-day key-overlap rotation.
>
> > [!success]- Answer
> > Keep `done` rows through the 600 s freshness span and for at least 3 days plus margin to cover automatic retries, with `pending` rows exempt from expiry.
> > During planned rotation, install the new key before switching and keep accepting the prior key while old-key deliveries can still be valid under the sender's policy.
> > A sender that signs each retry with its current active keys needs overlap for deployment and in-flight requests, which is independent of the age of the retried event.
> > Monitor matches by configured key where observable, and aggregate signature and freshness failures by endpoint.
> >
> > Follow-up: What breaks if the sender rotates keys but your receiver only knows the new one?

> [!question] L7+: When would you refuse symmetric HMAC webhooks for an integration?
>
> > [!success]- Answer
> > Choose an asymmetric scheme when the consumer must hold verification capability only, because possession of a shared secret also grants signing capability.
> > `v2a` uses pure Ed25519 over the 32-byte SHA-256 digest of `endpoint_id.msg_id.timestamp.payload`, with the endpoint ID provisioned by the producer.
> > The receiver needs a vetted crypto library and a trusted public-key distribution process, which the specification leaves out of scope.
> >
> > Follow-up: Why does `v2a` include the endpoint id in the signed content?

> [!question] L7+: Your receiver returns `403` for every delivery after a deploy; what happens at the sender, and how do you limit the damage?
>
> > [!success]- Answer
> > Standard Webhooks classifies `403` as failure and recommends notifying the owner and eventually disabling a persistently failing endpoint.
> > Alert on the endpoint's signature failure rate, restore a trusted key that the sender is actively using, and request redelivery where the sender supports it.
> > Limit range redelivery to the dedup horizon or rely on durable downstream idempotency for older events.
> > Reserve `410 Gone` for intentional decommissioning.
> >
> > Follow-up: Which status code would you return for "key not configured yet" during onboarding, and what does endpoint verification add?

## Related

Prerequisites: [[Webhook-Sender-Architecture-Standard-Webhooks-Signatures-and-Fan-Out]]

Next: [[L4-vs-L7-Load-Balancing-for-HTTP-1-1-HTTP-2-and-gRPC]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]], [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]], [[Atomic-Idempotency-Phases-and-Failure-Recovery-Across-Network-Drops]], [[Retries-Exponential-Backoff-Full-vs-Decorrelated-Jitter-and-Stamina]], [[Starlette-Request-Internals-Stream-Consumption-and-Body-Caching]], [[Unrestricted-Resource-Consumption-API4-2023-Payload-Depth-and-Limit-Guards]], [[OWASP-API-Security-Top-10-2023-Complete-Threat-Model]], [[HTTP-Message-Signatures-RFC-9421-and-Content-Digests-RFC-9530]], [[API-Key-Engineering-Prefixed-Entropy-Hashed-Storage-and-Zero-Downtime-Rotation]], [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]]

- Lab: `labs/tests/f16_resilience_rate_limiting_and_idempotency/test_webhook_consumer_engineering_signature_verification_replay_windows_and_idempotency.py`

## Further reading

- The signature and delivery contract covers metadata, rotation, and retry handling. [Standard Webhooks 1.0.0](https://github.com/standard-webhooks/standard-webhooks/blob/3d65b1824b6697f05a5a4584e7062bd23512fc8e/spec/standard-webhooks.md)
- The extension defines the challenge calculation and supplies test vectors. [Endpoint verification](https://github.com/standard-webhooks/standard-webhooks/blob/3d65b1824b6697f05a5a4584e7062bd23512fc8e/spec/extensions/endpoint-verification.md)
- Stripe documents raw-body verification, retries, tolerance, and secret rolling. [Receiving Stripe events](https://docs.stripe.com/webhooks)
- GitHub publishes a test vector for the `sha256=` format. [Validating webhook deliveries](https://docs.github.com/en/webhooks/using-webhooks/validating-webhook-deliveries)
- GitHub documents the response deadline, delivery IDs, and failed-delivery behavior. [GitHub best practices](https://docs.github.com/en/webhooks/using-webhooks/best-practices-for-using-webhooks), [Handling failed deliveries](https://docs.github.com/en/webhooks/using-webhooks/handling-failed-webhook-deliveries)
- GitHub describes the sender-side backlog and delivery delays in its August 2023 incident review. [GitHub Availability Report](https://github.blog/news-insights/company-news/github-availability-report-august-2023/)
- Sections 2 and 3 define HMAC and key-length guidance. [RFC 2104](https://www.rfc-editor.org/rfc/rfc2104.html)
- Sections 3.3 and 3.5 cover non-alphabet characters and canonical encoding. [RFC 4648](https://www.rfc-editor.org/rfc/rfc4648.html)
- HTTP semantics define response status codes and `Retry-After`. [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html)
- HTTP/2 and HTTP/3 define lowercase field names on the wire. [RFC 9113 Section 8.2.1](https://www.rfc-editor.org/rfc/rfc9113.html#section-8.2.1), [RFC 9114 Section 4.2](https://www.rfc-editor.org/rfc/rfc9114.html#section-4.2)
- ASGI defines which body bytes the application sees and which framing the server removes. [ASGI HTTP request events](https://asgi.readthedocs.io/en/latest/specs/www.html)
- Python specifies the timing and operand contract. [Python `hmac.compare_digest`](https://docs.python.org/3/library/hmac.html#hmac.compare_digest)
- CPython documents decimal conversion bounds and how the wall clock can step backward. [Integer conversion limit](https://docs.python.org/3.14/library/stdtypes.html#integer-string-conversion-length-limitation), [Wall clock](https://docs.python.org/3.14/library/time.html#time.time)
- These advisories document failures in comparison, replay key selection, and freshness enforcement. [RustSec](https://rustsec.org/advisories/RUSTSEC-2024-0010.html), [Pay](https://github.com/pay-rails/pay/security/advisories/GHSA-mjgf-xj26-9qf9), [OpenClaw Telnyx](https://github.com/openclaw/openclaw/security/advisories/GHSA-37v6-fxx8-xjmx), [OpenClaw Plivo](https://github.com/openclaw/openclaw/security/advisories/GHSA-8689-gm9g-jgr6), [NVD CVE-2026-3109](https://nvd.nist.gov/vuln/detail/CVE-2026-3109)
- SQLite documents the inbox's conflict-handling syntax. [SQLite UPSERT](https://sqlite.org/lang_upsert.html)
- PostgreSQL documents the snapshot behavior of a conflicting insert, row locks for worker claims, and the durability of a commit acknowledgment. [Isolation](https://www.postgresql.org/docs/19/transaction-iso.html#XACT-READ-COMMITTED), [Row locking](https://www.postgresql.org/docs/19/sql-select.html#SQL-FOR-UPDATE-SHARE), [Commit durability](https://www.postgresql.org/docs/19/runtime-config-wal.html#GUC-SYNCHRONOUS-COMMIT)
- OWASP defines the API risk categories used above. [OWASP API Security Top 10 2023](https://owasp.org/API-Security/editions/2023/en/0x11-t10/)
