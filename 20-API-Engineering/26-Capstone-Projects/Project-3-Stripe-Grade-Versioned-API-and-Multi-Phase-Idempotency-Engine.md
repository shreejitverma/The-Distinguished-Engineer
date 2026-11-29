---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.ietf.org/archive/id/draft-ietf-httpapi-idempotency-key-header-08.txt"
  - "https://www.ietf.org/archive/id/draft-ietf-httpapi-idempotency-key-header-09.txt"
  - "https://www.rfc-editor.org/rfc/rfc9745.txt"
  - "https://www.rfc-editor.org/rfc/rfc8594.txt"
  - "https://www.rfc-editor.org/rfc/rfc9651.txt"
  - "https://www.rfc-editor.org/rfc/rfc9457.txt"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://www.rfc-editor.org/rfc/rfc9113.txt"
  - "https://www.rfc-editor.org/rfc/rfc9114.txt"
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://docs.stripe.com/api/idempotent_requests"
  - "https://docs.stripe.com/api/versioning"
  - "https://docs.stripe.com/error-low-level"
  - "https://docs.stripe.com/api/errors"
  - "https://stripe.com/blog/api-versioning"
  - "https://brandur.org/idempotency-keys"
  - "https://raw.githubusercontent.com/zmievsa/cadwyn/main/docs/concepts/version_changes.md"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://pypi.org/pypi/cadwyn/json"
  - "https://github.com/encode/starlette/blob/1.10.0/starlette/middleware/errors.py"
  - "https://github.com/encode/httpx/blob/0.28.1/httpx/_transports/asgi.py"
---

# Project 3: Build a Stripe-Style Date-Versioned API Transformation Engine and Multi-Phase Idempotency-Key Middleware (draft-08) with Deprecation (RFC 9745) and Sunset (RFC 8594)

> [!summary] Claim
> Three pure-ASGI layers around one head-schema handler give you dated API versions, safe retries of `POST`, and honest retirement signals, but only if the layers sit in the right order: retirement headers outside, idempotency in the middle, version migration inside.

Part of [Capstone Projects](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: the handler speaks only the newest schema; a `VersionLayer` upgrades each request to head and downgrades each response to the caller's dated version, an `IdempotencyLayer` reserves `(account, key)` atomically and stores the finished response, and a `RetirementLayer` stamps `Deprecation`, `Sunset`, and `Link` from the current schedule.
- Contract rule: a key bound to a different request fingerprint is `422 Unprocessable Content`, a key whose first request is still running is `409 Conflict`, a missing key is `400 Bad Request` (draft-ietf-httpapi-idempotency-key-header-08 Section 2.6 and Section 2.7), and, by this lab's own policy, a malformed key is also `400` and a completed key replays the stored bytes with Stripe's `Idempotent-Replayed: true`.
- Trap: anything stored in a replayable response is frozen for the key's lifetime, so the retirement schedule must be added outside the store, and a failure that happened before any side effect must be abandoned, not stored.
- Portability fact: the lab ran on CPython 3.14.6 only (51 tests passed); every layer is plain ASGI 3.0 and the store is atomic only because one event loop never yields between check and set, so a shared store needs a conditional write.
- When not to use it: a naturally idempotent `PUT` or `DELETE` needs no key, a single-schema internal API needs no version walk, and an API with one integrator should negotiate a breaking change instead of building a transformation chain.

## Mental model

```mermaid
sequenceDiagram
    participant C as Client
    participant R as RetirementLayer
    participant I as IdempotencyLayer
    participant V as VersionLayer
    participant H as Handler (head schema)
    C->>R: POST /v1/payments<br/>Idempotency-Key, Api-Version: 2024-01-15
    R->>I: pass through
    I->>I: fingerprint, reserve (account, key)
    alt key unseen or lease expired
        I->>V: replay buffered body
        V->>V: resolve version, upgrade request to head
        V->>H: head-shaped JSON
        H-->>V: head-shaped JSON (checkpoints written)
        V-->>I: downgraded to 2024-01-15, Api-Version echoed
        I->>I: store response, complete record
    else key completed
        I-->>R: stored bytes + Idempotent-Replayed: true
    else lease held
        I-->>R: 409 problem+json
    else fingerprint differs
        I-->>R: 422 problem+json
    end
    R-->>C: add Deprecation, Sunset, Link from the version echoed in the response
```

The request travels inward through three layers and the response travels back out the same way.
The idempotency layer fingerprints the bytes the client actually sent, in the client's own version, so a retry is recognized before any migration runs.
The version layer is where the client's dialect becomes the head schema and back again, and it echoes the version it used in an `Api-Version` response header.
The retirement layer is outermost and reads that echo, which is why a replayed response, a `410 Gone`, and a first response all get the same current schedule, while a `409` or `422` produced before a version was resolved carries none.

## How it works

### The four dated versions

The lab models one resource, `payment`, over four dated versions (`2024-01-15`, `2024-06-01`, `2024-09-30`, `2025-03-20`) with three change modules.
The registry, the `Account` pin, and `select_version` come from the earlier [[Stripe-Date-Based-Versioning-and-Version-Change-Gates]] lab (`api_labs.f07_versioning_evolution_and_api_guidelines.date_versioning`); this project adds the three changes and the composition.

| Version | Change module | Head shape | Older shape | Direction |
|---|---|---|---|---|
| `2024-06-01` | `nest_amount` | `amount: {value, currency}` | `amount: 1999`, top-level `currency` | request upgrade and response downgrade, lossless |
| `2024-09-30` | `rename_source_to_payment_method` | `payment_method` | `source` | request upgrade and response downgrade, lossless |
| `2025-03-20` | `widen_status` | `status` may be `requires_action` | `requires_action` is shown as `pending` | response downgrade only, lossy |

Stripe's own description of the mechanism is a master list of dated version change modules applied "backwards from the current API version and in order", with a target version taken from the `Stripe-Version` header, the OAuth application version, or the account's pinned version (stripe.com/blog/api-versioning, "Versioning under the hood").
That blog's code shows only response transformations (its one line on requests, "Requests are processed by version change modules before returning a response", is a diagram caption with no request-side example).
The request direction is the part Cadwyn documents explicitly: the business logic "never receives requests from the previous versions", so a rename change must also say how to convert the request body to the next version (Cadwyn docs/concepts/version_changes.md, "Data migrations", read from the `main` branch; PyPI lists Cadwyn 9.1.0, as of 2026-11).
This lab implements both directions by walking the list in opposite orders.

- Response downgrade walks newest to oldest and stops when it reaches the caller's version, applying each change's `downgrade_response` to every nested object whose `object` field equals the change's resource.
- Request upgrade walks oldest to newest, skipping every entry at or below the caller's version, and applies each change's `upgrade_request` to the top-level parameters.
- The walk over nested `object` fields is why a `402` problem document carrying an embedded `payment` is downgraded too (`test_error_body_embeds_a_downgraded_resource`).
- `widen_status` has no `upgrade_request` because `status` is never a request parameter; a lossy downgrade is legal exactly because the information only flows outward, and the cost is that a `v3` client cannot tell `pending` from `requires_action`.

The four wire shapes of the same payment, as asserted by `test_downgrade_renders_each_dated_shape`:

```text
2024-01-15  {"amount": 1999, "currency": "usd", "source": "pm_card", "status": "succeeded", ...}
2024-06-01  {"amount": {"value": 1999, "currency": "usd"}, "source": "pm_card", ...}
2024-09-30  {"amount": {"value": 1999, "currency": "usd"}, "payment_method": "pm_card", ...}
2025-03-20  same as 2024-09-30; status may also be "requires_action"
```

### Version selection

`select_version` accepts at most one `Api-Version` field line, then falls back to the OAuth application's version, then to the account pin; the first request of an account pins it to the newest version (Stripe's blog states the same pin-on-first-request rule).
The lab's header is `Api-Version`, the analog of Stripe's `Stripe-Version` (docs.stripe.com/api/versioning).
Stripe's current scheme, as of 2026-11, is a monthly release with no breaking changes and a twice-yearly major release that starts with a breaking version, beginning with `2024-09-30.acacia`; the docs page showed `2026-11-18.endive` as the current version (docs.stripe.com/api/versioning).
Every response carries `Api-Version: <resolved>` and `Vary: Api-Version` (RFC 9110 Section 12.5.5: `Vary` lists the request fields that influenced selection of the representation).
The `Vary` value is correct for the header path; for the pinned path the selecting input is the authenticated account, which a shared cache cannot see, so `Cache-Control: private` is the right companion on authenticated responses.
The lab does not set it.

