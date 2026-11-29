---
type: problem
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/router_filter"
  - "https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/http/http_routing"
  - "https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/upstream/circuit_breaking"
  - "https://www.envoyproxy.io/docs/envoy/latest/api-v3/config/route/v3/route_components.proto"
  - "https://www.envoyproxy.io/docs/envoy/latest/api-v3/config/cluster/v3/circuit_breaker.proto"
  - "https://github.com/envoyproxy/envoy/blob/main/source/common/upstream/resource_manager_impl.h"
  - "https://istio.io/latest/docs/reference/config/networking/virtual-service/"
  - "https://istio.io/latest/docs/concepts/traffic-management/"
  - "https://nginx.org/en/docs/http/ngx_http_proxy_module.html"
  - "https://grpc.io/docs/guides/deadlines/"
  - "https://grpc.io/docs/guides/retry/"
  - "https://github.com/grpc/proposal/blob/master/A6-client-retries.md"
  - "https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md"
  - "https://sre.google/sre-book/addressing-cascading-failures/"
  - "https://builder.aws.com/content/3EumjoZascWd1oZiEgL8ORlv3qE/timeouts-retries-and-backoff-with-jitter"
  - "https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/"
  - "https://datatracker.ietf.org/api/v1/doc/document/draft-ietf-httpapi-idempotency-key-header/?format=json"
  - "https://github.com/envoyproxy/envoy/blob/v1.40.2/source/common/upstream/resource_manager_impl.h"
  - "https://github.com/envoyproxy/envoy/blob/v1.40.2/source/common/router/router.cc"
  - "https://github.com/envoyproxy/envoy/blob/v1.40.2/source/common/router/retry_policy_impl.cc"
  - "https://www.envoyproxy.io/docs/envoy/latest/api-v3/extensions/filters/http/router/v3/router.proto"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://github.com/emmett-framework/granian/tree/v2.8.7/src"
---

# When Gateway, Service Mesh, and Application Retries Collide: Coordinating Timeout Hierarchies Across Hops

> [!summary] Claim
> Every hop that retries multiplies attempts, and every hop that times out independently lets inner work outlive the caller that wanted it, so a request path is safe only if each caller waits at least as long as its callee can run, retries happen at exactly one layer, and the remaining deadline travels with the request.

