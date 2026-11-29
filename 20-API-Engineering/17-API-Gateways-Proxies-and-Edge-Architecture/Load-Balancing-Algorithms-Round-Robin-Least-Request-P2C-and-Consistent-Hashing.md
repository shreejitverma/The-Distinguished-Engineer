---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/load_balancing/load_balancers"
  - "https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/load_balancing/overview"
  - "https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/load_balancing/panic_threshold"
  - "https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/load_balancing/slow_start"
  - "https://www.envoyproxy.io/docs/envoy/latest/api-v3/config/cluster/v3/cluster.proto"
  - "https://www.envoyproxy.io/docs/envoy/latest/api-v3/config/route/v3/route_components.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/load_balancing_policies/least_request/least_request_lb.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/load_balancing_policies/least_request/least_request_lb.h"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/load_balancing_policies/ring_hash/ring_hash_lb.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/load_balancing_policies/ring_hash/ring_hash_lb.h"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/load_balancing_policies/maglev/maglev_lb.cc"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/load_balancing_policies/common/thread_aware_lb_impl.cc"
  - "https://nginx.org/en/docs/http/ngx_http_upstream_module.html"
  - "https://raw.githubusercontent.com/nginx/nginx/release-1.28.0/src/http/ngx_http_upstream_round_robin.c"
  - "https://raw.githubusercontent.com/nginx/nginx/release-1.28.0/src/http/modules/ngx_http_upstream_random_module.c"
  - "https://raw.githubusercontent.com/nginx/nginx/release-1.28.0/src/http/modules/ngx_http_upstream_least_conn_module.c"
  - "https://docs.haproxy.org/3.2/configuration.html"
  - "https://www.eecs.harvard.edu/~michaelm/postscripts/tpds2001.pdf"
  - "https://arxiv.org/abs/1608.01350"
  - "https://static.googleusercontent.com/media/research.google.com/en//pubs/archive/44824.pdf"
  - "https://arxiv.org/abs/1406.2294"
  - "https://raw.githubusercontent.com/RJ/ketama/master/libketama/ketama.c"
  - "https://raw.githubusercontent.com/grpc/grpc/master/doc/load-balancing.md"
  - "https://raw.githubusercontent.com/grpc/proposal/master/A42-xds-ring-hash-lb-policy.md"
  - "https://raw.githubusercontent.com/grpc/proposal/master/A48-xds-least-request-lb-policy.md"
  - "https://raw.githubusercontent.com/grpc/proposal/master/A58-client-side-weighted-round-robin-lb-policy.md"
  - "https://twitter.github.io/finagle/guide/Clients.html"
  - "https://raw.githubusercontent.com/twitter/finagle/develop/finagle-core/src/main/scala/com/twitter/finagle/loadbalancer/PeakEwma.scala"
  - "https://raw.githubusercontent.com/twitter/finagle/develop/finagle-core/src/main/scala/com/twitter/finagle/util/Ema.scala"
  - "https://linkerd.io/2.18/features/load-balancing/"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc6265.html"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/upstream/load_balancing/load_balancers.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/upstream/load_balancing/slow_start.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/upstream/load_balancing/panic_threshold.rst"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/cluster/v3/cluster.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/route/v3/route_components.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/load_balancing_policies/least_request/v3/least_request.proto"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/load_balancing_policies/maglev/maglev_lb.h"
  - "https://raw.githubusercontent.com/twitter/finagle/develop/finagle-core/src/main/scala/com/twitter/finagle/loadbalancer/p2c/P2CPick.scala"
  - "https://raw.githubusercontent.com/twitter/finagle/develop/finagle-core/src/main/scala/com/twitter/finagle/loadbalancer/p2c/P2C.scala"
  - "https://arxiv.org/pdf/1608.01350"
  - "https://arxiv.org/pdf/1406.2294"
  - "https://arxiv.org/abs/1908.08762"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
---

# Load Balancing Algorithms for APIs: Round Robin, Weighted Least Request, Power of Two Random Choices (P2C), and Ring Hash Cache Locality

> [!summary] Claim
> A balancing algorithm is a choice of which signal to trust, and each signal fails in its own way: round robin trusts nothing and hands a degraded pod its full share, least request trusts in-flight counts and herds when those counts are stale, power of two choices (P2C) survives stale counts by sampling, and hash policies trust a request key to buy cache locality at the price of skew that bounded loads must then buy back.

