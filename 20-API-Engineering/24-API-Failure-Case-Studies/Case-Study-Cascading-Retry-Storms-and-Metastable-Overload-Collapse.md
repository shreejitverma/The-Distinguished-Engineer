---
type: case-study
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://sigops.org/s/conferences/hotos/2021/papers/hotos21-s11-bronson.pdf"
  - "https://www.usenix.org/system/files/osdi22-huang-lexiang.pdf"
  - "https://sre.google/sre-book/addressing-cascading-failures/"
  - "https://sre.google/sre-book/handling-overload/"
  - "https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/"
  - "https://aws.amazon.com/builders-library/using-load-shedding-to-avoid-overload/"
  - "https://brooker.co.za/blog/2022/02/28/retries.html"
  - "https://raw.githubusercontent.com/grpc/proposal/master/A6-client-retries.md"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc8289.html"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://aws.amazon.com/message/65648/"
  - "https://aws.amazon.com/message/5467D2/"
  - "https://aws.amazon.com/message/12721/"
  - "https://status.cloud.google.com/incident/compute/19008"
---

# Case Study: Cascading Retry Storms and Metastable Failure After a Transient Database Stall (AWS and Google SRE Overload Analyses)

> [!summary] Claim
> A two-second database stall is survivable, but clients that retry every timed-out call can turn it into an outage that lasts after the database is healthy, because the retries keep the offered load above capacity and a FIFO queue spends all its capacity on answers nobody is waiting for.

Part of [API Failure Case Studies](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: a trigger (a stall, a cache flush, a deploy) builds a backlog, requests wait longer than the client timeout, every timeout becomes a retry, and the work amplification keeps load above capacity so the backlog never drains (HotOS 2021 Section 2.1).
- Contract rule: retries are a budgeted resource, not a default; cap them per client with a token bucket or ratio, retry at one layer only, and let the server drop work whose deadline has passed and serve the newest request first.
- Trap: the failure is blamed on the trigger, but the root cause is the sustaining loop, so fixing the database, adding jitter, or adding a deadline check to a FIFO queue leaves the loop intact (measured below: `ok%` for users arriving 8 s after the stall ends stays at `0.0` and `2.4`).
- Portability fact: the loop needs no particular server or protocol; it needs only a client timeout shorter than the queueing delay, a retry policy, and a server that cannot tell the client has left (Uvicorn 0.54.0 only flags the disconnect; it does not cancel the app).
- When not to use these fixes: a per-client retry budget is wrong for a large fleet of small, short-lived, or sporadic clients that cannot each estimate the failure rate, and LIFO is wrong where responses must preserve per-connection order, as in HTTP/1.1 pipelining.

## Mental model

```mermaid
stateDiagram-v2
    [*] --> Stable
    Stable --> Vulnerable: load rises above<br/>capacity / (1 + retries)
    Vulnerable --> Stable: load falls<br/>below the threshold
    Vulnerable --> Metastable: trigger builds a backlog<br/>(stall, cache flush, deploy)
    Metastable --> Metastable: timeouts become retries<br/>and the queue holds only stale work
    Metastable --> Stable: shed load, cut retries,<br/>or reboot (a strong push)
```

In the stable state the service can absorb a trigger and drain its backlog, because even with retries the offered load stays under capacity.
Raising load (or raising retries per request) crosses a threshold into the vulnerable state, which looks healthy and is often chosen on purpose because it is more efficient (HotOS 2021 Section 1).
A trigger such as a two-second database stall then builds a backlog, queueing delay passes the client timeout, and each timeout sends another attempt, so the arrow from `Metastable` to itself is the whole outage: the system stays there with the trigger gone until something removes the amplification.
The only arrows back to `Stable` are corrective pushes that cut the offered load or the work done per request, which is why recovery usually needs an operator.

## How it works

### Trigger versus sustaining effect

Bronson et al. define a metastable failure as one where a trigger moves an open system into a bad state that persists after the trigger is removed, because a sustaining effect, often work amplification, keeps goodput unusably low (HotOS 2021 Section 1).
They call the sustaining loop, not the trigger, the root cause, since many triggers lead to the same state (HotOS 2021 Section 3, "Trigger vs. Root Cause").
Huang et al. formalize this: let `Lsys(t)` be offered load and `Csys(t)` capacity; a sustaining effect is a feedback loop that keeps `Lsys(t) >= Csys(t)` after the trigger is gone (OSDI 2022 Section 3.3, Definition 3).
Their workload-amplification factor is `alpha_L(t) = Lsys(t) / Lorg(t)` (OSDI 2022 Section 3.3, Definition 4), and the retry policy is by far the most common sustaining effect in their study (OSDI 2022 Section 2.2).
Failures that end when the trigger ends, such as a plain denial of service, are not metastable (HotOS 2021 Section 1).

### The loop in one queue

The lab models the HotOS web-application-and-database example (HotOS 2021 Section 2.1) with `servers` workers, a fixed `service_time`, and a client timeout `T`.
With `mu = servers / service_time` attempts per second of capacity, a FIFO queue of depth `Q` makes the newest arrival wait about `Q / mu` before service, so it succeeds only if `Q / mu + service_time < T`.
That makes `Q* = mu * (T - service_time)` a cliff: with `mu = 1000`, `T = 1.0`, and `service_time = 0.020`, `Q* = 980` attempts (derived from the model, not measured separately).
Below the cliff every answer arrives in time and the queue drains; above it every answer is late, each client has already abandoned the attempt and sent another, and the server has spent a full service time on a response nobody reads.
The Builders' Library states the same point: when a client times out, "all the progress that the server made so far on that request goes to waste", and an overload "creates its own feedback loop that results in overload as a steady state" (Amazon Builders' Library, "Using load shedding to avoid overload").

