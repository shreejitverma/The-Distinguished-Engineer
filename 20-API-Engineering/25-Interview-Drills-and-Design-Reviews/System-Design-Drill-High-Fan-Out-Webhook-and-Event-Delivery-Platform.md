---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/standard-webhooks/standard-webhooks/main/spec/standard-webhooks.md"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://www.rfc-editor.org/rfc/rfc6585.txt"
  - "https://www.rfc-editor.org/rfc/rfc2104.txt"
  - "https://www.rfc-editor.org/rfc/rfc9457.txt"
  - "https://aws.amazon.com/blogs/architecture/exponential-backoff-and-jitter/"
  - "https://aws.amazon.com/builders-library/workload-isolation-using-shuffle-sharding/"
  - "https://docs.github.com/en/webhooks/using-webhooks/best-practices-for-using-webhooks"
  - "https://docs.github.com/en/webhooks/testing-and-troubleshooting-webhooks/redelivering-webhooks"
  - "https://docs.stripe.com/webhooks"
  - "https://docs.svix.com/retries"
  - "https://docs.svix.com/advanced-destinations/fifo-endpoints"
  - "https://shopify.dev/docs/apps/build/webhooks/subscribe/https"
  - "https://raw.githubusercontent.com/stripe/smokescreen/master/README.md"
  - "https://docs.python.org/3/library/hmac.html"
  - "https://docs.python.org/3/library/ipaddress.html"
  - "https://owasp.org/API-Security/editions/2023/en/0xa1-broken-object-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://cveawg.mitre.org/api/cve/CVE-2021-22214"
  - "https://doi.org/10.1145/217382.217453"
  - "https://repository.library.washu.edu/cse_research/339/"
---

# System Design Drill (L6/L7): Design a Multi-Tenant Webhook Delivery Platform Handling 50,000 Events/Second with Noisy-Neighbor Isolation, SSRF Guards, and Replay APIs

> [!summary] Claim
> A webhook platform is a multi-tenant queueing system whose servers are other people's computers, so it stays fair only if slowness is bounded at four levels (per-endpoint lane, per-tenant bulkhead, fair scheduling across tenants, and a circuit breaker that stops spending workers on a dead endpoint), if retries are timers instead of sleeping workers, and if the SSRF check runs on the address that is actually dialed on every attempt, replays included.