Part of [API Gateways Proxies and Edge Architecture](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: a policy maps one request to one backend using a load-blind rule (round robin, random), a load signal (in-flight count, peak-EWMA latency, backend-reported utilization), or a request key (ring hash, Maglev), and P2C draws two random candidates and takes the less loaded one, which Mitzenmacher shows is an exponential improvement over one random choice and Envoy implements as the default `LEAST_REQUEST` pick with `choice_count` 2 (Mitzenmacher 2001 abstract; Envoy `LeastRequestLoadBalancer::unweightedHostPickNChoices`).
- Contract rule: a load policy is only as good as the freshness of its counts, and a hash policy must always produce a key, because an Envoy route whose hash policies all fail to produce a hash silently falls back to a random backend and the cache locality you configured is gone without an error (Envoy `route_components.proto`, `RouteAction.hash_policy`).
- Trap: with one of ten pods 5x slower at 700 requests per second, round robin sent 10% of traffic to a pod that can serve 20 requests per second and the lab p99 was 63765.0 ms, while P2C kept 2.9% on it and measured 213.6 ms, and with a 50 ms stale load view full-scan least request had a 248.1 ms p99 against 102.9 ms for P2C.
- Portability: Envoy, nginx, HAProxy, and gRPC all implement these policies but disagree on details that matter (sampling with or without replacement, hash function, ring sizing, default `choice_count` bounds), so key-to-backend placement does not carry over between proxies, and the Python lab ran only on CPython 3.14.6 here.
- When not to use: do not hash when the backend holds no per-key state worth keeping warm, do not use plain least request across many independent balancers with delayed counts, and do not use any request-level policy on top of an L4 balancer or a single multiplexed connection that never makes a second decision (see [[L4-vs-L7-Load-Balancing-for-HTTP-1-1-HTTP-2-and-gRPC]]).

## Mental model

```mermaid
flowchart TD
    R["Request arrives<br/>at proxy or client"] --> H{"Does the backend<br/>hold per-key state<br/>worth keeping warm?"}
    H -->|"no"| L{"Is a load signal<br/>available and fresh?"}
    H -->|"yes"| K["Hash on a stable key"]
    L -->|"no"| B["Round robin or random<br/>blind to load and slowness"]
    L -->|"in-flight counts"| P["Least request<br/>full scan or P2C"]
    L -->|"latency or utilization"| E["P2C peak EWMA<br/>or weighted round robin"]
    K --> RING["Ring hash or Maglev<br/>owner is a function of the key"]
    RING --> BL{"Is one owner<br/>overloaded?"}
    BL -->|"no"| OK["Send to owner"]
    BL -->|"yes, bounded loads"| SP["Spill to next host<br/>seeded by the key hash"]
    P --> OUT["Chosen backend"]
    E --> OUT
    B --> OUT
    OK --> OUT
    SP --> OUT
```

The first branch is the real decision: whether the answer to "which backend" is a function of the request or a function of the backends' current state.
The left path never looks at the request, so it can balance perfectly and still give a cache nothing to hit, while the hash path makes the owner a pure function of the key, so locality is perfect and load follows the key distribution rather than the capacity.
The `bounded loads` arrow is the repair that joins the two worlds: it keeps the hashed owner while the owner is under a cap of a fixed multiple of the average load and only then borrows from the load-aware world.
Every policy on the diagram also depends on an input the diagram does not show, the candidate set after health filtering and panic handling, which is covered in [[Envoy-Outlier-Detection-Passive-Health-Checking-and-Panic-Thresholds]].

## How it works

### What a policy receives and what it can know

Envoy's cluster manager calls the cluster's load balancing policy each time a filter needs a connection to an upstream host, and the policy is configured per cluster (Envoy docs, "Supported load balancers").
Unless an active health checker or `health_status` says otherwise, all members are considered healthy (same page).
The policy therefore sees a host set, optional weights, and whatever per-host state the proxy keeps: for least request that is the per-host `rq_active_` gauge, and for hash policies it is nothing but the key.
Envoy separates global load balancing, where a control plane sets priority, locality weight, endpoint weight, and health, from distributed load balancing, where the proxy chooses among the hosts it was given, and most production setups combine both (Envoy docs, "Load Balancing Overview").
This note covers the distributed algorithms; weights and health arrive from the control plane or from the sibling notes on [[Envoy-Proxy-Internals-Listeners-Filter-Chains-HCM-and-Clusters]] and [[Envoy-Outlier-Detection-Passive-Health-Checking-and-Panic-Thresholds]].

The granularity of a decision is set one layer down.
RFC 9110 says that later requests "might be sent through a different path of connections, often based on dynamic configuration for load balancing" (RFC 9110 Section 3.7), but an L4 balancer decides once per connection, and a multiplexed HTTP/2 or gRPC connection keeps every stream on the host chosen at connect time.
Everything below assumes an L7 proxy or a client-side balancer that makes one decision per request, as argued in [[L4-vs-L7-Load-Balancing-for-HTTP-1-1-HTTP-2-and-gRPC]].

### Round robin, weighted round robin, and random

Plain round robin visits candidates in a fixed cycle and uses no feedback.
Envoy's weighted round robin uses a weighted schedule in which higher-weight endpoints appear more often (Envoy docs, "Weighted round robin").
HAProxy's `roundrobin` is "the smoothest and fairest algorithm when the server's processing time remains equally distributed", is dynamic so weights can change for slow start, and is limited by design to 4095 active servers per backend, while `static-rr` has no such limit but ignores weight changes made while running (HAProxy 3.2 configuration manual, `balance`).

nginx's default is a smooth weighted round robin.
In `ngx_http_upstream_get_peer` every eligible peer first gets `current_weight += effective_weight`, the running `total` accumulates the same value, the peer with the largest `current_weight` wins (the first one on ties, because the comparison is a strict `>`), and the winner pays `current_weight -= total` (nginx 1.28.0 `src/http/ngx_http_upstream_round_robin.c`, `ngx_http_upstream_get_peer`).
For weights 5, 1, 1 that produces the order `a a b a c a a`, not `a a a a a b c`, which is why the interleaving is called smooth; the lab asserts exactly that sequence.
`effective_weight` is lowered by `weight / max_fails` after a failure (`ngx_http_upstream_free_round_robin_peer`) and recovers by one each time the peer is considered during a pick, which the lab leaves out.

The defining property of all three is that the decision ignores the backend's state.
If one backend of N is degraded, round robin still sends it exactly 1/N of the requests, so the degraded backend is overloaded the moment `rate / N` exceeds its capacity, however healthy the other N-1 are.
Random has the same blindness; Envoy's documentation notes that random "avoids bias towards the host in the set that comes after a failed host" and "generally performs better than round robin if no health checking policy is configured" (Envoy docs, "Random"), and HAProxy recommends its `random` algorithm for large farms or frequent server churn because it "may avoid the hammering effect that could result from roundrobin or leastconn" (HAProxy 3.2, `balance random`).
Both claims are about correlated behavior across many balancers, not about steady-state fairness, and the lab confirms random is no better than round robin for the slow-pod case (3621.7 ms mean against 3489.9 ms).

Slow start is the usual patch for a recovering or newly added host.
Envoy scales an endpoint's weight by `max(min_weight_percent, time_factor ^ (1 / aggression))` with `time_factor = max(time_since_start_seconds, 1) / slow_start_window_seconds`, a default `min_weight_percent` of 10%, and it applies to round robin, least request, and client-side weighted round robin only (Envoy docs, "Slow start mode"; `cluster.proto` `SlowStartConfig`).
HAProxy's `slowstart` raises weight linearly from 1 to 100% over the configured time, and "never applies when HAProxy starts" (HAProxy 3.2, `slowstart`).
nginx's `slow_start` parameter cannot be used with `hash`, `ip_hash`, or `random`, and is documented as part of the commercial subscription (nginx `ngx_http_upstream_module`, `server`, as of 2026-11).
Envoy's page adds two cautions that apply to every implementation: slow start is "not very effective" when all endpoints are new, as in a full Kubernetes rollout, and with few requests and many endpoints an endpoint can starve and then jump non-linearly when it finally receives a request.

### Least request and least connections

Least request chooses by in-flight work.
nginx `least_conn` picks the server with the fewest active connections "taking into account weights of servers", comparing `conns * best->weight` against `best->conns * peer->weight` so no division is needed, and falls back to weighted round robin among ties (nginx 1.28.0 `ngx_http_upstream_least_conn_module.c`; `ngx_http_upstream_module` `least_conn`).
HAProxy `leastconn` does the same over connections plus queued connections, and the manual says it is "not very well suited for protocols using short sessions such as HTTP" while recommended for long sessions such as LDAP, SQL, or TSE (HAProxy 3.2, `balance leastconn`).
The unit is the point: connection counts equal request counts only for HTTP/1.1 without reuse, which is why Envoy counts requests (`rq_active_`) and, behind the runtime feature `envoy.reloadable_features.least_request_lb_count_pending_requests`, also pending requests (Envoy 1.40.2 `least_request_lb.cc`, `effectiveActiveRequests`).

Envoy's least request policy has two modes.
With all weights equal, `unweightedHostPick` runs either `N_CHOICES` (the default) or `FULL_SCAN` according to `selection_method`.
`FULL_SCAN` walks every host, keeps the lowest `effective` count, and breaks ties by reservoir sampling: on the k-th tied host it replaces the candidate with probability 1/k, so each tied host ends with equal chance (Envoy 1.40.2 `least_request_lb.cc`, `unweightedHostPickFullScan`).
`N_CHOICES` is P2C and is described in the next section.
With unequal weights Envoy switches to a weighted round robin schedule whose weights are recomputed from load at pick time: `weight = load_balancing_weight / (active_requests + 1) ^ active_request_bias`, with `active_request_bias` defaulting to 1.0 and required to be at least 0.0 (Envoy docs, "Weighted least request"; `LeastRequestLoadBalancer::hostWeight`).
At bias 0.0 the policy "behaves like the round robin load balancer", and the documentation states the cost plainly: this mode "may not adapt to load imbalance as quickly" and, unlike P2C, "a host will never truly drain, though it will receive fewer requests over time".
The value of `active_request_bias` is cached and refreshed only when the host set changes, so changing it by runtime key takes effect at the next host-set update (`cluster.proto`, `LeastRequestLbConfig.active_request_bias`).
The source comment in `hostWeight` also records an unexplored improvement: "It might be possible to do better by picking two hosts off of the schedule, and selecting the one with fewer active requests".

### Power of two random choices (P2C)

The mathematical result is for the supermarket model: customers arrive as a Poisson stream of rate `lambda * n` at `n` FIFO servers with exponential service of mean 1, and each customer samples `d` servers uniformly with replacement and joins the shortest queue.
Mitzenmacher proves that for `d >= 2` the expected time in system over the first `T` time units is bounded by `sum_{i>=1} lambda^((d^i - d) / (d - 1)) + o(1)` where the `o(1)` vanishes as `n` grows, against `1 / (1 - lambda)` for `d = 1` (Mitzenmacher 2001, Theorem 1 and Section 2.4).
At the fixed point the fraction of queues with at least `i` customers is `lambda^((d^i - 1) / (d - 1))`, which "decreases doubly exponentially" for `d >= 2` while for `d = 1` it is `lambda^i`, only geometric (same paper, Section 2.2 and Section 2.3).
The paper summarizes the consequence in its abstract: "having `d >= 2` choices leads to exponential improvements in the expected time a customer spends in the system over `d = 1`, whereas having `d >= 3` choices is only a constant factor better than `d = 2`".
The design rule the author draws is that systems where items have two choices "can perform almost as well as a perfect load balancing system with global load knowledge" (same paper, Section 1).

The lab evaluates the closed form and a simulation of the same model (100 FIFO servers, utilization 0.9, 100000 requests, seed 11): the formula gives 10.000, 2.614, and 2.028 service times for `d` = 1, 2, 3, and the simulation measured 9.389, 2.649, and 2.075.
The d=2 simulation is within 1.3% of the formula (calculated: `2.649 / 2.614 = 1.013`).
The finite run starts empty and has a long autocorrelation at utilization 0.9, so the d=1 figure is 6% below its formula and should be read as noise, not as a refutation.

Implementations differ in details the paper does not settle.
Envoy samples `choice_count` hosts uniformly WITH replacement, so with 10 hosts the same host is drawn twice with probability 1/10 (calculated) and a single most-loaded host is the winner with probability 1/100 (calculated), and ties go to the first sample because the comparison is a strict `<` (Envoy 1.40.2 `least_request_lb.cc`, `unweightedHostPickNChoices`).
gRFC A48 calls this out as a downside: "even a frozen endpoint would never fully be excluded by the picker", it notes a closed Envoy pull request (envoyproxy/envoy#11006) that tried to fix it, in which "there were some questions around whether there would be any significant improvement for >5 endpoints", it defaults `choice_count` to 2, and it supports only an effective range of `[2, 10]`, setting a value above 10 to 10 and rejecting a value below 2, because "in gRPC, there are cases where LB config cannot be trusted" (gRFC A48, "LB Policy Config", "Allow picking same candidate multiple times", and "Maximum limit for choice_count").
nginx's `random two` samples by weight with `ngx_random() % total_weight` and a binary search over weight ranges, skips a second sample that is the same peer as the first, skips peers that are down, failed, or at `max_conns`, compares `conns` scaled by weight, and sends the tie to the second sample; after more than 20 tries or with fewer than two peers it falls back to round robin (nginx 1.28.0 `ngx_http_upstream_random_module.c`, `ngx_http_upstream_get_random2_peer`).
Its tie-breaking is `if (peer->conns * prev->weight > prev->conns * peer->weight) peer = prev`, so `prev` wins only when the new sample is strictly more loaded.
The second method may be `least_time` (header or last byte); the `random` directive's documentation still lists that method as part of the commercial subscription, while the standalone `least_time` directive is open source from nginx 1.31.0 (nginx docs, `random` and `least_time`, as of 2026-11).
HAProxy builds `balance random(<draws>)` on its consistent-hash tree with a random key, defaults `draws` to 2, and says that "picking the least loaded of two servers is enough to significantly improve the fairness" with higher values converging toward `leastconn` "but much slower" (HAProxy 3.2, `balance random`).
It cites Mitzenmacher's handbook chapter for the result.

The counters differ in scope too.
gRFC A48 says the outstanding-request counters are "local to each instance of the `least_request_experimental` policy and thereby not shared", and that reading them races with updates, which the Envoy implementation also accepts (gRFC A48, "Outstanding request counters" and "Outstanding request counter raciness").
That is the multi-balancer problem in one sentence: each client or proxy sees only the load it sent itself.

### Why fresh full-scan least request can lose to P2C

Full scan always picks the global minimum of the counts it sees.
If those counts are stale, every request in the staleness window sees the same minimum and goes to the same host, which is herding.
Envoy's documentation names the property: P2C "is particularly useful for load balancer implementations due to its resistance to herding behavior" (Envoy docs, "Weighted least request").
P2C cannot send the whole window to one host, because only requests that happen to sample that host can choose it, and a request that samples it with a busier host loses.

The lab measures both regimes on identical arrivals (10 backends, no slow host, 700 requests per second, seed 7):

| View of in-flight counts | Full scan p99 | P2C p99 |
|---|---|---|
| fresh (0 ms old) | 51.4 ms | 72.3 ms |
| 50 ms old | 248.1 ms | 102.9 ms |

With fresh counts the full scan wins, as the theory says, and with a 50 ms old view it is 2.4 times worse than P2C and 4.8 times worse than itself with fresh counts.
These figures are one seed's measurements (seed 7); the test repeats the comparison for seeds 7, 8, and 9 and asserts margins, not these exact values.

### Latency-aware P2C: peak EWMA

A count of in-flight requests does not distinguish a fast host with 3 requests queued from a slow host with 3 requests queued.
Finagle's `p2cPeakEwma` combines P2C with an exponentially weighted moving average of round-trip time that "is highly sensitive to peaks" and "is then weighted by the number of outstanding requests"; Linkerd states that it uses EWMA "to automatically send requests to the fastest endpoints" with no configuration for HTTP, HTTP/2, and gRPC (Finagle `Clients` guide, "Power of Two Choices (P2C) + Peak EWMA"; Linkerd 2.18 "Load balancing").
The Finagle source defines the cost as `ema_rtt * (pending + 1)`, with a large penalty (`Long.MaxValue >> 16`, plus `pending`) for a host that has no latency history but has pending requests, so an unprobed host is not flooded (`PeakEwma.scala`, `Metric.get`).
Observation is "peak sensitive": if the new round-trip time is greater than the current average, the average is reset and takes the new value immediately, and otherwise it decays toward the sample with weight `exp(-dt / tau)` where `tau` is the decay window, 10 seconds by default (`PeakEwma.scala`, `Metric.observe`; `Ema.scala`, `Ema.update`; Finagle guide, `decayTime`).
`get()` calls `observe(0.0)` first, so an idle host's cost decays with time.
The Finagle guide warns that the model assumes a loaded endpoint takes time to recover, which "breaks down in the presence of long polling clients".

Decay is multiplicative, so it preserves the order between two hosts that nobody updates.
Recovery appears only when the other hosts keep reporting fresh latencies while the slow host's average falls, which is the situation the lab's `test_p2c_peak_ewma_avoids_a_recent_slow_backend_until_it_decays` constructs.
Finagle's P2C distributor samples two distinct nodes without replacement (`a = rng.nextInt(range)`, `b = rng.nextInt(range - 1)`, and `b + 1` when `b >= a`), prefers the healthier node when their `Status` differs, and otherwise takes `nodeA` on a tie because the comparison is `nodeA.load <= nodeB.load` (Finagle `finagle-core/src/main/scala/com/twitter/finagle/loadbalancer/p2c/P2CPick.scala`, `P2CPick.pick`, branch `develop` at commit `ca472deb`, as of 2026-11).
The lab's `P2CPeakEwma` matches the distinct sampling and the tie rule and leaves out the health comparison.

### Backend-reported load: client-side weighted round robin

A different route to the same goal is to ask the backend.
gRFC A58 defines `weighted_round_robin`, where each backend reports `application_utilization` (or `cpu_utilization`), `qps`, and `eps` through ORCA and the client computes `weight = qps / (utilization + eps / qps * error_utilization_penalty)` (gRFC A58, "Subchannel Weights"; Envoy docs, "Client-side weighted round robin" gives the same form).
Weights update every `weight_update_period` (default 1 second, values below 100 ms raised to 100 ms), a new endpoint's reports are ignored for `blackout_period` (default 10 seconds), and a weight expires after `weight_expiration_period` (default 3 minutes); with fewer than two reporting endpoints the policy behaves as `round_robin` (gRFC A58, "LB Policy Config and Parameters", "Earliest Deadline First (EDF) Scheduler", and "Subchannel Weights").
The two specifications differ on an endpoint with no valid weight: gRFC A58 says it is "still picked but with the average weight", while Envoy's documentation assigns "the median weight of the endpoints that currently have a valid weight (or 1 if none are valid)" (Envoy docs, "Client-side weighted round robin").
The scheduler is earliest deadline first with each endpoint's period inversely proportional to its weight and a random initial deadline in `[0, period]` to avoid synchronization.
This removes the stale-count problem for slow downstream resources the proxy cannot see, and adds a dependency on every backend implementing load reports honestly.

### Consistent hashing: the problem and the ring

Hash policies make the backend a function of a request key.
The naive form `backend = names[hash(key) % N]` moves almost every key when N changes: the lab measures 0.899 of 20000 keys remapped when one of ten backends is removed, matching `(N - 1) / N = 0.9` (calculated).
A cache behind such a mapping loses nearly all its content on every scale event, which is the reason for consistent hashing.
nginx documents the same trade: with `hash key` "adding or removing a server from the group may result in remapping most of the keys", and `hash key consistent` selects ketama so "only a few keys will be remapped", which "helps to achieve a higher cache hit ratio for caching servers" (nginx `ngx_http_upstream_module`, `hash`).

Envoy's ring hash places each host on a ring of 64-bit positions and maps a request to the first position clockwise from its hash.
The construction in `RingHashLoadBalancer::Ring::Ring` is worth reading closely because the failure modes come from it (Envoy 1.40.2 `ring_hash_lb.cc`):

- The hash key of entry `i` of a host is the host's key, then `_`, then the decimal `i`; the hash is `HashUtil::xxHash64` by default or MurmurHash2 when `hash_function` is `MURMUR_HASH_2`.
- The host's key is its address by default, its hostname with `use_hostname_for_hashing`, or the `hash_key` value in the endpoint's `envoy.lb` filter metadata, which overrides both (Envoy docs, "Ring hash"; `cluster.proto` `ConsistentHashingLbConfig`).
- The ring has `ceil(scale)` entries, where `scale = min(ceil(min_normalized_weight * min_ring_size) / min_normalized_weight, max_ring_size)`, so the lightest host gets a whole number of entries.
- Running sums `current_hashes` and `target_hashes` distribute fractional entry counts across hosts in order, and the code records `min_hashes_per_host` and `max_hashes_per_host`.
- Entries are sorted by hash, and `Ring::chooseHost` finds the entry with a binary search "ported from ketama.c (`ketama_get_server`)", wrapping to index 0 when the hash is beyond the last entry.
- If a retry host predicate rejected the first choice, `attempt > 0` offsets the index by `attempt` modulo the ring size, "as if this host was not in the ring", which "does not guarantee a different host".

Defaults are `minimum_ring_size` 1024 and `maximum_ring_size` 8M (8,388,608), and the minimum is rejected if it exceeds the maximum (`cluster.proto` `RingHashLbConfig`; `ring_hash_lb.h` `DefaultMinRingSize`, `DefaultMaxRingSize`; constructor check).
The documentation's advice is to set both explicitly and monitor the `min_hashes_per_host` and `max_hashes_per_host` gauges, and its claim that adding or removing one host of N moves only about 1/N of requests describes a well-partitioned ring (Envoy docs, "Ring hash").
For 10 equal hosts and the default minimum, the lab ring has 1030 entries, 103 per host, because `ceil(0.1 * 1024) / 0.1 = 1030`.

The ring is built on the main thread and shared with workers: `ThreadAwareLoadBalancerBase` "is shared across all threads and refreshed on main thread", and each request on a worker reads the shared per-priority state (Envoy 1.40.2 `thread_aware_lb_impl.cc`, `refresh` and `chooseHost`).
`chooseHost` there also encodes three behaviors that matter operationally:

- With no hash in the request context the policy draws a random value, so "this effectively becomes the random LB".
- The priority level is chosen from the same hash, so "the endpoint selected will still be consistent when the set of backends is stable" (Envoy docs, "Ring hash").
- Panic is tracked per priority, and a request served while the priority is in global panic increments `lb_healthy_panic`.

nginx's `hash key consistent` is ketama-compatible: the documentation says it is "compatible with the `Cache::Memcached::Fast` Perl library with the `ketama_points` parameter set to 160".
The original libketama builds its continuum from MD5 digests with "40 hashes, 4 numbers per hash = 160 points per server", scaled by each server's share of memory (RJ/ketama `libketama/ketama.c`, `ketama_create_continuum`).
The lab's `fixed_points=160` layout uses 160 points per unit of weight per host, independent of how many hosts exist.

### Why the Envoy-style ring moves more than the host's share

The textbook ring keeps a fixed number of points per host, so removing a host deletes only its points and moves only its keys.
Envoy sizes the ring from `min_ring_size`, so per-host entries change with host count: 103 each for 10 hosts and 114 each for 9 (calculated from the formula, `ceil(1024 / 9) = 114`).
The 9 survivors gain entries `103..113` at fresh hash positions, and those new points steal key ranges from their neighbors.
The lab measures removal of `pod-9` from 10 hosts over 20000 keys:

| Mapping | Fraction of keys remapped |
|---|---|
| `hash % N` | 0.899 |
| Envoy-style ring, min size 1024 | 0.171 |
| fixed 160 points per host ring | 0.101 |
| Maglev, table 65537 | 0.102 |
| ideal (1 / N) | 0.100 |

The fixed ring moves only the removed host's keys (the test asserts 0.0 for surviving keys), while the Envoy-style ring moved 6.9% of surviving keys (1233 of the 17818 keys not owned by `pod-9`, 0.0692, re-measured with `RingHash` and `hash64` from the lab module on the same 20000 keys, CPython 3.14.6, macOS 27.3 arm64; the committed test asserts only that the fraction exceeds 0.03).
This is the construction in the source, not a bug report: the documentation's 1/N claim is an approximation, and the extra movement is a cost of a ring whose size is independent of N.

### Maglev

Maglev hashing fills a fixed prime-size lookup table `entry[0..M-1]` so every backend owns almost the same number of slots.
Each backend `i` has a permutation of the table indices `permutation[i][j] = (offset + j * skip) mod M`, with `offset` and `skip` derived from two hashes of the backend name and `M` prime "so that all values of `skip` are relatively prime to it"; backends then take turns claiming the first unclaimed index in their permutation until the table is full (Maglev paper Section 3.4, Pseudocode 1).
Lookup is `entry[hash(key) mod M]`.
Because backends take strict turns, slot counts differ by at most one, which the lab asserts: 65537 slots over 10 backends gave 6553 or 6554 each.
The paper reports average build time `O(M log M)` and worst case `O(M^2)` only when there are as many backends as entries, so it requires `M >> N` and in practice chooses `M` larger than `100 * N` to keep the difference in hash space under 1% (Maglev paper Section 3.4).
It uses 65537 as the default table size because concurrent backend failures are expected to be rare and connection tracking is the primary protection, and because table generation grew from 1.8 ms to 22.9 ms as `M` went from 65537 to 655373, which "prevents us from increasing the table size indefinitely" (Maglev paper Section 5.3).
The paper also compares load with 1000 backends: with table 65537, Karger-style ring hashing and Rendezvous hashing needed backends over-provisioned by 29.7% and 49.5% to absorb imbalance against Maglev's near-perfect split, falling to 10.3% and 12.3% at 655373 (Maglev paper Section 5.3).
Maglev's disruption is not minimal by construction: the paper says Karger and Rendezvous "prioritize minimal disruption over load balancing" and that Maglev "takes the opposite approach", because "a small number of disruptions is tolerable" (Maglev paper Section 3.4).
For heterogeneous weights the paper says only that they "can be achieved by altering the relative frequency of the backends' turns" and that "the implementation details are not described in this paper" (same section).

Envoy's Maglev follows the paper with a fixed default `table_size` of 65537, a prime up to 5000011, and sorted host keys so the table is independent of input order; `offset = xxHash64(key) % table_size` and `skip = (xxHash64(key, seed 1) % (table_size - 1)) + 1` (Envoy 1.40.2 `maglev_lb.cc`; `cluster.proto` `MaglevLbConfig`).
Weighted Maglev places each host a number of times proportional to weight until the table is full, "attempts to place each host in the table at least once", and with more hosts than slots some hosts get none (Envoy docs, "Maglev").
Envoy's documentation compares it to ring hash: table build and host selection are about 10 times and 5 times faster at a 256K ring, but "while Maglev aims for minimal disruption, it is not as stable as ring hash when upstream hosts change" and "simulations show approximately double the keys will move", adding that "the amount of disruption can be minimized by increasing the `table_size`" (Envoy docs, "Maglev").
The lab did not reproduce that ordering in its configuration: Maglev with 65537 slots moved 0.102 of keys on removal of 1 of 10 hosts, less than the 0.171 of the default 1024-entry ring (above), and only 0.2% of surviving keys (37 of 18003, re-measured the same way).
The lab ring is small (1030 entries) and the Maglev table is large relative to 10 hosts, which favors Maglev, so this does not contradict the documentation's large-ring comparison; it does show that "which scheme moves fewer keys" depends on ring size, table size, and host count, and should be measured on your own key set; the lab did not run large-ring or larger-pool configurations.

### Jump hash and rendezvous hashing

Jump consistent hash maps a 64-bit key to a bucket number in `[0, N)` with no stored state in about five lines, in the paper's loop `key = key * 2862933555777941757 + 1; j = (b + 1) * (2^31 / ((key >> 33) + 1))` (Lamping and Veach, "A Fast, Minimal Memory, Consistent Hash Algorithm", Figure 1).
When N grows to N+1 it moves an expected 1/(N+1) of keys, all of them into the new bucket, which the lab asserts over 20000 keys (all moved keys land in bucket 10, fraction within 0.01 of 1/11).
Its limitation, stated by the authors, is that buckets "must be numbered sequentially", so it suits sharded storage where you add and remove the last shard and not a proxy pool where any middle backend can fail.
Rendezvous (highest random weight) hashing picks the backend with the largest hash of the pair (backend, key); removal moves only that backend's keys, which the lab asserts, at `O(N)` hashes per lookup.
The Maglev paper includes it in the load comparison above.

### Consistent hashing with bounded loads

A consistent hash gives load that follows the key distribution, so a hot key overloads its owner.
Mirrokni, Thorup, and Zadimoghaddam bound the load: with balancing parameter `c = 1 + epsilon > 1` no bin holds more than `ceil(c * m / n)` balls, an overloaded ball is forwarded clockwise to the first non-full bin, and the expected number of moves per update is within a factor `O(1 / epsilon^2)` of optimal for `epsilon <= 1` (Mirrokni et al., abstract and Theorem 3).
The paper reports that Vimeo used the idea with `c = 1.25` and that HAProxy 1.7.0 implemented it (same paper, Section 1.3, "Empirical Results and Industrial use").

Envoy implements it in `BoundedLoadHashingLoadBalancer` with `hash_balance_factor` (percent, minimum 100, typical 120 to 200, applies to ring hash and Maglev):

- `total_slots = ((overall_active + 1) * hash_balance_factor + 99) / 100` using the cluster-wide `upstream_rq_active_`, and `slots = max(ceil(total_slots * weight), 1)` for a host with normalized weight `weight`.
- If the hashed owner's `rq_active_` is at most `slots`, it is used.
- Otherwise the probe order is a Fisher-Yates shuffle of all hosts seeded by the request hash with `std::mt19937`, so the same key always probes the same sequence, and the first host within its cap wins; if none is, the least overloaded host wins.
- The code comments call it "an O(N) algorithm, unlike other load balancers", and the random jump (from a second paper, Chen et al. "Revisiting Consistent Hashing with Bounded Loads", arXiv 1908.08762, which defines the cascaded overflow of linear probing and the random-probe remedy) avoids the cascading overflow that linear probing to the next ring neighbor causes.

HAProxy's `hash-balance-factor` is the same idea for `hash-type consistent` and for `balance random`, with 0 meaning disabled, a value above 100 otherwise, and "reasonable values from 125 to 200" (HAProxy 3.2, `hash-balance-factor`).
HAProxy also has `hash-preserve-affinity` for HTTP: the default `always` keeps the hashed server even when it is saturated, while `maxconn` and `maxqueue` skip a server whose `maxconn` is reached or whose `maxqueue` is full and follow the ring to another one (HAProxy 3.2, `hash-preserve-affinity`).

The cap is relative to the average, so it is brutal when concurrency is low.
With 10 hosts and 7 requests in flight overall, `total_slots = (8 * 125 + 99) / 100 = 10` and each host's cap is `ceil(10 / 10) = 1` (calculated), so a second concurrent request for the same key spills.
With 100 in flight the cap is `ceil(127 / 10) = 13` (calculated), 1.3 times the average of 10.
The lab's hot-key run (20% of requests on one key, 700 requests per second, 10 hosts) measured: plain ring hash p99 26231.8 ms with the top host at 27.8% of requests, bounded 125 p99 87.9 ms with the top host at 13.5% and 4889 of 20000 requests spilled, and bounded 200 p99 132.2 ms with 3600 spills.
Cache locality is therefore not all-or-nothing: 75.6% of requests kept their home host at factor 125 and 82.0% at factor 200 (calculated from the spill counts).

### Where the hash comes from

For Envoy the hash comes from the route's `hash_policy`, a list of header, cookie, connection source IP, query parameter, or filter-state policies.
Each is evaluated and the results are combined deterministically; if all fail to produce a hash, the load balancer chooses a random backend, and a policy marked `terminal` ends evaluation once a hash exists (Envoy `route_components.proto`, `RouteAction.hash_policy` and `HashPolicy.terminal`).
A `Header` policy hashes the value of `header_name`, optionally after a regex rewrite, and produces no hash if the header is absent.
A `Cookie` policy is either passive, hashing a cookie the client already sends, or generated: with `ttl` set Envoy creates a cookie when missing by "hashing the source and destination ports and addresses" and sets it in the response (same proto, `HashPolicy.Cookie`; the request cookie travels in the `Cookie` header of RFC 6265 Section 5.4).
A `QueryParameter` policy hashes the first value of a case-sensitively named parameter.
A `ConnectionProperties` policy hashes the source IP.

nginx hashes whatever its `hash key` expression yields, and `ip_hash` uses the first three octets of an IPv4 client address or the whole IPv6 address, preserving the mapping when a server is marked `down` (nginx `ngx_http_upstream_module`, `hash`, `ip_hash`).
HAProxy offers `source`, `uri` (with `len`, `depth`, and `path-only`), `url_param`, `hdr(<name>)`, and a general `hash` over a sample expression, and `url_param`, `hdr(<name>)`, and `hash` fall back to round robin when the data is missing; its default `hash-type` is `map-based` unless `consistent` is selected, and it warns that map-based mappings change for most keys when the server count changes (HAProxy 3.2, `balance`, `hash-type`).

### Health, retries, and the failure of an owner

When an owner is unhealthy, a hash policy must choose a different host deterministically or the cache is useless.
Envoy builds the ring from the healthy hosts unless the priority is in panic, so an unhealthy or ejected host's keys move (`normalizeWeights` uses `host_set.healthyHosts()` unless `in_panic`, Envoy 1.40.2 `thread_aware_lb_impl.cc`; the sibling note covers the ejection mechanism and the panic threshold, 50% by default, below which health is ignored; Envoy docs, "Panic threshold").
On a retry whose host predicate rejects the owner, the `attempt` offset walks to the next ring entries.
gRFC A42 spells out the client-side rule: when the hashed subchannel is in `TRANSIENT_FAILURE`, use the next unique subchannel in the ring, and if that one is also failing scan the remaining ring for the first `READY` subchannel, otherwise fail the pick (gRFC A42, picker behavior).
A42 also gives gRPC its own ring limits: `max_ring_size` defaults to 4096 where Envoy's defaults to 8M, still accepting values up to 8M, and the hash is `XXH64` with seed 0.

Failing over a request to another backend is only safe when the request can be repeated.
RFC 9110 states that idempotent methods "can be repeated automatically if a communication failure occurs before the client is able to read the server's response" and that a client "SHOULD NOT automatically retry a request with a non-idempotent method" without other knowledge (RFC 9110 Section 9.2.2).
An overloaded backend may reply `503 Service Unavailable` with `Retry-After` (RFC 9110 Section 15.6.4, Section 10.2.3), which is a signal the balancer can use only if it parses responses, as an L7 proxy does.
Retry multiplication across hops is the subject of [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]].

## Numbers and limits

Quantities marked "lab" come from the code in this note on CPython 3.14.6 (uv workspace `.venv`), macOS 27.3 (Darwin 27.3.0 arm64), re-run by the fact-checker on 2026-11-26 with `uv run --frozen python -m api_labs.f17_api_gateways_proxies_and_edge_architecture.load_balancing_algorithms`, and the test run recorded in the Worked example.
Everything else cites its source; "as of 2026-11" marks values that vendors can change.

| Quantity | Value | Source |
|---|---|---|
| Envoy least request `choice_count` default | 2 | `cluster.proto` `LeastRequestLbConfig`; `least_request_lb.h` constructor default, as of 2026-11 |
| Envoy `active_request_bias` default, domain | 1.0, `>= 0.0`; invalid values logged and reset to 1.0 | `cluster.proto`; `least_request_lb.h` `refresh` |
| Envoy ring hash `minimum_ring_size`, `maximum_ring_size` | 1024, 8,388,608 (8M) | `cluster.proto`; `ring_hash_lb.h` `DefaultMinRingSize`, `DefaultMaxRingSize` |
| Envoy ring hash default hash | `XX_HASH` (`XXH64`); `MURMUR_HASH_2` optional | `cluster.proto` `RingHashLbConfig.HashFunction` |
| Envoy Maglev `table_size` | default 65537, must be prime, limit 5000011 | `cluster.proto` `MaglevLbConfig` |
| Envoy `hash_balance_factor` | percent, minimum 100, typical 120 to 200, O(N) probing | `cluster.proto` `ConsistentHashingLbConfig` |
| Envoy `healthy_panic_threshold` default | 50%, 0% disables | `cluster.proto` `CommonLbConfig` |
| Envoy slow start `min_weight_percent` default, `aggression` default | 10%, 1.0 | `cluster.proto` `SlowStartConfig` |
| gRPC ring hash `min_ring_size`, `max_ring_size` | 1024, 4096 (max accepted 8M) | gRFC A42 |
| gRPC least request `choice_count` | default 2; above 10 set to 10, below 2 rejected | gRFC A48 |
| gRPC weighted round robin `blackout_period`, `weight_expiration_period`, `weight_update_period` | 10 s, 3 min, 1 s | gRFC A58 |
| HAProxy `roundrobin` active server limit per backend | 4095 | HAProxy 3.2 `balance` |
| HAProxy `balance random` default `draws` | 2 | HAProxy 3.2 `balance` |
| HAProxy `hash-balance-factor` | 0 disables, otherwise above 100, reasonable 125 to 200 | HAProxy 3.2 |
| nginx `random two` retry limit before round robin | more than 20 tries | `ngx_http_upstream_random_module.c`, nginx 1.28.0 |
| nginx `ip_hash` key | first three octets of IPv4, whole IPv6 | `ngx_http_upstream_module` |
| Finagle peak EWMA `decayTime` default | 10 seconds | Finagle `Clients` guide |
| Mitzenmacher fixed point, `d` choices | `lambda^((d^i - 1) / (d - 1))` fraction of queues with at least `i` jobs | Mitzenmacher 2001, Section 2 |
| Ring entries, 10 equal hosts, default minimum | 1030 (103 per host) | lab, test `test_ring_size_and_entries_follow_envoy_scale_rule` |
| Maglev slots per backend, 65537 slots, 10 backends | 6553 or 6554 | lab, test `test_maglev_table_is_evenly_filled_and_requires_a_prime_size` |
| Slow pod, share of traffic, round robin | 0.100, capacity 20 rps vs offered 70 rps | lab; capacity `1000 / 50` calculated |
| p99 with one 5x slow pod: round robin, random, P2C, full scan, peak EWMA | 63765.0, 64272.0, 213.6, 87.0, 87.5 ms | lab, seed 7, 700 rps, 20000 requests |
| Slow pod share: P2C, full scan, peak EWMA | 0.029, 0.027, 0.018 | lab, seed 7 |
| Stale 50 ms view, p99: full scan, P2C | 248.1 ms, 102.9 ms | lab, seed 7 |
| Hot key 20% of traffic, p99: ring hash, bounded 125, bounded 200 | 26231.8, 87.9, 132.2 ms | lab |
| LRU hit ratio, Zipf(1.0) 2000 keys, 100 entries per backend | round robin 0.498, P2C 0.498, ring hash 0.866, Maglev 0.865 | lab |
| Keys remapped removing 1 of 10 | `hash % N` 0.899, Envoy-style ring 0.171, fixed ring 0.101, Maglev 0.102 | lab |
| Supermarket model, 100 servers, utilization 0.9, mean time in service times | `d=1`: 9.389 vs 10.000; `d=2`: 2.649 vs 2.614; `d=3`: 2.075 vs 2.028 (lab vs formula) | lab; formula Mitzenmacher Theorem 1 |
| Maglev table build time | 1.8 ms at 65537, 22.9 ms at 655373 | Maglev paper Section 5.3 |
| Maglev over-provisioning for imbalance, 65537 slots | Karger 29.7%, Rendezvous 49.5%, versus near zero for Maglev | Maglev paper Section 5.3 |

The lab's latencies are from a single-server FIFO queue model with exponential service times, so the percentiles are properties of that model, not of Envoy, nginx, or HAProxy.
No proxy latency or throughput overhead per pick is claimed, because none was measured.

## Portability

Every cell is a lab run (stated with the interpreter) or a citation.
The user paused lab checks on 2026-11-11, so only one interpreter ran and the other matrix legs are recorded as not run.

| Dimension | Variant | Behavior for this topic | Evidence |
|---|---|---|---|
| CPython | 3.14.6 (workspace `.venv`) | 31 lab tests pass in 7.08 s | lab run, `uv run --frozen pytest`, macOS 27.3, Darwin 27.3.0 arm64, 2026-11-26 |
| CPython | 3.12, 3.13, 3.15, 3.15t | not run | lab checks paused (user instruction, 2026-11-11); the matrix leg remains open |
| Python RNG | `random.Random(seed)` | the simulation is deterministic for one interpreter; whether `randrange` and `sample` return the same sequences on other CPython versions was not run | lab, 3.14.6 only |
| Hash function | BLAKE2b-64 in the lab, `XXH64` in Envoy and gRPC, `sdbm` plus avalanche by default in HAProxy `hash-type consistent`, MD5 points in libketama | placements differ between implementations, so a key does not map to the same backend across proxies | `hash64` in the lab; `ring_hash_lb.cc`; gRFC A42; HAProxy 3.2 `hash-type`; `ketama.c` |
| Envoy | v1.40.2 source and v1.40.2 `docs/root` architecture pages | P2C with replacement, ring sizing, bounded loads as described above | source files cited in How it works; not executed here |
| nginx | 1.28.0 source, docs as of 2026-11 | smooth weighted round robin, `random two` with weights, `least_conn`; `queue`, `slow_start`, and the `least_time` method of `random` are commercial subscription features per the docs, while the standalone `least_time` directive is open source from 1.31.0 | nginx source and docs; not executed here |
| HAProxy | 3.2 documentation | `roundrobin`, `leastconn`, `random(<draws>)`, `hash-balance-factor` | HAProxy configuration manual; not executed here |
| gRPC | master docs and gRFCs | `ring_hash`, `least_request_experimental`, `weighted_round_robin` configuration and defaults | gRFC A42, A48, A58; not executed here |
| Finagle and Linkerd | docs and Finagle `develop` source as of 2026-11 | P2C over two distinct nodes with peak EWMA (Finagle), EWMA by default for HTTP, HTTP/2, and gRPC (Linkerd) | Finagle `Clients` guide, `PeakEwma.scala`, and `P2CPick.scala`; Linkerd 2.18 |
| HTTP/1.1 | any L7 proxy | one decision per request; `rq_active_` approximates connections in use | RFC 9110 Section 3.7 for intermediaries |
| HTTP/2 and HTTP/3 | any | decision per stream only at an L7 proxy or per-call client policy; an L4 balancer decides per connection | [[L4-vs-L7-Load-Balancing-for-HTTP-1-1-HTTP-2-and-gRPC]]; gRPC `load-balancing.md` states balancing "happens on a per-call basis, not a per-connection basis" |
| ASGI servers (Uvicorn, Hypercorn, Granian) | any | not applicable: the algorithms run in the proxy or client in front of them, and the lab opens no sockets | no executable evidence |

Two environment facts are worth recording because they decide whether the policy even runs.
Envoy's documentation notes that hash policies are "only effective when protocol routing is used that specifies a value to hash on" (Envoy docs, "Ring hash"), so a TCP proxy cluster with `RING_HASH` and no hash key balances randomly.
`hash_balance_factor` reads `upstream_rq_active_`, and a `TODO` in `hostOverloadFactor` warns that "this will not work if `rq_active` cluster stat is disabled" (Envoy 1.40.2 `thread_aware_lb_impl.cc`).

## Worked example

Implementation: [implementation](../labs/src/api_labs/f17_api_gateways_proxies_and_edge_architecture/load_balancing_algorithms.py).
Test: [test](../labs/tests/f17_api_gateways_proxies_and_edge_architecture/test_load_balancing_algorithms_round_robin_least_request_p2c_and_consistent_hashing.py).

The module has three layers.
Pickers (`RoundRobin`, `SmoothWeightedRoundRobin`, `RandomPick`, `LeastRequest`, `P2CPeakEwma`, `HashPicker`, `BoundedLoadHash`) implement one `pick(load, key, now_ms)` interface.
Placement structures (`RingHash`, `Maglev`, `jump_hash`, `rendezvous`) are the consistent hashing algorithms.
`simulate` drives any picker over identical seeded arrivals and service demands on single-server FIFO backends, so differences between policies are not sampling noise in the workload (common random numbers).
No sockets are opened, and the lab does not use a proxy.

Simplified excerpt of Envoy-style P2C and full scan (comments removed, `LeastRequest.pick` and `_full_scan`):

```python
def pick(self, load, key, now_ms):
    if self.full_scan:
        return self._full_scan(load)
    count = len(load)
    if self.with_replacement:
        samples = [self.rng.randrange(count) for _ in range(self.choice_count)]
    else:
        samples = self.rng.sample(range(count), min(self.choice_count, count))
    best = samples[0]
    for sampled in samples[1:]:
        if load[sampled] < load[best]:
            best = sampled
    return best

def _full_scan(self, load):
    best = 0
    tied = 1
    for i in range(1, len(load)):
        if load[i] < load[best]:
            best, tied = i, 1
        elif load[i] == load[best]:
            tied += 1
            if self.rng.randrange(tied) == 0:
                best = i
    return best
```

Simplified excerpt of the Envoy ring construction (`RingHash._fill_envoy_style`, trimmed):

```python
min_weight = min(normalized.values())
scale = min(math.ceil(min_weight * min_ring_size) / min_weight, float(max_ring_size))
current = 0.0
target = 0.0
for host, weight in normalized.items():
    target += scale * weight
    i = 0
    while current < target:
        entries.append((hash64(f"{host}_{i}"), host))
        i += 1
        current += 1
    self.hashes_per_host[host] = i
```

Simplified excerpt of bounded loads (`BoundedLoadHash.pick`):

```python
total_slots = ((sum(load) + 1) * self.factor + 99) // 100
slots = max(-(-total_slots // count), 1)
if load[first] <= slots:
    return first
self.spills += 1
rng = random.Random(key_hash)
order = list(range(count))
least = first
for i in range(count):
    j = rng.randrange(count - i)
    order[i], order[i + j] = order[i + j], order[i]
    candidate = order[i]
    if candidate == first:
        continue
    if load[candidate] <= slots:
        return candidate
    if load[candidate] < load[least]:
        least = candidate
return least
```

Differences from Envoy are deliberate and stated in the module: BLAKE2b-64 replaces `xxHash64`, `random.Random` seeds the probe order instead of `std::mt19937`, equal integer weights replace float normalized weights, EDF scheduling for unequal weights is not modelled (only the `effective_weight` formula), and Maglev is unweighted.

Run recorded on CPython 3.14.6, macOS 27.3 (Darwin 27.3.0 arm64), from `labs/`, on 2026-11-26:

```sh
uv run --frozen pytest tests/f17_api_gateways_proxies_and_edge_architecture/test_load_balancing_algorithms_round_robin_least_request_p2c_and_consistent_hashing.py -v
```

```text
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0
collected 31 items

<test>::test_round_robin_overloads_a_5x_slow_backend_that_p2c_and_peak_ewma_protect[7] PASSED
<test>::test_round_robin_overloads_a_5x_slow_backend_that_p2c_and_peak_ewma_protect[8] PASSED
<test>::test_round_robin_overloads_a_5x_slow_backend_that_p2c_and_peak_ewma_protect[9] PASSED
<test>::test_round_robin_cycles_exactly_and_ignores_load PASSED
<test>::test_smooth_weighted_round_robin_interleaves_like_nginx PASSED
<test>::test_p2c_samples_with_replacement_and_first_sample_wins_ties PASSED
<test>::test_with_replacement_can_pick_the_hottest_host_without_replacement_never_does PASSED
<test>::test_full_scan_picks_a_minimum_and_breaks_ties_uniformly PASSED
<test>::test_effective_weight_formula_and_bias_zero_ignores_load PASSED
<test>::test_stale_load_view_herds_full_scan_but_p2c_degrades_gracefully[7] PASSED
<test>::test_stale_load_view_herds_full_scan_but_p2c_degrades_gracefully[8] PASSED
<test>::test_stale_load_view_herds_full_scan_but_p2c_degrades_gracefully[9] PASSED
<test>::test_peak_ewma_jumps_to_peaks_and_decays_with_time PASSED
<test>::test_p2c_peak_ewma_avoids_a_recent_slow_backend_until_it_decays PASSED
<test>::test_ring_size_and_entries_follow_envoy_scale_rule PASSED
<test>::test_ring_lookup_matches_envoy_ketama_search PASSED
<test>::test_ring_retry_attempt_walks_to_other_hosts PASSED
<test>::test_removing_a_host_moves_one_tenth_with_fixed_points_and_more_with_envoy_ring PASSED
<test>::test_adding_a_host_to_a_fixed_ring_steals_only_about_one_over_n_and_only_to_itself PASSED
<test>::test_maglev_table_is_evenly_filled_and_requires_a_prime_size PASSED
<test>::test_maglev_removal_moves_some_surviving_keys_which_a_fixed_ring_never_does PASSED
<test>::test_jump_hash_moves_keys_only_into_the_new_bucket PASSED
<test>::test_rendezvous_removal_moves_only_the_removed_hosts_keys PASSED
<test>::test_bounded_load_slot_formula_spills_at_the_documented_threshold PASSED
<test>::test_bounded_load_equals_plain_ring_when_nothing_is_overloaded PASSED
<test>::test_hot_key_overloads_one_ring_host_and_bounded_loads_cap_it PASSED
<test>::test_ring_hash_gives_cache_locality_that_load_based_policies_cannot PASSED
<test>::test_hash_policies_require_a_request_key PASSED
<test>::test_supermarket_formula_and_simulation_agree_for_two_choices PASSED
<test>::test_simulation_is_deterministic_and_seed_sensitive PASSED
<test>::test_report_is_deterministic_and_covers_every_experiment PASSED

============================== 31 passed in 7.08s ==============================
```

The listing is abridged: `<test>` stands for the test file path, and the `hypothesis profile`, `rootdir`, `configfile`, `plugins`, `asyncio`, and `collecting` header lines and the `[  3%]` progress suffixes are removed.
The experiment tables come from `uv run --frozen python -m api_labs.f17_api_gateways_proxies_and_edge_architecture.load_balancing_algorithms`, run once on the same interpreter and machine (the fact-checker's run on 2026-11-26 printed exactly these tables):

```text
1. one of 10 backends 5x slower, 700 rps, seed 7 (slow = share to the slow backend)
policy                       p50 ms     p99 ms   mean ms    slow     top
round robin                    16.2    63765.0    3489.9   0.100   0.100
random                         27.7    64272.0    3621.7   0.100   0.103
P2C least request              16.2      213.6      25.6   0.029   0.110
P2C no replacement             15.6      201.6      23.7   0.026   0.110
least request full scan         9.3       87.0      14.4   0.027   0.110
P2C peak EWMA                  16.0       87.5      21.3   0.018   0.111

2. no slow backend, balancer sees in-flight counts that are stale_ms old
policy                       p50 ms     p99 ms   mean ms    slow     top
full scan, stale 0 ms           8.1       51.4      11.6       -   0.103
P2C, stale 0 ms                13.1       72.3      17.4       -   0.102
full scan, stale 50 ms         31.0      248.1      45.5       -   0.105
P2C, stale 50 ms               19.4      102.9      25.9       -   0.102

3. 20% of requests carry one hot key, 700 rps over 10 backends
policy                       p50 ms     p99 ms   mean ms    slow     top
ring hash                      27.5    26231.8    3736.3       -   0.278
ring + bounded 125             18.3       87.9      23.2       -   0.135  spills=4889
ring + bounded 200             24.9      132.2      33.2       -   0.139  spills=3600
P2C (ignores key)              13.1       72.3      17.4       -   0.102

4. LRU hit ratio, 2000 Zipf(1.0) keys, 40000 requests, 100 entries per backend
round robin               0.498
P2C                       0.498
ring hash                 0.866
Maglev                    0.865

5. fraction of 20000 keys remapped when pod-9 is removed (10 -> 9 backends)
mod N                     0.899
Envoy-style ring (1024)   0.171
fixed 160 points ring     0.101
Maglev (65537)            0.102
ideal (1 / N)             0.100

6. supermarket model, 100 servers, utilization 0.9 (mean time in service times)
random (d=1)              sim= 9.389  formula=10.000
P2C (d=2)                 sim= 2.649  formula= 2.614
3 choices (d=3)           sim= 2.075  formula= 2.028
```

Reading table 1: round robin and random have the same 10% slow-pod share by construction, and the arithmetic explains their p99.
At 700 requests per second the slow pod receives 70 requests per second but serves at most `1000 / 50 = 20`, so its queue grows by about 50 per second for the 28.6 s run, roughly 1430 requests, which at 50 ms each is about 71 s of backlog (calculated), consistent with the measured 63.8 s p99.
P2C does not drive the slow pod's share to zero (2.9%), because a count-based policy equalizes in-flight counts, and a slow host with 2 in flight looks the same as a fast one with 2 in flight; peak EWMA, which penalizes the host's latency, drops it to 1.8%.

## Pitfalls

> [!warning] Round robin in front of a degraded or heterogeneous pool
> Trigger: one pod suffers GC pauses, CPU throttling, a noisy neighbor, or a bad node, and the balancer is round robin or random.
> Symptom: the degraded pod's queue grows without bound once `rate / N` exceeds its capacity, so p99 explodes while mean pod CPU looks fine; the lab went from 213.6 ms to 63765.0 ms p99 at 700 requests per second with one pod 5x slower.
> Fix: use a load-aware policy (least request with P2C, or peak EWMA, or backend-reported weights), add outlier detection for hard failures, and alert on per-pod latency, not the pool average.
> Evidence: lab table 1; Envoy docs "Weighted least request" and "Random".

> [!warning] Full-scan least request with stale or per-balancer counts
> Trigger: many clients or proxies each pick the global minimum from counts that are delayed or only reflect their own traffic.
> Symptom: synchronized bursts hit whichever backend looked emptiest, producing worse tails than random sampling; the lab's 50 ms stale view gave a 248.1 ms p99 for full scan against 102.9 ms for P2C.
> Fix: sample (P2C) instead of scanning, shorten the information delay, or use server-side load reports; do not raise `choice_count` far above 2 (gRFC A48 caps it at 10).
> Evidence: lab table 2; Envoy docs "resistance to herding behavior"; gRFC A48 counter raciness.

> [!warning] Count-based least request does not see slowness or fast failures
> Trigger: a backend is slow but queue depth is similar, or it fails instantly and so holds few requests in flight.
> Symptom: least request keeps routing to it; in the lab a 5x slower pod still received 2.9% of P2C traffic.
> Fix: peak EWMA or backend-reported weights for slowness, and outlier detection with panic thresholds for instant failures (see [[Envoy-Outlier-Detection-Passive-Health-Checking-and-Panic-Thresholds]]).
> The fast-failure case is derived from the definition of the counter and was not measured in this lab.

> [!warning] A hash policy that quietly stops hashing
> Trigger: the hashed header, cookie, or query parameter is missing, or the key is unique per request (a request ID).
> Symptom: Envoy chooses a random backend when all hash policies fail, so cache hit ratio drops to the random-routing level without any error; the lab's round-robin and P2C hit ratio was 0.498 against 0.866 for ring hash.
> Fix: hash on a stable entity key (tenant, object ID), order policies with `terminal` as fallbacks, and monitor per-backend hit ratio, not just request counts.
> Evidence: Envoy `route_components.proto` `hash_policy`; lab table 4.

> [!warning] A hot key defeats consistent hashing
> Trigger: one key (a celebrity tenant, a popular object) carries a large share of traffic.
> Symptom: its owner saturates while others idle; in the lab 20% of traffic on one key gave a 27.8% top share and a 26231.8 ms p99 with plain ring hash.
> Fix: enable bounded loads (`hash_balance_factor`, 125 to 200 per the docs), or replicate the hot key at the application by salting the hash key across several owners, and size the cache for the spill.
> Evidence: lab table 3; Mirrokni et al.; Envoy `hash_balance_factor`.

> [!warning] Bounded loads at low concurrency spill almost everything
> Trigger: `hash_balance_factor` set on a lightly loaded cluster, where the cap is `ceil(((overall + 1) * factor / 100) / N)`.
> Symptom: with 7 requests in flight over 10 hosts the cap is 1 request per host, so any second concurrent request for a key leaves its owner and locality drops; the lab spilled 24.4% of requests at factor 125.
> Fix: pick the factor from observed concurrency, remember the probe is O(N), and measure hit ratio under the real load profile.
> Evidence: lab table 3; Envoy `thread_aware_lb_impl.cc`.

> [!warning] Ring size independent of host count moves surviving keys
> Trigger: a scale-in or scale-out on an Envoy-style ring sized by `minimum_ring_size`.
> Symptom: removing 1 of 10 hosts remapped 17.1% of keys in the lab, versus 10.1% for a fixed-points ring, so caches on surviving hosts lose about 7% of their keys unnecessarily.
> Fix: accept it, increase table or ring size and measure `min_hashes_per_host`, or use a layout with a fixed number of points per host if your proxy offers one.
> Evidence: lab table 5; `ring_hash_lb.cc` constructor.

> [!warning] Switching proxies or hash functions cold-starts every cache
> Trigger: migrating from nginx `hash ... consistent` to Envoy ring hash or Maglev, or changing `hash_function` from `XX_HASH` to `MURMUR_HASH_2`.
> Symptom: the same key maps to a different backend, so the cache hit ratio falls to near zero and recovers only as caches refill.
> Fix: shadow the new placement first (see [[Shadow-Traffic-Dark-Launches-and-Request-Mirroring-at-the-Gateway]]) and ramp gradually (see [[Zero-Downtime-Blue-Green-Canary-and-Cell-Based-API-Deployments]]).
> The inference rests on implementations hashing different strings with different functions, which the cited sources show; no migration was run here.

> [!warning] Slow start does not apply to every policy
> Trigger: relying on slow start for a hash or random pool.
> Symptom: nginx rejects `slow_start` with `hash`, `ip_hash`, and `random`; Envoy documents slow start only for round robin, least request, and client-side weighted round robin.
> Fix: for hashed pools, warm caches out of band or accept the cold start, and keep readiness gates in place.
> Evidence: nginx `ngx_http_upstream_module`, `server`; Envoy "Slow start mode".

No postmortem was fetched for this note, so the Vimeo account is not claimed as a primary incident source; the arXiv paper reports that Vimeo adopted bounded loads with `c = 1.25` and that HAProxy 1.7.0 implemented it.

## Security and robustness

The hash key is attacker-influenced input.
If it is a header, cookie, or query parameter the client controls (Envoy supports all three), a client can choose values that all map to one owner, or can discover which values map to the weakest backend, and then concentrate load there.
Because consistent hashing deliberately removes the balancing freedom, one authenticated tenant or one abusive client can saturate one backend regardless of pool size.
This is the API resource-consumption risk (OWASP API Security Top 10 2023, API4:2023 Unrestricted Resource Consumption), and the defenses are layered: hash on a key derived after authentication (tenant ID from a verified token, not a raw header), apply per-key rate and concurrency limits before the hash (see [[External-Authorization-Ext-Authz-and-Global-Rate-Limit-Filters]]), enable bounded loads so one key cannot exceed a multiple of the average, and cap per-backend concurrency (see [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]]).

`ip_hash` and `source` hashing aggregate clients behind shared addresses.
nginx hashes only the first three octets of an IPv4 address, so a /24 of clients maps to one backend, and a CDN or NAT gateway in front collapses everything onto few backends.
Hash on the forwarded client identity only if the proxy trusts and normalizes that header (see [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]]).