Each abandoned attempt becomes up to `N` more.
If every attempt fails, a user request sends `1 + N` attempts, so the steady-state offered load is `lambda * (1 + N)` for organic rate `lambda`.
The service is stable only while `lambda * (1 + N) <= mu`, so the vulnerable threshold is `mu / (1 + N)`.
For the lab, `N = 2` gives `1000 / 3 = 333.3` requests per second; for the HotOS example, `N = 1` and `300 QPS` give `150 QPS`, which matches the paper's stable range in its Figure 2 discussion (HotOS 2021 Section 2.1).
The lab confirms the boundary by sweeping the rate at a 2-second stall: 300 recovers and 340 never does (output in "Numbers and limits").

### What the client and server see on the wire

A client timeout produces no HTTP status code at all.
The client abandons the connection or, on HTTP/2, the stream, and the server sees only a closed transport at some later time.
Uvicorn 0.54.0 `connection_lost` sets `cycle.disconnected = True` when the response is not yet complete and sets `cycle.message_event` to wake the pending `receive`; it does not cancel the application task (uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, `connection_lost`).
Starlette 1.10.0 surfaces the abandonment only if the handler asks: `Request.is_disconnected` polls for `http.disconnect`, and `Request.stream` raises `ClientDisconnect` (starlette 1.10.0 starlette/requests.py, `Request.is_disconnected` and `Request.stream`).
A handler that does not check keeps its database work running to completion, which is the wasted work the loop feeds on.

When the server does reject, the useful responses are `503 Service Unavailable`, meaning "temporary overload or scheduled maintenance", optionally with `Retry-After` giving a delay in seconds or an HTTP-date (RFC 9110 Section 15.6.4 and Section 10.2.3), and `429 Too Many Requests` for a client over its rate, which `MUST NOT` be stored by a cache (RFC 6585 Section 4).
RFC 9110 adds that a server is not required to send `503` when overloaded and may simply refuse the connection (RFC 9110 Section 15.6.4).

```http
HTTP/1.1 503 Service Unavailable
Retry-After: 2
Content-Length: 0
```

Uvicorn's `--limit-concurrency` answer is smaller than that: status `503`, `content-type`, `content-length: 19`, `connection: close`, body `Service Unavailable`, and no `Retry-After` (uvicorn 0.54.0 uvicorn/protocols/http/flow_control.py, `service_unavailable`; selected in `h11_impl.py` when `len(self.connections)` or `len(self.tasks)` reaches `limit_concurrency`).

### Retries multiply across layers

Retries at several layers multiply.
The Builders' Library works the example: a five-deep call stack with three retries at each layer sends 243 times the load to the database that is already failing; the article counts this as three tries per layer ("first three tries, then nine tries"), so 3 to the fifth (Amazon Builders' Library, "Timeouts, retries, and backoff with jitter").
Google's SRE book gives the same arithmetic with three retries (four attempts) at the backend, frontend, and JavaScript layers, so one user action makes 64 database attempts (4 to the third) (Google SRE book, Chapter 22, "Retries" under "Preventing Server Overload").
The lab uses one retrying layer (three attempts) so the amplification is a clean `3.00`; stack layers and the factor is the product of attempts per layer.
Proxy and application retries stack the same way; see [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]].

### Why the usual repairs fail

- Exponential backoff with jitter spreads attempts in time but does not reduce how many are sent.
  AWS adds jitter because failures from overload correlate (Amazon Builders' Library, "Timeouts, retries, and backoff with jitter"); correlation is not the cause here.
  The lab's `retry_x2_jitter` row is identical to the naive row on goodput: `0.0` after the trigger.
- Dropping expired work in FIFO order saves the server the cost of the stale attempts but keeps the order wrong.
  The attempt at the head of a FIFO queue is the oldest one that has not yet expired, so it finishes `service_time` after being picked and is usually past its deadline.
  The lab's `retry_x2 / fifo_ttl` row wastes 1040.4 server-seconds against 1840.7 for plain FIFO, yet still ends at `2.4%` success after the trigger.
- Serving the newest request first fixes the order.
  The server dequeues attempts whose clients are still waiting, and the stale tail either expires or waits at the bottom of the queue.
  Google's chapter names this change: moving from FIFO to LIFO or CoDel "can reduce load by removing requests that are unlikely to be worth processing" (Google SRE book, Chapter 22, "Load Shedding and Graceful Degradation").
  The Builders' Library adds the protocol caveat: HTTP/1.1 pipelining does not support a LIFO queue on one connection, while HTTP/2 generally does (Amazon Builders' Library, "Using load shedding to avoid overload").
- A bounded queue converts waiting into fast failure, which is the Builders' Library "spillover" configuration, as opposed to a load balancer surge queue where the server cannot tell how long a request waited (Amazon Builders' Library, "Using load shedding to avoid overload").
  The lab model charges nothing for a rejection; Google warns that when rejecting costs about as much as serving, a backend can burn most of its CPU rejecting (Google SRE book, Chapter 21, "Client-Side Throttling").
- A retry budget removes the amplification at its source, on the client.

### The budgets, precisely

Brooker's adaptive-retry bucket: a success drops part of a token into a bounded bucket, a failure retries only while a whole token is available, for example `0.1` of a token per success and `1` per retry (Brooker, "Fixing retries with token buckets and circuit breakers", 2022).
The Builders' Library says AWS added this token-bucket throttling to its SDK in 2016, and prefers it to a circuit breaker because breakers add modal behavior and recovery time (Amazon Builders' Library, "Timeouts, retries, and backoff with jitter").
Per-client estimates have a known flaw: with many small clients, a bucket that starts full barely depletes and behaves like plain retries, while a per-client breaker trips too early (Brooker, same post).

