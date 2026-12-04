---
type: problem
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://sre.google/sre-book/addressing-cascading-failures/"
  - "https://sre.google/sre-book/handling-overload/"
  - "https://github.com/grpc/proposal/blob/master/A6-client-retries.md"
  - "https://twitter.github.io/finagle/guide/Clients.html#retries"
  - "https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://linkerd.io/2.15/tasks/configuring-retries/"
  - "https://raw.githubusercontent.com/grpc/proposal/master/A6-client-retries.md"
  - "https://www.envoyproxy.io/docs/envoy/latest/api-v3/config/cluster/v3/circuit_breaker.proto"
  - "https://www.envoyproxy.io/docs/envoy/latest/configuration/upstream/cluster_manager/cluster_stats"
  - "https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/circuit_breaking"
  - "https://www.envoyproxy.io/docs/envoy/latest/api-v3/config/route/v3/route_components.proto"
  - "https://raw.githubusercontent.com/twitter/finagle/develop/finagle-core/src/main/scala/com/twitter/finagle/service/RetryBudget.scala"
  - "https://builder.aws.com/content/3EumjoZascWd1oZiEgL8ORlv3qE/timeouts-retries-and-backoff-with-jitter"
  - "https://aws.amazon.com/message/5467D2/"
  - "https://azure.status.microsoft/en-us/status/history/"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://sigops.org/s/conferences/hotos/2021/papers/hotos21-s11-bronson.pdf"
  - "https://peps.python.org/pep-0703/"
---

# Why Multi-Hop Retries Multiply Traffic by K^N and How Per-Client Retry Token Ratios (Google SRE Retry Budgets) Stop Retry Storms

> [!summary] Claim
> Uncoordinated retries across an N-hop synchronous microservice call chain multiply downstream request volume exponentially by K^N, transforming transient downstream hiccups into terminal cascading outages; enforcing per-client retry budgets (capping retries to 10% of total requests) combined with letting exactly one layer of the chain retry caps total amplification at about 1.1x.

