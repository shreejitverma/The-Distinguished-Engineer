---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://martinfowler.com/bliki/CircuitBreaker.html"
  - "https://resilience4j.readme.io/docs/circuitbreaker"
  - "https://github.com/Netflix/Hystrix/wiki/How-it-Works"
  - "https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/circuit_breaking"
  - "https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/outlier"
  - "https://sre.google/sre-book/addressing-cascading-failures/"
  - "https://pragprog.com/titles/mnee2/release-it-second-edition/"
  - "https://sre.google/sre-book/handling-overload/"
  - "https://sre.google/sre-book/table-of-contents/"
  - "https://github.com/Netflix/Hystrix/wiki/Configuration"
  - "https://github.com/Netflix/Hystrix"
  - "https://www.envoyproxy.io/docs/envoy/latest/api-v3/config/cluster/v3/outlier_detection.proto"
  - "https://kubernetes.io/docs/tasks/run-application/horizontal-pod-autoscale/"
  - "https://www.rabbitmq.com/docs/confirms"
  - "https://docs.python.org/3/library/enum.html#enum.StrEnum"
  - "https://docs.python.org/3/library/asyncio-sync.html"
  - "https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/"
---

# Circuit Breaker Internals: Closed, Open, and Half-Open State Transitions, Sliding Failure Windows, and Why Naive Circuit Breakers Cause Blackhole Outages

> [!summary] Claim
> A circuit breaker is a stateful client-side proxy that prevents cascading failures by short-circuiting downstream calls during outages, but naive implementations that use unpartitioned failure counters, misclassify deterministic client errors as infrastructure outages, or permit unbounded half-open probes transform minor localized degradations into catastrophic, self-sustaining blackhole outages across entire service topologies.

Part of [Resilience Rate Limiting and Idempotency](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: A three-state finite state machine (`CLOSED`, `OPEN`, `HALF_OPEN`) tracks downstream execution outcomes across a sliding window, tripping to `OPEN` when the failure rate exceeds a threshold over a minimum call volume, and transitioning after a cool-off duration to `HALF_OPEN` to meter trial probe requests before closing or reopening.
- Contract rule: An open circuit breaker in front of an HTTP API should short-circuit immediately with `503 Service Unavailable` (RFC 9110 Section 15.6.4) and a `Retry-After` header carrying the remaining cool-off as an integer `delay-seconds` value (RFC 9110 Section 10.2.3); the RFC says only that the server MAY send `Retry-After` with a `503`, so sending it is this note's house rule, not a protocol requirement.
- Trap: Coarse-grained, tenant-agnostic circuit breaking allows a single tenant sending poisoned requests that trigger downstream `500 Internal Server Error` crashes to trip the shared breaker, blackholing all traffic from healthy tenants.
- Portability fact: In-process circuit breakers rely on local atomic variables or asynchronous event-loop locks (`asyncio.Lock`), which isolate execution only within a single worker process; distributed multi-replica architectures must choose between local per-replica state machines that fragment failure sample sizes and centralized Redis limiters that add network round-trip overhead; this note's lab was run under CPython `3.14.6` on macOS 27.3 arm64 (as of 2026-11).
- When not to use it: Do not use circuit breakers for distributed rate limiting or load shedding (use [[Rate-Limiting-Algorithms-Token-Bucket-Leaky-Bucket-and-Sliding-Window]] and [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]]), for managing concurrent upstream execution limits (use [[Adaptive-Concurrency-Limits-Littles-Law-Vegas-and-Gradient2]]), for retry storm prevention (use [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]]), or for asynchronous message queue consumers where dead-letter queues and consumer backoff are appropriate.

## Mental model

```mermaid
stateDiagram-v2
    [*] --> CLOSED
    CLOSED --> OPEN: Failure Rate >= Threshold<br/>AND Total Calls >= Min Volume
    OPEN --> HALF_OPEN: Cool-off Duration Elapsed<br/>(recovery_timeout)
    HALF_OPEN --> OPEN: Any Probe Fails<br/>OR Probe Error Threshold Reached
    HALF_OPEN --> CLOSED: Consecutive Probe Successes >= Threshold<br/>(Reset Sliding Window)
    HALF_OPEN --> HALF_OPEN: Concurrency Capped Probes In Flight<br/>(Excess Calls Rejected 503)
```

In the `CLOSED` state, all outbound requests pass through to the downstream service while call outcomes are recorded in a sliding window.
If the failure rate exceeds the configured threshold and the sample volume meets the minimum threshold, the circuit trips to `OPEN`.
While `OPEN`, the circuit breaker intercepts all calls locally, failing immediately with HTTP `503 Service Unavailable` and setting the `Retry-After` header to the remaining cool-off time.
Once the cool-off timer expires, the breaker transitions to `HALF_OPEN`, where a strictly limited concurrency budget of trial probe requests is admitted to test downstream recovery.
If any probe encounters a transport or infrastructure error, the breaker immediately re-opens and resets the cool-off timer.
If the required number of consecutive trial probes succeed, the breaker transitions back to `CLOSED`, clears its sliding window, and resumes normal traffic flow.

## How it works

### Finite state machine transitions and formal invariants

The circuit breaker pattern, popularized by Michael Nygard in *Release It!* (2007, 2nd ed. 2018) and summarized by Martin Fowler's 2014 bliki entry, acts as an automatic safety switch placed in the execution path between an API caller and a remote dependency.
The state machine maintains three primary operational states governed by strict mathematical invariants:

1. `CLOSED`: The dependency is assumed healthy.
Calls pass unimpeded to the remote socket.
The breaker maintains a sliding window $W$ of length $N$ recording binary outcomes $x_i \in \{0, 1\}$, where $1$ denotes a failure and $0$ denotes a success.
The failure rate $R_f$ is computed as:
$$R_f = \frac{\sum_{i=1}^{|W|} x_i}{|W|}$$
The transition to `OPEN` occurs if and only if:
$$|W| \ge V_{\min} \quad \text{and} \quad R_f \ge \Theta_f$$
where $V_{\min}$ is the minimum volume threshold (`min_volume_threshold`) and $\Theta_f$ is the failure rate threshold (`failure_rate_threshold`, typically $0.50$).

2. `OPEN`: The dependency is assumed unavailable.
The state machine records the transition timestamp $t_{\text{open}}$.
All incoming calls are immediately aborted locally without allocating socket descriptors, sending HTTP frames, or consuming upstream threadpool slots.
The breaker enforces a cool-off duration $T_{\text{reset}}$ (`recovery_timeout`).
For any call arriving at timestamp $t$, the remaining wait duration is:
$$\Delta t_{\text{retry}} = \max\left(0, T_{\text{reset}} - (t - t_{\text{open}})\right)$$
If $\Delta t_{\text{retry}} > 0$, the call is rejected immediately with an exception or HTTP `503 Service Unavailable` containing `Retry-After: ceil(\Delta t_{\text{retry}})`.
When $t - t_{\text{open}} \ge T_{\text{reset}}$, the circuit transitions to `HALF_OPEN`.

3. `HALF_OPEN`: The dependency is being probed for recovery.
The breaker permits a strictly capped concurrency of probe requests $C_{\text{probe}} \le K_{\max}$ (typically $1$ or $2$).
If concurrent requests arrive while active probes equal $K_{\max}$, the excess requests are short-circuited with `503 Service Unavailable` to prevent overwhelming a fragile downstream service during startup.
The state machine tracks consecutive probe successes $S_{\text{probe}}$.
The state transitions are defined as:
$$\text{State}(t+1) = \begin{cases} \text{OPEN}, & \text{if any probe fails } (x_{\text{probe}} = 1) \\ \text{CLOSED}, & \text{if } S_{\text{probe}} \ge S_{\min} \\ \text{HALF\_OPEN}, & \text{otherwise} \end{cases}$$
When transitioning from `HALF_OPEN` to `CLOSED`, the sliding window $W$ is completely flushed, giving the dependency a clean statistical slate.