### The idempotency request contract

The header is an Item Structured Field whose value MUST be a String (draft-08 Section 2.1), so on the wire the key is quoted: `Idempotency-Key: "8e03978e-40d5-43e8-bc93-6894a57f9324"`.
`IdempotencyLayer._parse_key` combines all field lines with `, ` (RFC 9110 Section 5.3), parses the result as one Item (RFC 9651 Section 4.2, which requires that leftover input fail parsing), and requires a `str` of 1 to 255 characters.
Consequences, each a test case in `test_malformed_key_is_400_invalid`:

- `abc` is an sf-token and `123` is an sf-integer, so both are rejected with `400`; a client that forgets the quotes is told immediately instead of silently running without protection.
- Two `Idempotency-Key` lines become `"a", "b"`, which leaves trailing input and fails; RFC 9651 Section 4.2 then says the field is either ignored or the message is malformed, and a required key that is ignored is a missing key, which is also `400`.
- 255 is Stripe's documented maximum (docs.stripe.com/api/idempotent_requests, as of 2026-11), and RFC 9651 Section 3.3.3 obliges parsers to support at least 1024 characters, so the cap is a policy choice and not a parser limit.
- Parameters on the Item (`"k";x=1`) parse and `_parse_key` returns only the value, so they do not take part in key identity; no test covers this, and a stricter server would reject them.

The request fingerprint is a SHA-256 over five length-prefixed parts: method, path, raw query bytes, the raw `Api-Version` field lines joined with `, `, and the body.
For a content type containing `json` the body is re-serialized with sorted keys and compact separators first (`canonical_fingerprint`), so a retry whose client re-spaced or re-ordered its keys is the same request (`test_respaced_and_reordered_json_is_the_same_request`).
Draft-08 Section 2.4 only says a fingerprint MAY be used and MAY be a checksum of the whole payload or of selected elements, a field value match over all or selected fields, or a request digest or signature; everything above is this lab's choice.
Two design points follow from putting the layer where it is:

- The version header is in the fingerprint, so the same key and body at a different `Api-Version` is `422`, because the same bytes mean different things in different dialects (`test_same_key_and_body_at_another_api_version_is_a_different_request`).
- The account's pinned version is deliberately not in the fingerprint; the client's bytes are, so an upgrade of the pin between two retries still hits the same record, and the replay is the original version's bytes (`test_replay_returns_the_original_version_even_after_the_account_upgrades`).

### Reservation, lease, fencing

`IdempotencyStore.reserve` is the whole decision, and it is synchronous so that on a single event loop the lookup and the insert cannot interleave.

Excerpt, dedented from the method in `versioned_idempotent_api.py`, otherwise verbatim:

```python
def reserve(self, scope: str, key: str, fingerprint: str) -> Reservation:
    now = self._clock()
    record = self._records.get((scope, key))
    if record is not None and now >= record.expires_at:
        record = None
    if record is None:
        record = Record(scope, key, fingerprint, 1, now + self._lease, now + self._ttl)
        self._records[(scope, key)] = record
        return Acquired(record, 1, resumed=False)
    if record.fingerprint != fingerprint:
        return Mismatch()
    if record.response is not None:
        return Replay(record.response)
    if now < record.lease_expires:
        return InFlight()
    record.epoch += 1
    record.lease_expires = now + self._lease
    return Acquired(record, record.epoch, resumed=True)
```

The order of the checks is a contract.
Expiry comes first, so a pruned key starts a new request (Stripe: "We generate a new request if a key is reused after the original is pruned", docs.stripe.com/api/idempotent_requests).
The fingerprint comes before the replay and before the in-flight check, so a different payload never receives the original result, which is the rule draft-09 states outright ("does not return the result of the original request", draft-09 Section 2.4).
A completed record replays.
A started record with a live lease is `409`.
A started record with an expired lease is taken over: `epoch` increases by one and the new worker owns the key.

