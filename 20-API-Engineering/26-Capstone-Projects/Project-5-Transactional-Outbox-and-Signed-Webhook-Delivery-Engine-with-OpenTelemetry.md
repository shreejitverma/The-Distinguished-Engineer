---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/standard-webhooks/standard-webhooks/main/spec/standard-webhooks.md"
  - "https://www.rfc-editor.org/rfc/rfc9421.html"
  - "https://www.rfc-editor.org/rfc/rfc9530.html"
  - "https://www.rfc-editor.org/rfc/rfc8032.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://www.w3.org/TR/trace-context/"
  - "https://www.w3.org/TR/trace-context-2/"
  - "https://opentelemetry.io/docs/specs/semconv/messaging/messaging-spans/"
  - "https://www.postgresql.org/docs/current/sql-select.html"
  - "https://www.sqlite.org/lang_returning.html"
  - "https://www.sqlite.org/lang_transaction.html"
  - "https://www.iana.org/assignments/iana-ipv4-special-registry/iana-ipv4-special-registry-1.csv"
  - "https://www.iana.org/assignments/iana-ipv6-special-registry/iana-ipv6-special-registry-1.csv"
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://docs.github.com/en/webhooks/using-webhooks/best-practices-for-using-webhooks"
  - "https://docs.stripe.com/webhooks"
  - "https://cveawg.mitre.org/api/cve/CVE-2024-4032"
  - "https://cveawg.mitre.org/api/cve/CVE-2021-22214"
  - "https://www.iana.org/assignments/ipv4-address-space/ipv4-address-space.csv"
  - "https://www.iana.org/assignments/ipv6-address-space/ipv6-address-space-1.csv"
  - "https://raw.githubusercontent.com/open-telemetry/semantic-conventions/main/docs/messaging/messaging-spans.md"
  - "https://raw.githubusercontent.com/django/asgiref/main/specs/www.rst"
  - "https://www.sqlite.org/releaselog/3_35_0.html"
  - "https://www.rfc-editor.org/rfc/rfc9421.txt"
---

# Project 5: Build a High-Throughput Transactional Outbox and Standard Webhooks / RFC 9421 Delivery Engine with GCRA Rate Limiting, SSRF Guards, and End-to-End W3C OpenTelemetry Tracing

> [!summary] Claim
> A webhook engine is correct when one database transaction both commits the business change and records the intent to notify, a leased and fenced relay turns that intent into at-least-once signed deliveries to a destination it resolved once and pinned, and every attempt carries the same W3C trace as the request that caused it.