Routing overrides are a separate hazard: Envoy's `original_dst` cluster can take the destination from the `x-envoy-original-dst-host` header, and the documentation warns the header "isn't sanitized by default, so enabling this feature allows HTTP clients to route traffic to arbitrary hosts and/or ports" (Envoy `cluster.proto`, `OriginalDstLbConfig.use_http_header`).

Configuration is also a trust boundary.
gRFC A42 and A48 exist partly because load balancing configuration can come from a control plane that may be wrong or compromised: A48 caps `choice_count` at 10 so that an absurd value such as `UINT_MAX` from untrusted configuration is not honored, and A42 NACKs ring sizes above 8M and applies a local cap of 4096 by default.
Envoy's ring is limited to 8M entries, and a ring or Maglev table is rebuilt on the main thread whenever the host set changes, so churn in a large pool has a CPU cost.
`update_merge_window` (default 1000 ms) bounds only part of it: it merges health check, weight, and metadata updates, and the documentation states that merging "does not apply to cluster membership changes (e.g.: adds/removes)" (`cluster.proto`, `CommonLbConfig.update_merge_window`).

Robustness rules for the policies themselves:

- Bound every sample count and table size, and never act on an invalid value: reject it, as gRPC rejects `choice_count < 2` and Envoy rejects a `minimum_ring_size` above `maximum_ring_size`, or reset it to a safe default, as Envoy resets a negative or NaN `active_request_bias` to 1.0 with a warning.
- Make retries choose a different host, and respect idempotency (RFC 9110 Section 9.2.2); a retry that hashes to the same overloaded owner just doubles its load.
- Keep a deterministic fallback when the hash cannot be computed, and make it observable; silently choosing a random host hides a configuration error.
- Treat per-host in-flight counts as untrusted for backends that can lie: a backend that reports low utilization attracts traffic.