Every later write goes through `_own(record, epoch)`, which raises `FencedError` when the record is no longer the stored one, the epoch differs, or the record is already completed.
That is a fencing token in the sense of the lease-and-fence pattern: a worker that stalled past its lease, then wakes up, cannot overwrite the successor's checkpoints or response (`test_a_taken_over_worker_is_fenced_out`).
Brandur's Postgres design reaches the same shape with a `locked_at` column, a lock timeout, and a `(user_id, idempotency_key)` unique index, and it also returns `409` when the stored parameters differ (brandur.org/idempotency-keys); the lab's `422` for a mismatch follows draft-08 Section 2.7 instead.

### Recovery points

Brandur's framing is that an API request is a sequence of atomic phases separated by foreign state mutations, and that a named recovery point written after each phase lets a retry "jump back to the point in the lifecycle just before the last attempt failed" (brandur.org/idempotency-keys, "Recovery points").
The lab keeps the same idea in `Record.checkpoints`, a name-to-value map that survives a lease release.
The handler's three recovery points are the payment id, the processor's charge id, and the finished response.

Excerpt, dedented from `create_payment` in `build_engine`, otherwise verbatim:

```python
payment_id = context.recall("payment_id") if context else None
if payment_id is None:
    payment_id = f"pay_{len(payments) + 1}"
    if context:
        context.checkpoint("payment_id", payment_id)  # recovery point 1
charge_id = context.recall("charge_id") if context else None
if charge_id is None:
    charge_id = await gateway.charge(downstream_key(scope_id, key, "charge"), method)
    faults.hit("after_gateway_call")  # the processor saw the charge; we did not record it
    if charge_id is not None and context:
        context.checkpoint("charge_id", charge_id)  # recovery point 2
faults.hit("after_checkpoint")
```

The two crash windows are different problems.

- Crash after the processor call but before the checkpoint: the retry cannot know the charge happened, so it calls the processor again with the same downstream key, derived deterministically from `(account, key, step)` with a UUIDv5; the processor deduplicates, so the call count is 2 and the charge count stays 1 (`test_crash_before_checkpoint_repeats_the_call_with_the_same_downstream_key`).
- Crash after the checkpoint: the retry reads `charge_id` back and never calls the processor, so the call count stays 1 (`test_crash_after_checkpoint_resumes_without_calling_the_gateway_again`).

The first window is only safe because the foreign system is itself idempotent on a key we control.
Brandur's article has a separate section on non-idempotent foreign state mutations under "Complications"; this note does not rely on its content, and the lab has no such case.

### What is stored, what is released

The default is safe: once a request reached the handler, whatever the application returns is stored, including a `402` decline and a `5xx` the handler chose to return.
Stripe's v1 behavior is the same: it saves the status code and body of the first request "including 500 errors", and saves results "only after the execution of an endpoint begins", so a request that failed validation or hit a concurrent conflict is not saved and can be retried (docs.stripe.com/api/idempotent_requests, as of 2026-11; Stripe describes API v2 as retrying failed work to completion instead).
The lab mirrors the boundary with `IdempotencyContext.abandon()`:

- The version layer calls it for an unknown version, malformed JSON, a body over the cap, and a retired version, so none of those occupy a key (`test_unknown_version_is_not_stored_so_the_key_stays_usable`).
- The handler calls it for a validation failure that happened before any side effect (`test_handler_validation_failure_is_abandoned_not_stored`).
- A handler that forgets to call it fails safe: its `400` is stored and the client must use a new key, which is irritating but never duplicates a side effect.
  The opposite default, storing nothing unless the handler opts in, would duplicate a charge the first time someone forgot.

Two failure shapes are treated differently on purpose.
An `Exception` escaping the handler is a crash the middleware can see: the lease is released immediately, the checkpoints are kept, and the client gets an uncached `500` problem document, so the retry resumes at once.
Starlette's `ServerErrorMiddleware` sends its own `500` and then re-raises (starlette 1.10.0 starlette/middleware/errors.py, `ServerErrorMiddleware.__call__`: "We always continue to raise the exception"), so the layer sees the exception even though Starlette's `500` already sits in the version layer's capture buffer, which is never forwarded.
A `BaseException`, in practice task cancellation, is a crash the middleware cannot see: nothing releases the lease, and a retry gets `409` until the lease expires, exactly as after a process kill (`test_killed_request_holds_the_lease_until_it_expires_then_resumes`).

### Retirement headers

`RetirementPolicy` (reused from the earlier [[Deprecation-Header-RFC-9745-and-Sunset-Header-RFC-8594]] lab) validates the schedule and renders the three fields.

- `Deprecation` is an Item Structured Field whose value MUST be a Date (RFC 9745 Section 2.1; RFC 9651 Section 3.3.7), written `@` plus seconds since the epoch: `Deprecation: @1743465600` for `2025-04-01T00:00:00Z`.
- `Sunset` is an HTTP-date (RFC 8594 Section 3), which RFC 9110 Section 5.6.7 requires senders to write as IMF-fixdate: `Sunset: Thu, 01 Jan 2026 00:00:00 GMT`.
- RFC 9745 Section 4 says the `Sunset` timestamp MUST NOT be earlier than the `Deprecation` timestamp, and the policy constructor refuses such a schedule (`test_every_policy_sunsets_no_earlier_than_it_deprecates`).
- `Link` carries `rel="deprecation"` (registered by RFC 9745 Section 6.2) and `rel="sunset"` (RFC 8594 Section 6) targets.
- The act of deprecation changes no behavior (RFC 9745 Section 5), so the response body and status are untouched; `Sunset` is the promise that the resource "is expected to become unresponsive", after which interactions may produce 4xx or 3xx responses or no response at all (RFC 8594 Section 3).
- The lab turns that promise into behavior: at or after the policy's `sunset_at`, the version layer answers `410 Gone` (RFC 9110 Section 15.5.11) with the same headers, and does not store it (`test_past_sunset_the_version_is_410_with_headers_and_not_stored`).
  Graduated brownouts, per-client telemetry, and the migration funnel are the subject of [[Brownout-Schedules-Per-Client-Usage-Telemetry-and-Safe-Sunsetting]].

