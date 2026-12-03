---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://aws.amazon.com/blogs/architecture/exponential-backoff-and-jitter/"
  - "https://github.com/hynek/stamina/tree/26.1.0"
  - "https://github.com/jd/tenacity/tree/9.2.1"
  - "https://github.com/encode/httpx/tree/0.28.1"
  - "https://github.com/encode/httpcore/tree/1.0.9"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://github.com/aws-samples/aws-arch-backoff-simulator/blob/master/src/backoff_simulator.py"
  - "https://sre.google/sre-book/handling-overload/"
  - "https://sre.google/sre-book/addressing-cascading-failures/"
  - "https://twitter.github.io/finagle/guide/Clients.html#retries"
  - "https://github.com/twitter/finagle/blob/develop/finagle-core/src/main/scala/com/twitter/finagle/service/RetryBudget.scala"
  - "https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/router_filter"
  - "https://www.envoyproxy.io/docs/envoy/latest/api-v3/config/cluster/v3/circuit_breaker.proto"
  - "https://www.envoyproxy.io/docs/envoy/latest/api-v3/config/route/v3/route_components.proto"
  - "https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://aws.amazon.com/message/5467D2/"
  - "https://sigops.org/s/conferences/hotos/2021/papers/hotos21-s11-bronson.pdf"
---

# Client Retry Engineering: Which Status Codes and Exceptions Are Safe to Retry, Full vs Decorrelated Jitter, and stamina (26.1.0) / tenacity (9.2.1)

> [!summary] Claim
> A resilient client retry policy must restrict retries to RFC 9110 idempotent methods or requests bearing idempotency keys, isolate pre-wire connection errors from ambiguous in-flight read timeouts, and randomize backoff intervals using Full Jitter or Decorrelated Jitter to prevent catastrophic thundering herd synchronization.

Part of [Resilience Rate Limiting and Idempotency](README.md) in [API Engineering](../README.md).

## TL;DR

- The mechanism evaluates failures across method idempotency, network transmission phase, and server error codes, computing randomized backoff intervals that break request resonance.
- The contract rule permits automatic retries for idempotent methods (`GET`, `HEAD`, `PUT`, `DELETE`, `OPTIONS`, `TRACE`) or explicitly keyed requests on status codes `408`, `429`, `502`, `503`, and `504`, while strictly forbidding automatic retries on permanent client errors (`400`, `401`, `403`, `404`, `422`).
- The trap retries non-idempotent mutations (`POST`, `PATCH`) after transport `ReadTimeout` exceptions or `504 Gateway Timeout` responses, causing duplicate execution and double billing when upstream workers finish successfully behind a severed client socket.
- The portability fact is that `tenacity` (9.2.1) and `stamina` (26.1.0) ship as pure-Python `py3-none-any` wheels declaring `Requires-Python: >=3.10`, and `stamina` depends only on `tenacity`, so the retry logic itself has no interpreter-specific code; with `stamina` defaults the backoff saturates at exactly `wait_max` (5.0 s) from the 7th backoff on, where jitter is clipped away.
- Do not use client retries when requests are already queued in an asynchronous broker, when client timeouts are shorter than downstream processing latencies, or when downstream services lack backpressure and retry budgets.

## Mental model

```mermaid
flowchart TD
    A["Client Request Fails"] --> B{"Failure Type?"}
    B -->|"Network Exception"| C{"Transmission Phase?"}
    B -->|"HTTP Response"| D{"HTTP Status Code?"}
    C -->|"ConnectError / ConnectTimeout"| E["Safe to Retry<br/>Bytes never reached server"]
    C -->|"ReadTimeout / RemoteProtocolError"| F{"Idempotent Method or<br/>Idempotency-Key Present?"}
    F -->|"Yes: GET / PUT / DELETE / Keyed"| E
    F -->|"No: Unkeyed POST / PATCH"| G["Do Not Retry<br/>State mutation ambiguous"]
    D -->|"408 Request Timeout"| E
    D -->|"429 Too Many Requests"| H{"Retry-After Header<br/>Present?"}
    D -->|"502 Bad Gateway / 503 Unavailable"| F
    D -->|"504 Gateway Timeout"| F
    D -->|"500 Internal Server Error"| G
    D -->|"400 / 401 / 403 / 404 / 422"| I["Terminal Failure<br/>Do not retry"]
    H -->|"Yes: Seconds or IMF-fixdate"| J["Wait exact Retry-After delay"]
    H -->|"No: Algorithmic Backoff"| K["Calculate Jittered Backoff"]
    E --> K
    K --> L{"Jitter Strategy?"}
    L -->|"Full Jitter"| M["Uniform(0, min(cap, base * 2^attempt))"]
    L -->|"Decorrelated Jitter"| N["min(cap, Uniform(base, sleep * 3))"]
    L -->|"Stamina Additive"| O["min(cap, base * 2^attempt + Uniform(0, jitter))"]
    J --> P["Execute Retry within Budget"]
    M --> P
    N --> P
    O --> P
```

A failing client request branches immediately by failure classification: low-level network exceptions follow socket transmission boundaries, whereas HTTP response statuses follow RFC semantics.
Pre-wire transport failures (`ConnectError`, `ConnectTimeout`) guarantee zero server execution and allow retries across all HTTP methods.
In-flight transport failures (`ReadTimeout`, `RemoteProtocolError`) and intermediary gateway timeouts (`504 Gateway Timeout`) represent indeterminate distributed state, permitting automatic retries only for idempotent methods (`GET`, `HEAD`, `PUT`, `DELETE`) or operations guarded by an `Idempotency-Key`.
When a retry is eligible, any server-provided `Retry-After` header takes precedence, overriding client backoff curves.
In the absence of a server directive, the client calculates backoff using Full Jitter, Decorrelated Jitter, or additive jitter, spreading competing requests across the time domain and preventing synchronized overload waves against recovering dependencies.

## How it works

### The Anatomy of Failure: Transport Exceptions vs HTTP Status Codes

Client resilience begins at the operating system socket layer before any HTTP parsing occurs.
When an HTTP client executes a request via libraries like `httpx` (0.28.1) or `httpcore` (1.0.9), the operation traverses three distinct phases: connection establishment, request transmission, and response consumption.
Failures during each phase present radically different safety guarantees under distributed system failure models.

During connection establishment, the client initiates a TCP three-way handshake (`SYN`, `SYN-ACK`, `ACK`) followed by TLS negotiation (`ClientHello`, `ServerHello`, certificate verification, key exchange).
If the target host is unreachable, DNS resolution fails via `socket.gaierror`, or the kernel receives a TCP `RST` (`ECONNREFUSED`), `httpx` raises `httpx.ConnectError` wrapping `httpcore.ConnectError`: `httpcore` wraps `socket.create_connection` and the TLS handshake in the exception map `{socket.timeout: ConnectTimeout, OSError: ConnectError}` `(httpcore 1.0.9 httpcore/_backends/sync.py, SyncBackend.connect_tcp)` `(httpcore 1.0.9 httpcore/_backends/sync.py, SyncStream.start_tls)`, and `socket.gaierror` is an `OSError` subclass.
If the connection handshake exceeds the configured connect timeout, `httpx` raises `httpx.ConnectTimeout`.
Because these exceptions occur prior to the transmission of any HTTP request bytes over the wire, the origin server has executed zero application logic.
Consequently, connection-level failures are universally safe to retry across all HTTP methods, including non-idempotent `POST` and `PATCH` requests.
Similarly, `httpx.PoolTimeout` occurs purely in the client runtime when all pooled HTTP keep-alive connections are busy, indicating zero outbound wire activity and making it safe to retry locally.

Once the socket is established and the client begins serializing HTTP framing (`H11` request line and headers, or `H2` `HEADERS` and `DATA` frames), the safety guarantee changes.
If the client completes writing the request body but the server does not emit response bytes within the allocated window, the socket triggers a read timeout, raising `httpx.ReadTimeout`.
Alternatively, if the server closes the connection cleanly (`FIN`, a zero-byte read) while the client is still waiting for the response, `httpcore` raises `RemoteProtocolError("Server disconnected without sending a response.")`, surfaced as `httpx.RemoteProtocolError` `(httpcore 1.0.9 httpcore/_sync/http11.py, HTTP11Connection._receive_event)`; malformed framing rejected by `h11` maps to the same exception.
If instead the peer aborts with a TCP `RST`, the read fails with `ConnectionResetError`, an `OSError` that the stream maps to `httpx.ReadError` (a `NetworkError`), not to `RemoteProtocolError` `(httpcore 1.0.9 httpcore/_backends/sync.py, SyncStream.read)`.
In this phase, the client cannot determine whether:
1. The request was dropped on the network prior to reaching the origin server.
2. The origin server processed the request, committed the database transaction, charged the payment gateway, and crashed immediately prior to flushing the HTTP response headers.
3. The response headers and body were transmitted by the server but dropped by an intermediary router.