Part of [Interview Drills and Design Reviews](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: one lane per endpoint (FIFO heap plus an in-flight cap), one bulkhead per tenant, deficit round robin across tenants, and a three-state breaker per lane; in the lab the same 8-worker pool delivers a healthy tenant in a worst case of 1.52 s where a shared FIFO makes it wait 250 s behind a tenant whose endpoint times out.
- Contract rule: delivery is at-least-once with a stable `webhook-id` and a fresh signed `webhook-timestamp` on every attempt, `2xx` is the only success, `3xx` is a failure that is never followed, and `410 Gone` disables the endpoint (Standard Webhooks 1.0.0, "Delivery success and failure"); the lab also honors `Retry-After` (RFC 9110 Section 10.2.3) but only to lengthen a delay, which is a design choice of the lab and not a rule of the spec.
- The trap: sharing one worker pool and one queue.
  With a 10 s timeout and 8 workers, 200 queued deliveries to one dead endpoint cost `200 / 8 x 10 s = 250 s` of every other tenant's latency, and sleeping inside a worker to back off makes it worse.
- Portability fact: the dispatcher is a deterministic virtual-clock simulation with no sockets, so its 37 tests are interpreter-independent in design, but in this job they ran only on CPython 3.14.6 (macOS 27.3 arm64); the rest of the matrix was not run (see Portability).
- When not to use it: if the consumer population is small and trusted, a durable queue per consumer (EventBridge, SQS, a polling endpoint) removes the need to call arbitrary URLs at all, and with it the SSRF and slow-consumer classes of problem.

## Mental model

```mermaid
flowchart LR
    P[Producer transaction<br/>outbox row] --> L[(Durable event log<br/>partitioned by tenant)]
    L --> F[Fan-out<br/>one delivery per endpoint]
    F --> A[Lane per endpoint<br/>FIFO heap, in-flight cap]
    A --> T[Tenant bulkhead<br/>max in-flight per tenant]
    T --> D[DRR scheduler<br/>weighted across tenants]
    D --> W[Worker slot]
    W --> E[Egress guard<br/>resolve once, vet, pin]
    E --> X[Customer endpoint]
    X -->|2xx| OK[delivered]
    X -->|failure, timeout| B{Breaker<br/>and retry timer}
    B -->|not_before = now + delay| A
    B -->|schedule exhausted| DL[(Dead letter)]
    DL -->|replay API, capped class| A
```

An event is committed with the producer's own transaction, fanned out into one delivery per subscribed endpoint, and placed in that endpoint's lane.
A lane is eligible to start work only if its breaker allows it and fewer than `endpoint_cap` attempts are in flight; the tenant is eligible only if it is under `tenant_cap`; the deficit round robin scheduler then picks among eligible tenants in proportion to weight, so a worker slot is the scarce thing that all three limits protect.
A failed attempt does not hold a worker: it re-enters the same lane with a `not_before` timestamp and a wake-up timer, and the breaker counts the failure.
When the schedule is exhausted the delivery moves to the dead-letter state, from which the replay API re-enqueues it into a lower-priority class with its own concurrency cap.

## How it works

### Requirements and the arithmetic that sizes the system

The drill is "50,000 events per second, many tenants, arbitrary customer URLs".
The first move is to separate three rates, because candidates conflate them.
Events per second is what producers emit.
Deliveries per second is events times the fan-out factor, because each subscribed endpoint receives its own copy (Standard Webhooks 1.0.0, "Multiple endpoints (fanout)").
Concurrent in-flight attempts is deliveries per second times mean time in system, which is Little's law, `L = lambda x W`.

| Quantity | Value | Basis |
|---|---|---|
| Events per day at 50,000/s | 4.32 billion | `50,000 x 86,400`, derived |
| Deliveries/s at fan-out 3 | 150,000 | assumption `f = 3`, derived |
| Egress at 2 KB per delivery | 300 MB/s (2.4 Gbit/s) | assumed payload size, derived; excludes TLS and header overhead |
| In-flight, all endpoints at 100 ms | 5,000 (events) or 15,000 (deliveries at `f = 3`) | `50,000 x 0.1`, `150,000 x 0.1` |
| In-flight, 1% of deliveries time out at 10 s | 9,950 (events) or 29,850 (deliveries) | `50,000 x (0.99 x 0.1 + 0.01 x 10)` and the same with 150,000, derived; the lab asserts the first |
| Payload storage for a 3-day replay window | 25.9 TB | `4.32e9 x 2 KB x 3`, event stored once, derived |

The second row of the in-flight figures is the design driver: one percent of deliveries sitting in a timeout nearly doubles the concurrency the fleet needs (`1.99x`, asserted by `test_littles_law_shows_timeouts_double_the_concurrency_a_fleet_needs`).
A fleet sized for healthy latency is therefore one bad afternoon from saturation, and that is the noisy-neighbor problem in numeric form: the cost of a slow endpoint is paid in worker slots, which every tenant shares.
Replay needs the event body kept for the whole window; GitHub allows redelivery of the past 3 days (GitHub Docs, "Redelivering webhooks"), Stripe allows a Dashboard resend for up to 15 days and a CLI resend for up to 30 days (Stripe docs, "Event delivery behaviors", as of 2026-11).

### The delivery contract

Standard Webhooks 1.0.0 is the contract the lab implements; it is a community specification, not an RFC.
The body is the payload, and three headers carry metadata, all lower-case and prefixed `webhook-` ("Webhook headers"):

| Header | Meaning |
|---|---|
| `webhook-id` | Stable per message across retries; the consumer's idempotency key. |
| `webhook-timestamp` | Integer Unix seconds of this attempt, refreshed on every retry. |
| `webhook-signature` | Space-delimited list of `v1,<base64>` signatures, one per active secret. |

The symmetric signature is `base64(HMAC-SHA256(key=secret, msg="msg_id.timestamp.payload"))` ("Symmetric signatures"; HMAC is RFC 2104).
The identifier and timestamp are inside the signed string, so replaying an old body under a new timestamp fails, and the spec says both must not be user controlled, "or at the very least not be allowed to include any `.`" ("Signature scheme").
`sign()` in the lab raises `ValueError` for a `msg_id` containing a full stop.
A list of signatures exists for zero-downtime rotation: the sender signs with the new key and the old key for a grace period and the consumer accepts any match ("Webhook headers").
`verify()` compares with `hmac.compare_digest`, which Python documents as designed to avoid content-based short-circuiting (Python docs, `hmac.compare_digest`), and rejects a timestamp more than 300 s from now; 300 s mirrors the default tolerance of Stripe's libraries (Stripe docs, "Preventing replay attacks", as of 2026-11), while the spec only says "some allowable tolerance".
The lab keeps the golden `v1,qFYwUTDFzyIJGEyxkVXuDFMOqH8u86YUMrkzNkLbjqc=` for the string `msg_1.1700000000.{"a":1}`, which I generated with `openssl dgst -sha256 -hmac`, independent of Python.
The asymmetric `v2a` Ed25519 scheme, `whsec_` secret serialization, and consumer-side verification belong to [[Webhook-Sender-Architecture-Standard-Webhooks-Signatures-and-Fan-Out]] and [[Webhook-Consumer-Engineering-Signature-Verification-Replay-Windows-and-Idempotency]]; this note uses the signature only to show that the id is stable and the timestamp is not.

Status handling follows the spec's table ("Delivery success and failure") and the HTTP semantics behind it:

| Response | Lab behavior | Why |
|---|---|---|
| `2xx` | delivered, breaker closes | the only success the spec defines |
| `3xx` | failure, retried, `Location` never followed | spec: following redirects loads both sides; RFC 9110 Section 15.4 says automatic redirection of non-safe methods "needs to be done with care", and a followed redirect is also an SSRF pivot |
| `410` | endpoint disabled, backlog parked | RFC 9110 Section 15.5.11: the condition "is likely to be permanent" |
| `429` | failure, `Retry-After` honored | RFC 6585 Section 4: `Retry-After` is optional on `429` |
| `503` | failure, `Retry-After` honored | RFC 9110 Section 15.6.4 |
| `502`, `504` | failure, counted by the breaker | spec recommends throttling; RFC 9110 Section 15.6.3 and 15.6.5 |
| timeout or reset | failure, counted by the breaker | spec: "request timeouts, connection resets" |
| anything else | failure, retried | a fixed endpoint should recover the message |

`Retry-After` is `HTTP-date / delay-seconds` (RFC 9110 Section 10.2.3).
The lab accepts only the number-of-seconds form and clamps it to 7 days, the same ceiling Svix documents ("Retry-After", as of 2026-11).
It uses `max(backoff, retry_after)`, so an endpoint can slow the sender down but never speed it up, which matters because the header is attacker-influenced input.

### Lanes, bulkheads, and the scheduler

The lab's `Dispatcher` has four structures.
A `Lane` per endpoint holds two heaps keyed by `(not_before, seq)`, one for live deliveries and one for replays, plus `in_flight`, a consecutive-failure counter, and the breaker state.
A `Tenant` holds its lanes, a rotating ring of endpoint ids, a weight, a deficit counter, and a tenant-wide `in_flight`.
The dispatcher holds a ring of tenants and a free-worker count.
Readiness of a lane is one function, excerpted verbatim from `Dispatcher._ready_heap`:

```python
    def _ready_heap(self, lane: Lane) -> list[tuple[float, int, Delivery]] | None:
        if lane.disabled or lane.state is Breaker.OPEN:
            return None
        cap = 1 if lane.state is Breaker.HALF_OPEN else self.cfg.endpoint_cap
        if lane.in_flight >= cap:
            return None
        if lane.live and lane.live[0][0] <= self.now:
            return lane.live
        if (
            lane.replay
            and lane.replay[0][0] <= self.now
            and self._replay_in_flight < self.cfg.replay_cap
        ):
            return lane.replay
        return None
```

Three decisions are visible here.
Live work always beats replay inside a lane, and replay as a class is capped globally, so a 10,000-message replay cannot take more than `replay_cap` workers (`test_replay_traffic_is_capped_and_yields_to_live_traffic` asserts a peak of exactly 2 replay attempts and that a live message that arrives mid-replay starts before the last replay).
A half-open lane allows exactly one attempt, the probe.
A lane whose head is not yet due yields nothing, but a later heap entry is never skipped to, so a retry cannot be starved by newer messages and a not-yet-due retry does not block due messages, because due time is the heap key.

The scheduler is deficit round robin with unit cost, excerpted verbatim from `Dispatcher._dispatch`:

```python
    def _dispatch(self) -> None:
        """Deficit round robin over tenants: a weight-w tenant gets w starts per turn."""
        while self._free > 0:
            started = False
            for _ in range(len(self._ring)):
                tenant = self._tenants[self._ring[0]]
                found = self._runnable(tenant)
                if found is None:
                    tenant.deficit = 0.0
                    self._ring.rotate(-1)
                    continue
                if tenant.deficit < 1.0:
                    tenant.deficit += tenant.weight
                tenant.deficit -= 1.0
                if tenant.deficit < 1.0:
                    self._ring.rotate(-1)
                lane, heap = found
                tenant.ring.rotate(-1)
                self._start(tenant, lane, heapq.heappop(heap)[2])
                started = True
                break
            if not started:
                return
```

A tenant with nothing runnable forfeits its deficit, which is what stops an idle tenant from banking credit and bursting later.
A tenant that can run stays at the head of the ring until its deficit drops below one, so weights 1 and 3 give the start order `abbbabbbabbb`, which `test_deficit_round_robin_splits_starts_by_weight` pins as exactly 10 and 30 of the first 40 starts.
Deficit round robin is the packet-scheduling algorithm of Shreedhar and Varghese, "Efficient Fair Queueing using Deficit Round Robin" (SIGCOMM 1995, DOI `10.1145/217382.217453`; earlier as Washington University report WUCS-94-17), whose abstract states it "achieves nearly perfect fairness in terms of throughput" and "requires only O(1) work to process a packet", against O(log(n)) for the earlier near-perfect fair queuing schemes; the lab's variant is defined by its own tests.
Unit cost is the simplification: charging each start by expected latency instead of by count would make a slow tenant pay more of its share, at the cost of needing a latency estimate that a hostile tenant can poison.

DRR alone does not isolate, and this is the central insight of the drill.
Fair ordering decides who gets the next free worker, but an attempt to a dead endpoint holds a worker for the full timeout, so with 8 workers and a 10 s timeout a tenant that is first in line eight times in a row occupies the pool for 10 s.
Isolation therefore needs caps on concurrent occupancy (`endpoint_cap`, `tenant_cap`), and DRR then divides what the caps leave.
`test_tenant_bulkhead_caps_concurrent_attempts_of_a_slow_tenant` asserts a peak of 3 concurrent attempts for a tenant with `tenant_cap=3` on an 8-worker pool, even though each of its two endpoints would allow 8.

### Retries are timers, not sleeping workers

A failed attempt calls `Dispatcher._on_failure`, excerpted verbatim:

```python
    def _on_failure(self, lane: Lane, delivery: Delivery, done: _Completion) -> None:
        cfg = self.cfg
        lane.fails += 1
        if lane.state is Breaker.HALF_OPEN:
            lane.cooldown = min(lane.cooldown * 2, cfg.breaker_cooldown_max_s)
            self._open(lane)
        elif lane.fails >= cfg.breaker_threshold:
            self._open(lane)
        if done.number >= len(cfg.schedule):
            self.state[(lane.endpoint, delivery.event.msg_id)] = State.DEAD
            return
        delay = cfg.schedule[done.number] * (1.0 - cfg.jitter * self._rng())
        if done.retry_after is not None:
            delay = max(delay, min(done.retry_after, cfg.max_retry_after_s))
        self._enqueue(lane, delivery, self.now + delay)
```

The delivery goes back into the lane heap with `not_before = now + delay` and a wake-up event on the timeline; no worker, thread, or coroutine waits for it.
In production the same shape is a delay queue, a sorted set scored by due time, or a timer wheel; the property that matters is that a retry costs one stored row, not one occupied slot.
The schedule is the first eight rows of the Standard Webhooks example ("Deliverability and reliability"): attempts at `0, 5 s, 5 min, 30 min, 2 h, 5 h, 10 h, 14 h` after the previous failure, which is `31:35:05` from the first attempt, and the lab's test asserts the starts `[0, 5, 305, 2105, 9305, 27305, 63305, 113705]` seconds with jitter disabled.
Other providers differ, and none of these are interchangeable (as of 2026-11): Stripe retries "for up to three days with an exponential back off" in live mode and three times over a few hours in a sandbox; Shopify "retries 8 times over the next 4 hours" and then deletes an Admin-API subscription after 8 consecutive failures; Svix uses 8 attempts (immediately, then 5 s, 5 min, 30 min, 2 h, 5 h, 10 h, 10 h), which sums to 99,305 s, `27:35:05` after the first attempt (the sum of its published delays, computed here) and disables an endpoint after 5 days of failure; GitHub does not retry at all ("GitHub does not automatically redeliver failed deliveries") and offers a 3-day redelivery window instead.
The spec's own advice is a schedule "spanning multiple days" with jitter, and to notify the consumer through another channel and disable the endpoint when failure persists.

Jitter exists because failures correlate: when a customer's load balancer restarts, thousands of their deliveries fail in the same second and, without jitter, return in the same second at every step of the schedule.
The AWS Architecture Blog's analysis of optimistic concurrency under contention found that exponential backoff alone leaves clusters of calls and "gaps" where no client competes, and that adding jitter produced an approximately constant call rate and cut the call count by more than half for 100 contending clients (AWS Architecture Blog, "Exponential Backoff And Jitter").
It compares Full, Equal, and Decorrelated jitter and names Equal Jitter "the loser" of the jittered approaches, because it does slightly more work than Full Jitter and takes much longer.
That analysis is about clients contending for one resource and is not a webhook measurement, so the lab uses a simpler proportional jitter, `delay x (1 - 0.2 x u)`, which keeps every retry within 20% of the published schedule.
`test_retry_jitter_spreads_a_synchronized_failure_wave` fails 100 endpoints at the same instant: with `jitter=0.0` all 100 retries start at one instant, and with `jitter=0.2` the test asserts more than 50 distinct start times; the measured run gives 100 distinct starts between 4.007 s and 4.977 s.
The trade-off is that proportional jitter is weaker than Full Jitter at spreading the 5 s step (a 1 s window) and stronger at keeping the nominal schedule that customers read in your docs.

### The circuit breaker

Backoff protects the sender from retry storms in time; the breaker protects it in space, by refusing to start attempts at an endpoint that is known to be failing.
The lane breaker has the three classic states:

| State | Allows | Transition |
|---|---|---|
| `closed` | up to `endpoint_cap` attempts | `breaker_threshold` consecutive failures -> `open` for `cooldown` |
| `open` | nothing | wake-up at `open_until` -> `half_open` |
| `half_open` | exactly one probe | success -> `closed` and cooldown reset; failure -> `open` with cooldown doubled up to the maximum |

The measured timeline for an always-failing endpoint with threshold 5, base cooldown 30 s, `endpoint_cap=2`, and 20 queued messages (`test_breaker_opens_after_threshold_probes_once_and_doubles_the_cooldown`): six attempts in the first 0.3 s, because the sixth was already in flight when the fifth failure opened the breaker, then a single probe at `30.3 s`, the next at `90.4 s`, and the next at `210.5 s`, cooldowns of 30, 60, and 120 s.
In-flight attempts are not cancelled when the breaker opens, which is why the count is six and not five.
A known simplification: a late failure from such a straggler re-enters `_open` and restarts the cooldown clock; a production breaker would ignore failures from attempts that started before it opened.
The 5-day disable rule that Svix documents is a second, slower breaker on top of this one: the lane breaker bounds worker cost per minute, the disable rule bounds storage and retry cost per week, and a notification to the customer closes the loop.
Svix's rule starts its clock only "after multiple deliveries failed within a 24 hour span, with at least 12 hours difference between the first and the last failure" ("Disabling failing endpoints"), which avoids disabling an endpoint that has a single bad hour.

### The head-of-line measurement

The decisive experiment is a shared FIFO against the partitioned dispatcher, same 8 workers, same 10 s timeout, same load.
The slow tenant has 200 deliveries at `t = 0` to an endpoint that answers in 30 s (so every attempt ends at the 10 s timeout); the healthy tenant has 100 deliveries arriving 10 ms apart whose endpoint answers in 50 ms.
`simulate_shared_fifo` serves one queue in arrival order; the partitioned run uses `tenant_cap=4`, `endpoint_cap=2`.

| Measure (virtual seconds) | Shared FIFO | Partitioned |
|---|---|---|
| healthy delivery delay, minimum | 249.65 | 0.050 |
| healthy delivery delay, median | 249.84 | 0.785 |
| healthy delivery delay, p99 | 250.04 | 1.520 |
| healthy delivery delay, maximum | 250.05 | 1.520 |

The FIFO figure is the arithmetic you can do on a whiteboard: 200 slow deliveries at 10 s across 8 workers is 25 rounds, 250 s, and every healthy delivery waits behind all of them.
The partitioned maximum of 1.52 s is not slowness; it is the healthy endpoint's own cap: two concurrent attempts at 50 ms is 40 deliveries per second against 100 offered per second, so a backlog drains in about 2.5 s from the start.
Raising the healthy tenant's `endpoint_cap` shrinks that, and the slow tenant's cap is why it cannot grow.
In the same run the slow tenant made 12 attempts in the first 3,600 virtual seconds before the breaker left it open, against 200 queued messages.

### Fan-out isolation

One `publish` creates one delivery per endpoint of the tenant, each in its own lane, with the same `webhook-id` (a reading of Standard Webhooks, which does not state the fan-out case outright: "Multiple endpoints (fanout)" says customers "receive the same webhook to multiple destinations", and "Webhook metadata" defines the id as "associated with a specific event triggered", so one event gives one id; Shopify instead issues a distinct `X-Shopify-Webhook-Id` per subscription and shares an `X-Shopify-Event-Id`, Shopify docs "Ignoring duplicates", as of 2026-11).
`test_failing_fanout_endpoint_does_not_delay_its_healthy_siblings` publishes 50 messages to a tenant with one endpoint answering `503` after 10 s and two healthy 100 ms endpoints; the two healthy endpoints finish all 100 deliveries at 5.0 s (measured; the test asserts at most 6.0 s), because the tenant's four slots are shared as at most 2 for the down lane and the remaining 2 for the siblings, and `100 x 0.1 s / 2 = 5.0 s`.
The failure scope of an endpoint is its own lane, then its tenant, then the cell, and each wider scope is reachable only by exhausting the narrower cap first.

### SSRF: two checks, only one of which counts

Webhook URLs are the textbook server-side request forgery surface: the platform lets customers choose any URL and calls it from inside its own network.
The Standard Webhooks spec says webhook implementations are "especially vulnerable" to SSRF because customers supply any URL, and it recommends proxying all webhook requests through a filtering proxy and placing the workers "in their own private subnet that can't access internal services" ("Server side request forgery (SSRF)").
The proxy it names is Stripe's Smokescreen, an HTTP `CONNECT` proxy that applies a hostname ACL and "resolves each domain name that is requested, and ensures that it is a publicly routable IP address and not an internal IP address" (Smokescreen README, as of 2026-11).
GitLab's CVE-2021-22214 is a real instance of the class in a webhook feature: "when requests to the internal network for webhooks are enabled", GitLab CE/EE from 10.5 allowed SSRF by an unauthenticated attacker, fixed in 13.10.5, 13.11.5, and 13.12.2 (CVE record, published 2021-06-08).

The lab's `Egress.pin(url)` is the registration-time and attempt-time check: scheme must be `https`, no userinfo, port 443, then it resolves once, rejects the whole answer set if any address is blocked, and returns one vetted address that the transport is told to dial.
`is_blocked` judges where the packet lands: it unwraps IPv4-mapped IPv6 (Python's `IPv6Address.ipv4_mapped`, Python docs) and the NAT64 well-known prefix `64:ff9b::/96` before matching a CIDR table.
The table in this lab is deliberately a subset; the complete special-purpose registry, the alternate address encodings (`2130706433`, `0x7f.1`), `getaddrinfo` differences across libc implementations, and the httpcore network-backend hook are covered in [[Preventing-SSRF-API7-2023-DNS-Pinning-and-Private-CIDR-Socket-Guards]] and not repeated here.

What is new in this drill is the two-phase structure.
Registration-time vetting gives the customer fast feedback (`422` with `application/problem+json`, RFC 9457 Section 3) but proves nothing about the future, because the customer controls the DNS zone.
`test_dns_rebinding_after_registration_is_blocked_at_attempt_time_and_never_dialed` registers a host whose first answer is public and whose later answers are `127.0.0.1`; registration succeeds, the first attempt is classified `blocked`, the transport is never called, the message goes straight to `dead` without consuming a retry schedule, and no worker slot is held.
A blocked destination is terminal rather than retryable because retrying a policy denial is both useless and an oracle: the retry timing tells an attacker which addresses are being probed.
Every attempt, including every replay attempt and every redirect hop a more permissive platform might follow, goes through the same pin, which is why the lab never follows redirects at all.

### The replay API

Replay is the operational half of at-least-once delivery.
The spec calls for "a way for their customers to list failed messages" and "to manually replay specific webhooks or failures within a range in order to recover from long outages" ("Visibility into failures and manual retries"); Svix exposes single resend, "Recover Failed" from a date, and "Replay Missing" for messages never attempted at an endpoint (Svix docs, "Manual retries").
The lab's `POST /v1/endpoints/{endpoint_id}/replay` takes `{"since", "until", "limit"}` and returns `202 Accepted` with `{"enqueued", "skipped", "truncated"}`:

- Only `dead` messages in the window are re-enqueued; `pending` and `delivered` ones count as `skipped`, which makes the call idempotent while a replay is in flight (`test_replay_reuses_ids_resets_the_attempt_budget_and_is_idempotent_while_pending`: first call enqueues 6, the identical second call enqueues 0 and skips 6).
- The `webhook-id` is unchanged and the attempt counter restarts at 1, so the consumer's deduplication sees a duplicate and the retry schedule is fresh; GitHub documents the same identity rule, "if you request a redelivery, the X-GitHub-Delivery header will be the same as in the original delivery".
- `limit` is bounded by the schema (`1..1000`, `422` above that) and `truncated: true` tells the client to call again, so one request cannot enqueue an unbounded backlog.
- Replays travel in their own class: capped concurrency, lowest priority inside the lane, same egress guard.
- A disabled endpoint returns `409` with a problem document; the customer must re-enable first, which resets the breaker.
- A caller who does not own the endpoint receives the same `404` as for an endpoint that does not exist, so the response is not an existence oracle (`test_api_replay_is_tenant_scoped_bounded_and_refuses_disabled_endpoints` asserts the two bodies are equal).

One behavior the lab deliberately does not copy: Stripe documents that manually resending an event "doesn't cancel Stripe's automatic retry behavior, even if it results in a 2xx status code" (Stripe docs, "Manual retries", as of 2026-11), so a replayed event can be delivered a second time by a still-pending automatic retry.
Restricting replay to terminal messages avoids that double delivery at the price of making the customer wait for the schedule to finish before they can replay a message that is still retrying.

### Ordering, duplicates, and what the platform must not promise

A lane is FIFO for first attempts, but a failed delivery re-enters the heap at a later `not_before`, so a retried message is delivered after messages that were queued behind it: `test_retries_reorder_deliveries_within_one_endpoint` asserts the order `m2, m1`.
Stripe states the same contract plainly: it "doesn't guarantee the delivery of events in the order that they're generated" and tells consumers to track event ids and to fetch missing objects from the API (Stripe docs, "Event ordering").
Per-key ordering is available only by giving up parallelism and head-of-line isolation for that key, because a single failing message must then block everything behind it; Svix offers it as a separate FIFO endpoint type whose documentation states the same trade-off: "every call to the receiver endpoint is blocked until the previous one is successful, throughput is limited", mitigated by configurable batch sizes (Svix docs, "FIFO Endpoints", as of 2026-11).
Duplicates arise from three independent sources: the lost acknowledgement, where the consumer did the work and the response timed out (`test_lost_ack_redelivers_same_webhook_id_with_a_fresh_signed_timestamp` has the first attempt "answer" in 12 s against a 10 s timeout), replay, and fan-out misconfiguration.
HTTP does not rescue this: a `POST` is not idempotent, and a client "SHOULD NOT automatically retry a request with a non-idempotent method unless it has some means to know that the request semantics are actually idempotent" (RFC 9110 Section 9.2.2); the `webhook-id` is that means, and it only works if the consumer uses it.

### The 50,000 events per second architecture

The lab proves the policy; this section is the design that carries it at scale, and none of it is measured here.

1. Ingest: the producer writes the event to its own database in the same transaction as the business change (the outbox pattern, covered in [[System-Design-Drill-Ledger-and-Payment-Processing-API-with-Idempotency-and-Webhooks]] and [[Project-5-Transactional-Outbox-and-Signed-Webhook-Delivery-Engine-with-OpenTelemetry]]), and a relay appends it to a durable partitioned log keyed by tenant.
2. Fan-out: stateless workers read the log, look up the tenant's subscriptions, and create one delivery record per endpoint with the event body stored once and referenced; this is where `f = 3` becomes 150,000 deliveries per second.
3. Lanes: a delivery worker owns a set of endpoint lanes by consistent assignment, keeps the lane heaps and breaker state in memory, and treats the durable delivery table as the source of truth, so a crash re-derives lanes from rows and costs duplicates, not losses.
4. Cells: tenants are assigned to a small number of worker cells by shuffle sharding, so a tenant's blast radius is the intersection of its shard with everyone else's.
   AWS's example is 8 workers and 2-worker shards, giving `C(8,2) = 28` possible shards and a 1/28 scope of impact for a problem tenant, and Route 53's 2,048 virtual name servers with 4-server shards, which is `C(2048,4) = 730,862,190,080` combinations, "730 billion" in AWS's text (AWS Builders' Library, "Workload isolation using shuffle-sharding").
   Shuffle sharding limits what a tenant that is hostile or unlucky can take down; it does not replace the caps, because inside the shard the same pool is shared.
5. Egress: all workers sit in a private subnet whose only route to the world is a filtering proxy with static source addresses, because many customers allow-list sender IPs (Standard Webhooks, "Static source IPs"; GitHub documents the same through `GET /meta`).
6. Observability: per-tenant and per-endpoint SLIs, namely time from event creation to first attempt, time to success, and the fraction dead-lettered; alerting on a tenant's own burn rate instead of a fleet average is the subject of [[SLIs-SLOs-Error-Budgets-and-Multi-Window-Burn-Rate-Alerting]].

The honest cost of in-memory lanes is the replay-from-rows recovery path, which must be tested; the honest cost of a durable queue per lane is that you pay a write for every retry step, so the design choice is where to spend durability, not whether.

## Numbers and limits

Measured in the lab: CPython 3.14.6, macOS 27.3 arm64 (`uname -r` = `27.3.0`), `uv run --frozen python <driver>` from `labs/`, virtual-clock simulation, re-run by the fact-checker with a throwaway driver that rebuilds the test scenarios with the test module's `World` and the same configs; medians are `statistics.median` over the 100 healthy deliveries, p99 is the 99th of 100 sorted values.
Vendor and spec numbers are dated `(as of 2026-11)` and are from the pages I fetched.

| Number | Value | Source |
|---|---|---|
| Healthy-tenant delay, shared FIFO | 249.65 to 250.05 s | measured, 200 slow deliveries, 8 workers, 10 s timeout |
| Healthy-tenant delay, partitioned | p50 0.785 s, p99 and max 1.520 s | measured, `tenant_cap=4`, `endpoint_cap=2` |
| Breaker probe times, threshold 5, base 30 s | 30.3 s, 90.4 s, 210.5 s | measured, `endpoint_cap=2` |
| Retry starts, no jitter | 0, 5, 305, 2105, 9305, 27305, 63305, 113705 s | measured, equals the first eight rows of the spec's example |
| First 12 starts, tenant weights 1 and 3 | `abbbabbbabbb` | measured |
| In-flight at 50,000/s: 100 ms vs 1% at 10 s | 5,000 vs 9,950 | derived, asserted in the lab |
| Request timeout, Standard Webhooks | 15 to 30 s recommended | Standard Webhooks 1.0.0, "Request timeouts" |
| Request timeout, GitHub | 10 s, then the connection is terminated | GitHub Docs, "Best practices", as of 2026-11 |
| Request timeout, Shopify | 1 s connect, 5 s total | Shopify docs, as of 2026-11 |
| Request timeout, Svix | 30 s | Svix docs, "Retries", as of 2026-11 |
| Payload size | smaller than 20 kB recommended | Standard Webhooks 1.0.0, "Payload size" |
| Timestamp tolerance | 5 minutes default in Stripe's libraries | Stripe docs, as of 2026-11 |
| Event destinations per Stripe account | up to 16 | Stripe docs, as of 2026-11 |
| Redelivery window | GitHub 3 days; Stripe Dashboard 15 days, CLI 30 days | GitHub and Stripe docs, as of 2026-11 |
| `Retry-After` ceiling | 7 days | Svix docs, as of 2026-11 |
| Endpoint auto-disable | Svix 5 days; Shopify deletes after 8 consecutive failures | vendor docs, as of 2026-11 |
| Replay `limit` | 1 to 1000 | lab schema (`ReplayIn`), a design choice |
| Shuffle-shard counts | 28 and 730 billion | AWS Builders' Library; `C(8,2)` and `C(2048,4)` recomputed here |

## Portability

| Dimension | Status | Proof |
|---|---|---|
| CPython 3.14.6 on macOS 27.3 arm64 (workspace interpreter) | 37 passed | this job, `uv run --frozen pytest`, output below |
| CPython 3.12.16, 3.13.18, 3.14.10, 3.15.2, 3.15.2t | NOT RUN | the user paused matrix runs on 2026-11-11; the lab uses only features available in the project's `requires-python = ">=3.12,<3.16"` (`dataclass(slots=True)`, `X | None`, `collections.deque`, `heapq`) but I make no claim that it passes on those interpreters |
| Free-threaded builds | NOT RUN, and no claim | the dispatcher is single-threaded by design and has no locks; it would need a redesign, not a flag, to run lanes on threads |
| Linux glibc, Alpine musl, containers | NOT RUN | no network, no resolver, no filesystem use, but unproven here |
| Library pins | fastapi 0.162.0, starlette 1.10.0, pydantic 2.14.3, httpx 0.28.1, pytest 9.2.0, pytest-asyncio 1.4.1.post1 | `labs/pyproject.toml`; only the pinned set was run |
| ASGI servers | not exercised | the control plane ran in-process via `httpx.ASGITransport` only; Uvicorn, Hypercorn, and Granian were not started |
| HTTP versions | not exercised | the lab has no wire; delivery over HTTP/1.1 keep-alive is the common case, and Shopify documents connection reuse via HTTP Keep-Alive; I make no HTTP/2 or HTTP/3 claim |
| Provider behavior | differs per vendor | see the retry and timeout rows in Numbers and limits; each cell cites the vendor page |

## Worked example

The implementation is [implementation](../labs/src/api_labs/f25_interview_drills_and_design_reviews/webhook_delivery_platform.py) (dispatcher, egress guard, signer, baseline) with the control plane in [control plane](../labs/src/api_labs/f25_interview_drills_and_design_reviews/webhook_control_plane.py), and the 37 tests are in [test](../labs/tests/f25_interview_drills_and_design_reviews/test_system_design_drill_high_fan_out_webhook_and_event_delivery_platform.py).
Everything is deterministic: a virtual clock, an injected transport that decides each endpoint's latency and status, an injected resolver, and an injected random source for jitter.
The head-of-line experiment, simplified excerpt of the test setup (the full test file also defines `World`, which wires a `Dispatcher` to a scripted transport):

```python
def hol_events() -> list[Event]:
    slow = [Event(f"s{i}", "slow", "ep_slow", b"{}", 0.0) for i in range(200)]
    fast = [Event(f"h{i}", "fast", "ep_fast", b"{}", i * 0.01) for i in range(100)]
    return slow + fast


def hol_latency(event: Event) -> float:
    return 30.0 if event.endpoint == "ep_slow" else 0.05


def test_shared_fifo_lets_a_timing_out_tenant_delay_a_healthy_one_by_minutes() -> None:
    finished = simulate_shared_fifo(hol_events(), hol_latency, workers=8, timeout_s=10.0)
    delays = [finished[f"ep_fast/h{i}"] - i * 0.01 for i in range(100)]
    assert max(delays) > 200.0
```

The partitioned counterpart builds `World(Config(workers=8, tenant_cap=4, endpoint_cap=2))`, scripts `ep_slow` to answer in 30 s and `ep_fast` in 0.05 s, submits the same events, runs to 3,600 virtual seconds, and asserts `max(delays) < 2.0` while all 200 slow messages are still `pending`.

Captured output, command run from `labs/`, CPython 3.14.6, macOS 27.3 arm64:

```text
$ uv run --frozen pytest tests/f25_interview_drills_and_design_reviews/test_system_design_drill_high_fan_out_webhook_and_event_delivery_platform.py -q
.....................................                                    [100%]
37 passed in 0.32s
```

The test names, by mechanism:

| Mechanism | Tests |
|---|---|
| Signing | golden vector vs independent HMAC and `openssl`; rotation, tamper, stale, dotted id |
| SSRF | classifier cases; scheme, userinfo, port, literal hosts; poisoned answer set; rebinding at attempt time |
| Isolation | shared FIFO baseline; partitioned run; tenant bulkhead; fan-out siblings; DRR weights |
| Retries | schedule and exhaustion; lost ack; jitter spread; `Retry-After`; `410`; redirect; reordering |
| Breaker | open, single probe, doubling; recovery and drain |
| Replay and API | idempotent replay; truncation; capped and low priority; problem details; tenant scoping, `409`, `422` |
| Capacity | Little's law with 1% timeouts |

The limits of the lab are as important as its results.
It has no real network, so TLS, connection pooling, and slow-read behavior are modeled only as a latency number.
It has no persistence, so crash recovery is argued in the design section, not tested.
Tenant identity in the API is an `X-Tenant` header that stands in for a claim of an authenticated credential.
Per the user's instruction of 2026-11-11, mutation tests were not run for this draft or by the fact-checker, so the claim that each test fails when its mechanism is removed is by construction and by reading, not by a recorded mutation.

## Pitfalls

> [!warning] One shared queue and one worker pool
> Trigger: a single FIFO feeds all workers and an endpoint answers slower than the timeout.
> Symptom: every tenant's latency rises together; in the lab, 249.65 s to 250.05 s for a tenant whose own endpoint answers in 50 ms.
> Fix: per-endpoint lanes, a per-tenant in-flight cap, and fair scheduling; measure time-to-first-attempt per tenant, not the fleet average.

> [!warning] Sleeping inside the worker to back off
> Trigger: a retry loop that does `await sleep(delay)` or holds a thread while waiting.
> Symptom: concurrency needed for the same traffic grows with the failure rate; the Little's law row shows 5,000 becoming 9,950 at 1% timeouts before any sleeping is added, and a 5-minute backoff multiplies it by the retry volume.
> Fix: a stored `not_before` and a timer; a retry is a row, not an occupied slot.

> [!warning] Retry waves without jitter
> Trigger: a customer's load balancer restarts and thousands of deliveries fail in the same second.
> Symptom: they return in the same second at every schedule step, re-creating the overload that caused the failure; the lab shows 1 distinct retry instant for 100 simultaneous failures with `jitter=0.0`.
> Fix: jitter every delay (spec: "add some level of random jitter"; AWS Architecture Blog on backoff and jitter), and cap retry volume per endpoint with the breaker.

> [!warning] SSRF checked only at registration
> Trigger: the URL is validated when the customer saves it, and DNS is later changed.
> Symptom: the platform's workers dial `169.254.169.254` or an internal admin port; GitLab's CVE-2021-22214 is a real webhook SSRF in the same class.
> Fix: resolve once per attempt, reject the whole answer set if any address is blocked, dial the vetted literal, never follow redirects, and keep the workers behind an egress proxy as the second layer.

> [!warning] Following redirects on delivery
> Trigger: the HTTP client's default follows `3xx`.
> Symptom: a public URL answers `302` to an internal address and the guard that checked the first URL never sees the second (RFC 9110 Section 15.4 permits automatic redirection).
> Fix: treat `3xx` as a failure, as the spec prescribes, and tell the customer to update the URL.

> [!warning] Replay that bypasses the safeguards
> Trigger: replay implemented as "insert N rows into the live queue".
> Symptom: a customer or an internal operator replaying 5 million messages starves live traffic for everyone, and a replay that overlaps automatic retries double-delivers (Stripe documents that a manual resend does not stop automatic retries).
> Fix: a separate class with its own concurrency cap and lower priority, a bounded window and `limit`, idempotent re-enqueue of terminal messages only, and the same egress guard.

> [!warning] Disabling too eagerly or never
> Trigger: a hard rule such as "disable after N failures" with a small N, or no rule at all.
> Symptom: an endpoint with one bad hour loses its subscription (Shopify deletes an Admin-API subscription after 8 consecutive failures), or a dead endpoint consumes retry capacity for weeks.
> Fix: a time-based rule that starts only after sustained failure (Svix's 5-day rule with its 24 hour and 12 hour conditions), a notification through another channel, and an explicit re-enable that resets the breaker.

## Security and robustness

Threat model: the customer controls the destination URL, its DNS, its response time and status code, and its response body; the attacker can also be a tenant who wants to hurt other tenants, or an external party who can call the control-plane API with a stolen key.

- SSRF (OWASP API7:2023, which the Standard Webhooks spec cites; covered in depth in [[Preventing-SSRF-API7-2023-DNS-Pinning-and-Private-CIDR-Socket-Guards]]): two layers.
  The in-process guard resolves once and pins; the network layer allows workers to reach only an egress proxy.
  Either alone has failed in practice: a proxy without address vetting trusts a hostname ACL, and an in-process guard shares a network with everything it forgot to block.
- Unrestricted resource consumption (OWASP API4:2023, "Widespread" prevalence and "Easy" detectability in the 2023 edition): per-tenant in-flight caps, endpoint count limits (Stripe allows up to 16 event destinations), a replay `limit` and window, a payload size bound, and a cap on stored response body bytes.
  OWASP lists missing execution timeouts, maximum allocable memory, and third-party spending limits among the limits whose absence makes an API vulnerable, and advises rate limiting how often a client can interact with the API; the lab's bulkhead and timeout are the delivery-plane versions.
- Broken object level authorization (OWASP API1:2023): every endpoint id in a path must be checked against the caller's tenant, and a foreign id must return the same `404` as a missing one.
  The lab's `test_api_replay_is_tenant_scoped_bounded_and_refuses_disabled_endpoints` asserts the two responses are identical.
- Authenticity: sign every delivery, with a per-endpoint secret (the spec says "Reusing keys across customers can lead to security issues"), support two secrets during rotation, and never put credentials in the URL (GitHub: do not include API keys or other authentication credentials in the payload URL).
- Replay attacks on the consumer: the timestamp is inside the signed string, and the consumer rejects stale ones; the platform's own replay API must therefore sign with a fresh timestamp, which the lab does.
- HTTPS: enforce `https` and certificate verification at registration and delivery; GitHub verifies certificates by default and recommends leaving that on, and the spec notes that signatures give authenticity but not confidentiality.
- Slow and hostile responders: the total timeout, not only the connect timeout, must be enforced; a responder that trickles bytes can hold a worker for the full timeout on every attempt, which is precisely what the lanes and breaker bound.
- Input validation at the control plane: `extra="forbid"` on request models, a pattern for endpoint ids, a maximum URL length, and `422` problem documents that do not echo attacker-controlled strings back unescaped.
  The lab meets this only for its own `422` (a blocked destination); a schema failure such as `limit=1001` returns FastAPI's default `application/json` body `{"detail": [...]}`, which includes the rejected value as `"input": 1001`, so a production control plane needs a `RequestValidationError` handler that emits a problem document.
- Secrets in logs: attempt logs must store status, latency, and a truncated response body, never the signing secret or the `webhook-signature` of other tenants.

## The principal's view

The decision is whether to run this platform at all.
Building it buys control of isolation and cost attribution at the price of owning an SSRF-exposed, multi-tenant, at-least-once system that pages you when other companies' servers misbehave.
Buying it (a managed webhook service) transfers the operations and shifts the question to data residency, per-tenant observability, and the exit path; either way, adopt the Standard Webhooks headers so that customers' verification code is portable.

The architecture decision a staff-plus engineer makes is the isolation unit.
Per-endpoint lanes with a per-tenant bulkhead are the cheapest unit that fixes the common failure, a single bad endpoint; per-tenant dedicated cells are what a large customer buys; shuffle-sharded cells are what you do when tenants are many and hostile ones are possible.
Weights are a commercial decision as much as a technical one, and the organizational trade-off is who owns them: a platform team that sets `tenant_cap` and weights by plan tier needs a customer-visible SLO (time to first attempt, percentage delivered within the schedule) to defend those numbers, and a support process for the tenant whose lane is open.

Offer something other than webhooks.
For customers who cannot keep up, who are behind a firewall, or who need ordering, a pull API (polling or a cursor-based events endpoint), or delivery into their own queue (Stripe documents sending events directly to Amazon EventBridge or Azure Event Grid), removes the slow-consumer problem from your fleet.
Webhooks remain the right default for low-latency notification with a thin payload, where the consumer fetches the resource if it needs more; the spec itself lays out the thin versus full payload trade-off, with thin payloads giving better performance and being "more future proof".
Choose a durable stream or a queue instead when the consumer is internal, ordering matters, or the volume per consumer is high enough that per-event HTTP overhead dominates.

The decision to avoid: promising ordering or exactly-once.
Both promises force head-of-line blocking or global coordination, and both break at the first retry.
State at-least-once, give the consumer the `webhook-id`, and make the replay API and the failed-delivery view first-class, because they are how customers recover without a support ticket.

## Interview questions

> [!question] L5: A customer received the same webhook twice and their handler charged a card twice, so is the platform wrong and what do you change?
>
> > [!success]- Answer
> > The platform is within contract: delivery is at-least-once, and a lost acknowledgement (the consumer processed the event but the response timed out) forces a retry.
> > Every retry carries the same `webhook-id` and a new `webhook-timestamp`, so the consumer's fix is to record processed `webhook-id` values and skip repeats, or to make the handler idempotent.
> > The platform's job is to keep the id stable across retries and replays and to document it (Standard Webhooks, "Webhook metadata"; GitHub keeps `X-GitHub-Delivery` on redelivery).
> > RFC 9110 Section 9.2.2 says a client should not automatically retry a non-idempotent method unless it can detect that the request is idempotent, and the id is how that detection works.
> >
> > Follow-up: How long should the consumer keep processed ids, and what bounds it?

> [!question] L5: Predict the output: with tenants `a` (weight 1) and `b` (weight 3) both backlogged on one worker at unit cost, what are the first 12 delivery starts?
>
> > [!success]- Answer
> > `abbbabbbabbb`.
> > Under deficit round robin a tenant that can run keeps the head of the ring until its deficit drops below one, and a weight-3 tenant is credited 3 each time it comes around.
> > In the lab's test the first 40 starts split 10 for `a` and 30 for `b`.
> > A tenant with nothing runnable has its deficit reset to zero, so it cannot bank credit while idle.
> >
> > Follow-up: What changes in the sequence if cost is charged by observed latency instead of by count, and who can game that?

> [!question] L6: Why does one slow customer endpoint hurt other tenants on a shared worker pool, and what is the minimum design that stops it?
>
> > [!success]- Answer
> > An attempt to a slow endpoint holds a worker for the full timeout, so the damage is measured in worker-seconds.
> > In the lab, 200 queued deliveries to an endpoint that times out at 10 s on 8 workers delay a healthy tenant by about 250 s in a shared FIFO, and by at most 1.52 s with lanes and caps.
> > The minimum design is a lane per endpoint with an in-flight cap, a per-tenant in-flight cap, and fair scheduling across tenants.
> > Fair scheduling alone is not enough, because it orders who gets the next free worker but does not limit how long a worker is held.
> >
> > Follow-up: Where does the 1.52 s come from, and what would you change to reduce it for the healthy tenant?

> [!question] L6: Debug this API: `POST /v1/tenants/{tenant}/endpoints/{id}/replay` takes the tenant from the path, returns `403` for another tenant's key, and enqueues every failed message since a date in one call, so what is wrong?
>
> > [!success]- Answer
> > Three defects.
> > The tenant must come from the authenticated credential, not the path, or a caller can name any tenant (OWASP API1:2023, Broken Object Level Authorization).
> > `403` for a foreign endpoint versus `404` for a missing one is an existence oracle, so both should return the same `404`.
> > An unbounded replay lets one caller enqueue millions of deliveries that compete with live traffic (OWASP API4:2023), so the API needs a bounded window, a `limit` with a `truncated` flag, an idempotent enqueue of terminal messages only, and a separate low-priority class with its own concurrency cap.
> > The lab returns `202` with `{"enqueued", "skipped", "truncated"}` and `409` for a disabled endpoint.
> >
> > Follow-up: A customer wants "replay everything from last Tuesday", which is 4 million messages; what does the API return and how does it progress?

> [!question] L6: When sizing the worker fleet for 50,000 events per second, what do you compute first, and why is the answer not simply deliveries per second?
>
> > [!success]- Answer
> > Compute deliveries per second (events times fan-out), then concurrency by Little's law, `L = lambda x W`, using a mean that includes the slow tail.
> > With 50,000 events per second at 100 ms the lab's arithmetic gives 5,000 in flight, and if 1% of deliveries sit in a 10 s timeout the mean becomes 0.199 s and the requirement 9,950, about 1.99 times as much.
> > So the fleet must be sized for degraded latency, and timeouts, breakers, and per-tenant caps are what keep that bound true.
> > With a fan-out of 3 the same figures triple, which is an assumption in this note, not a measurement.
> >
> > Follow-up: Which of your caps would you lower first during an incident, and what does that trade away?

> [!question] L6: Why are retries stored as `not_before` timestamps instead of sleeping in the worker, and what does jitter add to that?
>
> > [!success]- Answer
> > A sleeping worker is an occupied slot, so concurrency would scale with failure rate times backoff; a stored timestamp costs one row and zero workers.
> > Jitter breaks the synchronization of failures that share a cause: with jitter 0 the lab's 100 simultaneous failures all retry at one instant, with 20% jitter they spread over more than 50 distinct instants.
> > The spec recommends exponential backoff over multiple days with jitter, and AWS's analysis shows jitter removes the clusters that plain exponential backoff leaves.
> >
> > Follow-up: A customer asks for the retry schedule to be exactly the one in your docs; what do you promise?

> [!question] L7: Your SSRF validator rejects private addresses when a customer saves a URL, yet an attacker still reaches your metadata service, so how?
>
> > [!success]- Answer
> > The customer controls DNS, so the name resolves to a public address at registration and to `169.254.169.254` or `127.0.0.1` later (DNS rebinding), or returns a mixed answer set where only one address is internal.
> > A redirect from a public URL to an internal address does the same without any DNS trick.
> > The fix is to resolve once per attempt, reject the whole answer set if any address is blocked, dial the vetted literal, treat `3xx` as failure, and put workers behind an egress proxy in a private subnet; Smokescreen does the resolution check at proxy level.
> > In the lab a rebinding host registers successfully and then every attempt is `blocked` with zero transport calls.
> >
> > Follow-up: What do you do about customers who need to call an allow-listed internal address, such as a private-link service?

> [!question] L7: A large customer demands per-key ordering and exactly-once delivery. What do you offer?
>
> > [!success]- Answer
> > Neither as stated.
> > Exactly-once across an HTTP boundary is impossible to guarantee without the consumer cooperating, because the acknowledgement can be lost; offer at-least-once with a stable `webhook-id` and a consumer-side idempotency pattern.
> > Per-key ordering forces a failing message to block everything behind it for that key, which gives up lane isolation for that key, so offer it as an explicit opt-in endpoint type with its own limits, or offer a pull API with a cursor.
> > In the lab a single failed retry already reorders deliveries (`m2` before `m1`), which is the default contract Stripe also documents.
> >
> > Follow-up: How would you build the ordered mode so that one stuck message cannot hold a worker?

> [!question] L7+: How do you keep a hostile or unlucky tenant from degrading a cell shared by thousands of tenants, beyond per-tenant caps?
>
> > [!success]- Answer
> > Assign each tenant to a shuffle shard, a small random subset of workers, so two tenants rarely share the same subset.
> > With 8 workers and 2-worker shards there are 28 shards and a problem tenant affects 1/28 of the service; with 2,048 virtual servers and shards of 4, AWS counts 730 billion combinations for Route 53.
> > Shuffle sharding limits the blast radius but does not replace the caps, because inside a shard the pool is still shared, and AWS notes it keeps service uninterrupted only "if the requestors are fault tolerant and can work around this (with retries for example)".
> > Add a path to move a tenant that triggers its own breaker to dedicated or quarantine capacity.
> >
> > Follow-up: How do you rebalance shards without breaking per-endpoint lane state?

> [!question] L7+: When should the platform disable an endpoint, and how does that interact with the breaker and with replay?
>
> > [!success]- Answer
> > The breaker is a short-timescale control that protects workers: it opens after consecutive failures and probes with one attempt.
> > Disabling is a long-timescale control that protects storage and retry cost, and it should start only after sustained failure; Svix disables after 5 days of failure and starts the clock only after failures spread over at least 12 hours within 24 hours, and notifies the customer.
> > A `410 Gone` is an explicit request to stop and disables immediately.
> > Replay on a disabled endpoint should return `409`, and re-enabling resets the breaker so the backlog is replayed under the replay class cap, not as a burst.
> >
> > Follow-up: What do you tell a customer whose endpoint was disabled during an outage that was your fault?

## Related

Prerequisites: [[System-Design-Drill-Multi-Tenant-Global-Rate-Limiter-and-Quota-Gateway]]

Next: [[System-Design-Drill-Multi-Model-Streaming-AI-Gateway-with-TPM-Quotas]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/08-Microservices-and-Messaging]], [[Webhook-Sender-Architecture-Standard-Webhooks-Signatures-and-Fan-Out]], [[Webhook-Consumer-Engineering-Signature-Verification-Replay-Windows-and-Idempotency]], [[Preventing-SSRF-API7-2023-DNS-Pinning-and-Private-CIDR-Socket-Guards]], [[System-Design-Drill-Ledger-and-Payment-Processing-API-with-Idempotency-and-Webhooks]], [[Case-Study-Webhook-Self-DDoS-and-Cloud-Metadata-SSRF-Exploit]], [[Project-5-Transactional-Outbox-and-Signed-Webhook-Delivery-Engine-with-OpenTelemetry]], [[SLIs-SLOs-Error-Budgets-and-Multi-Window-Burn-Rate-Alerting]], [[The-Staff-Principal-and-Distinguished-API-Engineering-Bar]]

- Lab: `labs/tests/f25_interview_drills_and_design_reviews/test_system_design_drill_high_fan_out_webhook_and_event_delivery_platform.py`

## Further reading

- Standard Webhooks 1.0.0 specification: the header names, the signed string, the retry table, and the status code handling this note implements.
- RFC 9110 Section 10.2.3, Section 15.4, Section 15.5.11, Section 15.6.4, and Section 9.2.2: `Retry-After`, redirects, `410`, `503`, and why a `POST` retry needs an idempotency signal.
- RFC 6585 Section 4: the definition of `429 Too Many Requests` and its optional `Retry-After`.
- RFC 2104: HMAC, the construction under the `v1` signature.
- RFC 9457 Section 3: the problem details object used for the blocked-destination `422`, the `404`, and the `409` responses.
- Shreedhar and Varghese, "Efficient Fair Queueing using Deficit Round Robin" (SIGCOMM 1995): the O(1) fair scheduler behind the tenant ring.
- AWS Architecture Blog, "Exponential Backoff And Jitter": the measured argument for jitter and the Full, Equal, and Decorrelated comparison.
- AWS Builders' Library, "Workload isolation using shuffle-sharding": the blast-radius arithmetic behind cell assignment.
- Stripe webhooks documentation, "Event delivery behaviors": retry window, resend limits, and the ordering and duplicate contract of a large sender.
- GitHub Docs, "Best practices for using webhooks" and "Redelivering webhooks": the 10 s timeout, the 3-day redelivery window, and delivery id stability.
- Shopify webhook delivery documentation: the 1 s and 5 s timeouts, the 8 retries, and subscription deletion.
- Svix retry and FIFO endpoint documentation: the schedule, the endpoint disable rule, the replay and recover operations, and the throughput cost of strict ordering in a managed sender.
- Smokescreen README: how a production sender centralizes and filters egress.
- OWASP API Security Top 10 2023, API1 and API4: the object-level authorization and resource consumption risks this design answers; the SSRF entry (API7) is covered by the sibling note.
- CVE-2021-22214: a real webhook SSRF in GitLab, for the pitfall it illustrates.