Because the layer is outermost it never writes into the store.
The replayed bytes are 24 hours old at worst; the schedule on them is not (`test_replay_gets_the_current_schedule_not_the_one_stored_with_the_body`).

### Layer order

| Order, outermost first | Fingerprint covers | Replay shape | Cost |
|---|---|---|---|
| Retirement, Idempotency, Version (the lab) | client bytes in the client's dialect | stored bytes in the original dialect, whatever the pin is now | stores one body per attempt in the client's version; a version-header change is a mismatch |
| Retirement, Version, Idempotency | head-shaped body after upgrade | head-shaped, downgraded at replay time to the current version | two clients on different versions can share a key; replay reflects today's pin, not the original response |
| Idempotency, Retirement, Version | as the lab | stored bytes include `Deprecation` and `Sunset` | the stored schedule goes stale |

Stripe does not publish which of these orders it uses, so this note claims none for Stripe.
The versioning blog mentions an idempotency key only as a field inside a migrated `Event` object, and the Stripe idempotency and error pages describe the observable contract (a stored first result, a parameter comparison, an error type) and not the layer order (stripe.com/blog/api-versioning, docs.stripe.com/api/idempotent_requests, docs.stripe.com/error-low-level, docs.stripe.com/api/errors, all re-read on 2026-11-28).
The lab's order was chosen because the contract in Section 2.6 of draft-08 is about answering a retry "consistent with the request being completed according to the user's intent", and the intent was expressed in one dialect.

### What draft-08 says, and where the drafts moved

| Draft-08 text | Section | Lab behavior |
|---|---|---|
| Item Structured Header Field, value MUST be a String | 2.1 | quoted key, `400` otherwise |
| key MUST NOT be reused with a different payload; UUID RECOMMENDED | 2.2 | fingerprint compare, `422` |
| key expiry is the resource's choice; it SHOULD publish the policy | 2.3 | 24-hour TTL, the lab constant `KEY_TTL` |
| fingerprint MAY be used | 2.4 | always used |
| resources MUST publish an idempotency specification | 2.5.2 | this note |
| first request processed normally; retry after completion returns a consistent response; concurrent retry gets a conflict | 2.6 | `Acquired`, `Replay`, `InFlight` |
| missing key `400`, payload reuse `422`, concurrent `409`, as RFC 9457 problems or `Link` with `rel="describedby"` | 2.7 | `application/problem+json` bodies |
| low-entropy keys leak other clients' cache entries; use a composite lookup key | 5 | `(account, key)` scope |

Draft-09, posted 2026-11-21, changes the text this lab depends on in three places: key equality is exact value match unless the resource says otherwise, the documentation requirement drops from MUST to SHOULD, and a fingerprint mismatch must fail as in Section 2.7 without returning the original result, while a resource that does not fingerprint treats a reused key as a duplicate (draft-09 Section 2.2, Section 2.4, Section 2.5.2, Appendix A).
The title of this note pins draft-08 and the lab behavior is compatible with both.
Neither draft defines a replay marker header, a lease, a retention period, a maximum key length, or a status for a stuck request; all of those are implementation policy, and `Idempotent-Replayed: true` is Stripe's header (docs.stripe.com/error-low-level, "Sending idempotency keys").
Both drafts are works in progress and expire (draft-08 on 25 April 2027, draft-09 on 25 May 2027), which is why the contract rule is stated against the draft-08 sections the lab was built from and dated `(as of 2026-11)`.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Dated versions, change modules in the lab | 4, 3 | `build_registry` in the [implementation](../labs/src/api_labs/f26_capstone_projects/versioned_idempotent_api.py) |
| Key length | 1 to 255 characters in the lab | Stripe documents "up to 255 characters" (docs.stripe.com/api/idempotent_requests, as of 2026-11); Brandur's schema uses a `CHECK` of 100 |
| Minimum string a parser must support | 1024 characters | RFC 9651 Section 3.3.3 |
| Key retention | 24 hours in the lab; Stripe keeps API v1 keys at least 24 hours and may remove them after, and API v2 uses a 30-day window | docs.stripe.com/error-low-level, "POST requests" and the API v2 note at the top, as of 2026-11 |
| Brandur's reaper threshold suggestion | about 72 hours | brandur.org/idempotency-keys, "The reaper" |
| Lease | 30 seconds | lab constant `LEASE`, not from a source; it must exceed the handler's worst case |
| Request body cap | 1 MiB (`1 << 20`) | lab constant `MAX_BODY_BYTES`; `413` above it |
| `sf-integer` range | -999,999,999,999,999 to 999,999,999,999,999 | RFC 9651 Section 3.3.1 |
| `sf-date` range | -62,135,596,800 to 253,402,214,400 seconds | RFC 9651 Section 3.3.7 |
| RFC 9745 example epoch | `@1688169599` is 2023-06-30T23:59:59Z | `test_rfc_9745_examples_epoch_and_the_utc_zone_name_in_its_sunset_example` |
| Stripe's breaking-change cadence | monthly non-breaking releases, a breaking major twice a year, since `2024-09-30.acacia` | docs.stripe.com/api/versioning, as of 2026-11 |
| Stripe's pre-2024 history | "almost a hundred backwards-incompatible upgrades over the past six years" | stripe.com/blog/api-versioning, by Brandur Leach, published 2017-08-05 |
| Lab test count and wall time | 51 passed in 0.60 s | `uv run --frozen pytest tests/f26_capstone_projects/test_project_3_stripe_grade_versioned_api_and_multi_phase_idempotency_engine.py -q` from `labs/` on macOS 27.3 arm64 (`uname -r` 27.3.0), CPython 3.14.6, pytest 9.2.0, one run on 2026-11-28 by the fact-checker |

Complexity: a response downgrade is O(c x n) for c change modules newer than the caller's version and n nodes in the body, because each module walks the whole tree; the request upgrade is O(c x k) over the top-level parameters.
No benchmark was run for this note, so no latency figure is claimed.

## Portability