### Sliding failure windows: count-based ring buffers versus bucketed time windows

Implementations track failure metrics using two primary data structures:

```
Count-Based Ring Buffer (Capacity N = 8):
Index:     [ 0 ][ 1 ][ 2 ][ 3 ][ 4 ][ 5 ][ 6 ][ 7 ]
Outcomes:  [ 0 ][ 0 ][ 1 ][ 0 ][ 1 ][ 1 ][ 0 ][ 0 ] -> Failures = 3, Total = 8, Rate = 37.5%
Pointer:                                  ^ (head advances modulo N)

Time-Based Bucketed Window (Duration = 60s, 6 Buckets of 10s):
Bucket:    [00-10s][10-20s][20-30s][30-40s][40-50s][50-60s]
Calls:     [  120 ][  140 ][   90 ][  110 ][  130 ][  150 ]
Failures:  [    2 ][    1 ][    0 ][    4 ][   80 ][   95 ] -> Sliding Eviction of Oldest Bucket
```

In a count-based sliding window (such as Resilience4j `COUNT_BASED`, which its documentation describes as "a circular array of N measurements"), outcomes are recorded in an array of size $N$.
When the buffer fills, new entries overwrite the oldest entries via circular indexing `index = (index + 1) % N`.
Memory usage is bounded at $O(N)$ and time complexity is $O(1)$ per operation.
However, count-based windows suffer from time-dilation distortion: if an API experiences a burst of failures during an incident at 02:00 UTC followed by a traffic drop to 1 request per hour, the historic failures remain in the buffer for hours or days, keeping the failure rate artificially elevated long after downstream recovery.

In a time-based sliding window (such as Netflix Hystrix rolling statistics, `metrics.rollingStats.timeInMilliseconds = 10000` split into `metrics.rollingStats.numBuckets = 10` by default, or Resilience4j `TIME_BASED`, "a circular array of N partial aggregations (buckets)" of one epoch second each), time is divided into discrete buckets (for example, 10 buckets of 1 second each for a 10-second window).
Each bucket aggregates the total requests, failures, and timeouts recorded during its interval.
As real time advances, buckets older than the window horizon are pruned.
This ensures that transient network spikes naturally age out, reflecting current dependency health.
The lab's `SlidingWindow` is a third variant: a count-capped `deque` of timestamped outcomes that, when `window_duration_seconds` is set, evicts entries older than the horizon on every snapshot and recounts failures on every snapshot, so each recorded call costs $O(N)$ rather than $O(1)$.

### The minimum volume threshold invariant

A frequent implementation error in custom circuit breakers is evaluating the failure rate percentage without enforcing a minimum request volume threshold.
Consider a service with $\Theta_f = 0.50$ (50% failure threshold) and a 100-slot window.
If the service starts up or experiences low traffic, and the first request fails due to a cold-start DNS timeout:
$$|W| = 1, \quad \text{failures} = 1, \quad R_f = 100\%$$
Without a minimum volume threshold $V_{\min}$, the circuit trips to `OPEN` on the very first call.
Until $|W| \ge V_{\min}$, the breaker remains in `CLOSED` regardless of failure percentage.
Rate-based implementations gate evaluation on volume: Hystrix `circuitBreaker.requestVolumeThreshold` defaults to 20, Resilience4j `minimumNumberOfCalls` defaults to 100, and Envoy's success-rate outlier detection requires `success_rate_request_volume` (default 100) requests per host per interval.
Envoy's `consecutive_5xx` detector (default 5) has no volume gate, because it counts a run of consecutive errors rather than a rate.

### Half-open probing mechanics and probe concurrency caps

When the cool-off period expires, naive circuit breakers switch to `HALF_OPEN` and allow all incoming requests to pass through until an execution completes.
In high-throughput microservices handling 2,000 requests per second, about 100 concurrent coroutines or threads ($2000 \times 0.05$) can enter the downstream service in the first 50 milliseconds of `HALF_OPEN`.
This causes the Half-Open Thundering Herd: a downstream database or service recovering from an out-of-memory restart is immediately crushed by a wall of concurrent traffic, forcing it back into failure and re-opening the breaker.

To prevent this, a robust circuit breaker enforces an active probe concurrency cap (`half_open_max_probes`, typically $1$ or $2$).
The breaker uses an internal semaphore or counter:
1. When a call arrives in `HALF_OPEN`, it attempts to acquire a probe permit.
2. If `active_probes < half_open_max_probes`, `active_probes` is incremented, and the call is dispatched to the downstream dependency.
3. If `active_probes >= half_open_max_probes`, the call is immediately rejected with `ProbeConcurrencyExceededError` and an HTTP `503` status.
4. When the probe call finishes, `active_probes` is decremented inside a mutual exclusion lock.
5. If the probe succeeded, `consecutive_successes` increments; once it reaches `half_open_success_threshold`, the circuit transitions to `CLOSED`.
6. If the probe failed, the circuit trips immediately to `OPEN`, setting a fresh cool-off duration.

In the lab, a probe-cap rejection is raised after the cool-off has already elapsed, so its computed `retry_after` is clamped to `0.001` and `CircuitBreakerMiddleware` rounds it up to `Retry-After: 1`.
Production libraries close differently: Hystrix lets "the next single request" through and closes on its success, while Resilience4j admits `permittedNumberOfCallsInHalfOpenState` (default 10) calls and closes only if the failure rate over those calls is below `failureRateThreshold`, rather than counting consecutive successes as the lab does.

### Slow calls, ignored outcomes, lazy transitions, and cancelled probes

Failure is not only an exception.
Resilience4j also counts slow calls: a call longer than `slowCallDurationThreshold` (default 60000 ms) is "slow", and the breaker opens when the slow-call percentage reaches `slowCallRateThreshold` (default 100, so it is effectively off until lowered).
A dependency that answers every request in 40 seconds has a 0% error rate and still exhausts your worker pool, which is why a latency-blind breaker misses the most common brown-out.
The lab breaker has no slow-call counter; in the lab, put a deadline around the call and let the timeout exception count as a failure (see [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]]).
Resilience4j also separates three outcomes: `recordExceptions` counts a failure, `ignoreExceptions` is "neither a failure nor a success" and is not written to the window, and everything else is a success.
The lab's `is_failure_predicate` only has success and failure, so an ignored outcome must be modelled by not calling `record_result`.

The `OPEN` to `HALF_OPEN` transition is lazy in both Resilience4j and the lab.
Resilience4j documents `automaticTransitionFromOpenToHalfOpenEnabled` (default `false`): with `false` "the transition to HALF_OPEN only happens if a call is made, even after waitDurationInOpenState is passed", and with `true` a background thread watches all breakers.
The lab's `CircuitBreaker.state` property reports `HALF_OPEN` as soon as the timeout elapses, while the stored `_state` flips only in `acquire_permission`, so a breaker nobody calls never changes stored state.

A half-open probe can also be cancelled or hang.
`asyncio.CancelledError` derives from `BaseException`, so an `except Exception` block does not see it, and a naive breaker leaks the probe permit: with `half_open_max_probes = 1` every later call is rejected and the breaker latches half-open until restart.
Resilience4j bounds this with `maxWaitDurationInHalfOpenState`, whose default `0` means the breaker "would wait infinitely in HalfOpen State until all permitted calls have been completed".
The lab fixes the cancellation case with `release_permission` (below); it does not bound a probe that hangs without being cancelled, so always run the probe under a deadline.

