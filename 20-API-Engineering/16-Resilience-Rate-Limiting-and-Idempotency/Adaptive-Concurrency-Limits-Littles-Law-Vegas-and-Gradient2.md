---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://github.com/Netflix/concurrency-limits"
  - "https://github.com/envoyproxy/envoy"
  - "https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/adaptive_concurrency_filter"
  - "https://doi.org/10.1287/opre.9.3.383"
  - "https://doi.org/10.1109/49.464716"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://www.rfc-editor.org/rfc/rfc5681.html"
  - "https://www.rfc-editor.org/rfc/rfc9438.html"
  - "https://github.com/Netflix/concurrency-limits/blob/v0.5.4/concurrency-limits-core/src/main/java/com/netflix/concurrency/limits/limit/Gradient2Limit.java"
  - "https://github.com/Netflix/concurrency-limits/blob/v0.5.4/concurrency-limits-core/src/main/java/com/netflix/concurrency/limits/limit/GradientLimit.java"
  - "https://github.com/Netflix/concurrency-limits/blob/v0.5.4/concurrency-limits-core/src/main/java/com/netflix/concurrency/limits/limit/VegasLimit.java"
  - "https://github.com/Netflix/concurrency-limits/blob/v0.5.4/concurrency-limits-core/src/main/java/com/netflix/concurrency/limits/limit/AIMDLimit.java"
  - "https://github.com/Netflix/concurrency-limits/blob/v0.5.4/concurrency-limits-core/src/main/java/com/netflix/concurrency/limits/limit/measurement/ExpAvgMeasurement.java"
  - "https://github.com/Netflix/concurrency-limits/blob/v0.5.4/concurrency-limits-core/src/main/java/com/netflix/concurrency/limits/limiter/AbstractLimiter.java"
  - "https://github.com/envoyproxy/envoy/blob/v1.40.2/source/extensions/filters/http/adaptive_concurrency/controller/gradient_controller.cc"
  - "https://github.com/envoyproxy/envoy/blob/v1.40.2/source/extensions/filters/http/adaptive_concurrency/adaptive_concurrency_filter.cc"
  - "https://github.com/envoyproxy/envoy/blob/v1.40.2/api/envoy/extensions/filters/http/adaptive_concurrency/v3/adaptive_concurrency.proto"
  - "https://github.com/envoyproxy/envoy/blob/v1.40.2/docs/root/configuration/http/http_filters/adaptive_concurrency_filter.rst"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://netflixtechblog.medium.com/performance-under-load-3e6fa9a60581"
  - "https://peps.python.org/pep-0703/"
---

# Self-Tuning Capacity Protection: Adaptive Concurrency Limits Using Little's Law, TCP Vegas, and Gradient2 Queue-Delay Detection

> [!summary] Claim
> Protecting backend APIs with static requests-per-second thresholds fails under variable query costs and autoscaling; tracking round-trip latency gradients dynamically bounds in-flight concurrency near the system saturation knee, shedding excess requests with `503 Service Unavailable` before queueing causes goodput collapse.

Part of [[README|Resilience Rate Limiting and Idempotency]] in [[20-API-Engineering/README|API Engineering]].

## TL;DR

Static rate limits protect against malicious volume but fail to prevent latency collapse when processing times change dynamically.
According to Little's Law, in-flight concurrency equals throughput multiplied by latency, so past the saturation knee extra concurrency only adds queueing delay, not completed work.
TCP Vegas and Gradient2 algorithms estimate queue buildup by comparing recent sample latencies against a baseline latency, contracting the concurrency limit when queueing delay rises.
Under overload, ASGI middleware or proxies reject excess requests immediately, here with `503` and a `Retry-After` header, and a rejection must never be fed back into the limiter as a latency or drop sample.
Do not use adaptive concurrency limits on workloads with bimodal latency distributions unless requests are segmented into distinct algorithmic concurrency pools.

## Mental model

The relationship between traffic arrival, queue accumulation, and adaptive concurrency control operates across three distinct operational regimes:

```mermaid
flowchart TD
    subgraph Ingress["Ingress Boundary"]
        Req["Incoming HTTP Request"] --> Gate{"Active In-Flight >= Limit?"}
    end

    subgraph Decision["Adaptive Enforcement"]
        Gate -- "Yes (Shed)" --> Drop["Return 503 Service Unavailable<br/>Header: Retry-After: 1<br/>No limiter update"]
        Gate -- "No (Admit)" --> Counter["Increment in_flight Counter<br/>Capture start_time"]
    end

    subgraph Service["Execution Core"]
        Counter --> Exec["Process Handler / Downstream I/O"]
        Exec --> Stop["Capture elapsed_time<br/>Decrement in_flight Counter"]
    end

    subgraph ControlLoop["Gradient2 Feedback Engine"]
        Stop -- "success" --> Feedback["Update Short-Term and Long-Term RTT"]
        Stop -- "exception" --> Backoff["Limit = max(min_limit, Limit * backoff)"]
        Feedback --> Gradient{"gradient = clamp((tolerance * long_rtt) / short_rtt, 0.5, 1.0)"}
        Gradient -- "gradient = 1.0 (Unloaded)" --> Expand["Target = Limit * gradient + sqrt(Limit)<br/>Smooth limit upward"]
        Gradient -- "gradient < 1.0 (Queued)" --> Contract["Target = Limit * gradient + sqrt(Limit)<br/>Smooth limit downward"]
        Expand --> Gate
        Contract --> Gate
        Backoff --> Gate
    end
```

Incoming requests arrive at the service boundary where the middleware compares active in-flight executions against the dynamic concurrency ceiling.
If active in-flight requests reach the ceiling, the middleware sheds the arrival immediately with a `503 Service Unavailable` response and a `Retry-After` header, before the handler runs, and does not touch the limiter, because a rejection carries no latency information.
Admitted requests increment the in-flight counter and pass to the application handler while a monotonic timer measures total wall-clock duration.
Upon completion, the middleware decrements the in-flight counter in a `finally` block and feeds the measured duration into the Gradient2 feedback loop, or applies a multiplicative backoff when the handler raised.
The feedback engine updates short-term and long-term exponential moving averages of round-trip times, computing a gradient ratio that expands the limit when latency matches baseline or contracts it when queuing delay emerges.

## How it works

### The Failure of Static Rate Limiting and Little's Law

Traditional API protection relies on static request-per-second (RPS) limits enforced by token buckets or leaky buckets.
While static rate limiting guards against abusive clients, it cannot protect an API service against internal capacity saturation.
Microservice workloads exhibit variable latency profiles: database cache misses, complex search queries, garbage collection cycles, and lock contention cause mean service times to fluctuate by orders of magnitude.
If an API cluster is provisioned to handle 10,000 RPS at an average latency of 10 ms, its nominal concurrent load is 100 requests.
If a downstream database slowdown increases processing time to 100 ms, serving 10,000 RPS requires 1,000 concurrent executions.
If worker processes, thread pools, or database connection pools cannot scale tenfold instantaneously, incoming requests accumulate in OS socket queues, web server buffers, and event loop task backlogs.
The Netflix `concurrency-limits` README makes the same argument and states the law as `Limit = Average RPS * Average Latency` `(concurrency-limits v0.5.4 README.md, Background)`.

The mathematical foundation governing this behavior is Little's Law, formulated by John D. C. Little in 1961 `(Little 1961 Operations Research 9(3), pp. 383-387)`:

$$L = \lambda \times W$$

In an API system:
- $L$ (or $N$) represents the mean number of concurrent requests in flight inside the service boundary.
- $\lambda$ (or $X$) represents the mean throughput in completed requests per unit time.
- $W$ (or $R$) represents the mean residence time (end-to-end latency) spent by a request within the system boundary.

Total response latency decomposes into service processing duration and queue waiting duration:

$$R = R_{\text{proc}} + W_{\text{queue}}$$

When concurrency $N$ is below the true saturation capacity of the hardware $N^*$:

$$W_{\text{queue}} \approx 0 \implies R \approx R_{\text{proc}} = R_{\min}$$

$$X = \frac{N}{R_{\min}}$$