| Axis | Result | Proof |
|---|---|---|
| CPython 3.14.6 (the workspace interpreter), macOS-27.3-arm64 | 51 passed | one pytest run; output in the worked example |
| CPython 3.12.16, 3.13.18, 3.14.10, 3.15.2, 3.15.2t | not run | the matrix leg was paused by the user on 2026-11-11; nothing is claimed for these |
| Minimum interpreter | `requires-python >=3.12,<3.16` | `labs/pyproject.toml`; the code uses `type` aliases (PEP 695, 3.12) and `enum.StrEnum` |
| Free-threaded 3.15.2t | not run; the store is not thread-safe | `reserve` is atomic only because the event loop does not yield inside it; with several threads each `reserve` needs a lock or, in a shared store, a conditional write: reasoned, not tested |
| Starlette 1.10.0, httpx 0.28.1 | the pinned releases ran | `ServerErrorMiddleware` re-raises (starlette/middleware/errors.py); `ASGITransport` lower-cases header names (httpx 0.28.1 httpx/_transports/asgi.py, `handle_async_request`); the layers fold case themselves through `header_values` |
| Uvicorn, Hypercorn, Granian | not run, nothing claimed | the layers use only `scope`, `receive`, `send` of ASGI 3.0, and the lab never opened a socket; the ASGI HTTP spec obliges a server to preserve duplicate header lines in order and says names "should be lowercased, but it is not required", which is why the layers fold case (asgi.readthedocs.io/en/latest/specs/www.html, HTTP connection scope, `headers`); whether each server complies is not tested here |
| HTTP/1.1, HTTP/2, HTTP/3 | only HTTP/1.1 scope exercised | the in-process transport synthesizes an HTTP/1.1 scope (`"http_version": "1.1"` in the transport); an intermediary MAY combine same-name field lines with `, ` (RFC 9110 Section 5.3) or keep them separate, HTTP/2 and HTTP/3 lowercase names and keep the same field semantics (RFC 9113 Section 8.2, RFC 9114 Section 4.2), and RFC 9113 Section 8.2.3 singles out `Cookie` as the one field it lets be split and re-joined with `; `; `_parse_key` joins all lines with `, `, so a merged `"a", "b"` and two separate lines reach the parser as the same string and both get `400` (the test sends two lines; the merged form is the same string by construction) |
| Persistence | in memory only | a crash of the whole process loses the store; a durable store needs the conditional writes named in the `IdempotencyStore` docstring |

## Worked example

The [implementation](../labs/src/api_labs/f26_capstone_projects/versioned_idempotent_api.py) is about 870 lines including docstrings; the [test](../labs/tests/f26_capstone_projects/test_project_3_stripe_grade_versioned_api_and_multi_phase_idempotency_engine.py) has 51 cases.
The excerpts below are simplified excerpts of the real files, with the verbatim statements kept and the surrounding plumbing elided.

Simplified excerpt: the three change modules and the registry.

```python
NEST_AMOUNT = VersionChange(
    name="nest_amount",
    resource="payment",
    downgrade_response=_flatten_amount,
    upgrade_request=_nest_amount,
    ...
)
RENAME_SOURCE = VersionChange(
    name="rename_source_to_payment_method",
    resource="payment",
    downgrade_response=lambda obj: _rename(obj, "payment_method", "source"),
    upgrade_request=lambda params: _rename(params, "source", "payment_method"),
    ...
)
WIDEN_STATUS = VersionChange(name="widen_status", resource="payment",
                             downgrade_response=_narrow_status, ...)

def build_registry() -> VersionRegistry:
    return VersionRegistry([(VERSIONS[0], []), (VERSIONS[1], [NEST_AMOUNT]),
                            (VERSIONS[2], [RENAME_SOURCE]), (VERSIONS[3], [WIDEN_STATUS])])
```

Simplified excerpt: the execute path of the idempotency layer, which carries the crash and fencing policy.

```python
try:
    await self.app(inner_scope, replay_receive(body, receive), capturing(captured))
except Exception:
    self._safely(self.store.unlock, won)       # free the lease, keep the recovery points
    await send_stored(send, problem(500, "Internal error", "The request crashed.", "internal"))
    return
# A BaseException (task cancellation) is a crash we cannot see: the lease stays held.
response = StoredResponse(captured.status, tuple(captured.headers), captured.body)
try:
    if context.abandoned:
        self.store.discard(won.record, won.epoch)
    else:
        self.store.complete(won.record, won.epoch, response)
except FencedError:
    await send_stored(send, problem(409, "Lease lost", "Another worker took over this key.", "lease-lost"))
    return
await send_stored(send, response)
```

The store completes the record before the response is sent, so a client that never reads the response still finds a finished record on retry.

Simplified excerpt: the exact retirement assertions from the test, which are the only wire values this note quotes as proven.

```python
assert response.headers["deprecation"] == "@1743465600"
assert response.headers["sunset"] == "Thu, 01 Jan 2026 00:00:00 GMT"
assert response.headers["link"] == (
    '<https://api.example.test/docs/deprecation>; rel="deprecation"; type="text/html", '
    '<https://api.example.test/docs/sunset>; rel="sunset"; type="text/html"'
)
```

Run from `labs/`:

```sh
uv run --frozen pytest tests/f26_capstone_projects/test_project_3_stripe_grade_versioned_api_and_multi_phase_idempotency_engine.py -q
```

Captured output (CPython 3.14.6, macOS-27.3-arm64, pytest 9.2.0, one run by the fact-checker on 2026-11-28, which includes the renamed `test_in_flight_409_carries_no_retirement_headers_because_no_version_resolved`):

```text
...................................................                      [100%]
51 passed in 0.60s
```

Mutation checks were not run (lab checks were paused by the user on 2026-11-11), so the claim that each test can fail rests on reading the assertions, not on a demonstrated failure.

## Pitfalls