### Error classification: infrastructure unavailability versus application errors

A circuit breaker must only trip on infrastructure failures, transport disconnects, and server-side unavailability.
It must never trip on deterministic client errors or semantic application responses:

```
Response Classification Decision Matrix:
Transport Error (ECONNREFUSED, ETIMEDOUT, DNS) ------> TRIP BREAKER (Count as Failure)
HTTP 502 Bad Gateway ---------------------------------> TRIP BREAKER (Count as Failure)
HTTP 503 Service Unavailable -------------------------> TRIP BREAKER (Count as Failure)
HTTP 504 Gateway Timeout -----------------------------> TRIP BREAKER (Count as Failure)
HTTP 500 Internal Server Error (Unhandled Exception) -> CONDITIONAL (Check Error Type)
HTTP 429 Too Many Requests ---------------------------> DO NOT TRIP (Downstream Rate Limit)
HTTP 400 Bad Request ---------------------------------> DO NOT TRIP (Client Error)
HTTP 401 Unauthorized / 403 Forbidden ----------------> DO NOT TRIP (Client Error)
HTTP 404 Not Found -----------------------------------> DO NOT TRIP (Client Error)
HTTP 422 Unprocessable Content -----------------------> DO NOT TRIP (Client Error)
```

1. Transport and Gateway Failures:
Socket connection refusals (`ECONNREFUSED`), connect timeouts (`ConnectTimeout`), read timeouts (`ReadTimeout`), connection resets (`ECONNRESET`), and upstream gateway errors (`502 Bad Gateway`, `503 Service Unavailable`, `504 Gateway Timeout` per RFC 9110 Section 15.6) signify transport unreachability and must increment the failure counter.

2. Client-Side Errors (HTTP 4xx):
Status codes such as `400 Bad Request`, `401 Unauthorized`, `403 Forbidden`, `404 Not Found`, and `422 Unprocessable Content` (RFC 9110 Section 15.5) indicate that the client transmitted an invalid request, lacked authentication, or referenced a missing entity.
The downstream server processed the request correctly according to protocol semantics.
Counting 4xx responses as circuit breaker failures enables external clients to trip internal circuit breakers at will by issuing batches of invalid requests.

3. Downstream Rate Limiting (HTTP 429):
When a downstream provider returns `429 Too Many Requests` (RFC 6585 Section 4), the downstream server is operational and actively protecting its capacity via rate limiting.
If an upstream circuit breaker treats `429` as an infrastructure failure, a minor quota throttle triggers a full circuit trip, escalating a partial throttle into a total blackhole outage.
The client should respect the downstream `Retry-After` header without tripping its circuit breaker.

### Why naive circuit breakers cause blackhole outages

The industry widespread adoption of circuit breakers has revealed several catastrophic failure modes where the pattern actively creates or worsens outages:

#### 1. The Poison Pill Blackhole and Tenant-Agnostic Breakers
In multi-tenant SaaS platforms, multiple customer organizations share upstream microservice instances.
If an upstream service wraps a downstream dependency in a single, unpartitioned circuit breaker instance, failures from all tenants are pooled into one sliding window.
Suppose Tenant A submits a malformed query or poisoned payload that triggers an unhandled edge-case bug in the downstream service, returning `500 Internal Server Error`.
Tenant A retries the request rapidly.
Within seconds, the failure rate in the shared sliding window exceeds 50%, tripping the breaker to `OPEN`.
Once the circuit is `OPEN`, every subsequent request from Tenant B, Tenant C, and all other completely healthy tenants is intercepted and rejected with `503 Service Unavailable`.
A single poisoned payload from one customer successfully blackholes the entire platform for all customers.

#### 2. The Poison Pill Latch in Half-Open State
When asynchronous background worker queues (such as Celery or Dramatiq) process jobs through a circuit breaker, a failing message is typically retried.
When the circuit breaker trips to `OPEN`, message processing pauses.
When the breaker enters `HALF_OPEN`, the worker pops the next message off the queue to serve as the trial probe.
If the consumer rejects the message with requeue (RabbitMQ, for example, returns a requeued message to its original queue position where possible), the exact same poisoned message that caused the initial crash is dispatched as the probe.
The downstream dependency crashes again, returning a failure.
The circuit breaker immediately trips back to `OPEN` for another 60 seconds.
This loop repeats indefinitely, locking the entire processing pipeline in an inescapable blackhole state until an engineer manually purges the queue.

#### 3. The Horizontal Autoscaler Death Spiral
Modern cloud services rely on Kubernetes Horizontal Pod Autoscalers (HPA) driven by CPU utilization or request rate (RPS).
When a downstream service degrades and an upstream circuit breaker trips to `OPEN`, the upstream service stops sending all traffic downstream.
The downstream service's incoming RPS drops to zero, and its CPU utilization plummets to near-idle.
The Kubernetes HPA observes near-zero load and, once its scale-down stabilization window (default 300 seconds) has passed, scales the downstream deployment down toward its configured minimum (for example, from 40 pods down to 2 pods; the default scale-down policy is a single `Percent` policy of 100 per 15 seconds, so the target can drop straight to its minimum, per the Kubernetes HPA docs).
The death spiral therefore needs the breaker to stay open, including repeated reopen cycles, for longer than the stabilization window; a single 30-second cool-off does not trigger it on default HPA settings.
When the upstream circuit breaker cool-off timer expires, the breaker transitions to `HALF_OPEN` and then `CLOSED`, suddenly releasing the entire accumulated backlog of production traffic onto the downscaled 2-pod cluster.
The 2 remaining pods are instantly overwhelmed, crash with out-of-memory errors, and trip the circuit breaker back to `OPEN`.
This creates a permanent anti-phase oscillation between the autoscaler and the circuit breaker.

#### 4. The Multi-Instance Mesh Outlier Synchronization Problem
In a microservice deployment with 500 independent client pods calling a backend cluster, each client pod maintains its own in-memory circuit breaker.
When the downstream backend experiences a brief hiccup, all 500 client pods trip to `OPEN` at approximately the same time.
Their cool-off timers are configured with the identical static duration (for example, `recovery_timeout = 30s`).
At second 30, all 500 client pods transition to `HALF_OPEN` simultaneously.
Even if each pod allows only $K_{\max} = 1$ probe request, the recovering downstream cluster is struck by an instantaneous synchronized spike of 500 probe requests at the exact same millisecond.
Without decorrelated jitter applied to the cool-off window, distributed circuit breakers synchronize into a thundering herd.

## Numbers and limits

The operational boundaries of production circuit breaker implementations are derived from primary documentation and lab measurements:

The library columns are documented defaults (as of 2026-11); the "Author guidance" column is a judgment call with no external source.