## The principal's view

The architectural decision is how much state to put in the proxy and how much in the backends.
For stateless API tiers the default is least request with P2C, slow start, and outlier detection, because it needs no key, adapts to slow pods, tolerates stale information better than a full scan, and keeps working when the pool changes.
Peak EWMA or backend-reported weights are the next step when latency heterogeneity is real, with the Finagle caveat for long-polling and streaming workloads.

Hashing is a deliberate trade of balance for locality and should be chosen only when the backend holds per-key state that is expensive to rebuild: an in-memory cache, a loaded model, a per-tenant index, or a local rate limiter.
Choose it with its repair in the same change: bounded loads, a hot-key plan, and a hit ratio metric per backend, because without the metric a hash policy that has quietly become random looks healthy.
Prefer Maglev when lookup cost and table build time matter and ring hash when the stability of the surviving keys matters, and measure both on the real key set, because the lab showed the ordering depends on sizes.
Prefer client-side hashing in a partition-aware client, or jump hash over sequentially numbered shards, when the state is truly sharded and the shard map is known to the caller; a proxy-level hash is then a convenience, not the source of truth.

The organizational trade-off is who owns the key.
The proxy team owns the algorithm and its configuration, but the choice of hash key is an application contract: changing the key or the hash function moves every key and cold-starts every cache, so it needs the same change management as a schema migration.
Mesh defaults (Linkerd's EWMA with no configuration) reduce the number of decisions teams can get wrong, at the cost of tuning freedom.

Choose a different paradigm when the balancing problem is really a queueing problem.
If requests are long, heterogeneous, or expensive (inference, report generation), a pull-based design with a shared queue and workers that take work when idle uses global knowledge that no push-based policy has, and it removes the stale-count problem; Mitzenmacher's own framing is that two choices come close to a perfect balancer with global knowledge, not that they equal one.
When one client or proxy sees only its own load, per-balancer counters (gRFC A48) are blind to the other balancers, and backend-reported load (gRFC A58) or server-side admission control is the correct source of truth.
The gateway-level consequences of these choices continue in [[API-Gateway-Architecture-Responsibilities-and-Anti-Patterns]].

## Interview questions

> [!question] L5: Why does round robin fail when one of ten identical pods becomes 5x slower?
>
> > [!success]- Answer
> > Round robin never looks at load, so the slow pod still gets exactly 1/10 of the requests.
> > At 700 requests per second that is 70 requests per second, while a pod with a 50 ms mean service time serves at most 20 per second.
> > The queue grows by about 50 requests per second, so latency on that pod grows without bound while the other nine sit at 10% utilization.
> > The lab measured a p99 of 63765.0 ms for round robin against 213.6 ms for P2C on identical arrivals.
> >
> > Follow-up: At what total request rate does round robin stop overloading the slow pod?

> [!question] L5: What is power of two choices, and why two and not more?
>
> > [!success]- Answer
> > For each request the balancer samples two backends uniformly at random and sends the request to the one with fewer requests in flight.
> > Mitzenmacher shows that two choices give an exponential improvement in expected time over one random choice, while three or more choices are only a constant factor better than two.
> > Each pick is O(1), where a full scan is O(N), and it needs no global ordering.
> > Envoy and gRPC default `choice_count` to 2, and gRPC caps it at 10.
> >
> > Follow-up: Why can sampling two hosts do better than scanning all of them?

> [!question] L5: Predict the output of this call.
>
> > ```python
> > LeastRequest(ScriptedRng([3, 3])).pick([0, 0, 0, 9], None, 0.0)
> > LeastRequest(ScriptedRng([1, 2])).pick([4, 4, 4], None, 0.0)
> > LeastRequest(ScriptedRng([2, 1])).pick([4, 4, 4], None, 0.0)
> > ```
> >
> > > [!success]- Answer
> > > The calls return `3`, `1`, and `2`.
> > > `ScriptedRng` replays the listed indices as the two samples, and sampling is with replacement, so `[3, 3]` samples the loaded host twice and has no better choice to compare it to.
> > > In the other two calls the loads are equal, and the comparison is a strict `<`, so the first sample wins the tie.
> > > This is the behavior of Envoy's `unweightedHostPickNChoices`, and the lab's test asserts these three values.
> > >
> > > Follow-up: What does sampling with replacement cost compared with sampling two distinct hosts?

> [!question] L6: When does full-scan least request give worse tail latency than P2C, and what is the mechanism?
>
> > [!success]- Answer
> > When the load information is stale or per-balancer, the full scan sends every request in the staleness window to the same apparent minimum, which is herding.
> > P2C can only send a request to the hosts it happens to sample, so the load spreads across many hosts even when counts are old.
> > In the lab with a 50 ms old view the full scan had a 248.1 ms p99 and P2C 102.9 ms, while with fresh counts the full scan won, 51.4 ms against 72.3 ms.
> > Envoy's documentation cites this resistance to herding as the reason P2C is useful in load balancers.
> >
> > Follow-up: How would you reduce the staleness itself, instead of changing the sampling rule?

> [!question] L6: Debug this API: a cache tier behind an Envoy `RING_HASH` cluster has a hit ratio near that of random routing.
>
> > ```yaml
> > route:
> >   cluster: object_cache
> >   hash_policy:
> >   - header:
> >       header_name: x-request-id
> > ```
> >
> > > [!success]- Answer
> > > `x-request-id` is unique per request, so the hash is effectively random and every key is spread across every backend, which is the same locality as round robin.
> > > In the lab round robin and P2C had a 0.498 hit ratio against 0.866 for ring hash on the same Zipf keys.
> > > Hash on a stable entity key such as an object ID or tenant ID, use `terminal` policies as ordered fallbacks, and remember that a policy whose header is absent yields no hash and, if all fail, Envoy picks a random backend.
> > > Then verify with a per-backend hit ratio metric and with the ring's `min_hashes_per_host` and `max_hashes_per_host` gauges.
> > >
> > > Follow-up: What does the cache lose, and what does it keep, when you later scale the pool from 10 to 11 hosts?

> [!question] L6: Compare ring hash, Maglev, jump hash, and rendezvous hashing for a pool of 10 proxies fronting caches.
>
> > [!success]- Answer
> > Ring hash places many points per host and finds the first clockwise point, with good stability but a ring whose size must be tuned (Envoy default 1024 minimum).
> > Maglev fills a prime-size table by round-robin turns, so slot counts differ by at most one, and lookup is a single index, but disruption on change is not minimal by construction.
> > Jump hash needs no storage and moves exactly 1/(N+1) of keys on growth, but requires sequentially numbered buckets, so it fits shards and not an arbitrary failing backend.
> > Rendezvous hashing is simple and moves only the removed host's keys, at O(N) hashes per lookup.
> > In the lab removing 1 of 10 hosts moved 0.171 (Envoy-style ring), 0.101 (fixed-points ring), and 0.102 (Maglev) of keys against an ideal 0.100, and the ordering depends on sizes.
> >
> > Follow-up: What would you measure before choosing between ring hash and Maglev?

> [!question] L6: Ten pods, 7 requests in flight overall, `hash_balance_factor` of 125.
> What is the per-host cap, and what does it imply for cache locality?
>
> > [!success]- Answer
> > `total_slots = ((7 + 1) * 125 + 99) / 100 = 10` using integer division, and each host's cap is `ceil(10 * 1/10) = 1`.
> > A host with more than 1 request in flight is overloaded, so a second concurrent request for the same key spills to another host.
> > At low concurrency the cap is very tight and locality degrades; in the lab 4889 of 20000 requests spilled at factor 125.
> > At 100 in flight the cap would be 13, 1.3 times the average.
> >
> > Follow-up: How do you choose the factor for a cluster whose concurrency swings by 10x daily?

> [!question] L7+: Design the routing for a 200 GB in-memory per-tenant cache that autoscales from 20 to 200 pods and has a few very large tenants.
>
> > [!success]- Answer
> > Hash on the tenant ID taken from the verified identity, with bounded loads so a large tenant cannot exceed a multiple of the average.
> > Replicate each very large tenant across a small set of owners by salting the key (for example `tenant#0` through `tenant#k-1`) and choosing among the salted owners with P2C.
> > Use a ring or table sized so surviving pods lose few keys on scale events, and measure the remap fraction against the 1/N ideal.
> > Rate limit and cap concurrency per tenant before the hash, warm new pods before they own keys, and alert on per-pod hit ratio and top-pod share.
> > Reject any design where the key is a raw client-controlled header.
> >
> > Follow-up: How does the design change if the cache can be rebuilt in seconds?

> [!question] L7+: You run 50 gateway replicas, each doing P2C on its own in-flight counts, and a backend still gets periodic overload.
> What is happening and what are your options?
>
> > [!success]- Answer
> > Each gateway counts only the requests it sent, so no replica sees the backend's total load, and gRFC A48 states that its counters are local to each policy instance and racy.
> > P2C's sampling softens but does not remove the effect of 50 independent partial views.
> > Options are backend-reported load with client-side weighted round robin (gRFC A58 uses utilization, `qps`, and `eps` with a blackout period and expiry), server-side admission control that sheds with `503` and `Retry-After`, fewer and larger gateway shards, or a pull-based queue for expensive work.
> > Peak EWMA helps because latency is observed per request and reflects the backend's total load.
> >
> > Follow-up: What new failure does trusting backend-reported utilization introduce?

> [!question] L7+: Envoy's documentation says Maglev moves about twice as many keys as ring hash on host removal, but your measurement shows the opposite.
> How do you decide?
>
> > [!success]- Answer
> > The documented comparison is at a large ring (256K entries) and the lab's is a 1024-entry ring against a 65537-slot Maglev table with only 10 hosts, so the configurations are not comparable.
> > The source also shows an Envoy-style ring changes entries per host with host count, which moves surviving keys, while Maglev with a table much larger than the host count moves almost none.
> > Decide by replaying your real key stream and host-change history against both with your intended sizes, and compare remap fraction, `min` and `max` entries per host, build time, and lookup cost.
> > Do not choose from a published ordering without the sizes it used.
> >
> > Follow-up: Which gauges would you alert on in production for each scheme?

## Related

Prerequisites: [[L4-vs-L7-Load-Balancing-for-HTTP-1-1-HTTP-2-and-gRPC]]

Next: [[API-Gateway-Architecture-Responsibilities-and-Anti-Patterns]]

See also: [[Envoy-Proxy-Internals-Listeners-Filter-Chains-HCM-and-Clusters]], [[Envoy-Outlier-Detection-Passive-Health-Checking-and-Panic-Thresholds]], [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]], [[External-Authorization-Ext-Authz-and-Global-Rate-Limit-Filters]], [[Edge-Caching-and-CDN-Shielding-for-Dynamic-and-Public-APIs]], [[Backend-for-Frontend-BFF-Aggregation-Fan-Out-and-Partial-Degradation]], [[Service-Mesh-Architecture-Sidecar-vs-Ambient-Mesh-and-East-West-Policy]], [[Shadow-Traffic-Dark-Launches-and-Request-Mirroring-at-the-Gateway]], [[Zero-Downtime-Blue-Green-Canary-and-Cell-Based-API-Deployments]], [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]], [[gRPC-Load-Balancing-Subchannels-Pick-First-vs-Round-Robin-and-xDS]], [[Hedged-Requests-and-Tail-Latency-Taming-at-Scale]], [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]], [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]], [[Adaptive-Concurrency-Limits-Littles-Law-Vegas-and-Gradient2]], [[Capacity-Planning-with-Littles-Law-and-the-Universal-Scalability-Law]], [[Latency-Histograms-Percentiles-DDSketch-and-Why-Averaging-Percentiles-Is-Wrong]], [[Outbound-Connection-Pools-Limits-and-DNS-TTL-Staleness]], [[Consistent-Hashing]], [[Consistent-Hash-Ring]], [[Load-Balancing]], [[Backpressure-and-Tail-Latency]]