> [!warning] The RFC 9745 `Sunset` example is not a valid `Sunset`
> Trigger: copying `Sunset: Sun, 30 Jun 2024 23:59:59 UTC` from RFC 9745 Section 4.
> Symptom: a strict client parser, following RFC 9110 Section 5.6.7 (senders MUST use IMF-fixdate, whose zone is the literal `GMT`), rejects the value and sees no sunset.
> Fix: emit `GMT`; the lab's parser refuses the `UTC` form and the test pins that (`test_rfc_9745_examples_epoch_and_the_utc_zone_name_in_its_sunset_example`).
> The same example does confirm the epoch: `@1688169599` is 2023-06-30T23:59:59Z.

> [!warning] Freezing the schedule into the replay
> Trigger: running the retirement layer inside the idempotency layer, or storing response headers wholesale.
> Symptom: for up to the key's lifetime, replays advertise a `Sunset` date you have since moved, while fresh responses advertise the new one.
> Fix: add `Deprecation`, `Sunset`, and `Link` on the way out of the store, and store only headers that describe the representation.

> [!warning] A lease shorter than the handler
> Trigger: a 30-second lease and a handler that waits 45 seconds on a processor.
> Symptom: a retry takes over at second 30, the original finishes at 45, and without fencing both complete the key and the processor is called twice.
> Fix: renew the lease while working or set it above the worst-case handler time, keep the epoch check on every write, and make every foreign call idempotent on a derived key; the lab has no heartbeat, which is a known gap.

> [!warning] Storing a failure that executed nothing
> Trigger: caching a validation `400` under the key.
> Symptom: the client fixes the typo, retries with the same key, and gets the old `400` replayed, or `422` if the corrected body differs.
> Fix: release the reservation for failures before any side effect, as Stripe does for validation failures and concurrent conflicts (docs.stripe.com/api/idempotent_requests); keep storing anything that follows a side effect, including declines and the handler's own `5xx`.

> [!warning] Three different statuses for the same misuse
> Trigger: reading the three sources side by side.
> Symptom: draft-08 Section 2.7 says `422` for a reused key with a different payload, Brandur's reference code returns `409` for mismatched parameters and for an in-progress request, and Stripe's status table lists `409` as "The request conflicts with another request, potentially due to using the same idempotent key" (docs.stripe.com/error-low-level).
> Fix: pick one, publish it (draft-08 Section 2.5.2 says a resource MUST, draft-09 SHOULD), and do not let a client library branch on the status alone; the lab separates the two cases by status and by problem `type`.
> Stripe publishes an error type for the mismatch, not a status: `idempotency_error` "occur[s] when an Idempotency-Key is re-used on a request that does not match the first request's API endpoint and parameters" (docs.stripe.com/api/errors, as of 2026-11), and its status table mentions `409` only as "perhaps due to using the same idempotent key".
> No Stripe page read for this note states the HTTP status of a mismatch, so the note claims none.

> [!warning] Quoting is part of the contract
> Trigger: a client sending `Idempotency-Key: abc123` because every vendor blog shows it unquoted.
> Symptom: under draft-08 Section 2.1 the value is an sf-token, not a String, and a strict server answers `400`; a lenient server works until it meets a client that sends `"a", "b"` through a proxy that merged two lines.
> Fix: document the quoting, accept only the String form, and fail loudly.

> [!warning] Version migration inside a side-effect branch
> Trigger: a change module that cannot be expressed as a transform, so the handler checks `is_applied` in business logic.
> Symptom: Stripe's blog calls these `has_side_effects` modules and says they reduce encapsulation and are avoided; Cadwyn's documentation warns that after 100 such versions the code has 100 extra `if` statements (Cadwyn docs/concepts/version_changes.md, "Warning against side effects").
> Fix: review each proposed change against "can this be a pure transform of one resource", and budget the leaked ones explicitly.

## Security and robustness

Threat model: an authenticated but hostile client, a buggy retrying client, a crashing server, and a stale response replayed to a client that has since moved versions.

- Cross-tenant replay (OWASP API1:2023 Broken Object Level Authorization).
  The record key is `(account_id, key)`; draft-08 Section 5 describes the attack on a global key space: low-entropy keys let an attacker "fetch existing idempotent cache entries, belonging to other clients". `test_keys_are_scoped_to_the_account` shows two accounts using the same key get different payments.
  The scope must come from the authenticated principal, never from a header the client supplies.
- Unauthenticated writes to the store (API4:2023 Unrestricted Resource Consumption).
  The layer passes unauthenticated requests through untouched, so a `401` allocates nothing (`test_unauthenticated_request_creates_no_record`).
  Bounded inputs: 255-character keys, a 1 MiB body, and a 24-hour TTL.
  The lab store never prunes expired records that nobody retries, so a real deployment needs the reaper Brandur describes.
- Key injection.
  Draft-08 Section 5 names injection through an unvalidated key used in a cache lookup.
  The key is parsed as an sf-string, length-bounded, and used only as a dictionary key here; with SQL or Redis it must be bound as a parameter, never interpolated.
- Replay of a sensitive response.
  The stored body is whatever the handler returned, including secrets such as a client secret.
  Replay is limited to the same account, but the store now holds those bytes for 24 hours, so apply the same at-rest controls as the primary datastore, and exclude responses that carry one-time secrets.
- Fingerprint scope.
  A fingerprint over part of the payload treats a request that differs only outside that part as the same request (draft-09 Section 2.4 says so explicitly); the lab hashes everything, including the query string and the version header.
- Retired versions (API9:2023 Improper Inventory Management).
  An old dated version is a live copy of old behavior; the `410` after `Sunset` is what turns a retired version from inventory into history, and `Deprecation` is only a hint (RFC 9745 Section 7: "treated as a hint").
- Trusting `Link`.
  The `Link` target is operator-chosen configuration; the policy constructor rejects targets containing `<`, `>`, `"`, space, comma, or semicolon so a configured URL cannot inject extra links or parameters.
- Zombie writes.
  Fencing protects the store, not the world: a stalled worker that already called a foreign system cannot be recalled, which is why downstream keys are derived deterministically.
- Error shape.
  Every error the layers produce is `application/problem+json` with `type`, `title`, `status`, and `detail` (RFC 9457 Section 3.1); `type` is an absolute URI, as RFC 9457 recommends.
  See [[Problem-Details-for-HTTP-APIs-RFC-9457]].

## The principal's view