`(RFC 9110 Section 9.2.2)` states that idempotent methods "can be repeated automatically if a communication failure occurs before the client is able to read the server's response", and that a client "SHOULD NOT automatically retry a request with a non-idempotent method unless it has some means to know that the request semantics are actually idempotent, regardless of the method, or some means to detect that the original request was never applied".
The same section says "A proxy MUST NOT automatically retry non-idempotent requests" and "A client SHOULD NOT automatically retry a failed automatic retry"; multi-attempt loops such as `stamina`'s default of 10 attempts are an application-level policy layered above that transport-level guidance, which is why they need budgets and deadlines.
`(RFC 9112 Section 9.3.1)` restates this for HTTP/1.1 persistent connections, which "can be closed at any time, with or without intention".
Idempotent methods are `PUT`, `DELETE`, and the safe methods `GET`, `HEAD`, `OPTIONS`, and `TRACE` `(RFC 9110 Section 9.2.1)`: the intended effect on the server of multiple identical requests is the same as the effect of a single request.
The "means to detect that the original request was never applied" exist at the protocol layer: an HTTP/2 `RST_STREAM` with `REFUSED_STREAM`, or a stream number above the `GOAWAY` last-stream-id, means the request was not processed and can be retried "even those with non-idempotent methods" `(RFC 9113 Section 8.7)`, and HTTP/3 `H3_REQUEST_REJECTED` (`0x010b`) carries the same guarantee `(RFC 9114 Section 4.1.1)`.
Retrying an unkeyed non-idempotent method (`POST`, `PATCH`) upon `httpx.ReadTimeout` directly violates distributed safety invariants, creating duplicate state mutations such as multiple order placements or duplicate credit card authorizations.
Non-idempotent methods may only be retried if the client implements end-to-end idempotency tracking via an `Idempotency-Key` header, allowing the origin server to identify and deduplicate replayed payloads.

### RFC Status Code Taxonomy and Retry Safety

When the remote peer successfully receives request bytes and returns an HTTP response, the HTTP status code dictates client retry semantics.
The client must categorize status codes into transient recoverable failures, terminal client errors, and indeterminate intermediary errors.

```
+-------------+--------------------------+-----------------------+------------------------------------------+
| Status Code | Name                     | Standard Authority    | Automatic Retry Safety                   |
+-------------+--------------------------+-----------------------+------------------------------------------+
| 408         | Request Timeout          | RFC 9110 Sec 15.5.9   | Safe for all HTTP methods                |
| 429         | Too Many Requests        | RFC 6585 Sec 4        | Safe after backoff; honor Retry-After    |
| 500         | Internal Server Error    | RFC 9110 Sec 15.6.1   | Unsafe by default; bug amplification     |
| 502         | Bad Gateway              | RFC 9110 Sec 15.6.3   | Safe for idempotent or keyed methods     |
| 503         | Service Unavailable      | RFC 9110 Sec 15.6.4   | Safe for idempotent; honor Retry-After   |
| 504         | Gateway Timeout          | RFC 9110 Sec 15.6.5   | Safe for idempotent; UNSAFE for raw POST |
| 400 - 422   | Permanent Client Errors  | RFC 9110 Sec 15.5     | Strictly non-retryable without payload fix|
+-------------+--------------------------+-----------------------+------------------------------------------+
```

The status `408 Request Timeout` "indicates that the server did not receive a complete request message within the time that it was prepared to wait" `(RFC 9110 Section 15.5.9)`.
The same section says "If the client has an outstanding request in transit, it MAY repeat that request", on a new connection if the current one lost request delimitation.
Because the server never received a complete request, it cannot have executed it, so the lab treats `408` as retryable for every method.

The status `429 Too Many Requests` indicates that the user has sent too many requests in a given amount of time, and the response "MAY include a Retry-After header indicating how long to wait before making a new request" `(RFC 6585 Section 4)`.
`Retry-After` on `429` is optional, so a client cannot assume it is present and must fall back to its own jittered backoff.
Retrying `429` immediately without backoff guarantees repeated rejection and burns the client's own quota.
A client should retry `429` only with exponential backoff and jitter, honoring any server-provided `Retry-After` header.

The status `502 Bad Gateway` indicates that the server, "while acting as a gateway or proxy, received an invalid response from an inbound server" `(RFC 9110 Section 15.6.3)`, such as an abrupt TCP reset or malformed HTTP framing.
For idempotent methods or requests with an `Idempotency-Key`, `502` is safe to retry; it is not safe for an unkeyed `POST`, because the upstream may have executed the request before its response was garbled or reset.

The status `503 Service Unavailable` indicates that the server "is currently unable to handle the request due to a temporary overload or scheduled maintenance" `(RFC 9110 Section 15.6.4)`.
The server "MAY send a Retry-After header field" to suggest how long to wait, and with `503` that value "indicates how long the service is expected to be unavailable to the client" `(RFC 9110 Section 10.2.3)`.
Retrying `503` is safe for idempotent requests, provided the client honors the backoff schedule.

The status `504 Gateway Timeout` indicates that a gateway or proxy "did not receive a timely response from an upstream server it needed to access in order to complete the request" `(RFC 9110 Section 15.6.5)`.
Crucially, `504` represents the same distributed ambiguity as `httpx.ReadTimeout`: the upstream worker may still be executing the transaction in the background while the proxy gives up on waiting.
Retrying an unkeyed `POST` on `504` risks executing duplicate background transactions on the database.

The status `500 Internal Server Error` "indicates that the server encountered an unexpected condition that prevented it from fulfilling the request" `(RFC 9110 Section 15.6.1)`, usually an unhandled exception in application code.
Automatic retries on `500` must be disabled by default.
If an application error is deterministic (such as a `NullPointerException` or unhandled schema validation bug), retrying immediately generates identical crashes, multiplying load on database pools and logging infrastructure.
Only if specific out-of-band error contracts identify the `500` as transient (such as an explicit database lock acquisition timeout) should retries be permitted.

Permanent client errors (`400 Bad Request`, `401 Unauthorized`, `403 Forbidden`, `404 Not Found`, `405 Method Not Allowed`, `410 Gone`, `422 Unprocessable Content`) represent deterministic client-side defects.
Retrying these status codes without modifying request credentials, URIs, or bodies is guaranteed to fail identically, burning compute and network bandwidth.
Similarly, `409 Conflict` indicates an optimistic locking or state transition conflict that cannot be resolved by transport replay; it requires application-level state re-fetching and reconciliation.

### Exponential Backoff and the Synchronization Disaster

Deterministic exponential backoff computes the sleep interval prior to attempt $n$ using a geometric progression bounded by a maximum ceiling:

$$T_{\text{backoff}}(n) = \min\left(T_{\text{max}}, T_{\text{initial}} \cdot 2^{n - 1}\right)$$

While deterministic backoff succeeds in reducing request frequency for a single isolated client, it fails catastrophically when multiple clients interact with a shared dependency.
Consider an incident where an origin database or cache cluster suffers a 1.0-second network partition or restart.
During the outage, 1,000 clients simultaneously attempt requests and fail at $t = 0.0$.
Under deterministic exponential backoff with $T_{\text{initial}} = 0.1$ s, every single client computes an identical delay:

$$T(1) = 0.100\text{ s}$$

All 1,000 clients wake up simultaneously at $t = 0.100$ s and execute attempt 2 in a single concentrated pulse.
The recovering server, inundated by 1,000 concurrent connections, immediately saturates its accept queue and sheds load, failing all clients again.
At attempt 2, every client computes $T(2) = 0.200$ s.
All 1,000 clients sleep in lockstep and strike the server again at $t = 0.300$ s.
At attempt 3, all clients sleep $T(3) = 0.400$ s and strike simultaneously at $t = 0.700$ s.
This phenomenon is known as the **thundering herd** or **retry storm**.
Deterministic backoff does not reduce contention; it merely introduces periodic intervals of zero traffic separated by massive resonance spikes that prevent recovering services from stabilizing.

```
Deterministic Exponential Backoff (Spikes & Outages):
Load |   |||||             |||||                         |||||
     |   |||||             |||||                         |||||
     +---+-----+-----------+-----+-----------------------+-----+-----> Time
        t=0.0s            t=0.1s                        t=0.3s

Full Jitter (Flattened, Constant Load Distribution):
Load |   : : : : : : : : : : : : : : : : : : : : : : : : : : : : :
     |   : : : : : : : : : : : : : : : : : : : : : : : : : : : : :
     +---+-----------------------------------------------------> Time
```

### Jitter Mathematics: Full Jitter, Equal Jitter, Decorrelated Jitter, and Additive Jitter

To break phase synchronization, randomness must be injected into the backoff calculation.
In "Exponential Backoff And Jitter" (AWS Architecture Blog, 4 March 2015), Marc Brooker compared un-jittered exponential backoff against three jitter algorithms using "a simple simulation of OCC behavior", whose source is the `aws-samples/aws-arch-backoff-simulator` project; the formulas below match its `ExpoBackoffFullJitter`, `ExpoBackoffEqualJitter`, and `ExpoBackoffDecorr` classes in `src/backoff_simulator.py`:

#### 1. Full Jitter
Full Jitter draws the backoff interval uniformly at random from zero up to the deterministic exponential ceiling:

$$v = \min\left(T_{\text{max}}, T_{\text{base}} \cdot 2^{n - 1}\right)$$
$$T_{\text{sleep}} \sim \text{Uniform}(0, v)$$