The gRPC rule is explicit (gRPC proposal A6, "Throttling Retry Attempts and Hedged RPCs"): per server name a client keeps `token_count`, initially `maxTokens`; each failed RPC decrements it by 1 and each success increments it by `tokenRatio`; when `token_count <= maxTokens / 2` retries and hedges are refused.
`maxTokens` must be an integer in `(0, 1000]` and `tokenRatio` greater than 0 with decimals past 3 ignored.
Only failures that are retryable or non-fatal, or that carry a do-not-retry pushback, count as failures, so malformed requests do not drain the budget.
`maxAttempts` values above 5 are treated as 5 (gRPC proposal A6, "Validation of retryPolicy").

Google's numbers are a per-request cap of three attempts and a per-client retry ratio below 10%; in the worst case the per-request cap alone still allows growth to just under 3X, and layering the ratio on top cuts that to 1.1x (Google SRE book, Chapter 21, "Deciding to Retry").
Adaptive throttling is the complementary client technique: each client tracks `requests` and `accepts` over the last two minutes and starts rejecting locally once `requests` is `K` times `accepts`, with `K = 2` preferred (Google SRE book, Chapter 21, "Client-Side Throttling").
The chapter's equation, an image on the page that was read directly, gives the client request rejection probability as `max(0, (requests - K * accepts) / (requests + 1))` (Google SRE book, Chapter 21, "Client-Side Throttling").
The lab does not implement this formula; its gates are the token bucket and the gRPC throttle.

### Recovering once you are in it

Leaving a metastable state needs a strong corrective push such as rebooting or sharply reducing load, and shedding load can itself disrupt users (HotOS 2021 Section 1).
In HotOS's example the system recovers only if load falls below 150 QPS or retries are limited to under 20 QPS (HotOS 2021 Section 2.1).
Load shedding was the most used mitigation, in over half of the 22 incidents the OSDI paper studies, but without understanding the loop it is hard to know how much to shed (OSDI 2022 Section 3.6).
Google's SRE book says the same for retries: you must either fix the retry behavior, which usually needs a code push, reduce load significantly, or cut requests off entirely (Google SRE book, Chapter 22, "Retries").
The practical lesson is to build the kill switch before the incident: a runtime flag that lowers `max_retries` to zero fleet-wide; see [[Feature-Flags-Dynamic-Configuration-and-Safe-Kill-Switches-in-APIs]].

## Numbers and limits

Measured rows use the lab on CPython 3.14.6 on macOS 27.3 (Darwin 27.3.0, arm64), run as shown under "Worked example"; sourced rows cite the paper or specification.

| Quantity | Value | Source |
| --- | --- | --- |
| Lab capacity `mu` | 1000 attempts/s (20 workers x 20 ms) | `Workload` defaults, `retry_storm.py` |
| Lab organic load `lambda` | 600/s, 60% utilization before retries | `Workload` defaults |
| Lab trigger | database stall 10.0 s to 12.0 s, client timeout 1.0 s | `Workload` defaults |
| Stability threshold with `N` retries | `mu / (1 + N)` = 333.3/s for `N = 2` | derived; sweep below |
| FIFO cliff depth `Q*` | `mu * (T - service_time)` = 980 attempts | derived, not separately measured |
| Naive retries, amplification after trigger | 3.00 attempts per user | measured, `retry_x2 / fifo` |
| Naive retries, success after trigger (t >= 20 s) | 0.0% | measured |
| Naive retries, server time wasted vs useful | 1840.7 s vs 119.8 s | measured |
| Naive retries, peak queue depth | 40,434 attempts | measured |
| Control without retries, success after trigger | 100.0%, recovers from 13 s | measured, `no_retry / fifo` |
| Bucket and gRPC budgets, amplification in [10 s, 13 s) | 1.10 and 1.04 (naive: 3.00) | measured |
| HotOS example | database 300 QPS, load 280 QPS, 10 s outage, 1 s timeout, retries double load to 560 QPS | HotOS 2021 Section 2.1 |
| HotOS stable and recovery bounds | stable below 150 QPS; recover below 150 QPS or with retries under 20 QPS | HotOS 2021 Section 2.1 |
| Look-aside cache vulnerability | 90% hit rate gives 3,000 QPS; losing the cache is a 10x query amplification | HotOS 2021 Section 2.2 |
| Prevalence | 22 metastable failures from 11 organizations; the text names 11 sustained by retries and calls it more than 50%, and Table 1 also marks AWS4 as retry | OSDI 2022 abstract, Section 2.2, and Table 1 |
| Outage durations | 1.5 to 73.53 hours; 4 to 10 hours most common (35% of those reporting) | OSDI 2022 Table 1 discussion |
| AWS share | at least 4 of 15 major AWS outages in a decade were metastable | OSDI 2022 abstract |
| Layered retries | 243x (3 retries, 5 layers); 64x (3 retries, 3 layers) | Builders' Library; Google SRE book, Chapter 22 |
| Google retry limits | 3 attempts per request, retry ratio under 10%, worst-case growth 3X to 1.1x | Google SRE book, Chapter 21 |
| gRPC throttling | `maxTokens` in (0, 1000], threshold `maxTokens / 2`, `maxAttempts` clamped to 5 | gRPC proposal A6 |
| Adaptive throttling multiplier | `K = 2` preferred; `K = 1.1` is more aggressive | Google SRE book, Chapter 21 |
| Timeout selection | choose a false-timeout rate such as 0.1% and use the downstream p99.9 | Builders' Library, "Timeouts, retries, and backoff with jitter" |

Captured sweep: success percentage for users arriving 8 s or more after the stall ends, for naive `retry_x2 / fifo`, by organic rate (rows) and stall length (columns), same machine and interpreter:

```text
rate  stall=0.5s 1s 2s 4s -> ok% after (naive x2, fifo)
 200   100.0 100.0 100.0 100.0
 300   100.0 100.0 100.0  80.9
 333   100.0 100.0  76.1   0.0
 340   100.0 100.0   0.0   0.0
 400   100.0 100.0   0.0   0.0
 600   100.0 100.0   0.0   0.0
```

The 1-second column never fails: a stall no longer than the client timeout does not push a backlog past the cliff.
The `333` row at 2 seconds and the `300` row at 4 seconds are partial values in a window that is still transitioning, not a stable result; only the extremes are asserted by tests.
The model uses fixed service times, deterministic arrivals, immediate retry on timeout, and free rejection, so the thresholds hold for these parameters only.

## Portability

| Leg | Result | Evidence |
| --- | --- | --- |
| CPython 3.14.6 (workspace) | 44 passed | `uv run --frozen --offline pytest ... -q` run here on Darwin 27.3.0 |
| CPython 3.12, 3.13, 3.15, 3.15t free-threaded | not run: lab checks paused (2026-11-11) | the lab imports only `heapq`, `random`, `math`, `collections`, and `dataclasses` and runs no threads |
| Debian Trixie and Alpine musl containers | not run: lab checks paused (2026-11-11) | no platform calls in the lab |
| Uvicorn 0.54.0 | client abandonment sets `cycle.disconnected`, app task not cancelled; `--limit-concurrency` sends a bare `503` with `connection: close` and no `Retry-After` | read in the installed package: `h11_impl.py` `connection_lost`, `flow_control.py` `service_unavailable` |
| Starlette 1.10.0 | handlers learn of abandonment only via `Request.is_disconnected` or `ClientDisconnect` from `Request.stream` | starlette/requests.py as installed |
| Hypercorn, Granian | not read or run for this note, and no claim is made about them | see [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]] for their shedding behavior |
| HTTP/1.1 | pipelining on one connection does not support a LIFO queue | Amazon Builders' Library, "Using load shedding to avoid overload" |
| HTTP/2 | per-stream LIFO is possible because streams complete independently | Amazon Builders' Library, same article |
| HTTP/3 over QUIC | not examined; no claim is made, and nothing in the loop depends on the transport | n/a |
| gRPC | retry throttling is a client service-config feature, per server name | gRPC proposal A6 |

The lab is single-threaded virtual time and does not depend on the event loop or any server.

## Worked example

[implementation](../labs/src/api_labs/f24_api_failure_case_studies/retry_storm.py) and [test](../labs/tests/f24_api_failure_case_studies/test_case_study_cascading_retry_storms_and_metastable_overload_collapse.py).

The module is a deterministic discrete-event simulation: a heap of timestamped events (`_ARRIVE`, `_SEND`, `_DONE`, `_TIMEOUT`), one queue, and a pool of workers.
Open-loop users arrive at a fixed rate and are spread over 20 client objects, each with its own retry gate.
An attempt that is not answered within `client_timeout` is abandoned; the server keeps working on it unless `drop_expired` is set.
The only randomness is backoff jitter, drawn from `random.Random(seed)`.

The two retry gates and the stall model, simplified excerpt:

```python
class RetryTokenBucket:
    def __init__(self, capacity: float = 10.0, success_deposit: float = 0.1,
                 retry_cost: float = 1.0) -> None:
        self.capacity, self.success_deposit, self.retry_cost = capacity, success_deposit, retry_cost
        self.tokens = capacity

    def on_success(self) -> None:
        self.tokens = min(self.capacity, self.tokens + self.success_deposit)

    def allow_retry(self) -> bool:
        if self.tokens < self.retry_cost:
            return False
        self.tokens -= self.retry_cost
        return True


class GrpcRetryThrottle:
    def on_success(self) -> None:
        self.token_count = min(float(self.max_tokens), self.token_count + self.token_ratio)

    def on_failure(self) -> None:
        self.token_count = max(0.0, self.token_count - 1.0)

    def allow_retry(self) -> bool:
        return self.token_count > self.max_tokens / 2.0


# Workload.finish_time: a query that touches the stall cannot finish before it ends
stalled = self.stall_start < self.stall_end
if stalled and finish > self.stall_start and start < self.stall_end:
    return self.stall_end + self.service_time
```

The retry decision and the dequeue rule, simplified excerpt of `simulate`:

```python
def fail(attempt, now):
    user = attempt.user
    gate = gates[user.client]
    gate.on_failure()
    if user.sent <= client.max_retries and gate.allow_retry():
        push(now + delay, _SEND, user)      # delay = jittered backoff, or 0.0
    else:
        settle(user, now, ok=False)

def pick(now):
    lifo = server.order == "lifo" or (
        server.order == "adaptive_lifo" and queue[0].sent_at < now - server.lifo_after
    )
    return queue.pop() if lifo else queue.popleft()

def start_work(now):
    while free > 0 and queue:
        attempt = pick(now)
        if server.drop_expired and now >= attempt.deadline:
            counts["expired"] += 1          # free: the client already left
            continue
        free -= 1
        push(workload.finish_time(now), _DONE, _Work(attempt, now))
```

The test asserts the story in order.
The control with no retries recovers (`test_the_trigger_alone_is_survivable_without_retries`).
Naive retries keep success at `0.0` after the stall, with amplification `3.0` (`test_naive_retries_keep_the_service_down_after_the_database_is_healthy`).
Sustained offered load exceeds capacity while organic load does not (`test_sustaining_load_exceeds_capacity_while_organic_load_does_not`).
The threshold is `mu / (1 + N)` (`test_stable_below_capacity_over_attempts_and_vulnerable_above`, rates 300, 340, 400).
Jitter does not help (`test_exponential_backoff_with_jitter_does_not_break_the_loop`), FIFO with a deadline check does not help (`test_dropping_expired_work_in_fifo_order_is_not_enough`), and both budgets, LIFO, and a bounded queue do.
A conservation test requires that every attempt ends in exactly one accounted state (`test_every_attempt_ends_in_exactly_one_accounted_state`).