The decision is whether the organization will pay the standing cost of a transformation chain in exchange for never forcing a flag day on integrators.
Stripe's argument is that rolling dated versions keep each upgrade small, while a major-version prefix makes every upgrade "almost as painful as re-integrating from scratch" and traps users on old versions (stripe.com/blog/api-versioning).
The price is real: every version is code that must keep passing tests, the changelog and documentation become generated artifacts that must stay true, and each side-effect change leaks a version check into core logic.
The principal's rules are therefore organizational more than technical.

- Make a version change a reviewed artifact with a description, a resource scope, and a transform, so the changelog is generated and the cost of each break is visible to the person proposing it.
- Put a budget on supported versions and publish the retirement policy; `Deprecation` and `Sunset` without a policy page and brownouts are decoration.
- Keep the transformation engine out of the business logic, and treat a change that cannot be a transform as a design failure to be argued, not a convenience.
- Treat idempotency as a product contract, not a middleware: the status codes, the key format, the TTL, the replay marker, and what a retry after an ambiguous failure should do are documented behavior that SDKs will encode.
- Decide the retry model on purpose.
  Stripe's docs describe v1 as saving the first result and replaying it, 500s included, and v2 as retrying failed or partially failed work to completion (docs.stripe.com/api/idempotent_requests, as of 2026-11); the recovery points in this lab are the machinery for the second model, and moving to it changes what clients may assume about a replayed failure.
- Choose a different tool when the shape differs.
  A naturally idempotent `PUT` needs a precondition (`If-Match`), not a key.
  A schema-evolution problem inside one team's services is solved better with additive changes and tolerant readers ([[Additive-Schema-Evolution-and-Tolerant-Reader-Patterns]]).
  A protobuf API evolves by field numbers, and a GraphQL API deprecates fields in place; neither wants a dated chain.

## Interview questions

> [!question] L5: Why is the `Idempotency-Key` a quoted string in draft-08, and what does the server do with `Idempotency-Key: abc`?
>
> > [!success]- Answer
> > Draft-08 Section 2.1 defines the field as an Item Structured Header Field whose value MUST be a String.
> > A String is delimited by double quotes (RFC 9651 Section 3.3.3), so the wire form is `"abc"`.
> > Unquoted `abc` parses as a Token, which is a different type, so a strict server answers `400 Bad Request` rather than guessing.
> > The lab rejects it in `test_malformed_key_is_400_invalid`.
> >
> > Follow-up: what happens if a proxy merges two `Idempotency-Key` lines into `"a", "b"`?

> [!question] L5: What must the second response of a retried `POST` with the same key and body look like, and what must not happen?
>
> > [!success]- Answer
> > The server returns the stored status and body byte for byte, plus `Idempotent-Replayed: true`.
> > The handler must not run again, so the side effect (the gateway call, the row) happens once.
> > The lab asserts equal content, the replay header on the second response only, and one gateway call.
> >
> > Follow-up: what if the first request is still running when the retry arrives?

> [!question] L5: Which status codes do draft-08 Section 2.7 and the lab use for a missing key, a reused key with another payload, and a concurrent duplicate?
>
> > [!success]- Answer
> > A missing key is `400 Bad Request`, a reused key with a different payload is `422 Unprocessable Content`, and a concurrent duplicate is `409 Conflict`.
> > The lab sends each as `application/problem+json` with a `type` that ends in `idempotency-key-missing`, `idempotency-key-reused`, or `idempotency-key-in-flight`.
> > Only the `409` needs no correction from the client; the other two require a changed request before a retry (draft-08 Section 2.7).
> >
> > Follow-up: why might Brandur's reference code return `409` where draft-08 says `422`?

> [!question] L6: Predict the output: the same key and body are sent first with `Api-Version: 2025-03-20` and then with `Api-Version: 2024-09-30`, so what are the second status code and the gateway call count?
>
> > [!success]- Answer
> > The second response is `422 Unprocessable Content` and the gateway call count is 1.
> > The version header is part of the fingerprint, so the second request is a different request under the same key, and a different payload never receives the original result.
> > This is `test_same_key_and_body_at_another_api_version_is_a_different_request`.
> >
> > Follow-up: what changes if the version is taken from the account pin instead of a header, and the pin moves between the two attempts?

> [!question] L6: Debug this API: a client gets `400` for a typo, fixes it, retries with the same key, and production returns the old `400` or a `422` where staging returns `201`, so what differs?
>
> > [!success]- Answer
> > In production the validation failure was stored as the key's result, because the handler path did not call `abandon()` before returning the `400`.
> > A stored result is replayed for a matching fingerprint and answered `422` for a different one, which is the corrected body.
> > The fix is to release the reservation for failures that happened before any side effect, as the lab does in `test_handler_validation_failure_is_abandoned_not_stored`, and Stripe documents for validation failures.
> > A stored failure after a side effect, such as a processor decline, is correct to replay.
> >
> > Follow-up: what is the failure if the opposite default is chosen, so that nothing is stored unless the handler opts in?

> [!question] L6: Why is the retirement layer outermost?
>
> > [!success]- Answer
> > The schedule is current state and a stored response is old state.
> > If the headers were stored, a replay up to 24 hours later would carry a `Sunset` date that may have been moved.
> > The outermost layer reads the `Api-Version` echo on the way out and adds the headers from the policy as it is now.
> > The lab proves it by changing the policy between a first response and its replay.
> >
> > Follow-up: which responses carry no retirement headers in this design, and is that acceptable?

> [!question] L7: After a kill between the processor charge and the checkpoint write, what exactly makes the retry safe?
>
> > [!success]- Answer
> > The retry cannot see that the charge happened, so it runs the charge step again.
> > The call carries a downstream key derived deterministically from `(account, key, step)`, and the processor deduplicates on it, so the charge exists once.
> > The lab shows two gateway calls and one charge.
> > Safety therefore depends on the foreign system being idempotent on a key we control; if it is not, no recovery point can make the step safe, and the step needs a reconciliation job instead.
> > If the process dies after the checkpoint, the retry reads `charge_id` and makes no gateway call.
> >
> > Follow-up: what does the lease do when the process is killed, as opposed to raising an exception?

