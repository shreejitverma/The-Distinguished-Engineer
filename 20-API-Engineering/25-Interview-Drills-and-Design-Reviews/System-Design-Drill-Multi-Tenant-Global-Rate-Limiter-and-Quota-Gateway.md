---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.ietf.org/archive/id/draft-ietf-httpapi-ratelimit-headers-12.txt"
  - "https://datatracker.ietf.org/doc/draft-ietf-httpapi-ratelimit-headers/"
  - "https://sre.google/sre-book/handling-overload/"
  - "https://sre.google/sre-book/addressing-cascading-failures/"
  - "https://stripe.com/blog/rate-limiters"
  - "https://blog.cloudflare.com/counting-things-a-lot-of-different-things/"
  - "https://aws.amazon.com/builders-library/using-load-shedding-to-avoid-overload/"
  - "https://brandur.org/rate-limiting"
  - "https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/other_features/global_rate_limiting"
  - "https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/rate_limit_filter"
  - "https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/local_rate_limit_filter"
  - "https://www.envoyproxy.io/docs/envoy/latest/api-v3/extensions/filters/http/ratelimit/v3/rate_limit.proto"
  - "https://raw.githubusercontent.com/envoyproxy/ratelimit/main/README.md"
  - "https://raw.githubusercontent.com/youtube/doorman/master/doc/design.md"
  - "https://status.cloud.google.com/incidents/ow5i3PPK96RduMcb1SsW"
  - "https://kubernetes.io/docs/concepts/cluster-administration/flow-control/"
  - "https://redis.io/docs/latest/operate/oss_and_stack/management/replication/"
  - "https://redis.io/docs/latest/develop/programmability/eval-intro/"
  - "https://redis.io/docs/latest/commands/wait/"
  - "https://redis.io/docs/latest/commands/time/"
  - "https://redis.io/docs/latest/operate/oss_and_stack/reference/cluster-spec/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://api-security.owasp.org/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://builder.aws.com/content/3Eun1EEyX6p2e3VYNyRLSJzLuMV/using-load-shedding-to-avoid-overload"
  - "https://raw.githubusercontent.com/kubernetes/website/main/content/en/docs/concepts/cluster-administration/flow-control.md"
  - "https://www.envoyproxy.io/docs/envoy/v1.36.0/api-v3/extensions/filters/http/ratelimit/v3/rate_limit.proto"
  - "https://www.envoyproxy.io/docs/envoy/v1.40.0/api-v3/extensions/filters/http/ratelimit/v3/rate_limit.proto"
  - "https://www.envoyproxy.io/docs/envoy/v1.36.0/intro/arch_overview/other_features/global_rate_limiting"
  - "https://www.envoyproxy.io/docs/envoy/v1.40.0/configuration/http/http_filters/local_rate_limit_filter"
---

# System Design Drill (L6/L7): Design a Low-Latency Distributed Rate Limiter, Quota Enforcement, and Load-Shedding Gateway

> [!summary] Claim
> A global per-tenant quota is cheapest to enforce by letting each gateway node spend leased batches of cells that were charged to one atomic per-tenant GCRA key in the store, and when the store is slow or gone the node must degrade to a bounded local share (`rate / expected_nodes`) instead of failing open without limit or failing closed for everyone.