Throughput scales linearly with added concurrency because execution hardware possesses idle capacity.
When concurrency crosses the saturation threshold $N^*$, processing capacity reaches its upper bound $C = N^* / R_{\min}$.
Adding further concurrency cannot increase throughput beyond $C$; by Little's Law $R = N / C$, so the excess requests wait in queues:

$$W_{\text{queue}} = \frac{N - N^*}{C}$$

$$R = R_{\min} + \frac{N - N^*}{C}$$

As concurrency increases beyond saturation, response time grows linearly with $N$ while throughput stays flat.
Under unconstrained queueing, secondary pathologies emerge: memory allocation pressure triggers garbage collection pauses, operating system thread context switches evict CPU caches, and connection pools contend on locks.
Throughput can then fall below its peak, and goodput (requests completed successfully within client-side timeout deadlines) can approach zero once queueing delay exceeds the client timeout.
Clients hit timeout thresholds (such as 2.0 seconds), sever the connection, and retry, amplifying the overload into a retry storm.
The goal of adaptive concurrency limiting is to dynamically locate and clamp in-flight requests near $N^*$ without manual capacity planning.

### TCP Vegas Queue-Delay Estimation

Rather than inventing heuristic control loops, modern distributed systems adapt delay-based congestion control algorithms developed for packet networks.
In 1995, Lawrence S. Brakmo and Larry L. Peterson introduced TCP Vegas `(Brakmo and Peterson 1995 IEEE JSAC 13(8), pp. 1465-1480)`.
Unlike loss-based congestion control (such as TCP Reno or CUBIC), which increases transmission windows until packet drops occur, TCP Vegas detects congestion before packet loss by measuring round-trip time (RTT) inflation.

TCP Vegas establishes an unloaded baseline round-trip time, denoted $RTT_{\min}$ or $RTT_{\text{base}}$, representing the propagation and processing delay of the system when zero queue backlog exists.
In each sampling interval, the protocol observes the actual round-trip time $RTT_{\text{actual}}$ for in-flight segments.
Expected throughput represents the transmission rate achievable if the bottleneck queue were empty:

$$\text{Expected} = \frac{\text{Window}}{RTT_{\min}}$$

Actual throughput reflects observed delivery performance:

$$\text{Actual} = \frac{\text{Window}}{RTT_{\text{actual}}}$$

The difference between expected throughput and actual throughput, multiplied by the baseline latency, yields the estimated number of packets queued in the buffer:

$$\text{QueueSize} = (\text{Expected} - \text{Actual}) \times RTT_{\min} = \text{Window} \times \left(1 - \frac{RTT_{\min}}{RTT_{\text{actual}}}\right)$$

TCP Vegas defines two control thresholds, $\alpha$ and $\beta$:
- If $\text{QueueSize} < \alpha$: The bottleneck queue holds fewer packets than desired, indicating underutilization.
  The congestion window increments: $\text{Window} \leftarrow \text{Window} + 1$.
- If $\text{QueueSize} > \beta$: The bottleneck queue exceeds safety buffers, indicating impending congestion.
  The congestion window decrements: $\text{Window} \leftarrow \text{Window} - 1$.
- If $\alpha \le \text{QueueSize} \le \beta$: The system resides in stable equilibrium; the congestion window remains unchanged.

Netflix adapted TCP Vegas to RPC and HTTP services in the open-source `Netflix/concurrency-limits` Java library, whose GitHub repository was created on 2017-12-11.
In an application context:
- $\text{Window}$ corresponds to the maximum concurrent in-flight requests allowed into the service ($L_{\text{limit}}$).
- $RTT_{\text{actual}}$ corresponds to the measured response time of a completed request (or a per-window aggregate).
- $RTT_{\min}$ corresponds to the minimum observed request duration, the library's `rtt_noload`.

The production `VegasLimit` differs from textbook Vegas in ways worth knowing `(concurrency-limits v0.5.4 concurrency-limits-core/src/main/java/com/netflix/concurrency/limits/limit/VegasLimit.java, updateEstimatedLimit)`:
- The queue estimate is `(int) Math.ceil(estimatedLimit * (1 - (double) rtt_noload / rtt))`.
- `alpha`, `beta`, and the step are functions of the limit, not constants: `alpha = 3 * log10(limit)`, `beta = 6 * log10(limit)`, and increase or decrease by `log10(limit)`; when `queueSize <= threshold` (`log10(limit)`) the limit grows aggressively by `beta`.
- A drop (`didDrop`) applies the decrease function; when `inflight * 2 < estimatedLimit` the limit is left unchanged to prevent upward drift.
- `rtt_noload` is re-probed (reset to the current sample) after roughly `probeJitter * probeMultiplier * estimatedLimit` samples, with `probeMultiplier = 30` and `probeJitter` drawn from `[0.5, 1)`, so a stale baseline does not live forever.
- Defaults: `initialLimit = 20`, `maxConcurrency = 1000`, `smoothing = 1.0`.

This note's lab `VegasLimiter` is the textbook form with constant `alpha`, `beta`, and `step_size`, and it increases at `queue_size <= alpha` and decreases at `queue_size >= beta`, so the boundaries are inclusive unlike the paper's strict inequalities.

While Vegas provides effective self-tuning under stable conditions, it exhibits two structural failure modes in application runtimes:
1. Base RTT Poisoning: If $RTT_{\min}$ is captured from an anomalously fast request (a cached response or a health check), the baseline is set artificially low, forcing the limiter into perpetual contraction until a probe resets it.
2. Noise Sensitivity: In multi-tenant cloud environments with noisy neighbor I/O, a single slow downstream query causes $RTT_{\text{actual}}$ to spike, triggering unwarranted limit reductions.

### Gradient and Gradient2 Algorithms

To overcome the fragility of minimum-RTT tracking, Netflix wrote `GradientLimit` and its successor `Gradient2Limit`.
The `Gradient2Limit` Javadoc states the motivation directly: "We have also found that using minimum can result in an bias towards an impractically low base RTT resulting in excessive load shedding" `(concurrency-limits v0.5.4 concurrency-limits-core/src/main/java/com/netflix/concurrency/limits/limit/Gradient2Limit.java, class Javadoc)`.
The foundational Gradient algorithm adjusts concurrency by computing the ratio between baseline latency and observed latency:

$$\text{gradient} = \frac{RTT_{\text{noload}}}{RTT_{\text{sample}}}$$

The updated concurrency ceiling is computed by applying the gradient and adding an additive headroom factor:

$$L_{t+1} = L_t \times \text{gradient} + \text{headroom}$$

When the service operates under no-load conditions, $RTT_{\text{sample}} \approx RTT_{\text{noload}}$, producing a gradient of 1.0, and the limit grows additively by $\text{headroom}$.
When the service experiences queueing delay, $RTT_{\text{sample}} > RTT_{\text{noload}}$, driving the gradient below 1.0 and forcing a multiplicative decrease.
Netflix `GradientLimit` computes `Math.max(0.5, Math.min(1.0, rttTolerance * rttNoLoad / rtt))` with `rttTolerance = 2.0`, uses a square-root headroom (`SquareRootFunction.create(4)`), multiplies the limit by `backoffRatio = 0.9` on a drop, and periodically resets `rttNoLoad` every `probeInterval = 1000` samples plus jitter `(concurrency-limits v0.5.4 concurrency-limits-core/src/main/java/com/netflix/concurrency/limits/limit/GradientLimit.java, _update)`.

Gradient2 replaces the minimum with averages; the comparison below separates what Netflix's `Gradient2Limit._update` does from what this note's lab `Gradient2Limiter` does `(concurrency-limits v0.5.4 concurrency-limits-core/src/main/java/com/netflix/concurrency/limits/limit/Gradient2Limit.java, _update)`:

1. Dual-Window Latency Smoothing:
Rather than comparing raw samples against an absolute all-time minimum, Gradient2 compares a short-term and a long-term latency.
- Long-term baseline latency ($RTT_{\text{long}}$): Netflix uses `ExpAvgMeasurement(longWindow = 600, warmupWindow = 10)`, a simple average over the first 10 samples and then an EMA with factor `2.0 / (n + 1)`, about 0.0033 for `n = 600` `(concurrency-limits v0.5.4 concurrency-limits-core/src/main/java/com/netflix/concurrency/limits/limit/measurement/ExpAvgMeasurement.java, add)`.
  The lab uses an EMA with $\alpha_{\text{long}} = 0.05$.