> [!question] L7: A worker stalls past its 30-second lease, a second worker finishes, and the first wakes up, so what stops it and what does it not stop?
>
> > [!success]- Answer
> > The takeover increased the record's epoch from 1 to 2, and every write checks the epoch, so the first worker's `complete` and `checkpoint` raise `FencedError`.
> > The stored response stays the second worker's.
> > The fence does not recall side effects the stalled worker already caused; those are bounded only by downstream idempotency keys and by choosing a lease longer than the handler.
> > In a shared database the epoch check is a conditional update, for example `UPDATE ... WHERE epoch = :mine AND phase = 'STARTED'`.
> >
> > Follow-up: how would you add heartbeats, and what new failure do they introduce?

> [!question] L7: Which would you ship, the idempotency layer outside or inside the version layer, and what does each break?
>
> > [!success]- Answer
> > Outside, the fingerprint covers the client's bytes in the client's dialect and the stored response is in the original dialect, so an account upgrade between attempts does not change the replay; the cost is that the same logical request in two dialects uses two keys.
> > Inside, the fingerprint covers the head-shaped body, so equivalent requests from different versions can share a key, and the replay can be re-rendered at the current version; the cost is that the replay reflects today's pin, not what the client was first told, and the stored head body must be downgraded at read time.
> > The lab ships the outside order because the retry contract is about what the caller was told; which order Stripe uses is not documented in the sources read here.
> >
> > Follow-up: where would you put the `Deprecation` and `Sunset` logic in each order?

> [!question] L7+: Design the migration from "replay the first result" to "retry to completion" for this API.
>
> > [!success]- Answer
> > The recovery points already carry the state needed: a retry of a started record resumes from the last checkpoint instead of failing.
> > What changes is the contract for a stored failure: under replay-first, a returned `5xx` is final for the key's lifetime, under retry-to-completion it is not final until the operation reaches a terminal state.
> > That requires a terminal-state taxonomy (declined is terminal, a timeout to the processor is not), a documented maximum retry horizon, and a reconciler for operations the processor accepted but the API never recorded.
> > It must ship behind a new dated version, because clients that today treat a replayed `500` as final would see a different answer, which is a breaking change under this API's own rules.
> >
> > Follow-up: which version change module would carry that change, and does it have side effects?

## Related

Prerequisites: [[Project-2-Google-AIP-Compliant-Resource-API-with-Cursors-Filtering-ETags-and-RFC-9457]]

Next: [[Project-4-Zero-Trust-OAuth-2-1-DPoP-and-Tenant-Isolated-Resource-Server]]

See also: [[API-Fundamentals]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]], [[Stripe-Date-Based-Versioning-and-Version-Change-Gates]], [[Deprecation-Header-RFC-9745-and-Sunset-Header-RFC-8594]], [[Brownout-Schedules-Per-Client-Usage-Telemetry-and-Safe-Sunsetting]], [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]], [[Atomic-Idempotency-Phases-and-Failure-Recovery-Across-Network-Drops]], [[Problem-Details-for-HTTP-APIs-RFC-9457]], [[Additive-Schema-Evolution-and-Tolerant-Reader-Patterns]], [[Project-5-Transactional-Outbox-and-Signed-Webhook-Delivery-Engine-with-OpenTelemetry]], [[Project-6-Contract-First-Governance-CI-Pipeline-Linter-Breaking-Diff-and-Schemathesis-Harness]]

- Lab: `labs/tests/f26_capstone_projects/test_project_3_stripe_grade_versioned_api_and_multi_phase_idempotency_engine.py`

## Further reading

- [draft-ietf-httpapi-idempotency-key-header-08](https://www.ietf.org/archive/id/draft-ietf-httpapi-idempotency-key-header-08.txt): the specification this note follows; Sections 2.1 to 2.7 and 5 are the normative core.
- [draft-ietf-httpapi-idempotency-key-header-09](https://www.ietf.org/archive/id/draft-ietf-httpapi-idempotency-key-header-09.txt): the 2026-11-21 successor, with exact-match keys, a SHOULD for documentation, and the fingerprint-mismatch rule.
- [RFC 9745](https://www.rfc-editor.org/rfc/rfc9745.txt): the `Deprecation` field, the `deprecation` link relation, and the rule that `Sunset` must not precede it.
- [RFC 8594](https://www.rfc-editor.org/rfc/rfc8594.txt): the `Sunset` field and the `sunset` link relation; Section 1.4 separates "deprecated" from "decommissioned".
- [RFC 9651](https://www.rfc-editor.org/rfc/rfc9651.txt): Structured Field Values; Sections 3.3.3, 3.3.7, and 4.2 decide how a key and a date are parsed.
- [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457.txt): the problem details format every error here uses.
- [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.txt): Sections 5.3, 5.6.7, 9.2.2, 12.5.5, 15.5.10, 15.5.11, and 15.5.21 for field combining, HTTP-date, idempotent methods, `Vary`, `409`, `410`, and `422`.
- [RFC 9113](https://www.rfc-editor.org/rfc/rfc9113.txt) and [RFC 9114](https://www.rfc-editor.org/rfc/rfc9114.txt): HTTP/2 and HTTP/3 field handling (Section 8.2 and Section 4.2) that keeps `Idempotency-Key` semantics the same across HTTP versions.
- [ASGI HTTP and WebSocket spec](https://asgi.readthedocs.io/en/latest/specs/www.html): the `headers` contract (duplicates preserved, names not guaranteed lowercase) the three layers rely on.
- [Stripe, APIs as infrastructure: future-proofing Stripe with versioning](https://stripe.com/blog/api-versioning): the origin of version change modules, pin-on-first-request, and `has_side_effects`.
- [Stripe API reference, Idempotent requests](https://docs.stripe.com/api/idempotent_requests): the 255-character limit, the 24-hour window, and what is saved.
- [Brandur, Implementing Stripe-like Idempotency Keys in Postgres](https://brandur.org/idempotency-keys): atomic phases, recovery points, the completer, and the reaper.
- [Cadwyn, version changes](https://raw.githubusercontent.com/zmievsa/cadwyn/main/docs/concepts/version_changes.md): a maintained open-source implementation of request upgrade and response downgrade.