The expected backoff for attempt $n$ is:

$$\mathbb{E}[T_{\text{sleep}}] = \frac{v}{2} = \frac{1}{2} \min\left(T_{\text{max}}, T_{\text{base}} \cdot 2^{n - 1}\right)$$

Full Jitter completely disperses synchronized clients across the entire timeline $[0, v]$.
Because every client draws an independent random offset, the probability of simultaneous arrival drops to near zero.
However, Full Jitter permits retries near zero: even at attempt 8 where $v = 12.8$ s, a client can draw a sleep duration of 5 milliseconds, causing an immediate retry under severe server distress.

#### 2. Equal Jitter
Equal Jitter splits the backoff window into a fixed deterministic baseline and a randomized component:

$$v = \min\left(T_{\text{max}}, T_{\text{base}} \cdot 2^{n - 1}\right)$$
$$T_{\text{sleep}} = \frac{v}{2} + \text{Uniform}\left(0, \frac{v}{2}\right)$$

The expected backoff is:

$$\mathbb{E}[T_{\text{sleep}}] = \frac{3}{4} v$$

Equal Jitter ensures a hard floor of $v / 2$, guaranteeing that clients never execute near-zero sleeps.
However, Brooker's simulation ranked Equal Jitter last of the jittered approaches: it "does slightly more work than "Full Jitter", and takes much longer".

#### 3. Decorrelated Jitter
Decorrelated Jitter removes the dependency on the attempt counter $n$.
Instead, it maintains a state variable representing the previous sleep duration and scales the next sleep interval dynamically:

$$S_0 = T_{\text{base}}$$
$$S_n = \min\left(T_{\text{max}}, \text{Uniform}\left(T_{\text{base}}, S_{n - 1} \cdot 3\right)\right)$$

The expected value of the uniform draw is:

$$\mathbb{E}[S_n] = \frac{T_{\text{base}} + 3 S_{n - 1}}{2} = 1.5 \cdot S_{n - 1} + 0.5 \cdot T_{\text{base}}$$

Decorrelated Jitter provides two critical properties:
1. It maintains a hard lower bound: the sleep interval is strictly $\ge T_{\text{base}}$, preventing near-zero immediate retries.
2. It expands the expected backoff by a factor of 1.5 per round while decorrelating individual client sleep curves.
Brooker's verdict is narrower than "best": the number of calls is "higher for "Decorrelated"", and "The "Full Jitter" approach uses less work, but slightly more time", so Decorrelated Jitter trades extra work for slightly faster completion.
He also notes that none of the approaches fundamentally changes the N-squared nature of the contended work, only the amount of it; jitter spreads contention, it does not remove it.

#### 4. Additive Jitter (Stamina and Google Cloud Storage)
In `stamina` (26.1.0), in `tenacity`'s `wait_exponential_jitter`, and in the Google Cloud Storage retry strategy that `wait_exponential_jitter` cites, backoff uses an additive model:

$$T_{\text{sleep}} = \min\left(T_{\text{max}}, T_{\text{initial}} \cdot \text{base}^{n - 1} + \text{Uniform}(0, T_{\text{jitter}})\right)$$

Where $T_{\text{jitter}}$ is a constant upper bound (defaulting to 1.0 s in `stamina`).
Additive jitter preserves the strict lower bound $T_{\text{initial}} \cdot \text{base}^{n - 1}$ and adds bounded noise.
Additive jitter does not widen the randomization window with the exponential interval: at every attempt the spread is at most $T_{\text{jitter}}$, so relative dispersion shrinks as the backoff grows.
Worse, the `min` with $T_{\text{max}}$ is applied after the noise is added, so once $T_{\text{initial}} \cdot \text{base}^{n - 1} \ge T_{\text{max}}$ every client sleeps exactly $T_{\text{max}}$ and the herd re-synchronizes; with `stamina` defaults (0.1 s, base 2, 5.0 s cap) that happens from the 7th backoff, as measured in the stamina section below.
The fix is either a cap well above the backoff reached within the attempt budget, or a jitter applied after the cap (Full Jitter does this by construction).

### Retry-After Header Parsing and Semantics

Under `(RFC 9110 Section 10.2.3)`, an origin server or intermediary gateway signals how long a client ought to wait before issuing a follow-up request via the `Retry-After` response header.
The header appears primarily in `503 Service Unavailable` and `429 Too Many Requests` responses.
The specification defines two distinct wire formats:

```abnf
Retry-After = HTTP-date / delay-seconds
delay-seconds = 1*DIGIT
```

1. **Delay Seconds**: "A delay-seconds value is a non-negative decimal integer, representing time in seconds" `(RFC 9110 Section 10.2.3)`:
   `Retry-After: 120`
   The client ought to wait 120 seconds after receiving the response before retrying.
   Signs, fractions, exponents, `inf`, and `nan` are not `1*DIGIT`; a parser built on Python `float()` accepts all of them, and `Retry-After: inf` then becomes an infinite sleep, so the lab parser accepts only ASCII digits.
2. **HTTP-Date**: An absolute timestamp; senders "MUST generate those timestamps in the IMF-fixdate format", but "A recipient that parses a timestamp value in an HTTP field MUST accept all three HTTP-date formats" (IMF-fixdate, obsolete RFC 850, and ANSI C `asctime`) `(RFC 9110 Section 5.6.7)`; `email.utils.parsedate_to_datetime` parses all three on CPython `3.14.6`, returning a naive datetime for the `asctime` form, which the lab treats as UTC:
   `Retry-After: Fri, 31 Dec 1999 23:59:59 GMT`
   The client converts the date to UTC epoch timestamp and computes the delay relative to the client's current clock:

$$T_{\text{delay}} = \max\left(0.0, T_{\text{target}} - T_{\text{now}}\right)$$

#### Clock Skew Hazards
Absolute HTTP-date parsing is vulnerable to distributed clock drift.
If the client's system clock lags behind the server clock by 60 seconds, a `Retry-After` target set to 10 seconds in the future will be interpreted by the client as 70 seconds.
Conversely, if the client clock runs ahead of the server clock, the computed delta becomes negative and clamps to zero, triggering immediate retry and violating the server's requested delay.
To mitigate clock skew, clients should inspect the HTTP `Date` response header `(RFC 9110 Section 6.6.1)`.
By computing clock offset $\Delta_{\text{skew}} = T_{\text{server\_date}} - T_{\text{client\_now}}$, the client normalizes absolute dates against server time:

$$T_{\text{delay}} = \max\left(0.0, T_{\text{target}} - (T_{\text{client\_now}} + \Delta_{\text{skew}})\right)$$

This simplifies to $T_{\text{target}} - T_{\text{server\_date}}$, so the correction is limited by the `Date` field's one-second resolution and by the response's transit time, since `Date` "represents the date and time at which the message was originated" `(RFC 9110 Section 6.6.1)`.
RFC 9110 defines no numeric skew tolerance; it only says a clock implementation "ought to use NTP" or a similar protocol to synchronize with UTC `(RFC 9110 Section 5.6.7)`.

#### Precedence Rule
When a server emits a valid `Retry-After` header, it possesses authoritative knowledge of its recovery schedule or token bucket replenishment rate.
Therefore, a valid `Retry-After` header **strictly supersedes** client-side algorithmic backoff (Full or Decorrelated Jitter).
If the parsed delay exceeds the client's end-to-end request timeout budget, the client must abort the retry loop immediately rather than sleeping.
Supersedes does not mean unbounded: clamp the server value to a client maximum before sleeping, because `stamina` sleeps a hook-returned delay verbatim and does not apply `wait_max` to it.

### Library Internals: stamina (26.1.0) vs tenacity (9.2.1)

Python API engineering relies on two primary resilience libraries: `tenacity` (9.2.1) and `stamina` (26.1.0).
Understanding their internal mechanics is critical for selecting the correct tool.

#### tenacity (9.2.1) Architecture
Authored by Julien Danjou, `tenacity` provides a composable, modular framework built from independent primitives:
- **Wait Strategies**: Subclasses of `tenacity.wait.wait_base` implementing `__call__(retry_state: RetryCallState) -> float`.
  `tenacity.wait.wait_exponential` implements deterministic backoff:
  `(tenacity 9.2.1 tenacity/wait.py, wait_exponential.__call__)` sets `exponent = retry_state.attempt_number - 1`, computes `exp = self.exp_base**exponent` and `result = self.multiplier * exp`, and returns `max(max(0, self.min), min(result, self.max))`; a logarithm pre-check returns the cap before computing the power when the exponent would exceed it, and `OverflowError` also returns `self.max`.
  The default `max` is `_utils.MAX_WAIT = sys.maxsize / 2` `(tenacity 9.2.1 tenacity/_utils.py, MAX_WAIT)`, so an uncapped `wait_exponential` grows without a practical ceiling.
  `tenacity.wait.wait_random_exponential` implements Brooker's Full Jitter:
  `(tenacity 9.2.1 tenacity/wait.py, wait_random_exponential.__call__)` calls `super().__call__(retry_state=retry_state)` to determine the ceiling and returns `random.uniform(self.min, high)`, so a nonzero `min` turns it into a floored variant rather than pure Full Jitter.
  `tenacity/__init__.py` line 85 exposes the alias:
  `from .wait import wait_random_exponential as wait_full_jitter`.
  `tenacity.wait.wait_exponential_jitter` implements additive jitter and its docstring cites the Google Cloud Storage retry strategy `(tenacity 9.2.1 tenacity/wait.py, wait_exponential_jitter.__call__)`:
  `jitter = random.uniform(0, self.jitter)` then `result = self.multiplier * exp + jitter`, clamped with `max(max(0, self.min), min(result, self.max))`.