- Lab: `labs/tests/f17_api_gateways_proxies_and_edge_architecture/test_load_balancing_algorithms_round_robin_least_request_p2c_and_consistent_hashing.py`

## Further reading

- Mitzenmacher, "The Power of Two Choices in Randomized Load Balancing" (IEEE TPDS 2001), abstract, Theorem 1, Section 2: the supermarket model, the doubly exponential tail, and the exponential gain of two choices over one.
- Mirrokni, Thorup, and Zadimoghaddam, "Consistent Hashing with Bounded Loads" (arXiv 1608.01350): the capacity `ceil(c * m / n)` rule and its movement bounds, which Envoy and HAProxy implement.
- Eisenbud et al., "Maglev: A Fast and Reliable Software Network Load Balancer" (NSDI 2016), Section 3.4 and Section 5.3: the table population algorithm, table-size trade-offs, and the load comparison with ring and rendezvous hashing.
- Revisiting Consistent Hashing with Bounded Loads (arXiv 1908.08762): the cascaded overflow of next-neighbor probing and the random jump that Envoy cites in `thread_aware_lb_impl.cc`.
- Lamping and Veach, "A Fast, Minimal Memory, Consistent Hash Algorithm" (arXiv 1406.2294): jump consistent hash and its sequential-bucket limitation.
- Envoy documentation, "Supported load balancers", "Panic threshold", and "Slow start mode", plus the `cluster.proto` and `route_components.proto` API references: the configuration contract for the policies above.
- Envoy v1.40.2 `least_request_lb.cc`, `ring_hash_lb.cc`, `maglev_lb.cc`, and `thread_aware_lb_impl.cc`: the reference implementations of P2C, the ring, Maglev, and bounded loads.
- nginx `ngx_http_upstream_module` documentation and the 1.28.0 `ngx_http_upstream_round_robin.c` and `ngx_http_upstream_random_module.c`: smooth weighted round robin and `random two`.
- HAProxy 3.2 configuration manual, `balance`, `hash-type`, `hash-balance-factor`, and `slowstart`: the algorithms in a second production proxy, including `random(<draws>)`.
- gRFC A42 (ring hash), A48 (least request), and A58 (weighted round robin): how gRPC specifies the same policies, their defaults, and the reasons for each limit.
- Finagle `PeakEwma.scala` and `Ema.scala`, and the Finagle `Clients` guide: the exact peak-EWMA cost model.
- RFC 9110 Section 3.7, Section 9.2.2, and Section 15.6.4: intermediaries and load balancing paths, retry safety, and `503`.
- OWASP API Security Top 10 2023, API4:2023 Unrestricted Resource Consumption: why a client-controlled hash key is a resource-exhaustion lever.