Command, machine, and captured output (Darwin 27.3.0, CPython 3.14.6, from `labs/`):

```sh
uv run --frozen --offline pytest tests/f24_api_failure_case_studies/test_case_study_cascading_retry_storms_and_metastable_overload_collapse.py -q -p no:cacheprovider
```

```text
............................................                             [100%]
44 passed in 16.01s
```

The scenario table from `retry_storm.report()` (same machine and interpreter; `ok%@after` is success for users arriving at 20 s or later, `amp@after` the mean attempts per such user, `recovers_at` the first second of a run of five buckets at or above 90% success):

```text
scenario                              ok% ok%@after amp@after wasted_s   maxq recovers_at
no_retry / fifo                      95.7     100.0      1.00     70.9   1204         13s
retry_x2 / fifo                      16.6       0.0      3.00   1840.7  40434       never
retry_x2_jitter / fifo               16.6       0.0      3.00   1840.7  39847       never
retry_x2_bucket / fifo               94.9     100.0      1.00     80.9   1404         13s
retry_x2_grpc / fifo                 95.4     100.0      1.00     74.9   1284         13s
retry_x2 / fifo_ttl                  18.3       2.4      3.00   1040.4   1850       never
retry_x2 / lifo_ttl                  99.2     100.0      1.00     40.5   2783         12s
retry_x2 / bounded_q                 96.6     100.0      1.00     44.4    200         12s
retry_x2_bucket / lifo_ttl           97.3     100.0      1.00     40.6   1404         12s
```

Success percentage per arrival second, seconds 8 to 23 (the stall is 10 s to 12 s):

```text
t=                       8   9  10  11  12  13  14  15  16  17  18  19  20  21  22  23
no_retry / fifo        100  98   0   0  45 100 100 100 100 100 100 100 100 100 100 100
retry_x2 / fifo        100  98   0   0   0   0   0   0   0   0   0   0   0   0   0   0
retry_x2_bucket / fifo  100  98   0   0   0  95 100 100 100 100 100 100 100 100 100 100
retry_x2 / lifo_ttl    100  98  58  97 100 100 100 100 100 100 100 100 100 100 100 100
```

Reading the tables: the stall ends at 12 s in every row, and only the naive-retry rows stay at zero.
The budgeted client loses seconds 10 to 12 like everyone else and is back at 95% in second 13, where the control is at 100%, because its retries are capped.
LIFO with a deadline check recovers during the stall itself: when workers resume, the newest attempts are served first and succeed.
One timed run of the nine-scenario report took 2.9 s wall time on this machine (`time.perf_counter` around `retry_storm.report()`, same interpreter); no timing claim is made about real servers.

## Pitfalls

> [!warning] The outage is blamed on the trigger
> Trigger: a database stall, a cache flush, or a deploy precedes the outage and is "fixed".
> Symptom: the dependency is healthy yet error rate and queue depth stay flat for tens of minutes, and a restart of the stalled component changes nothing.
> Fix: watch a characteristic metric that only recovers after the loop breaks (queueing delay and timeout rate are on the HotOS 2021 Section 4 list; retry ratio is a further choice of this note) and address the sustaining effect, not the trigger (HotOS 2021 Section 3).