- Short-term latency ($RTT_{\text{short}}$): Netflix uses the `rtt` sample passed to `_update` unsmoothed (`final double shortRtt = (double) rtt;`), and the `shortWindow` builder option is deprecated and ignored.
  The lab adds an EMA with $\alpha_{\text{short}} = 0.5$.

2. RTT Tolerance Buffer:
To prevent normal statistical variance from triggering premature load shedding, Gradient2 multiplies the baseline by a tolerance $\tau$:

$$\text{raw\_gradient} = \frac{\tau \times RTT_{\text{long}}}{RTT_{\text{short}}}$$

Netflix defaults `rttTolerance = 1.5` and the builder rejects values below 1.0, so short-term latency may inflate 50% above baseline before the gradient drops below 1.0.
The lab defaults $\tau = 1.25$ (25% inflation), which matches Envoy's default 25% minRTT buffer.

3. Gradient Clamping:
To protect the system from wild oscillations caused by transient outliers, Gradient2 clamps the gradient: `Math.max(0.5, Math.min(1.0, tolerance * longRtt / shortRtt))`.

$$\text{gradient} = \max(0.5, \min(1.0, \text{raw\_gradient}))$$

Clamping the floor to 0.5 bounds the multiplicative part of a single update to a halving, and with `smoothing = 0.2` the applied change per update is far smaller.
The Netflix update is `newLimit = estimatedLimit * gradient + queueSize`, then `newLimit = estimatedLimit * (1 - smoothing) + newLimit * smoothing`, then clamped to `[minLimit, maxLimit]`.
Netflix's default `queueSize` is the constant `4`; the lab uses $\sqrt{L_t}$ like `GradientLimit` and Envoy.

4. App-Limited Utilization Gating:
If an API receives low traffic, in-flight requests may represent only a fraction of the current concurrency ceiling.
Under light load, latency remains near baseline, producing a gradient of 1.0.
If the limiter expanded its ceiling under these conditions, the limit would climb toward its maximum bound despite the absence of load evidence.
Netflix returns early with `if (inflight < estimatedLimit / 2)`, before the gradient is computed, so a low-utilization sample neither grows nor shrinks the limit.
The lab freezes only expansion: it returns early when $N_{\text{inflight}} < L_t \times U_{\text{threshold}}$ (default $U_{\text{threshold}} = 0.5$) and the gradient is 1.0, so it still contracts on queueing evidence at low utilization.

5. Fast Baseline Recovery:
When a prolonged period of heavy load subsides, $RTT_{\text{long}}$ may remain elevated due to exponential moving average inertia.
If $RTT_{\text{long}} / RTT_{\text{short}} > 2$, Netflix applies `this.longRtt.update(current -> current.doubleValue() * 0.95)`, letting the baseline drop toward current performance faster than the EMA alone; the lab does the same.

6. Drop Backoff Penalty:
Netflix `Gradient2Limit._update` receives `didDrop` but never reads it, so a dropped or timed-out request is just another RTT sample.
The loss-based Netflix limits do back off: `AIMDLimit` and `GradientLimit` multiply by `backoffRatio = 0.9` (`AIMDLimit` accepts `[0.5, 1.0)`), and `VegasLimit` subtracts `log10(limit)`.
The lab's `Gradient2Limiter` adds a loss signal on top of Gradient2: when an admitted request raises, it applies

$$L_{t+1} = \max(L_{\min}, L_t \times \beta_{\text{backoff}})$$

with $\beta_{\text{backoff}} = 0.7$ by default, the CUBIC multiplicative decrease factor `(RFC 9438 Section 4.6)`; TCP Reno halves `(RFC 5681 Section 3.1)`.
Netflix's `AbstractLimiter` only feeds a sample when an admitted request completes (`onSuccess` or `onDropped`); a rejected `acquire` increments a counter and returns `Optional.empty()` without calling the limit `(concurrency-limits v0.5.4 concurrency-limits-core/src/main/java/com/netflix/concurrency/limits/limiter/AbstractLimiter.java, createRejectedListener)`.
The lab middleware follows that rule: shedding a request does not update the limiter.

### Envoy's Adaptive Concurrency Filter

In cloud-native service meshes, adaptive concurrency limits are frequently offloaded to sidecar proxies using Envoy's `envoy.filters.http.adaptive_concurrency` filter `(Envoy v1.40.2 source/extensions/filters/http/adaptive_concurrency/controller/gradient_controller.cc, GradientController::calculateNewLimit)`.
Envoy samples request latency over each `concurrency_update_interval` (required, no default), summarizes the window at `sample_aggregate_percentile` (default p50) to get sampleRTT, and computes:
- `buffered_min_rtt = min_rtt + min_rtt * buffer` with `buffer` defaulting to 25%.
- `gradient = max(0.5, min(2.0, buffered_min_rtt / sample_rtt))`, so unlike Netflix the gradient may reach 2.0 and grow the limit multiplicatively.
- `limit = concurrency_limit * gradient`, then `new_limit = limit + sqrt(limit)`, clamped to `[min_concurrency_limit, max_concurrency_limit]` (`max_concurrency_limit` defaults to 1000).

Because long-running services experience baseline drift across deployments, Envoy does not rely on passive EMAs for the baseline.
Instead, it periodically measures minRTT in an active window governed by configuration parameters:

```yaml
name: envoy.filters.http.adaptive_concurrency
typed_config:
  "@type": type.googleapis.com/envoy.extensions.filters.http.adaptive_concurrency.v3.AdaptiveConcurrency
  gradient_controller_config:
    sample_aggregate_percentile:
      value: 50
    concurrency_limit_params:
      max_concurrency_limit: 1000
      concurrency_update_interval: 0.1s
    min_rtt_calc_params:
      interval: 30s
      request_count: 50
      jitter:
        value: 15
      buffer:
        value: 25
```

The percentage fields are `envoy.type.v3.Percent` messages whose field is `value`, as in the upstream documentation example `(Envoy v1.40.2 api/envoy/extensions/filters/http/adaptive_concurrency/v3/adaptive_concurrency.proto, MinimumRTTCalculationParams)`.
At the start of each minRTT window (every 30 s in this configuration; `interval` has no default, and `0` disables dynamic sampling and requires `fixed_value`), Envoy pins the concurrency limit to `min_concurrency` (default 3) and aggregates `request_count` (default 50) requests into the new minRTT.
The window is also triggered when the limit has sat at the minimum for 5 consecutive sampling windows `(Envoy v1.40.2 docs/root/configuration/http/http_filters/adaptive_concurrency_filter.rst)`.
To prevent all hosts in a cluster from entering the window at once, `jitter` (default 15%) randomly delays the window start by up to that fraction of `interval`.
`min_concurrency_limit` defaults to `min_concurrency`; setting it separately lets the controller clamp hard during overload without lowering the pin used while measuring minRTT.
Envoy skips health-check requests so they cannot bias the samples toward low latency `(Envoy v1.40.2 source/extensions/filters/http/adaptive_concurrency/adaptive_concurrency_filter.cc, AdaptiveConcurrencyFilter::decodeHeaders)`.
When the controller returns `Block`, the filter calls `sendLocalReply` with `concurrency_limit_exceeded_status` (default `503`; values below `400` fall back to `503`), body `reached concurrency limit`, and details `reached_concurrency_limit`, and increments the `rq_blocked` counter.
The filter source sets no response flag and no `x-envoy-overloaded` header; those belong to Envoy's circuit breakers and overload manager.

### HTTP Status Codes and Wire Protocols

The HTTP semantics specification `(RFC 9110 Section 15.6.4)` defines `503 Service Unavailable` for temporary overload:
> The 503 (Service Unavailable) status code indicates that the server is currently unable to handle the request due to a temporary overload or scheduled maintenance, which will likely be alleviated after some delay.
> The server MAY send a Retry-After header field (Section 10.2.3) to suggest an appropriate amount of time for the client to wait before retrying the request.