Part of [Capstone Projects](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: `place_order` writes the business row and one `outbox` row per endpoint in a single transaction, a relay claims due rows with a lease, resolves DNS once, signs `msg_id.timestamp.payload`, sends, and records the verdict with a fenced `UPDATE`.
- Contract rule: delivery is at-least-once, so `webhook-id` is stable across retries and the receiver deduplicates on it, while `webhook-timestamp` is regenerated per attempt and bounds replay.
- Trap: signing or verifying anything other than the exact wire bytes, validating a hostname and then letting the HTTP client resolve it again, and publishing to the network outside the business transaction all produce failures that pass every happy-path test.
- Portability fact: the lab ran on CPython 3.14.6 only (111 tests, `macOS-27.3-arm64`); the SQLite claim uses `UPDATE ... RETURNING` (SQLite 3.35.0 and later), and PostgreSQL would use `FOR UPDATE SKIP LOCKED`, which this lab does not execute.
- When not to use it: for a handful of trusted internal consumers use a broker with consumer groups, for payloads above tens of kilobytes send a thin event and a link, and for one partner with strict ordering use a queue the partner pulls from.

## Mental model

```mermaid
sequenceDiagram
    participant API as API request<br/>(order.place span)
    participant DB as Database<br/>(orders + outbox)
    participant RELAY as Relay worker<br/>(outbox.process span)
    participant GUARD as GCRA + SSRF guard
    participant EP as Customer endpoint<br/>(webhook.receive span)
    API->>DB: BEGIN, INSERT order, INSERT outbox row<br/>with traceparent, COMMIT
    Note over API,DB: both rows or neither
    RELAY->>DB: claim due rows, set lease
    RELAY->>GUARD: GCRA check, resolve host once, validate every answer
    GUARD-->>RELAY: pinned IP or deny
    RELAY->>EP: POST to pinned IP with webhook-id, webhook-timestamp,<br/>webhook-signature, traceparent
    EP-->>RELAY: 2xx, 410, 429 + Retry-After, or failure
    RELAY->>DB: fenced UPDATE: delivered, retry at T+delay, dead, or disabled
```

The first arrow is the only place the system promises atomicity: the order and its notification intent commit together or roll back together, and the `traceparent` of the request is stored in the same row so the causal link survives the asynchronous gap.
Everything to the right of the database is allowed to crash and repeat, so the relay leases rows, finishes them with a statement that checks lease ownership, and sends a `webhook-id` that never changes.
The guard step sits between the claim and the send so a rate-limited row is released without spending an attempt, and a blocked destination fails before any socket is opened.
The last arrow records exactly one of four outcomes, and the receiver's `2xx` is the only thing that ends the retry schedule.

## How it works

### The write path: same transaction or nothing

(`outbox_webhook_engine.py`, `place_order` and `enqueue_event`.)
`enqueue_event` refuses to run when `conn.in_transaction` is false and raises `OutboxError`, so a caller cannot accidentally enqueue in its own implicit transaction and lose atomicity.
The connection is opened with `isolation_level=None` (autocommit mode) and every transaction boundary is an explicit `BEGIN IMMEDIATE`, which makes the boundaries visible in the code and starts the write transaction at once instead of upgrading a read transaction later (SQLite docs, `lang_transaction`, Section 2.2: `BEGIN IMMEDIATE` starts a write transaction immediately and "might fail with SQLITE_BUSY if another write transaction is already active").
The outbox row stores `msg_id`, `endpoint_id`, `event_type`, the exact payload bytes, `traceparent`, `tracestate`, `state`, `attempts`, `next_attempt_us`, a lease (`lease_owner`, `lease_expires_us`), and `last_error`, with `UNIQUE(msg_id, endpoint_id)` so the same event fans out to many endpoints but cannot be enqueued twice for one endpoint.
The payload is stored as bytes, not as parsed JSON, because the signature is computed over the bytes the receiver will see; re-serializing at send time is the failure Standard Webhooks warns about ("a stray space can cause the signature to be invalid").
Three tests pin the write path: a crash after the outbox insert leaves zero rows in both tables, a foreign-key failure on the outbox insert rolls back the order row too, and an enqueue outside a transaction is refused.
The wider treatment of the pattern, including log-tailing relays, polling relays, ordering, and cleanup, is in [[Transactional-Outbox-Pattern-Solving-Dual-Writes-Between-DB-and-Events]]; this note keeps only what the delivery engine depends on.

### Claiming rows: leases, `SKIP LOCKED`, and fencing

(`claim_batch`, `finish_row`, `CLAIM_SQL`, `POSTGRES_CLAIM_SQL`.)
PostgreSQL's locking clause `FOR UPDATE SKIP LOCKED` skips rows that cannot be locked immediately, and the manual says that "Skipping locked rows provides an inconsistent view of the data, so this is not suitable for general purpose work, but can be used to avoid lock contention with multiple consumers accessing a queue-like table" (PostgreSQL docs, `SELECT`, "The Locking Clause"; the `current` docs are PostgreSQL 19 as of 2026-11).
It also says that with `LIMIT`, "locking stops once enough rows have been returned to satisfy the limit", which is why the claim query orders and limits inside the locking subquery.
SQLite has no row locks: it serializes writers, so the lab's claim is a single `UPDATE ... WHERE seq IN (SELECT ... LIMIT :limit) RETURNING ...` inside `BEGIN IMMEDIATE`.
`RETURNING` has been supported since SQLite 3.35.0 (2021-03-12), and its output order "is arbitrary", which is why `claim_batch` sorts the returned rows by `seq` in Python (SQLite docs, `lang_returning`).
A claim sets `lease_owner` and `lease_expires_us`; a row whose lease has expired is claimable again, which is the crash-recovery path, and a row whose lease is live is invisible to other workers.
`finish_row` ends with `WHERE seq = ? AND lease_owner = ?` and returns whether exactly one row changed, so a worker that stalled past its lease and was replaced cannot overwrite the new owner's result (a fencing check on the owner string).
The lease is a duplicate-delivery bound, not a correctness mechanism: if worker A's lease expires mid-send and worker B re-sends, the receiver sees the same `webhook-id` twice, which is why the receiver deduplicates.
Choose the lease longer than the worst-case attempt: the lab uses 60 s for a 15 s request timeout (Standard Webhooks recommends 15 to 30 s), leaving room for DNS, signing, and the database round trip.
The PostgreSQL form in `POSTGRES_CLAIM_SQL` is text only; its behavior under concurrent sessions is not tested here.
The locking semantics are covered in [[Optimistic-vs-Pessimistic-Locking-Version-ID-Col-and-FOR-UPDATE-SKIP-LOCKED]].

### One delivery attempt

(`DeliveryEngine._deliver` and `_send`.)
For each claimed row the engine runs these steps in order, and the order is part of the contract.

1. Look up the endpoint; a missing or disabled endpoint finishes the row as `disabled` with no request.
2. Ask the GCRA limiter for the endpoint key; a denial releases the row with `next_attempt_us = now + retry_after_us` and does not increment `attempts`.
3. Extract the stored `traceparent` and open the `outbox.process` span as a `CONSUMER` span whose parent is the creation context and which also carries a link to it.
4. Resolve and validate the destination; a block is recorded as `ssrf:<reason>` and counts as a failed attempt.
5. Sign, open the `webhook.send` `CLIENT` span, inject `traceparent` into the outgoing headers, optionally add the RFC 9421 headers, and send under `asyncio.timeout(15.0)`.
6. Classify the status, compute the next delay, and finish the row with the fenced `UPDATE`.

A rate-limit denial is placed before the span and before DNS on purpose: it must cost nothing, because a denied row that burned an attempt would march toward the dead letter just because an endpoint is busy.
The retry state is the pair `(attempts, next_attempt_us)`; `attempts` counts requests actually attempted.

### Standard Webhooks signatures

(`signed_content`, `sign_v1`, `sign_v2a`, `webhook_headers`, `verify_webhook`; Standard Webhooks 1.0.0, "Signature scheme", "Webhook headers", "Verifying signatures".)
The three headers are `webhook-id`, `webhook-timestamp` (integer Unix seconds), and `webhook-signature`, a space-delimited list so a producer can sign with the current and the previous key during rotation.
The symmetric signed content is `msg_id.timestamp.payload` and the signature is `base64(HMAC-SHA256(key, content))`, serialized as `v1,<base64>`; the key is the base64-decoded part after `whsec_`, random, between 24 and 64 bytes.
The asymmetric scheme signs `endpoint_id.msg_id.timestamp.payload` after hashing it with SHA-256: the Ed25519 signature is over the raw 32-byte digest, serialized as `v2a,<base64>`, with keys serialized as `whsk_` (secret) and `whpk_` (public).
The endpoint ID is not sent; the producer shares it with the consumer when the endpoint is created, and the verifier must use that value and never one taken from the request, which is what stops a webhook signed for endpoint A from verifying at endpoint B under the same public key.
The spec says the earlier `v1a` is deprecated in favor of `v2a`, and the lab implements `v1` and `v2a` only.
The lab reproduces the spec's published `v2a` vector exactly: with the example `whsk_` key, endpoint `ep_2fVZdC8Kx9TR4ZoCqHWt3NnLgRb`, message `msg_2KWPBgLlAfxdpx2AI54pPJ85f4W`, and timestamp `1674087231`, the SHA-256 of the content is `YXCi5iN+rjB+iEb6bvg1XbWbVBL+r2S+as3k3n1Ih/A=` and the signature matches the spec byte for byte.
Verification order in `verify_webhook`: required headers, then `webhook-timestamp` must be 1 to 12 ASCII digits (`str.isascii()` first, because `str.isdigit()` accepts Unicode digits such as fullwidth ones), then `abs(now - timestamp) <= tolerance_s`, then at most the first 16 tokens of `webhook-signature`, each compared with `hmac.compare_digest` for `v1` or checked with `Ed25519PublicKey.verify` for `v2a`.
Unknown versions are skipped, so a producer can add a scheme without breaking old consumers.
The id and endpoint-id fields are rejected at signing time if they contain a full stop, because the spec warns that ids and timestamps "not be user controlled, or at the very least not be allowed to include any `.` to prevent certain attacks".
The deeper sender and consumer notes are [[Webhook-Sender-Architecture-Standard-Webhooks-Signatures-and-Fan-Out]] and [[Webhook-Consumer-Engineering-Signature-Verification-Replay-Windows-and-Idempotency]].

### RFC 9421 HTTP Message Signatures (the subset in the lab)

(`signature_base`, `sign_message`, `verify_message`; RFC 9421 Sections 2.1, 2.2, 2.3, 2.5, 3.1, 3.2, 4.1, 4.2.)
Where Standard Webhooks signs a custom string, RFC 9421 signs a canonical "signature base" built from named message components, and the verifier rebuilds the base from the message it actually received.
The base is one line per covered component, `"<name>": <value>` joined by `LF`, followed by a final `"@signature-params": <params>` line with no trailing newline (RFC 9421 Section 2.5).
`@signature-params` is the inner list of covered component names followed by parameters, for example `("@method" "@authority" "@path" "content-digest" "webhook-id");created=1700000000;keyid="k1"` (Section 2.3).
The signer publishes it as `Signature-Input: sig1=<params>` and the signature as `Signature: sig1=:<base64>:` (Sections 4.1 and 4.2).
The verifier rebuilds the `@signature-params` line from the received `Signature-Input` value for that label, serialized per Section 2.3 and without the label (Section 3.2, step 7), and Section 2.3 says the order of components and parameters, once chosen, "cannot be changed", so a verifier that re-sorts or re-spaces them computes a different base.
The lab reuses the received member text verbatim and its parser accepts only the canonical single-space form, so for every input it accepts the verbatim text and the strict serialization are the same bytes.
The lab supports these components: `@method` (case preserved, Section 2.2.1), `@authority` (lowercased, default port removed, Section 2.2.3, which also says it SHOULD be used instead of signing `Host`), `@path` (raw, undecoded, `/` if empty, Section 2.2.6), `@target-uri`, and any lowercase header field, with repeated fields combined with a comma and one space (Section 2.1).
It deliberately rejects component parameters such as `;sf`, `;key`, `;bs`, and `;req`, unknown metadata parameters, and anything else outside that grammar with `unsupported_input` rather than guessing.
The verifier applies the application-policy list of Section 3.2.1: a required-coverage set (`@method`, `@authority`, `@path`, `content-digest`, `webhook-id`), a maximum age on `created` (300 s, symmetric to catch skewed clocks), a check of `expires`, a trusted-key table keyed by `keyid`, and a rule that the algorithm comes from the trusted key and, if an `alg` parameter is present, must equal it (Section 3.2 step 6.5 and Section 7.3.6).
Body integrity is separate: the signature covers the `content-digest` header text, not the body, so the verifier must recompute the digest.
`Content-Digest` is an RFC 9530 Section 2 Dictionary whose members are Byte Sequences, for example `sha-256=:<base64>:`, and the lab accepts `sha-256` and `sha-512` members (both `Active` in the RFC 9530 Section 7.2 registry).
One matching member is enough in the lab; that is a local policy, since RFC 9530 Section 2 says a recipient "MAY ignore any or all digests" and leaves validation rules to the application, and a stricter verifier would require every member it understands to match.
A verifier that skips the recomputation would accept a tampered body under a valid signature, which RFC 9421 Section 7.2.8 calls out: "checking only the signature is not sufficient protection against such a substitution attack".
Two test vectors from RFC 9421 Appendix B are reproduced byte for byte: B.2.6 (Ed25519 with `test-key-ed25519`, label `sig-b26`) and B.2.5 (`hmac-sha256` with `test-shared-secret`, label `sig-b25`).
Ed25519 per RFC 9421 Section 3.3.6 signs the base directly with no prehash, and the signature is the 64-octet concatenation of R and S from RFC 8032 Sections 5.1.6 and 5.1.7, which is deterministic, so the appendix vector can be matched exactly (RSA-PSS and ECDSA are non-deterministic and cannot).

### GCRA per endpoint

(`GcraLimiter.check`.)
The Generic Cell Rate Algorithm keeps one number per key, the theoretical arrival time (TAT).
With emission interval `T = period_us // rate` and burst `B`, a request of cost `c` at time `now` computes `tat = max(stored_tat, now)`, `new_tat = tat + c*T`, and `allow_at = new_tat - B*T`; it is allowed when `now >= allow_at` and then stores `new_tat`, otherwise it is denied with `retry_after = allow_at - now` and stores nothing.
That gives three properties the tests prove: a burst of exactly `B` is admitted at one instant, a denial does not advance the TAT (so retrying does not push the schedule out), and idle time never banks more than `B` because `max(stored_tat, now)` resets the clock.
All arithmetic is integer microseconds; the full treatment, including the atomic Redis/Valkey Lua form, is in [[GCRA-Generic-Cell-Rate-Algorithm-and-Atomic-Redis-Valkey-Lua-Limiters]].
Here the limiter is per endpoint, so one customer's slow or throttled endpoint cannot consume another customer's delivery budget, and a denial becomes a scheduling decision (`next_attempt_us`) instead of an error.

### SSRF guard: resolve once, validate all, pin

(`resolve_target`, `address_is_blocked`, `BLOCKED_NETWORKS`.)
Webhook URLs are attacker-supplied URLs fetched from inside your network, which is the definition of server-side request forgery; Standard Webhooks calls webhooks "especially vulnerable" and recommends an egress proxy such as smokescreen plus a private subnet for the workers, and OWASP lists it as API7:2023.
The guard does five things in order.

1. Require `https`, no userinfo, an ASCII host (trailing dot stripped, lowercased), and a port in the allow list (`443`).
2. If the host is an IP literal, check it directly and never call the resolver.
3. Otherwise resolve once; an empty answer set is blocked.
4. Check every answer, so one private address among public ones blocks the whole set.
5. Return a `PinnedTarget(ip, host, port, path_query)` containing the first answer; the transport must connect to `ip`, send `Host: host`, and verify TLS against `host`.

Pinning is the part that defeats DNS rebinding: a validate-then-connect implementation resolves twice, and an attacker-controlled name can answer a public address the first time and `127.0.0.1` the second.
The test builds that negative control and shows `("8.8.8.8", "127.0.0.1")` from two lookups, then shows the engine resolving exactly once per attempt and handing the transport the first, vetted address.
The block list is an explicit table of CIDRs taken from the IANA IPv4 and IPv6 Special-Purpose Address Registries (fetched 2026-11-29), widened conservatively: `192.0.0.0/24` is blocked as a whole although the registry marks `192.0.0.9/32` and `192.0.0.10/32` as globally reachable, `2001::/23` is blocked as a whole although it contains globally reachable entries such as `2001:20::/28` (ORCHIDv2), and multicast `224.0.0.0/4` and `ff00::/8` are blocked as well.
Multicast is not in the special-purpose registries; it is listed in the IANA IPv4 Address Space registry (`224/8` through `239/8`, "Multicast") and the IANA IPv6 Address Space registry (`ff00::/8`, "Multicast", RFC 4291), and a webhook has no business sending a unicast HTTPS request there.
The registry is not static: `100:0:0:1::/64` (Dummy IPv6 Prefix, RFC 9780, added 2025-04, not globally reachable) was missing from the drafted table and was added during review, with a test case.
IPv4-mapped IPv6 (`::ffff:a.b.c.d`) is unwrapped, and NAT64 `64:ff9b::/96` is judged by its embedded IPv4 (the registry marks that prefix globally reachable, so a blanket block would be wrong, and `64:ff9b::7f00:1` embeds loopback).
The lab does not call `ipaddress.is_global` because the standard library table lags the registries.
CVE-2024-4032 records wrong `is_private` and `is_global` values, fixed in CPython 3.8.20, 3.9.20, 3.10.15, 3.11.10, 3.12.4, and 3.13.0a6, and the lag recurs: on CPython 3.14.6 (this machine) `ipaddress.ip_address("100:0:0:1::1").is_global` and `ipaddress.ip_address("5f00::1").is_global` both return `True`, although the registry marks `100:0:0:1::/64` and `5f00::/16` (SRv6 SIDs) as not globally reachable.
The SSRF mechanics are developed in [[Preventing-SSRF-API7-2023-DNS-Pinning-and-Private-CIDR-Socket-Guards]].
Redirects are never followed: Standard Webhooks classes `3xx` as failure, because a redirect is a second, unvalidated destination.

### Retry policy and status handling

(`SCHEDULE_S`, `next_delay_s`, `classify`, `parse_retry_after`.)
The schedule is the example from Standard Webhooks 1.0.0: an immediate first attempt, then delays of 5 s, 5 min, 30 min, 2 h, 5 h, 10 h, 14 h, 20 h, and 24 h, ten attempts in all spanning 75 h 35 min 05 s, and the lab asserts that sum.
Each delay gets uniform jitter of plus or minus 20 percent from an injected `random.Random`, because the spec recommends jitter "to prevent cases where the failures are due to recurring load caused by the webhook attempts themselves"; the 20 percent is the lab's choice, not the spec's.
`Retry-After` raises the floor: `delay = max(jittered, retry_after)`, where `Retry-After` is parsed as `delay-seconds` only (RFC 9110 Section 10.2.3 allows an HTTP-date too, which the lab ignores) and capped at 86 400 s so a hostile endpoint cannot park a row for years.
Status handling follows the spec's list: `2xx` is delivered, `410 Gone` disables the endpoint and finishes the row as `disabled`, `3xx` is a failure and is not followed, and everything else (including `429`, `502`, `503`, `504`, and transport errors and timeouts) is retried.
The spec says to "throttle" on `429`, `502`, and `504`; the lab expresses throttling only through `Retry-After` and the per-endpoint GCRA limiter, and does not add a separate adaptive slowdown (a deliberate omission, see [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]] and [[Circuit-Breakers-State-Machines-Half-Open-Probing-and-When-Not-to-Use-Them]]).
`429` is defined by RFC 6585 Section 4 and may carry `Retry-After`.
After the tenth failure the row becomes `dead`: a terminal state kept for inspection and manual replay, which the spec calls "immensely important".
The general backoff mathematics are in [[Retries-Exponential-Backoff-Full-vs-Decorrelated-Jitter-and-Stamina]].