> [!warning] Retries counted as normal load in capacity planning
> Trigger: running at a high multiple of the vulnerable threshold because the common case is cheaper.
> Symptom: a stall shorter than the client timeout is harmless, then one longer than the lab's 1-second boundary collapses the fleet and never clears.
> Fix: compute `mu / (1 + N)` for every client-to-service edge and treat sustained load above it as a risk; the paper warns that optimizations for the common case push systems deeper into the vulnerable state (HotOS 2021 Section 3, "Organizational Incentives").
> Real incidents in this class include AWS1 (April 2011, 66.7 hours), AWS3 (September 2015, 4.55 hours), AWS4 (December 2021, 9.3 hours), and GGL2 (October 2019, 21.5 hours), all listed with retries as a sustaining effect in Table 1 of the OSDI paper (the durations are that table's).
> Each original postmortem names the retry loop.
> AWS EBS, April 2011: "the number of these calls increased as the system retried and new requests came in", and the fix was to make EBS node retry logic "back off more aggressively" (AWS, "Summary of the Amazon EC2 and Amazon RDS Service Disruption in the US East Region", 2011-04-29).
> AWS DynamoDB, 2015-09-20: storage servers that missed a membership renewal retried, and "unavailable servers continued to retry requests for membership data, maintaining high load on the metadata service" until the retry activity was reduced (AWS, "Summary of the Amazon DynamoDB Service Disruption and Related Impacts in the US-East Region").
> AWS US-EAST-1, 2021-12-07: internal network congestion caused latency and errors, "resulting in even more connection attempts and retries" (AWS, "Summary of the AWS Service Event in the Northern Virginia (US-EAST-1) Region", 2021-12-10).
> Google Compute Engine, 2019-10-31: a backlog that timed out "was further exacerbated by the retry policy in the system sending the requests", and engineers throttled the distribution service and restarted it to drop its queue (Google Cloud Status, Incident #19008).
> The Google page dates the incident 2019-10-31 16:30 to 2019-11-02 14:00 with a 4 hour 4 minute error window, which is a different measure from the OSDI table's 21.5 hours.

> [!warning] Retrying at every layer
> Trigger: client library, service, and gateway each retry three times.
> Symptom: one failing database sees 243 times the load (five layers) or 64 times (three layers).
> Fix: retry at a single layer, return an "overloaded; don't retry" error to the caller so the layers above do not retry too, and return a specific overloaded status (Amazon Builders' Library, "Timeouts, retries, and backoff with jitter"; Google SRE book, Chapter 22, "Retries").

> [!warning] Jitter treated as the fix
> Trigger: the review checklist says "exponential backoff with jitter" and the code has it.
> Symptom: retries are spread out, but amplification is still `1 + N` and the lab's jittered run ends at `0.0%` goodput.
> Fix: jitter and backoff solve synchronization, not volume; add a budget.

> [!warning] A deadline check in a FIFO queue
> Trigger: "drop requests older than the client timeout" is added to a FIFO worker queue.
> Symptom: the server sheds stale work yet the queue never recovers (`2.4%` after the trigger in the lab).
> Fix: serve the newest first (LIFO, or adaptive LIFO when the head is stale) and enforce the deadline at dequeue (Amazon Builders' Library, "Using load shedding to avoid overload", on per-request time-to-live and LIFO).

> [!warning] Surge queues hide the age of work
> Trigger: a load balancer or framework queue absorbs excess requests.
> Symptom: the server receives requests that are already too old and cannot tell, so latency rises smoothly into a brownout.
> Fix: fail fast with a spillover limit, bound queue time not only queue length, and record queue time as a metric (Amazon Builders' Library, "Using load shedding to avoid overload").

> [!warning] Rejection that costs as much as service
> Trigger: a tiny RAM-lookup endpoint where parsing the request dominates.
> Symptom: the server is saturated by rejections, goodput falls, and clients retry the rejections.
> Fix: client-side throttling so rejected traffic never leaves the client, and a lower `K` where rejects are expensive (Google SRE book, Chapter 21, "Client-Side Throttling").

> [!warning] Budgets that cannot learn
> Trigger: a very large number of short-lived clients, each with a full retry bucket.
> Symptom: per-client buckets barely deplete and the fleet behaves like unbudgeted retries (Brooker, 2022), and adaptive throttling is weak for clients that send sporadically (Google SRE book, Chapter 21).
> Fix: put the budget in a longer-lived tier (sidecar, gateway, or shared client pool) and keep a server-side defense too.

> [!warning] Stress-testing at small scale
> Trigger: the load test runs on a one-box replica and passes.
> Symptom: production fails at full scale because the feedback loop's strength depends on scale constants (HotOS 2021 Section 3, "Stress Tests").
> Fix: test beyond the point where goodput plateaus and measure client-perceived availability (Amazon Builders' Library, "Using load shedding to avoid overload"); rebalance production traffic to stress a slice if you can.

## Security and robustness

- Threat model: an attacker who can make requests slow or expensive can become the trigger.
  A burst of expensive queries, a slow-read client, or a cache-busting pattern builds the backlog, and the victim's own clients provide the sustaining retries.
  This is a resource-consumption problem in the OWASP API Security Top 10 (API4:2023 Unrestricted Resource Consumption, which lists execution timeouts among the limits to set).
- Retry amplification is a multiplier on any attack, so clamp it in the client and the gateway.
  The gRPC proposal clamps `maxAttempts` to 5 by default, a client-side maximum that channel arguments can change (gRPC proposal A6, "Validation of retryPolicy" and "Limits on Retries and Hedges").
- Server-supplied `Retry-After` is advice that every client will follow at once; if all clients receive the same value they resynchronize.
  Randomize the value server-side or add client jitter on top (this is design reasoning, not tested here; RFC 9110 Section 10.2.3 specifies only the field format).
- Shed by class, not uniformly.
  Google's criticality classes (`CRITICAL_PLUS`, `CRITICAL`, `SHEDDABLE_PLUS`, `SHEDDABLE`) let a task reject lower classes first (Google SRE book, Chapter 21, "Criticality"); the lab's single-class model does not capture this, and the sibling [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]] covers it.
- Rate limits and retry budgets are not security boundaries; authenticate before charging a budget or shedding by tenant, and see [[Multi-Tier-Rate-Limiting-Quotas-Concurrency-Limits-and-Cost-Budgets]].
- Non-idempotent calls must not be retried blindly: a timeout does not mean the side effect did not happen (Amazon Builders' Library, "Timeouts, retries, and backoff with jitter").
  Pair retries with [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]].
- Defense in depth: client budget, one retry layer, deadline propagation, server-side bounded queue with LIFO and a time-to-live, fast `503` with `Retry-After`, and a fleet-wide retry kill switch.

## The principal's view

The decision is where to spend retry capacity, and the answer is: in one place, with a budget, near the caller who can fail the work back to a human.
Make this a platform contract rather than a per-team choice: the shared client library or mesh ships a retry budget with a default of "on", a hard cap on attempts, and deadline propagation as a header, so a team must opt in to the dangerous setting.
The organizational trade-off is that budgets reduce measured success rate during partial failures, which a team sees as an availability regression; the offset is that the failure is bounded and recovers by itself.
Keep operations honest: alert on retry ratio and queue-time percentiles, test overload beyond the plateau, and write the runbook step "cut retries first" before "restart the database".
Run a game day that applies a stall longer than the client timeout at a load above `mu / (1 + N)` on a canary slice, as the paper suggests for production stress testing (HotOS 2021 Section 3).

Choose a different design when retries are the wrong tool:

- For work that can wait, use a durable queue with consumer-side backoff instead of synchronous retries, so the retrying component is the one with the backlog.
- For tail latency rather than failure, hedging is a different mechanism with its own budget; see [[Hedged-Requests-and-Tail-Latency-Taming-at-Scale]].
- When failure is correlated across many clients, a circuit breaker or a bulkhead isolates the damage, at the cost of modal behavior (Amazon Builders' Library, "Timeouts, retries, and backoff with jitter"); see [[Circuit-Breakers-State-Machines-Half-Open-Probing-and-When-Not-to-Use-Them]] and [[Bulkhead-Isolation-and-Per-Dependency-Resource-Partitioning]].
- When the real problem is capacity, a retry budget will only choose which users fail; scale first.

## Interview questions

> [!question] L5: Why would a service stay unavailable for 20 minutes after a dependency that was down for 90 seconds has recovered?
>
> > [!success]- Answer
> > A metastable failure: a sustaining loop kept offered load above capacity after the trigger ended.
> > The usual loop is retries: queueing delay exceeded the client timeout, each timeout became another attempt, and the server spent its capacity on answers the clients had abandoned.
> > The evidence is a flat high queue time and an attempt-per-request ratio above 1 while the dependency is healthy.
> > The fix is to remove the amplification (retry budget, one retry layer) and to shed stale work, not to restart the dependency.
> >
> > Follow-up: Which metric would you alert on to catch this before the dependency recovers?

> [!question] L5: Why does exponential backoff with jitter not fix a retry storm by itself?
>
> > [!success]- Answer
> > Backoff and jitter change when attempts arrive, not how many are sent.
> > Each user request still produces up to `1 + N` attempts, so sustained load is still above capacity.
> > Jitter helps against correlated retries (Amazon Builders' Library, "Timeouts, retries, and backoff with jitter"); the lab's jittered run ends at `0.0%` goodput after the trigger, the same as naive retries.
> >
> > Follow-up: What additional mechanism bounds the number of attempts?

> [!question] L5: What is the difference between throughput and goodput, and why does it matter here?
>
> > [!success]- Answer
> > Throughput is requests per second sent to the server; goodput is the subset handled without error and fast enough for the client to use (Amazon Builders' Library, "Using load shedding to avoid overload").
> > In a metastable state throughput is at or above capacity while goodput is near zero, because every response is late.
> > A dashboard of server CPU or request rate looks healthy while users see failures.
> >
> > Follow-up: In the lab, what fraction of server time was useful in the naive FIFO run?

> [!question] L6: Predict the output.
>
> ```python
> gate = GrpcRetryThrottle(max_tokens=10, token_ratio=0.1)
> for _ in range(5):
>     gate.on_failure()
> print(gate.token_count, gate.allow_retry())
> gate.on_success()
> print(gate.allow_retry())
> ```
>
> > [!success]- Answer
> > The first line prints `5.0 False`.
> > Five failures subtract 5 from `max_tokens = 10`, and retries are refused while `token_count <= max_tokens / 2` (gRPC proposal A6).
> > One success adds `0.1`, so `token_count` is `5.1`, which is above the threshold, and the second line prints `True`.
> > The lab's test `test_grpc_throttle_blocks_retries_at_or_below_half_of_max_tokens` asserts exactly this.
> >
> > Follow-up: With `token_ratio = 0.1`, how many successes does it take to earn back ten retries once the throttle has closed?

> [!question] L6: Debug this API: a gateway call has no outage during normal operation but collapses after every database failover.
>
> ```python
> # illustrative, not executed
> async def get_profile(user_id: str) -> dict[str, object]:
>     for attempt in range(4):
>         try:
>             r = await client.get(f"{BASE}/profile/{user_id}", timeout=1.0)
>             r.raise_for_status()
>             return r.json()
>         except Exception:
>             await asyncio.sleep(0.2 * 2**attempt)
>     raise ProfileUnavailable(user_id)
> ```
>
> > [!success]- Answer
> > It retries every `Exception`, including `4xx` from `raise_for_status` and malformed-request errors, with up to 3 retries per call, no shared budget, and a useless sleep after the last failure (`asyncio.CancelledError` is a `BaseException` since Python 3.8, so cancellation is not swallowed).
> > Backoff is deterministic, so clients that fail together retry together.
> > The fixed `1.0` second timeout is not tied to the downstream p99.9 and ignores the caller's remaining deadline.
> > Nothing tells the callers above it not to retry, so layers multiply (243x for five layers of three tries).
> > The fix: retry only retryable statuses, use jittered backoff, charge a token bucket on retries, propagate the deadline, retry in one layer, and make the endpoint idempotent if it has side effects.
> >
> > Follow-up: What would you log to detect this before the next failover?

> [!question] L6: Is a service at 600 requests per second with 1000 per second of capacity and clients that allow two retries safe, and what changes if clients allow none?
>
> > [!success]- Answer
> > No: sustained retries could offer `600 * 3 = 1800` attempts per second, above capacity, so it is in the vulnerable state and a long enough stall will not clear by itself.
> > The threshold is `capacity / (1 + retries) = 333.3` requests per second; in the lab 300 recovers and 340 does not after a 2-second stall.
> > With no retries the same trigger recovers (the control run goes back to 100% at 13 s), because load never exceeds capacity.
> >
> > Follow-up: Why does a 1-second stall not trigger the loop even at 600 per second?

> [!question] L7+: Why does adding a deadline check to a FIFO queue fail, and what does LIFO change?
>
> > [!success]- Answer
> > FIFO serves the oldest request that has not expired, which has waited almost the full timeout, so it finishes after its deadline and the work is wasted anyway.
> > The lab's FIFO with a deadline check ended at `2.4%` success after the trigger.
> > LIFO serves the newest request first, which has waited almost nothing and finishes in time; the stale requests expire at the bottom of the queue for free.
> > The cost is unfairness and extra memory for the stale tail, and LIFO is not available where responses must preserve order on one connection (HTTP/1.1 pipelining).
> >
> > Follow-up: When would adaptive LIFO, which switches only when the head is stale, be preferable to pure LIFO?

> [!question] L7+: Design the retry policy for a fleet of 5,000 short-lived containers, each making a few calls per minute, to a shared database service.
>
> > [!success]- Answer
> > Per-process token buckets will not learn anything, because each process sees too few outcomes (Brooker, 2022).
> > Put the budget where traffic is aggregated, such as a sidecar or gateway, and keep a server-side defense (bounded queue, LIFO with a deadline, fast `503` with `Retry-After`).
> > Retry in one layer, propagate the deadline, retry only idempotent calls, and add a runtime kill switch that sets retries to zero.
> > Alert on retry ratio and queue time, and run a stall longer than the client timeout in a canary slice.
> >
> > Follow-up: What is the failure mode of a shared budget itself?

> [!question] L7+: A postmortem says "root cause: a 2-second database stall". How do you argue for a different root cause?
>
> > [!success]- Answer
> > A trigger that ends and an outage that continues means the trigger is not what held the system down.
> > Show that offered load stayed above capacity after the stall, that the attempts-per-request ratio exceeded 1, and that server time went to responses past their deadline.
> > Name the sustaining effect (work amplification by retries) as the root cause and the stall as the trigger, which is how Bronson et al. frame it (HotOS 2021 Section 3).
> > The action items follow the loop: a retry budget, a deadline-aware LIFO queue, an alert on a characteristic metric, and a tested retry kill switch.
> >
> > Follow-up: How would you prove the loop to a skeptical reviewer without causing another outage?

## Related

Prerequisites: [[Case-Study-HTTP-2-Rapid-Reset-DDoS-CVE-2023-44487]]

Next: [[Case-Study-Blocking-Call-Inside-Async-Def-Freezing-the-Entire-Worker-Fleet]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/08-Microservices-and-Messaging]], [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]], [[Retries-Exponential-Backoff-Full-vs-Decorrelated-Jitter-and-Stamina]], [[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]], [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]], [[Circuit-Breakers-State-Machines-Half-Open-Probing-and-When-Not-to-Use-Them]], [[Hedged-Requests-and-Tail-Latency-Taming-at-Scale]], [[Bulkhead-Isolation-and-Per-Dependency-Resource-Partitioning]], [[Adaptive-Concurrency-Limits-Littles-Law-Vegas-and-Gradient2]], [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]], [[Capacity-Planning-with-Littles-Law-and-the-Universal-Scalability-Law]], [[Feature-Flags-Dynamic-Configuration-and-Safe-Kill-Switches-in-APIs]], [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]], [[Case-Study-Connection-Pool-Exhaustion-from-Holding-DB-Sessions-Across-Slow-Outbound-HTTP-Calls]], [[Case-Study-Webhook-Self-DDoS-and-Cloud-Metadata-SSRF-Exploit]]

- Lab: `labs/tests/f24_api_failure_case_studies/test_case_study_cascading_retry_storms_and_metastable_overload_collapse.py`

## Further reading

- [Bronson et al., Metastable Failures in Distributed Systems (HotOS 2021)](https://sigops.org/s/conferences/hotos/2021/papers/hotos21-s11-bronson.pdf) - defines the pattern, the trigger versus sustaining-effect distinction, and the retry and look-aside-cache examples used here.
- [Huang et al., Metastable Failures in the Wild (OSDI 2022)](https://www.usenix.org/system/files/osdi22-huang-lexiang.pdf) - 22 incidents from 11 organizations, the load and capacity model, and the retry experiments.
- [Google SRE book, Chapter 22: Addressing Cascading Failures](https://sre.google/sre-book/addressing-cascading-failures/) - queue management, LIFO and CoDel, retry rules, and the 64-attempt example.
- [Google SRE book, Chapter 21: Handling Overload](https://sre.google/sre-book/handling-overload/) - per-request and per-client retry budgets, adaptive throttling, and criticality.
- [Amazon Builders' Library: Timeouts, retries, and backoff with jitter](https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/) - why retries are selfish, the 243x example, and token-bucket throttling in the AWS SDK.
- [Amazon Builders' Library: Using load shedding to avoid overload](https://aws.amazon.com/builders-library/using-load-shedding-to-avoid-overload/) - goodput, wasted work, time-to-live, LIFO, and surge queues versus spillover.
- [Brooker, Fixing retries with token buckets and circuit breakers](https://brooker.co.za/blog/2022/02/28/retries.html) - simulation comparing adaptive retries with breaker-gated retries and the client-count caveat.
- [gRPC proposal A6: Client Retries](https://raw.githubusercontent.com/grpc/proposal/master/A6-client-retries.md) - the exact `retryThrottling` token rule and validation limits.
- [RFC 9110 Sections 15.6.4 and 10.2.3](https://www.rfc-editor.org/rfc/rfc9110.html) - `503 Service Unavailable` and `Retry-After`.
- [RFC 6585 Section 4](https://www.rfc-editor.org/rfc/rfc6585.html) - `429 Too Many Requests`.
- [AWS, Summary of the Amazon EC2 and Amazon RDS Service Disruption in the US East Region (2011)](https://aws.amazon.com/message/65648/) - the EBS re-mirroring storm and the retry-logic change.
- [AWS, Summary of the Amazon DynamoDB Service Disruption (2015)](https://aws.amazon.com/message/5467D2/) - storage-server membership retries sustaining load on the metadata service.
- [AWS, Summary of the AWS Service Event in the Northern Virginia Region (2021)](https://aws.amazon.com/message/12721/) - congestion amplified by connection attempts and retries.
- [Google Cloud Status, Compute Engine Incident #19008](https://status.cloud.google.com/incident/compute/19008) - a timed-out backlog exacerbated by the sender's retry policy.
- [RFC 8289: Controlled Delay Active Queue Management](https://www.rfc-editor.org/rfc/rfc8289.html) - the minimum-sojourn-time estimator behind queue-delay-based shedding.