The same section adds that the existence of `503` "does not imply that a server has to use it when becoming overloaded"; some servers refuse the connection instead.
While some edge proxies emit `429 Too Many Requests` `(RFC 6585 Section 4)` for adaptive shedding, doing so conflates client-identity rate limiting with server-side resource exhaustion.
RFC 6585 defines `429` as "the user has sent too many requests in a given amount of time ("rate limiting")", which points at the caller.
A `503 Service Unavailable` signals that the server is saturated regardless of client identity.
RFC 9110 makes `Retry-After` optional (`MAY`), but a server shedding for concurrency should send it, formatted either as an integer delay in seconds `(RFC 9110 Section 10.2.3)`:

```http
HTTP/1.1 503 Service Unavailable
Content-Type: application/json
Content-Length: 68
Retry-After: 1
X-Concurrency-Limit: 14
X-Concurrency-Inflight: 14

{"error": "concurrency_limit_exceeded", "inflight": 14, "limit": 14}
```

or as an HTTP-date.
When sent with `503`, `Retry-After` "indicates how long the service is expected to be unavailable to the client" `(RFC 9110 Section 10.2.3)`.
The lab defaults to `Retry-After: 1`; a short integer delay helps only if clients honor it and add their own jittered backoff, since every client that receives the same value otherwise retries at the same instant.
`X-Concurrency-Limit` and `X-Concurrency-Inflight` are this lab's own diagnostic headers, not registered fields.

## Numbers and limits

The operational behavior of adaptive concurrency limiters is governed by physical hardware boundaries, algorithm hyperparameters, and protocol timing constraints:

| Parameter / Metric | Typical Value / Formula | Theoretical / Practical Bound | Source / Measurement |
| :--- | :--- | :--- | :--- |
| `initial_limit` | Netflix `Gradient2Limit` and `VegasLimit` `20`; `GradientLimit` `50`; lab `10.0` | `min_limit` to `max_limit` | `concurrency-limits` v0.5.4 builder defaults `(as of 2026-11)` |
| `min_limit` | Netflix `Gradient2Limit` `20`; Envoy `min_concurrency` `3`; lab `2.0` | `>= 1` (must allow probing) | `Gradient2Limit.java` builder; Envoy v1.40.2 `gradient_controller.cc` `GradientControllerConfig` |
| `max_limit` | Netflix `Gradient2Limit` `200`; `VegasLimit` and Envoy `1000`; lab `100.0` | Bounded by file descriptors, pools, and memory | `concurrency-limits` v0.5.4; Envoy v1.40.2 `max_concurrency_limit` default |
| `rtt_tolerance` ($\tau$) | Netflix `Gradient2Limit` `1.5`; `GradientLimit` `2.0`; Envoy buffer `25%`; lab `1.25` | `>= 1.0` (enforced by Netflix builder) | `Gradient2Limit.java`, `GradientLimit.java`, `gradient_controller.cc` |
| `alpha_short` | Netflix: none (raw sample); lab `0.5` | `0` to `1` | `Gradient2Limit.java` `_update` |
| `alpha_long` | Netflix `2 / (600 + 1)` ~ `0.0033` after a 10-sample warmup; lab `0.05` | `0` to `1` | `ExpAvgMeasurement.java` `add` |
| `smoothing` ($\sigma$) | Netflix `Gradient2Limit` `0.2`; `VegasLimit` `1.0`; lab `0.2` | `0` to `1` | `concurrency-limits` v0.5.4 builder defaults |
| `backoff_factor` ($\beta$) | Netflix `AIMDLimit` and `GradientLimit` `0.9`; `Gradient2Limit` none; lab `0.7` | `AIMDLimit` accepts `[0.5, 1.0)` | `AIMDLimit.java`; CUBIC `0.7` `(RFC 9438 Section 4.6)`; Reno `0.5` `(RFC 5681 Section 3.1)` |
| `app_limited_threshold` | Netflix `inflight < limit / 2` (Gradient, Gradient2) and `inflight * 2 < limit` (Vegas); lab `0.5` | `0` to `1` | `Gradient2Limit.java`, `VegasLimit.java` |
| Gradient Clamp Range | Netflix `[0.5, 1.0]`; Envoy `[0.5, 2.0]` | Fixed in source | `Gradient2Limit.java` `_update`; `gradient_controller.cc` `calculateNewLimit` |
| Envoy `min_rtt_calc_params.interval` | No default; docs example `60s`; `0` disables dynamic sampling (needs `fixed_value`) | `>= 1ms` (proto validation) | Envoy v1.40.2 `adaptive_concurrency.proto` |
| Envoy `request_count`, `jitter`, `buffer`, percentile | `50`, `15%`, `25%`, `p50` | `request_count > 0` | Envoy v1.40.2 `gradient_controller.cc` defaults |
| In-flight admission overhead (admitted path) | Median `0.90` us per request (5 runs: `0.77` to `3.13` us) | Noisy; dominated by interpreter overhead | Verifier script: 200,000 awaits of `AdaptiveConcurrencyMiddleware` around a no-op ASGI app minus the bare app, CPython 3.14.6, macOS 27.3 (Darwin 27.3.0) arm64, Apple M3 Pro, 2026-11-21 |
| Shed `503` round trip | p50 `0.161` ms, p99 `5.61` ms over 5,000 requests | In-process only; excludes network | Same machine and runtime, `httpx` 0.28.1 `ASGITransport` against a middleware whose ceiling is 0, 2026-11-21 |

Hardware capacity dictates the absolute ceiling of the concurrency limit.
No general figure for how many concurrent database queries an asyncio or `uvloop` worker sustains before degrading is given here, because no primary source or lab measurement backs one; find the knee per service with a load test.

## Portability

Adaptive concurrency limiting applies across HTTP versions, ASGI execution servers, and CPython interpreter targets.
Lab matrix runs were paused by the user on 2026-11-11, so only the workspace interpreter leg was executed:

| Environment / Subsystem | Support Status | Key Behavioral Invariant | Primary Source / Specification |
| :--- | :--- | :--- | :--- |
| CPython `3.12.16` | Not run (matrix paused) | Single event loop thread; `+= 1` between `await` points cannot interleave | asyncio cooperative scheduling |
| CPython `3.13.18` | Not run (matrix paused) | Same as above | asyncio cooperative scheduling |
| CPython `3.14.6` | Passed | Workspace interpreter | Lab run: `11 passed in 0.30s` on macOS 27.3 arm64, 2026-11-21 |
| CPython `3.14.10` | Not run (matrix paused) | Same as `3.14.6` | asyncio cooperative scheduling |
| CPython `3.15.2` | Not run (matrix paused) | Same as above | asyncio cooperative scheduling |
| CPython `3.15.2t` (Free-Threaded) | Not run (matrix paused) | A middleware instance shared by several threads needs a `threading.Lock` around the counter | PEP 703 free-threading model |
| Uvicorn `0.54.0` | Not run under a real server | Pure ASGI 3 middleware; non-`http` scopes pass through unlimited | Installed in the lab venv; lab uses `httpx.ASGITransport` |
| Hypercorn `0.18.0` | Not run under a real server | Same | Installed in the lab venv |
| Granian `2.8.7` | Not run under a real server | Same | Installed in the lab venv |
| HTTP/1.1 | Supported | Concurrent in-flight requests need separate connections in practice, because pipelined responses must be returned in request order | `(RFC 9112 Section 9.3.2)` |
| HTTP/2 | Supported | Each request is a stream; a `503` is a normal response on that stream; `RST_STREAM` with `REFUSED_STREAM` signals the request was not processed | `(RFC 9113 Section 5.1.2)`, `(RFC 9113 Section 8.7)` |
| HTTP/3 over QUIC | Supported | Each request is its own client-initiated bidirectional stream; `H3_REQUEST_REJECTED` signals the request was not processed | `(RFC 9114 Section 4.1)`, `(RFC 9114 Section 4.1.1)` |