Part of [Resilience Rate Limiting and Idempotency](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: Every hop in a synchronous call chain that retries downstream failures multiplies traffic by the number of attempts `K`, causing an `N`-hop chain to generate `K^N` attempts against the leaf service.
- Contract rule: Exactly one layer retries a given failure, under a per-client retry budget that keeps retries below a fixed fraction of requests (Google SRE uses 10%); in token form each success earns a fraction of a token (e.g., 0.10), each retry spends one, and no retry is sent once tokens are exhausted.
- The trap: Configuring retries at every tier of a service mesh without cross-tier coordination causes minor database lock contention or garbage collection pauses to escalate into a self-sustaining retry storm.
- Portability fact: gRPC gRFC A6 standardizes client-side retry throttling via `retryThrottling` (`maxTokens` and `tokenRatio`), whereas Envoy enforces retry budgets under cluster circuit breakers via `budget_percent` and `min_retry_concurrency` (as of 2026-11).
- When not to use it: Do not use synchronous retries for non-idempotent state mutations without idempotency keys, nor for asynchronous message processing where dead-letter queues and delayed consumer redelivery provide backpressure.

## Mental model

```mermaid
flowchart TD
    subgraph Unbudgeted["Uncoordinated Multi-Hop Retries: K^N Explosion"]
        C1["Client Request<br/>(1 request)"] --> G1["API Gateway<br/>(3 attempts)"]
        G1 --> A1["Service A<br/>(3 x 3 = 9 attempts)"]
        A1 --> B1["Service B<br/>(9 x 3 = 27 attempts)"]
        B1 --> L1["Leaf Database<br/>(27 attempts total: 27x overload)"]
    end

    subgraph Budgeted["Google SRE Retry Budget + Outermost-Only Retry"]
        C2["Client Request<br/>(1 request)"] --> G2["API Gateway<br/>(Earns 10% Tokens)"]
        G2 -- "Budget Available: 1 retry" --> A2["Service A<br/>(Pass-Through: No Retries)"]
        A2 --> B2["Service B<br/>(Pass-Through: No Retries)"]
        B2 --> L2["Leaf Database<br/>(Capped at 1.1x Traffic: Stable)"]
        G2 -- "Budget Depleted" --> F2["Fail Fast: Drop Retries"]
    end
```

In an uncoordinated call graph, a transient failure at the leaf database causes each intermediate service to trigger its own local retry loop.
Because Service B retries 3 times for each request it receives from Service A, and Service A retries 3 times for each request it receives from the Gateway, attempts compound multiplicatively across the tiers.
A single client request explodes into `3^3 = 27` requests hitting the already struggling database, locking CPU cores and exhausting connection pools.
In the budgeted variant (the placement this note's lab models), intermediate services act as transparent pass-throughs without local retries, so only one layer retries.
The outermost gateway checks its local token balance before issuing a retry, which restricts total retries to a bounded ratio (such as 10%) of successful traffic.
When the database fails, the gateway spends its retry tokens and then drops further retries, so the database sees about 1.1x normal traffic and can recover.
Google SRE puts the single retrying layer immediately above the rejecting layer instead of at the edge; the bound is the same, and the trade-off is discussed under the outermost-caller invariant below.

## How it works

### The Mathematics of Multi-Hop Amplification (K^N)

Consider a synchronous call chain of depth `N`, denoted as `S_0 -> S_1 -> S_2 -> ... -> S_N`, where `S_0` is the edge caller (API Gateway) and `S_N` is the leaf dependency (such as a database or storage engine).
Suppose each service `S_i` is configured with an independent retry policy permitting `R` retries per failed invocation.
The maximum number of attempts sent by service `S_i` for a single incoming invocation is `K = R + 1`.

When the leaf service `S_N` experiences a complete or severe outage, service `S_(N-1)` executes up to `K` attempts for every invocation it receives, and then fails.
Service `S_(N-2)` sees that failure and invokes `S_(N-1)` up to `K` times, so each `S_(N-2)` invocation produces `K * K` leaf attempts.
By induction over the `N` retrying services `S_0` to `S_(N-1)`, the total number of attempts `T_leaf` dispatched against the leaf dependency for a single original client request is:

`T_leaf = K^N = (R + 1)^N`

In a realistic enterprise architecture with an API Gateway (`S_0`), an Aggregator Service (`S_1`), a Domain Microservice (`S_2`), and a Data Access Layer (`S_3`), the chain depth is `N = 3` downstream hops.
If each hop is configured with a common default of `R = 2` retries (`K = 3` attempts, the same as the Google SRE per-request budget of three attempts), the traffic hitting the leaf database is:

`T_leaf = 3^3 = 27` attempts per client request.

If developers configure `R = 3` retries (`K = 4` attempts), the amplification factor surges to the figure Google SRE Chapter 22 uses ("a single user action may create 64 attempts (4^3) on the database"):

`T_leaf = 4^3 = 64` attempts per client request.

If the incoming client traffic is 10,000 requests per second, a leaf slowdown causes the leaf tier to receive up to 640,000 requests per second.

```
Incoming Load: 10,000 req/sec
Hop 1 (Gateway):     10,000 req/sec received -> sends up to 40,000 req/sec downstream
Hop 2 (Aggregator):  40,000 req/sec received -> sends up to 160,000 req/sec downstream
Hop 3 (Domain Svc): 160,000 req/sec received -> sends up to 640,000 req/sec to Leaf DB
Total Amplification: 64x baseline traffic
```

### The Metastable Concurrency Death Spiral

Multi-hop amplification triggers what Bronson, Aghayev, Charapko, and Zhu named a metastable failure ("Metastable Failures in Distributed Systems", HotOS 2021), whose first case study (Section 2.1) opens: "One of the most common failure-sustaining mechanisms is request retries."
In their words, metastable failures "occur in open systems with an uncontrolled source of load where a trigger causes the system to enter a bad state that persists even when the trigger is removed", held there by a sustaining effect such as work amplification.
Their worked example: a web tier at 280 QPS issuing one retry per query after 1 s keeps sending 560 QPS to a database that serves under 100 ms only below 300 QPS, so after a 10 s network outage goodput stays at zero until load or the retry policy changes.

The feedback loop operates as follows:
1. A transient latency spike occurs at the leaf (e.g., a stop-the-world JVM garbage collection pause or database checkpointing lock).
2. Upstream caller timeouts expire while the leaf is still actively computing the original requests.
3. Upstream callers issue immediate retries, dispatching duplicate work to the leaf queue.
4. The leaf queue grows and worker thread pools saturate, so every request, original or retry, waits longer.
5. Because the leaf spends its compute resources servicing stale requests whose client deadlines have already expired, goodput collapses to near zero while utilization reaches 100%.
6. As latency increases across all callers, upstream services consume all available outbound sockets and ephemeral ports, cascading the outage backward toward the edge gateway.

### Google SRE Retry Budgets

To break the positive feedback loop of retry storms, Google SRE describes per-client retry budgets in Site Reliability Engineering, Chapter 21 ("Handling Overload", Alejandro Forero Cuervo), with further retry rules in Chapter 22 ("Addressing Cascading Failures", Mike Ulrich).
Instead of granting each client an unlimited right to retry errors, a retry budget treats the permission to retry as a scarce resource tied to the client's recent traffic.

Chapter 21 layers three controls:
1. A per-request retry budget of up to three attempts, after which the error goes back to the caller.
2. A per-client retry budget: "Each client keeps track of the ratio of requests that correspond to retries", and "a request will only be retried as long as this ratio is below 10%".
3. Retries happen only "at the layer immediately above the layer that is rejecting them"; that layer returns an "overloaded; don't retry" error upward so higher layers do not retry again.
Chapter 21 states that the per-client budget reduces the worst case from about 3x load (three attempts per request) to about 1.1x.
Chapter 22 adds a per-process alternative: "Consider having a server-wide retry budget. For example, only allow 60 retries per minute in a process".

Google describes the ratio rule, not a data structure.
The token bucket below is the equivalent formulation used by gRPC gRFC A6 and by this note's lab; it is this note's model, not text from the SRE book:
- The bucket has a maximum capacity `max_tokens` (e.g., 100 tokens).
- Each successful response deposits `token_ratio` tokens into the bucket (e.g., `0.10` tokens per success).
- Each retry attempt consumes `retry_cost` tokens (typically `1.0` token).
- A retry is only permitted if `available_tokens >= retry_cost`.
- If the service degrades and failure rate spikes, the token reserve drains rapidly.
- Once the budget is exhausted, retries are unconditionally suppressed, and errors are immediately surfaced to the caller.

```
Success -> Tokens += 0.10 (capped at max_tokens)
Retry   -> Tokens -= 1.00 (if Tokens >= 1.00, else REJECT RETRY)
```

During a major outage where 100% of downstream requests fail, a client that accumulated 10 tokens during a healthy period can execute at most 10 retries before being completely throttled.
Across 100 incoming requests during the outage, the client sends 100 initial requests plus at most 10 retries, strictly capping downstream traffic to 110 requests (an amplification factor of at most 1.10x).

### gRPC gRFC A6 Retry Throttling Specification

The gRPC project specifies client-side retry throttling in gRFC A6 ("gRPC Retry Design", Noah Eisen and Eric Gribkoff; status Implemented, last updated 2024-08-23).
In gRPC, retry throttling is configured in the service config under the `retryThrottling` object, and "The throttling is done per server name", not per method or per service:

```json
{
  "methodConfig": [{
    "name": [{"service": "com.example.OrderService"}],
    "retryPolicy": {
      "maxAttempts": 4,
      "initialBackoff": "0.1s",
      "maxBackoff": "1s",
      "backoffMultiplier": 2,
      "retryableStatusCodes": ["UNAVAILABLE"]
    }
  }],
  "retryThrottling": {
    "maxTokens": 10,
    "tokenRatio": 0.1
  }
}
```

Under gRFC A6, the throttler governs retries across all RPCs to that server name:
- The client keeps a `token_count` per server name, initially set to `maxTokens`.
- `maxTokens` "MUST be a JSON integer value in the range (0, 1000]".
- `tokenRatio` "MUST be a JSON floating point greater than 0"; decimal places beyond 3 are ignored (A6's example: `0.5466` is treated as `0.546`).
- Each failed RPC decrements `token_count` by 1, and each successful RPC increments it by `tokenRatio`, never above `maxTokens`.
- Throttling rule: when `token_count` is "less than or equal to the threshold, defined to be `(maxTokens / 2)`", retry attempts and further hedged RPCs are not sent; the first attempt of every RPC is always sent.
- When a retry is throttled, the failure status goes back to the caller application.
- Only RPCs that fail with a status in `retryableStatusCodes` (or `nonFatalStatusCodes` for hedging), or that receive pushback saying not to retry, count as failures; A6 says this "avoids conflating server failure with responses to malformed requests (such as the `INVALID_ARGUMENT` status code)".
- `maxAttempts` "MUST be a JSON integer value greater than 1", and "Values greater than 5 are treated as 5" by default.

### Envoy Proxy Cluster Retry Budgets

In modern service meshes, Envoy Proxy implements retry budgets as part of its Cluster Circuit Breakers configuration (`envoy.config.cluster.v3.CircuitBreakers.Thresholds.RetryBudget`):

```yaml
clusters:
  - name: order_backend
    connect_timeout: 0.25s
    type: STRICT_DNS
    circuit_breakers:
      thresholds:
        - priority: DEFAULT
          retry_budget:
            budget_percent:
              value: 20.0
            min_retry_concurrency: 3
```

Envoy evaluates retry budgets on in-flight concurrency rather than on request history (by default; see `budget_interval` below):
- `budget_percent`: "Specifies the limit on concurrent retries as a percentage of the sum of active requests and active pending requests"; "Defaults to 20%".
- `min_retry_concurrency`: "Specifies the minimum retry concurrency allowed for the retry budget. The limit on the number of active retries may never go below this number"; "Defaults to 3".
- The concurrent retry limit at any instant is therefore a floor, not a sum:
  `max_active_retries = max(min_retry_concurrency, (budget_percent / 100.0) * (active_requests + pending_requests))`
- `budget_interval` (present in the current docs, as of 2026-11) "Defaults to 0ms", in which case "only presently active and pending requests are considered".
- "If this field is set, the retry budget will override any configured retry circuit breaker" (the `max_retries` threshold, whose own default is 3 parallel retries).
- A retry denied by the budget or by the retry circuit breaker increments the cluster counter `upstream_rq_retry_overflow` ("Total requests not retried due to circuit breaking or exceeding the retry budget"), and the upstream failure is returned to the downstream client.
- Envoy's own architecture overview says: "In general we recommend using retry budgets".

### Twitter Finagle and Linkerd Leaky Bucket Budgets

Twitter Finagle ships a client-side retry budget as `com.twitter.finagle.service.RetryBudget` (finagle-core `RetryBudget.scala`, develop branch as of 2026-11).
Its default `RetryBudget()` "allows for about 20% of the total requests to be retried on top of a minimum number per second", parameterized by:
- `ttl`: "a time to live for deposited tokens" (default `DefaultTtl = 10.seconds`).
- `minRetriesPerSec`: "the minimum rate of retries allowed" (default `DefaultMinRetriesPerSec = 10`).
- `percentCanRetry`: "the percentage of requests that might be retried" (default literal `0.2`).
The implementation (`TokenRetryBudget`) is a leaky token bucket whose deposits expire after `ttl`: every request calls `deposit()`, adding `1000` tokens (`ScaleFactor`), and every retry calls `tryWithdraw()`, costing `1000 / percentCanRetry` tokens (`5000` by default), so five requests fund one retry.
A reserve of `minRetriesPerSec * ttl` retries (100 by default) lets new or low-traffic clients retry before they have deposits; the Finagle guide recommends sharing one budget between `RetryFilter` and `RequeueFilter` "to prevent retry storms".

Linkerd 2.x exposes the same three knobs on a ServiceProfile `retryBudget` (`retryRatio: 0.2`, `minRetriesPerSecond: 10`, `ttl: 10s` in the 2.15 docs): "By default, retries may add at most an additional 20% to the request load (plus an additional 10 "free" retries per second)", and only routes marked `isRetryable` are retried.
When the budget is spent, the failed response is returned instead of retried.

### The Outermost-Caller Invariant

The underlying rule is that exactly one layer of the call chain retries a given failure.
AWS states it directly: "our best practice is to retry at a single point in the stack", because "If each layer retries independently, the load on the database will increase 243x" (five layers of three attempts in Marc Brooker's example).
Google SRE Chapter 21 picks a specific layer: "requests should only be retried at the layer immediately above the layer that is rejecting them", and that layer returns "overloaded; don't retry" upward.
This note's lab models the other common placement, the outermost caller (the perimeter API Gateway or user client), which needs no error-type propagation but, in Brooker's words, "may waste work from previous calls" because a retry at the top replays every hop.
Either placement removes the multiplication; what is forbidden is two or more layers retrying the same failure.

When intermediate microservices retry downstream failures, they hide the failure from the caller while multiplying traffic exponentially.
If intermediate microservices require fault tolerance, they must use non-multiplying resilience patterns:
- Hedging: Sending an alternative request to an independent replica only when the 95th percentile latency expires, without nesting.
- Fallback: Returning cached data, degraded responses, or default state.
- Structured Error Propagation: Translating downstream errors into standardized status codes and returning immediately.

```
Perimeter (Gateway): Evaluates Retry Budget -> Retries once if budget allows.
Intermediate Svc A:  Transparent Pass-Through -> Never retries downstream Svc B.
Intermediate Svc B:  Transparent Pass-Through -> Never retries Leaf DB.
```

By enforcing a single retrying layer, the call chain depth `N` effectively becomes `1` for retry purposes.
The maximum traffic multiplication factor drops from `K^N` to `K`.
When combined with a 10% retry budget at that layer, total traffic hitting the leaf during a total outage is bounded to about `1.1x` baseline load (SRE Chapter 21; reproduced exactly as `110 / 100` in the lab).
Two caveats: the bound is per client, so many clients each spending their own 10% still sum to 1.1x of total load, not less; and the lab's token reserve makes the bound `1 + reserve / outage_requests`, which is 1.1x only because the lab reserve (10 tokens) equals 10% of the 100 outage requests.

### Server-Directed Backpressure and Error Discrimination

Retry budgets govern client-side token consumption, but clients must also obey explicit downstream backpressure signals:
1. `Retry-After` (RFC 9110 Section 10.2.3): "Servers send the "Retry-After" header field to indicate how long the user agent ought to wait before making a follow-up request"; its value is `HTTP-date / delay-seconds`.
   For `503 Service Unavailable` (RFC 9110 Section 15.6.4) the server "MAY send a Retry-After header field"; `429 Too Many Requests` is defined in RFC 6585 Section 4, not RFC 9110, and its response "MAY include a Retry-After header".
2. When `Retry-After` is present, a well-behaved client waits at least that long instead of retrying immediately; RFC 9110 phrases this as "ought to wait", not as a MUST, so the client library has to enforce it.
3. In gRPC, servers communicate pushback via the `grpc-retry-pushback-ms` response metadata key (gRFC A6), an ASCII signed 32-bit integer of milliseconds to wait before the next attempt; a negative or unparseable value tells the client not to retry at all.
4. Error discrimination: retry only transient infrastructure errors (`502 Bad Gateway`, `503 Service Unavailable`, `504 Gateway Timeout`, or gRPC `UNAVAILABLE`), and only when the method is safe to replay; Google SRE Chapter 22 says "Don't retry permanent errors or malformed requests in a client".
5. Do not retry client errors (`400 Bad Request`, `401 Unauthorized`, `403 Forbidden`, `404 Not Found`, `422 Unprocessable Content`), as these are deterministic and would also waste retry budget tokens; `408 Request Timeout` and `429 Too Many Requests` are the usual exceptions, retried after the server-indicated delay.
6. HTTP method idempotency: "PUT, DELETE, and safe request methods are idempotent" (RFC 9110 Section 9.2.2), and the safe methods are `GET`, `HEAD`, `OPTIONS`, and `TRACE` (RFC 9110 Section 9.2.1).
7. For everything else RFC 9110 Section 9.2.2 says "A client SHOULD NOT automatically retry a request with a non-idempotent method unless it has some means to know that the request semantics are actually idempotent" and "A proxy MUST NOT automatically retry non-idempotent requests"; an end-to-end `Idempotency-Key` is such a means for `POST` and `PATCH`.
8. Transport-level exception: a request the server provably never processed can be retried even if non-idempotent: HTTP/2 `REFUSED_STREAM` or a stream above the `GOAWAY` last-stream-id (RFC 9113 Section 8.7), and HTTP/3 `H3_REQUEST_REJECTED` (RFC 9114 Section 4.1.1).

## Numbers and limits

| Parameter / Invariant | Production Default | Validated Boundary | Impact of Misconfiguration | Source / Verification |
|---|---|---|---|---|
| Google SRE per-client retry ratio | below `10%` of requests | Not specified by the source | A higher ratio raises the worst-case load during a total outage toward the per-request cap | Google SRE Book Ch. 21 "Handling Overload" (2016) |
| Google SRE per-request retry budget | up to 3 attempts | Not specified by the source | Without the ratio cap, worst case is "just below 3X" load | Google SRE Book Ch. 21 (2016) |
| Google SRE server-wide retry budget | example: 60 retries per minute per process | Example only | Exceeded budget means "don't retry; just fail the request" | Google SRE Book Ch. 22 (2016) |
| gRPC A6 `maxTokens` | No default; the A6 example uses `10` | Integer in `(0, 1000]` | Larger values allow a longer retry burst before throttling engages | gRFC A6 (last updated 2024-08-23) |
| gRPC A6 `tokenRatio` | No default; the A6 example uses `0.1` | Float `> 0`, 3 decimal places | Higher ratio refills the bucket faster, so throttling releases sooner in a brownout | gRFC A6 (last updated 2024-08-23) |
| gRPC A6 throttle threshold | `token_count <= maxTokens / 2` | Fixed by the specification | Retries and extra hedges stop at 50% depletion; first attempts are always sent | gRFC A6 (last updated 2024-08-23) |
| gRPC A6 `maxAttempts` | Required, `> 1` | Values above `5` treated as `5` | Per-request cap; multiplies per layer if several layers retry | gRFC A6 (last updated 2024-08-23) |
| Envoy `budget_percent` | `20%` | Percentage of active plus pending requests | High values allow concurrent retries to swamp backend worker threads | Envoy `circuit_breaker.proto` (as of 2026-11) |
| Envoy `min_retry_concurrency` | `3` | Floor on the concurrent retry limit | Setting `0` leaves low-volume clusters with no retries until traffic builds | Envoy `circuit_breaker.proto` (as of 2026-11) |
| Finagle `percentCanRetry` | `0.2` | Fraction of requests | Each retry costs `1000 / percentCanRetry` tokens; higher values admit more retry load | finagle-core `RetryBudget.scala` (develop, as of 2026-11) |
| Finagle `minRetriesPerSec` / `ttl` | `10` / `10.seconds` | Reserve of `minRetriesPerSec * ttl` retries | Setting `0` blocks retries for new and low-QPS clients | finagle-core `RetryBudget.scala` (develop, as of 2026-11) |
| 3-hop chain amplification (K=3) | `27x` | `3^3 = 27` | Leaf receives 2,700% of incoming traffic during an outage | Lab measured: 270 leaf requests for 10 client requests (`test_multi_hop_retry_amplification_k_cubed`) |
| 3-hop chain amplification (K=4) | `64x` | `4^3 = 64` | Leaf receives 6,400% of incoming traffic; matches SRE Ch. 22's `4^3` example | Lab measured: 320 leaf requests for 5 client requests (`test_multi_hop_amplification_with_four_attempts`) |
| 3-hop chain, single retry layer plus 10% budget | `1.10x` | `110 / 100` | Leaf receives 110% of outage traffic; bound depends on the 10-token reserve earned in warmup | Lab measured (`test_google_sre_retry_budget_caps_amplification_to_ten_percent`) |
| Outermost-only amplification | `3.0x` | Exactly `K = 3` | Reduces exponential amplification to the single layer's attempt cap | Lab measured: 30 leaf requests for 10 client requests (`test_outermost_only_retry_policy_eliminates_exponential_amplification`) |

Lab rows: `uv run --frozen pytest tests/f16_resilience_rate_limiting_and_idempotency/test_retry_budgets_and_preventing_cascading_retry_amplification_storms.py -v` from `labs/`, CPython 3.14.6 (uv), macOS 27.3 arm64 (Darwin 27.3.0), run 2026-11-21; the counts are deterministic simulation outputs, not timings.

## Portability

| Runtime / Component | Retry Budget Support | Configuration Mechanism | Behavior During Total Outage | Verification Citation |
|---|---|---|---|---|
| CPython 3.12.16 | Not run in this verification | `RetryBudget` / `GrpcRetryThrottler` | The module imports only `math`, `time`, `dataclasses`, `enum.StrEnum`, and `typing`; the one version floor is `enum.StrEnum`, which imported on CPython 3.11.15 and failed with `ImportError` on 3.10.20 (run here, macOS 27.3 arm64, 2026-11-26) | Lab source `retry_budgets.py` read in full; the leg itself was not run (lab checks paused by the user on 2026-11-11) |
| CPython 3.13.18 | Not run in this verification | `RetryBudget` / `GrpcRetryThrottler` | Same imports and arithmetic as above, with no use of any 3.13-specific feature or removed module | Lab source `retry_budgets.py` read in full; the leg itself was not run (lab checks paused by the user on 2026-11-11) |
| CPython 3.14.6 | Verified in lab | `RetryBudget` / `GrpcRetryThrottler` | 8 tests passed; leaf amplification 27x, 64x, 3.0x, and 1.10x as asserted | `uv run --frozen pytest`, macOS 27.3 arm64 (Darwin 27.3.0), 2026-11-21 |
| CPython 3.15.2 | Not run in this verification | Pure Python token arithmetic | No 3.15-specific feature is used in the lab module; the test dependency set (Hypothesis) is a separate matter and was not exercised here | Lab source `retry_budgets.py` read in full; the leg itself was not run (lab checks paused by the user on 2026-11-11) |
| CPython 3.15.2t (free-threaded) | Not run in this verification | Requires a lock around token updates | `RetryBudget.record_success`, `RetryBudget.try_acquire_retry`, and `GrpcRetryThrottler.record_rpc_result` read `_tokens` or `tokens`, compute, and write back with no lock, so concurrent callers can lose updates; this is a lost-update race on any build, and removing the GIL widens the window | Lab source `retry_budgets.py` read in full; PEP 703 (free-threaded build); not run here |
| Envoy Proxy | Native | `envoy.config.cluster.v3.CircuitBreakers.Thresholds.RetryBudget` | Caps concurrent retries at `max(min_retry_concurrency, budget_percent * (active + pending))`; denials counted in `upstream_rq_retry_overflow` | Envoy `circuit_breaker.proto` and cluster stats docs (as of 2026-11) |
| gRPC (Java, Go, C-core, .NET, Node per A6) | Native | Service config JSON `retryThrottling` | Suppresses retries and extra hedges when `token_count <= maxTokens / 2`, per server name | gRFC A6 "Implemented in" list (last updated 2024-08-23) |
| Twitter Finagle / Linkerd 2.x | Native | `RetryBudget(ttl, minRetriesPerSec, percentCanRetry)` / ServiceProfile `retryBudget` | Leaky token bucket returns the failure instead of retrying once spent | finagle-core `RetryBudget.scala`; Linkerd 2.15 retries docs |
| Starlette 1.10.0 / HTTPX 0.28.1 | Not built in | Application code (custom HTTPX transport or a retry library) | HTTPX's only retry is `HTTPTransport(retries=0)`, passed to httpcore, which retries only `ConnectError` and `ConnectTimeout` during connection setup with exponential backoff; there is no response-level retry and no budget | (httpcore 1.0.9 httpcore/_async/connection.py, AsyncHTTPConnection._connect); (httpx 0.28.1 httpx/_transports/default.py, HTTPTransport.__init__) |
| HTTP/1.1, HTTP/2, HTTP/3 | Transport agnostic | `Retry-After` header; HTTP/2 `REFUSED_STREAM` / `GOAWAY`; HTTP/3 `H3_REQUEST_REJECTED` | Multiplexing avoids per-retry connection setup but every retry still costs server work | RFC 9110 Section 10.2.3; RFC 9113 Section 8.7; RFC 9114 Section 4.1.1 |

## Worked example

The runnable lab implementation is located at [implementation](../labs/src/api_labs/f16_resilience_rate_limiting_and_idempotency/retry_budgets.py), and the test suite is located at [test](../labs/tests/f16_resilience_rate_limiting_and_idempotency/test_retry_budgets_and_preventing_cascading_retry_amplification_storms.py).

Here is the core token budget and call chain simulation excerpt from the implementation:

```python
# Simplified excerpt from labs/src/api_labs/f16_resilience_rate_limiting_and_idempotency/retry_budgets.py


class RetryBudget:
    """Google SRE / Finagle style sliding-window retry token budget."""

    def __init__(
        self,
        max_tokens: float = 100.0,
        token_ratio: float = 0.10,
        retry_cost: float = 1.0,
        initial_tokens: float = 10.0,
    ) -> None:
        self.max_tokens = float(max_tokens)
        self.token_ratio = float(token_ratio)
        self.retry_cost = float(retry_cost)
        self._tokens = float(min(initial_tokens, max_tokens))
        self.total_successes = 0
        self.total_retries_allowed = 0
        self.total_retries_rejected = 0

    @property
    def available_tokens(self) -> float:
        return self._tokens

    def record_success(self) -> None:
        self.total_successes += 1
        self._tokens = min(self.max_tokens, round(self._tokens + self.token_ratio, 6))

    def can_retry(self) -> bool:
        return self._tokens >= (self.retry_cost - 1e-9)

    def try_acquire_retry(self) -> bool:
        if self.can_retry():
            self._tokens = max(0.0, round(self._tokens - self.retry_cost, 6))
            self.total_retries_allowed += 1
            return True
        self.total_retries_rejected += 1
        return False


class GrpcRetryThrottler:
    """gRPC gRFC A6 Retry Throttling token bucket implementation."""

    def __init__(self, max_tokens: float = 10.0, token_ratio: float = 0.1) -> None:
        if not (0 < max_tokens <= 1000):
            raise ValueError("max_tokens must be in range (0, 1000]")
        self.max_tokens = float(max_tokens)
        self.token_ratio = round(float(token_ratio), 3)
        self.tokens = float(max_tokens)
        self.threshold = float(max_tokens / 2.0)
        self.throttled_retries = 0

    @property
    def is_throttled(self) -> bool:
        return self.tokens <= self.threshold

    def record_rpc_result(self, is_success: bool, is_retryable_failure: bool = True) -> None:
        if is_success:
            self.tokens = min(self.max_tokens, self.tokens + self.token_ratio)
        elif is_retryable_failure:
            self.tokens = max(0.0, self.tokens - 1.0)

    def allow_retry(self) -> bool:
        if self.is_throttled:
            self.throttled_retries += 1
            return False
        return True
```

The test suite validates both the unchecked `K^N` multiplication and the stabilized `1.10x` behavior under a Google SRE retry budget:

```python
# Simplified excerpt from labs/tests/f16_resilience_rate_limiting_and_idempotency/test_retry_budgets_and_preventing_cascading_retry_amplification_storms.py


@pytest.mark.unit
def test_multi_hop_retry_amplification_k_cubed() -> None:
    tiers = ["gateway", "service_a", "service_b", "leaf_db"]
    outermost, leaf = build_n_tier_chain(
        tier_names=tiers,
        retries_per_hop=2,  # K=3 attempts per hop
        enable_retry_budget=False,
        retry_only_outermost=False,
        leaf_failure_rate=1.0,
    )
    result = run_chain_simulation(outermost, leaf, num_requests=10)
    assert result.initial_requests == 10
    assert result.leaf_requests_received == 270  # Exactly 10 * 3^3 = 270
    assert result.amplification_factor == 27.0


@pytest.mark.unit
def test_google_sre_retry_budget_caps_amplification_to_ten_percent() -> None:
    tiers = ["gateway", "service_a", "service_b", "leaf_db"]
    outermost, leaf = build_n_tier_chain(
        tier_names=tiers,
        retries_per_hop=2,
        enable_retry_budget=True,
        budget_token_ratio=0.10,  # 10% retry ratio
        retry_only_outermost=True,  # Confine retries to outermost hop
        leaf_failure_rate=1.0,
    )
    # Warmup with 100 requests (earning 10 tokens) followed by 100 failed requests
    result = run_chain_simulation(outermost, leaf, num_requests=100, warmup_requests=100)
    assert result.initial_requests == 100
    assert result.leaf_requests_received == 110  # Capped at exactly 100 + 10 retries
    assert result.amplification_factor == 1.10
```

The pytest run was executed by the verifier on 2026-11-21 under CPython 3.14.6 (uv) on macOS 27.3 arm64 (Darwin 27.3.0), from `labs/`, using the command:

`uv run --frozen pytest tests/f16_resilience_rate_limiting_and_idempotency/test_retry_budgets_and_preventing_cascading_retry_amplification_storms.py -v -p no:cacheprovider`

Captured test execution output (the long job-directory prefix of the interpreter path and `rootdir` is shortened to `.../`):

```text
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- .../labs/.venv/bin/python
hypothesis profile 'default'
rootdir: .../labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 8 items

tests/f16_resilience_rate_limiting_and_idempotency/test_retry_budgets_and_preventing_cascading_retry_amplification_storms.py::test_multi_hop_retry_amplification_k_cubed PASSED [ 12%]
tests/f16_resilience_rate_limiting_and_idempotency/test_retry_budgets_and_preventing_cascading_retry_amplification_storms.py::test_multi_hop_amplification_with_four_attempts PASSED [ 25%]
tests/f16_resilience_rate_limiting_and_idempotency/test_retry_budgets_and_preventing_cascading_retry_amplification_storms.py::test_outermost_only_retry_policy_eliminates_exponential_amplification PASSED [ 37%]
tests/f16_resilience_rate_limiting_and_idempotency/test_retry_budgets_and_preventing_cascading_retry_amplification_storms.py::test_google_sre_retry_budget_caps_amplification_to_ten_percent PASSED [ 50%]
tests/f16_resilience_rate_limiting_and_idempotency/test_retry_budgets_and_preventing_cascading_retry_amplification_storms.py::test_retry_budget_zero_initial_tokens_blocks_retries_on_cold_start PASSED [ 62%]
tests/f16_resilience_rate_limiting_and_idempotency/test_retry_budgets_and_preventing_cascading_retry_amplification_storms.py::test_grpc_a6_retry_throttling_threshold PASSED [ 75%]
tests/f16_resilience_rate_limiting_and_idempotency/test_retry_budgets_and_preventing_cascading_retry_amplification_storms.py::test_non_retryable_errors_bypass_retries PASSED [ 87%]
tests/f16_resilience_rate_limiting_and_idempotency/test_retry_budgets_and_preventing_cascading_retry_amplification_storms.py::test_server_pushback_retry_after_suppresses_immediate_retry PASSED [100%]

============================== 8 passed in 0.27s ===============================
```

## Pitfalls

> [!warning] Amazon DynamoDB metadata service retry loop, US-East (September 20, 2015)
> Trigger: Storage servers periodically check in with the metadata service for their membership assignment; requests for unusually large memberships slowed the metadata service past the storage servers' timeouts.
> Symptom: On failure the storage servers "retry the membership request and temporarily disqualify themselves from accepting requests", and "Unavailable servers continued to retry requests for membership data, maintaining high load on the metadata service", with the error rate "finally stabilizing at approximately 55%".
> This is the metastable shape: the retries, not the original trigger, kept the metadata service overloaded.
> Fix: AWS had to "pause requests to the metadata service", which "decreased retry activity, which relieved much of the load", and its remediation includes reducing "the rate at which storage nodes request membership data"; a client retry budget or rate cap on membership requests bounds the same loop in advance.
> Primary source: AWS, "Summary of the Amazon DynamoDB Service Disruption and Related Impacts in the US-East Region", https://aws.amazon.com/message/5467D2/.

> [!warning] Azure AI services backend overload in Sweden Central (September 29, 2026)
> Trigger: Between 10:03 and 15:58 UTC on 29 September 2026, "a planned deployment of one of these internal services began in Sweden Central" and "the internal service's caches were cleared", so the remaining backend instances took the cold-cache load.
> Symptom: Intermittent request failures and latency for Azure OpenAI Service, Foundry Agent Service, Foundry Models, and Azure AI services; the backend's health check depended on database connectivity, removing instances, and "retries from dependent services further increased the load on the remaining instances".
> Fix: Microsoft reconfigured the health check "so that it no longer depends on connectivity to its database layer", is "adding additional throttling and rate limiting for the backend service", and is partitioning the caching layer; its customer guidance points to retry patterns with exponential backoff.
> The retry-specific lesson: callers without a retry budget turned a partial capacity loss into a larger one, which is exactly the load a budget's ratio cap removes.
> Primary source: Microsoft Azure status history, Post Incident Review tracking ID `7QL5-Z50`, https://azure.status.microsoft/en-us/status/history/ (as of 2026-11).

> [!warning] Accidental Double-Retrying in Service Mesh Architectures
> Trigger: Application engineers configure application-level retry libraries (such as Tenacity in Python or Resilience4j in Java) while running inside a service mesh (such as Envoy or Linkerd) that has its own default retry rules.
> Symptom: Each logical application retry triggers an independent Envoy retry at the proxy layer, squaring the attempt multiplier at each hop: `K_eff = (R_app + 1) * (R_mesh + 1)`.
> In a 2-hop topology with 2 application retries and 2 mesh retries, traffic amplifies by `(3 * 3)^2 = 81x`.
> Fix: Centralize retry responsibility exclusively in the mesh sidecar, or disable sidecar retries whenever application clients manage their own retries: in raw Envoy, leave the route without a `retry_policy` or set `num_retries: 0` (when a `retry_policy` is present, `num_retries` defaults to 1); in a mesh control plane, set its retry attempts to zero for that route.
> Also strip `x-envoy-retry-on` and `x-envoy-max-retries` from untrusted requests at the edge, because Envoy accepts these request headers as retry configuration.

> [!warning] Cold-Start Token Starvation from Zero Initial Reserve
> Trigger: A developer initializes a client retry budget with `min_retry_concurrency = 0` and zero initial tokens, assuming tokens should only be earned through observed successful requests.
> Symptom: Upon initial deployment or following a cluster restart, low-volume background jobs and periodic Kubernetes health probes fail immediately on their first transient error, unable to execute a single retry.
> Fix: Always seed retry budgets with a modest initial token reserve (such as 10 tokens) or configure a floor like Envoy's `min_retry_concurrency: 3` and Finagle's `minRetriesPerSec: 10` to accommodate cold starts and low-QPS workloads.

> [!warning] Replaying Non-Idempotent HTTP Mutations
> Trigger: Configuring a generic HTTP client retry policy to catch all network socket drops and `503 Service Unavailable` responses, applying it indiscriminately to `POST` and `PATCH` endpoints.
> Symptom: If an intermediate load balancer drops the TCP connection after the downstream database has already committed a transaction but before the response headers flush, the client issues a retry that executes the mutation a second time.
> In financial and inventory APIs, this produces duplicate ledger debits, double credit card authorizations, and duplicate order rows.
> Fix: Restrict automatic retries to idempotent HTTP methods (RFC 9110 Section 9.2.2: `PUT`, `DELETE`, and the safe methods `GET`, `HEAD`, `OPTIONS`, `TRACE`), and require an `Idempotency-Key` header with atomic database deduplication for any retryable `POST` or `PATCH` request; RFC 9110 Section 9.2.2 already says "A proxy MUST NOT automatically retry non-idempotent requests".

## Security and robustness

### Denial of Service via Intentional Retry Amplification

Uncoordinated multi-hop retries introduce a severe denial-of-service vulnerability categorized under OWASP API4:2023 (Unrestricted Resource Consumption).
An external adversary does not need massive volumetric bandwidth to knock out an internal database cluster.
Instead, the attacker discovers an edge API endpoint that traverses an `N`-hop synchronous chain and crafts payloads that reliably trigger downstream processing errors or slow database table scans.

```
Attacker: 1,000 req/sec -> Gateway (3x) -> Service A (9x) -> Service B (27x) -> Database (27,000 req/sec)
```

By generating a modest stream of 1,000 requests per second, the attacker exploits internal uncoordinated retries (`K = 3`, `N = 3`) to force internal services to blast the backend database with 27,000 requests per second.
The internal microservices effectively act as an unwitting Distributed Denial of Service (DDoS) amplifier against their own data tier.
Enforcing per-client retry budgets at the edge gateway, together with zero retries in the internal tiers, neutralizes this attack vector: once the attacker's requests produce errors, the gateway's token budget for that client or route drops to zero, so amplification falls toward 1.0x and subsequent retries are dropped at the perimeter.
An edge budget alone does not help if the internal tiers still retry, because their multiplication happens behind the gateway.

### Boundary Validation and Internal Header Stripping

To prevent malicious clients from manipulating retry mechanics:
1. Edge API gateways must strip untrusted client-supplied headers that control internal retry policies, such as internal trace flags, priority overrides, or custom retry counters.
2. If internal services propagate attempt counters (e.g., `X-Attempt-Count: 2`), the edge gateway must validate or initialize this header to `1` and reject external values.
3. Intermediate proxies must validate and forward remaining deadline headers (such as `grpc-timeout` or `X-Request-Deadline`).
4. If a request's remaining time budget is insufficient to cover network round-trip latency to the downstream tier, the intermediate service must reject the request immediately with `504 Gateway Timeout` rather than dispatching dead work.

### Resource Bounds and Thread Pool Protection

Unbounded retries cause thread and socket exhaustion:
- Every pending retry holds an active client socket, a server worker thread, and memory allocations for request buffers.
- When retries surge by `27x` or `64x`, operating system file descriptor limits (`ulimit -n`) are rapidly exceeded, leading to socket allocation failures across unrelated services sharing the host.
- Systems must enforce strict bulkhead isolation and circuit breaker concurrency caps (such as Envoy's `max_connections` and `max_pending_requests`) to prevent retry floods from exhausting host resources.

## The principal's view

From an executive engineering and principal architecture perspective, retry storms represent an organizational failure rather than a low-level programming bug.
They occur when independent engineering teams build services in isolation, each adding defensive retries ("to make my service reliable") without understanding the systemic macro-topology.
When three independent teams each configure 3 retries, they inadvertently create a 27x weapon aimed at the shared core database.

To eliminate retry storms across an organization, a principal engineer enforces three architectural directives:

1. Centralize Retry Policy Governance in the Service Mesh:
Individual application code should not implement ad-hoc retry loops for internal RPCs.
Retries must be declared in declarative mesh configuration (such as Envoy or Linkerd CRDs) where platform teams enforce global constraints:
- Outermost caller retry only.
- Strict mandatory retry budgets (e.g., maximum 10% ratio).
- Standardized exponential backoff with full jitter.

2. Eliminate Deep Synchronous Call Graphs:
Call chains with depth `N >= 3` are inherently brittle.
Every synchronous hop compounds network latency and error probability:
`P(success) = P_1 * P_2 * ... * P_N`
If a workflow requires multiple service hops, principal engineers mandate decomposing the workflow into asynchronous event-driven architectures.
Instead of `Gateway -> Order -> Payment -> Inventory -> Ledger`, the gateway commits an event to a partitioned, durable log (such as Apache Kafka or AWS Kinesis), and downstream services process steps asynchronously with dead-letter queues, backoff, and consumer rate limiting.

3. Mandate Load Shedding and Goodput Observability:
A service that is 100% utilized but returning 90% errors or timeouts is worse than a service that is 50% utilized and returning 50% successful responses.
Dashboards must track "goodput" (requests completed successfully within client SLA) alongside raw throughput.
When goodput diverges from throughput, services must aggressively shed load using LIFO queueing and adaptive concurrency limits rather than attempting to buffer or retry work.

## Interview questions

> [!question] L5: Explain why retrying a failed request without backoff and jitter can cause an outage, and describe the formula for exponential backoff with full jitter.
>
> > [!success]- Answer
> > When a backend service experiences a transient slowdown, multiple concurrent clients fail simultaneously; if those clients retry immediately without backoff and randomized jitter, their retries arrive at the backend in synchronized periodic waves known as a thundering herd.
> > Exponential backoff increases the delay exponentially with each attempt, while jitter adds uniform randomness to spread out the arrivals across time.
> > Under full jitter, the sleep duration for attempt `i` is calculated as `sleep = random_between(0, min(max_backoff, base_backoff * (2 ** i)))`.
> > This ensures client retries are uniformly distributed across the backoff window, flattening traffic spikes and allowing the server to process requests smoothly.
> >
> > Follow-up: Why is full jitter mathematically superior to equal jitter or no jitter when backend capacity is severely constrained?

> [!question] L6: In a microservice architecture where Service A calls Service B, and Service B calls Service C, why does configuring 3 attempts (1 initial + 2 retries) at each service lead to 27 attempts at Service C?
>
> > [!success]- Answer
> > In a synchronous multi-hop call chain of depth `N = 3`, attempts compound multiplicatively across every tier that implements an uncoordinated retry loop.
> > If Service C fails or times out, Service B attempts the invocation up to `K = 3` times before giving up and returning an error upstream.
> > For each of those attempts, if Service B fails, Service A treats it as a failure and retries up to `K = 3` times, generating `3 * 3 = 9` requests to Service B.
> > In turn, for each of those 9 requests, Service B sends up to 3 requests to Service C, resulting in `3^3 = 27` total requests hitting Service C for a single incoming client request.
> >
> > Follow-up: If Service A enforces a timeout of 500ms and Service B enforces a timeout of 1000ms, what pathology occurs when Service C experiences a 600ms latency spike?

> [!question] L6 (Predict the output): Analyze the following gRPC retry throttler configuration and request sequence, and predict the exact token count and whether the 6th retry is permitted.
>
> ```python
> throttler = GrpcRetryThrottler(max_tokens=10.0, token_ratio=0.1)
> # Execution sequence:
> # 1. 4 consecutive retryable RPC failures occur.
> # 2. 1 non-retryable RPC failure (INVALID_ARGUMENT) occurs.
> # 3. 1 retryable RPC failure occurs.
> # Does throttler.allow_retry() grant a retry on the next failure?
> ```
>
> > [!success]- Answer
> > The throttler begins with `tokens = 10.0` and a throttling threshold of `max_tokens / 2 = 5.0`.
> > In step 1, 4 retryable failures decrement tokens by `1.0` each, leaving `tokens = 6.0`.
> > In step 2, the `INVALID_ARGUMENT` error is non-retryable and does not decrement the token bucket under gRFC A6 rules, so `tokens` remains `6.0`.
> > In step 3, 1 retryable failure decrements tokens by `1.0`, bringing `tokens = 5.0`.
> > Because the throttling condition is `tokens <= threshold` (`5.0 <= 5.0`), throttling engages immediately, and `throttler.allow_retry()` returns `False`.
> >
> > Follow-up: How many consecutive successful RPCs are required to unthrottle the client and permit retries once again?

> [!question] L6 (Debug this API): Identify the critical bug in the following FastAPI retry middleware that causes cascading retry storms during database maintenance.
>
> ```python
> @app.middleware("http")
> async def auto_retry_middleware(request: Request, call_next):
>     for attempt in range(3):
>         response = await call_next(request)
>         if response.status_code < 500:
>             return response
>         await asyncio.sleep(0.1 * (2**attempt))
>     return response
> ```
>
> > [!success]- Answer
> > The middleware commits three critical anti-patterns that induce cascading failures:
> > First, it retries indiscriminately for all HTTP methods, including non-idempotent `POST` and `PATCH` requests, leading to duplicate writes and state corruption when database commits succeed but response serialization fails.
> > Second, it retries every `5xx` error, including `501 Not Implemented` and `503 Service Unavailable` with `Retry-After` headers, ignoring explicit downstream backpressure.
> > Third, it enforces no client-side retry budget, so if the database goes down for scheduled maintenance, 100% of incoming requests will retry 3 times, amplifying traffic by 3x and preventing the database from restarting cleanly.
> >
> > Follow-up: How would you refactor this middleware using an `Idempotency-Key` check, method filtering, and a token bucket retry budget?

> [!question] L7: How does Google SRE's retry budget mechanism differ from a classic circuit breaker (such as Netflix Hystrix or Resilience4j), and in what operational failure modes is a retry budget superior?
>
> > [!success]- Answer
> > A classic circuit breaker transitions through discrete state machine phases (`CLOSED`, `OPEN`, `HALF-OPEN`) based on error percentage thresholds over a sliding window, completely cutting off 100% of traffic (both original requests and retries) when tripped.
> > In contrast, a Google SRE retry budget acts as a continuous proportional throttle specifically on retry traffic: it never blocks original, first-attempt requests, but tightly limits retries to a fixed fraction (such as 10%) of total successful volume.
> > A retry budget is superior during "partial brownouts" and localized node failures where the backend is operating at 90% capacity: a circuit breaker would trip and drop all traffic (destroying goodput), whereas a retry budget allows 100% of initial requests to attempt execution while suppressing the amplifying retry storm that would otherwise push the service over the edge.
> >
> > Follow-up: Under what circumstances would you deploy both a circuit breaker and a retry budget simultaneously on the same client?

> [!question] L7: Design an end-to-end resilience strategy for an e-commerce checkout flow across Gateway -> Order Service -> Payment Service -> Acquiring Bank, ensuring zero double charges and bounded traffic amplification.
>
> > [!success]- Answer
> > The architecture enforces perimeter-only retries, client-generated idempotency keys, and explicit deadline propagation.
> > The mobile client generates an IETF Draft-08 `Idempotency-Key` UUIDv4 and transmits it to the API Gateway.
> > The Gateway enforces a 10% Google SRE retry budget and acts as the sole retry coordinator; intermediate services (Order and Payment) are configured with zero retries.
> > When calling Payment, Order passes the `Idempotency-Key` and a strict `X-Request-Deadline` header (e.g., 3000ms).
> > Payment records the key atomically in a transactional datastore with a `processing` state before contacting the Acquiring Bank.
> > If the bank times out or drops the connection, Payment returns `504 Gateway Timeout` without retrying; the Gateway inspects its retry budget and, if tokens allow, replays the request with the identical `Idempotency-Key`, allowing Payment to deduplicate safely.
> >
> > Follow-up: How do you handle the race condition where the Gateway retry arrives at the Payment Service while the original attempt is still executing at the bank?

> [!question] L7: Explain how Envoy Proxy implements retry budgets under `CircuitBreakers.Thresholds.RetryBudget` and how `budget_percent` interacts with `min_retry_concurrency` during low-traffic periods.
>
> > [!success]- Answer
> > Envoy models retry budgets by constraining the number of active concurrent retries as a function of in-flight load: `max_active_retries = max(min_retry_concurrency, (budget_percent / 100.0) * (active_requests + pending_requests))`.
> > If a cluster has 100 active plus pending requests and `budget_percent` is 20% (the default), Envoy permits up to 20 concurrent retries; the floor of 3 does not add to that.
> > During low-traffic periods or cold starts where in-flight requests drop to 0 or 1, pure percentage math would yield 0 permitted retries, causing transient glitches to fail immediately without recovery.
> > The `min_retry_concurrency` parameter (default 3) is a floor: "The limit on the number of active retries may never go below this number".
> > When `retry_budget` is set it overrides the `max_retries` retry circuit breaker, and denied retries are counted in `upstream_rq_retry_overflow`.
> >
> > Follow-up: What cluster metric indicates that Envoy is actively shedding retries due to retry budget exhaustion, and how should alerts be configured on it?

> [!question] L7+: How do you triage and architecturally remediate a sustained cascade in a financial platform where backend database CPU remains at 100% and goodput drops to 2% despite incoming client traffic being halved?
>
> > [!success]- Answer
> > The system has entered a metastable failure loop driven by queue bufferbloat, uncoordinated retries, and dead work processing.
> > Immediate incident triage requires breaking the feedback loop: sever all in-flight retries globally by pushing a runtime mesh configuration setting `max_retries = 0` or dropping the retry budget ratio to 0%, while simultaneously clearing backend FIFO queues or restarting backend worker pools to drop abandoned requests whose deadlines have elapsed.
> > Next, enforce LIFO queueing with aggressive deadline timeouts (`X-Request-Deadline`) at the database tier so newly arriving requests are processed while stale requests are discarded immediately without CPU execution.
> > Architectural remediation entails three permanent changes: first, establish a strict 10% client retry budget enforced at the edge gateway; second, configure adaptive concurrency limits (such as Vegas or Gradient2) on all service connection pools; third, mandate `Idempotency-Key` deduplication on all stateful mutations.
> >
> > Follow-up: Why does standard FIFO queueing exacerbate metastable failure during an overload event, whereas LIFO queueing with drop-tail restores goodput?

## Related

Prerequisites:
- [[Retries-Exponential-Backoff-Full-vs-Decorrelated-Jitter-and-Stamina]]

Next:
- [[Circuit-Breakers-State-Machines-Half-Open-Probing-and-When-Not-to-Use-Them]]

See also:

- [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/08-Microservices-and-Messaging]]
- [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]]
- [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]]
- [[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]]
- [[Adaptive-Concurrency-Limits-Littles-Law-Vegas-and-Gradient2]]
- [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]]
- Lab: `labs/tests/f16_resilience_rate_limiting_and_idempotency/test_retry_budgets_and_preventing_cascading_retry_amplification_storms.py`

Across the vault: [[Retries-Backoff-and-Jitter]].

## Further reading

- Google SRE Book, Chapter 21: "Handling Overload" by Alejandro Forero Cuervo (O'Reilly, 2016) is the primary source for the per-request (three attempts) and per-client (below 10%) retry budgets, "overloaded; don't retry", and adaptive client-side throttling.
- Google SRE Book, Chapter 22: "Addressing Cascading Failures" by Mike Ulrich (O'Reilly, 2016) gives the retry rules (randomized exponential backoff, server-wide retry budget, no retries at multiple levels) and the `4^3 = 64` example.
- gRPC gRFC A6: "gRPC Retry Design" by Noah Eisen and Eric Gribkoff (status Implemented, last updated 2024-08-23) is the specification defining `retryThrottling`, `maxTokens`, `tokenRatio`, the 50% threshold, and `grpc-retry-pushback-ms`.
- Envoy API reference: `config/cluster/v3/circuit_breaker.proto` (`RetryBudget`) and the cluster statistics page define `budget_percent`, `min_retry_concurrency`, `budget_interval`, and `upstream_rq_retry_overflow`.
- Twitter Finagle: `finagle-core/src/main/scala/com/twitter/finagle/service/RetryBudget.scala` is the source of the leaky-bucket budget and its defaults (`10.seconds`, `10` per second, `0.2`).
- Marc Brooker, "Timeouts, retries, and backoff with jitter" (Amazon Builders' Library, 2019) explains single-point retries, the `243x` layered example, and the AWS SDK retry token bucket.
- Bronson, Aghayev, Charapko, Zhu, "Metastable Failures in Distributed Systems" (HotOS 2021) is the paper that names the failure class retry storms belong to.
- RFC 9110 "HTTP Semantics" Sections 9.2.1, 9.2.2, 10.2.3, and 15.6.4, plus RFC 6585 Section 4 (`429`), RFC 9113 Section 8.7, and RFC 9114 Section 4.1.1, define safe, idempotent, and provably unprocessed retries and `Retry-After`.
- AWS, "Summary of the Amazon DynamoDB Service Disruption and Related Impacts in the US-East Region" (September 2015) is a primary postmortem of a retry loop sustaining an overload.
- PEP 703 "Making the Global Interpreter Lock Optional in CPython" defines the free-threaded build that removes the GIL protection the lab classes implicitly rely on.