| Parameter / Metric | Resilience4j Default | Netflix Hystrix Default | Envoy Outlier Detection | Author guidance (unsourced) | Source / Verification |
|---|---|---|---|---|---|
| Sliding window type | `COUNT_BASED` (circular array) | Rolling buckets (10 x 1s) | Per-`interval` sweep plus consecutive-error counters | Time-based (or count with TTL) | Resilience4j CircuitBreaker docs; Hystrix Configuration wiki; Envoy outlier docs |
| Sliding window size | 100 calls (`slidingWindowSize`) | 10 seconds (`metrics.rollingStats.timeInMilliseconds`) | 10 seconds (`interval`) | 50-100 calls or 10-60s | Same |
| Failure rate threshold | 50% (`failureRateThreshold`) | 50% (`errorThresholdPercentage`) | 85% (`failure_percentage_threshold`; enforcement off by default, `enforcing_failure_percentage = 0`) | 40% - 60% | Same |
| Minimum volume threshold | 100 calls (`minimumNumberOfCalls`) | 20 requests (`requestVolumeThreshold`) | 100 requests per host per interval (`success_rate_request_volume`) and 5 hosts (`success_rate_minimum_hosts`) | 20 - 50 calls | Same |
| Cool-off duration | 60 seconds (`waitDurationInOpenState`) | 5 seconds (`sleepWindowInMilliseconds`) | 30 seconds (`base_ejection_time`), multiplied per consecutive ejection, capped by `max_ejection_time` (default 300s) | 10s - 30s with +/- 25% jitter | Same |
| Half-open admission | 10 calls (`permittedNumberOfCallsInHalfOpenState`) | 1 request ("the next single request") | N/A (no half-open; an ejected host returns to service when its ejection time is satisfied) | 1 - 3 calls | Same |
| Half-open close rule | Failure rate over the permitted calls below threshold | That single request succeeds | N/A | 2 - 5 consecutive calls | Same |
| Consecutive 5xx ejection | N/A | N/A | 5 consecutive errors (`consecutive_5xx`) | 3 - 5 consecutive errors | Envoy `outlier_detection.proto` |
| Maximum ejection percentage | N/A | N/A | 10% of cluster hosts (`max_ejection_percent`) | 10% - 20% max | Envoy `outlier_detection.proto` |
| Lab `CircuitBreaker.call` overhead, `CLOSED` | Not measured (JVM) | Not measured (JVM) | N/A | n/a | 5.9 - 6.9 us/call over a bare `await` (3 runs x 200,000 calls), CPython 3.14.6, macOS 27.3 arm64; command in the note below |
| Lab `CircuitBreaker.call` fast-fail, `OPEN` | Not measured (JVM) | Not measured (JVM) | N/A | n/a | 1.6 - 2.8 us/call including raising and catching `CircuitBreakerOpenError`, same runs |

The two lab rows were measured with a throwaway script that awaits a trivial coroutine 200,000 times bare, through `breaker.call` while `CLOSED`, and through `breaker.call` after `force_open()`, run as `uv run --frozen python bench.py` from `labs/`; the numbers include `asyncio.Lock` acquisition and the O(N) failure count in `SlidingWindow.snapshot`, so they grow with `window_size`.

## Portability

Circuit breaker execution characteristics across Python runtimes, server implementations, and network protocols:

| Runtime / Layer | Version Matrix | State Machine Concurrency Model | Support Status | Authoritative Notes and Constraints |
|---|---|---|---|---|
| CPython 3.12 | `3.12.16` | Event loop lock (`asyncio.Lock`) | Expected, not executed | Lab matrix not run (lab checks paused 2026-11-11); the lab uses only stdlib features present since 3.11 (`enum.StrEnum` was added in 3.11). |
| CPython 3.13 | `3.13.18` | Event loop lock (`asyncio.Lock`) | Expected, not executed | Lab matrix not run (lab checks paused 2026-11-11); same stdlib surface as 3.12. |
| CPython 3.14 | `3.14.6` | Event loop lock (`asyncio.Lock`) | Supported | Lab execution environment; 12 unit tests passed in 0.59s on macOS 27.3 arm64 (as of 2026-11). |
| CPython 3.15 | `3.15.2` | Event loop lock (`asyncio.Lock`) | Expected, not executed | Lab matrix not run (lab checks paused 2026-11-11). |
| CPython 3.15 Free-Threaded | `3.15.2t` | Multi-threaded race hazard | Conditional, not executed | `asyncio.Lock` is not thread-safe and serializes only coroutines on one event loop; a breaker shared across OS threads without the GIL (PEP 703) needs a `threading.Lock`. |
| Starlette | `1.10.0` | Middleware interception | Supported | Exercised by `test_asgi_middleware_integration`: `CircuitBreakerMiddleware` returns `503` with `Content-Type: application/problem+json`, an RFC 9457 body with a generic `detail`, and an integer `Retry-After`. |
| FastAPI | `0.162.0` | Dependency or Middleware | Not exercised | Installed in the lab venv but not used by this note's tests; FastAPI is a Starlette subclass, so the same ASGI middleware applies. |
| Uvicorn | `0.54.0` | Per-worker isolated breaker | Not exercised | With `--workers N`, each worker is a separate process, so in-memory breaker state is never shared across workers. |
| Hypercorn | `0.18.0` | Per-worker isolated breaker | Not exercised | Same per-process isolation with `--workers N`; under the Trio worker class `asyncio.Lock` does not work and the lab breaker would need an `anyio` lock. |
| Granian | `2.8.7` | Per-worker isolated breaker | Not exercised | For ASGI and RSGI, Granian rejects `blocking_threads > 1` (granian 2.8.7 granian/server/common.py, `AbstractServer.serve`: "Blocking threads > 1 is not supported on ASGI and RSGI"), so each worker runs the app on one Python thread and `asyncio.Lock` suffices; state is still per worker. |
| HTTP/1.1 | RFC 9112 | Ordinary response | Specification | The short-circuit is a normal `503` response with `Retry-After`; nothing requires closing the connection. |
| HTTP/2 | RFC 9113 | Ordinary response on one stream | Specification | The `503` is sent as `HEADERS` and `DATA` on the request's stream; no `RST_STREAM` is involved and other streams on the connection are unaffected. |
| HTTP/3 | RFC 9114 (QUIC) | Ordinary response on one stream | Specification | Same as HTTP/2: a normal response on the request's QUIC stream, independent of other streams. |

## Worked example

The runnable lab implementation is available at [implementation](../labs/src/api_labs/f16_resilience_rate_limiting_and_idempotency/circuit_breaker.py) and verified by unit tests at [test](../labs/tests/f16_resilience_rate_limiting_and_idempotency/test_circuit_breakers_state_machines_half_open_probing_and_when_not_to_use_them.py).

Below is the core state machine implementation featuring sliding-window failure tracking, half-open probe concurrency capping, and tenant isolation:

```python
# Simplified excerpt from labs/src/api_labs/f16_resilience_rate_limiting_and_idempotency/circuit_breaker.py
from collections import deque
from enum import StrEnum
import math
import time
from typing import Any, Callable, Coroutine, NamedTuple, TypeVar
import asyncio

T = TypeVar("T")

class CircuitState(StrEnum):
    CLOSED = "closed"
    OPEN = "open"
    HALF_OPEN = "half_open"

class CircuitBreakerOpenError(Exception):
    def __init__(self, message: str, retry_after: float) -> None:
        super().__init__(message)
        self.message = message
        self.retry_after = retry_after

class ProbeConcurrencyExceededError(CircuitBreakerOpenError):
    pass

class CircuitBreaker:
    def __init__(
        self,
        name: str = "default",
        failure_rate_threshold: float = 0.5,
        recovery_timeout: float = 30.0,
        min_volume_threshold: int = 10,
        half_open_max_probes: int = 1,
        half_open_success_threshold: int = 2,
        window_size: int = 100,
        is_failure_predicate: Callable[[Exception | Any], bool] | None = None,
    ) -> None:
        self.name = name
        self.failure_rate_threshold = failure_rate_threshold
        self.recovery_timeout = recovery_timeout
        self.min_volume_threshold = min_volume_threshold
        self.half_open_max_probes = half_open_max_probes
        self.half_open_success_threshold = half_open_success_threshold
        self.is_failure_predicate = is_failure_predicate or (lambda r: isinstance(r, Exception))

        self._buffer: deque[tuple[float, bool]] = deque(maxlen=window_size)
        self._state = CircuitState.CLOSED
        self._opened_at: float = 0.0
        self._lock = asyncio.Lock()
        self._half_open_active_probes: int = 0
        self._half_open_consecutive_successes: int = 0

    @property
    def state(self) -> CircuitState:
        if self._state == CircuitState.OPEN:
            if time.monotonic() - self._opened_at >= self.recovery_timeout:
                return CircuitState.HALF_OPEN
        return self._state

    async def acquire_permission(self) -> None:
        async with self._lock:
            now = time.monotonic()
            if self._state == CircuitState.OPEN:
                if now - self._opened_at >= self.recovery_timeout:
                    self._state = CircuitState.HALF_OPEN
                    self._half_open_active_probes = 0
                    self._half_open_consecutive_successes = 0
                else:
                    remaining = max(0.001, self.recovery_timeout - (now - self._opened_at))
                    raise CircuitBreakerOpenError(f"Circuit breaker '{self.name}' is OPEN", retry_after=remaining)

            if self._state == CircuitState.HALF_OPEN:
                if self._half_open_active_probes >= self.half_open_max_probes:
                    remaining = max(0.001, self.recovery_timeout - (now - self._opened_at))
                    msg = f"Circuit breaker '{self.name}' probe concurrency limit reached ({self.half_open_max_probes})"
                    raise ProbeConcurrencyExceededError(msg, retry_after=remaining)
                self._half_open_active_probes += 1

    async def record_result(self, result_or_exc: Exception | Any) -> None:
        is_failure = self.is_failure_predicate(result_or_exc)
        async with self._lock:
            now = time.monotonic()
            if self._state == CircuitState.HALF_OPEN:
                self._half_open_active_probes = max(0, self._half_open_active_probes - 1)
                if is_failure:
                    self._state = CircuitState.OPEN
                    self._opened_at = now
                    self._half_open_consecutive_successes = 0
                else:
                    self._half_open_consecutive_successes += 1
                    if self._half_open_consecutive_successes >= self.half_open_success_threshold:
                        self._state = CircuitState.CLOSED
                        self._buffer.clear()
                        self._half_open_consecutive_successes = 0
                return

            if self._state == CircuitState.CLOSED:
                self._buffer.append((now, is_failure))
                total = len(self._buffer)
                failures = sum(1 for _, fail in self._buffer if fail)
                if total >= self.min_volume_threshold and (failures / total) >= self.failure_rate_threshold:
                    self._state = CircuitState.OPEN
                    self._opened_at = now
```

The cancellation handling is excerpted verbatim from the same lab file (the lab file also wires the `CircuitBreakerMiddleware` the same way):

```python
    async def release_permission(self) -> None:
        """Return a half-open probe permit without recording an outcome.

        A call cancelled mid-flight (``asyncio.CancelledError`` is a ``BaseException``) is
        neither a success nor a failure; without this the permit leaks and a breaker whose
        ``half_open_max_probes`` is 1 rejects every later call forever.
        """
        async with self._lock:
            if self._state == CircuitState.HALF_OPEN:
                self._half_open_active_probes = max(0, self._half_open_active_probes - 1)

    async def call(
        self,
        func: Callable[..., Coroutine[Any, Any, T]],
        *args: Any,
        **kwargs: Any,
    ) -> T:
        """Execute an asynchronous function wrapped by this circuit breaker."""
        await self.acquire_permission()
        try:
            result = await func(*args, **kwargs)
        except Exception as exc:
            await self.record_result(exc)
            raise
        except BaseException:
            await asyncio.shield(self.release_permission())
            raise
        else:
            await self.record_result(result)
            return result
```

`test_cancelled_half_open_probe_releases_its_permit` cancels a hanging half-open probe and asserts the next call is admitted and closes the breaker; that test was added in this review and, because lab mutation checks are paused (2026-11-11), it has not been run against a broken implementation.

The test below demonstrates how tenant partitioning prevents the blackhole outage where a single tenant's errors crash a shared gateway:

```python
# Simplified excerpt from labs/tests/f16_resilience_rate_limiting_and_idempotency/test_circuit_breakers_state_machines_half_open_probing_and_when_not_to_use_them.py
@pytest.mark.unit
@pytest.mark.asyncio
async def test_tenant_partitioned_breaker_isolates_failure() -> None:
    registry = TenantCircuitBreakerRegistry(
        breaker_factory=lambda tenant: CircuitBreaker(
            name=f"tenant-{tenant}",
            failure_rate_threshold=0.5,
            min_volume_threshold=5,
            recovery_timeout=30.0,
        )
    )

    async def gateway_call(tenant_id: str) -> str:
        breaker = await registry.get(tenant_id)
        if tenant_id == "bad-tenant":
            async def failing_worker() -> None:
                raise RuntimeError("poison pill 500")
            await breaker.call(failing_worker)
            return "unreached"
        else:
            async def healthy_worker() -> str:
                return f"success for {tenant_id}"
            return await breaker.call(healthy_worker)

    # Bad tenant sends 5 consecutive errors, tripping only its own breaker
    for _ in range(5):
        with pytest.raises(RuntimeError):
            await gateway_call("bad-tenant")

    bad_breaker = await registry.get("bad-tenant")
    assert bad_breaker.state == CircuitState.OPEN

    # Healthy tenant is completely unaffected
    for _ in range(3):
        res = await gateway_call("good-tenant")
        assert res == "success for good-tenant"

    good_breaker = await registry.get("good-tenant")
    assert good_breaker.state == CircuitState.CLOSED
```

### Captured test execution output

The following output was captured by executing pytest from `labs/` against the lab test module under CPython `3.14.6` on macOS 27.3 arm64 (`uname -sr`: `Darwin 27.3.0`) on 2026-11-26; absolute paths are shortened to `labs` and the repeated test-module path prefix is removed from each test id:

```text
$ uv run --frozen pytest tests/f16_resilience_rate_limiting_and_idempotency/test_circuit_breakers_state_machines_half_open_probing_and_when_not_to_use_them.py -v
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- labs/.venv/bin/python
cachedir: .pytest_cache
hypothesis profile 'default'
rootdir: labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 12 items

test_closed_state_normal_flow_and_sliding_window PASSED [  8%]
test_min_volume_threshold_prevents_premature_tripping PASSED [ 16%]
test_open_state_fast_fails_with_retry_after PASSED [ 25%]
test_transition_to_half_open_after_cool_off PASSED [ 33%]
test_half_open_concurrency_cap_rejects_excess_probes PASSED [ 41%]
test_cancelled_half_open_probe_releases_its_permit PASSED [ 50%]
test_half_open_success_recovers_to_closed PASSED [ 58%]
test_half_open_failure_immediately_reopens PASSED [ 66%]
test_client_errors_do_not_trip_circuit PASSED [ 75%]
test_naive_global_breaker_blackholes_healthy_tenants PASSED [ 83%]
test_tenant_partitioned_breaker_isolates_failure PASSED [ 91%]
test_asgi_middleware_integration PASSED [100%]

============================== 12 passed in 0.59s ==============================
```

## Pitfalls

> [!warning] Pitfall 1: Unpartitioned Circuit Breaker Cross-Tenant Blackhole
> - Trigger: Wrapping a downstream shared service in a single global circuit breaker across all tenant traffic.
> - Symptom: A single malicious or misconfigured tenant triggers an unhandled `500 Internal Server Error` in downstream business logic; the failure rate exceeds 50%, tripping the breaker and immediately returning HTTP 503 to all completely healthy tenants across the entire enterprise.
> - Fix: Partition circuit breakers by tenant ID or customer tier using a `TenantCircuitBreakerRegistry`, or partition by independent failure domains (such as downstream cluster shard or database partition ID); see [[Bulkhead-Isolation-and-Per-Dependency-Resource-Partitioning]].