On free-threaded CPython (`3.15.2t`), multiple OS threads execute Python bytecode simultaneously within a single process (PEP 703).
Within one asyncio event loop, updating an integer counter (`self._inflight += 1`) cannot interleave with another coroutine on either build, because the loop runs on one thread and task switches only occur at `await` suspension points.
The hazard appears only when one middleware instance is shared by several threads, for example several event loops in one process on a free-threaded build; then the counter needs a `threading.Lock` or an atomic, and `asyncio.Lock` does not help because it is not thread-safe.
Under HTTP/2 and HTTP/3, a shed `503` is an ordinary final response on the affected stream and leaves the connection open for other multiplexed requests.
A server that rejects before any processing can instead reset the stream with `REFUSED_STREAM` (HTTP/2) or `H3_REQUEST_REJECTED` (HTTP/3), which tells the client the request is safe to retry even if it is not idempotent `(RFC 9113 Section 8.7)`.

## Worked example

The implementation is structured into two core components: algorithm engines implementing the `ConcurrencyLimitAlgorithm` protocol and an ASGI middleware that intercepts requests at the service boundary.
The complete implementation is available at [implementation](../labs/src/api_labs/f16_resilience_rate_limiting_and_idempotency/adaptive_concurrency.py) and the test suite at [test](../labs/tests/f16_resilience_rate_limiting_and_idempotency/test_adaptive_concurrency_limits_littles_law_vegas_and_gradient2.py).

Below is a simplified excerpt of the lab file (the `VegasLimiter` class is omitted; every other line is byte-identical) showing the `Gradient2Limiter` and `AdaptiveConcurrencyMiddleware`:

```python
"""Adaptive concurrency limiting algorithms and ASGI middleware.

Implements Little's Law capacity bounding, TCP Vegas queue estimation,
and Gradient2 dual-window latency tracking to protect services from overload.
"""

from __future__ import annotations

import json
import math
import time
from typing import TYPE_CHECKING, Protocol, runtime_checkable

if TYPE_CHECKING:
    from collections.abc import Callable

    from starlette.types import ASGIApp, Receive, Scope, Send


@runtime_checkable
class ConcurrencyLimitAlgorithm(Protocol):
    """Protocol for adaptive concurrency control algorithms."""

    def update(
        self,
        sample_rtt_ms: float,
        inflight: int,
        did_drop: bool = False,
    ) -> float:
        """Update internal latency tracking and recalculate concurrency limit."""
        ...

    def get_limit(self) -> float:
        """Return the current concurrency ceiling."""
        ...


class Gradient2Limiter:
    """Gradient2 adaptive concurrency limiter with dual-window latency tracking.

    Maintains long-term baseline RTT and short-term smoothed RTT using
    exponential moving averages. Calculates gradient = (tolerance * long_rtt) / short_rtt,
    clamped to [0.5, 1.0], preventing catastrophic drops while shedding load.
    Includes app-limited utilization gating and fast baseline recovery.
    """

    def __init__(
        self,
        initial_limit: float = 10.0,
        min_limit: float = 2.0,
        max_limit: float = 100.0,
        rtt_tolerance: float = 1.25,
        alpha_long: float = 0.05,
        alpha_short: float = 0.5,
        smoothing: float = 0.2,
        backoff_factor: float = 0.7,
        app_limited_threshold: float = 0.5,
    ) -> None:
        self._limit = float(initial_limit)
        self._min_limit = float(min_limit)
        self._max_limit = float(max_limit)
        self._tolerance = float(rtt_tolerance)
        self._alpha_long = float(alpha_long)
        self._alpha_short = float(alpha_short)
        self._smoothing = float(smoothing)
        self._backoff_factor = float(backoff_factor)
        self._app_limited_threshold = float(app_limited_threshold)

        self._long_rtt_ms: float | None = None
        self._short_rtt_ms: float | None = None

    @property
    def current_limit(self) -> float:
        """Return current float concurrency limit."""
        return self._limit

    @property
    def long_rtt_ms(self) -> float | None:
        """Return smoothed long-term baseline RTT in milliseconds."""
        return self._long_rtt_ms

    @property
    def short_rtt_ms(self) -> float | None:
        """Return smoothed short-term RTT in milliseconds."""
        return self._short_rtt_ms

    def get_limit(self) -> float:
        """Return current limit ceiling."""
        return self._limit

    def update(
        self,
        sample_rtt_ms: float,
        inflight: int,
        did_drop: bool = False,
    ) -> float:
        """Recalculate concurrency limit using Gradient2 algorithm."""
        if did_drop:
            self._limit = max(self._min_limit, self._limit * self._backoff_factor)
            return self._limit

        if sample_rtt_ms <= 0.0:
            return self._limit

        if self._long_rtt_ms is None or self._short_rtt_ms is None:
            self._long_rtt_ms = sample_rtt_ms
            self._short_rtt_ms = sample_rtt_ms
        else:
            # Update short-term and long-term exponential moving averages
            self._short_rtt_ms = (
                1.0 - self._alpha_short
            ) * self._short_rtt_ms + self._alpha_short * sample_rtt_ms
            self._long_rtt_ms = (
                1.0 - self._alpha_long
            ) * self._long_rtt_ms + self._alpha_long * sample_rtt_ms

            # Fast recovery: if long_rtt lingers above 2x short_rtt after an incident
            if self._long_rtt_ms / max(1e-6, self._short_rtt_ms) > 2.0:
                self._long_rtt_ms *= 0.95

        # Gradient = (tolerance * long_rtt) / short_rtt
        raw_gradient = (self._tolerance * self._long_rtt_ms) / max(1e-6, self._short_rtt_ms)
        gradient = max(0.5, min(1.0, raw_gradient))

        # App-limited gating: do not expand limit if system is underutilized
        if inflight < self._limit * self._app_limited_threshold and gradient >= 1.0:
            return self._limit

        # Target limit = limit * gradient + headroom
        headroom = math.sqrt(self._limit)
        target_limit = self._limit * gradient + headroom

        # Smooth update
        self._limit = (1.0 - self._smoothing) * self._limit + self._smoothing * target_limit
        self._limit = max(self._min_limit, min(self._max_limit, self._limit))
        return self._limit


class AdaptiveConcurrencyMiddleware:
    """Pure ASGI middleware enforcing adaptive concurrency limits.

    Sheds excess requests with HTTP 503 and Retry-After header when in-flight
    requests reach or exceed the current adaptive concurrency ceiling.
    """

    def __init__(
        self,
        app: ASGIApp,
        limiter: ConcurrencyLimitAlgorithm,
        rejection_status: int = 503,
        retry_after_seconds: int = 1,
        clock: Callable[[], float] | None = None,
    ) -> None:
        self._app = app
        self._limiter = limiter
        self._rejection_status = rejection_status
        self._retry_after = retry_after_seconds
        self._clock = clock or time.monotonic
        self._inflight = 0

    @property
    def inflight(self) -> int:
        """Return current number of requests actively in flight."""
        return self._inflight

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        """Process ASGI request with concurrency gating and latency measurement."""
        if scope["type"] != "http":
            await self._app(scope, receive, send)
            return

        current_ceiling = int(self._limiter.get_limit())
        if self._inflight >= current_ceiling:
            # Shed load immediately. A rejection is not an RTT sample and must not
            # feed the limiter: penalizing every shed request would shrink the limit
            # further under overload and spiral it down to min_limit.
            body = json.dumps(
                {
                    "error": "concurrency_limit_exceeded",
                    "inflight": self._inflight,
                    "limit": current_ceiling,
                }
            ).encode("utf-8")
            response_headers: list[tuple[bytes, bytes]] = [
                (b"content-type", b"application/json"),
                (b"content-length", str(len(body)).encode("ascii")),
                (b"retry-after", str(self._retry_after).encode("ascii")),
                (b"x-concurrency-limit", str(current_ceiling).encode("ascii")),
                (b"x-concurrency-inflight", str(self._inflight).encode("ascii")),
            ]
            await send(
                {
                    "type": "http.response.start",
                    "status": self._rejection_status,
                    "headers": response_headers,
                }
            )
            await send(
                {
                    "type": "http.response.body",
                    "body": body,
                    "more_body": False,
                }
            )
            return

        self._inflight += 1
        start_time = self._clock()
        try:
            await self._app(scope, receive, send)
        except Exception:
            elapsed_ms = (self._clock() - start_time) * 1000.0
            self._limiter.update(elapsed_ms, self._inflight, did_drop=True)
            raise
        else:
            elapsed_ms = (self._clock() - start_time) * 1000.0
            self._limiter.update(elapsed_ms, self._inflight, did_drop=False)
        finally:
            self._inflight -= 1
```