Part of [Interview Drills and Design Reviews](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: each node serves a tenant from a local lease, refills it with one store call per batch (an atomic GCRA charge of `cost` cells on `quota:{tenant}`), and rejects locally until the store's `Retry-After` has passed.
- Contract rule: `429 Too Many Requests` with `Retry-After` means this tenant is over its quota (RFC 6585 Section 4); `503 Service Unavailable` means the gateway shed the request for capacity (RFC 9110 Section 15.6.4); shed and unauthenticated requests must never spend quota.
- Trap: the failure mode of the quota check is part of the design, because "fail open" is unbounded and "fail closed" turns a limiter outage into an API outage (Google Cloud, 2025-06-12, a quota policy check crash-looped Service Control globally, in each regional deployment).
- Portability fact: the lab passes 25 tests on CPython 3.14.6 on macOS arm64 with `fakeredis[lua]` 2.40.0; no other interpreter, server, or real Redis was run, and the behavior depends on Redis replication being asynchronous (as of 2026-11).
- When not to use it: a single node or a handful of nodes (use a local token bucket), a billing quota that must be exact and durable (use a ledger), or a limit that must be exact on every request (call the store per request, as the Envoy global rate limit filter does).

## Mental model

```mermaid
flowchart TD
    C["Client request<br/>Authorization: Bearer key"] --> A{"Authenticate<br/>key digest -> tenant"}
    A -- "unknown" --> R401["401 Unauthorized<br/>no limiter state touched"]
    A -- "tenant" --> S{"Shedder<br/>in-flight < priority share?"}
    S -- "no" --> R503["503 + Retry-After: 1<br/>no quota spent"]
    S -- "yes" --> L{"Lease has cells<br/>and not expired?"}
    L -- "yes" --> OK["200 from origin<br/>RateLimit headers added"]
    L -- "no" --> B{"Blocked until<br/>Retry-After?"}
    B -- "yes" --> R429["429 + Retry-After<br/>no store call"]
    B -- "no" --> BR{"Breaker<br/>allows a call?"}
    BR -- "yes" --> G["Store: GCRA charge of a batch<br/>quota:{tenant}, 20 ms timeout"]
    G -- "granted" --> OK
    G -- "denied" --> R429
    G -- "timeout or error" --> F
    BR -- "no" --> F["Local fallback GCRA<br/>rate / expected_nodes"]
    F -- "conforms" --> OK
    F -- "does not" --> R429
```

The request is identified first, because an unauthenticated string must not create limiter state.
The shedder runs next and only looks at local in-flight work, so a shed request costs the tenant nothing.
The lease is the fast path: it is a counter of cells the store has already charged, so a hit needs no network.
A miss goes to the store through a per-tenant lock (single flight) and a circuit breaker; a grant refills the lease, a denial becomes a local block until `Retry-After`, and a timeout or error drops the request into a local GCRA that admits only this node's share.
Every arrow that ends at the store is amortized over a batch; every arrow that leaves the store path is bounded by a number chosen in advance.

## How it works

### The drill: requirements and the numbers that shape the design

The prompt is "design a low-latency distributed rate limiter, quota enforcement, and load-shedding gateway for a multi-tenant API".
State the assumptions out loud and let them drive the design; the figures below are assumptions for the drill, not measurements.

| Requirement | Assumption used in this note | Design consequence |
|---|---|---|
| Added latency on the hot path | a lease hit adds no network round trip | per-request store calls are ruled out |
| Accuracy | over-admission bounded by a number you can state; under-admission acceptable | leases may expire unspent; fallback shares are fixed |
| Tenants | thousands, skewed: a few hot, a long tail idle | per-tenant keys, adaptive batch size, no per-request global lock |
| Gateway fleet | tens to hundreds of nodes, autoscaled | `expected_nodes` is an estimate and the fallback must tolerate it being wrong |
| Store availability | lower than the API's own | the store is never on the only path to a decision |
| Outcome of overload | tenants over quota get `429`; capacity shortfall gets `503`; critical traffic last to go | two mechanisms, two status codes, one ordering |

Non-goals, left to siblings: the GCRA derivation and Lua script ([[GCRA-Generic-Cell-Rate-Algorithm-and-Atomic-Redis-Valkey-Lua-Limiters]]), the `RateLimit` header grammar ([[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]]), priority queues and CoDel ([[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]]), token-denominated LLM budgets ([[System-Design-Drill-Multi-Model-Streaming-AI-Gateway-with-TPM-Quotas]]), and exact billing counters ([[System-Design-Drill-Ledger-and-Payment-Processing-API-with-Idempotency-and-Webhooks]]).

### Three architectures and why the lease wins

There are three places to put the decision, and real systems exist for each.

| Architecture | Example | Per-request cost | Accuracy | When the store is down |
|---|---|---|---|---|
| Central check on every request | Envoy HTTP rate limit filter calling a gRPC rate limit service | one RPC, 20 ms default timeout | exact up to the store | traffic is allowed unless `failure_mode_deny` is `true` |
| Purely local share of a global rate | Envoy local rate limit with `local_cluster_rate_limit` | none | skewed when load is uneven | unaffected |
| Leased quota from a central allocator | Doorman, Envoy quota-based rate limiting, this lab | none on a lease hit; one call per batch | bounded by lease size and TTL | client keeps spending until the lease expires, then a safe capacity |

The Envoy documentation describes the first two directly.
The HTTP rate limit filter "will call the rate limit service when the request has one or more rate limit configurations", returns `429` when any descriptor is over limit, and returns `500` when the call fails and `failure_mode_deny` is `true` (Envoy rate limit filter docs, "Rate limit").
The filter's `timeout` defaults to 20 ms (Envoy `ratelimit.v3.RateLimit` proto reference, `timeout`, in the 1.36.0, 1.40.0, and 1.41.0-dev docs), and "A value of 0 disables the timeout (infinite)" (1.40.0 and 1.41.0-dev docs; the 1.36.0 page does not have that sentence).
Envoy's own global rate limiting overview recommends combining the two: "a local token bucket rate limit can absorb very large bursts in load that might otherwise overwhelm a global rate limit service", so the limit is applied in two stages (Envoy docs, "Global rate limiting").
The local filter can divide a bucket across cluster members: with `local_cluster_rate_limit`, "Envoy divides each token bucket evenly across the current local cluster membership by scaling each request's token cost by the membership", so with 8 members a 1-token request costs 8, and the aggregate burst "can be one request for each member" when the scaled cost exceeds `max_tokens` (Envoy local rate limit docs, 1.41.0-dev; the 1.40.0 page of the same filter does not mention `local_cluster_rate_limit`, so treat it as a feature of the next release, not of a released one).
That is the equal-split design; it is exact only if load balancing is even and membership is known.

The third family is the one Google built for YouTube.
In Doorman clients "request a limit for a shared resource", the server answers with a limit "valid until a particular time T", and "This limit is in effect a lease on capacity"; "The client is encouraged to renew the limit before time T has come and gone" (Doorman design doc, "Architecture overview"; the "Lease" section calls this "the capacity lease").
The "capacity held by clients or servers in a cluster that goes offline will automatically expire after the lease runs out" (Doorman design doc, "Handling cluster unavailability").
Envoy has an equivalent: "Quota based, with periodic load reports that allows fair sharing of a global rate limit among multiple instances of Envoy", which "can only be applied to HTTP requests", and the page states "Open source reference implementation of the rate limiting service is currently unavailable" (Envoy docs, "Global rate limiting", 1.41.0-dev and 1.36.0, as of 2026-11).

The lab implements the lease family because it is the only one with no network on the hot path, a bounded error, and a defined behavior when the allocator disappears.
Its allocator is not a bespoke server but the existing atomic GCRA script, so a "lease" is simply a multi-cell charge: `acquire(key, policy, cost=batch)`.

### The store side: one integer per tenant, one atomic script

The global quota for tenant `t` is `GcraPolicy(rate, period_us, burst)` stored under one key.
GCRA keeps a single integer, the theoretical arrival time `TAT`; a charge of `n` cells conforms when `TAT' - now <= tau`, where `T = period / rate` and `tau = (burst - 1) * T` (the derivation and the Lua script are in the GCRA sibling note).
Brandur's walkthrough of the same algorithm describes it the same way: the TAT is "seeded on the first request by adding a duration representing its cost to the current time", and "After a successful request, a new TAT is calculated by adding T" (brandur.org "Rate Limiting, Cells, and GCRA", section "GCRA").
Two properties matter for this design.
First, a multi-cell charge is all-or-nothing and leaves state unchanged on denial, so a node that asks for 8 cells and is told no has spent nothing.
Second, the denial carries `remaining` (cells available now) and `retry_after_us`, which is exactly what a node needs to take "what is left" or to know how long to stay quiet.

The key is `quota:{tenant}`.
Redis Cluster maps a key to `CRC16(key) mod 16384` and, with a hash tag, hashes only the tagged substring so that "multiple keys are allocated in the same hash slot" (Redis cluster specification, "Hash tags" and `HASH_SLOT`).
Keeping every key of one tenant under `{tenant}` lets one script charge several policies (per second, per day) atomically; it also means one tenant is one slot, so a hot tenant is a hot shard, which is why the lease exists.

Scripts are atomic: "Redis guarantees the script's atomic execution" and "all server activities are blocked during its entire runtime" (Redis docs, "Introduction to Eval Scripts").
The script cache "is always volatile" and "may be cleared when the server restarts, during fail-over when a replica assumes the master role, or explicitly by `SCRIPT FLUSH`" (same page), so a client must be ready to reload; the sibling note shows how.

### The lease protocol on a node

The implementation is `HybridTenantLimiter`.
It is shown verbatim below; the walkthrough after it names each mechanism and the test that pins it.

```python
def fallback_policy(policy: GcraPolicy, expected_nodes: int) -> GcraPolicy:
    """The node's share of `policy`: the same cell rate over `expected_nodes` times the period."""
    return GcraPolicy(
        rate=policy.rate,
        period_us=policy.period_us * expected_nodes,
        burst=max(1, policy.burst // expected_nodes),
    )
```

```python
class HybridTenantLimiter:
    """Leased batches from `authority`, one store call per batch, bounded local fallback."""

    def __init__(self, authority: CellAuthority, clock: Clock, config: NodeConfig) -> None:
        self._authority = authority
        self._clock = clock
        self._cfg = config
        self._breaker = StoreBreaker(config.breaker_threshold, config.breaker_cooldown_us)
        self._states: dict[str, _TenantState] = {}
        self.stats = NodeStats()

    @property
    def breaker_open(self) -> bool:
        return self._breaker.is_open

    def _state(self, tenant: str) -> _TenantState:
        state = self._states.get(tenant)
        if state is None:
            state = self._states[tenant] = _TenantState(batch=self._cfg.initial_batch)
        return state

    def _take(self, state: _TenantState, cost: int, now_us: int) -> bool:
        if state.tokens and now_us >= state.expires_us:
            self.stats.expired_cells += state.tokens
            state.stranded, state.tokens = state.tokens, 0
        if state.tokens >= cost:
            state.tokens -= cost
            return True
        return False

    async def admit(self, tenant: str, policy: GcraPolicy, cost: int = 1) -> Admission:
        if cost < 1:
            raise ValueError("cost must be >= 1")
        if cost > policy.burst:
            return Admission(False, "leased", policy.burst, 0, None)
        state = self._state(tenant)
        now = self._clock()
        if self._take(state, cost, now):
            self.stats.lease_hits += 1
            return Admission(True, "leased", policy.burst, state.tokens, 0)
        if now < state.blocked_until_us and cost >= state.blocked_cost:
            self.stats.local_denials += 1
            return Admission(False, "leased", policy.burst, 0, state.blocked_until_us - now)
        async with state.lock:  # single flight: one refill per tenant at a time
            now = self._clock()
            if self._take(state, cost, now):
                self.stats.lease_hits += 1
                return Admission(True, "leased", policy.burst, state.tokens, 0)
            if now < state.blocked_until_us and cost >= state.blocked_cost:
                self.stats.local_denials += 1
                return Admission(False, "leased", policy.burst, 0, state.blocked_until_us - now)
            if self._breaker.allow(now):
                settled = await self._refill(tenant, state, policy, cost)
                if settled is not None:
                    return settled
            return self._fallback(state, policy, cost, self._clock())

    async def _call(self, tenant: str, policy: GcraPolicy, cells: int) -> GcraDecision | None:
        self.stats.store_calls += 1
        try:
            async with asyncio.timeout(self._cfg.store_timeout_s):
                decision = await self._authority.acquire(f"quota:{{{tenant}}}", policy, cells)
        except TimeoutError:
            return None
        return None if decision.degraded else decision

    async def _refill(
        self, tenant: str, state: _TenantState, policy: GcraPolicy, cost: int
    ) -> Admission | None:
        self._adapt(state, self._clock())
        want = min(max(cost, state.batch), policy.burst)
        decision = await self._call(tenant, policy, want)
        if decision is not None and not decision.allowed and want > cost:
            want = max(cost, decision.remaining)  # take what is left, or learn the exact wait
            decision = await self._call(tenant, policy, want)
        now = self._clock()
        if decision is None:
            self._breaker.failure(now)
            return None
        self._breaker.success()
        if not decision.allowed:
            if decision.retry_after_us is not None:
                state.blocked_until_us = now + decision.retry_after_us
                state.blocked_cost = cost
            return Admission(False, "leased", policy.burst, 0, decision.retry_after_us)
        state.tokens += want - cost
        state.expires_us = now + self._cfg.lease_ttl_us
        state.issued_us, state.granted = now, want
        state.blocked_until_us = 0
        return Admission(True, "leased", policy.burst, state.tokens, 0)

    def _adapt(self, state: _TenantState, now_us: int) -> None:
        """Hot tenants (lease gone in under half a TTL) double the batch; idle ones halve it."""
        if state.granted == 0:
            return
        if state.tokens == 0 and now_us - state.issued_us < self._cfg.lease_ttl_us // 2:
            state.batch = min(self._cfg.max_batch, state.batch * 2)
        elif state.stranded > state.granted // 2:
            state.batch = max(1, state.batch // 2)
        # Adapt once per lease, even if the refill that follows fails.
        state.granted = state.stranded = 0

    def _fallback(
        self, state: _TenantState, policy: GcraPolicy, cost: int, now_us: int
    ) -> Admission:
        share = fallback_policy(policy, self._cfg.expected_nodes)
        decision, new_tat = gcra_virtual_scheduling(state.fallback_tat_us, now_us, share, cost)
        if new_tat is not None:
            state.fallback_tat_us = new_tat
            self.stats.fallback_admits += 1
        return Admission(
            decision.allowed, "fallback", share.burst, decision.remaining, decision.retry_after_us
        )
```

1. Fast path (`admit`, `_take`).
   If the lease has at least `cost` cells and has not expired, decrement and return.
   There is no `await` before the decrement, so on one event loop the check and the decrement are atomic.
   A lease whose `expires_us` has passed is discarded and counted in `stats.expired_cells`.
   The expiry matters for two reasons: cells stranded on a node that went idle are lost to every other node until the global bucket refills, and a lease that outlives a plan change keeps serving the old limit.
2. Single flight.
   On a miss the task takes the tenant's `asyncio.Lock`, rechecks the lease (another task may have refilled it while this one waited), and only then calls the store.
   Twenty concurrent first requests produce three store calls with a batch of 8, where a node without the lock can make up to twenty (that mutation was not run; `test_concurrent_misses_share_one_refill` asserts the three).
3. Refill (`_refill`).
   The node asks for `max(cost, batch)` cells, capped at `burst`.
   If the store denies and a batch was asked for, it asks again for `max(cost, remaining)`: either the cells that are left, or a bare `cost` to learn the exact wait.
   That second call is what lets three nodes with a batch of 8 spend a burst of 30 completely instead of stranding the last 6 cells (`test_three_nodes_spend_exactly_the_global_burst`).
4. Local block.
   A denial with a finite `retry_after_us` sets `blocked_until_us`; until then any request whose cost is at least the denied cost is rejected without a store call, and the `429` carries the remaining wait.
   A tenant hammering a limit therefore costs the store two calls per node per window, not one per request (`test_denied_tenant_is_rejected_locally_until_retry_after`: 100 further rejections, zero further calls).
   Lyft's open source rate limit service keeps the same optimization: it "optionally uses freecache as its local caching layer, which stores the over-the-limit cache keys, and thus avoids reading the redis cache again for the already over-the-limit keys" (envoyproxy/ratelimit README, "Local Cache"), and Cloudflare caches the end of a mitigation in server memory because "we know exactly when it will end" (Cloudflare blog, "Counting things, a lot of different things").
5. Adaptive batch (`_adapt`).
   A lease consumed in under half a TTL doubles the next batch up to `max_batch`; a lease that expired with more than half of its cells unused halves it.
   For 62 requests from a hot tenant the batches are 2, 4, 8, 16, 16, 16, six store calls instead of 31 at a fixed batch of 2 (`test_hot_tenant_batch_doubles_up_to_the_cap`).
6. Cost.
   A request of cost `c` charges `c` cells; a cost above `burst` is rejected immediately with no `Retry-After`, because waiting cannot help, and never reaches the store.

The invariant that makes the scheme safe in the over-admission direction is a chain of inequalities.
The store never grants more than `burst + rate * t` cells in total (GCRA).
A node never admits more cells than it has been granted.
So the sum of admitted cells over all nodes is at most `burst + rate * t`, and the only error is under-admission: cells that were granted and expired unspent.
That under-admission is bounded by the number of outstanding leases times their size, at most `nodes * max_batch` cells per tenant at any instant.
Over-admission can only come from the fallback path, which is bounded separately.

### Outage behavior: timeout, breaker, bounded fallback

`_call` wraps the store call in `asyncio.timeout(store_timeout_s)`; the lab default is 20 ms, chosen to match Envoy's default `timeout` for its rate limit service call.
A timeout, and any connection error that the GCRA limiter reports as `degraded`, counts as one failure.
`StoreBreaker` opens after `breaker_threshold` consecutive failures; while open, no call is made until `breaker_cooldown_us` has elapsed, and then exactly one probe is let through (`_probing`).
A successful probe closes the breaker; a failed one restarts the cooldown.
`test_breaker_stops_store_calls_during_an_outage_then_probes_and_recovers` pins the whole cycle: 20 requests during an outage produce 2 store calls, the cooldown produces 1 probe, and after the store returns the next request is served from a lease again.

When the store path yields nothing, `_fallback` runs a local pure GCRA (`gcra_virtual_scheduling`) with the node's share of the policy: the same `rate` over `expected_nodes` times the period, and `burst // expected_nodes` cells of burst.
With the lab policy (10 cells per second, burst 30) and 3 nodes, a node admits 10 cells at once and then 3.33 per second.
Three nodes together admit exactly the global burst of 30 (`test_fallback_shares_of_all_nodes_sum_to_the_global_burst`), and a single node admits 10 of 100 attempts (`test_store_outage_admits_only_the_local_share`).
Cells already paid for by a lease keep being served during an outage until they expire: seven leased cells, then the eighth request falls back (`test_paid_lease_cells_are_still_served_during_an_outage`).

This is Doorman's "safe mode".
Doorman lets a client that cannot renew a lease choose among three behaviors: pessimistic ("behave as if a capacity of zero has been granted"), optimistic ("behave as if it got all of the capacity it requested"), or safe ("allowed to use the resource up to the per-client safe capacity"), where an unset safe capacity is computed dynamically as "the available capacity divided by the number of clients" (Doorman design doc, "Optimistic, pessimistic and safe mode operation").
It says pessimistic suits offline batch work and optimistic suits online components whose resources "are protected against overloading by other means".
Stripe's rate limiter "fail[s] open" on any limiter error, and keeps kill switches and dark launches (Stripe blog, "Scaling your API with rate limiters"); Envoy's filter allows traffic unless `failure_mode_deny` is set.
The lab picks safe mode because a multi-tenant gateway usually has neither of the two preconditions for fail-open: its origin is not protected by anything else, and its tenants are not cooperative.

What the fallback gives up, stated plainly:

- `expected_nodes` is a guess.
  If the fleet autoscaled to 6 nodes while the configuration still says 3, the fallback admits twice the global rate for as long as the outage lasts.
  Envoy's local filter avoids the guess by reading live cluster membership.
- Fallback spend is not reconciled.
  After recovery the global bucket is untouched, so a tenant that spent its outage share can spend a fresh burst on top.
  The excess is bounded by the outage spend, and the store would need a force-charge flag (a charge that may drive the TAT beyond `tau`) to collect it; the lab does not have one.
- The `RateLimit` header on a leased response reports the local lease balance, not the global remaining quota.
  The draft says "Clients MUST NOT consider the available quota parameter (Section 3.1.1) as a service level agreement" and that the server "MAY artificially lower the returned values" (draft-ietf-httpapi-ratelimit-headers-12 Section 9.3), so a lower bound is within the contract.

### Store failure modes beyond "down"

Redis replication is asynchronous by default: "Redis uses by default asynchronous replication", and synchronous acknowledgement with `WAIT` "does not turn a set of Redis instances into a CP system with strong consistency: acknowledged writes can still be lost during a failover" (Redis replication docs); the `WAIT` command page agrees that "`WAIT` does not make Redis a strongly consistent store" and that "it is possible to still lose a write synchronously replicated to multiple replicas".
For a GCRA key that means a failover can roll a tenant's `TAT` back to an older, smaller value.
The loss is bounded by derivation from `gcra_virtual_scheduling` (not by a test): an admitted charge stores `new_tat = max(TAT, now) + cost * T` only when `last_cell_tat - now <= tau`, so `new_tat - now <= tau + T = burst * T` at every instant, and the next decision uses `max(stale_TAT, now)`.
The cells handed back are `(true_TAT - max(stale_TAT, now)) / T <= burst`, so one rollback event returns at most one `burst` of cells; the single-integer state is what bounds the damage.
The bound is per event and assumes the surviving replica holds a stale but valid `TAT`; a replica that lost the key entirely behaves as a fresh tenant, which is the same bound.
The failover also clears the script cache, so the first call after a promotion may need a reload.
The right response to both is the same: do not pay for synchronous replication on the hot path, accept a bounded one-time over-admission, and alert on failovers.

Clocks: lease expiry and breaker cooldowns are node-local durations and must use a monotonic clock.
The GCRA decision is better made on the store's clock, which the sibling script reads with `TIME`: it "returns the current server time as a two items lists: a Unix timestamp and the amount of microseconds already elapsed in the current second" (Redis `TIME` command docs).
The lab injects a single manual clock for both so that tests are deterministic; do not copy that into production.

### Shedding is a different mechanism with a different status code

Quota enforcement is a contract with a tenant; load shedding is a capacity decision about the whole service.
Mixing them is the usual design error: a tenant under its quota must not get `429` because the fleet is hot, and a shed request must not consume quota.
RFC 6585 Section 4 defines `429` as "the user has sent too many requests in a given amount of time" and notes the spec does not define "how it counts requests", including counts "among a set of servers".
RFC 9110 Section 15.6.4 defines `503` as a temporary overload "which will likely be alleviated after some delay", with an optional `Retry-After`.
`Retry-After` is `HTTP-date / delay-seconds`, where `delay-seconds = 1*DIGIT` (RFC 9110 Section 10.2.3); the lab always emits delay-seconds rounded up and never 0.

`InFlightShedder` is deliberately the smallest thing that shows the ordering: a priority may enter only while `in_flight` is below its share of `capacity` (CRITICAL 100 percent, DEFAULT 80, BACKGROUND 50 in the lab), so under pressure background traffic is refused first and critical traffic last.
Production systems use the same shape with richer signals:

- Stripe runs four limiters: a request rate limiter, a concurrent requests limiter, a fleet usage load shedder that reserves a fraction of the fleet for critical methods ("If our reservation number is 20%, then any non-critical request over their 80% allocation would be rejected with status code 503"), and a worker utilization load shedder with four traffic categories (critical methods, POSTs, GETs, test mode) that sheds and restores slowly to avoid flapping (Stripe blog).
- Google gives every request one of four criticalities (`CRITICAL_PLUS`, `CRITICAL`, `SHEDDABLE_PLUS`, `SHEDDABLE`), propagates it through the RPC stack, and when a customer runs out of global quota a backend task "will only reject requests of a given criticality if it's already rejecting all requests of all lower criticalities" (SRE book, "Handling Overload", "Criticality").
- Kubernetes API Priority and Fairness (stable since v1.29) classifies requests into priority levels and flows, queues excess requests "with the shuffle sharding and fair queuing techniques", drops what a priority level cannot serve or queue with `429 Too Many Requests` (immediately for a `Reject` level; rejection reasons include `queue-full` and `time-out`), and exempts some requests so that "an improperly-configured flow control configuration" cannot totally disable an API server (Kubernetes docs, "API Priority and Fairness", "Exempt requests").

Three more points from primary sources shape the gateway.
Rejection is not free: "it's almost equally expensive to reject a request that requires a simple RAM lookup ... as it is to accept and run that request", and "the backend can become overloaded even though the vast majority of its CPU is spent just rejecting requests", which Google answers with client-side adaptive throttling: each client task keeps `requests` and `accepts` "for the last two minutes of its history", may send until `requests` is `K` times as large as `accepts`, and beyond that rejects new requests locally with a probability that grows with the excess; "We generally prefer the 2x multiplier" (SRE book, "Handling Overload", "Client-Side Throttling").
The lab's local block is the server-side analogue: rejections after the first are a dictionary lookup.
Shedding can fight autoscaling: "load shedding system will reduce the number of requests to keep the CPU load low, and reactive scaling will never receive or get a delayed signal", and fast failures can hide bad latency because "the service's median latency might look pretty amazing even if its successful request latency is terrible" (AWS Builders' Library, "Using load shedding to avoid overload").
And retries multiply load, so the shed response must say when to come back and the client must have a retry budget; the SRE cascading failure chapter's example is "only allow 60 retries per minute in a process" (SRE book, "Addressing Cascading Failures"; see [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]]).

### The wire contract

On success the gateway adds two fields, on rejection it adds them plus `Retry-After`.
The current Internet-Draft is `draft-ietf-httpapi-ratelimit-headers-12` (last updated 2026-11-20, expires 2027-05-24, not an RFC; as of 2026-11).
Its grammar differs from the draft-11 profile used in the sibling lab: `RateLimit-Policy` carries `q` (quota) and `w` (window seconds), `RateLimit` carries `a` (available) and `w` (effective window), and a new `RateLimit-Partition` field exists (draft-12 Sections 2, 3, and 4).

```http
HTTP/1.1 200 OK
RateLimit-Policy: "tenant";q=10;w=1
RateLimit: "tenant";a=7;w=1
```

```http
HTTP/1.1 429 Too Many Requests
Content-Type: application/problem+json
Retry-After: 1
RateLimit-Policy: "tenant";q=1;w=1
RateLimit: "tenant";a=0;w=1
```

The rules the lab follows, all from draft-12: servers may send the fields on any status (Section 5); if both `Retry-After` and `RateLimit` appear, `Retry-After` "SHOULD NOT reference a point in time earlier than the end of the effective window" and a client treats `Retry-After` as taking precedence (Sections 5 and 7); servers are "not required to return RateLimit header fields in every response" (Section 5.1); and clients must not assume a positive `a` guarantees service (Section 3.1.1).
The draft also warns that returning the same reset instant to every client invites a stampede ("there's a high probability that all clients will show up at 18:00:00") and suggests jitter (Section 9.5); the lab returns exact waits and adds no jitter, so a production gateway should jitter the advertised `w` and `Retry-After`.

### Failure mode of the control plane

Quota configuration is data that every request depends on.
On 2025-06-12 a policy change with unintended blank fields was inserted into Google's regional Spanner tables that Service Control reads; "this metadata was replicated globally within seconds", and a code path added on 2025-05-29 for additional quota policy checks, with no feature flag and no error handling for the blank fields, hit a null pointer and put the binaries in a crash loop; "This occurred globally given each regional deployment" (Google Cloud incident report, 2025-06-13).
The red button was ready about 25 minutes in and rolled out within 40 minutes; in `us-central1`, restarting tasks created a herd effect on the Spanner table and, because Service Control "did not have the appropriate randomized exponential backoff", full recovery took up to about 2 hours 40 minutes.
Google's stated remediation is the checklist for any quota gateway: isolate the quota functionality so that it "fails open" if its own check fails, make global data replication "propagated incrementally with sufficient time to validate and detect issues", make all changes to critical binaries "feature flag protected and disabled by default", and "employ randomized exponential backoff".
The lab keeps the first point (a store or timeout failure never crashes admission) and leaves the rest to deployment practice; see [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]] for the retry half.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Lab: store calls for 64 requests, fixed batch 8 | 8 calls (a per-request design makes 64) | `test_lease_batching_replaces_per_request_store_calls`, pytest 9.2.0, CPython 3.14.6, macOS 27.3 arm64 |
| Lab: batches for a hot tenant, `initial_batch=2`, `max_batch=16` | 2, 4, 8, 16, 16, 16 (62 cells, 6 calls) | `test_hot_tenant_batch_doubles_up_to_the_cap`, same run |
| Lab: 3 nodes, 300 requests at one instant, policy 10 per second burst 30 | exactly 30 admitted; after 1 s exactly 10 more | the two `test_three_nodes...` and `test_global_refill...` tests, same run |
| Lab: 20 concurrent misses with batch 8 | 3 store calls | `test_concurrent_misses_share_one_refill`, same run |
| Lab: 100 rejections after a denial | 0 extra store calls | `test_denied_tenant_is_rejected_locally_until_retry_after`, same run |
| Lab: fallback share for burst 30 and 3 nodes | 10 cells at once, then 3.33 per second | `test_fallback_policy_is_one_nth_of_the_rate_and_burst` and `test_store_outage_admits_only_the_local_share`, same run |
| Lab: gateway during outage, 15 requests | 10 x `200`, then 5 x `429` | `test_gateway_outage_serves_a_bounded_burst_then_429`, same run |
| Lab: full file | 25 tests in 0.43 s | `uv run --frozen pytest <test file> -v` from `labs/`, run on 2026-11-28, CPython 3.14.6, macOS 27.3 arm64; wall time of one run including collection, not a benchmark (a previous run by the fact-check took 1.30 s) |
| Store calls per second for one saturated tenant (derived) | at most `R / B + N / TTL`, plus two per node per denial window | arithmetic from the protocol: `R` cells per second leave the store in batches of at most `B`, and each of `N` nodes refills at most once per lease TTL when idle-expiring |
| Cells idle in leases for one tenant (derived) | at most `N * max_batch` | arithmetic: one outstanding lease per node |
| Fallback over-admission if the fleet has `M` nodes and `expected_nodes = N` (derived) | `M / N` times the global rate and burst | arithmetic from `fallback_policy` |
| Envoy rate limit service call timeout | 20 ms default; `0` disables (the `0` sentence is in the 1.40.0 and 1.41.0-dev docs, not in 1.36.0) | Envoy `ratelimit.v3.RateLimit` proto reference, `timeout` (docs 1.36.0, 1.40.0, 1.41.0-dev, as of 2026-11) |
| Envoy rate limit filter stage range | 0 to 10 inclusive, default 0 (1.36.0, 1.40.0, 1.41.0-dev); the `stage` field is marked deprecated only in the 1.41.0-dev docs | same reference, `stage` |
| Redis Cluster hash slots | 16384 (`CRC16(key) mod 16384`) | Redis cluster specification |
| Cloudflare sliding window counter error | 0.003 percent of requests wrongly allowed or rate limited, in an analysis of 400 million requests from 270,000 distinct sources | Cloudflare blog, "Counting things, a lot of different things" |
| Google adaptive throttling | 2 minutes of history, preferred `K = 2` | SRE book, "Handling Overload" |
| Google Service Control incident | began 2025-06-12 about 10:49 PDT; mitigated in most regions in about 2 h; `us-central1` about 2 h 40 min | Google Cloud incident report and mini incident report |
| RateLimit headers draft | `-12`, updated 2026-11-20, expires 2027-05-24 | IETF datatracker (as of 2026-11) |
| Kubernetes API Priority and Fairness | stable since v1.29 | Kubernetes docs |

The lab numbers are logical counts from a deterministic in-process run with an injected clock, so they prove the protocol's arithmetic and not any throughput or latency; no latency or throughput figure was measured for this note.

## Portability

| Dimension | Result | Evidence |
|---|---|---|
| CPython 3.14.6 (workspace interpreter, macOS 27.3 arm64) | 25 passed in 0.43 s | `uv run --frozen pytest ... -v`, run on 2026-11-28 |
| CPython 3.12, 3.13, 3.15, 3.15t | not run | the brief paused the interpreter matrix; the code uses no 3.14-only syntax, but that is a reading, not a run |
| Free-threaded 3.15t | not run, and not safe by construction | `HybridTenantLimiter` assumes one event loop thread; its dictionaries and counters have no locks, so share one instance per loop |
| `asyncio.timeout`, `asyncio.Lock` | used as in the lab | exercised by the 3.14.6 run only |
| Redis server | not run; `fakeredis[lua]` 2.40.0 emulates the script | pinned in `labs/pyproject.toml`; the Lua script and replication semantics against a real Redis or Valkey were not exercised here |
| Redis Cluster | design relies on hash tags | Redis cluster specification; not run |
| Replication and failover | asynchronous by default; acknowledged writes can be lost | Redis replication and `WAIT` docs |
| Starlette 1.10.0, httpx 0.28.1 | pure ASGI middleware, in-process `ASGITransport` | pinned versions, 3.14.6 run |
| Uvicorn, Hypercorn, Granian | not run | the middleware touches only the ASGI `scope`, `receive`, `send` interface |
| HTTP/1.1 | header fields and status codes as in RFC 9110 | RFC 9110 Sections 10.2.3 and 15.6.4 |
| HTTP/2 and HTTP/3 | `Retry-After` and `RateLimit` are ordinary fields; the draft points implementers worried about field size to header compression such as HPACK (QPACK is not mentioned) | draft-12 Section 5.1; not run |
| Envoy docs | 1.36.0 and 1.40.0 release pages and 1.41.0-dev pages, compared | fetched 2026-11-28; 20 ms default, stage range 0-10, and quota based global rate limiting are in the released pages; `local_cluster_rate_limit` and the deprecated `stage` mark are only in 1.41.0-dev; documentation only, no Envoy binary was run |

The honest summary: one interpreter, one operating system, and an emulated Redis were exercised; every other cell is either a source citation or marked not run.

## Worked example

The implementation is [implementation](../labs/src/api_labs/f25_interview_drills_and_design_reviews/multi_tenant_quota_gateway.py) and the test is [test](../labs/tests/f25_interview_drills_and_design_reviews/test_system_design_drill_multi_tenant_global_rate_limiter_and_quota_gateway.py).
It imports `GcraPolicy`, `RedisGcraLimiter`, and `gcra_virtual_scheduling` from the sibling GCRA lab, so the store side is the same Lua script that note proves.

The gateway edge is a pure ASGI middleware; this is its `__call__`, verbatim:

```python
    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        tenant = self._tenant(scope)
        if tenant is None:  # unauthenticated input must never create limiter state
            for message in _problem(401, "Unauthorized", [(b"www-authenticate", b"Bearer")]):
                await send(message)
            return
        klass = self._classify(scope)
        if not self._shedder.try_enter(klass.priority):
            for message in _problem(503, "Overloaded", [(b"retry-after", b"1")]):
                await send(message)
            return
        try:
            policy = self._plans[tenant]
            admission = await self._limiter.admit(tenant, policy, klass.cost)
            headers = ratelimit_headers(policy, admission)
            if not admission.allowed:
                if admission.retry_after_us is not None:
                    wait = str(_seconds(admission.retry_after_us)).encode()
                    headers.append((b"retry-after", wait))
                for message in _problem(429, "Too Many Requests", headers):
                    await send(message)
                return

            async def send_with_headers(message: Message) -> None:
                if message["type"] == "http.response.start":
                    message["headers"] = [*message.get("headers", []), *headers]
                await send(message)

            await self.app(scope, receive, send_with_headers)
        finally:
            self._shedder.leave()
```

Two ordering decisions are visible in it.
Authentication happens before anything else, so `test_unauthenticated_requests_never_touch_the_limiter` can assert zero store calls after 50 requests with guessed keys.
The shedder is entered before `admit` and left in a `finally`, so a shed request spends no quota (`test_a_shed_request_spends_no_quota`) and an exception in the handler, a `429`, or a `200` all release the slot (`test_in_flight_slots_are_released_on_200_429_and_handler_errors`).
The API key is compared by SHA-256 digest through a dictionary, so the process never holds a table of raw keys; the keys in the tests are obviously fake placeholders.

The outage test drives the real Lua script and then pulls the store away with `FakeServer.connected = False`:

```python
@pytest.mark.unit
@pytest.mark.asyncio
async def test_breaker_stops_store_calls_during_an_outage_then_probes_and_recovers() -> None:
    rig = Rig()
    node, authority = rig.node()
    rig.server.connected = False
    await drain([node], "acme", GLOBAL, 20)
    assert len(authority.calls) == 2
    assert node.breaker_open
    rig.clock.advance(NodeConfig().breaker_cooldown_us)
    await drain([node], "acme", GLOBAL, 10)
    assert len(authority.calls) == 3
    rig.server.connected = True
    rig.clock.advance(NodeConfig().breaker_cooldown_us)
    recovered = await node.admit("acme", GLOBAL)
    assert recovered.mode == "leased"
    assert recovered.allowed
    assert not node.breaker_open
```

Captured run (command from `labs/`, CPython 3.14.6 on macOS 27.3 arm64, pytest 9.2.0, run on 2026-11-28).
The first output line is printed by `uv run --frozen python -c "import platform; print(platform.python_version(), platform.platform())"`; the pytest header, the plugin list, and the file prefix `tests/f25_interview_drills_and_design_reviews/test_system_design_drill_multi_tenant_global_rate_limiter_and_quota_gateway.py::` are elided from the pytest output:

```sh
uv run --frozen pytest tests/f25_interview_drills_and_design_reviews/test_system_design_drill_multi_tenant_global_rate_limiter_and_quota_gateway.py -v
```

```text
3.14.6 macOS-27.3-arm64-arm-64bit-Mach-O
test_three_nodes_spend_exactly_the_global_burst PASSED [  4%]
test_global_refill_rate_is_shared_by_all_nodes PASSED [  8%]
test_lease_batching_replaces_per_request_store_calls PASSED [ 12%]
test_hot_tenant_batch_doubles_up_to_the_cap PASSED [ 16%]
test_idle_tenant_batch_halves_after_a_mostly_unused_lease PASSED [ 20%]
test_unused_lease_cells_expire_and_force_a_new_store_call PASSED [ 24%]
test_concurrent_misses_share_one_refill PASSED [ 28%]
test_tenants_have_separate_global_keys_and_budgets PASSED [ 32%]
test_denied_tenant_is_rejected_locally_until_retry_after PASSED [ 36%]
test_cost_above_burst_is_never_retryable_and_never_reaches_the_store PASSED [ 40%]
test_a_costly_request_charges_its_whole_cost_to_the_store PASSED [ 44%]
test_fallback_policy_is_one_nth_of_the_rate_and_burst PASSED [ 48%]
test_store_outage_admits_only_the_local_share PASSED [ 52%]
test_fallback_shares_of_all_nodes_sum_to_the_global_burst PASSED [ 56%]
test_paid_lease_cells_are_still_served_during_an_outage PASSED [ 60%]
test_breaker_stops_store_calls_during_an_outage_then_probes_and_recovers PASSED [ 64%]
test_a_slow_store_times_out_into_the_fallback PASSED [ 68%]
test_shedder_rejects_lower_priorities_first PASSED [ 72%]
test_gateway_advertises_the_policy_and_remaining_quota PASSED [ 76%]
test_gateway_429_rounds_retry_after_up_and_carries_a_problem_body PASSED [ 80%]
test_unauthenticated_requests_never_touch_the_limiter PASSED [ 84%]
test_a_shed_request_spends_no_quota PASSED [ 88%]
test_in_flight_slots_are_released_on_200_429_and_handler_errors PASSED [ 92%]
test_gateway_outage_serves_a_bounded_burst_then_429 PASSED [ 96%]
test_a_hot_tenant_does_not_limit_its_neighbour PASSED [100%]
============================== 25 passed in 0.43s ==============================
```

Predict-the-output walk-through for the central test (3 nodes, burst 30, batch 8, 300 requests round-robin at one instant).
Nodes A, B, and C each take a lease of 8 and spend 24 cells.
Request 25 (node A) asks for 8, is denied with `remaining = 6`, asks again for 6, and is granted.
Nodes B and C ask for 8, are denied with `remaining = 0`, ask for 1, are denied again, and block locally for the 100 ms that one cell takes to refill.
A ends with 8 + 6 = 14 admissions, B and C with 8 each: 30 in total, the burst.
One second later 10 cells have refilled; A takes 8, B's retry for 8 is denied with `remaining = 2` and takes 2, and C is denied: 10 admissions, the rate.

## Pitfalls

> [!warning] The quota check is a control plane that every request depends on
> Trigger: quota policy data is replicated globally and instantly, and the code that interprets it ships without a feature flag or error handling.
> Symptom: on 2025-06-12 a blank-field policy crash-looped Service Control globally, in each regional deployment, and external API requests saw "increased 503 errors" (Google Cloud incident report).
> Fix: isolate the quota path so that its failure falls back to a bounded mode, roll policy changes out region by region behind default-off flags, and use randomized exponential backoff when restarting clients of the store.

> [!warning] Fail-open and fail-closed are both unbounded
> Trigger: the limiter catches a store error and either allows everything or rejects everything.
> Symptom: allow-everything lets one tenant send the whole fleet's capacity to the origin while the store is down; reject-everything makes a limiter outage an API outage for tenants who did nothing wrong.
> Fix: a bounded local share (`fallback_policy`), a timeout shorter than the request deadline, a breaker so the dead store is not paid for on every request, and an alert on `stats.fallback_admits`.
> Stripe fails open and keeps kill switches; Doorman offers pessimistic, optimistic, and safe modes; choose per route class, not globally.

> [!warning] A batch larger than `burst / nodes` starves small tenants
> Trigger: `max_batch * active_nodes` exceeds a tenant's `burst`, for example a tenant with burst 20 on 100 nodes with a batch of 8.
> Symptom: the first few nodes lease the whole bucket and sit on it for a TTL while other nodes get `429` even though the tenant is under its rate.
> Fix: cap the batch for a tenant at about `burst / expected_nodes`, let `_adapt` grow it only for tenants that prove they are hot, and keep the TTL near the time the tenant takes to spend a batch.
> The lab does not enforce this cap per tenant; it is a deployment rule derived from the invariant above.

> [!warning] Shed or unauthenticated requests that spend quota
> Trigger: the quota check runs before authentication or before the shedder.
> Symptom: an attacker with guessed keys creates limiter state (key-cardinality growth) and a hot service punishes tenants for the platform's overload.
> Fix: authenticate, shed, then charge, which is the order of `QuotaGatewayMiddleware`; the draft adds that counting `401` and `403` against a quota lets a client "probe the endpoint to get traffic information of another user" (draft-12 Section 9.2).

> [!warning] Every client returns at the advertised reset
> Trigger: `Retry-After` and `RateLimit` `w` are the exact wait for every client.
> Symptom: a synchronized stampede at the reset instant; the draft's own example is a daily quota resetting at 18:00:00 (draft-12 Section 9.5), and retry amplification across layers is the mechanism behind many overload collapses (AWS Builders' Library).
> Fix: jitter the advertised wait, give clients a retry budget, and keep the `503` shed path cheap.