### The receiver

(`make_receiver`.)
The receiver reads the raw body with `await request.body()` (starlette 1.10.0 `starlette/requests.py`, `Request.body`) before touching JSON, builds a header dict from `request.headers.raw` so repeated fields combine as RFC 9421 Section 2.1 requires (starlette 1.10.0 `starlette/datastructures.py`, `Headers.raw`), verifies the Standard Webhooks signature, optionally verifies RFC 9421, and only then deduplicates on `webhook-id`.
For `@path` it prefers the ASGI `raw_path`, because the ASGI `path` is percent-decoded while RFC 9421 Section 2.2.6 signs the raw target; the ASGI spec says `raw_path` is optional and "Some web server implementations may be unable to provide this", so the lab falls back to the decoded path (an untested branch).
httpx 0.28.1 `httpx/_transports/asgi.py`, `ASGITransport.handle_async_request`, sets `raw_path` to `request.url.raw_path.split(b"?")[0]`, which is what the in-process tests exercise.
A verification failure returns `400` with a stable `reason` string and does not mark the id as seen, so an attacker cannot poison the dedupe set by sending forged ids.
The in-memory `seen` set is a lab device; the retry horizon is up to 75 h 35 min 05 s in the spec's example, so a real dedupe store needs a retention at least that long, while the spec's own example of "save the IDs in redis for 5 minutes" is shorter than the retry schedule and therefore leaves a duplicate window.

### Trace propagation across the asynchronous gap