Executing the suite once against CPython 3.14.6 on macOS 27.3 (Darwin 27.3.0, arm64, Apple M3 Pro) on 2026-11-21 produced this captured output:

```text
$ uv run --frozen pytest tests/f16_resilience_rate_limiting_and_idempotency/test_adaptive_concurrency_limits_littles_law_vegas_and_gradient2.py -v
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Adaptive-Concurrency-Limits-Littles-Law-Vegas-and-Gradient2/verify/labs/.venv/bin/python
cachedir: .pytest_cache
hypothesis profile 'default'
rootdir: /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Adaptive-Concurrency-Limits-Littles-Law-Vegas-and-Gradient2/verify/labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 11 items

tests/f16_resilience_rate_limiting_and_idempotency/test_adaptive_concurrency_limits_littles_law_vegas_and_gradient2.py::test_littles_law_equilibrium_concurrency PASSED [  9%]
tests/f16_resilience_rate_limiting_and_idempotency/test_adaptive_concurrency_limits_littles_law_vegas_and_gradient2.py::test_vegas_expands_under_no_queue_delay PASSED [ 18%]
tests/f16_resilience_rate_limiting_and_idempotency/test_adaptive_concurrency_limits_littles_law_vegas_and_gradient2.py::test_vegas_contracts_when_queue_delay_rises PASSED [ 27%]
tests/f16_resilience_rate_limiting_and_idempotency/test_adaptive_concurrency_limits_littles_law_vegas_and_gradient2.py::test_vegas_equilibrium_deadband PASSED [ 36%]
tests/f16_resilience_rate_limiting_and_idempotency/test_adaptive_concurrency_limits_littles_law_vegas_and_gradient2.py::test_gradient2_expands_when_rtt_at_baseline PASSED [ 45%]
tests/f16_resilience_rate_limiting_and_idempotency/test_adaptive_concurrency_limits_littles_law_vegas_and_gradient2.py::test_gradient2_contracts_when_queueing_latency_rises PASSED [ 54%]
tests/f16_resilience_rate_limiting_and_idempotency/test_adaptive_concurrency_limits_littles_law_vegas_and_gradient2.py::test_gradient2_app_limited_prevents_unearned_limit_growth PASSED [ 63%]
tests/f16_resilience_rate_limiting_and_idempotency/test_adaptive_concurrency_limits_littles_law_vegas_and_gradient2.py::test_gradient2_fast_recovery_on_sudden_latency_drop PASSED [ 72%]
tests/f16_resilience_rate_limiting_and_idempotency/test_adaptive_concurrency_limits_littles_law_vegas_and_gradient2.py::test_gradient2_drop_penalty_on_error_or_timeout PASSED [ 81%]
tests/f16_resilience_rate_limiting_and_idempotency/test_adaptive_concurrency_limits_littles_law_vegas_and_gradient2.py::test_asgi_middleware_admits_within_limit_and_sheds_excess PASSED [ 90%]
tests/f16_resilience_rate_limiting_and_idempotency/test_adaptive_concurrency_limits_littles_law_vegas_and_gradient2.py::test_asgi_middleware_inflight_counter_invariants_on_handler_crash PASSED [100%]

============================== 11 passed in 0.30s ==============================
```

## Pitfalls

> [!warning] Pitfall 1: Base RTT Poisoning from Cold-Start Initialization
> **Trigger:** Recording the latency baseline from whatever requests arrive first after boot, including in-memory health checks or cache hits, in a limiter that keeps the minimum observed RTT.
> **Symptom:** If the baseline is captured from an abnormally fast ping (for example, 0.5 ms), standard database-backed requests (averaging 15 ms) appear 30x slower than baseline, forcing the gradient to its 0.5 clamp and driving the ceiling down to `min_limit` until the baseline is re-probed; Netflix's `Gradient2Limit` Javadoc names this bias toward "an impractically low base RTT resulting in excessive load shedding" as the reason it uses averages instead of the minimum `(concurrency-limits v0.5.4 Gradient2Limit.java, class Javadoc)`.
> **Fix:** Exclude health-check traffic from sampling, as Envoy does in `AdaptiveConcurrencyFilter::decodeHeaders`, track an averaged long-term baseline instead of a minimum, and periodically re-probe any minimum-based baseline (`VegasLimit` resets `rtt_noload` every `probeJitter * 30 * limit` samples).

> [!warning] Pitfall 2: App-Limited Unearned Growth (The Off-Peak Trap)
> **Trigger:** Omitting utilization checks when updating concurrency limits during low-volume periods (such as overnight traffic dips).
> **Symptom:** When an API receives 2 requests per second against an initial limit of 20, responses return in uncontended baseline time (gradient = 1.0).
> If the algorithm unconditionally adds headroom, the concurrency ceiling silently inflates to `max_limit` (such as 1,000).
> When morning peak traffic hits, the limiter allows 1,000 simultaneous requests into unscaled backends before latency feedback can pull it down.
> **Fix:** Enforce app-limited gating: do not expand the limit unless active in-flight requests are at least half the current ceiling, which is the check Netflix hard-codes as `inflight < estimatedLimit / 2` in `Gradient2Limit._update`.

> [!warning] Pitfall 3: Cyclic Call Paths Sharing One Limit
> **Trigger:** Applying an adaptive concurrency limit to a service that is re-entered by its own downstream calls (Service A calls Service B, which synchronously calls back into Service A for metadata enrichment).
> **Symptom:** Under load, A's in-flight slots are held by outer requests that are waiting on B, while B's callbacks into A count against the same limit and are shed with `503`.
> Every outer request then fails even though A does little real work, and if B retries the callback the outer requests hold their slots longer, so the loop amplifies.
> **Fix:** Eliminate synchronous circular call patterns across service boundaries, or give re-entrant internal calls their own limiter partition so they cannot be starved by the outer requests that depend on them.

> [!warning] Pitfall 4: Synchronized minRTT Probing Windows
> **Trigger:** Running many Envoy proxies with the same `min_rtt_calc_params.interval` and `jitter` set to `0`.
> **Symptom:** Every host enters its minRTT window together and pins its limit to `min_concurrency` (3 by default), so the whole cluster sheds at once; Envoy's documentation warns of "a noticeable increase in request 503s during the minRTT measurement window" even for one host `(Envoy v1.40.2 docs/root/configuration/http/http_filters/adaptive_concurrency_filter.rst)`.
> **Fix:** Keep `jitter` enabled (default 15% of `interval`), enable retries on `503` with the `previous_hosts` retry predicate as the documentation recommends, and set `min_concurrency_limit` separately from `min_concurrency` if you need a lower overload floor than the probing pin.

> [!warning] Pitfall 5: In-Flight Counter Leaks from Unhandled Generator/Streaming Crashes
> **Trigger:** Tracking in-flight concurrency with manual increment and decrement calls without an unconditional `try...finally` block around the downstream ASGI call.
> **Symptom:** When a client disconnects midway through a streaming response, the ASGI server may cancel the application task, and `asyncio.CancelledError` (a `BaseException`, not an `Exception`) skips any decrement placed after the `await` or inside `except Exception`.
> The `inflight` counter leaks upward until the middleware sheds 100% of incoming traffic.
> **Fix:** Wrap request execution inside an unconditional `try...finally` block ensuring `inflight -= 1` executes under cancellation, exceptions, and normal completion; the lab does this, and on cancellation it records no sample at all because its `except Exception` branch does not match.

## Security and robustness