- **Stop Conditions**: Subclasses of `tenacity.stop.stop_base`, such as `stop_after_attempt` and `stop_after_delay`.
  Strategies combine using operators (`|` for `stop_any`, `&` for `stop_all` `(tenacity 9.2.1 tenacity/stop.py, stop_base.__or__)`, and `+` for `wait_combine` `(tenacity 9.2.1 tenacity/wait.py, wait_base.__add__)`).
- **Retry Predicates**: Subclasses of `tenacity.retry.retry_base`, including `retry_if_exception_type`, `retry_if_result`, and composite predicates (`retry_any`, `retry_all` via `|` and `&`).

Tenacity provides maximum flexibility, allowing developers to construct arbitrary retry loops, but its defaults are unsafe for network calls: `BaseRetrying.__init__` defaults to `stop=stop_never`, `wait=wait_none()`, and `retry=retry_if_exception_type()`, which retries every `Exception` forever with no sleep `(tenacity 9.2.1 tenacity/__init__.py, BaseRetrying.__init__)`.

#### stamina (26.1.0) Architecture
Authored by Hynek Schlawack, `stamina` is an opinionated, production-grade wrapper built directly on top of `tenacity`.
It eliminates boilerplate while embedding enterprise operational defaults:
- **Core Loop**: `(stamina 26.1.0 stamina/_core.py, retry_context)` yields instances of `stamina._core.Attempt`, managing execution via context managers:
  `for attempt in stamina.retry_context(on=...): with attempt: ...`
  It supports both synchronous iterators and asynchronous iteration (`async for attempt in stamina.retry_context(...)`); async sleeps go through `_smart_sleep`, which asks `sniffio.current_async_library()` and calls `asyncio.sleep` or `trio.sleep` `(stamina 26.1.0 stamina/_core.py, _smart_sleep)`.
  Defaults are `attempts=10`, `timeout=45.0`, `wait_initial=0.1`, `wait_max=5.0`, `wait_jitter=1.0`, and `wait_exp_base=2` `(stamina 26.1.0 stamina/_core.py, retry_context)`.
- **Additive Backoff**: `(stamina 26.1.0 stamina/_core.py, _compute_backoff)` computes
  `min(max_backoff, initial * (exp_base ** (num - 1)) + jitter)`
  where `jitter = random.uniform(0, max_jitter) if max_jitter else 0`, returning `max_backoff` on `OverflowError`.
  Because the cap is applied after the jitter is added, the jitter is clipped away once the exponential term reaches `wait_max`: with defaults, `_compute_backoff(n, 5.0, 0.1, 2, 0.0)` for `n = 1..10` returns `[0.1, 0.2, 0.4, 0.8, 1.6, 3.2, 5.0, 5.0, 5.0, 5.0]`, so from the 7th backoff on every client sleeps exactly 5.0 s (measured with `uv run --frozen python` in `labs/`, CPython `3.14.6`, macOS 27.3 arm64).
- **Custom Backoff Hooks**: `stamina` supports `BackoffHook: TypeAlias = Callable[[Exception], bool | float | dt.timedelta]`.
  When a hook returns a `float` or `timedelta`, `(stamina 26.1.0 stamina/_core.py, _TenacityBackoffCallbackAdapter.__call__)` stores the value with `setattr(retry_state, _CUSTOM_BACKOFF_ATTR, result)`, where `_CUSTOM_BACKOFF_ATTR = "_stamina_custom_backoff"`, and returns `True`; a returned `None` emits a warning and stops retrying.
  `(stamina 26.1.0 stamina/_core.py, _RetryContextIterator._jittered_backoff_for_rcs)` reads and deletes that attribute and returns it as the sleep, bypassing the exponential curve and `wait_max` entirely.
  This provides native integration with HTTP `Retry-After` headers, and it is also a hazard: a hostile or buggy `Retry-After: 86400` is slept verbatim unless the hook clamps it.
- **Testing Mode**: In automated test suites, sleeping during retries ruins CI performance.
  `stamina` provides `stamina.set_active(False)` to bypass retries entirely, and `stamina.set_testing(True, attempts=1, cap=False)` (since 24.3.0; `cap` and context-manager use since 25.1.0) which replaces the stop condition with `stop_after_attempt(attempts)` and forces every backoff to `0.0` seconds `(stamina 26.1.0 stamina/_config.py, set_testing)`:
  `(stamina 26.1.0 stamina/_core.py, _compute_backoff)` checks `if CONFIG.testing is not None: return 0.0`, and `_jittered_backoff_for_rcs` applies the same check to hook-provided delays.
- **Instrumentation**: `stamina` features built-in hooks for structured logging and metrics:
  `stamina.instrumentation` ships a standard-library `logging` hook and a `structlog` hook that both emit `stamina.retry_scheduled` events `(stamina 26.1.0 stamina/instrumentation/_structlog.py, init_structlog)`.
  The Prometheus hook defines `Counter("stamina_retries_total", "Total number of retries.", ("callable", "retry_num", "error_type"))` `(stamina 26.1.0 stamina/instrumentation/_prometheus.py, init_prometheus)`.

```
Feature Matrix: stamina (26.1.0) vs tenacity (9.2.1)
+-----------------------------------+--------------------+--------------------+
| Capability                        | stamina 26.1.0     | tenacity 9.2.1     |
+-----------------------------------+--------------------+--------------------+
| Architecture                      | Opinionated layer  | Composable toolkit |
| Default Backoff                   | Additive Jitter    | None (must specify)|
| Full Jitter Support               | Custom Hook        | wait_full_jitter   |
| Decorrelated Jitter Support       | Custom Hook        | Custom wait class  |
| AsyncIO + Trio Support            | sniffio auto-detect| asyncio; trio sleep|
| Retry-After Hook Integration      | First-class Hook   | wait_exception     |
| Built-in Structured Logging       | structlog hook     | before_sleep_log   |
| Built-in Prometheus Metrics       | Counter hook       | Manual integration |
| Zero-Sleep Unit Test Mode         | set_testing(True)  | Manual mock        |
+-----------------------------------+--------------------+--------------------+
```

## Numbers and limits

All values are sourced from RFC specifications, library source code `(as of 2026-11)`, or measured in `labs/` with `uv run --frozen python` on macOS 27.3 arm64 (`uname -r` = `27.3.0`) under CPython `3.14.6`, calling `simulate_retry_storm(num_clients=100, outage_duration=1.0, base_backoff=0.1, cap_backoff=5.0, seed=42)` from the lab module.

| Metric / Parameter | Value / Range | Source / Authority | Notes |
|---|---|---|---|
| stamina default `wait_initial` | `0.1` s | `stamina 26.1.0 stamina/_core.py, retry_context` | Initial exponential backoff anchor |
| stamina default `wait_max` | `5.0` s | `stamina 26.1.0 stamina/_core.py, retry_context` | Ceiling applied after jitter; hook-returned delays bypass it |
| stamina default `wait_jitter` | `1.0` s | `stamina 26.1.0 stamina/_core.py, retry_context` | Upper bound for additive jitter noise |
| stamina default `attempts` | `10` | `stamina 26.1.0 stamina/_core.py, retry_context` | Maximum attempt count before reraise |
| stamina default `timeout` | `45.0` s | `stamina 26.1.0 stamina/_core.py, retry_context` | `stop_after_delay(timeout)` in `_make_stop`; checked after a failed attempt, so it does not cap an in-progress attempt or sleep |
| tenacity `_utils.MAX_WAIT` | `sys.maxsize / 2` = `4.611686018427388e+18` s on 64-bit CPython | `tenacity 9.2.1 tenacity/_utils.py, MAX_WAIT` | Default `max` of `wait_exponential`, `wait_random_exponential`, `wait_exponential_jitter`; effectively uncapped |
| RFC 9110 Retry-After minimum | `0` s | `RFC 9110 Section 10.2.3` | `delay-seconds = 1*DIGIT`, a non-negative decimal integer; past HTTP-dates clamp to 0 |
| Peak post-recovery requests per 0.1 s bucket | `100` exponential, `11` Full, `15` Decorrelated, `17` additive, `29` Equal | Measured in lab simulation (unlimited capacity) | Full Jitter cuts the recovery spike by 89% |
| Completion time with 20 requests per 0.1 s bucket capacity | `16.30` s exponential, `3.72` s Full, `2.85` s Equal, `2.73` s Decorrelated, `2.27` s additive | Measured in lab simulation (`server_capacity_per_bucket=20`) | Decorrelated finishes 6.0x sooner than un-jittered; a toy model, not Brooker's OCC simulator |
| Per-request retry limit | `3` attempts | Google SRE book, Handling Overload | "a per-request retry budget of up to three attempts" |
| Retry budget | `10%` (SRE per-client ratio); `20%` plus `10` retries/s over a `10` s TTL (Finagle `RetryBudget()`); `20%` of active plus pending requests, minimum concurrency `3` (Envoy `RetryBudget`) | Google SRE book; Finagle `RetryBudget.scala` (develop branch); Envoy `circuit_breaker.proto` `(as of 2026-11)` | Max retry traffic relative to total requests |
| HTTP-date resolution | `1` s | `RFC 9110 Section 5.6.7` | Bounds any `Date`-based skew correction; RFC 9110 defines no numeric skew tolerance |