Part of [API Gateways Proxies and Edge Architecture](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: a gateway timeout, a mesh `perTryTimeout`, and an application retry loop are three independent clocks and three independent attempt counters, and none of them knows about the others unless a deadline travels in a header.
- Contract rule: an outer wait must be at least the inner worst case, `attempts x per-try + (attempts - 1) x backoff`, or the inner hop must stop at the caller's deadline; and one layer owns retries.
- Trap: the caller gives up and returns `504`, but the inner retry loop keeps calling the dependency, so the dependency does the most work exactly when it is slowest, and the client sees only the failure.
- Portability fact: HTTP has no deadline header, so propagation is per-ecosystem (`grpc-timeout` over HTTP/2, Envoy's `x-envoy-expected-rq-timeout-ms`, or a custom header), and ASGI servers do not cancel a handler when the peer disconnects.
- Do not use this design for a hop that cannot observe a deadline (a legacy backend, a batch job): there, shorten and cap the retry budget at the caller instead of trying to propagate.

## Mental model

```mermaid
sequenceDiagram
    participant C as Client
    participant G as Gateway<br/>timeout 2.0s
    participant A as App<br/>3 tries x 1.0s
    participant D as Dependency<br/>hangs 5.0s
    C->>G: request at t=0
    G->>A: forward
    A->>D: attempt 1 at t=0.0
    Note over A,D: per-try timeout at t=1.0
    A->>D: attempt 2 at t=1.0
    G-->>C: 504 at t=2.0 (caller gave up)
    A->>D: attempt 3 at t=2.0 (nobody is waiting)
    Note over D: 3 x 5.0s of work, 0 useful
```

The client's request enters a gateway that waits at most 2.0 seconds.
The application behind it retries a hung dependency three times with a 1.0 second per-try timeout, so its worst case is 3.0 seconds.
At `t=2.0` the gateway answers `504` and forgets the request, but the application does not know that: its third attempt starts at `t=2.0` and runs until `t=3.0`.
Each abandoned attempt leaves the dependency working for its full 5.0 seconds because a client-side timeout closes the caller's wait, not the callee's work.
The result is the seed outage: three units of dependency load per client request, zero delivered responses, and a `504` rate that looks like the dependency is down rather than overloaded by our own retries.

## How it works

### The invariant: containment

Define for a hop `i` its wait `W_i` (the longest it blocks for one outbound call) and its worst-case duration `D_i` (the longest the hop can keep working on behalf of one inbound request).
For a hop with `n` attempts, per-try timeout `p`, backoff `b`, and callee worst case `D_{i+1}`, the hop's own worst case is `D_i = n x min(p, D_{i+1}) + (n - 1) x b`, capped by any overall timeout on that hop.
The lab computes exactly this in `_worst_case_duration_s` and `audit_hierarchy` (see Worked example).
Containment holds when `W_i >= D_{i+1}` for every adjacent pair, or when the inner hop is deadline-aware and stops at the caller's deadline regardless of its own retry count.
When containment is violated the inner hop can start or continue work that no caller will read.

There are two structural ways to restore it, and they compose:

- Make the outer wait larger than the inner worst case (a static budget; simple, but the end-to-end latency ceiling grows with every hop and tail users wait longest).
- Pass the remaining budget down and make every hop clamp its timeouts and retries to it (a dynamic budget; the only approach that survives retries added later at some other layer).

### Where each clock lives

A single user request crosses clocks that are configured in different systems by different teams.

| Layer | Wait knob | Retry knob | Counts |
| --- | --- | --- | --- |
| Client SDK | request timeout | SDK retry policy | varies by SDK; check whether the count includes the first try |
| Edge or gateway proxy | route timeout, per-try timeout | route retry policy | Envoy `num_retries` counts retries only |
| Mesh sidecar | `timeout` and `perTryTimeout` on the route | `retries.attempts` | Istio total is `1 + attempts` |
| Application | HTTP client timeouts | library retry (for example `tenacity`, `stamina`) | usually total attempts |
| Database or leaf | statement timeout, queue wait | driver retry | varies |

The lab fixes the counting ambiguity by defining `Layer.attempts` as total tries, so Envoy `num_retries: 2` is `Layer(attempts=3)` and Istio `attempts: 2` is also `Layer(attempts=3)`.

### HTTP semantics that constrain every proxy

- A `504` means the gateway or proxy "did not receive a timely response from an upstream server" and a `502` means it "received an invalid response" (RFC 9110 Section 15.6.5, Section 15.6.3).
  A `504` therefore says nothing about whether the origin finished the work; it only describes the proxy's wait.
- A `503` "will likely be alleviated after some delay" and the server MAY send `Retry-After` to say how long (RFC 9110 Section 15.6.4).
  `Retry-After` is `HTTP-date / delay-seconds` (RFC 9110 Section 10.2.3); the lab's `parse_retry_after` accepts both, and the RFC's own examples are `Fri, 31 Dec 1999 23:59:59 GMT` and `120`.
- Of the methods RFC 9110 defines, the idempotent ones are `PUT`, `DELETE`, and the safe methods, and they are distinguished "because the request can be repeated automatically if a communication failure occurs before the client is able to read the server's response" (RFC 9110 Section 9.2.2).
- The same section states two hard rules: "A proxy MUST NOT automatically retry non-idempotent requests" and "A client SHOULD NOT automatically retry a failed automatic retry" (RFC 9110 Section 9.2.2).
  The second sentence is the RFC form of the multiplication rule below: a retry layered on a retry is exactly what the specification discourages.
- RFC 9112 defers the retry conditions to RFC 9110 Section 9.2.2 (RFC 9112 Section 9.3.1) and warns that a server "SHOULD sustain persistent connections, when possible, and allow the underlying transport's flow-control mechanisms to resolve temporary overloads rather than terminate connections with the expectation that clients will retry", because that "can exacerbate network congestion or server load" (RFC 9112 Section 9.5).

In practice proxies do retry non-idempotent requests when the request never left (connection refused, `REFUSED_STREAM`) because no side effect can exist; Envoy exposes this as `reset-before-request` ("will only retry requests that have not been sent to the upstream server") and `connect-failure`, and NGINX refuses to pass a request with a non-idempotent method (`POST`, `LOCK`, `PATCH`) to the next server once it was sent unless `proxy_next_upstream non_idempotent` is set (nginx `ngx_http_proxy_module`, `proxy_next_upstream`).
The lab's `retry_permitted` encodes this rule of thumb and states in its docstring that the `Idempotency-Key` escape is an application contract (an IETF draft, `draft-ietf-httpapi-idempotency-key-header`, revision 09 as of 2026-11 per a datatracker API query), not a rule of RFC 9110.

### Envoy: the route timeout contains the retries

(Envoy `latest` docs, version string `1.41.0-dev-603220`, re-fetched 2026-11-26; source citations are pinned to the latest release tag `v1.40.2`, as of 2026-11.)

- The route `timeout` "includes all retries", defaults to `15s` when unset, and `0` disables it (`route_components.proto`, `RouteAction.timeout`).
  The router documentation states the consequence: "if the request timeout is set to 3s, and the first request attempt takes 2.7s, the retry (including back-off) has .3s to complete. This is by design to avoid an exponential retry/timeout explosion." (router filter, `x-envoy-max-retries`).
  The lab test `test_route_timeout_contains_every_retry` reproduces exactly this arithmetic: a `503` at 2.7 seconds under a 3.0 second route timeout starts the retry at 2.7 and the request ends `504` at 3.0, while a 10.0 second timeout delivers `200` at 7.7.
- A timeout is not a retry trigger by itself: "Envoy will not retry when a request exceeds `x-envoy-upstream-rq-timeout-ms` (resulting in a 504 error code). Use `x-envoy-upstream-rq-per-try-timeout-ms` if you want to retry when individual attempts take too long." (router filter, `x-envoy-retry-on`, `5xx`).
  The route proto repeats it: with only the global timeout, "a request that times out will not be retried as the total timeout budget would have been exhausted" (`RetryPolicy.per_try_timeout`).
  The per-try timeout "must be less than the global route timeout" or it is ignored (router filter, `x-envoy-upstream-rq-per-try-timeout-ms`).
  The lab test `test_without_a_per_try_timeout_a_timed_out_request_is_not_retried` shows one attempt without a per-try timeout and four attempts (2.0 / 0.5) with one.
- `RetryPolicy.num_retries` defaults to `1` and `per_try_timeout` applies to "each retry attempt (including the initial attempt)" (`route_components.proto`).
  The HTTP routing overview says "Envoy will continue to retry any number of times" for the maximum-retries knob, which contradicts the proto default of 1 and is the reading to distrust: the source sets `num_retries_ = PROTOBUF_GET_WRAPPED_OR_DEFAULT(retry_policy, num_retries, 1)` (envoy v1.40.2 `source/common/router/retry_policy_impl.cc`, `RetryPolicyImpl` constructor), so the overview sentence is the inaccurate one, and the bound comes from `num_retries`, the route timeout, and the circuit breaker.
- Back-off is fully jittered exponential with base interval `B = 25ms`, delay in `[0, (2^N - 1) x B)`, capped at `10 x B = 250ms` by default; `upstream.base_retry_backoff_ms` changes `B` (router filter, `x-envoy-max-retries`; `RetryPolicy.retry_back_off`).
  Envoy can instead follow the server: `rate_limited_retry_back_off` uses `Retry-After` or `X-RateLimit-Reset` when configured (`RetryPolicy.rate_limited_retry_back_off`).
- Retry conditions in `x-envoy-retry-on` include `5xx` (any `5xx` or no response, including `connect-failure` and `refused-stream`), `gateway-error` (`502`, `503`, `504` or no response), `reset`, `reset-before-request`, `connect-failure`, `retriable-4xx` (currently only `409`, with a warning that an optimistic-locking `409` will fail again), `retriable-status-codes`, `retriable-headers`, and `http3-post-connect-failure`.
  The gRPC variant `x-envoy-retry-grpc-on` supports `cancelled`, `deadline-exceeded`, `internal`, `resource-exhausted`, `unavailable`, and "gRPC status codes in trailers will not trigger retry logic" (router filter, `x-envoy-retry-grpc-on`).
- Deadline handoff: Envoy "sets this header so that the upstream host receiving the request can make decisions based on the request timeout, e.g., early exit", taken "from the `x-envoy-upstream-rq-timeout-ms` header or the route timeout, in that order", and only "on internal requests" (router filter, `x-envoy-expected-rq-timeout-ms`).
  The source is more precise than the docs: the value is the per-try timeout when one is set (the route timeout when none is set or when hedging), clamped to `global_timeout - elapsed_time`, and it is recomputed for every upstream attempt, so a retry carries the time remaining, not the original value (envoy v1.40.2 `source/common/router/router.cc`, `FilterUtility::setTimeoutHeaders`).
  `elapsed_time` counts only from when this Envoy finished receiving the downstream request, so time spent before this Envoy is deducted only when the ingress Envoy has `respect_expected_rq_timeout` set and adopts the inbound header as its route timeout (envoy v1.40.2 `source/common/router/router.cc`, `FilterUtility::finalTimeout`; router proto `respect_expected_rq_timeout`); a service that re-sends the header unchanged after doing its own work still inflates the budget by its own elapsed time.
  Envoy can also hand gRPC clients' deadline to the route: with `max_grpc_timeout` configured, `grpc-timeout` replaces the route `timeout`, capped at that maximum; with it unset, `grpc-timeout` is ignored and gRPC requests time out like any other (`RouteAction.max_grpc_timeout`, which the proto now marks "Deprecated by `grpc_timeout_header_max`" in `RouteAction.MaxStreamDuration`).
- Hedging: `hedge_on_per_try_timeout` issues a retry "without resetting the original request, leaving multiple upstream requests in flight", and "The first request to complete successfully will be the one returned to the caller" (`route_components.proto`, `HedgePolicy.hedge_on_per_try_timeout`; router filter `x-envoy-hedge-on-per-try-timeout`).
  Hedging deliberately creates the concurrent duplicate work that a retry-only design avoids; see [[Hedged-Requests-and-Tail-Latency-Taming-at-Scale]].
- Observability: `x-envoy-attempt-count` (set upstream when `include_request_attempt_count` is true, set downstream when `include_attempt_count_in_response` is true) and `x-envoy-is-timeout-retry` (when `include_is_timeout_retry_header` is true) make amplification visible per request; the cluster stats `upstream_rq_retry`, `upstream_rq_retry_limit_exceeded`, `upstream_rq_retry_overflow`, and `upstream_rq_retry_success` count retries, retries denied by `num_retries`, retries denied by circuit breaking or the budget, and retries that ended in success (router filter statistics).

### Envoy: retry budgets and the retry circuit breaker

- The cluster circuit breaker `max_retries` limits parallel retries to the cluster and defaults to `3` (`circuit_breaker.proto`, `Thresholds.max_retries`).
  The circuit breaking overview recommends budgets and says static breaking "should aggressively circuit break retries" so that "retries for sporadic failures are allowed, but the overall retry volume cannot explode".
- A `retry_budget` replaces that breaker: `budget_percent` (default 20%) of the sum of active requests and active pending requests, with `min_retry_concurrency` (default 3) as a floor, and an optional `budget_interval` that switches the denominator to requests seen in a window (`circuit_breaker.proto`, `Thresholds.RetryBudget`).
- Source check: `RetryBudgetImpl::max()` returns `std::max<uint64_t>(budget_percent / 100.0 * requests_for_budget, min_retry_concurrency)`, where `requests_for_budget = requests_.count() + pending_requests_.count()` unless an interval is configured (envoy v1.40.2 `source/common/upstream/resource_manager_impl.h`, `RetryBudgetImpl::max`; the function is identical on `main` as of 2026-11-26).
  The lab's `envoy_retry_limit` mirrors the formula and its test pins `100 -> 20`, `10 -> 3`, `0 -> 3`, and `1000` at 25% `-> 250`.
- The budget caps concurrent retries per cluster per Envoy, not retries per request, so a layer with a budget still multiplies attempts for each individual request; the budget bounds the aggregate load, which is the metastability-relevant quantity.

### Istio: mesh defaults you did not write

(Istio docs "Preliminary v1.32", as of 2026-11.)

- `VirtualService` HTTP `timeout` is "disabled" by default (reference: `timeout`; concept page "Timeouts").
- The default retry policy is `attempts: 2` with `retryOn: "connect-failure,refused-stream,unavailable,cancelled"`, customizable by `defaultHttpRetryPolicy` in mesh config (reference: `retries`, "the default cluster-wide retry policy").
- `attempts` is "Number of retries"; "The maximum possible number of requests made will be 1 + attempts", the interval is "25ms+", `perTryTimeout` is "Timeout per attempt for a given request, including the initial call and any retries" and "MUST be >=1ms", and `backoff` sets the minimum between attempts: "with attempts is set to 3, backoff to 2s and timeout to 3s, the request will be retried only once" (reference: `HTTPRetry`).
- A connection reset is reported as `503` by Istio, but "the destination did not return a 503 error, so this would not match `503` (it would, however, match `reset`)" (reference: `HTTPRetry.retryOn`).
- Combined effect: a sidecar silently retries twice on `connect-failure`, `refused-stream`, `unavailable`, and `cancelled` in front of every service, and an application that already retries on connect errors multiplies with it.
  The mesh architecture itself is in [[Service-Mesh-Architecture-Sidecar-vs-Ambient-Mesh-and-East-West-Policy]].

### NGINX: retries by default, idle timeouts not totals

(nginx `ngx_http_proxy_module`, as of 2026-11.)

- `proxy_next_upstream` defaults to `error timeout`: connection errors and timeouts while connecting, sending, or reading the response header move the request to the next server.
  `http_500`, `http_502`, `http_503`, `http_504`, `http_403`, `http_404`, `http_429`, `invalid_header`, and `denied` (since 1.29.3, commercial subscription only) are opt-in; `non_idempotent` explicitly allows retrying `POST`, `LOCK`, and `PATCH` after they were sent (since 1.9.13).
- `proxy_next_upstream_tries` and `proxy_next_upstream_timeout` both default to `0`, meaning no limit, so by default a request can be tried against every server in the upstream group.
- `proxy_connect_timeout`, `proxy_send_timeout`, and `proxy_read_timeout` all default to `60s`, and the last two are "only between two successive" operations, "not for the transmission of the whole" message, so a backend that trickles one byte per 59 seconds is never timed out by them; `proxy_connect_timeout` "cannot usually exceed 75 seconds".
- `proxy_ignore_client_abort` defaults to `off`, so when the client closes the connection NGINX closes the upstream connection too; setting it `on` keeps the upstream request alive after the client left.

### gRPC: deadlines are first-class, and retries are bounded by them

- A deadline is a point in time; gRPC "converts the deadline to a timeout from which the already elapsed time is already deducted" when propagating so clock skew does not matter, and propagation is automatic in some implementations (Java and Go) and opt-in in others (C++) (grpc.io Deadlines guide).
- On the wire the timeout is `grpc-timeout` = `TimeoutValue TimeoutUnit`, where the value is "positive integer as ASCII string of at most 8 digits" and the unit is one of `H`, `M`, `S`, `m`, `u`, `n` (hour, minute, second, millisecond, microsecond, nanosecond), case-sensitive (PROTOCOL-HTTP2, "Requests", `Timeout`).
  The lab parser `parse_grpc_timeout` rejects `5s` (lowercase second unit), a 9-digit value, an empty value, and embedded spaces; the test pins `99999999n` as 0.099999999 seconds and `2H` as 7200.0.
  Because a value is at most eight digits, two hours is `7200S`, not `7200000m`.
- A server gets `CANCELLED` once the deadline passes, but "the server application is responsible for stopping any activity it has spawned" (grpc.io Deadlines guide).
- gRFC A6 says "gRPC's call deadline applies across all attempts for a given RPC", `maxAttempts` includes the original request and values above 5 are treated as 5 by default, jitter is plus or minus 20% of the backoff, and a call is committed once Response-Headers arrive or its buffer overflows, after which it is never retried (A6 "Maximum Number of Retries", "Limits on Retries and Hedges", "When Retries are Valid"; grpc.io Retry guide).
  This is the property the HTTP world lacks: the retry loop is structurally inside the deadline.
- Throttling: `retryThrottling` with `maxTokens` and `tokenRatio`; each failure removes 1 token, each success adds `tokenRatio`, and "If `token_count` is less than or equal to the threshold, defined to be `(maxTokens / 2)`, then RPCs will not be retried until `token_count` rises over the threshold" (A6, "Throttling Retry Attempts and Hedged RPCs").
  The grpc.io retry guide words the same rule as "falls below half"; the gRFC wording (less than or equal) is the normative one and the lab follows it (`RetryThrottle.allow_retry` is `tokens > max/2`).
  The lab test shows `maxTokens=10, tokenRatio=0.1` allows exactly 4 consecutive retries after failures start.
- Server pushback: `grpc-retry-pushback-ms` carries a signed 32-bit integer of milliseconds for the client to wait; the client also sets `grpc-previous-rpc-attempts` on retries so the server can see how many came before (A6, "Exposed Retry Metadata" and "Pushback").
- Transparent retry: "gRPC may do unlimited transparent retry when RPC never leaves the client" and performs "a single transparent retry when RPC reaches the gRPC server library, but has never been seen by the server application logic" (grpc.io Retry guide).
  Those happen even with no retry policy, so they count toward the multiplication in a mesh that also retries.
  The gRPC-specific mechanics are in [[gRPC-Deadlines-Timeout-Header-and-Context-Cancellation-Cascade]].

### What happens inside the app when a caller gives up

The proxy's `504` closes the caller's wait; whether the application stops depends on the server and the framework.

- Under Uvicorn `0.54.0`, `RequestResponseCycle.receive` returns `{"type": "http.disconnect"}` once `self.disconnected` or `self.response_complete` is set, and `connection_lost` sets `cycle.disconnected = True` (only if the response is not yet complete) and wakes `message_event` (uvicorn 0.54.0 `uvicorn/protocols/http/h11_impl.py`, `RequestResponseCycle.receive` and `H11Protocol.connection_lost`; the `httptools_impl.py` module also returns `http.disconnect`).
  `RequestResponseCycle.run_asgi` awaits the application without a cancel scope, so nothing cancels the handler task; it keeps running until it finishes or polls `receive`, and `RequestResponseCycle.send` returns without writing once `disconnected` is set, so the late response is dropped silently (uvicorn 0.54.0 `uvicorn/protocols/http/h11_impl.py`, `RequestResponseCycle.run_asgi` and `RequestResponseCycle.send`).
- The lab proves this end to end with a real loopback socket: a handler sleeps 0.3 seconds after the client closed its connection, finishes, and the next `receive()` yields `http.disconnect` (`test_uvicorn_does_not_cancel_a_handler_when_the_client_disconnects`).
- Starlette 1.10.0 exposes disconnect only by polling: `Request.is_disconnected` runs `receive()` inside a cancelled `anyio.CancelScope`, so it consumes a message only if one is immediately available, and sets `_is_disconnected` on `http.disconnect` (starlette 1.10.0 `starlette/requests.py`, `Request.is_disconnected`).
  `StreamingResponse` races `listen_for_disconnect` against the body in a task group when the scope's ASGI `spec_version` is below `2.4`, and for `2.4` and later it instead turns an `OSError` from `send` into `ClientDisconnect` (starlette 1.10.0 `starlette/responses.py`, `StreamingResponse.__call__` and `StreamingResponse.listen_for_disconnect`).
  Uvicorn 0.54.0 advertises `spec_version` `2.3` for HTTP in both `h11_impl.py` and `httptools_impl.py`, so under Uvicorn the race applies, which is why streaming endpoints stop on disconnect but ordinary handlers do not.
  See [[ASGI-HTTP-and-Disconnect-Event-Lifecycle]] and [[Cancellation-Semantics-CancelledError-Swallowing-and-Shielded-Cleanup]].
- Therefore deadline enforcement must be explicit in the service: read the budget header, refuse work that cannot finish, and cancel work when the budget ends.
  The lab's `DeadlineMiddleware` does this with `anyio.move_on_after(budget)` around the inner app and answers `504` itself if no response had started (see Worked example).

### Putting the clocks in order

1. Choose one layer that retries (usually the one closest to the failing dependency that can see the failure class), and set `attempts = 1` everywhere else, including client SDKs, the mesh default, and gateway policies.
2. Give every non-owning layer a timeout that covers the owning layer's worst case plus a margin, and make the owning layer's total worst case fit inside the edge deadline: `n x p + (n - 1) x b <= remaining_budget`.
3. Propagate the remaining budget on every hop (`grpc-timeout`, or the proxy's expected-timeout header, or your own header), clamp outbound timeouts to it, and shed an attempt whose remaining budget is below a minimum useful value.
4. Add an aggregate limit (an Envoy retry budget, a gRPC `retryThrottling`, or a per-process budget such as the SRE book's "only allow 60 retries per minute in a process") so that a systemic failure turns retries off.
5. Make writes idempotent before enabling any retry on them (see [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]] and [[Atomic-Idempotency-Phases-and-Failure-Recovery-Across-Network-Drops]]).

## Numbers and limits

Sourced numbers are dated `(as of 2026-11)`; lab numbers are in virtual seconds from the deterministic model (no wall-clock sleeps) and come from the assertions of the run captured below (command and runtime in Worked example).

| Quantity | Value | Source |
| --- | --- | --- |
| Envoy route `timeout` default | `15s`, includes all retries, `0` disables | `route_components.proto` `RouteAction.timeout` (docs `1.41.0-dev`, as of 2026-11) |
| Envoy `num_retries` default | `1` | `route_components.proto` `RetryPolicy.num_retries`; envoy v1.40.2 `retry_policy_impl.cc` |
| Envoy `x-envoy-expected-rq-timeout-ms` value | per-try timeout, else route timeout, clamped to route timeout minus elapsed; recomputed per attempt | envoy v1.40.2 `router.cc` `FilterUtility::setTimeoutHeaders` |
| Envoy retry back-off | base `25ms`, delay in `[0, (2^N - 1) x B)`, cap `10 x B` = `250ms` | router filter `x-envoy-max-retries` |
| Envoy retry circuit breaker `max_retries` | `3` | `circuit_breaker.proto` `Thresholds.max_retries` |
| Envoy retry budget | `budget_percent` 20%, `min_retry_concurrency` 3, of active + pending requests | `circuit_breaker.proto`; envoy v1.40.2 `resource_manager_impl.h` `RetryBudgetImpl::max` |
| Envoy global `stream_idle_timeout` | 5 minutes (also the fallback for `flush_timeout`) | `route_components.proto` `RouteAction.flush_timeout` |
| Istio HTTP `timeout` default | disabled | Istio VirtualService reference, `timeout` |
| Istio default retries | `attempts: 2`, `retryOn: connect-failure,refused-stream,unavailable,cancelled`, so up to 3 tries | Istio VirtualService reference, `retries` and `HTTPRetry` |
| Istio retry interval floor | 25ms base | Istio VirtualService reference, `HTTPRetry.attempts` |
| NGINX `proxy_next_upstream` default | `error timeout` | nginx `ngx_http_proxy_module` |
| NGINX connect, send, read timeouts | `60s` each; send and read are per operation, not per message; connect "cannot usually exceed 75 seconds" | nginx `ngx_http_proxy_module` |
| NGINX `proxy_next_upstream_tries` and `_timeout` | `0` (unlimited) | nginx `ngx_http_proxy_module` |
| gRPC `maxAttempts` client cap | 5 by default; values above are treated as 5 | gRFC A6, "Limits on Retries and Hedges" |
| gRPC backoff jitter | plus or minus 20% | grpc.io Retry guide |
| `grpc-timeout` value | at most 8 ASCII digits, units `H M S m u n` | PROTOCOL-HTTP2 |
| gRPC throttle blocks retries at | `token_count <= maxTokens / 2` | gRFC A6 |
| AWS example amplification | 5 layers, "three retries at each layer": 243x load on the database (3^5; the article counts "first three tries, then nine tries") | AWS Builders' Library, "Timeouts, retries, and backoff with jitter" |
| SRE book amplification | backend, frontend, and JavaScript layers with 3 retries (4 attempts) each: 64 attempts (4^3) on the database | Google SRE book chapter 22, "Retries" |
| AWS timeout choice rule | pick an acceptable false-timeout rate (0.1%) and use that latency percentile of the dependency (p99.9) | same |
| SRE book deadline example | 5% of requests hang; 100 s deadline at 50 QPS needs 5,000 threads; 19.6% of requests served with 1,000 threads | Google SRE book chapter 22 |
| Lab: seed outage | gateway `504` at 2.0; attempt starts at 0.0, 1.0, 2.0; wasted dependency busy time 15.0 (3 x 5.0); useful attempts 0 | lab test 1, CPython 3.14.6, macOS 27.3 arm64 |
| Lab: deadline-aware app | 2 attempts, last starts before 2.0; wasted 10.0 | lab test 2 |
| Lab: plus cancel on abandon | wasted 2.0 | lab test 3 |
| Lab: retry product | gateway 4 x mesh 4 x app 4 against a persistent `503` = 64 leaf attempts; calls `{"gateway": 1, "mesh": 4, "app": 16}`; the same 4^3 as the SRE book example | lab test 8 |
| Lab: Envoy budget limit | `100 -> 20`, `10 -> 3`, `0 -> 3`; 25% of 1000 -> 250 | lab test 12 |

## Portability

Matrix and container runs were paused by instruction (dated 2026-11-11), so only the leg that ran is marked as proven and every other cell cites source or says it was not run.

| Dimension | Result | Basis |
| --- | --- | --- |
| CPython 3.14.6, macOS 27.3 (Darwin 27.3.0 arm64) | 22 tests pass | pytest run captured in Worked example (re-run by the verifier, 2026-11-26) |
| CPython 3.12, 3.13, 3.15, 3.15t | not run | paused by instruction; no claim |
| Starlette 1.10.0, Uvicorn 0.54.0, anyio 4.16.0, httpx 0.28.1 | pinned versions the lab ran against | `labs/pyproject.toml`; behavior read in the installed packages |
| Uvicorn `h11` and `httptools` protocol classes | both return `http.disconnect` from `receive`; `h11_impl.py` read in full for `connection_lost`, `receive`, `run_asgi` | source read, 0.54.0 |
| Hypercorn 0.18.0 (asyncio worker) | source read, not run: on `StreamClosed` the stream puts `{"type": "http.disconnect"}` on the app's receive queue, and the app task runs in the connection's task group with no cancellation on close, so like Uvicorn it does not cancel the handler | hypercorn 0.18.0 `hypercorn/protocol/http_stream.py`, `HTTPStream.handle`; `hypercorn/asyncio/task_group.py`, `TaskGroup.spawn_app` |
| Granian 2.8.7 (ASGI, HTTP) | source read, not run: the handler is not cancelled on disconnect; when the connection's response future is dropped before the response completes, `GuardedReceiver::drop` sets the disconnect guard, so the app's next `receive()` returns `http.disconnect`, and `spawn_cancellable` is used only for WebSocket handlers and worker shutdown; that hyper drops the response future on client close is hyper behavior, not read here | granian 2.8.7 `src/utils.rs`, `GuardedReceiver`; `src/asgi/callbacks.rs`, `call_http`; `src/asgi/io.rs`, `ASGIHTTPProtocol::receive`; `src/asgi/http.rs`, `handle_request_with_ws` |
| HTTP/1.1 | connection close is the disconnect signal; RFC 9112 Section 9.5 says either side MAY close at any time | RFC 9112 Section 9.5 |
| HTTP/2 | `grpc-timeout` is defined for gRPC over HTTP/2; `REFUSED_STREAM` resets are safe to retry | PROTOCOL-HTTP2; Envoy router `refused-stream` |
| HTTP/3 | Envoy retries early-data `425` and has `http3-post-connect-failure`; default one retry applies | Envoy router filter, `x-envoy-max-retries` and `x-envoy-retry-on` |
| Envoy | behavior as documented for `1.41.0-dev-603220` and read in the `v1.40.2` source; defaults can change across releases | Envoy docs and source, as of 2026-11 |
| Istio | behavior as documented for the "Preliminary v1.32" docs; defaults can change | Istio docs, as of 2026-11 |
| NGINX | `denied` since 1.29.3 and needs a commercial subscription; `http_429` since 1.11.13; `non_idempotent` since 1.9.13 | nginx proxy module docs |
| Containers (Debian Trixie, Alpine musl) | not run | no container is used by this lab |

## Worked example

Files:

- [implementation](../labs/src/api_labs/f17_api_gateways_proxies_and_edge_architecture/timeout_retry_hazards.py)
- [test](../labs/tests/f17_api_gateways_proxies_and_edge_architecture/test_proxy_and_application_timeout_and_retry_interaction_hazards.py)

The model is a chain of `Layer` objects evaluated in virtual time, ending in a leaf `Dependency` whose replies are scripted.
This is a simplified excerpt of the core types (field docstrings and unrelated helpers omitted):

```python
@dataclass(frozen=True)
class Layer:
    name: str
    attempts: int = 1                      # total tries, including the first
    timeout_s: float | None = None         # overall wait on this hop
    per_try_timeout_s: float | None = None
    backoff_s: float = 0.0
    retry_on_5xx: bool = True
    retry_on_timeout: bool = True
    deadline_aware: bool = False           # clamp to the caller's deadline
    cancel_on_abandon: bool = False        # stop when the caller stops waiting
    min_useful_s: float = 0.0              # shed an attempt with less budget than this
```

This is a simplified excerpt of the engine, `Chain._call`:

```python
def _call(self, idx, start, abandon_at, inbound):
    if idx == len(self.layers):
        return self._leaf(start, abandon_at)
    layer = self.layers[idx]
    deadline = start + layer.timeout_s if layer.timeout_s is not None else math.inf
    if layer.deadline_aware and inbound is not None:
        deadline = min(deadline, inbound)
    stop = deadline
    if layer.cancel_on_abandon and abandon_at is not None:
        stop = min(stop, abandon_at)
    t = start
    for k in range(layer.attempts):
        if t >= stop:
            return Outcome(stop, 504)
        if layer.deadline_aware and stop - t < layer.min_useful_s:
            return Outcome(t, 504)
        per_try = layer.per_try_timeout_s
        try_stop = min(t + per_try, stop) if per_try is not None else stop
        child = self._call(idx + 1, t, try_stop, deadline)
        last = k == layer.attempts - 1
        if child.finish_s <= try_stop:
            if child.status < 500 or last or not layer.retry_on_5xx:
                return child
            t = child.finish_s + layer.backoff_s
        else:
            if last or not layer.retry_on_timeout:
                return Outcome(try_stop, 504)
            t = try_stop + layer.backoff_s
    return Outcome(t, 504)
```

The key line is the absence of a `deadline_aware` clamp on the application layer in the seed scenario: `stop` is infinity, so the loop runs all three attempts although the gateway is gone.
The first test sets the scenario up as in the seed and asserts the outage (simplified excerpt):

```python
HANG = Dependency((Reply(5.0, 200),))
GATEWAY = Layer("gateway", timeout_s=2.0)
APP = Layer("app", attempts=3, per_try_timeout_s=1.0)

report = Chain([GATEWAY, APP], HANG).run()
assert report.client_status == 504
assert report.latency_s == pytest.approx(2.0)
assert [a.start_s for a in report.attempts] == pytest.approx([0.0, 1.0, 2.0])
assert report.useful == ()
assert report.wasted_busy_s == pytest.approx(15.0)
```

The static audit finds it without running anything.
This is a simplified excerpt of `audit_hierarchy` (the worst-case duration and the check):

```python
def _worst_case_duration_s(layer: Layer, child_s: float) -> float:
    span = min(layer.per_try_timeout_s, child_s) if layer.per_try_timeout_s else child_s
    total = layer.attempts * span + (layer.attempts - 1) * layer.backoff_s
    return min(total, layer.timeout_s) if layer.timeout_s is not None else total

# per adjacent pair (i, i+1):
protected = child.deadline_aware or child.cancel_on_abandon
if wait is not None and child_worst > wait and not protected:
    findings.append(Finding("inner-outlives-outer", layer.name, detail))
# and across the whole path:
if worst_case_attempts(layers) > max_amplification:
    findings.append(Finding("retry-amplification", layers[0].name, detail))
```

`test_audit_flags_the_seed_outage_and_accepts_both_fixes` asserts one `inner-outlives-outer` finding for the seed, and no finding after either fix: raise the gateway timeout to 3.5 seconds, or mark the application layer `deadline_aware`.
`test_audit_flags_retry_amplification` asserts that `3 x 3 x 3 = 27` attempts across three layers is flagged and `2 x 2` is not.

The service-side half is a pure ASGI middleware that turns a propagated budget into cancellation.
This is a simplified excerpt of `DeadlineMiddleware.__call__` (HTTP scope only, error helpers omitted):

```python
budget = inbound_budget_s(headers)          # x-envoy-expected-rq-timeout-ms or grpc-timeout
if budget is not None:
    budget -= self.reserve_s
if budget is not None and budget < self.min_useful_s:
    await self._respond(send, 504, b"budget exhausted")   # shed: do not start doomed work
    return
started = False

async def tracking_send(message):
    nonlocal started
    started = started or message["type"] == "http.response.start"
    await send(message)

with anyio.move_on_after(budget) as cancel_scope:
    await self.app(scope, receive, tracking_send)
if cancel_scope.cancelled_caught and not started:
    await self._respond(send, 504, b"deadline exceeded")
```

Tests drive it through `httpx.ASGITransport` with a handler that waits on an `anyio.Event` forever and records whether it was cancelled: with `x-envoy-expected-rq-timeout-ms: 20` the middleware answers `504` with body `deadline exceeded` and the handler observes cancellation; with `grpc-timeout: 10m` and a 0.05 second floor it answers `504` `budget exhausted` and the handler never runs; `reserve_s` is subtracted before the floor check.

Command and captured output (CPython 3.14.6 `[Clang 22.1.3]` from uv, macOS 27.3 arm64 with `uname -r` `27.3.0`, pytest 9.2.0, pytest-asyncio 1.4.1.post1, run once from `labs/` by the verifier on 2026-11-26; the `tests/f17_api_gateways_proxies_and_edge_architecture/test_proxy_and_application_timeout_and_retry_interaction_hazards.py::` prefix on each test line and the absolute `rootdir` and interpreter paths are elided for width):

```text
$ uv run --frozen pytest tests/f17_api_gateways_proxies_and_edge_architecture/test_proxy_and_application_timeout_and_retry_interaction_hazards.py -v -p no:cacheprovider
collected 22 items

test_outage_gateway_abandons_while_app_retry_loop_keeps_hitting_the_dependency PASSED [  4%]
test_deadline_aware_app_never_starts_an_attempt_after_the_gateway_deadline PASSED [  9%]
test_cancel_on_abandon_truncates_leaf_work_to_the_callers_wait PASSED [ 13%]
test_min_useful_budget_sheds_an_attempt_that_cannot_finish PASSED [ 18%]
test_inner_success_after_outer_timeout_is_wasted_but_a_longer_outer_budget_delivers_it PASSED [ 22%]
test_route_timeout_contains_every_retry PASSED [ 27%]
test_without_a_per_try_timeout_a_timed_out_request_is_not_retried PASSED [ 31%]
test_retries_at_every_layer_multiply_into_the_product_of_attempts PASSED [ 36%]
test_audit_flags_the_seed_outage_and_accepts_both_fixes PASSED [ 40%]
test_audit_flags_retry_amplification PASSED [ 45%]
test_retry_throttle_stops_retries_at_half_the_tokens_and_recovers_on_success PASSED [ 50%]
test_envoy_retry_budget_scales_with_load_and_never_drops_below_the_floor PASSED [ 54%]
test_proxy_retries_a_non_idempotent_request_only_if_it_never_reached_upstream PASSED [ 59%]
test_grpc_timeout_grammar_has_eight_digits_and_case_sensitive_units PASSED [ 63%]
test_retry_after_accepts_delay_seconds_and_http_date PASSED [ 68%]
test_inbound_budget_prefers_the_envoy_header_and_ignores_header_case PASSED [ 72%]
test_middleware_cancels_a_handler_that_outlives_the_inbound_budget PASSED [ 77%]
test_middleware_sheds_a_request_whose_remaining_budget_is_below_the_floor PASSED [ 81%]
test_middleware_reserve_is_subtracted_before_the_floor_check PASSED [ 86%]
test_middleware_passes_requests_without_a_budget_header PASSED [ 90%]
test_starlette_request_reports_disconnect_only_when_it_polls_receive PASSED [ 95%]
test_uvicorn_does_not_cancel_a_handler_when_the_client_disconnects PASSED [100%]

============================== 22 passed in 1.22s ==============================
```

The mutation checks that would prove each test discriminating were not run (paused by instruction), so "every test can fail" is argued from the assertions above, not demonstrated.
The run above is against the current lab files, including the drafter's last docstring-only edit to `retry_permitted`; the drafter's `ruff format --check`, `ruff check`, `mypy`, and `pyright` runs were clean before that edit, and the verifier did not re-run them (paused by instruction).

Reading the timeline of the seed outage as a table, with the gateway at 2.0 seconds and the application at 3 tries x 1.0 second:

| Virtual time | Gateway | Application | Dependency |
| --- | --- | --- | --- |
| 0.0 | forwards | attempt 1 starts | starts 5.0 s of work |
| 1.0 | waiting | attempt 1 times out, attempt 2 starts | attempt 1 still running; attempt 2 starts |
| 2.0 | `504` to client | attempt 2 times out, attempt 3 starts | three requests in flight for a request no one awaits |
| 3.0 | gone | attempt 3 times out, returns | work continues to 5.0, 6.0, 7.0 |

## Pitfalls

> [!warning] Retry at every layer multiplies, it does not add
> Trigger: a gateway retry policy, the mesh default (`attempts: 2`, three tries) and an application `tenacity` or SDK retry are all active on one path.
> Symptom: during a dependency brownout the dependency receives the product of the attempt counts, for example 2 x 3 x 3 = 18 attempts per client request from three layers with 1, 2, and 2 retries (arithmetic, not a measurement), while each layer's own dashboard shows a modest retry rate.
> Fix: retry at one layer, set `attempts` to 1 elsewhere, and enforce an aggregate budget.
> Source: AWS Builders' Library gives the five-layer, three-retry case as 243x on the database; the SRE book says "avoid amplifying retries by issuing retries at multiple levels: a single request at the highest layer may produce a number of attempts as large as the product of the number of attempts at each layer".
> Lab: `test_retries_at_every_layer_multiply_into_the_product_of_attempts` (64 = 4^3).

> [!warning] A route timeout is not a per-try timeout
> Trigger: a route `timeout` of 3s with `retry_on: 5xx` and no `per_try_timeout`.
> Symptom: a hung upstream is never retried (the one attempt consumes the whole timeout), and a slow `5xx` leaves almost no time for its retry, so the retry policy looks broken in exactly the case it was written for.
> Fix: set `per_try_timeout` strictly below the route timeout, sized so `n x p + backoff` fits; remember the proxy will not retry the overall timeout.
> Source: Envoy router filter (`x-envoy-retry-on` `5xx` note); `RetryPolicy.per_try_timeout`.
> Lab: `test_route_timeout_contains_every_retry`, `test_without_a_per_try_timeout_a_timed_out_request_is_not_retried`.

> [!warning] The client is gone but the work is not
> Trigger: the caller's wait ends (gateway timeout, client disconnect) and the handler has no deadline awareness.
> Symptom: dependency and thread-pool occupancy stay high after the error rate peaks; recovery lags the end of the incident because abandoned work drains; this is the SRE book's "Missed RPC deadlines": "The work the server did to respond is then wasted, and clients may retry the RPCs, leading to even more overload."
> Fix: propagate the budget, shed doomed requests at admission, and cancel on expiry (the lab's `DeadlineMiddleware`); poll `Request.is_disconnected` in long loops.
> Source: SRE book chapter 22 "Latency and Deadlines"; uvicorn 0.54.0 `h11_impl.py` `run_asgi` (no cancellation).
> Lab: `test_uvicorn_does_not_cancel_a_handler_when_the_client_disconnects`, `test_middleware_cancels_a_handler_that_outlives_the_inbound_budget`.

> [!warning] Hard-coded inner deadlines ignore the time already spent
> Trigger: server B calls C with a fixed 20 s timeout although A gave B only 10 s and 8 s are already gone.
> Symptom: C works for a request that A abandoned; the SRE book's example has C "processes the request thinking it has 15 seconds to spare, but is not doing useful work".
> Fix: deadline propagation, optionally reducing the outgoing deadline "a bit (e.g., a few hundred milliseconds)" for transit and post-processing, which is `reserve_s` in the lab.
> Source: SRE book chapter 22, "Deadline propagation".

> [!warning] Retrying non-idempotent writes through a proxy
> Trigger: a `POST` behind an NGINX `proxy_next_upstream non_idempotent`, an Envoy `5xx` retry policy without a method guard, or an application SDK that retries on read timeout.
> Symptom: duplicate orders or charges, with the client seeing a single `504`.
> Fix: require an idempotency key on writes before enabling retries, or restrict retry conditions to failures where the request provably never reached the application (`reset-before-request`, `connect-failure`, `refused-stream`).
> Source: RFC 9110 Section 9.2.2 ("A proxy MUST NOT automatically retry non-idempotent requests"); nginx `proxy_next_upstream` `non_idempotent`; Envoy `RetryPolicy.retriable_request_headers` lets a policy require a header on the request before any retry.
> Lab: `test_proxy_retries_a_non_idempotent_request_only_if_it_never_reached_upstream`.

> [!warning] The retry trigger list hides a stale-state loop
> Trigger: enabling Envoy `retriable-4xx`, which currently means `409`.
> Symptom: an optimistic-locking conflict is retried verbatim and fails with `409` again, burning attempts for nothing.
> Fix: leave it off unless the `409` is a transient conflict; Envoy's documentation warns about exactly this case.
> Source: Envoy router filter, `x-envoy-retry-on` `retriable-4xx` note.

> [!warning] Mesh defaults retry without anyone writing a policy
> Trigger: a `VirtualService` with no `retries` block still receives the cluster-wide default.
> Symptom: `connect-failure`, `refused-stream`, `unavailable`, and `cancelled` are retried twice per hop, so an application that also retries on connect errors multiplies with the mesh, and a service that fails with `unavailable` under load receives more load.
> Fix: set `retries.attempts: 0` per route where the application owns retries, or change `defaultHttpRetryPolicy` in mesh config deliberately.
> Source: Istio VirtualService reference, `retries` note on the default policy.

> [!warning] "Idle" timeouts do not bound total time
> Trigger: relying on NGINX `proxy_read_timeout 60s` as an end-to-end limit.
> Symptom: a backend that sends a byte every 59 seconds holds the connection indefinitely; combined with default `proxy_next_upstream_tries 0` a failing group multiplies worst-case wait by the number of servers.
> Fix: bound total time with an explicit overall deadline at the proxy (for NGINX, `proxy_next_upstream_timeout` and `proxy_next_upstream_tries`) and keep per-operation timeouts small.
> Source: nginx `proxy_read_timeout`, `proxy_next_upstream_tries`, `proxy_next_upstream_timeout`.

> [!warning] A deadline header at the edge is an attacker-controlled input
> Trigger: the middleware trusts `x-envoy-expected-rq-timeout-ms` or `grpc-timeout` from any peer.
> Symptom: a caller sends `grpc-timeout: 1n` to force `504` shedding, or `99999999H` to defeat a service's own cap.
> Fix: have the edge overwrite or strip these headers on external requests, and cap the accepted budget in the service (`min(budget, local_max)`).
> Source: the Envoy documentation says the header is set "on internal requests"; the stripping rule is a design recommendation, not an Envoy citation.

## Security and robustness

- Threat model: retries are an amplifier an attacker does not have to build.
  One slow request that makes the system retry across `n` layers costs `n` times the work, which maps to OWASP API Security Top 10 2023 API4 (Unrestricted Resource Consumption); rate limit and budget retries, not only inbound requests (see [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]] and [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]]).
- Trust boundary for deadlines: a deadline header changes server behavior (shedding, cancellation), so treat it like any other control header.
  Strip or overwrite it at the trust boundary, clamp it to a service-side maximum and minimum, and never let it extend a timeout beyond what the service configured.
- Idempotency is a security control: a duplicated state-changing request from a retry is a double spend; see [[Case-Study-Double-Spend-Race-Condition-from-Non-Atomic-Idempotency-and-Read-Committed]].
  The `Idempotency-Key` header is a draft, so a key store with TTL, request fingerprinting, and atomic reserve-then-execute is required, not a header check.
- Information leakage: `504` bodies and `x-envoy-attempt-count` expose topology and retry behavior; return them only on internal responses, and keep the attempt count in logs and traces.
- Defense in depth for the retry path: one owning layer, per-try timeouts, aggregate budget (Envoy `retry_budget` or gRPC `retryThrottling`), a circuit breaker on retry concurrency, jittered back-off, server pushback (`Retry-After`, `grpc-retry-pushback-ms`), and idempotency keys on writes.
- Failure behavior of the budget itself: when the budget denies a retry the request fails immediately; make that failure explicit (`upstream_rq_retry_overflow` in Envoy, a metric and a distinct status in your own code) so it is not mistaken for a dependency error.
- Retry-After handling: honor `Retry-After` as a floor, parse both forms (`delay-seconds` and `HTTP-date`), clamp absurd values, and do not trust an unauthenticated value to extend a hold indefinitely; see [[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]].

## The principal's view

The architectural decision is who owns the end-to-end latency budget and who owns retries, and the default answer is one team owns each, written down as a per-route contract rather than discovered from configuration drift.
A staff-plus engineer makes three calls.
First, the owning layer for retries: prefer the layer with the most information about the failure class and idempotency (usually the service's client library, or the mesh for connect-level failures only), and turn retries off in the gateway for anything that is not provably unsent.
Second, the budget model: a static hierarchy (each tier's timeout is the next tier's worst case plus a margin) is auditable and needs no code, while a propagated deadline (`grpc-timeout` or an internal header) is the only thing that survives a new retry being added in some other team's layer, so adopt propagation for new services and a CI audit like `audit_hierarchy` for legacy ones.
Third, the aggregate limit: budgets and throttles trade availability under partial failure for stability under systemic failure, which is the right trade for shared dependencies and the wrong one for a single-tenant dependency with no neighbors.

The organizational cost is that this crosses the platform team (gateway and mesh policy) and every service team (client SDK defaults), so the contract needs a lint (a policy check in CI that flags `attempts > 1` outside the owning layer and `timeout` less than the next hop's worst case) and a dashboard that shows attempts per request, not only error rate.
Choose a different design when the call is not request-response: for durable work, move retries into a queue with an idempotent consumer (see [[Zero-Downtime-Blue-Green-Canary-and-Cell-Based-API-Deployments]] for rollout practice and the queue-based patterns in [[08-Microservices-and-Messaging]]), and when tail latency matters more than load, use hedging deliberately rather than as a side effect of overlapping timeouts.
The downside of propagation is operational: a bug in one hop's clamp drops the budget to zero and sheds good traffic, so ship the shedding behind a metric first and alert on shed-rate.

## Interview questions

> [!question] L5: What goes wrong, and what are two fixes, when a gateway with a 2 second timeout fronts a service that retries a slow database three times with a 1 second per-try timeout?
>
> > [!success]- Answer
> > The service's worst case is 3 seconds, longer than the gateway's 2 seconds, so the gateway returns `504` while the service's third attempt starts at t=2.0 for a request nobody is waiting for.
> > The database does up to three attempts of work per client request and none of it is delivered.
> > Fix one is to raise the gateway timeout above the inner worst case (3.5 seconds in the lab) so containment holds.
> > Fix two is to make the service deadline-aware so it never starts an attempt after the caller's deadline; in the lab that cuts attempts from 3 to 2.
> > Better still, do both and cancel the leaf work when the caller leaves (wasted busy time falls from 15.0 to 2.0 virtual seconds).
> >
> > Follow-up: Why does a per-try timeout in the application not stop the database from working?

> [!question] L5: What does a `504` from a gateway tell you about whether the backend completed the request?
>
> > [!success]- Answer
> > Nothing.
> > RFC 9110 Section 15.6.5 defines `504` as the proxy not receiving a timely response, not as the origin failing.
> > The backend may have finished, may be still running, or may be doomed; for a write the effect may have been applied.
> > That is why retrying a `POST` after a `504` needs an idempotency key.
> >
> > Follow-up: How would you tell from telemetry that work was completed after the `504` was sent?

> [!question] L5: Predict the output of `len(report.attempts)` and `report.calls` for three layers of 4 attempts each in front of a dependency that always replies `503` in 0.01 seconds with no timeouts?
>
> > [!success]- Answer
> > ```python
> > layers = [Layer("gateway", 4), Layer("mesh", 4), Layer("app", 4)]
> > report = Chain(layers, Dependency((Reply(0.01, 503),))).run()
> > ```
> > `len(report.attempts)` is `64` (4 x 4 x 4) and `report.calls` is `{"gateway": 1, "mesh": 4, "app": 16}`.
> > The gateway layer is entered once, the mesh layer four times (one per gateway try), and the app layer sixteen times (four per mesh try).
> > Each of the sixteen app calls makes 4 leaf attempts, which gives 64.
> > With only the app layer retrying, the same request causes 4 leaf attempts, which is the lab's `single` comparison.
> >
> > Follow-up: What per-hop retry count keeps the leaf load at no more than 8 attempts for a three-hop path?

> [!question] L6: What does the client see, and why, when an Envoy route with `timeout: 3s`, `retry_on: 5xx`, `num_retries: 2`, and no `per_try_timeout` gets a `503` after 2.7 seconds on the first attempt?
>
> > [!success]- Answer
> > The retry starts at 2.7 seconds with 0.3 seconds left, and the route timeout fires at 3.0 seconds, so the client gets `504` even if the retry would have succeeded in 0.5 seconds.
> > The route timeout contains every retry by design, "to avoid an exponential retry/timeout explosion" (Envoy router filter).
> > Back-off also eats the remaining time: base 25ms with full jitter in `[0, (2^N - 1) x 25ms)`.
> > The lab reproduces this with `Layer("gateway", attempts=2, timeout_s=3.0)` against `Reply(2.7, 503)`; with a 10 second timeout the retry succeeds at 7.7 seconds.
> >
> > Follow-up: What would you change so a hung (not erroring) first attempt is also retried?

> [!question] L6: Debug this API: customers report duplicate charges while the gateway logs a single `504` per request, so what is wrong with this checkout endpoint and how do you fix it?
>
> > [!success]- Answer
> > ```python
> > @app.post("/charge")
> > async def charge(order: Order) -> dict[str, str]:
> >     for _ in range(3):
> >         try:
> >             async with httpx.AsyncClient(timeout=1.0) as client:
> >                 r = await client.post("http://payments/charge", json=order.model_dump())
> >             r.raise_for_status()
> >             return r.json()
> >         except httpx.TimeoutException:
> >             continue
> >     raise HTTPException(status_code=504)
> > ```
> > The loop retries a non-idempotent `POST` on a read timeout, which does not mean the charge did not happen (RFC 9110 Section 9.2.2: a client SHOULD NOT automatically retry such a request without a means to know it is idempotent).
> > The gateway's own retry policy and the mesh's default retries can multiply it, and the loop's 3.0 second worst case may exceed the gateway's wait so the client retries too.
> > Fix: send an `Idempotency-Key` derived from the order id on every attempt and have the payment service reserve it atomically, remove retries on write timeouts at the other layers, and bound the loop by the inbound deadline.
> >
> > Follow-up: Which failures are safe to retry here without a key?

> [!question] L6: Why does Envoy not retry when the route timeout expires under `retry_on: 5xx`, and how do you make slow attempts retriable?
>
> > [!success]- Answer
> > The route timeout is the outer budget that includes all retries, so when it fires there is no budget left to spend; Envoy documents that it will not retry then (router filter `5xx` note).
> > Set `per_try_timeout` (or `x-envoy-upstream-rq-per-try-timeout-ms`) below the route timeout; an attempt that times out counts as no response, which `5xx` and `gateway-error` both retry ("does not respond at all (disconnect/reset/read timeout)").
> > If the per-try value is not less than the route timeout, Envoy ignores it.
> > The lab shows 4 attempts with a 2.0 second timeout and a 0.5 second per-try limit versus 1 attempt without one.
> >
> > Follow-up: What new risk does a per-try timeout introduce for a slow but healthy dependency?

> [!question] L6: Why is `259200000m` an invalid `grpc-timeout` for a three-day deadline, and what is a valid encoding?
>
> > [!success]- Answer
> > The grammar is `TimeoutValue TimeoutUnit` with at most 8 ASCII digits and one case-sensitive unit from `H M S m u n` (PROTOCOL-HTTP2).
> > Three days is 259,200,000 milliseconds, which is 9 digits and therefore invalid.
> > Valid encodings are `259200S` (6 digits) or `72H` (2 digits); `72h` is invalid because the unit is case-sensitive.
> > The lab parser rejects 9-digit values, lowercase units, empty strings, and embedded spaces, and parses `2H` as 7200.0 seconds.
> >
> > Follow-up: What does an Envoy route do with `grpc-timeout` when `max_grpc_timeout` is not configured?

> [!question] L7: Design the timeout and retry policy for a four-hop path (CDN, API gateway, mesh sidecars, service, database) with a 3 second user-visible budget.
>
> > [!success]- Answer
> > Choose one retry owner: the service's database client with at most two attempts and a per-try timeout of 600 ms, so the service's worst case is about 1.3 seconds including back-off.
> > Set sidecar `timeout` to 2.0 seconds and `retries.attempts: 0` for write routes (or only `connect-failure,refused-stream`), the gateway route timeout to 2.5 seconds with no retries on non-idempotent methods, and the CDN or client to 3.0 seconds, so every outer wait exceeds the inner worst case.
> > Propagate the remaining budget (`grpc-timeout` or an internal header), clamp outbound timeouts to it, shed requests with less than the minimum useful budget, and reserve a few hundred milliseconds per hop.
> > Add a retry budget (Envoy `retry_budget` at 20% of active requests, or a per-process cap) so systemic failure disables retries, and alert on attempts per request.
> > Justify with the invariant `W_i >= D_{i+1}` and check it in CI with an audit like the lab's.
> >
> > Follow-up: What breaks first if the service adds a library retry later and nobody updates the gateway timeout?

> [!question] L7: When does each of the Envoy retry budget, the gRPC `retryThrottling`, and a per-process retry budget fail to protect you?
>
> > [!success]- Answer
> > The Envoy budget limits concurrent retries to a percentage (default 20%) of active plus pending requests per cluster per Envoy, with a floor of 3; it bounds aggregate load, scales with traffic, and does not reduce per-request multiplication or help when the active count itself is inflated by slow requests.
> > gRPC throttling is per client channel and server: failures drain tokens and successes refill by `tokenRatio`, so it reacts to the failure ratio and turns retries off below half the tokens; with many clients each throttle is local, and a low `tokenRatio` recovers slowly.
> > The SRE book's per-process budget (for example 60 retries per minute) is a rate limit, so it contains storms regardless of request counts but is blind to concurrency.
> > None of them stops retries at layers that do not use them, which is why single-owner retries come first and budgets second.
> >
> > Follow-up: With 100 active requests and 20% budget how many retries are allowed, and with 10?

> [!question] L7: How do you diagnose a latency incident that followed a global default sidecar retry change, and prevent a repeat without banning retries?
>
> > [!success]- Answer
> > Diagnose by comparing attempts to requests: `x-envoy-attempt-count` (enable `include_attempt_count_in_response`), `upstream_rq_retry` and `upstream_rq_retry_overflow` per cluster, and leaf-service request rate versus gateway request rate; a ratio above 1 after the change confirms amplification, and a long tail of dependency load after gateway `504` confirms abandoned work.
> > Remediate by setting `attempts: 0` where the application owns retries, adding per-try timeouts so a hung attempt does not eat the route timeout, and enabling a retry budget.
> > Prevent by making retry ownership a contract per route, adding a CI audit that checks the inner-worst-case versus outer-wait invariant, and rolling out mesh policy changes with a canary that watches attempts per request.
> >
> > Follow-up: What would you alert on so this is caught before an outage?

> [!question] L7: Why does a service that ignores client disconnects stay overloaded for minutes after the dependency recovers, and what is the server-level fix?
>
> > [!success]- Answer
> > The server finishes abandoned requests: Uvicorn sets `disconnected` on connection loss and returns `http.disconnect` only when the app calls `receive`, and `run_asgi` has no cancel scope, so handlers run to completion; the queue of doomed work drains for as long as it is long.
> > Fix: read the propagated budget, refuse admission when `budget < min_useful`, wrap the app in a cancel scope with the remaining budget (`anyio.move_on_after`), poll `is_disconnected` in long loops, and prefer LIFO or CoDel-style queueing to drop old requests.
> > Also make the proxy reset the upstream on its own timeout (verify per proxy; NGINX closes upstream on client abort unless `proxy_ignore_client_abort on`).
> >
> > Follow-up: Why does the lab's handler only observe `http.disconnect` when it calls `receive()` again?

## Related

Prerequisites: [[Service-Mesh-Architecture-Sidecar-vs-Ambient-Mesh-and-East-West-Policy]], [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]], [[Retries-Exponential-Backoff-Full-vs-Decorrelated-Jitter-and-Stamina]]

Next: [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/08-Microservices-and-Messaging]], [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]], [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]], [[Hedged-Requests-and-Tail-Latency-Taming-at-Scale]], [[gRPC-Deadlines-Timeout-Header-and-Context-Cancellation-Cascade]], [[Envoy-Proxy-Internals-Listeners-Filter-Chains-HCM-and-Clusters]], [[Envoy-Outlier-Detection-Passive-Health-Checking-and-Panic-Thresholds]], [[Circuit-Breakers-State-Machines-Half-Open-Probing-and-When-Not-to-Use-Them]], [[ASGI-HTTP-and-Disconnect-Event-Lifecycle]], [[API-Gateway-Architecture-Responsibilities-and-Anti-Patterns]]