Enforcing adaptive concurrency limits at the ingress layer mitigates OWASP API Security risk API4:2023 (Unrestricted Resource Consumption), and a misconfigured limiter (no limit, or a `max_limit` far above backend capacity) is an instance of API8:2023 (Security Misconfiguration).
Without concurrency protection, attackers exploit asymmetric execution paths: sending computationally intensive search queries, oversized cryptographic payloads, or unindexed database filters at modest request rates (e.g., 50 RPS) to saturate thread pools and CPU cores without triggering volumetric IP-based token bucket limits.
An adaptive limiter reacts to the resulting queue delay within a few update intervals and sheds incoming requests, but a single global limiter sheds cheap and expensive requests alike.

However, adaptive concurrency algorithms introduce specific algorithmic threat models that require defensive hardening:

1. Delay Injection and Queue-Delay Manipulation:
If an attacker identifies an endpoint whose execution time can be inflated arbitrarily (for example, triggering regex backtracking or slow external webhooks), the resulting latency inflation inflates $RTT_{\text{short}}$.
If this latency inflation is shared across a global limiter, the gradient drops, penalizing fast, lightweight endpoints across the entire service.
To defend against this, deploy separate bulkhead limiters partitioned by route category (e.g., separating lightweight `/users/{id}` reads from heavy `/reports/generate` batch queries).

2. Slowloris and Slow-Read Attacks:
Attackers who read HTTP response bodies at trickle rates (1 byte every few seconds) can hold in-flight slots open for a long time.
In the lab middleware, the timer stops when the downstream app returns, and an ASGI app returns only after its last `await send(...)`; servers with write flow control (Uvicorn awaits `self.flow.drain()` in `uvicorn/protocols/http/h11_impl.py` in 0.54.0) make that `send` wait for a slow reader, so the slow read inflates both the in-flight count and the RTT sample.
Enforce request-body and response-write timeouts at the reverse proxy (for example nginx `client_body_timeout` and `send_timeout`) so a trickling client cannot hold a slot indefinitely.

3. Retry Storm Amplification on 503 Responses:
Shed traffic that is retried immediately returns as a larger ingress flood.
Send `Retry-After` on every concurrency-shed `503` (RFC 9110 only says `MAY`, so treat this as a house rule), and require clients to implement exponential backoff with full jitter and a retry budget, because a fixed `Retry-After` alone synchronizes retries.

## The principal's view

From the perspective of a principal or staff-plus engineer, adaptive concurrency limits represent the dividing line between brittle capacity guessing and autonomous self-protecting infrastructure.
Traditional capacity engineering relies on load testing against static staging environments to pick arbitrary numbers for maximum worker threads, database pool sizes, and ingress rate limits.
These numbers are invalidated by code deployments, cloud instance migrations, database auto-vacuuming, and fluctuating query parameters.
Adaptive concurrency limits replace guesswork with closed-loop negative feedback control.

However, adopting adaptive limits requires architectural trade-offs:

1. Ingress Proxy vs Application Middleware:
Placing adaptive limits inside application middleware (such as ASGI or gRPC interceptors) provides precise per-endpoint awareness and access to application context (such as customer tier or authentication scopes).
However, when an application runtime is CPU-starved or experiencing extreme memory pressure, executing middleware Python code to inspect in-flight counters still consumes event loop cycles, and requests already queued in the server's accept backlog are invisible to it.
In high-throughput architectures, the principal delegates coarse-grained protection to Envoy sidecars or API gateways (using `envoy.filters.http.adaptive_concurrency`), while maintaining granular route-level bulkhead limits in application middleware.

2. When NOT to Use Adaptive Concurrency Limits:
Adaptive concurrency limits assume that service latency under nominal load is relatively stable and that latency inflation signals queueing.
Do not deploy adaptive concurrency limits on services with inherently bimodal or multimodal latency distributions.
For example, an API endpoint that completes in 2 ms on a cache hit and 500 ms on a cache miss will produce chaotic gradient oscillations, continually throttling cache-miss traffic even when backend systems are completely idle.
Similarly, batch processing APIs, long-polling endpoints, and WebSocket connections have residence times set by the client or the workload rather than by queueing, so latency carries no congestion signal; Little's Law still holds, but the gradient is meaningless, and they need static semaphore bulkheads or token buckets.
The lab middleware passes non-`http` scopes, including `websocket`, straight through without limiting them.

3. Operational Observability and SRE Contracts:
Adaptive limiters must never operate as opaque black boxes.
Export real-time metrics for `current_limit`, `inflight`, `rtt_long`, `rtt_short`, `gradient`, and `dropped_requests_total` to Prometheus or OpenTelemetry, as Envoy does with its `gradient`, `burst_queue_size`, and `rq_blocked` statistics.
Alerting rules should fire not when the limit contracts (which reflects expected protection), but when the limit remains pegged at `min_limit` for more than 60 seconds, indicating sustained backend degradation.

## Interview questions

> [!question] L5: Explain the difference between rate limiting and concurrency limiting, and explain why rate limiting is insufficient to prevent server overload.
>
> > [!success]- Answer
> > Rate limiting restricts the number of requests arriving over a fixed time interval, such as 1,000 requests per second.
> > Concurrency limiting restricts the number of requests actively in flight inside the server boundary at any single instant.
> > Rate limiting assumes request processing duration is constant and predictable.
> > When backend dependencies slow down, requests take longer to complete, causing in-flight requests to accumulate rapidly even if the arrival rate stays well below the rate limit.
> > This queue accumulation exhausts memory, connection pools, and worker threads, causing latency collapse that rate limiters cannot detect.
> >
> > Follow-up: If an API server has 32 worker threads and an endpoint's latency spikes from 10 ms to 1,000 ms, what arrival rate in requests per second will saturate the server?

> [!question] L6: Walk through the mathematical relationship between Little's Law and application bufferbloat during an overload event.
>
> > [!success]- Answer
> > Little's Law states that average concurrency equals average throughput multiplied by average residency time, expressed as $L = \lambda \times W$.
> > Total latency consists of service processing time plus queue waiting time, $R = R_{\text{proc}} + W_{\text{queue}}$.
> > Below the hardware saturation knee, queue wait is zero and latency remains at baseline $R_{\min}$, allowing throughput to increase linearly with concurrency.
> > Above saturation, hardware throughput hits a ceiling $C$, meaning additional in-flight requests cannot increase throughput and instead accumulate in software buffers.
> > Queue wait time grows as $(N - N^*) / C$, causing latency to grow linearly while throughput plateaus, or falls once context switching and memory pressure add overhead.
> > Application bufferbloat occurs when large queues hide the saturation point, converting useful throughput into wasted processing of requests that clients have already timed out and abandoned.
> >
> > Follow-up: Why does LIFO queueing outperform FIFO queueing when an application buffer has already bloomed past client timeout thresholds?

> [!question] L6: How does TCP Vegas estimate queue backlog, and what causes base RTT drift in application environments?
>
> > [!success]- Answer
> > TCP Vegas computes expected throughput as $\text{Window} / RTT_{\min}$ and actual throughput as $\text{Window} / RTT_{\text{actual}}$.
> > The difference between expected and actual throughput multiplied by $RTT_{\min}$ yields the estimated queue backlog: $\text{QueueSize} = \text{Window} \times (1 - RTT_{\min} / RTT_{\text{actual}})$.
> > If queue size is below $\alpha$, the window increments; if above $\beta$, the window decrements.
> > Base RTT drift occurs when structural changes alter baseline execution time without indicating overload, such as a database schema migration, cloud VM live-migration, or JVM/Python warm-up.
> > If baseline latency increases permanently, an outdated low $RTT_{\min}$ causes the algorithm to view all subsequent traffic as queued, permanently depressing the concurrency limit, which is why Netflix `VegasLimit` periodically re-probes `rtt_noload`.
> >
> > Follow-up: How does Envoy's Adaptive Concurrency filter solve base RTT drift during long-running production service lifecycles?