## Portability

The portability matrix records compatibility across CPython interpreters, library point releases, ASGI servers, and HTTP protocol revisions.
Lab checks were paused by the user on 2026-11-11, so the verifier re-ran the lab only on the workspace interpreter; rows marked "drafter-reported" were not re-executed in verification, and the pinned matrix legs `3.12.16`, `3.14.10`, `3.15.2`, and `3.15.2t` were not run.
The retry code itself is interpreter-independent: `stamina` 26.1.0, `tenacity` 9.2.1, `httpx` 0.28.1, and `httpcore` 1.0.9 are all `py3-none-any` wheels (each `*.dist-info/WHEEL` in `labs/.venv`).

| Runtime / Component | Version Tested | Execution Status | Portability & Concurrency Caveats |
|---|---|---|---|
| CPython 3.12 | `3.12.13` | Drafter-reported passing | Not re-run in verification; pinned leg `3.12.16` not run |
| CPython 3.13 | `3.13.18` | Drafter-reported passing | Not re-run in verification |
| CPython 3.14 | `3.14.6` | Verified passing | Workspace interpreter (`labs/.python-version` = `3.14`); 7 passed in 0.33s on macOS 27.3 arm64 after the verifier's `parse_retry_after` fix |
| CPython 3.15 | `3.15.0b3` | Drafter-reported blocked | Drafter reported a dev-dependency import failure; not re-run, and pinned leg `3.15.2` not run |
| CPython 3.15 free-threaded | `3.15.0b3t` | Drafter-reported blocked | Not re-run; pinned leg `3.15.2t` not run |
| `stamina` | `26.1.0` | Verified passing | `Requires-Python: >=3.10`; sole dependency `tenacity`; async sleep dispatches via optional `sniffio` |
| `tenacity` | `9.2.1` | Verified passing | `Requires-Python: >=3.10`; the lab's `wait_decorrelated_jitter` keeps per-call state on `RetryCallState`, not on the shared strategy instance |
| `httpx` | `0.28.1` | Verified passing | `Requires-Python: >=3.8`; `follow_redirects=False` by default; exceptions map from `httpcore` 1.0.9 |
| Uvicorn | `0.54.0` | Installed, not exercised | Server choice does not change client retry logic; listed for the workspace matrix |
| Hypercorn | `0.18.0` | Installed, not exercised | HTTP/2, and HTTP/3 via `aioquic` (`1.7.2` installed) |
| Granian | `2.8.7` | Installed, not exercised | Rust-based HTTP/1.1 and HTTP/2 server |
| HTTP/1.1 Wire | RFC 9112 | Specification | A keep-alive connection closed before the response surfaces as `RemoteProtocolError("Server disconnected without sending a response.")` in `httpcore` 1.0.9; retry rules defer to RFC 9110 Section 9.2.2 `(RFC 9112 Section 9.3.1)` |
| HTTP/2 Framing | RFC 9113 | Specification | `REFUSED_STREAM` and streams above the `GOAWAY` last-stream-id were not processed and may be retried even for non-idempotent methods `(RFC 9113 Section 8.7)` |
| HTTP/3 over QUIC | RFC 9114 | Specification | `H3_REQUEST_REJECTED` means no application processing occurred and the request can be retried `(RFC 9114 Section 4.1.1)` |

## Worked example

The executable lab implementation is provided in [implementation](../labs/src/api_labs/f16_resilience_rate_limiting_and_idempotency/retry_jitter_stamina.py) and verified by unit tests in [test](../labs/tests/f16_resilience_rate_limiting_and_idempotency/test_retries_exponential_backoff_full_vs_decorrelated_jitter_and_stamina.py).

The following is a simplified excerpt of `retry_jitter_stamina.py` (comments, docstrings, the Equal and additive jitter helpers, the `retry_if_http_transient` tenacity predicate, and the `simulate_retry_storm` model are omitted, and some branches are merged), showing the retry classification, jitter calculations, and the `stamina` / `tenacity` integrations:

```python
"""Client retry engineering: safe status codes, exceptions, jitter models, stamina, and tenacity."""

from __future__ import annotations

import datetime as dt
import email.utils
import random
import time
from typing import TYPE_CHECKING

import httpx
from tenacity import RetryCallState
from tenacity.wait import wait_base

if TYPE_CHECKING:
    from collections.abc import Callable

IDEMPOTENT_HTTP_METHODS: frozenset[str] = frozenset(
    {"GET", "HEAD", "PUT", "DELETE", "OPTIONS", "TRACE"}
)

TRANSIENT_STATUS_CODES: frozenset[int] = frozenset({408, 429, 502, 503, 504})
NON_RETRYABLE_4XX_CODES: frozenset[int] = frozenset(
    {400, 401, 403, 404, 405, 409, 410, 411, 412, 413, 414, 415, 422}
)
_CUSTOM_DECORR_ATTR = "_tenacity_decorr_sleep"


def is_retryable_exception(
    exc: BaseException,
    method: str = "GET",
    has_idempotency_key: bool = False,
) -> bool:
    """Determine whether a network or transport exception is safe to retry."""
    method_upper = method.upper()
    is_idempotent = method_upper in IDEMPOTENT_HTTP_METHODS or has_idempotency_key

    if isinstance(exc, (httpx.ConnectError, httpx.ConnectTimeout)):
        return True
    if isinstance(exc, httpx.PoolTimeout):
        return True
    if isinstance(exc, (httpx.ReadTimeout, httpx.WriteTimeout, httpx.NetworkError)):
        return is_idempotent
    if isinstance(exc, httpx.RemoteProtocolError):
        return is_idempotent
    return False


def is_retryable_status_code(
    status_code: int,
    method: str = "GET",
    has_idempotency_key: bool = False,
) -> bool:
    """Classify whether an HTTP status code is safe to retry automatically."""
    method_upper = method.upper()
    is_idempotent = method_upper in IDEMPOTENT_HTTP_METHODS or has_idempotency_key

    if status_code in (408, 429):
        return True
    if status_code in (502, 503, 504):
        return is_idempotent
    if status_code == 500 or status_code in NON_RETRYABLE_4XX_CODES:
        return False
    return False


def parse_retry_after(
    header_value: str | None,
    now_timestamp: float | None = None,
) -> float | None:
    """Parse HTTP Retry-After header per RFC 9110 Section 10.2.3."""
    if not header_value:
        return None
    cleaned = header_value.strip()
    if not cleaned:
        return None
    if cleaned.isascii() and cleaned.isdigit():
        return float(int(cleaned))
    try:
        target_dt = email.utils.parsedate_to_datetime(cleaned)
        if target_dt.tzinfo is None:
            target_dt = target_dt.replace(tzinfo=dt.UTC)
        target_ts = target_dt.timestamp()
        current_ts = now_timestamp if now_timestamp is not None else time.time()
        return max(0.0, target_ts - current_ts)
    except (TypeError, ValueError):
        return None


def calculate_full_jitter(
    attempt: int,
    base: float = 0.1,
    cap: float = 10.0,
    factor: float = 2.0,
    rng: random.Random | None = None,
) -> float:
    """Marc Brooker (AWS 2015) Full Jitter backoff: Uniform(0, min(cap, base * factor^(n-1)))."""
    high = min(cap, base * (factor ** max(0, attempt - 1)))
    generator = rng if rng is not None else random
    return generator.uniform(0.0, high)


def calculate_decorrelated_jitter(
    prev_sleep: float,
    base: float = 0.1,
    cap: float = 10.0,
    rng: random.Random | None = None,
) -> float:
    """Marc Brooker (AWS 2015) Decorrelated Jitter: min(cap, Uniform(base, prev_sleep * 3))."""
    generator = rng if rng is not None else random
    upper = max(base, prev_sleep * 3.0)
    return min(cap, generator.uniform(base, upper))


class wait_decorrelated_jitter(wait_base):
    """Tenacity custom wait strategy implementing Decorrelated Jitter."""

    def __init__(self, base: float = 0.1, max: float = 10.0, rng: random.Random | None = None) -> None:
        self.base = base
        self.max = max
        self.rng = rng or random.Random()  # noqa: S311

    def __call__(self, retry_state: RetryCallState) -> float:
        prev_sleep = getattr(retry_state, _CUSTOM_DECORR_ATTR, self.base)
        sleep_val = calculate_decorrelated_jitter(
            prev_sleep=prev_sleep, base=self.base, cap=self.max, rng=self.rng
        )
        setattr(retry_state, _CUSTOM_DECORR_ATTR, sleep_val)
        return sleep_val


def create_stamina_http_backoff_hook(
    method: str = "GET",
    has_idempotency_key: bool = False,
) -> Callable[[Exception], bool | float]:
    """Create a stamina BackoffHook that extracts Retry-After or enforces safe retries."""

    def backoff_hook(exc: Exception) -> bool | float:
        if isinstance(exc, httpx.HTTPStatusError):
            status = exc.response.status_code
            if not is_retryable_status_code(
                status, method=method, has_idempotency_key=has_idempotency_key
            ):
                return False
            retry_after_hdr = exc.response.headers.get("retry-after")
            delay = parse_retry_after(retry_after_hdr)
            if delay is not None:
                return delay
            return True
        if isinstance(exc, httpx.HTTPError):
            return is_retryable_exception(
                exc, method=method, has_idempotency_key=has_idempotency_key
            )
        return False

    return backoff_hook
```