> [!warning] Pitfall 2: Classifying Client 4xx or Rate-Limit 429 as Infrastructure Failures
> - Trigger: Registering any non-2xx HTTP response or unhandled client exception as a failure in the circuit breaker sliding window.
> - Symptom: An external credential stuffing attack or malformed API request campaign generates thousands of HTTP `401 Unauthorized` or `422 Unprocessable Content` responses; the circuit breaker interprets this as downstream infrastructure failure and trips to `OPEN`, severing legitimate user traffic.
> - Fix: Supply an explicit `is_failure_predicate` that excludes all HTTP 4xx status codes (RFC 9110 Section 15.5); specifically treat `429 Too Many Requests` (RFC 6585 Section 4) as a rate-limiting signal to back off, never as an infrastructure fault that trips a breaker.

> [!warning] Pitfall 3: The Horizontal Autoscaler Scale-Down Death Spiral
> - Trigger: Deploying client-side circuit breakers upstream of an auto-scaling cluster managed by Kubernetes Horizontal Pod Autoscaler (HPA) using RPS or CPU metrics.
> - Symptom: During an outage, the breaker opens; downstream incoming RPS drops to zero; the HPA scales down pods from 50 to the minimum replica count of 2; when the breaker enters half-open and closes, the full unthrottled load slams into the 2 remaining pods, immediately crashing them and re-tripping the breaker in an endless loop.
> - Fix: Enforce a high minimum replica count on critical downstream services, lengthen the HPA scale-down stabilization window beyond the default `stabilizationWindowSeconds: 300` for dependencies whose outages outlast it, and use adaptive concurrency limits or smooth client-side throttling instead of binary all-or-nothing circuit breaking; see [[Adaptive-Concurrency-Limits-Littles-Law-Vegas-and-Gradient2]].

> [!warning] Pitfall 4: Half-Open Thundering Herd and Probe Flooding
> - Trigger: Failing to enforce strict concurrency limits on trial probes during the `HALF_OPEN` state.
> - Symptom: The moment a circuit transitions to `HALF_OPEN`, hundreds of concurrent inbound requests are dispatched downstream simultaneously; the recovering database or cache, which is still warming up its internal caches or establishing connection pools, collapses under the surge.
> - Fix: Enforce a strict concurrency cap ($K_{\max} = 1$ or $2$) in `HALF_OPEN` using an atomic semaphore, short-circuiting all surplus concurrent requests with `503 Service Unavailable` until the trial probes definitively succeed or fail.

> [!warning] Pitfall 5: Statistical Dilution in High-Replica Microservice Fleets
> - Trigger: Deploying client-side in-memory circuit breakers with high `min_volume_threshold` (for example, 100 calls) across a fleet of 500 client pods where each pod handles only 2 requests per minute to a specific downstream dependency.
> - Symptom: A severe downstream outage occurs, but no individual client pod receives enough calls within its local window to satisfy the volume threshold; none of the client breakers trip, and the downstream service continues to receive an overwhelming stream of failing requests.
> - Fix: Use a detector that needs no volume, such as Envoy Outlier Detection `consecutive_5xx` (default 5) bounded by `max_ejection_percent` (default 10%), or move breaking to a shared proxy tier (a central egress or front proxy) that sees many clients' traffic; a per-pod sidecar Envoy still sees only its own pod's traffic, so a sidecar mesh does not by itself fix dilution; see [[Bulkhead-Isolation-and-Per-Dependency-Resource-Partitioning]].

> [!warning] Pitfall 6: Leaked Half-Open Probe Permit
> - Trigger: A custom breaker releases the probe permit only in `except Exception` and `else` paths, and a half-open probe is cancelled (client disconnect, `asyncio.timeout`, task group shutdown) or never returns.
> - Symptom: After the outage ends the breaker never closes; every request gets the probe-cap `503` and the downstream sees zero traffic, so dashboards show a healthy dependency behind a permanently unavailable service.
> - Fix: Release the permit on `BaseException` without recording an outcome (the lab's `release_permission`), run every probe under a deadline, and expose a half-open timeout like Resilience4j `maxWaitDurationInHalfOpenState` (default `0`, which waits indefinitely).

Evidence note: no public software postmortem attributing an outage to a breaker blackhole was found and verified for this review (a web search returned only electrical-utility incidents), so pitfalls 1 to 5 rest on the documented behavior of Resilience4j, Envoy, Kubernetes, and the AWS Builders' Library statement quoted in the principal's view, plus the lab tests; they are mechanisms, not cited incidents.

## Security and robustness

### Denial of service via poison pill injection

An attacker who discovers an input payload that triggers an unhandled downstream exception (`500 Internal Server Error`, uncaught database serialization abort, or memory exhaustion) can weaponize a naive circuit breaker to orchestrate an amplified Denial of Service (DoS).
By sending a sustained drip of the poisoned payload (for example, 10 requests every 5 seconds), the attacker keeps the failure rate above the tripping threshold.
If the circuit breaker is shared across multiple API endpoints or multiple customer accounts, the entire downstream service is blackholed for all users.
To defend against this vulnerability:
1. Enforce rigorous schema validation at the edge before any downstream dispatch occurs, rejecting malformed structures with `422 Unprocessable Content` (which does not increment circuit failure counters).
2. Classify errors rigorously: unhandled 500 exceptions caused by payload validation failures must be mapped to application errors and excluded from the infrastructure circuit breaker.
3. Partition circuit breakers by tenant ID, API key identity, or customer tier to isolate malicious actors from innocent callers.

### Timing attacks and information leakage in short-circuit responses

When a circuit breaker short-circuits an execution in the `OPEN` state, it returns within microseconds, whereas normal executions take tens or hundreds of milliseconds.
Furthermore, returning detailed internal error payloads (such as `"Circuit breaker 'billing-db-shard-4' is OPEN"`) leaks internal topology, database sharding keys, and infrastructure failure states to external adversaries.
To harden the API perimeter:
1. Return sanitized RFC 9457 Problem Details responses that conceal internal dependency names:
   ```json
   {
     "type": "https://errors.example.com/service-unavailable",
     "title": "Service Unavailable",
     "status": 503,
     "detail": "The service is temporarily unavailable. Please retry after the duration specified in the Retry-After header."
   }
   ```
2. Populate the `Retry-After` header with a whole number of seconds: RFC 9110 Section 10.2.3 defines `delay-seconds` as a non-negative decimal integer, so a floating-point offset is not even valid syntax, and rounding up also denies callers a high-resolution view of internal recovery cycles.
   The lab middleware sends `max(1, ceil(retry_after))` and a fixed generic `detail`, and `test_asgi_middleware_integration` asserts that the breaker name does not appear in the response body.

## The principal's view

At the staff-plus and principal engineering level, the decision to deploy circuit breakers must be evaluated with extreme skepticism.
While popular in distributed systems literature, binary all-or-nothing circuit breaking is often an architectural anti-pattern in modern cloud architectures.

### Google SRE client-side adaptive throttling as an alternative

Chapter 21 of the *Google SRE Book* ("Handling Overload", Alejandro Forero Cuervo) describes client-side throttling, a graded alternative to a binary breaker; that chapter does not mention circuit breakers, and no mention was found in Chapter 22 ("Addressing Cascading Failures", Mike Ulrich) either, so the comparison below is this note's analysis, not Google's stated position.
A binary breaker is a step function: when it opens, the load it sends drops from 100% to 0%, and when it closes, load jumps back, which is the root of the herd and autoscaler failure modes above.

Client-side throttling as the SRE book describes it:
Each client maintains a rolling metric of outbound requests attempted (`requests`) and successful responses accepted by the backend (`accepts`).
When the backend begins rejecting traffic, the client dynamically computes a probabilistic drop rate $P_{\text{drop}}$:
$$P_{\text{drop}} = \max\left(0, \frac{\text{requests} - K \times \text{accepts}}{\text{requests} + 1}\right)$$
where $K$ is the accepts multiplier; the book says clients may issue requests "until `requests` is K times as large as `accepts`" and that Google "generally prefer[s] the 2x multiplier".
With $K = 2$, as long as the backend accepts at least half of the client's requests ($K \times \text{accepts} \ge \text{requests}$), $P_{\text{drop}} = 0$ and no requests are throttled.
When the backend degrades, the client probabilistically drops a fraction of its outgoing requests locally, smoothly matching downstream capacity without binary blackholes.

Amazon's Builders' Library, in "Timeouts, retries, and backoff with jitter", is the clearest primary-source skepticism: "circuit breakers introduce modal behavior into systems that can be difficult to test, and can introduce significant addition time to recovery" (sic), and it prefers a local retry token bucket that lets all calls retry while tokens last (see [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]]).
The two critiques are separate: modal behavior means the code path that runs during an outage is rarely exercised in production, and slow recovery means a breaker keeps rejecting for at least its cool-off after the dependency is healthy.