> [!question] L6: Predict the output: The lab's `Gradient2Limiter` is built with `initial_limit=20.0`, `rtt_tolerance=1.25`, `alpha_long=0.1`, `alpha_short=0.5`, and `smoothing=0.2`, primed with one 10 ms sample at 20 in flight, then fed ten 50 ms samples (5x baseline) at 20 in flight. What does the limit do?
>
> > [!success]- Answer
> > The priming sample sets both EMAs to 10 ms; the raw gradient is 1.25, clamped to 1.0, and 20 in flight is not app-limited, so the limit grows to `0.8 * 20 + 0.2 * (20 + sqrt(20))` = `20.894`.
> > On the first 50 ms sample, short RTT becomes 30 ms and long RTT 14 ms, so the raw gradient is `1.25 * 14 / 30` = `0.5833`, above the 0.5 floor, and the limit falls only to `20.067`.
> > The raw gradient bottoms at `0.5500` on step 2 and never reaches the clamp, because with `alpha_long=0.1` the long-term baseline absorbs the new latency quickly.
> > The limit falls to a minimum of `17.466` at step 6 and then rises again, reaching `18.590` at step 10 with a raw gradient of `0.9020`.
> > These values come from running the lab class on CPython 3.14.6 on 2026-11-21; the lesson is that a fast long window normalizes sustained overload as the new baseline, which is why Netflix uses a factor of about 0.0033 (`longWindow = 600`).
> >
> > Follow-up: Why does the Gradient2 formula include an additive queue term ($\sqrt{L}$ in the lab and Envoy, a constant 4 in Netflix `Gradient2Limit`) alongside the multiplicative gradient?

> [!question] L7: Debug this API: An engineering team reports that after deploying an ASGI adaptive concurrency middleware, their service sheds 40% of morning peak traffic with 503 errors despite CPU utilization sitting at only 25%.
>
> > [!success]- Answer
> > First check whether the middleware feeds rejections back into the limiter: if every shed request is recorded as a drop and multiplies the limit by a backoff factor, the first morning burst drives the limit down by about 30% per rejection, causing more rejections, until it is pinned at `min_limit`.
> > Netflix's `AbstractLimiter` never samples a rejected `acquire`, and the lab middleware does not either.
> > Second, the limit may have been depressed overnight, for example by a maintenance job that inflated latency, and an app-limited gate that freezes all updates (as Netflix's does) keeps it there until in-flight reaches half the limit.
> > Third, an unindexed query or downstream lock on one route may have inflated shared RTT tracking across all routes.
> > To fix this, stop sampling rejections, partition limiters into route-level bulkheads, add fast recovery decay for baseline RTT, and verify that health-check traffic is excluded from limiter calculations.
> >
> > Follow-up: How would you structure Canary deployments to validate that a newly deployed adaptive concurrency filter does not introduce false-positive shedding?

> [!question] L6: Why is HTTP status 503 preferable to 429 when shedding traffic under adaptive concurrency limits, and what headers must accompany it?
>
> > [!success]- Answer
> > RFC 9110 Section 15.6.4 defines `503 Service Unavailable` as the server being unable to handle the request "due to a temporary overload or scheduled maintenance, which will likely be alleviated after some delay".
> > RFC 6585 Section 4 defines `429 Too Many Requests` as the user having "sent too many requests in a given amount of time", which blames a specific caller.
> > Concurrency shedding is an internal server resource protection mechanism, not a punitive measure against a specific client account.
> > No header is required: RFC 9110 says the server `MAY` send `Retry-After`, but a well-behaved shedding server should send it with a delay in seconds so clients know when to retry.
> > Diagnostic headers such as `X-Concurrency-Limit` and `X-Concurrency-Inflight` (unregistered, lab-specific) can aid upstream observability.
> >
> > Follow-up: How should upstream microservice HTTP clients handle a 503 response containing a `Retry-After: 2` header to avoid herd effects?

> [!question] L7: Design an adaptive concurrency control system for a multi-tenant API gateway handling both sub-millisecond key-value lookups and multi-second analytical queries.
>
> > [!success]- Answer
> > A single global adaptive concurrency limiter will fail because analytical queries will permanently poison the baseline RTT, causing lookups to be shed falsely.
> > The architecture must first classify incoming requests into distinct traffic classes or bulkhead slices based on URL path or tenant SLA.
> > Each traffic class receives an independent `Gradient2Limiter` instance with class-specific parameters, such as a 5 ms baseline for lookups and a 2,000 ms baseline for analytics.
> > Global thread pools and database connections are partitioned into isolated quotas, ensuring analytical saturation cannot starve lookup capacity.
> > If the underlying database CPU experiences global saturation, a secondary supervisor limiter scales down the limits across all child bulkheads proportionally.
> >
> > Follow-up: How do you prevent low-priority background batch tenants from starving high-priority interactive tenants when both share the same database replica pool?

> [!question] L6: What invariant must be maintained when implementing concurrency-limiting middleware in Python ASGI applications to prevent permanent counter leakage?
>
> > [!success]- Answer
> > The in-flight concurrency counter must be decremented inside an unconditional `finally` block enclosing the downstream application call.
> > If an endpoint handler raises an uncaught exception, or if the client disconnects causing the ASGI server to cancel the task coroutine, standard execution flow terminates abruptly; `asyncio.CancelledError` is a `BaseException`, so `except Exception` does not see it.
> > Without a `finally` block, the decrement step is skipped, causing the in-flight counter to increment monotonically until it reaches the limit ceiling.
> > Once leaked, the middleware permanently believes the server is saturated and rejects all subsequent valid requests with 503 Service Unavailable.
> >
> > Follow-up: In free-threaded CPython (3.15t), when does the in-flight variable need a `threading.Lock` even within pure Python code, and why does `asyncio.Lock` not suffice?

## Related

Prerequisites: [[Circuit-Breakers-State-Machines-Half-Open-Probing-and-When-Not-to-Use-Them]]

Next: [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/17-Concurrency-in-Web-Services-and-Coding]]
- [[Bulkhead-Isolation-and-Per-Dependency-Resource-Partitioning]]
- [[Multi-Tier-Rate-Limiting-Quotas-Concurrency-Limits-and-Cost-Budgets]]
- [[Rate-Limiting-Algorithms-Token-Bucket-Leaky-Bucket-and-Sliding-Window]]
- [[Retries-Exponential-Backoff-Full-vs-Decorrelated-Jitter-and-Stamina]]
- [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]]
- [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]]
- Lab: `labs/tests/f16_resilience_rate_limiting_and_idempotency/test_adaptive_concurrency_limits_littles_law_vegas_and_gradient2.py`

## Further reading

- Little, J. D. C. (1961). *A Proof for the Queuing Formula: L = \lambda W*. Operations Research, 9(3), pp. 383-387.
  The original mathematical proof establishing that average items in a queuing system equal arrival rate multiplied by average residence time.
- Brakmo, L. S., and Peterson, L. L. (1995). *TCP Vegas: End to End Congestion Avoidance on a Global Internet*. IEEE Journal on Selected Areas in Communications, 13(8), pp. 1465-1480.
  The foundational paper introducing delay-based congestion control and queue backlog estimation using round-trip time deltas.
- Netflix `concurrency-limits` v0.5.4 source: `Gradient2Limit.java`, `GradientLimit.java`, `VegasLimit.java`, and `AbstractLimiter.java`.
  The reference implementation whose defaults and update rules this note compares against the lab.
- Landau, E., Thurston, W., and Bozarth, T. (2018-03-23). *Performance Under Load: Adaptive Concurrency Limits @ Netflix*. Netflix TechBlog.
  The design overview translating TCP congestion control to microservice RPC protection; it states Little's law and defines `gradient = RTTnoload / RTTactual` (read via a Wayback Machine capture, because the live page returns HTTP 403 to non-browser clients).
- Envoy Proxy v1.40.2. *Adaptive Concurrency* filter documentation and `gradient_controller.cc`.
  The production C++ gradient controller, minRTT probing, and its configuration defaults.
- Fielding, R., Nottingham, M., and Reschke, J. (2022). *RFC 9110: HTTP Semantics*. IETF Standard.
  Defines `503 Service Unavailable` (Section 15.6.4) and the `Retry-After` header field (Section 10.2.3).
- Nottingham, M., and Fielding, R. (2012). *RFC 6585: Additional HTTP Status Codes*. IETF.
  Defines `429 Too Many Requests` (Section 4), the rate-limiting status that concurrency shedding should not reuse.