The test suite runs hermetically in pytest.
The execution output was captured by the verifier on macOS 27.3 arm64 (`uname -r` = `27.3.0`) under CPython `3.14.6`, after the `parse_retry_after` fix:

```
$ cd labs && uv run --frozen pytest tests/f16_resilience_rate_limiting_and_idempotency/test_retries_exponential_backoff_full_vs_decorrelated_jitter_and_stamina.py -v
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Retries-Exponential-Backoff-Full-vs-Decorrelated-Jitter-and-Stamina/verify/labs/.venv/bin/python
cachedir: .pytest_cache
hypothesis profile 'default'
rootdir: /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Retries-Exponential-Backoff-Full-vs-Decorrelated-Jitter-and-Stamina/verify/labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 7 items

tests/f16_resilience_rate_limiting_and_idempotency/test_retries_exponential_backoff_full_vs_decorrelated_jitter_and_stamina.py::test_is_retryable_exception_connect_vs_read_semantics PASSED [ 14%]
tests/f16_resilience_rate_limiting_and_idempotency/test_retries_exponential_backoff_full_vs_decorrelated_jitter_and_stamina.py::test_is_retryable_status_code_rfc_semantics PASSED [ 28%]
tests/f16_resilience_rate_limiting_and_idempotency/test_retries_exponential_backoff_full_vs_decorrelated_jitter_and_stamina.py::test_parse_retry_after_delay_seconds_and_http_date PASSED [ 42%]
tests/f16_resilience_rate_limiting_and_idempotency/test_retries_exponential_backoff_full_vs_decorrelated_jitter_and_stamina.py::test_jitter_algorithms_math_and_bounds PASSED [ 57%]
tests/f16_resilience_rate_limiting_and_idempotency/test_retries_exponential_backoff_full_vs_decorrelated_jitter_and_stamina.py::test_retry_storm_simulation_contention_reduction PASSED [ 71%]
tests/f16_resilience_rate_limiting_and_idempotency/test_retries_exponential_backoff_full_vs_decorrelated_jitter_and_stamina.py::test_tenacity_integration_with_decorrelated_jitter PASSED [ 85%]
tests/f16_resilience_rate_limiting_and_idempotency/test_retries_exponential_backoff_full_vs_decorrelated_jitter_and_stamina.py::test_stamina_integration_with_retry_after_hook PASSED [100%]

============================== 7 passed in 0.33s ===============================
```

## Pitfalls

> [!warning] Pitfall 1: Blind Retries of Non-Idempotent Mutations on Read Timeout
> **Trigger**: An HTTP client encounters `httpx.ReadTimeout` or `504 Gateway Timeout` while executing an unkeyed `POST /v1/payments` or `PATCH /v1/orders/123`.
> **Symptom**: The client retries the operation three times.
> The upstream service, having successfully executed the original request despite dropping the response, executes the mutation three additional times, causing duplicate customer credit card charges and inventory corruption.
> **Fix**: Enforce the RFC 9110 Section 9.2.2 rule in client middleware: never retry `POST` or `PATCH` on read timeouts unless the request includes a cryptographic or UUIDv4 `Idempotency-Key` header verified by the server.

> [!warning] Pitfall 2: Synchronized Retry Storm from Unjittered Exponential Backoff
> **Trigger**: A downstream microservice recovers after a 2-second database failover.
> Hundreds of microservice instances waiting on the dependency wake up simultaneously using deterministic exponential backoff.
> **Symptom**: Massive periodic traffic spikes crash the database connection pool immediately upon recovery, prolonging the outage and driving the cluster into a metastable failure loop.
> **Incident**: In the AWS summary of the 20 September 2015 DynamoDB event in US-East, a brief network disruption at 2:19am PDT made storage servers re-request their membership from the metadata service; slow responses made servers "retry these requests" and drop out, and "Unavailable servers continued to retry requests for membership data, maintaining high load on the metadata service" (AWS, "Summary of the Amazon DynamoDB Service Disruption and Related Impacts in the US-East Region").
> The summary does not say the retries lacked jitter; it shows the mechanism that makes synchronized or unbounded retries dangerous, retry load sustaining an overload after the trigger is gone.
> Bronson et al. formalize this as a metastable failure: in their example a 10 s switch outage at 280 QPS leaves a database that handles under 300 QPS needing 560 QPS of queries because every client retries once, so the system stays down "until the load is significantly reduced or the retry policy is changed" (HotOS 2021, Section 2.1).
> **Fix**: Replace deterministic backoff with Brooker's Full Jitter or Decorrelated Jitter.
> Ensure that initial sleep intervals and exponential ceilings are uniformly randomized across all callers.

> [!warning] Pitfall 3: Ignoring Retry-After Headers on 429 and 503 Responses
> **Trigger**: An ingress API gateway sheds load by returning `429 Too Many Requests` with `Retry-After: 60`.
> The client ignores the header and applies its internal 100ms backoff loop.
> **Symptom**: The client repeatedly pounds the rate limiter, exhausting its retry attempts within 500ms, failing the business transaction, and consuming the very quota the server asked it to let refill.
> **Fix**: Parse `Retry-After` (both `delay-seconds` and all three HTTP-date formats, `RFC 9110 Section 10.2.3`), clamp it to a client maximum and the remaining deadline, and suspend the retry loop for that duration.

> [!warning] Pitfall 4: Exponential Retry Amplification Across Microservice Call Trees
> **Trigger**: Service A calls Service B, which calls Service C, which calls Service D.
> Each of A, B, and C is configured with a naive "3 attempts" policy (1 try plus 2 retries).
> **Symptom**: When Service D suffers a transient glitch, Service C sends up to 3 requests to D for each call it receives.
> Service B makes up to 3 calls to C, so D sees up to 9 requests.
> Service A makes up to 3 calls to B, so D sees up to 27 requests for one user request.
> The Google SRE book states the general rule, that a request "may produce a number of attempts as large as the product of the number of attempts at each layer", with the example that three layers each issuing 3 retries (4 attempts) create 64 attempts (4^3) on the database (Google SRE book, Addressing Cascading Failures).
> **Incident**: The Google SRE book names this pattern as a recurring cause: "This pattern has contributed to several cascading failures", and its remedy when it happens is to "dramatically reduce or eliminate the load on the frontends until the retries stop and the backends stabilize" (Google SRE book, Addressing Cascading Failures, "Retries").
> **Fix**: Retry only "at the layer immediately above the layer that is rejecting them" (Google SRE book, Handling Overload), cap per-client retries with a budget such as the SRE book's 10% ratio, and propagate one absolute deadline down the call tree, for example gRPC's `grpc-timeout` header or Envoy's `x-envoy-expected-rq-timeout-ms`.

> [!warning] Pitfall 5: Infinite Retry Loops on Semantic Client Errors in Task Workers
> **Trigger**: An asynchronous background consumer (Celery or Dramatiq) fails while calling a third-party partner API that returns `400 Bad Request` or `422 Unprocessable Content`.
> **Symptom**: The worker retries indefinitely, flooding the queue with redeliveries, consuming worker threads, and generating millions of useless log entries for an unrecoverable payload error that never reaches the dead-letter queue.
> **Fix**: Explicitly classify `400`, `401`, `403`, `404`, and `422` as fatal exceptions that immediately abort execution and dead-letter the task without retrying.

## Security and robustness

### Threat Models and OWASP API Security
Client retry engineering directly intersects with **OWASP API Security Top 10 (2023) API4: Unrestricted Resource Consumption**.
Uncontrolled retry loops are functionally indistinguishable from distributed denial-of-service (DDoS) attacks.
When an API provider experiences CPU starvation, an uncoordinated fleet of clients retrying aggressively amplifies inbound volume exponentially, overwhelming network interfaces and exhausted thread pools.

From a defensive engineering perspective, API clients must implement a **Retry Budget**.
The Google SRE book retries a request "only as long as this ratio is below 10%" of a client's requests (Handling Overload); Finagle's default `RetryBudget()` allows about 20% of requests plus 10 retries per second over a 10-second window (`RetryBudget.scala`, develop branch); Envoy's cluster `RetryBudget` defaults to 20% of active plus pending requests with a minimum retry concurrency of 3 `(as of 2026-11)`.
When failures exceed the budget, the budget exhausts and subsequent failures fail fast instead of amplifying load; the SRE book reports the 10% budget reduces worst-case growth from just below 3x to about 1.1x.