### Decision matrix: when to use circuit breakers versus alternative patterns

```
Failure Scenario                    | Recommended Architecture             | Why Circuit Breakers Fail
------------------------------------|--------------------------------------|-----------------------------------------
Third-party REST API with hard SLA  | Circuit Breaker with Fallback Cache  | Fails fast; serves stale cached responses
Overloaded internal microservice    | Adaptive Concurrency Limits (Vegas) | Breaker causes violent all-or-nothing drops
Downstream database failover (10s)  | Retry Budgets with Jittered Backoff  | Breaker blackholes healthy reads during drop
Tenant-specific downstream errors   | Partitioned Bulkheads + Rate Limits  | Global breaker blackholes innocent tenants
Asynchronous message processing     | Consumer Backoff + Dead-Letter Queue | Breaker creates permanent poison-pill lock
Heterogeneous downstream hosts      | Envoy Outlier Detection (Ejection)   | Breaker drops entire cluster instead of 1 host
```

### Operational runbooks and emergency override controls

A circuit breaker deployed in production without an administrative bypass mechanism is an operational hazard.
During complex cascading failures, circuit breakers frequently get stuck in continuous `OPEN` loops due to false-positive thresholds or unrecoverable probe timing.
Every production circuit breaker must expose:
1. Dynamic runtime configuration via distributed configuration flags (Consul, etcd, LaunchDarkly) allowing operators to modify `failure_rate_threshold` and `recovery_timeout` without redeploying code.
2. A manual override switch supporting `force_closed` (forcing calls through regardless of error metrics) and `force_open` (deliberately shedding all downstream traffic during maintenance).
3. OpenTelemetry metric emissions (illustrative names, not OpenTelemetry semantic conventions) recording `circuit_breaker_state` (0 = Closed, 1 = Open, 2 = Half-Open), `circuit_breaker_transitions_total`, and `circuit_breaker_rejections_total` tagged by dependency and tenant.

## Interview questions

> [!question] L5: What are the three core states of a circuit breaker, and what conditions trigger the transitions between them?
>
> > [!success]- Answer
> > A circuit breaker operates as a finite state machine with `CLOSED`, `OPEN`, and `HALF_OPEN` states.
> > In `CLOSED`, calls pass through to the downstream service while call outcomes are recorded in a sliding window.
> > If the failure rate exceeds the configured threshold over a minimum sample volume, the breaker transitions to `OPEN`.
> > In `OPEN`, calls are short-circuited locally with an immediate error or HTTP `503 Service Unavailable`.
> > After a configured cool-off duration elapses, the breaker transitions to `HALF_OPEN`.
> > In `HALF_OPEN`, a limited number of trial probe requests are sent downstream; if they succeed, the breaker transitions back to `CLOSED`, but if any probe fails, it immediately returns to `OPEN`.
> >
> > Follow-up: Why must a circuit breaker enforce a minimum call volume threshold before evaluating its failure rate percentage?

> [!question] L6: Predict the output: A circuit breaker has `min_volume_threshold = 4`, `failure_rate_threshold = 0.50`, `recovery_timeout = 10s`, and a count-based window of capacity 4. Calls occur in the sequence: Fail, Fail, Success, Fail, Fail. At what call does the circuit trip to `OPEN`, and what state is the breaker in after call 3?
>
> > [!success]- Answer
> > The breaker remains in the `CLOSED` state after call 3.
> > After call 1 (Fail), total calls = 1, which is less than `min_volume_threshold` (4), so the breaker remains `CLOSED`.
> > After call 2 (Fail), total calls = 2, which is less than 4, so it remains `CLOSED` despite a 100% failure rate.
> > After call 3 (Success), total calls = 3, which is less than 4, so it remains `CLOSED`.
> > After call 4 (Fail), total calls = 4 (meeting the minimum volume), with 3 failures out of 4 (failure rate = 75%, exceeding the 50% threshold), so call 4 trips the circuit to `OPEN`.
> > Call 5 fails fast immediately with `CircuitBreakerOpenError` without reaching the downstream service.
> >
> > Follow-up: What would happen if the window capacity were 10 instead of 4, and 6 successful calls had occurred prior to these failures?

> [!question] L6: Debug this API: An upstream checkout service uses a circuit breaker protecting its payment gateway. During a marketing campaign, the payment gateway scales up and maintains a 0.2% error rate, but the checkout service suddenly experiences a 100% outage returning HTTP 503 to all users. Downstream payment CPU is at 3%. What is the root cause?
>
> > [!success]- Answer
> > The root cause is an error classification bug where client-side validation errors (HTTP `400 Bad Request` or `422 Unprocessable Content`) or downstream rate-limiting responses (HTTP `429 Too Many Requests`) are being recorded as failures by the circuit breaker.
> > During the marketing campaign, invalid coupon codes or card validation errors surged, generating large volumes of 4xx responses.
> > The circuit breaker naively counted all non-2xx responses as infrastructure failures.
> > Because the failure rate exceeded the tripping threshold, the breaker opened, blackholing all checkout traffic despite the payment gateway being healthy and near-idle.
> > The fix is to filter the failure predicate so only transport errors, connection timeouts, and gateway failures (502, 503, 504) increment the failure counter.
> >
> > Follow-up: How would you distinguish an infrastructure HTTP 500 from an unhandled business logic exception in a downstream API?

> [!question] L6: What is the Half-Open Thundering Herd problem, and how does probe concurrency capping prevent it?
>
> > [!success]- Answer
> > When a circuit breaker cool-off timer expires, naive implementations transition to `HALF_OPEN` and allow all incoming requests to pass through until the first response returns.
> > In high-traffic services, hundreds or thousands of concurrent requests arrive during the round-trip latency of the first request.
> > This floods the struggling downstream service with an instantaneous burst of traffic, immediately re-crashing it.
> > Probe concurrency capping resolves this by restricting active executions in `HALF_OPEN` to a strict limit (typically 1 or 2).
> > Any concurrent requests arriving while active probes equal the limit are immediately fast-failed with `503 Service Unavailable` and a `Retry-After` header.
> >
> > Follow-up: Should the cool-off timer reset to its base value or use exponential backoff with jitter when a half-open probe fails?