(`place_order`, `DeliveryEngine._deliver`, `PROPAGATOR`.)
The request path opens an `order.place` span (`PRODUCER`), injects the current context into a carrier with the W3C `TraceContextTextMapPropagator`, and stores the `traceparent` and `tracestate` in the outbox row.
This is OpenTelemetry's "message creation context": the messaging semantic conventions (status `Development` as of 2026-11) say a producer SHOULD attach one to each message, and consumer traces cannot otherwise be correlated with the producer.
At relay time `extract` rebuilds a remote `SpanContext` (opentelemetry-api 1.45.2 `opentelemetry/trace/propagation/tracecontext.py`, `TraceContextTextMapPropagator.extract`), which rejects headers longer than 512 characters (`_TRACEPARENT_MAXIMUM_LENGTH`), anything that fails `_TRACEPARENT_HEADER_FORMAT` (lowercase hex only), version `ff`, all-zero ids, and a version `00` header with trailing fields, and in each case returns the context it was given (a fresh empty `Context` when none is passed) so a new root begins.
The `outbox.process` span is a `CONSUMER` span (the conventions' span kind for "process") parented on the creation context and also linked to it; the conventions use links by default and allow the creation context as the parent "exclusively for single messages scenarios", which is the case here because one outbox row is one message.
A batch relay that processes many rows in one span must use links only, since a span has one parent.
The `webhook.send` `CLIENT` span's context is injected into the outgoing request, so the receiver's `SERVER` span `webhook.receive` is its child and the whole chain `order.place -> outbox.process -> webhook.send -> webhook.receive` shares one `trace_id`.
Each retry opens a new `outbox.process` span with `webhook.attempt` incremented, all siblings under the same creation span.
Sampling is inherited: the extracted context is remote, so `ParentBased` picks `remote_parent_sampled` or `remote_parent_not_sampled` (opentelemetry-sdk 1.45.2 `opentelemetry/sdk/trace/sampling.py`, `ParentBased.should_sample`), and a stored `-00` flag yields no exported spans while the outbound `traceparent` still carries the trace id with a fresh parent-id and flag `00`.
The lab's tracing is covered conceptually in [[Distributed-Tracing-W3C-Trace-Context-and-Baggage-Propagation]] and sampling in [[Trace-Sampling-Strategies-Head-Based-vs-Tail-Based-Sampling]].

### What the lab deliberately does not model

- It runs the relay sequentially inside one event loop, so one slow endpoint delays the rest of its batch (see Pitfalls).
- It uses SQLite, so PostgreSQL's concurrent `SKIP LOCKED` behavior, `LISTEN/NOTIFY` wake-ups, partitioning, and vacuum effects are untested.
- It never opens a socket or negotiates TLS, so the "connect to the pinned IP and verify the certificate against the hostname" half of the SSRF defense is a contract on `Transport`, not tested code.
- It has no secret storage, no key rotation workflow beyond overlapping signatures, no endpoint verification handshake (Standard Webhooks defines one as the optional "Webhook endpoint verification" extension), and no delivery-log API.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Standard Webhooks retry schedule | 10 attempts, delays 5 s, 5 min, 30 min, 2 h, 5 h, 10 h, 14 h, 20 h, 24 h, total 75:35:05 | Standard Webhooks 1.0.0, "Deliverability and reliability" (as of 2026-11); lab asserts the sum |
| Stripe live-mode retry horizon | up to three days, exponential back off | Stripe webhooks docs, "Automatic retries" (as of 2026-11) |
| Stripe sandbox retries | three times over a few hours | Stripe webhooks docs (as of 2026-11) |
| Recommended request timeout | 15 to 30 s (lab default 15 s) | Standard Webhooks 1.0.0, "Request timeouts" |
| GitHub response deadline | 10 s, then the delivery is a failure | GitHub docs, "Respond within 10 seconds" (as of 2026-11) |
| Recommended payload size | usually smaller than 20 kB | Standard Webhooks 1.0.0, "Payload size" |
| Symmetric secret length | 24 to 64 bytes | Standard Webhooks 1.0.0, signature scheme table |
| Replay tolerance | Stripe libraries default 5 minutes; lab uses 300 s, inclusive, symmetric | Stripe docs, "tolerance" (as of 2026-11); lab test `test_replay_window_is_symmetric_and_inclusive_at_300_seconds` |
| Ed25519 signature size | 64 octets (R and S) | RFC 9421 Section 3.3.6; RFC 8032 Section 5.1.6 |
| `traceparent` version `00` length | 55 characters (2+1+32+1+16+1+2) | arithmetic from W3C Trace Context Section 3.2.2; the "shorter than 55 characters" rule is in Section 3.2.4 |
| `traceparent` length cap in the Python propagator | 512 characters | opentelemetry-api 1.45.2 `TraceContextTextMapPropagator._TRACEPARENT_MAXIMUM_LENGTH` |
| `tracestate` limits | at most 32 list-members; vendors SHOULD propagate at least 512 characters | W3C Trace Context Level 1, Section 3.3.1 (the 512-character rule is Section 3.3.1.5; Level 2 numbers it Section 3.3.3.1) |
| Trace flag bits | `0x01` sampled, `0x02` random-trace-id | W3C Trace Context Level 2, Sections 3.2.2.5.1 and 3.2.2.5.2; `opentelemetry/trace/span.py`, `TraceFlags` |
| Max signatures examined per header | 16 | lab choice (`MAX_SIGNATURES_PER_HEADER`), a CPU bound |
| `Retry-After` cap | 86 400 s | lab choice (`RETRY_AFTER_CAP_S`) |
| Claim lease | 60 s default | lab choice; must exceed the request timeout |
| SQLite `RETURNING` | since 3.35.0 (2021-03-12); output order arbitrary | SQLite docs, `lang_returning`; lab ran SQLite 3.53.1 |
| Lab test run | 111 passed in 0.66 s | reviewer run 2026-11-29, `uv run --frozen pytest ... -q -p no:cacheprovider`, CPython 3.14.6, `macOS-27.3-arm64-arm-64bit-Mach-O` (Darwin 27.3.0), Apple Silicon; wall time varies run to run (0.92 s on the pre-fix 102-test suite) |

Throughput is not measured in this lab, and no throughput number is claimed.
The bound to design against is Little's law: in-flight deliveries equal delivery rate times mean attempt latency, so 1 000 deliveries per second at 200 ms mean latency needs about 200 concurrent attempts (arithmetic, not a measurement).
The relay's claim query is the shared bottleneck, which is why it takes a batch (`limit`) and why the partial index `outbox_ready ON outbox(next_attempt_us, seq) WHERE state = 'pending'` exists: the hot set is the pending rows, not the delivered history.

## Portability

| Axis | Cell | Evidence |
|---|---|---|
| CPython 3.14.6 on macOS arm64 | 111 tests passed (the drafter's first run had 1 failure, fixed, see Pitfalls) | reviewer lab run, command in the Worked example |
| CPython 3.12.16, 3.13.18, 3.14.10, 3.15.2, 3.15.2t | not run | the matrix run was paused by the 2026-11-11 instruction; no result is claimed |
| SQLite | `RETURNING` needs 3.35.0 or later; lab ran 3.53.1 | SQLite docs `lang_returning`; `sqlite3.sqlite_version` in the lab venv |
| `ipaddress.is_global` | not used; explicit CIDR table; on 3.14.6 it still returns `True` for `100:0:0:1::1` and `5f00::1` | CVE-2024-4032 record (fixed in 3.8.20, 3.9.20, 3.10.15, 3.11.10, 3.12.4, 3.13.0a6); reviewer check on CPython 3.14.6; registry fetched 2026-11-29 |
| opentelemetry-sdk 1.45.2 trace flags | emits `-03` (sampled plus random-trace-id) on a freshly started trace, and copies the parent's random-trace-id bit on a continued trace | lab test; (opentelemetry-sdk 1.45.2 opentelemetry/sdk/trace/__init__.py, Tracer.start_span); `TraceFlags.RANDOM_TRACE_ID = 0x02` in opentelemetry-api 1.45.2 `opentelemetry/trace/span.py`; claim scoped to 1.45.2, other releases not examined |
| W3C Trace Context Level 1 receivers | Level 1 says other flag bits are reserved and "MUST" be set to zero by vendors | W3C Trace Context Section 3.2.2.5.2 (Level 1 numbering), `Other Flags` |
| ASGI servers (Uvicorn, Hypercorn, Granian) | not run; `raw_path` is optional in the ASGI HTTP scope | ASGI HTTP spec; lab uses `httpx.ASGITransport` only |
| HTTP/1.1 vs HTTP/2 vs HTTP/3 | not run; `@authority` comes from `Host` in HTTP/1.1 and `:authority` in HTTP/2 and HTTP/3 | RFC 9421 Section 2.2.3 |
| PostgreSQL | claim SQL provided as text, never executed | `POSTGRES_CLAIM_SQL`; PostgreSQL `SELECT` docs |
| Debian Trixie and Alpine musl containers | not run | containers are out of scope for this lab |

## Worked example

The implementation is [implementation](../labs/src/api_labs/f26_capstone_projects/outbox_webhook_engine.py) and the acceptance suite is [test](../labs/tests/f26_capstone_projects/test_project_5_transactional_outbox_and_signed_webhook_delivery_engine_with_opentelemetry.py).
The excerpts below are simplified from the module (signatures and comments trimmed); the module is the source of truth.

Atomic write path (simplified excerpt of `place_order`):

```python
def place_order(conn, tracer, *, order_id, amount_cents, endpoint_ids, now_us, fail_after_outbox=False):
    with tracer.start_as_current_span("order.place", kind=SpanKind.PRODUCER):
        carrier: dict[str, str] = {}
        PROPAGATOR.inject(carrier)              # traceparent (+ tracestate) of this request
        conn.execute("BEGIN IMMEDIATE")
        try:
            conn.execute("INSERT INTO orders(id, amount_cents) VALUES (?, ?)", (order_id, amount_cents))
            enqueue_event(conn, msg_id=f"msg_{order_id}", endpoint_ids=endpoint_ids,
                          event_type="order.created", payload=body, now_us=now_us, carrier=carrier)
            if fail_after_outbox:
                raise RuntimeError("simulated crash between outbox insert and commit")
            conn.execute("COMMIT")
        except BaseException:
            conn.execute("ROLLBACK")
            raise
```

Lease claim and fenced completion (the SQL strings are verbatim from the module; the Python is simplified):

```sql
UPDATE outbox SET lease_owner = :worker, lease_expires_us = :lease_until
WHERE seq IN (
  SELECT seq FROM outbox
  WHERE state = 'pending' AND next_attempt_us <= :now AND lease_expires_us <= :now
  ORDER BY next_attempt_us, seq LIMIT :limit)
RETURNING seq, msg_id, endpoint_id, event_type, payload, traceparent, tracestate, attempts
```

```python
cur = conn.execute(
    "UPDATE outbox SET state = ?, attempts = ?, next_attempt_us = ?, last_error = ?,"
    " lease_owner = NULL, lease_expires_us = 0 WHERE seq = ? AND lease_owner = ?",
    (state, attempts, next_attempt_us, error, seq, worker),
)
return cur.rowcount == 1   # False: the lease was lost, someone else owns the row
```

Resolve once and pin (simplified excerpt of `resolve_target`):

```python
answers = literal or list(await resolver(host, port))   # one lookup per attempt
if not answers:
    raise SsrfBlockedError("no_addresses")
for answer in answers:                                  # every answer must be global
    if address_is_blocked(answer):
        raise SsrfBlockedError("blocked_address")
return PinnedTarget(answers[0], host, port, path_query)  # the transport dials this IP
```

GCRA (simplified excerpt of `GcraLimiter.check`):

```python
interval = self.period_us // self.rate
tat = max(self._tat.get(key, now_us), now_us)
new_tat = tat + cost * interval
allow_at = new_tat - self.burst * interval
if now_us < allow_at:
    return GcraDecision(False, allow_at - now_us)       # denial leaves the TAT unchanged
self._tat[key] = new_tat
return GcraDecision(True, 0)
```

Signature base for the RFC 9421 Appendix B.2.6 request, as reproduced by the lab (components `date`, `@method`, `@path`, `@authority`, `content-type`, `content-length`):

```text
"date": Tue, 20 Apr 2021 02:07:55 GMT
"@method": POST
"@path": /foo
"@authority": example.com
"content-type": application/json
"content-length": 18
"@signature-params": ("date" "@method" "@path" "@authority" "content-type" "content-length");created=1618884473;keyid="test-key-ed25519"
```

What the tests prove, grouped by property (every test is `@pytest.mark.unit`; none opens a socket):

| Property | Test names (abbreviated) |
|---|---|
| Spec vectors | `test_v2a_matches_the_standard_webhooks_spec_vector`, `test_rfc9421_appendix_b26_...`, `test_rfc9421_appendix_b25_...` |
| Signature semantics | `test_v1_signature_equals_an_independent_hmac_...`, `test_verification_accepts_any_signature_in_a_rotation_overlap`, `test_v2a_signature_is_bound_to_the_endpoint_...`, `test_only_the_first_sixteen_signatures_are_examined`, `test_dot_in_ids_is_rejected_at_signing_time` |
| Replay | `test_replay_window_is_symmetric_and_inclusive_at_300_seconds`, `test_timestamp_header_must_be_plain_ascii_digits` |
| RFC 9421 policy | `..._requires_the_application_coverage_policy`, `..._a_valid_signature_does_not_protect_a_body_unless_the_digest_is_recomputed`, `..._covered_derived_components_cannot_be_changed`, `..._stale_future_and_expired_...`, `..._unknown_key_alg_mismatch_and_hmac_downgrade_...`, `..._unsupported_syntax_and_duplicates_fail_closed` |
| GCRA | `test_gcra_allows_the_burst_denies_with_an_exact_wait_...`, `test_gcra_idle_time_never_banks_more_than_the_burst`, `test_a_gcra_denial_defers_the_row_without_consuming_an_attempt` |
| SSRF | 27 blocked-address cases, 4 allowed cases, mixed answers, 9 URL-shape cases, integer-form host, `test_dns_rebinding_cannot_redirect_a_pinned_delivery`, blocked destination sends nothing |
| Outbox | `test_business_row_and_outbox_row_commit_together`, `test_a_crash_after_the_outbox_insert_leaves_neither_row`, `test_an_outbox_failure_rolls_back_the_business_row_too`, `test_enqueue_outside_a_transaction_is_refused`, `test_two_workers_claim_disjoint_rows_and_nothing_is_lost`, `test_an_expired_lease_is_reclaimed_and_the_stale_worker_is_fenced_out` |
| Retry policy | `test_schedule_matches_...`, `test_delay_is_jittered_within_twenty_percent_...`, `test_retry_after_raises_the_floor_and_is_capped`, `test_full_schedule_then_dead_letter_with_stable_message_id`, `test_410_gone_disables_the_endpoint_...`, `test_redirects_are_failures_and_never_followed` |
| End to end | `test_end_to_end_delivery_is_verified_and_a_redelivery_is_processed_once`, `test_receiver_rejects_tampered_reserialized_stale_and_unsigned_requests`, `test_engine_dual_signs_with_rfc9421_and_the_receiver_verifies_both` |
| Tracing | `test_one_unbroken_trace_tree_from_the_order_to_the_receiver`, `test_retries_are_sibling_attempts_...`, `test_an_unsampled_creation_context_stays_unsampled_but_keeps_propagating`, `test_a_missing_or_invalid_stored_traceparent_starts_a_new_root` (4 cases) |

Captured output.
Command, from the `labs/` directory: `uv run --frozen pytest tests/f26_capstone_projects/test_project_5_transactional_outbox_and_signed_webhook_delivery_engine_with_opentelemetry.py -q -p no:cacheprovider`.
Environment: CPython 3.14.6, `macOS-27.3-arm64-arm-64bit-Mach-O` (Darwin 27.3.0), SQLite 3.53.1, pytest 9.2.0 from `uv.lock`; captured by the reviewer on 2026-11-29.

```text
........................................................................ [ 64%]
.......................................                                  [100%]
111 passed in 0.66s
```

The drafter's first run ended `1 failed, 101 passed in 0.72s`: the failing assertion expected the outbound header to end in `-01` and the SDK produced `-03`, explained in the Pitfalls.
Review found that the drafted blocked-address list had silently lost six cases: a `# noqa: S104` comment after `"0.0.0.0",` swallowed `"198.18.0.1", "192.0.0.9", "224.0.0.1", "255.255.255.255", "::1", "::"` on the same line, so only 18 of the intended 24 cases ran (`pytest --collect-only` showed 18).
The comment now sits on its own line, and three cases were added (`100:0:0:1::1`, `3fff::1`, `2001:2::1`), together with the missing `100:0:0:1::/64` block, for 27 cases and 111 tests.
Mutation testing was paused for both the draft and the review, so none of the "would fail if the mechanism were removed" claims was checked by breaking the code; the design of each test is argued from what its oracle compares (for example the HMAC test recomputes the MAC with `hmac.new` directly rather than calling `sign_v1`).

## Pitfalls

> [!warning] Publishing to the network from inside the request path
> Trigger: the handler commits the order and then calls the webhook endpoint (or a broker) directly.
> Symptom: a crash between the two leaves a committed order with no notification, or a notification with no committed order, and neither failure is visible to the caller.
> Fix: write the intent in the same transaction and let a relay deliver it; `test_a_crash_after_the_outbox_insert_leaves_neither_row` and `test_enqueue_outside_a_transaction_is_refused` pin both halves.

> [!warning] Signing a re-serialized body
> Trigger: the sender signs `json.dumps(obj)` but sends different bytes, or the receiver parses JSON and serializes it again before verifying.
> Symptom: verification fails intermittently, usually after a library upgrade or a different serializer; Standard Webhooks calls this "a very common failure mode".
> Fix: store the payload bytes in the outbox, sign and send those exact bytes, and verify on `await request.body()`; `test_receiver_rejects_tampered_reserialized_stale_and_unsigned_requests` sends `{"a": 1}` under a signature for `{"a":1}` and expects `no_valid_signature`.

> [!warning] Validating a hostname and letting the HTTP client resolve it again
> Trigger: the code checks `getaddrinfo(host)` against a private-range list and then calls `httpx.post(url)`.
> Symptom: an attacker-controlled DNS name answers a public address for the check and `127.0.0.1` or `169.254.169.254` for the connection, and the request reaches an internal service.
> Fix: resolve once, validate every answer, and dial the pinned IP with the original hostname for `Host` and TLS verification; the lab's negative control shows the two answers `("8.8.8.8", "127.0.0.1")`.

> [!warning] Trusting the standard library address classification
> Trigger: a guard built on `ipaddress.is_private` or `is_global`.
> Symptom: some special-purpose ranges are misclassified; CVE-2024-4032 records wrong `is_private` and `is_global` values relative to the IANA registries, fixed in CPython 3.8.20, 3.9.20, 3.10.15, 3.11.10, 3.12.4, and 3.13.0a6, and every interpreter in this note's matrix has that fix, yet on CPython 3.14.6 `is_global` still returns `True` for `100:0:0:1::1` (RFC 9780, registered 2025-04) and `5f00::1` (SRv6 SIDs), both marked not globally reachable.
> Fix: use an explicit CIDR table you own, re-check it against the registry on a schedule (the drafted table here also missed `100:0:0:1::/64`), unwrap IPv4-mapped and NAT64 forms, and block whole ambiguous prefixes.

> [!warning] A valid signature over a digest header does not protect the body
> Trigger: a receiver verifies RFC 9421 and checks that `content-digest` is covered, but never hashes the body.
> Symptom: an attacker keeps the headers and signature and swaps the body; the signature still verifies because it covers only the header text.
> Fix: recompute the digest of the received bytes and compare it with the header (RFC 9421 Section 7.2.8), and also cover `content-type`, because RFC 9530 Section 6.3 warns that a signature over integrity fields but not other representation metadata "can expose the communication to tampering"; `test_rfc9421_a_valid_signature_does_not_protect_a_body_unless_the_digest_is_recomputed` shows `digest_mismatch` for a swapped body and `bad_signature` for a swapped header.

> [!warning] Following redirects from a webhook sender
> Trigger: an HTTP client with default redirect following.
> Symptom: a validated public URL answers `307 Location: https://169.254.169.254/` and the client fetches the metadata address, bypassing the guard; the spec also notes redirects create load on both sides.
> Fix: treat `3xx` as failure and ask the customer to update the URL; the lab has a test with a `307` to the metadata address.

> [!warning] Lease shorter than the attempt
> Trigger: a 15 s request timeout with a 10 s lease, or a stalled worker (garbage collection, a stopped container).
> Symptom: two workers send the same row, the receiver sees the same `webhook-id` twice, and the stale worker's completion overwrites the fresh one if completion is not fenced.
> Fix: lease longer than timeout plus resolution plus a database round trip, and fence completion on `lease_owner`; `test_an_expired_lease_is_reclaimed_and_the_stale_worker_is_fenced_out` shows the stale `finish_row` returning `False`.

> [!warning] One slow endpoint holds the whole batch
> Trigger: `run_once` awaits deliveries sequentially, as the lab does for determinism, and one endpoint takes the full 15 s timeout.
> Symptom: every other endpoint in the batch is delayed by up to 15 s per slow row, so a single customer degrades everyone's latency.
> Fix (not implemented): deliver with bounded concurrency in an `asyncio.TaskGroup`, cap in-flight requests per endpoint, and let the per-endpoint GCRA and failure history demote a chronically slow endpoint; this is the main gap between the lab and a production relay.

> [!warning] Counting a rate-limit denial as an attempt
> Trigger: the limiter denies and the engine records a failed attempt.
> Symptom: a healthy but busy endpoint exhausts its ten attempts and is dead-lettered without ever receiving a request.
> Fix: release the row with a new `next_attempt_us` and leave `attempts` unchanged; `test_a_gcra_denial_defers_the_row_without_consuming_an_attempt` asserts `("pending", 0, NOW_US + US_PER_SECOND)`.

> [!warning] Assuming `traceparent` flags are `00` or `01`
> Trigger: a test or a parser that expects the final byte to be exactly `01` for a sampled trace.
> Symptom: with opentelemetry-sdk 1.45.2 the outbound header ended `-03`, so an equality assertion failed on the first run of this suite.
> Fix: treat `trace-flags` as a bit set; for a new root the SDK ORs in the random-trace-id bit `0x02` from W3C Trace Context Level 2 when its id generator is random, and for a continued trace it copies the parent's bit (opentelemetry-sdk 1.45.2 opentelemetry/sdk/trace/__init__.py, Tracer.start_span), which is what Level 2 Section 3.2.2.5.2 requires: if the flag is set or unset in the incoming header, it "MUST also be" set or unset in outgoing headers with the same trace-id.

> [!warning] Deduplication window shorter than the retry horizon
> Trigger: the receiver remembers `webhook-id` for minutes (the spec's own example is "redis for 5 minutes") while the sender retries for days.
> Symptom: a retry that arrives after the dedupe entry expired is processed a second time.
> Fix: keep ids for at least the sender's retry horizon, or make the handler idempotent on a business key; see [[Idempotent-Event-Consumers-Inbox-Pattern-and-Poison-Message-DLQs]].

## Security and robustness

| Threat | Control in this design | Where proven or cited |
|---|---|---|
| Forged webhook | HMAC-SHA256 or Ed25519 over `msg_id.timestamp.payload`, constant-time compare, trust list of keys | Standard Webhooks "Verifying signatures"; signature tests |
| Replay of a captured delivery | `webhook-timestamp` tolerance of 300 s plus deduplication on `webhook-id` | `test_replay_window_is_symmetric_and_inclusive_at_300_seconds` |
| Cross-endpoint replay under a shared public key | endpoint ID inside the `v2a` signed content | `test_v2a_signature_is_bound_to_the_endpoint_...` |
| Cross-tenant key reuse | symmetric secrets unique per endpoint (spec requirement) | Standard Webhooks "Additional considerations" |
| SSRF to internal services or metadata | scheme, port, userinfo checks, all-answers CIDR check, IP pinning, no redirects, egress proxy and private subnet in production | SSRF tests; OWASP API7:2023 via the spec |
| DNS rebinding | single resolution per attempt, transport dials the pinned IP | `test_dns_rebinding_cannot_redirect_a_pinned_delivery` |
| Algorithm confusion in RFC 9421 | algorithm comes from the trusted key, `alg` must match it | RFC 9421 Section 7.3.6; `..._hmac_downgrade_...` test |
| Insufficient signature coverage | verifier-enforced required components | RFC 9421 Sections 7.2.1 and 3.2.1 |
| Signature replay across messages | `created` age check, `webhook-id` in the covered set | RFC 9421 Section 7.2.2 |
| Body swap under a valid signature | digest recomputed from received bytes | RFC 9421 Section 7.2.8 |
| Canonicalization ambiguity | repeated headers combined with `, `, raw path, lowercase names, unsupported syntax rejected | RFC 9421 Section 2.1; `test_rfc9421_component_derivation_and_header_combining` |
| CPU abuse through huge signature lists | at most 16 tokens examined | `test_only_the_first_sixteen_signatures_are_examined` |
| Retry-schedule abuse through `Retry-After` | seconds only, capped at 86 400 | `test_retry_after_raises_the_floor_and_is_capped` |
| Trace-context abuse by a caller | W3C Section 7.2 warns that naively continuing every sampled trace allows overwhelming the application, forging collisions, or running up a tracing bill | see below |
| Information leakage in traces | W3C Sections 6 and 7.1: no personal data in `traceparent` or `tracestate`, no proprietary data in `tracestate` sent to external systems | see below |

Three defense-in-depth points are not obvious from the table.
First, the receiver must authenticate before it parses: everything in the body is attacker-controlled until the signature verifies, and even after it verifies the data is only as trustworthy as the sender's own inputs (OWASP API10:2023 Unsafe Consumption of APIs, treated in [[Improper-Inventory-Management-API9-2023-and-Unsafe-Consumption-of-APIs-API10-2023]]).
Second, the trace headers cross a trust boundary in both directions: the sender here injects its own `traceparent` into requests to customer-controlled hosts, which leaks the trace id (a correlation handle) to the customer, and a receiver that continues a stranger's sampled trace hands that stranger control over its tracing volume; W3C Section 6.1 explicitly allows restarting the trace at a trust boundary and Section 7.2 recommends different behavior for authenticated and unauthenticated callers.
Third, never log the signing secret, the full `webhook-signature` header, or the `whsec_` value; [[Structured-Log-Redaction-and-Preventing-PII-and-Token-Leaks]] covers redaction.
The `webhook-id` and the `msg_id` stored in the outbox are safe to log and are the correlation key between a customer's support ticket and your delivery log.

## The principal's view

The architectural decision is where the guarantee lives.
This design puts atomicity in the database (outbox), reliability in a relay you own (leases, schedule, dead letter), authenticity in the message (signatures), and safety at the egress boundary (SSRF guard), and each layer assumes the layer to its right can fail and repeat.
The alternative decompositions are change-data-capture into a broker, which removes the polling relay and gives ordering per key at the cost of operating the CDC connector and its replication slot, or an in-process relay as here, which is simpler to operate and easier to reason about but polls the database; [[Transactional-Outbox-Pattern-Solving-Dual-Writes-Between-DB-and-Events]] weighs them.
On signing, prefer asymmetric `v2a` with one key pair per environment held in a KMS, because only the producer holds a signing secret and a customer-side leak cannot be used to forge your webhooks; the spec says to "Prefer asymmetric signature schemes over symmetric ones" while weighing the performance benefits of symmetric signatures against their security drawbacks.
Offer HMAC `v1` for customers who cannot verify Ed25519, and send both in one `webhook-signature` header, which the format supports.
Add RFC 9421 only if a counterparty or a gateway already speaks it or you need to cover method, authority, and path (Standard Webhooks signs only id, timestamp, and body, so it does not bind a delivery to a URL path); otherwise two schemes double the verification surface for little gain, and Standard Webhooks has an ecosystem of verification libraries.
Organizationally, the real cost is the customer-facing surface around the engine: a delivery log, replay, endpoint health, secret rotation, and status communication, which the spec lists under "Visibility into failures and manual retries".
Choose a different mechanism when the consumers are internal and trusted (a broker with consumer groups gives backpressure and ordering for free), when events are large or latency-critical (send a thin event and let the consumer fetch), or when one partner needs strict ordering (a pull-based queue or a cursor-based events API avoids the ordering loss that retries and parallel workers introduce).
Ordering is not guaranteed here: `SKIP LOCKED` or lease claims plus per-row retries reorder events for one endpoint, and the specification text I read does not promise order, so consumers should treat events as unordered and reconcile on state.

## Interview questions

> [!question] L5: Why write the notification to an outbox table instead of calling the webhook endpoint after the database commit?
>
> > [!success]- Answer
> > The database write and the network call cannot commit atomically, so any order of the two can lose one of them on a crash between them.
> > Writing the intent in the same transaction makes the business row and the notification row commit or roll back together.
> > A separate relay then delivers the row at least once, retrying until a `2xx`.
> > The cost is duplicates and delay, so the receiver must deduplicate on a stable `webhook-id`.
> >
> > Follow-up: What breaks if the outbox insert uses its own connection and commits separately?

> [!question] L5: Why does Standard Webhooks sign `msg_id.timestamp.payload` and not just the payload?
>
> > [!success]- Answer
> > Signing the id and timestamp lets the verifier trust both, so an attacker cannot replay an old body with a fresh timestamp or reuse a body under another id.
> > The timestamp bounds replay to the tolerance window and the id supports deduplication.
> > The id and timestamp must not contain a full stop, or the concatenation could be ambiguous.
> >
> > Follow-up: Why is the timestamp regenerated per retry while the id is not?

> [!question] L5: Predict the output of six checks at times 0, 0, 0, 0, 100000, and 100000 microseconds on one key of a GCRA limiter with `rate=10` per second (`period_us=1_000_000`) and `burst=3`.
>
> > [!success]- Answer
> > The results are allowed, allowed, allowed, denied with `retry_after_us=100000`, allowed, denied with `retry_after_us=100000`.
> > The emission interval is 100 000 us and the tolerance admits three requests at once.
> > The fourth is denied and does not change the theoretical arrival time, so at 100 000 us one more request fits.
> > The sixth is denied again for another 100 000 us.
> > I executed exactly this sequence against the lab's `GcraLimiter` and the output matched.
> >
> > Follow-up: What changes if the denied call at time 0 had stored its new TAT?

> [!question] L6: Debug this API: a receiver does `payload = await request.json()`, then `body = json.dumps(payload)`, then `verify(body, headers)`, and it passes in tests but fails for roughly 1 in 20 real deliveries, so why and what is the fix?
>
> > [!success]- Answer
> > Verification must run on the exact bytes that were signed, and `json.dumps` after parsing can reorder, respace, or re-escape the content, so some payloads serialize differently from what the sender signed.
> > Tests pass because the test sender and the receiver happen to use the same compact serializer.
> > The fix is to read the raw body first (`await request.body()`), verify on those bytes, and parse JSON only after the signature verifies.
> > Standard Webhooks names this exact failure mode.
> >
> > Follow-up: Which part of the fix breaks if a middleware has already consumed or decoded the body stream?

> [!question] L6: With two relay workers on one outbox, how do leases and `FOR UPDATE SKIP LOCKED` relate, and what does the fenced `UPDATE` add?
>
> > [!success]- Answer
> > `SKIP LOCKED` prevents two concurrent claim statements from selecting the same row inside PostgreSQL, but the row lock disappears when the claim transaction commits, so it does not cover the seconds of network I/O that follow.
> > A lease (`lease_owner`, `lease_expires_us`) written by the claim is what protects the row during delivery and lets a crashed worker's rows be reclaimed after expiry.
> > The completion `UPDATE ... WHERE lease_owner = ?` is a fence: a worker that stalled past its lease cannot overwrite the new owner's result.
> > Duplicates are still possible, so the receiver deduplicates.
> >
> > Follow-up: How would you size the lease relative to the request timeout and why?

> [!question] L6: Explain DNS rebinding against a webhook sender and show how pinning stops it.
>
> > [!success]- Answer
> > The attacker registers a name whose DNS answers a public address when the sender validates and a loopback or metadata address when the HTTP client connects.
> > A validate-then-connect implementation resolves twice and trusts the first answer for a connection that uses the second.
> > Pinning resolves once, validates every answer, and connects to that exact IP while keeping the hostname for `Host` and TLS verification.
> > The lab's negative control shows the two lookups returning `8.8.8.8` then `127.0.0.1`, and the engine calling the resolver exactly once and giving the transport `8.8.8.8`.
> >
> > Follow-up: What other bypasses remain if you pin but follow redirects?

> [!question] L6: How do you rotate a webhook signing secret with zero downtime?
>
> > [!success]- Answer
> > Sign each delivery with both the new and the old key and send both signatures space-delimited in `webhook-signature`, current key first.
> > Consumers accept the delivery if any signature verifies against any key they trust.
> > After consumers have the new key, stop signing with the old one.
> > For Ed25519 the consumer holds a list of trusted public keys, and the lab's `verify_webhook` skips unknown signature versions so a new scheme can be introduced the same way.
> >
> > Follow-up: What is the risk of leaving the old key in the signing set indefinitely?

> [!question] L7: When one customer's endpoint starts timing out at 15 s on every request among 50 000 endpoints, what goes wrong in the lab's relay and how would you redesign delivery?
>
> > [!success]- Answer
> > The lab awaits deliveries one at a time, so each timeout adds 15 s to the batch and every other endpoint in it waits.
> > A production relay delivers concurrently with a global bound, caps in-flight requests per endpoint, and uses the per-endpoint GCRA limiter and failure history to demote a failing endpoint.
> > It should also stop spending attempts early on endpoints that have failed continuously, notify the customer by another channel, and disable the endpoint after a long run of failures, as the spec recommends.
> > The trade-off is that concurrency reorders events and raises the importance of idempotent receivers.
> >
> > Follow-up: How would you keep one tenant with 10 000 failing endpoints from starving everyone else's claim batch?

> [!question] L7: If your receiver dedupes `webhook-id` for 5 minutes and your sender retries for 75 hours, is delivery exactly-once and what do you change?
>
> > [!success]- Answer
> > It is not exactly-once: the transport is at-least-once, and a retry arriving after the dedupe entry expires is processed again.
> > The spec's example of keeping ids for five minutes is shorter than its own retry schedule, which leaves that window open.
> > Keep ids for at least the retry horizon in durable storage, or make the handler idempotent on a business key so reprocessing is harmless.
> > Add a `2xx` only after the effect and the dedupe record commit together, an inbox pattern.
> >
> > Follow-up: What happens if the receiver records the id first and crashes before applying the effect?

> [!question] L7: Should the relay's span be a child of the producer span or only link to it, and what does each choice break?
>
> > [!success]- Answer
> > OpenTelemetry's messaging conventions use links by default because a span has one parent, which fails for batches and for consumption inside another ambient context.
> > They allow the creation context as the parent exclusively for single-message processing, which gives a clean tree in a trace viewer.
> > The lab uses both: the parent for the one-row-per-process-span case, and a link so the relationship is explicit.
> > A relay that processes many rows in one span must use links only, and parenting would attach unrelated rows to one request's trace.
> >
> > Follow-up: How does the unsampled flag in the stored `traceparent` change what the relay exports?

> [!question] L7: When would you add RFC 9421 on top of Standard Webhooks, and what does it cost?
>
> > [!success]- Answer
> > Add it when a counterparty or gateway already verifies RFC 9421 or you need the signature to bind the method, authority, and path, which Standard Webhooks does not cover.
> > It costs a second verification path with real pitfalls: the verifier must reuse the received `Signature-Input` text, combine repeated headers, use the raw path, recompute `Content-Digest`, and take the algorithm from trusted key configuration.
> > Intermediaries that rewrite `Host` or the path break it by design.
> > Without a specific need, one scheme with a good library is safer.
> >
> > Follow-up: Which covered component would you drop first if an intermediary rewrites it, and what do you lose?

## Related

Prerequisites: [[Project-4-Zero-Trust-OAuth-2-1-DPoP-and-Tenant-Isolated-Resource-Server]]

Next: [[Project-6-Contract-First-Governance-CI-Pipeline-Linter-Breaking-Diff-and-Schemathesis-Harness]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/08-Microservices-and-Messaging]], [[Transactional-Outbox-Pattern-Solving-Dual-Writes-Between-DB-and-Events]], [[Optimistic-vs-Pessimistic-Locking-Version-ID-Col-and-FOR-UPDATE-SKIP-LOCKED]], [[Webhook-Sender-Architecture-Standard-Webhooks-Signatures-and-Fan-Out]], [[Webhook-Consumer-Engineering-Signature-Verification-Replay-Windows-and-Idempotency]], [[GCRA-Generic-Cell-Rate-Algorithm-and-Atomic-Redis-Valkey-Lua-Limiters]], [[Preventing-SSRF-API7-2023-DNS-Pinning-and-Private-CIDR-Socket-Guards]], [[Distributed-Tracing-W3C-Trace-Context-and-Baggage-Propagation]], [[Trace-Sampling-Strategies-Head-Based-vs-Tail-Based-Sampling]], [[Retries-Exponential-Backoff-Full-vs-Decorrelated-Jitter-and-Stamina]], [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]], [[Circuit-Breakers-State-Machines-Half-Open-Probing-and-When-Not-to-Use-Them]], [[Idempotent-Event-Consumers-Inbox-Pattern-and-Poison-Message-DLQs]], [[Structured-Log-Redaction-and-Preventing-PII-and-Token-Leaks]], [[Improper-Inventory-Management-API9-2023-and-Unsafe-Consumption-of-APIs-API10-2023]]

- Lab: `labs/tests/f26_capstone_projects/test_project_5_transactional_outbox_and_signed_webhook_delivery_engine_with_opentelemetry.py`

## Further reading

- Standard Webhooks 1.0.0 specification (https://raw.githubusercontent.com/standard-webhooks/standard-webhooks/main/spec/standard-webhooks.md): the signature scheme, `v2a`, headers, retry schedule, status handling, and SSRF guidance this engine implements, including the test vector the lab reproduces.
- RFC 9421, HTTP Message Signatures (https://www.rfc-editor.org/rfc/rfc9421.html): the signature base, the verifier algorithm, the security considerations, and the Appendix B vectors used as oracles.
- RFC 9530, Digest Fields (https://www.rfc-editor.org/rfc/rfc9530.html): the `Content-Digest` Dictionary (Section 2) and why a signature over a digest should also cover representation metadata (Section 6.3); the recompute rule itself is RFC 9421 Section 7.2.8.
- RFC 8032, Edwards-Curve Digital Signature Algorithm (https://www.rfc-editor.org/rfc/rfc8032.html): Ed25519 signing and verification, and why the signatures are deterministic.
- RFC 9110, HTTP Semantics (https://www.rfc-editor.org/rfc/rfc9110.html): `Retry-After` (Section 10.2.3) and the status codes the engine classifies.
- RFC 6585 (https://www.rfc-editor.org/rfc/rfc6585.html): `429 Too Many Requests` (Section 4).
- W3C Trace Context (https://www.w3.org/TR/trace-context/) and Level 2 (https://www.w3.org/TR/trace-context-2/): `traceparent`, `tracestate`, the sampled flag, the random-trace-id flag, and the privacy and denial-of-service sections.
- OpenTelemetry messaging semantic conventions (https://opentelemetry.io/docs/specs/semconv/messaging/messaging-spans/): message creation context, span kinds, and links versus parents.
- PostgreSQL `SELECT` documentation, "The Locking Clause" (https://www.postgresql.org/docs/current/sql-select.html): `SKIP LOCKED` semantics and `LIMIT` interaction.
- SQLite `RETURNING` and transaction documentation (https://www.sqlite.org/lang_returning.html, https://www.sqlite.org/lang_transaction.html): the claim statement and `BEGIN IMMEDIATE`.
- IANA IPv4 and IPv6 Special-Purpose Address Registries (https://www.iana.org/assignments/iana-ipv4-special-registry/iana-ipv4-special-registry-1.csv, https://www.iana.org/assignments/iana-ipv6-special-registry/iana-ipv6-special-registry-1.csv): the source of the SSRF block table.
- IANA IPv4 and IPv6 Address Space registries (https://www.iana.org/assignments/ipv4-address-space/ipv4-address-space.csv, https://www.iana.org/assignments/ipv6-address-space/ipv6-address-space-1.csv): where the multicast blocks `224/8` to `239/8` and `ff00::/8` are registered.
- CVE-2024-4032 (https://cveawg.mitre.org/api/cve/CVE-2024-4032) and CVE-2021-22214 (https://cveawg.mitre.org/api/cve/CVE-2021-22214): the `ipaddress` classification errors, and a webhook-related SSRF in GitLab when requests to the internal network for webhooks are enabled.
- Stripe and GitHub webhook documentation (https://docs.stripe.com/webhooks, https://docs.github.com/en/webhooks/using-webhooks/best-practices-for-using-webhooks): production retry horizons, the 5-minute default tolerance, and the 10-second response deadline.