### Credential and Sensitive Header Scrubbing Across Retries and Redirects
When a retry loop also follows redirects (`301 Moved Permanently`, `302 Found`, `307 Temporary Redirect`, `308 Permanent Redirect`), credentials can leak across origins.
`(RFC 9110 Section 15.4)` says a user agent automatically following a redirect should remove implementation-generated resource-specific fields such as `Authorization` and `Cookie`, and should "Consider removing header fields that were not automatically generated by the implementation" where there are security implications.
`httpx` 0.28.1 does not follow redirects unless `follow_redirects=True`; when it does, it drops `Authorization` on a cross-origin hop except a same-host `http` port 80 to `https` port 443 upgrade, and always drops `Cookie` so the cookie jar decides `(httpx 0.28.1 httpx/_client.py, BaseClient._redirect_headers)`.
It does not strip custom credential headers such as `X-API-Key`, so a retry wrapper that sends API keys in custom headers must disable redirects or scrub them itself, and must never re-attach scrubbed credentials on a cross-origin retry.

### Idempotency Replay Integrity
When pairing retries with an `Idempotency-Key` header, the client must persist the key with the request so that every retry sends the exact same key with the exact same payload; servers commonly fingerprint the payload (for example with SHA-256) to detect mismatches.
The IETF draft `draft-ietf-httpapi-idempotency-key-header-09` `(as of 2026-11)` recommends `400` when a required key is missing, `422 Unprocessable Content` when a key is reused with a different payload, and `409 Conflict` when a request with the same key is still being processed.
A client must therefore treat `409` and `422` on a keyed retry as signals, not as transient errors to retry blindly.

## The principal's view

At Staff and Principal level, retry policy is not an isolated implementation detail tucked inside a HTTP utility function; it is a distributed systems architecture decision that dictates whether an organization's microservices recover gracefully from incidents or collapse into metastable failure modes.

### In-Process Libraries vs Service Mesh Infrastructure
A critical architectural decision is choosing where retry logic belongs:
1. **In-Process Application Runtime (`stamina` / `tenacity`)**:
   Provides rich application context.
   The client can inspect specific business exceptions, deserialize JSON error envelopes, dynamically extract `Idempotency-Key` tokens from database transaction state, and respect domain-specific semantics.
   However, it creates language divergence: Go, Java, and Python services may configure conflicting backoff curves.
2. **Sidecar Infrastructure (Envoy Proxy / Linkerd)**:
   Enforces uniform, organization-wide resilience policies.
   Envoy handles retries, circuit breaking, and outlier detection with zero application code changes; its router retries with "a fully jittered exponential back-off algorithm" whose base interval defaults to 25ms and whose cap defaults to 10 times the base (250ms), and its `retry-on` policies include `connect-failure`, `refused-stream`, `reset-before-request`, and `gateway-error` (`502`, `503`, `504`, or no response) `(as of 2026-11)`.
   However, Envoy lacks deep domain awareness: it operates primarily on HTTP status codes and reset reasons, and a route's `retry_on` conditions apply regardless of method unless `retriable_request_headers` ("HTTP headers which must be present in the request for retries to be attempted") is set, for example to match `:method`; `num_retries` defaults to 1.

The recommended architectural standard employs a **Two-Tier Model**:
- The service mesh handles **provably-unprocessed retries**: failed TCP handshakes and TLS errors (`connect-failure`), HTTP/2 `REFUSED_STREAM` (`refused-stream`), and resets before the request was sent (`reset-before-request`), up to 2 times with Envoy's default jittered backoff.
- The in-process application library (`stamina`) handles **business-level retries**: managing `Idempotency-Key` propagation, parsing `Retry-After` headers, and evaluating domain-level transient errors.

### When NOT to Retry
A distinguished engineer knows when to turn retries off:
- **Streaming Responses**: Server-Sent Events (SSE), HTTP/1.1 chunked or HTTP/2 streaming bodies, and gRPC streaming cannot be retried at the transport layer mid-stream without application-level offset tracking.
- **Deadlines Exceeded**: If an edge caller propagates a 500ms budget (for example `grpc-timeout: 500m`), an internal service must never sleep 400ms on a retry backoff.
  Retrying when the upstream caller has already abandoned the connection burns cluster resources on "zombie" requests.
- **Asynchronous Messaging**: If work can be queued in Kafka, RabbitMQ, or AWS SQS, avoid synchronous HTTP retries entirely.
  Persist the message to durable storage and allow decoupled worker consumers to handle backoff and dead-lettering asynchronously.

## Interview questions

> [!question] L5: Predict the output and explain the behavior of tenacity with `wait_exponential` versus `wait_random_exponential`.
> Given the following tenacity configurations:
> Strategy A: `wait_exponential(multiplier=1, exp_base=2, min=0, max=10)`
> Strategy B: `wait_random_exponential(multiplier=1, exp_base=2, min=0, max=10)`
> What will be the exact wait intervals or bounds for attempts 1, 2, 3, and 4?
>
> > [!success]- Answer
> > Tenacity calls the wait strategy after attempt $n$ fails with `retry_state.attempt_number = n` and computes `multiplier * exp_base**(n - 1)` `(tenacity 9.2.1 tenacity/wait.py, wait_exponential.__call__)`.
> > Strategy A uses deterministic unjittered exponential backoff: after attempt 1 it waits 1.0s ($1 \cdot 2^0$), after attempt 2 it waits 2.0s ($1 \cdot 2^1$), after attempt 3 it waits 4.0s ($1 \cdot 2^2$), and after attempt 4 it waits 8.0s ($1 \cdot 2^3$); after attempt 5 it would be clamped to 10.0s.
> > Strategy B uses Full Jitter, `random.uniform(self.min, high)` on the same ceiling: after attempt 1 it waits a uniform random value in $[0.0, 1.0]$, then $[0.0, 2.0]$, $[0.0, 4.0]$, and $[0.0, 8.0]$.
> > Strategy A creates phase synchronization across multiple clients, whereas Strategy B spreads client wakeups flatly across the entire elapsed time window.
> >
> > Follow-up: Why does Strategy B allow wait times near zero even on attempt 4, and what alternative prevents this?

> [!question] L5: Why is `httpx.ConnectTimeout` safe to retry for a `POST` request, but `httpx.ReadTimeout` is unsafe?
>
> > [!success]- Answer
> > `ConnectTimeout` occurs during the TCP three-way handshake or TLS negotiation before any HTTP request bytes have been sent over the wire.
> > Because the server has not received or begun processing the request, repeating it guarantees zero duplicate execution.
> > `ReadTimeout` occurs after the client has transmitted the request body and is waiting for response bytes.
> > The server may have successfully processed the mutation, committed database updates, and dropped the connection only when sending the response.
> >
> > Follow-up: How does providing an `Idempotency-Key` header change the retry safety of `ReadTimeout` on `POST` requests?

> [!question] L6: Debug this API client: A Python client experiences intermittent failures when handling `429 Too Many Requests` responses with `Retry-After: Wed, 21 Oct 2026 07:28:00 GMT`.
> The client parses the header with `int(response.headers["Retry-After"])` and catches `ValueError`, falling back to a default 1-second sleep.
> Identify the two bugs in this implementation and specify the production fix.
>
> > [!success]- Answer
> > Bug 1: RFC 9110 Section 10.2.3 permits `Retry-After` to be either `delay-seconds` (`1*DIGIT`) or an absolute HTTP-date, which recipients must accept in IMF-fixdate and both obsolete formats (RFC 9110 Section 5.6.7).
> > Passing an HTTP-date string to `int()` raises `ValueError`, causing the client to discard the server's requested delay and retry in 1 second, triggering severe rate-limit penalties.
> > Bug 2: If the client converts the HTTP-date to a timestamp using local system time without accounting for clock skew between client and server, clock drift can cause premature retries or excessive delays.
> > The fix accepts only ASCII digits for `delay-seconds` (so `inf` or `1e9` cannot become a sleep), uses `email.utils.parsedate_to_datetime()` for the HTTP-date, treats a naive result as UTC, computes the delay as target minus the response's `Date` value, and clamps it to a client maximum.
> >
> > Follow-up: What should the client do if the computed `Retry-After` delay exceeds the caller's end-to-end deadline?

> [!question] L6: Explain the mathematical and operational differences between Brooker's Full Jitter and Decorrelated Jitter.
>
> > [!success]- Answer
> > Full Jitter computes $v = \min(M, B \cdot 2^{n-1})$ and returns $\text{Uniform}(0, v)$, yielding an expected wait of $v / 2$.
> > Decorrelated Jitter maintains state $S_{n-1}$ and computes $S_n = \min(M, \text{Uniform}(B, S_{n-1} \cdot 3))$, yielding, before the cap and conditional on $S_{n-1}$, an expected wait of $1.5 \cdot S_{n-1} + 0.5 \cdot B$.
> > Full Jitter has a lower bound of zero, permitting near-zero sleeps at high attempt numbers, whereas Decorrelated Jitter enforces a strict minimum floor of $B$.
> > Decorrelated Jitter decorrelates client sleep times from attempt count $n$; in Brooker's OCC simulation it made more calls than Full Jitter but finished slightly sooner ("The "Full Jitter" approach uses less work, but slightly more time").
> >
> > Follow-up: How does stamina 26.1.0's default backoff formula differ from both Full Jitter and Decorrelated Jitter?