> [!question] L7: Why can client-side adaptive throttling (Google SRE book, Chapter 21) and Envoy host outlier detection be better choices than a traditional binary circuit breaker?
>
> > [!success]- Answer
> > Traditional circuit breakers introduce step-function discontinuities that swing traffic between 100% and 0%, causing thundering herds and autoscaling deadlocks.
> > Furthermore, client-side circuit breakers operate on the aggregate upstream service, meaning a single failing host or a single bad partition causes the client to drop traffic to all healthy hosts in the cluster.
> > Envoy Outlier Detection solves this by operating per-host, ejecting only the specific misbehaving backend instance from the load balancing pool while routing traffic to healthy peers.
> > Google SRE Adaptive Throttling replaces binary state switches with a smooth probabilistic drop curve based on the ratio of accepted requests to attempted requests.
> > This sheds only the surplus load that exceeds downstream capacity, preserving maximum possible service throughput without total blackholes.
> >
> > Follow-up: Under what specific architectural conditions is a classic binary circuit breaker still superior to adaptive throttling?

> [!question] L7: Explain how a client-side circuit breaker interacts with Kubernetes Horizontal Pod Autoscaling (HPA) to create a cascading collapse cycle, and how to design around it.
>
> > [!success]- Answer
> > When a downstream service degrades under load, the upstream circuit breaker trips to `OPEN`.
> > Upstream immediately ceases all network requests to the downstream service.
> > The downstream service's CPU and request metrics drop to near-zero.
> > The downstream Kubernetes HPA interprets this low utilization as absence of demand and scales down replicas to the minimum threshold.
> > When the upstream breaker's cool-off timer expires and transitions through half-open to closed, the full production load suddenly hits the downscaled cluster.
> > The few remaining pods are instantly overwhelmed, crash, and re-trip the upstream breaker, locking the system in an oscillating death spiral.
> > To prevent this, architects enforce high minimum replica floors on critical downstream deployments, lengthen the HPA scale-down stabilization window (the default is 300 seconds; raise it, for example to 600 seconds, for dependencies with long outages), and prefer adaptive concurrency limiting over binary circuit breaking.
> >
> > Follow-up: How can an upstream proxy convey backpressure to an autoscaler when its circuit breaker is actively shedding load?

> [!question] L7: In a multi-tenant microservices architecture, how does an unpartitioned circuit breaker enable cross-tenant denial of service, and what data structures provide tenant isolation without unbounded memory growth?
>
> > [!success]- Answer
> > When an upstream service shares a single circuit breaker across all tenants, a single tenant submitting poisoned requests that trigger downstream 500 errors pushes the shared failure rate over the threshold.
> > The breaker trips to `OPEN`, blackholing all subsequent requests from all innocent tenants.
> > To provide isolation, the service must maintain per-tenant circuit breaker instances using a registry.
> > However, maintaining unbounded in-memory state machines for millions of tenants introduces memory exhaustion vulnerabilities.
> > The solution is an LRU-evicted registry where circuit breakers for active tenants are kept in memory with a short time-to-live (TTL), while inactive tenants consume zero memory.
> > Furthermore, tenants can be mapped into coarse failure domains or hash buckets (bulkhead rings) so that memory usage remains strictly bounded at $O(B)$ where $B$ is the number of isolation buckets.
> >
> > Follow-up: How do you handle circuit breaker state when traffic is distributed across 500 stateless worker pods?

> [!question] L6: Compare count-based sliding windows versus time-based sliding windows: what are their memory, computational, and statistical decay trade-offs?
>
> > [!success]- Answer
> > A count-based sliding window records the outcomes of the last $N$ calls using a circular ring buffer.
> > It requires fixed $O(N)$ memory and $O(1)$ updates, making it computationally trivial.
> > Its major drawback is statistical distortion during low traffic: failures that occurred hours ago remain in the buffer until $N$ new requests arrive, preventing the breaker from closing.
> > A time-based sliding window divides a time interval into $M$ discrete buckets (for example, 10 buckets of 1 second).
> > It evicts expired buckets based on wall-clock time, ensuring that transient errors decay naturally regardless of traffic volume.
> > The trade-off is higher memory and complexity: it requires managing periodic bucket rotation, handling clock skew across worker threads, and aggregating metrics across buckets dynamically during rate evaluation.
> >
> > Follow-up: How does an unhandled leap second or monotonic clock discrepancy affect time-based bucket rotation?

## Related

Prerequisites: [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]]

Next: [[Adaptive-Concurrency-Limits-Littles-Law-Vegas-and-Gradient2]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/08-Microservices-and-Messaging]]

- Bulkhead Isolation: [[Bulkhead-Isolation-and-Per-Dependency-Resource-Partitioning]]
- Load Shedding and Queue Management: [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]]
- Rate Limiting Algorithms: [[Rate-Limiting-Algorithms-Token-Bucket-Leaky-Bucket-and-Sliding-Window]]
- Timeout Taxonomy and Deadlines: [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]]
- Lab: `labs/tests/f16_resilience_rate_limiting_and_idempotency/test_circuit_breakers_state_machines_half_open_probing_and_when_not_to_use_them.py`

## Further reading

- RFC 9110: HTTP Semantics (June 2022, https://www.rfc-editor.org/rfc/rfc9110.html). Defines HTTP `503 Service Unavailable` (Section 15.6.4) and the syntax for `Retry-After` headers (Section 10.2.3).
- RFC 6585: Additional HTTP Status Codes (April 2012, https://www.rfc-editor.org/rfc/rfc6585.html). Defines HTTP `429 Too Many Requests` (Section 4) and its relationship to downstream rate limiting.
- RFC 9457: Problem Details for HTTP APIs (July 2023, https://www.rfc-editor.org/rfc/rfc9457.html). Defines standardized JSON structures for returning machine-readable short-circuit error details.
- Michael T. Nygard: *Release It! Design and Deploy Production-Ready Software*, 2nd Edition (Pragmatic Bookshelf, 2018). The seminal text defining the Circuit Breaker pattern, stability antipatterns, and state machine transitions.
- Martin Fowler: "CircuitBreaker" (March 2014, https://martinfowler.com/bliki/CircuitBreaker.html). Authoritative architectural overview of circuit breaker state transitions and transparent proxy wrappers.
- Netflix Hystrix Wiki: "How it Works" and "Configuration" (https://github.com/Netflix/Hystrix/wiki/How-it-Works, https://github.com/Netflix/Hystrix/wiki/Configuration). Documents the single-request half-open probe, rolling statistics buckets, and the defaults in the table; Hystrix itself has been in maintenance mode since 1.5.18 and its README points new projects to Resilience4j.
- Resilience4j Documentation: "CircuitBreaker" (https://resilience4j.readme.io/docs/circuitbreaker). Technical specification for count-based and time-based ring buffer implementations and half-open state configuration.
- Envoy Proxy Architecture: "Circuit Breaking" and "Outlier Detection" (https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/circuit_breaking, https://www.envoyproxy.io/docs/envoy/latest/api-v3/config/cluster/v3/outlier_detection.proto). Distinguishes Envoy's per-cluster resource limits (connections, pending requests, requests, retries) from per-host outlier ejection, and lists the outlier defaults used above.
- Amazon Builders' Library: "Timeouts, retries, and backoff with jitter" (https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/). States the modal-behavior and slow-recovery cost of circuit breakers and the token-bucket retry alternative.
- Google SRE Book: Chapter 21, "Handling Overload" (Alejandro Forero Cuervo, https://sre.google/sre-book/handling-overload/). Defines client-side throttling and the client request rejection probability with the accepts multiplier `K`.
- Google SRE Book: Chapter 22, "Addressing Cascading Failures" (Mike Ulrich, https://sre.google/sre-book/addressing-cascading-failures/). Explains how overload and load shifting between clusters cascade, the failure mode breakers and throttling both try to contain.