> [!warning] Reporting the lease balance as the global remaining quota
> Trigger: `RateLimit: "tenant";a=7` is read by a client as "I may send 7 more".
> Symptom: the client stops early on a node with a small lease, or sends 7 requests that land on three different nodes with empty leases and get `429`.
> Fix: treat `a` as a hint, which is all the draft promises (Section 9.3), and document it.

> [!warning] Load shedding that disables autoscaling or flatters latency
> Trigger: shed thresholds sit at the same CPU target as the scaling policy, and shed requests are included in latency metrics.
> Symptom: the fleet never scales because shedding hides the load, and the median latency looks healthy while successful requests are slow (AWS Builders' Library).
> Fix: scale on offered load and shed counts, report latency separately for admitted and shed requests, and test beyond the breaking point.

> [!warning] Unreconciled fallback spend and a rolled-back TAT
> Trigger: an outage, or a Redis failover that loses acknowledged writes (asynchronous replication).
> Symptom: after recovery a tenant gets its fallback spend plus a fresh burst, or a rolled-back TAT grants one extra burst.
> Fix: accept the bound (one burst per event), alert on failovers and breaker opens, and if the excess is unacceptable add a force-charge to the script so fallback spend is collected on recovery.

## Security and robustness

- OWASP API4:2023 Unrestricted Resource Consumption is the risk this system exists to bound: it lists missing or inappropriate "execution timeouts", the number of operations in a single request "(e.g. GraphQL batching)", the "Number of records per page to return in a single request-response", and "third-party service providers' spending limit" (OWASP API Security Top 10 2023, API4).
  Rate limits are one of those limits, not all of them: keep request size, concurrency, and cost limits ([[Multi-Tier-Rate-Limiting-Quotas-Concurrency-Limits-and-Cost-Budgets]]).
- Identity is the key.
  The tenant comes from the authenticated principal, never from a client header such as `X-Tenant-Id`; a client-chosen partition lets a caller spend another tenant's quota or dodge its own.
  Pre-authentication limits (per IP, per prefix) belong at the edge and are a separate layer.
- Unauthenticated input creates no state.
  The lab returns `401` before touching the limiter, so `_states` is bounded by the number of tenants and an attacker cannot grow it.
- A hot tenant must not starve the shared in-flight pool.
  The lab's `InFlightShedder` is priority-aware but not tenant-aware, so a tenant at `DEFAULT` priority can occupy all of the `DEFAULT` share.
  The production fix is per-tenant concurrency limits (Stripe's concurrent requests limiter) or fair queuing across tenants with shuffle sharding, as in Kubernetes API Priority and Fairness.
- Information disclosure.
  Advertising `RateLimit` values reveals plan sizes and, per the draft, "should not disclose to untrusted parties operational capacity information that can be used to saturate its infrastructural resources" (draft-12 Section 9.2); return the fields only to authenticated tenants and consider omitting `a` far from exhaustion.
- Throttling does not stop requests arriving.
  "This specification does not prevent clients from making requests" (draft-12 Section 9.1), so the gateway still needs a cheap rejection path, connection limits, and an upstream shield (CDN or WAF).
- Redis is a trust boundary.
  Use authentication and TLS to the store, give the gateway an ACL limited to its key prefix and the script, and size timeouts so that a stuck store cannot hold request tasks.
  The Lyft service documents TLS (`REDIS_TLS`, `REDIS_TLS_CACERT`, client certificate and key) and `REDIS_AUTH` set to `password` or `username:password` for its Redis clients (envoyproxy/ratelimit README).
- Roll limiters out dark.
  Both Stripe ("Dark launch each rate limiter to watch the traffic they would block") and Lyft's service (`shadow_mode`: "whatever the outcome of the evaluation of the rule, the end-result will always be \"OK\"") treat enforcement as something you enable after watching what it would block.
- Fail fast on bad configuration.
  A plan table with a zero rate or a negative burst must fail validation at load time (`GcraPolicy.__post_init__` already rejects them) and the previous good table must stay in force.

## The principal's view

The decision a staff-plus engineer makes is where the limit is allowed to be wrong.
Exact global enforcement per request buys accuracy at the price of a dependency on the hot path; local shares buy independence at the price of skew; leases buy a middle that can be reasoned about.
Pick leases when the fleet is large, the tenants are skewed, and a bounded error is acceptable, and write the bound into the design document: under-admission at most `nodes * max_batch` cells per tenant, over-admission only through the fallback and one burst per store failover.

Make the failure mode a product decision per route class.
Reads that an origin can absorb can fall back generously; money-moving routes should fall back tightly or fail closed with a clear `503`; a billing quota that must never be exceeded is not a rate limiter problem and belongs in a durable ledger with idempotent debits.

Organizationally, the gateway team owns the mechanism and the tenant plans are data owned by the product teams, which is exactly why the Google incident matters: the configuration pipeline needs the same staged rollout, validation, and rollback as code.
Shadow mode first, then enforce for a canary tenant set, then everyone, with a per-limiter kill switch.

Choose something else when:

- the fleet is small or a single process owns the traffic: a local token bucket (see [[Rate-Limiting-Algorithms-Token-Bucket-Leaky-Bucket-and-Sliding-Window]]);
- the platform is Envoy-based and per-request exactness with descriptor matching matters more than a network hop: the global rate limit filter and a rate limit service ([[External-Authorization-Ext-Authz-and-Global-Rate-Limit-Filters]]), with a local token bucket in front to absorb bursts;
- the unit is tokens consumed over a stream, not requests ([[Token-Aware-Rate-Limiting-Pre-Flight-Reservation-and-Post-Stream-Reconciliation]]);
- capacity, not contract, is the constraint: adaptive concurrency limits and shedding ([[Adaptive-Concurrency-Limits-Littles-Law-Vegas-and-Gradient2]]).

Multi-region is the natural extension and the lab does not implement it.
Doorman's answer is a tree: leases flow from a root through regional servers to clients, the root being "three jobs in different zones" with master election, and an offline cluster's capacity expires with its leases (Doorman design doc).
Because `CellAuthority` is a protocol with one method, a regional allocator that itself leases from a global one can implement it; that is a design extension, not something tested here.

## Interview questions

> [!question] L5: A tenant is over its quota and the fleet is also running hot; which status code does each condition get, and why does the distinction matter?
>
> > [!success]- Answer
> > Over quota is `429 Too Many Requests` with `Retry-After` (RFC 6585 Section 4), because this tenant sent too many requests in a given time.
> > Fleet overload is `503 Service Unavailable` with an optional `Retry-After` (RFC 9110 Section 15.6.4), because the service cannot take the request regardless of who sent it.
> > Clients and SDKs treat them differently: `429` means slow this tenant down, `503` means back off everywhere and stop retrying aggressively.
> > A shed request must also not spend quota, which is why the shedder runs before the limiter.
> >
> > Follow-up: which of the two should a tenant's dashboards count against its own error budget?

> [!question] L5: Predict the output: policy 10 per second, burst 30, three gateway nodes with a lease batch of 8, 300 requests round-robin at one instant, then the clock advances 1 s and another 300 requests arrive.
>
> > [!success]- Answer
> > The first wave admits exactly 30 requests and the second exactly 10.
> > Each node leases 8 cells for 24 in total; node A then takes the remaining 6 after a denied ask for 8 and an ask for `remaining`.
> > Nodes B and C are denied and block locally, so they cost the store two calls each, not one per request.
> > After 1 s the global bucket has refilled 10 cells: A takes 8, B takes the last 2, C is denied.
> > `test_three_nodes_spend_exactly_the_global_burst` and `test_global_refill_rate_is_shared_by_all_nodes` assert 30 and 10.
> >
> > Follow-up: what number would the first wave show if the second store call after a denial were removed?

> [!question] L5: Why does the gateway compare a digest of the API key and return `401` before the limiter runs?
>
> > [!success]- Answer
> > The limiter keeps state per tenant, so any identifier an unauthenticated caller controls becomes a way to grow that state and to burn the store's capacity.
> > Resolving the tenant first bounds the limiter's key space by the number of real tenants.
> > Hashing the key means the process holds digests, not raw credentials.
> > The test sends 50 requests with guessed keys and asserts zero store calls.
> >
> > Follow-up: where would you limit unauthenticated traffic instead?

> [!question] L6: Debug this API: a gateway wraps the Redis call in `try/except Exception: return True`, and after a 90-second Redis failover the origin database saturates and a tenant with a 100 requests per second plan sent 4,000 per second; what went wrong and what do you change?
>
> > [!success]- Answer
> > The catch-all fails open without a bound, so while the store was unreachable every tenant had an unlimited quota.
> > It also paid a full timeout on every request, adding latency exactly when the system was stressed, because there was no breaker.
> > Change it to a bounded fallback: a local GCRA at `rate / expected_nodes`, a store timeout near 20 ms, a breaker that stops calling a dead store and sends one probe per cooldown, and an alert on fallback admissions.
> > In the lab the same outage admits 10 of 100 attempts per node and 30 across three nodes (`test_store_outage_admits_only_the_local_share`).
> > Choose fail-closed for routes where the origin has no other protection.
> >
> > Follow-up: how does the fallback behave if the fleet autoscaled from 3 to 6 nodes and `expected_nodes` was not updated?

> [!question] L6: Why take a per-tenant lock around the refill, and what breaks without it?
>
> > [!success]- Answer
> > Without it every request that finds the lease empty calls the store, so a burst of 20 concurrent requests makes 20 calls and charges 20 batches.
> > The tenant is then over-charged globally, which is under-admission for everyone else, and the store sees a thundering herd from one node.
> > With single flight the first task refills and the others recheck the lease after the lock is released; the lab makes 3 calls for 20 concurrent requests with a batch of 8, and the number without the lock was not measured.
> > The test simulates a network round trip with `asyncio.sleep(0)` in the authority, because an in-process fake would not interleave.
> >
> > Follow-up: what is the cost of one lock per tenant instead of one per node?

> [!question] L6: How do you size the lease batch and TTL, and what do you give up at each extreme?
>
> > [!success]- Answer
> > Store calls for a saturated tenant are at most `R / B + N / TTL`, so a larger batch `B` cuts store load, and a longer TTL cuts idle refills.
> > The price is idle cells: up to `N * B` cells sit in leases at any time, which can exceed a small tenant's burst and starve other nodes.
> > Cap the batch near `burst / nodes`, double it only for tenants that exhaust leases in under half a TTL, and halve it when more than half a lease expires unused, as `_adapt` does.
> > Keep the TTL a small multiple of the store round trip and well under the time a plan change should take to be honored.
> >
> > Follow-up: what changes if tenants have a burst of 1?

> [!question] L6: Why not just give each of N nodes `rate / N` and skip the store entirely?
>
> > [!success]- Answer
> > It is exact only when the load balancer spreads each tenant evenly and N is right, and neither holds: connection reuse, keep-alive, and consistent hashing skew a tenant to a few nodes, and autoscaling changes N.
> > Envoy's `local_cluster_rate_limit` reads live membership and still notes the aggregate burst can be one request per member.
> > A tenant with a rate of 5 per second on 20 nodes gets a quarter of a request per second per node, which is not representable as a whole-request bucket.
> > Leases move unused share to the nodes that need it, at the cost of a store call per batch.
> > The lab uses the equal split only as the outage fallback, where skew is the acceptable price.
> >
> > Follow-up: how would you combine the two so that a store outage degrades toward the equal split gradually?

> [!question] L7+: Design the multi-region version for a tenant with a global limit of 10,000 requests per second across three regions; what is guaranteed during a cross-region partition?
>
> > [!success]- Answer
> > Use a hierarchy as Doorman does: a global allocator hands region-level leases, and each region's allocator hands node-level leases, so the cross-region round trip is paid once per region lease and not once per node batch.
> > During a partition a region keeps spending the lease it holds until it expires, then falls back to a static regional share such as one third of the rate.
> > The guarantee is a bound, not exactness: total admission is at most the sum of outstanding leases plus the fallback shares, and the only unbounded term is a wrong region count.
> > Rebalance shares by observed demand rather than splitting evenly, and set lease TTLs longer than the cross-region round trip and shorter than the incident response time.
> > None of this hierarchy is implemented in the lab; `CellAuthority` is the seam where a regional allocator would plug in.
> >
> > Follow-up: which tenants would you make fail-closed during the partition?

> [!question] L7+: What does the 2025-06-12 Google Service Control incident teach about designing a quota gateway?
>
> > [!success]- Answer
> > The quota path runs on every request, so its configuration and code are as critical as the data plane.
> > A policy with blank fields replicated globally within seconds and hit an unguarded code path that had never run during the regional rollout, so a configuration change became a global outage.
> > Lessons in the report: feature-flag new quota checks and default them off, validate and stage configuration instead of instant global propagation, isolate the check so it fails open or to a bounded mode, and use randomized exponential backoff so restarting tasks do not stampede the policy store.
> > In this design that maps to a plan table validated at load time, a node that keeps the last good table, a bounded fallback, and jittered refills.
> >
> > Follow-up: what is the argument for failing open on quota in this case, and what is the argument against?

> [!question] L7+: A product team wants "a monthly quota of 1,000,000 calls, never exceeded" on the same gateway; do you extend the limiter?
>
> > [!success]- Answer
> > No, not as designed.
> > The limiter is built to be wrong in a bounded direction: leases expire unspent, fallback admits a share, and a Redis failover can roll a counter back by one burst.
> > A never-exceeded monthly entitlement needs durable, idempotent debits in a ledger, with the limiter in front as a cheap pre-check that may over-reject near the edge.
> > Give the limiter a conservative soft threshold and let the ledger be the source of truth for billing and hard cutoffs.
> >
> > Follow-up: how do you reconcile the limiter's view with the ledger at month end?

> [!question] L7+: Under overload the in-flight shedder lets one noisy tenant fill the `DEFAULT` share; how do you make shedding fair across tenants?
>
> > [!success]- Answer
> > Add a per-tenant concurrency cap (Stripe's concurrent requests limiter) so no tenant can hold more than its share, and shed by tenant weight before shedding by priority.
> > For queued systems use fair queuing with shuffle sharding as Kubernetes API Priority and Fairness does: each flow hashes to a small hand of queues, so a noisy flow collides with a quiet one only with low probability, and a priority level can borrow unused capacity.
> > Google's per-customer limits do the same by provisioning and rejecting per customer so that "the service only delivers error responses to misbehaving customers".
> > Keep rejection cheap, because rejection still consumes resources.
> >
> > Follow-up: what signal would you shed on, in-flight count, queueing delay, or CPU, and what does each get wrong?

## Related

Prerequisites: [[System-Design-Drill-Ledger-and-Payment-Processing-API-with-Idempotency-and-Webhooks]]

Next: [[System-Design-Drill-High-Fan-Out-Webhook-and-Event-Delivery-Platform]]

See also: [[API-Fundamentals]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/17-Concurrency-in-Web-Services-and-Coding]]

More: [[GCRA-Generic-Cell-Rate-Algorithm-and-Atomic-Redis-Valkey-Lua-Limiters]], [[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]], [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]], [[Multi-Tier-Rate-Limiting-Quotas-Concurrency-Limits-and-Cost-Budgets]], [[Rate-Limiting-Algorithms-Token-Bucket-Leaky-Bucket-and-Sliding-Window]], [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]], [[Circuit-Breakers-State-Machines-Half-Open-Probing-and-When-Not-to-Use-Them]], [[External-Authorization-Ext-Authz-and-Global-Rate-Limit-Filters]], [[Token-Aware-Rate-Limiting-Pre-Flight-Reservation-and-Post-Stream-Reconciliation]], [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]], [[The-Staff-Principal-and-Distinguished-API-Engineering-Bar]]