> [!question] L6: How does stamina's testing mode work internally, and why is it critical for microservice test suites?
>
> > [!success]- Answer
> > `stamina.set_testing(True, attempts=n, cap=False)` stores a `_Testing(attempts, cap)` object on `CONFIG.testing` `(stamina 26.1.0 stamina/_config.py, set_testing)`.
> > `_RetryContextIterator._apply_maybe_test_mode_to_tenacity_kw` then replaces the stop condition with `stop_after_attempt(testing.get_attempts(...))`, and `_compute_backoff` and `_jittered_backoff_for_rcs` return exactly `0.0` seconds for every retry, including hook-provided `Retry-After` delays `(stamina 26.1.0 stamina/_core.py, _compute_backoff)`.
> > With `cap=True` (since 25.1.0) the user's own `attempts` is kept when it is lower than `n`.
> > This allows unit and integration test suites to execute the complete retry logic, verifying recovery and exception propagation without sleeping.
> > Without this capability, a test suite exercising 100 retry failure paths would sleep hundreds of seconds, destroying CI build speed.
> >
> > Follow-up: How do you completely deactivate stamina retries during performance profiling?

> [!question] L7: Design an end-to-end client retry architecture for a critical payment gateway service calling multiple downstream banks.
> How do you prevent retry amplification storms, handle mixed idempotent and non-idempotent endpoints, and manage deadline propagation?
>
> > [!success]- Answer
> > The architecture implements a client-side middleware pipeline composed of four stages: classification, budget enforcement, deadline management, and jittered execution.
> > Every outbound mutation generates a deterministic SHA-256 payload hash mapped to an `Idempotency-Key` header stored in local outbox storage.
> > A local token-bucket retry budget restricts retries to at most 10% of total outbound requests across a sliding 60-second window.
> > Context deadlines are propagated as one absolute deadline (gRPC `grpc-timeout`, or an internal header such as Envoy's `x-envoy-expected-rq-timeout-ms`), since HTTP has no standard request-deadline header; before any retry sleep, the client verifies that $T_{\text{sleep}} + T_{\text{est\_rtt}} < T_{\text{remaining\_deadline}}$, failing fast if the deadline would expire.
> > Backoff executes via Decorrelated Jitter respecting server `Retry-After` headers, with structured logging emitting Prometheus metrics for retry exhaustion.
> >
> > Follow-up: How would you coordinate circuit breaking with this retry pipeline to shed load before hitting downstream banks?

> [!question] L7: In a deep microservice call graph (Service A -> Service B -> Service C -> Service D), explain why naive retries cause metastable failure states.
> How do retry budgets, circuit breakers, and hedged requests interact to stabilize the system?
>
> > [!success]- Answer
> > Naive retries create multiplicative amplification ($A^L$, where $A$ is attempts per layer and $L$ is the number of retrying layers), so 3 attempts at each of A, B, and C turn one request into up to $27\times$ load on Service D, and the SRE book's 4 attempts across 3 layers give $64\times$.
> > Even after Service D's underlying issue resolves, the massive queue of retried requests keeps Service D's CPU and database at 100% utilization, preventing recovery in a self-sustaining metastable state.
> > Retry budgets bound retry traffic to a fixed fraction of requests; the SRE book reports that a 10% per-client budget reduces worst-case growth from just below 3x to about 1.1x, independent of how many requests fail.
> > Circuit breakers open when error rates cross thresholds, shedding traffic immediately and giving recovering services quiet intervals to clear work queues.
> > Hedged requests send speculative duplicate requests only at high percentiles (p95/p99) to mitigate tail latency without triggering exponential amplification loops.
> >
> > Follow-up: Why should retries generally be placed at the immediate caller of the failing dependency rather than at the root edge?

> [!question] L7: How should an HTTP client handle `500 Internal Server Error` versus `502 Bad Gateway` versus `504 Gateway Timeout` when communicating with an API supporting `Idempotency-Key`?
>
> > [!success]- Answer
> > On `500 Internal Server Error`, the client must treat the failure as an unhandled application bug and abort retries by default, unless specific error payloads indicate a transient database lock timeout.
> > On `502 Bad Gateway`, the proxy received an invalid response from the upstream (RFC 9110 Section 15.6.3), which does not prove the upstream did nothing; with an `Idempotency-Key`, the client safely retries after a Full Jitter backoff, reusing the same key.
> > On `504 Gateway Timeout`, the upstream server may still be executing the transaction; the client safely retries using the exact same `Idempotency-Key`, allowing the server's idempotency layer to return the cached result if execution succeeded or process the retry if it was never applied.
> > The client must never generate a new `Idempotency-Key` upon encountering `504`, as this would bypass deduplication and execute duplicate mutations.
> >
> > Follow-up: What status code should the server return if a client replays an `Idempotency-Key` while the original request is still actively executing?

## Related

Prerequisites: [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]]

Next: [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]]

See also: [[HTTP-Retries-and-Timeouts-with-curl]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/16-Asyncio-Deep-Dive]]

Across the vault: [[Retries-Backoff-and-Jitter]].

- Lab: `labs/tests/f16_resilience_rate_limiting_and_idempotency/test_retries_exponential_backoff_full_vs_decorrelated_jitter_and_stamina.py`

## Further reading

- [RFC 9110: HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.html)
  The definitive IETF specification for HTTP method idempotency (Section 9.2.2), status code definitions (Section 15), and Retry-After header semantics (Section 10.2.3).
- [RFC 9112: HTTP/1.1](https://www.rfc-editor.org/rfc/rfc9112.html)
  Section 9.3.1 on recovering from asynchronous close events on persistent connections, deferring retry conditions to RFC 9110 Section 9.2.2.
- [RFC 9113: HTTP/2](https://www.rfc-editor.org/rfc/rfc9113.html)
  Section 8.7 defines `REFUSED_STREAM` and `GOAWAY` as proof a request was not processed, the one case where even non-idempotent requests may be retried automatically.
- [RFC 9114: HTTP/3](https://www.rfc-editor.org/rfc/rfc9114.html)
  Section 4.1.1 defines `H3_REQUEST_REJECTED`, the HTTP/3 equivalent of `REFUSED_STREAM`.
- [RFC 6585: Additional HTTP Status Codes](https://www.rfc-editor.org/rfc/rfc6585.html)
  Section 4 defines `429 Too Many Requests`, whose `Retry-After` is optional (MAY).
- [Exponential Backoff And Jitter (Marc Brooker, AWS Architecture Blog, 2015)](https://aws.amazon.com/blogs/architecture/exponential-backoff-and-jitter/)
  The original comparison of no jitter, Full Jitter, Equal Jitter, and Decorrelated Jitter on a simulated OCC workload (4 March 2015).
- [aws-arch-backoff-simulator (Marc Brooker)](https://github.com/aws-samples/aws-arch-backoff-simulator/blob/master/src/backoff_simulator.py)
  The simulator behind the 2015 post; its `ExpoBackoff*` classes are the authoritative form of the jitter formulas.
- [Google SRE book: Handling Overload](https://sre.google/sre-book/handling-overload/) and [Addressing Cascading Failures](https://sre.google/sre-book/addressing-cascading-failures/)
  Source of the three-attempt per-request limit, the 10% per-client retry budget, and the 4^3 = 64 attempts amplification example.
- [AWS: Summary of the Amazon DynamoDB Service Disruption, US-East, 20 September 2015](https://aws.amazon.com/message/5467D2/)
  A first-party postmortem in which retrying clients sustained load on a recovering metadata service.
- [Metastable Failures in Distributed Systems (Bronson, Aghayev, Charapko, Zhu, HotOS 2021)](https://sigops.org/s/conferences/hotos/2021/papers/hotos21-s11-bronson.pdf)
  Section 2.1 models request retries as a failure-sustaining work amplifier and gives the 280 QPS to 560 QPS example.
- [draft-ietf-httpapi-idempotency-key-header](https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/)
  The `Idempotency-Key` field and its `400`, `409`, and `422` error semantics that make non-idempotent retries safe.
- [stamina Repository (Hynek Schlawack)](https://github.com/hynek/stamina/tree/26.1.0)
  Source code for stamina 26.1.0 detailing context manager iteration, additive backoff calculations, Prometheus/structlog hooks, and unit test modes.
- [tenacity Repository (Julien Danjou)](https://github.com/jd/tenacity/tree/9.2.1)
  Source code for tenacity 9.2.1 implementing wait_exponential, wait_random_exponential (wait_full_jitter), and composable stop/retry predicates.
- [httpx Repository (Encode)](https://github.com/encode/httpx/tree/0.28.1)
  Source code detailing client exception hierarchies, connection pool timeouts, and network error classification.