- Lab: `labs/tests/f17_api_gateways_proxies_and_edge_architecture/test_proxy_and_application_timeout_and_retry_interaction_hazards.py`

## Further reading

- [RFC 9110 Section 9.2.2 Idempotent Methods](https://www.rfc-editor.org/rfc/rfc9110.html#name-idempotent-methods): the normative statement that a proxy must not retry non-idempotent requests and that a client should not retry a failed retry.
- [RFC 9110 Section 15.6 Server Error 5xx](https://www.rfc-editor.org/rfc/rfc9110.html#name-server-error-5xx): the exact meanings of `502`, `503`, and `504` for gateways.
- [RFC 9112 Section 9.5 Failures and Timeouts](https://www.rfc-editor.org/rfc/rfc9112.html#name-failures-and-timeouts): why servers should not close connections to induce client retries.
- [Envoy router filter](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/router_filter): retry conditions, headers, back-off, and the rule that the route timeout contains retries.
- [Envoy route components (proto)](https://www.envoyproxy.io/docs/envoy/latest/api-v3/config/route/v3/route_components.proto): `timeout`, `RetryPolicy`, `per_try_timeout`, `max_grpc_timeout` and their defaults.
- [Envoy circuit breakers (proto)](https://www.envoyproxy.io/docs/envoy/latest/api-v3/config/cluster/v3/circuit_breaker.proto): `max_retries` and `RetryBudget` definitions.
- [Istio VirtualService reference](https://istio.io/latest/docs/reference/config/networking/virtual-service/): the default retry policy, `attempts`, `perTryTimeout`, and `backoff` semantics.
- [NGINX ngx_http_proxy_module](https://nginx.org/en/docs/http/ngx_http_proxy_module.html): `proxy_next_upstream` and timeout directives with their defaults.
- [gRPC Deadlines guide](https://grpc.io/docs/guides/deadlines/): deadline propagation and server-side cancellation responsibility.
- [gRFC A6 client retries](https://github.com/grpc/proposal/blob/master/A6-client-retries.md): retry policy validation, throttling, pushback, commit rules.
- [gRPC PROTOCOL-HTTP2](https://github.com/grpc/grpc/blob/master/doc/PROTOCOL-HTTP2.md): the `grpc-timeout` grammar.
- [Google SRE book chapter 22 Addressing Cascading Failures](https://sre.google/sre-book/addressing-cascading-failures/): retries, deadlines, and deadline propagation in cascading outages.
- [AWS Builders' Library: Timeouts, retries, and backoff with jitter](https://builder.aws.com/content/3EumjoZascWd1oZiEgL8ORlv3qE/timeouts-retries-and-backoff-with-jitter): the 243x multi-layer retry argument and timeout selection by latency percentile.
- [IETF draft: The Idempotency-Key HTTP Header Field](https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/): the in-progress standard for safe write retries.