- Lab: `labs/tests/f25_interview_drills_and_design_reviews/test_system_design_drill_multi_tenant_global_rate_limiter_and_quota_gateway.py`

## Further reading

- RFC 6585 Section 4, `429 Too Many Requests`: the status code for quota rejection, and its note that how requests are counted, even across servers, is out of scope.
- RFC 9110 Sections 10.2.3 and 15.6.4: `Retry-After` grammar and `503 Service Unavailable` semantics.
- `draft-ietf-httpapi-ratelimit-headers-12`: the `RateLimit-Policy` and `RateLimit` fields, server and client behavior, and the security considerations quoted above.
- Doorman design document (YouTube): leased capacity, safe capacity, and the server tree; the closest published ancestor of this design.
- Google SRE book, "Handling Overload" and "Addressing Cascading Failures": per-customer limits, adaptive throttling, criticality, and retry budgets.
- Google Cloud incident report of 2025-06-12 (Service Control): a primary postmortem of a quota policy path failing globally.
- Stripe, "Scaling your API with rate limiters": four limiter types, fail-open implementation, kill switches, and dark launches.
- Cloudflare, "Counting things, a lot of different things": a sliding window counter with asynchronous increments and a measured error.
- AWS Builders' Library, "Using load shedding to avoid overload": goodput versus throughput and the side effects of shedding.
- Envoy documentation: "Global rate limiting", the HTTP rate limit filter, the local rate limit filter, and the `ratelimit.v3.RateLimit` proto reference.
- `envoyproxy/ratelimit` README: the reference rate limit service with a Redis backend, local cache, and `shadow_mode`.
- Kubernetes, "API Priority and Fairness": fair queuing, shuffle sharding, and exempt priority levels for multi-tenant admission.
- Redis documentation: replication, `WAIT`, Eval scripts, `TIME`, and the Cluster specification for hash tags.
- OWASP API Security Top 10 2023, API4: Unrestricted Resource Consumption.
