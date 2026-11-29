---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9111.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://github.com/emmett-framework/granian/blob/v2.8.7/src/asgi/utils.rs"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://html.spec.whatwg.org/multipage/server-sent-events.html"
  - "https://datatracker.ietf.org/doc/draft-ietf-httpapi-ratelimit-headers/"
  - "https://developers.openai.com/api/docs/guides/rate-limits"
  - "https://developers.openai.com/api/reference/resources/chat"
  - "https://platform.claude.com/docs/en/api/rate-limits"
  - "https://platform.claude.com/docs/en/build-with-claude/streaming"
  - "https://platform.claude.com/docs/en/api/errors"
  - "https://arxiv.org/abs/2502.07776"
  - "https://nginx.org/en/docs/http/ngx_http_proxy_module.html"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://genai.owasp.org/llmrisk/llm102025-unbounded-consumption/"
  - "https://api-security.owasp.org/editions/2023/en/0xa4-unrestricted-resource-consumption"
  - "https://datatracker.ietf.org/doc/html/draft-ietf-httpapi-ratelimit-headers"
---

# System Design Drill (L7): Design an Enterprise AI/LLM Gateway with SSE Token Streaming, Pre-Flight TPM Admission, Semantic Caching, and Automatic Provider Failover

> [!summary] Claim
> An LLM gateway has exactly one irreversible moment, the first byte of the `200` response, so everything that can still change the status (quota admission, cache lookup, provider failover up to the first token) must happen before it, and everything after it (mid-stream failure, client disconnect, token accounting) must be settled by a path that runs on every exit.

Part of [Interview Drills and Design Reviews](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: reserve `estimated_prompt + max_tokens` from a per-tenant, per-model token bucket before dispatch, hold the response headers until a provider produces its first token, then relay SSE and settle the reservation against the usage the provider reports.
- Contract rule: a request that cannot be served is a status code (`429` with `Retry-After`, `503`, `502`, `422`) only before the first token; after it the only honest signal is an SSE `event: error` and a stream that ends without `[DONE]`.
- Trap: settlement placed in a generator `finally` does not run when the cancellation lands while the server is blocked in `send`, so the reservation leaks until the generator is finalized (measured below on Starlette 1.10.0); settle in the response's `__call__` `finally`.
- Portability fact: Uvicorn 0.54.0 and Granian 2.8.7 advertise ASGI `spec_version` `2.3` for HTTP and Hypercorn 0.18.0 advertises `2.1`, so Starlette 1.10.0 uses the task-group plus `listen_for_disconnect` path on all three, while a server advertising `2.4` or higher takes the `OSError` -> `ClientDisconnect` path with different timing; the lab tests both.
- When not to use it: a single provider with a flat per-request price needs a reverse proxy and a `RateLimit` header, not a gateway with a reservation ledger; and exact-prefix prompt caching at the provider is safer than a semantic cache for anything that carries money or identity.

## Mental model

```mermaid
sequenceDiagram
    participant C as Client
    participant G as Gateway
    participant L as TPM bucket
    participant K as Semantic cache
    participant P1 as Provider A
    participant P2 as Provider B
    C->>G: POST /v1/chat/completions (stream)
    G->>L: reserve(prompt_est + max_tokens)
    L-->>G: ok, or 429 + Retry-After
    G->>K: lookup(tenant, model, scope, text)
    K-->>G: miss
    G->>P1: stream(request)
    P1 --x G: 529 before first token
    G->>P2: stream(request)
    P2-->>G: first token
    Note over G,C: commit point: 200 + headers leave now
    G-->>C: data: chunk ... chunk
    P2-->>G: finish_reason + usage
    G->>L: settle(actual) refund the rest
    G-->>C: data: usage, data: [DONE]
```

The gateway reserves the worst case up front because the real cost is unknown until the stream ends, and a bucket that is only charged afterward lets one tenant start unbounded work.
The cache and the provider loop come before the commit point because both can still produce a clean status code; a provider that fails after the first token cannot be replaced without splicing two different generations, so that failure is surfaced as an in-band error event.
Settlement happens last and on every exit path, because the refund (and the overrun charge) is what makes the up-front reservation affordable.

## How it works

### The commit point decides the error model

An HTTP response is a status line, headers, then a body (RFC 9110 Section 15.3.1 defines `200 OK`).
In HTTP/1.1 the status line precedes the body on the wire, so a streaming gateway has a short, hard ordering problem: it must pick the status before it knows whether the model will answer.
The lab resolves it by not returning the `StreamingResponse` until `Gateway.open_upstream` has pulled the first chunk from some provider, bounded by `GatewayConfig.ttft_deadline_s`.
The cost is that a slow time to first token (TTFT) is invisible to the client: no headers, no bytes.
The alternative is to send `200` and an SSE comment immediately (the WHATWG authoring note recommends a comment line "every 15 seconds or so", WHATWG HTML Section 9.2.7), which buys keep-alive but permanently gives up the right to return `503` or fail over cleanly.
This is the central trade-off of the drill, and the answer depends on the TTFT distribution: for models whose TTFT is seconds, hold the headers; for reasoning models whose TTFT can be minutes, commit early and accept that provider failure is an `event: error`.

### Admission: reserve, relay, settle

Provider quotas are denominated in tokens per minute (TPM), and the provider counts differently from what the client sends:

- OpenAI documents that the rate limit "is calculated as the maximum of `max_tokens` and the estimated number of tokens based on the character count of your request" (OpenAI rate limits guide, as of 2026-11), so a generous `max_tokens` costs capacity even if the model stops early.
- Anthropic documents the opposite for output: output tokens per minute (OTPM) "are evaluated in real time as output tokens are produced, counting only the actual tokens generated", and `max_tokens` "does not factor into OTPM rate limit calculations"; input tokens per minute (ITPM) are estimated at the start and adjusted, and `cache_read_input_tokens` do not count (Anthropic rate limits, as of 2026-11).

A gateway that fronts both must therefore keep its own tenant-facing ledger independent of either provider's rule.
The lab's ledger is a continuously refilling token bucket per `(tenant, model)` (`TpmBucket`): capacity is the tenant's TPM, the refill rate is `capacity / 60` tokens per second, and the level is recomputed lazily from an injected clock, so there is no timer and the tests are deterministic.
Anthropic describes its own limiter the same way: "token bucket algorithm", capacity "continuously replenished up to your maximum limit, rather than being reset at fixed intervals" (Anthropic rate limits).

```python
@dataclass
class TpmBucket:
    capacity: int
    clock: Callable[[], float]
    level: float = field(init=False)
    stamp: float = field(init=False)

    def __post_init__(self) -> None:
        self.level = float(self.capacity)
        self.stamp = self.clock()

    @property
    def rate(self) -> float:
        return self.capacity / 60.0

    def _refill(self) -> None:
        now = self.clock()
        self.level = min(float(self.capacity), self.level + (now - self.stamp) * self.rate)
        self.stamp = now

    def available(self) -> float:
        self._refill()
        return self.level

    def try_reserve(self, amount: int) -> float:
        """Take `amount` or return the seconds until it would fit (0.0 means taken)."""
        self._refill()
        if self.level >= amount:
            self.level -= amount
            return 0.0
        return (amount - self.level) / self.rate

    def credit(self, amount: float) -> None:
        self._refill()
        self.level = min(float(self.capacity), self.level + amount)

    def debit(self, amount: float) -> None:
        """Charge an overrun; debt is bounded to one bucket so a tenant is never locked out."""
        self._refill()
        self.level = max(-float(self.capacity), self.level - amount)
```

`try_reserve` returns `0.0` when it took the tokens and otherwise the exact number of seconds until the bucket would hold enough.
That number becomes `Retry-After`, rounded up to whole seconds because the field is `delay-seconds = 1*DIGIT` (RFC 9110 Section 10.2.3); the test `test_retry_after_is_exactly_the_time_the_bucket_needs_to_refill` checks that waiting exactly the advertised time makes the same request succeed.
A request whose reservation exceeds the whole bucket can never succeed, so the lab answers `422` (RFC 9110 Section 15.5.21) without `Retry-After` rather than a `429` that would send the client into a retry loop that cannot end.

The reservation is `estimate_prompt_tokens(messages) + max_tokens`, where `max_tokens` is the request's value or `GatewayConfig.default_max_tokens`.
The effective value is written back into the request the provider sees (`request.model_copy(update={"max_tokens": ...})`); without that, a client that omits `max_tokens` would be admitted for 256 tokens and then served up to the provider default.
The prompt estimate is `ceil(characters / 4)`, a lab constant and not a measured ratio; production uses the provider tokenizer and treats the estimate as a bound to be corrected by the provider's reported `prompt_tokens`.

Settlement turns the reservation into the true charge:

```python
    def settle(self, reservation: Reservation, actual: int) -> bool:
        """Reconcile once: refund unused reservation or charge the overrun. Idempotent."""
        if reservation.settled:
            return False
        reservation.settled = True
        bucket = self._bucket(reservation.tenant, reservation.model)
        delta = reservation.amount - actual
        if delta > 0:
            bucket.credit(delta)
        elif delta < 0:
            bucket.debit(-delta)
        return True
```

`credit` refunds and is capped at capacity, so a refund after a long stream cannot push the bucket above its maximum (`test_refund_never_pushes_the_bucket_above_capacity`).
`debit` charges an overrun and floors the level at `-capacity`, so one runaway request creates at most one bucket of debt; the next admission then waits `(amount - level) / rate`, which the test `test_overrun_becomes_bounded_debt_that_delays_the_next_request` pins at 70 s for a 600 TPM tenant.
`Reservation.settled` makes `settle` idempotent, because the response has more than one path that can reach it (see disconnects).

### The 429 contract

A `429` is defined by RFC 6585 Section 4: the user sent too many requests in a given time, the representation SHOULD explain it, it MAY carry `Retry-After`, and responses with status `429` MUST NOT be stored by a cache.
The lab body is `application/problem+json` (RFC 9457 Section 3, with `type` and `status` per Sections 3.1.1 and 3.1.2) and adds OpenAI-style headers: `x-ratelimit-limit-tokens` and `x-ratelimit-remaining-tokens`, which are names OpenAI documents alongside `x-ratelimit-reset-tokens` and `Retry-After` (OpenAI rate limits guide).
The IETF `RateLimit` and `RateLimit-Policy` fields are still an Internet-Draft (`draft-ietf-httpapi-ratelimit-headers-12`, expiring 24 May 2027, as of 2026-11); it defines three quota units, `requests`, `content-bytes`, and `concurrent-requests`, and no token unit (draft Section 2.1.2; the Section 11.3 registry table spells the first one `request`, an inconsistency inside revision 12), so a TPM policy would need a new registration, which is why the lab does not emit it.
The draft also states that "Clients MUST NOT consider the available quota parameter (Section 3.1.1) as a service level agreement" (draft Section 9.3), which matches the lab: `x-ratelimit-remaining-tokens` is the level after this request's reservation and before its refund, so it is conservative by design.
See [[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]] for the header mechanics and [[Token-Aware-Rate-Limiting-Pre-Flight-Reservation-and-Post-Stream-Reconciliation]] for the Redis/Lua form of the same ledger.

A `Retry-After` is not always present: Anthropic documents a spend-cap `429` that "never" carries it, where retrying fails until access resumes (Anthropic rate limits, "Reaching your spend cap"); a gateway must not invent a hint for a condition the provider says cannot be waited out.

### SSE framing the gateway must get right

The event stream grammar is in WHATWG HTML Section 9.2.5: UTF-8, lines ended by CRLF, LF, or CR, a `data` field per line, and an event ended by a blank line.
Interpretation (Section 9.2.6): consecutive `data` lines are joined with LF, `event` sets the type, `id` sets the last event ID (ignored if it contains NULL), a comment line starts with `:`, and at end of file "any pending data must be discarded", so a trailing event without its blank line is never dispatched.
Two consequences drive the encoder:

```python
def sse_event(data: str, *, event: str | None = None, event_id: str | None = None) -> bytes:
    """Encode one event; every line break in `data` becomes its own `data:` field."""
    lines: list[str] = []
    for name, value in (("event", event), ("id", event_id)):
        if value is not None:
            if _LINE_BREAKS.search(value):
                raise ValueError(f"line break in SSE {name} field")
            lines.append(f"{name}: {value}")
    lines.extend(f"data: {part}" for part in _LINE_BREAKS.split(data))
    return ("\n".join(lines) + "\n\n").encode()
```

Every line break in `data` becomes its own `data:` field, so model output containing `\n\nevent: error` cannot terminate the event and forge a second one (`test_sse_data_with_line_breaks_cannot_forge_an_event` asserts the exact bytes), and a line break inside `event:` or `id:` is refused outright.
The lab serializes chunks as JSON, which already escapes newlines; the encoder is defense in depth for the `event` and `id` fields and for any non-JSON payload.

The chunk shape is OpenAI-style: content chunks with `choices[0].delta.content`, a chunk carrying `finish_reason`, an optional usage chunk, then `data: [DONE]`.
OpenAI documents that `stream_options: {"include_usage": true}` streams "an additional chunk" with usage before `data: [DONE]`, and that "If the stream is interrupted, you may not receive the final usage chunk" (OpenAI chat API reference, `stream_options.include_usage`, as of 2026-11).
Anthropic uses named events instead and its `message_delta` usage is cumulative (Anthropic streaming docs); a gateway that normalizes both must decide which wire format it exposes and translate in one place.
The lab always lets the provider report usage for billing and forwards the usage chunk to the client only when the client asked (`test_usage_chunk_reaches_the_client_only_when_requested_but_billing_always_runs`).

On HTTP/1.1 the body travels as chunked transfer coding, a "series of chunks, each with its own size indicator" (RFC 9112 Section 7.1); on HTTP/2 it is a sequence of `DATA` frames on one stream (RFC 9113 Sections 6.1 and 8.1).
Buffering anywhere in between destroys the streaming: nginx buffers proxied responses by default (`proxy_buffering on`) and honors a per-response `X-Accel-Buffering` header (nginx `ngx_http_proxy_module`), which the lab sets to `no`, together with `Cache-Control: no-cache, no-transform`; `no-transform` forbids intermediaries from transforming the content (RFC 9111 Section 5.2.2.6).

### Failover before the first token, never after

```python
    async def open_upstream(self, request: ChatRequest) -> Opened:
        """Try providers in order until one yields a first chunk inside the TTFT deadline."""
        retry_hint = 1.0
        for provider in self.routes[request.model]:
            breaker = self.breakers[provider.name]
            if not breaker.allow():
                continue
            stream = provider.stream(request)
            try:
                async with asyncio.timeout(self.config.ttft_deadline_s):
                    first = await anext(stream)
            except (ProviderError, TimeoutError, StopAsyncIteration) as exc:
                await _aclose(stream)
                breaker.record_failure()
                if isinstance(exc, ProviderError):
                    if not exc.retryable:
                        raise UpstreamRejected(str(exc)) from exc
                    retry_hint = max(retry_hint, exc.retry_after or 0.0)
                continue
            except BaseException:
                await _aclose(stream)
                raise
            breaker.record_success()
            return Opened(provider, stream, first)
        raise AllProvidersFailed(retry_hint)
```

Per provider, in order: skip it if its circuit breaker is open; start the stream; wait for the first chunk under `asyncio.timeout(ttft_deadline_s)`.
A retryable `ProviderError` (`429`, `500`, `502`, `503`, `504`, `529`), a TTFT timeout, or an empty stream closes that provider's stream, records a failure on its breaker, and moves on.
A non-retryable upstream `4xx` raises `UpstreamRejected` and becomes `502`: the gateway validated the request, so a provider `400` is more likely a gateway or schema bug than something a second vendor would fix, and failing over would hide it.
If every provider fails, the gateway returns `503` with `Retry-After` set to the largest retry hint seen (RFC 9110 Section 15.6.4 allows `Retry-After` on `503`) and releases the entire reservation.
`502` and `504` (RFC 9110 Sections 15.6.3 and 15.6.5) describe an invalid or late upstream response; the lab uses `503` for "no provider was able to answer in time" because the gateway itself is the service that is temporarily unable to fulfil the request.

Anthropic's own docs show why mid-stream failover is a different problem: with streaming, "an error can occur after the API returns a 200 response" (Anthropic errors page), and it arrives as `event: error` with, for example, an `overloaded_error` that "would normally correspond to an HTTP 529 in a non-streaming context" (Anthropic streaming docs, "Error events", as of 2026-11).
The lab does what a transparent gateway can do cheaply: it relays the tokens it already sent, then emits `event: error`, ends the stream without `[DONE]`, and settles the partial usage (`test_mid_stream_failure_is_an_sse_error_event_not_a_failover`).
A resuming design (re-issue the request to a second provider with the already-sent text as an assistant prefix) is possible but changes the generation distribution, doubles prompt cost, and breaks any client-visible `id` or logprob continuity; it belongs behind an explicit opt-in, not a default.

Circuit breaking is deliberately small here: `CircuitBreaker` opens after `threshold` consecutive failures, refuses calls until `cooldown`, then admits one probe per cooldown window (`test_circuit_breaker_skips_a_failing_provider_then_probes_after_cooldown`).
It records only first-token outcomes; mid-stream failures do not trip it in this lab, which is a limitation to fix in production.
See [[Circuit-Breakers-State-Machines-Half-Open-Probing-and-When-Not-to-Use-Them]] and [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]]: provider failover is a retry, and a gateway that retries on every provider on every request multiplies load on an already degraded fleet.

### Semantic caching

The cache key has two parts.
The scope is exact-match: `(tenant, model, temperature, hash(system prompt))`; everything that can change the answer other than the user turn must be in it.
The similarity part is a cosine score between a vector of the user turns and each stored vector in the same scope, with a hit when the best score is at least the threshold.
The lab uses a deterministic hashed bag-of-words embedding (256 dimensions, `blake2b`) so tests need no model; a production system uses a learned embedding and an ANN index, and inherits the same threshold problem.

The threshold problem is concrete: `"transfer 100 dollars to alice"` and `"transfer 900 dollars to alice"` share four of five words, and the lab measures their cosine as 0.8 (`test_similarity_threshold_decides_whether_100_and_900_dollars_are_the_same_question`).
At threshold 0.75 the second request is served the first request's answer; at 0.95 it is a miss.
A learned embedding will score such pairs high for the same reason, because numbers carry little semantic weight, so the policy answer is not a better threshold but a narrower domain: do not cache requests whose correctness depends on literals, identity, or time.

The lab's other cache rules are all tested: only `temperature == 0` is cacheable (a cached sample is one draw presented as the distribution); the scope includes the tenant (`test_cache_is_partitioned_by_tenant`); an entry is stored only after a stream completes with `finish_reason == "stop"` and provider usage (`test_partial_or_failed_streams_are_never_cached`); and a hit charges zero tokens, settling the reservation to `0` before replay.
Charging zero on a hit is a pricing policy, not a law; many deployments charge the prompt side or a flat fraction so the cache does not become a free quota bypass.

Cross-tenant sharing has a documented timing hazard, though in provider prompt caches rather than semantic caches: Gu et al. show that cached prompts are processed faster and that, if the cache is shared across users, an attacker can identify cached prompts from fast response times (arXiv 2502.07776, ICML 2025).
The same logic applies to a gateway cache that shares across tenants: a hit is observably faster than a miss, so sharing an entry across tenants leaks that someone asked something similar.

### Disconnects, cancellation, and who notices

Nothing notices a disconnected client unless something reads `receive`.
Uvicorn's `RequestResponseCycle.receive` returns `{"type": "http.disconnect"}` when the connection is lost or the response is complete (uvicorn 0.54.0 `uvicorn/protocols/http/h11_impl.py`, `RequestResponseCycle.receive`), and its `send` silently returns once `disconnected` is set (same file, `RequestResponseCycle.send`).
Starlette 1.10.0 chooses between two behaviors in `StreamingResponse.__call__` (`starlette/responses.py`):

- `asgi.spec_version >= 2.4`: `await self.stream_response(send)`, and an `OSError` from `send` becomes `ClientDisconnect`.
- Otherwise: an `anyio` task group (`create_collapsing_task_group` in `starlette/_utils.py`, a wrapper over `anyio.create_task_group`) runs `stream_response` and `listen_for_disconnect(receive)` concurrently, and whichever finishes cancels the other; then `background` runs.

Uvicorn 0.54.0 sets `"spec_version": "2.3"` for HTTP in `h11_impl.py`, `httptools_impl.py`, and the optional `zttp` implementations (`zttp_impl.py`, `zttp_h2_impl.py`); its `2.4` appears only in the WebSocket scopes.
Hypercorn 0.18.0 sets `"spec_version": "2.1"` in the HTTP scope (`hypercorn/protocol/http_stream.py`, `HTTPStream.handle`), and Granian 2.8.7 sets `"2.3"` in the shared scope builder (`src/asgi/utils.rs`, `build_scope_common!`, read at tag `v2.8.7` and visible as the string `spec_version` followed by `2.3` in the installed `_granian` extension).
Starlette compares the version as an integer tuple (`spec_version >= (2, 4)`), so none of the three servers advertises the value that selects the first path, and the second path is the live one on each of them (as of 2026-11).
The ASGI HTTP specification is the reason for the split: a `send()` on a closed connection should raise a server-specific subclass of `OSError`, which "was introduced in spec version 2.4" and is "not guaranteed, however, especially on older ASGI server implementations" (ASGI HTTP and WebSocket specification, "Disconnected Client - send exception").
`sse-starlette` 3.6.0 explicitly keeps the listener on every spec version, because the listener also flips `self.active` and drives `client_close_handler_callable` (module docstring, "Intentional divergence" point 1, `sse_starlette/sse.py`).

Three disconnect windows exist, and each needs its own mechanism:

1. Before the first token, while the gateway awaits a provider.
   Starlette is not listening yet, so the lab races `open_upstream` against a watcher on `request.receive` inside an `anyio` task group (`Gateway._open_unless_disconnected`); the loser is cancelled, the provider stream is closed under a shield, the whole reservation is released, and the handler returns a status only the access log will see (`test_disconnect_while_waiting_for_the_first_token_cancels_the_upstream_call`).
2. While streaming, on the `2.3` path: the task group cancels `stream_response`.
   If the cancellation lands while the gateway generator is awaiting the provider, `CancelledError` propagates through the provider's frame (its `finally` runs); if it lands while the server is awaiting `send`, the generator is merely suspended at `yield` and is not resumed.
3. While streaming, on the `2.4` path: nothing happens until the next `send` raises `OSError`; with a slow provider that can be a whole inter-token gap, which the test makes visible by asserting the task is still running after the disconnect and finishes only when the next token forces a write (`test_asgi_2_4_send_oserror_path_still_closes_upstream_and_settles`).

Below the ASGI layer the cancellation signal differs by HTTP version, and the gateway code does not change:

- HTTP/1.1: the client closes or resets the TCP connection, which Uvicorn's `RequestResponseCycle` turns into `http.disconnect`.
- HTTP/2: a client cancels one request with `RST_STREAM`, which "allows for immediate termination of a stream" and is "sent to request cancellation of a stream" (RFC 9113 Section 6.4); the response content is `DATA` frames on that stream (RFC 9113 Sections 6.1 and 8.1).
  Hypercorn 0.18.0 maps an `h2.events.StreamReset` to `_close_stream`, which hands `HTTPStream` a `StreamClosed` event, and `HTTPStream.handle` queues `http.disconnect` for the application (`hypercorn/protocol/h2.py`, `hypercorn/protocol/http_stream.py`).
- HTTP/3: a request stream is a client-initiated bidirectional QUIC stream (RFC 9114 Sections 4.1 and 6.1), the body is `DATA` frames (RFC 9114 Section 7.2.1), and "Clients cancel requests if the response is no longer of interest" by resetting the sending part and aborting reading on the receiving part, "RECOMMENDED" with error code `H3_REQUEST_CANCELLED` (RFC 9114 Section 4.1.1 and Section 8.1).
  In Hypercorn 0.18.0 `H3Protocol.handle` (`hypercorn/protocol/h3.py`) acts only on aioquic `HeadersReceived` and `DataReceived` events and has no `StreamReset` branch like the HTTP/2 handler; aioquic 1.7.2 `H3Connection._receive_stream_reset` clears the stream's receive state but this read found no path from it to `http.disconnect`.
  Treat an HTTP/3 client cancellation as not reliably surfacing to the ASGI application on that server until a test over a real QUIC client shows otherwise; the lab does not cover it.

The second window is the trap.
The measured experiment below (not part of the lab; Starlette 1.10.0, CPython 3.14.6, Darwin arm64) uses a `StreamingResponse` whose generator has a `finally`, a `receive` that completes after the first chunk, and a `send` that never completes:

```python
import asyncio
from starlette.responses import StreamingResponse

log: list[str] = []

async def gen():
    try:
        yield b"a"
        yield b"b"
    finally:
        log.append("generator finally ran")

async def main(blocked_send: bool) -> None:
    log.clear()
    resp = StreamingResponse(gen())
    disc = asyncio.Event()
    async def receive():
        await disc.wait()
        return {"type": "http.disconnect"}
    async def send(msg):
        if msg["type"] == "http.response.body" and msg.get("body"):
            if blocked_send:
                disc.set()
                await asyncio.Event().wait()   # backpressure: send never completes
            else:
                disc.set()
    scope = {"type": "http", "asgi": {"version": "3.0", "spec_version": "2.3"}}
    await resp(scope, receive, send)
    log.append("response returned")
    snapshot = list(log)
    await asyncio.sleep(0)
    await asyncio.sleep(0)
    print(f"blocked_send={blocked_send}: at return={snapshot} after 2 loop turns={log}")

asyncio.run(main(True))
asyncio.run(main(False))
```

```text
blocked_send=True: at return=['response returned'] after 2 loop turns=['response returned']
blocked_send=False: at return=['generator finally ran', 'response returned'] after 2 loop turns=['generator finally ran', 'response returned']
```

With `send` blocked, the response returned with the generator's `finally` not yet run; it would run only when the generator is finalized later (asyncio finalizes abandoned async generators through its asyncgen hooks, not at response return).
So the lab moves settlement out of the generator: `ReconcilingStreamingResponse.__call__` wraps `super().__call__` in `try/finally` and calls `StreamSession.finalize()` under `anyio.CancelScope(shield=True)`.

```python
class ReconcilingStreamingResponse(StreamingResponse):
    """A StreamingResponse whose settlement runs on every exit: done, disconnect, or error."""

    def __init__(self, session: StreamSession, headers: Mapping[str, str]) -> None:
        super().__init__(session.body(), media_type="text/event-stream", headers=headers)
        self.session = session

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        try:
            await super().__call__(scope, receive, send)
        finally:
            with anyio.CancelScope(shield=True):
                await self.session.finalize()
```

`finalize` is idempotent and does three things in a fixed order: close the upstream stream (shielded, because `await` inside an already-cancelled `anyio` scope raises again at the first checkpoint), compute the charge, and settle.

```python
    async def finalize(self) -> None:
        if self._finalized:
            return
        self._finalized = True
        try:
            await _aclose(self.opened.stream)
        finally:
            self.charged = self.actual_tokens()
            self.limiter.settle(self.reservation, self.charged)
            if self.completed and self.usage is not None and self.on_complete is not None:
                self.on_complete(tuple(self.texts), self.usage)
```

The charge when the stream was cut:

```python
    def actual_tokens(self) -> int:
        """Provider usage when reported; otherwise a lower bound from what we relayed."""
        if self.usage is not None:
            return self.usage.total
        return self.prompt_estimate + len(self.texts)
```

When the provider reported usage (a completed stream) the charge is the provider's number; otherwise it is the prompt estimate plus the chunks actually relayed.
That is a lower bound on what the provider generated, because tokens it produced between the last relay and the cancellation are unknowable; the gap is the price of not receiving the final usage chunk that OpenAI documents may be missing on interruption.
The relayed-chunk count equals the token count only because the lab's providers emit one token per chunk; real providers batch, so a real gateway counts with a tokenizer or the provider's incremental usage events.

### Putting the lifecycle together

`Gateway.handle` runs, in order: tenant check (`401`), model route check (`404`), reservation (`422` or `429`), cache lookup (hit: settle to `0`, replay), upstream open with disconnect race and failover (`499`/`503`/`502`, each releasing the reservation), then `StreamSession` and `ReconcilingStreamingResponse`.
Every early return after `reserve` calls `settle(reservation, 0)`, and the `except BaseException` branch does so before re-raising, so a cancelled handler cannot leak a reservation.
The `499` status is a non-registered code used only so the access log distinguishes this case; the client is gone and never sees it.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Status `429` responses and caches | MUST NOT be stored by a cache | RFC 6585 Section 4 |
| `Retry-After` syntax | `HTTP-date` or `delay-seconds = 1*DIGIT`; on `503` it is the expected unavailability | RFC 9110 Section 10.2.3 |
| SSE keep-alive comment cadence | "every 15 seconds or so" | WHATWG HTML Section 9.2.7 |
| sse-starlette default ping | 15 s (`EventSourceResponse.DEFAULT_PING_INTERVAL = 15`) | sse-starlette 3.6.0 `sse_starlette/sse.py` |
| OpenAI TPM accounting for `max_tokens` | `max(max_tokens, estimate from character count)` | OpenAI rate limits guide (as of 2026-11) |
| OpenAI ramp guidance | once traffic reaches 1M input TPM, grow by no more than 50% every 15 minutes (rule of thumb; the point varies by model) | OpenAI rate limits guide (as of 2026-11) |
| Anthropic OTPM accounting | actual generated tokens; `max_tokens` not counted | Anthropic rate limits (as of 2026-11) |
| Anthropic cache-aware ITPM example | 2,000,000 ITPM at 80% cache hit rate processes 10,000,000 total input tokens per minute | Anthropic rate limits (as of 2026-11) |
| IETF `RateLimit` draft | `draft-ietf-httpapi-ratelimit-headers-12`, expires 24 May 2027; no token quota unit | draft Sections 2.1.2, 11.3 (as of 2026-11) |
| Lab bucket refill | `capacity / 60` tokens per second; 6000 TPM = 100 tokens/s | `TpmBucket.rate` (arithmetic); the refill rate is checked at 600 TPM by `test_retry_after_is_exactly_the_time_the_bucket_needs_to_refill` |
| Lab honest `Retry-After` | 600 TPM, 500 reserved, 200 requested -> exactly 10 s | `test_retry_after_is_exactly_the_time_the_bucket_needs_to_refill` |
| Lab reservation arithmetic | 11-character prompt (3 tokens) + `max_tokens=100` reserves 103; 4 completion tokens settle to 7; refund 96 | `test_stream_end_to_end_reconciles_provider_usage` |
| Lab debt floor | `-capacity`; next 100-token request at 600 TPM waits 70 s | `test_overrun_becomes_bounded_debt_that_delays_the_next_request` |
| Lab cosine, `100` vs `900` dollars | 0.8 | `test_similarity_threshold_decides_whether_100_and_900_dollars_are_the_same_question` |
| Lab suite | 29 tests, 0.72 s wall time for one run (not a benchmark), CPython 3.14.6, macOS 27.3 (Darwin 27.3.0) arm64, 2026-11-28 | command in Worked example |

All "Lab" rows are deterministic arithmetic on an injected clock, not benchmarks; no throughput or latency figure is claimed.

## Portability

| Axis | Cell | Evidence |
| --- | --- | --- |
| CPython 3.14.6 (workspace venv) | lab passes, 29 tests | ran here; note the matrix names 3.14.10, which was not run |
| CPython 3.12.16, 3.13.18, 3.14.10, 3.15.2, 3.15.2t | not run | lab matrix checks were paused by the user on 2026-11-11; the lab uses `asyncio.timeout`, `anext`, and `anyio` 4.16.0 and the project floor is `>=3.12` |
| Free-threaded 3.15.2t | not run | lab matrix paused by the user on 2026-11-11; a search of `streaming_ai_gateway.py` for `threading`, `Lock(`, `to_thread`, `run_in_executor`, and `ThreadPool` found no match, so the lab keeps its state on one event loop, which is an argument and not a free-threaded run |
| Starlette 1.10.0 | two disconnect paths split at ASGI `spec_version` 2.4 | read `StreamingResponse.__call__` in `starlette/responses.py`; both paths exercised by tests |
| sse-starlette 3.6.0 | keeps `_listen_for_disconnect` on all spec versions; HEAD returns headers only | read `sse_starlette/sse.py` module docstring points 1 and 4 |
| Uvicorn 0.54.0 (h11, httptools, zttp) | HTTP `spec_version` `2.3`, so the task-group path; HTTP/2 needs `http="zttp"` and the separate `zttp` package | read the `"spec_version": "2.3"` line in `h11_impl.py`, `httptools_impl.py`, `zttp_impl.py`, and `zttp_h2_impl.py`, and `Config.load` in `uvicorn/config.py` |
| Hypercorn 0.18.0 | HTTP `spec_version` `2.1`, so the task-group path | `hypercorn/protocol/http_stream.py`, `HTTPStream.handle`; the same class serves `h11.py`, `h2.py`, and `h3.py` |
| Granian 2.8.7 | HTTP `spec_version` `2.3`, so the task-group path | `src/asgi/utils.rs` at tag `v2.8.7`, `build_scope_common!`, and the same strings in the installed `_granian` extension |
| HTTP/1.1 | chunked transfer coding | RFC 9112 Section 7.1 |
| HTTP/2 | `DATA` frames per stream; client cancellation is `RST_STREAM` | RFC 9113 Sections 6.1, 6.4, 8.1; Hypercorn 0.18.0 maps `StreamReset` to `http.disconnect` (`h2.py`, `http_stream.py`); no mapping was read for Granian or Uvicorn `zttp` |
| HTTP/3 over QUIC | `DATA` frames on a bidirectional QUIC request stream; cancellation is a stream reset with `H3_REQUEST_CANCELLED` | RFC 9114 Sections 4.1, 4.1.1, 6.1, 7.2.1, 8.1; Hypercorn 0.18.0 `h3.py` has no `StreamReset` branch (read, not run); no lab test uses HTTP/3 |

## Worked example

Implementation: [implementation](../labs/src/api_labs/f25_interview_drills_and_design_reviews/streaming_ai_gateway.py).
Test: [test](../labs/tests/f25_interview_drills_and_design_reviews/test_system_design_drill_multi_model_streaming_ai_gateway_with_tpm_quotas.py).
The implementation is 755 lines with no network and no wall clock: `FakeClock` drives the bucket and the circuit breaker, and `ScriptedProvider` is a deterministic upstream that records `calls`, `closed`, and `cancelled`.
The excerpts above are verbatim from the implementation file; the one below is a verbatim test.

The disconnect test is the one that matters: `httpx.ASGITransport` buffers the whole body before returning (it appends to `body_parts` and waits for `response_complete`, httpx 0.28.1 `httpx/_transports/asgi.py`), so it cannot observe a mid-stream disconnect, and the test drives the ASGI app directly.

```python
@pytest.mark.unit
@pytest.mark.asyncio
async def test_disconnect_mid_stream_cancels_upstream_and_settles_counted_tokens() -> None:
    gate: asyncio.Queue[str | None] = asyncio.Queue()
    provider = ScriptedProvider("p", gate=gate)
    rig = make_rig([provider])
    for token in ("a", "b", "c"):
        gate.put_nowait(token)
    run = await run_asgi(rig, payload(max_tokens=100), disconnect_after=3)
    assert run.status == 200
    assert len(run.chunks) == 3
    assert provider.cancelled is True
    assert provider.closed == 1
    session = rig.gateway.sessions[0]
    assert session.charged == 3 + 3  # estimate + three relayed tokens; no usage was ever reported
    assert rig.left() == pytest.approx(TENANT_TPM - 6)  # the other 97 reserved tokens came back
    await session.finalize()  # a second finalize must not refund again
    assert rig.left() == pytest.approx(TENANT_TPM - 6)
```

Captured run (the `tests/.../test_...py::` prefix is elided from each line, and `<job>` stands for the absolute job directory):

```text
$ cd labs && uv run --frozen pytest tests/f25_interview_drills_and_design_reviews/test_system_design_drill_multi_model_streaming_ai_gateway_with_tpm_quotas.py -v
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- <job>/labs/.venv/bin/python
cachedir: .pytest_cache
hypothesis profile 'default'
rootdir: <job>/labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 29 items

test_retry_after_is_exactly_the_time_the_bucket_needs_to_refill PASSED [  3%]
test_settle_refunds_the_unused_part_of_the_reservation PASSED [  6%]
test_settle_is_idempotent_so_a_double_finalize_cannot_double_refund PASSED [ 10%]
test_overrun_becomes_bounded_debt_that_delays_the_next_request PASSED [ 13%]
test_refund_never_pushes_the_bucket_above_capacity PASSED [ 17%]
test_estimate_is_a_character_heuristic_with_a_floor_of_one PASSED [ 20%]
test_stream_end_to_end_reconciles_provider_usage PASSED [ 24%]
test_usage_chunk_reaches_the_client_only_when_requested_but_billing_always_runs PASSED [ 27%]
test_missing_provider_usage_falls_back_to_counted_chunks PASSED [ 31%]
test_over_quota_returns_429_with_honest_retry_after_and_never_calls_a_provider PASSED [ 34%]
test_reservation_larger_than_the_bucket_is_422_not_a_retryable_429 PASSED [ 37%]
test_omitted_max_tokens_gets_the_default_and_the_provider_sees_the_cap PASSED [ 41%]
test_unknown_tenant_is_rejected_before_any_reservation PASSED [ 44%]
test_failure_before_the_first_token_fails_over_transparently_and_charges_once PASSED [ 48%]
test_ttft_deadline_turns_a_silent_primary_into_failover PASSED [ 51%]
test_all_providers_failing_is_503_with_retry_after_and_a_full_refund PASSED [ 55%]
test_non_retryable_upstream_4xx_does_not_fail_over PASSED [ 58%]
test_mid_stream_failure_is_an_sse_error_event_not_a_failover PASSED [ 62%]
test_circuit_breaker_skips_a_failing_provider_then_probes_after_cooldown PASSED [ 65%]
test_disconnect_mid_stream_cancels_upstream_and_settles_counted_tokens PASSED [ 68%]
test_asgi_2_4_send_oserror_path_still_closes_upstream_and_settles PASSED [ 72%]
test_disconnect_while_waiting_for_the_first_token_cancels_the_upstream_call PASSED [ 75%]
test_sse_data_with_line_breaks_cannot_forge_an_event PASSED [ 79%]
test_sse_event_name_with_a_line_break_is_refused PASSED [ 82%]
test_semantic_hit_skips_the_provider_and_costs_no_tokens PASSED [ 86%]
test_cache_is_partitioned_by_tenant PASSED [ 89%]
test_partial_or_failed_streams_are_never_cached PASSED [ 93%]
test_sampling_requests_bypass_the_cache PASSED [ 96%]
test_similarity_threshold_decides_whether_100_and_900_dollars_are_the_same_question PASSED [100%]

============================== 29 passed in 0.72s ==============================
```

Environment: CPython 3.14.6, pytest 9.2.0, macOS 27.3 (Darwin 27.3.0, arm64), 2026-11-28, rerun by the independent fact-check.
Lint and type checks were run once by the drafter on the two lab files only (`ruff format --check`, `ruff check`, `mypy`, and `pyright` passed); the fact-check did not rerun them because lab checks are paused.
Mutation checks were not run because the user paused lab checks on 2026-11-11, so the claim that each test fails when its mechanism is removed is argued from the assertions, not demonstrated; the `solid` status here rests on the note's accuracy, depth, and house style, not on a mutation result.

## Pitfalls

> [!warning] Settlement in a generator `finally`
> Trigger: the reservation is refunded in `finally` of the body generator.
> Symptom: a disconnect that arrives while the server is blocked in `send` leaves the reservation unsettled until the generator is finalized, so TPM stays debited for a stream nobody is reading; measured above on Starlette 1.10.0.
> Fix: settle in the response object's `__call__` `finally`, idempotently, with the upstream close under `anyio.CancelScope(shield=True)`.

> [!warning] Counting `max_tokens` as the price
> Trigger: charging the reservation and never refunding, or refunding on completion only.
> Symptom: clients that set `max_tokens=4096` as a safety margin exhaust their TPM with short answers and see `429` while real usage is a fraction of quota; OpenAI documents that `max_tokens` participates in its limit, so this is real at the provider too.
> Fix: refund `reserved - actual` on every exit, and publish guidance to size `max_tokens` near the expected output.

> [!warning] Trusting the final usage chunk
> Trigger: billing from the `usage` chunk only.
> Symptom: interrupted streams are never charged, because OpenAI documents that the final usage chunk may not arrive if the stream is interrupted; a client can disconnect right before it.
> Fix: fall back to counted relayed tokens (lab `actual_tokens`) and treat the gap as bounded leakage, not zero.

> [!warning] Retrying a spend-cap `429`
> Trigger: a uniform client or gateway retry policy on every `429`.
> Symptom: Anthropic documents that its spend-cap `429` carries no `retry-after` and that retrying, including SDK automatic retries, fails until access resumes, so the retries are pure amplification.
> Fix: classify `429` by body type and presence of `Retry-After`; do not fail over or retry on a quota condition that waiting cannot fix.

> [!warning] Silent buffering by an intermediary
> Trigger: an nginx or CDN hop with response buffering in front of the gateway.
> Symptom: the client sees the whole answer at once at the end; TTFT looks like total latency.
> Fix: send `X-Accel-Buffering: no` (honored by nginx per its proxy module docs), `Cache-Control: no-cache, no-transform`, and verify end to end with a real client rather than the in-process test.

> [!warning] Keep-alive and HEAD in SSE servers
> Trigger: a hand-rolled SSE endpoint on a plain `StreamingResponse` whose keep-alive loop sleeps for zero seconds, or a `GET` SSE route (Starlette also answers `HEAD` on it) that streams an endless generator on `HEAD`.
> Symptom: sse-starlette 3.6.0 documents both failures it guards against in `sse_starlette/sse.py`: a ping loop at interval zero is "a bare checkpoint" and "would busy-spin" (Issue #206, `_ping` docstring), and streaming on `HEAD` "never completes for an endless SSE generator, wedging keep-alive connections" (Issue #218, module docstring point 4).
> Fix: keep the keep-alive interval above zero and answer `HEAD` with headers and an empty body; in sse-starlette 3.6.0 `ping=0` disables pings entirely and `HEAD` already returns headers only, so the remaining risk with `ping=0` is idle-timeout disconnects, not a spin; the lab does not use `sse-starlette` and sends no keep-alive, which is a gap to close before production.

## Security and robustness

- OWASP API Security 2023 API4, Unrestricted Resource Consumption, is the category for a gateway that lets one tenant consume unbounded compute or money; its prevention points include "Configure spending limits for all service providers/API integrations" and billing alerts where limits are not possible, which for a gateway means limits on each upstream LLM account as well as on tenants, and the OWASP Top 10 for LLM Applications 2025 names the LLM form as LLM10, Unbounded Consumption, including "Denial of Wallet".
  The TPM reservation, the `max_tokens` cap, and the debt floor are the gateway-side controls; add per-tenant concurrency and a hard spend ceiling that fails closed.
- Tenant identity comes from a header in the lab for brevity; in production derive it from the authenticated credential, never from a client-chosen header, and include it in every cache scope and ledger key.
- Treat model output as data on the wire: the SSE encoder splits line breaks and refuses them in `event` and `id`, and the JSON serialization escapes the rest.
- A cache that is shared across tenants, or keyed without the system prompt and sampling parameters, serves one principal's answer to another; the scope tuple exists to prevent that, and a timing side channel remains even with correct scoping if entries are shared (arXiv 2502.07776).
- Do not log prompts or completions at the gateway by default; if the cache stores completions, apply the same retention and deletion rules as the source data.
- Fail closed on the ledger: an unknown tenant is `401` before any reservation, and a reservation larger than the bucket is `422` instead of an unbounded wait.
- Upstream credentials are per provider and must never be forwarded from the client; a `Retry-After` hint from one provider must not be reflected raw to a client for a different quota.
- Provider failover moves tenant data to a second vendor; for regulated tenants the route table must encode which providers are permitted, and failover must stay inside that set.

## The principal's view

The decision is where the system-wide token ledger lives and who owns the failure semantics.
Putting TPM admission, caching, and failover in one gateway gives one place to enforce tenant budgets and one dashboard for cost, at the price of a new tier on the critical path whose own availability and TTFT overhead every product inherits; the alternative, each team calling providers with an SDK, keeps latency minimal and makes spend, retries, and key rotation unmanageable.
The staff-level move is to keep the gateway thin: admission, routing, cancellation, and accounting are gateway concerns; prompt templates, guardrail policy, and evaluation belong to the teams that own the product.
Decide the commit-point policy per model class, not globally: hold the headers for fast models and commit early for slow reasoning models, and document that the second class cannot offer transparent failover.
Own the accounting invariant explicitly: at any time `reserved - settled` must equal the sum of in-flight reservations, and a leak in that identity is a revenue or availability incident, so alert on it.
Choose a different shape when there is one provider and flat pricing (a reverse proxy with `RateLimit` headers), when requests are offline (use a batch API with a quota on submissions), or when the cache would sit in front of identity-bearing prompts (use provider-side prompt caching with exact prefixes).
See [[The-Staff-Principal-and-Distinguished-API-Engineering-Bar]] for how this trade-off analysis is scored, and [[Multi-Tier-Rate-Limiting-Quotas-Concurrency-Limits-and-Cost-Budgets]] for composing TPM with request and concurrency limits.

## Interview questions

> [!question] L5: A client sets `max_tokens=4096` but the model answers in 50 tokens, so how should the gateway charge TPM and why reserve at all?
>
> > [!success]- Answer
> > Reserve `prompt_estimate + max_tokens` before dispatch, then settle to the provider-reported usage and refund the difference.
> > Reserving up front is what stops a tenant from starting unbounded work, because the real cost is unknown until the stream ends.
> > Refunding on every exit is what keeps the reservation from becoming the price.
> >
> > Follow-up: what happens to a tenant who sends 100 requests at once, each reserving 4096?

> [!question] L5: Why must the gateway return `429` before it starts streaming rather than inside the stream?
>
> > [!success]- Answer
> > The status line is sent with the first byte, and after that the status can no longer change.
> > A `429` after the first token is impossible, so quota admission must precede the commit point.
> > Mid-stream the only signal available is an `event: error`.
> >
> > Follow-up: how does the client tell a truncated stream from a finished one?

> [!question] L6: Predict the output of `sse_event("hi\n\nevent: error\ndata: pwned")`: what bytes does it return and how many events does an SSE parser see?
>
> > [!success]- Answer
> > The result is `b"data: hi\ndata: \ndata: event: error\ndata: data: pwned\n\n"`, a single event.
> > Each line break in the payload starts a new `data:` field, so the text `event: error` is only data and cannot forge an event.
> > The parser joins the data lines with LF into one `data` value (WHATWG HTML Section 9.2.6); the lab test `test_sse_data_with_line_breaks_cannot_forge_an_event` asserts these exact bytes.
> >
> > Follow-up: why does the encoder refuse line breaks in `event` and `id` instead of splitting them?

> [!question] L6: Debug this API: refunds are correct in tests but production TPM drifts downward during traffic spikes, and the handler refunds in a `finally` inside the response generator, so what is wrong?
>
> > [!success]- Answer
> > When a cancellation arrives while the server is blocked in `send` (backpressure), the generator is suspended at `yield` and its `finally` does not run when the response returns; it runs when the generator is finalized later.
> > Spikes mean slow clients and many blocked sends, so the leak scales with load.
> > Move settlement to the response's `__call__` `finally`, make it idempotent, and shield the upstream close.
> >
> > Follow-up: how would you alert on this class of leak?

> [!question] L6: After 40 tokens were already sent the primary provider returns `529`, so do you fail over?
>
> > [!success]- Answer
> > Not transparently: the client has seen 40 tokens and a `200`, and a second provider would produce a different continuation.
> > Emit `event: error`, end the stream without `[DONE]`, and settle the 40 tokens plus the prompt.
> > Resuming with the sent text as a prefix is an opt-in feature with its own cost and consistency risks.
> >
> > Follow-up: what telemetry would make you add the opt-in?

> [!question] L6: Why does the lab answer `422` with no `Retry-After` when a reservation exceeds the bucket, instead of `429`?
>
> > [!success]- Answer
> > A `429` tells the client waiting will help, and here it never will, because the bucket's capacity is smaller than the request.
> > `422` (RFC 9110 Section 15.5.21) says the request is semantically invalid for this tenant, which is true of a `max_tokens` above the plan.
> > Advertising a retry would create a loop that cannot end.
> >
> > Follow-up: how would you surface the maximum acceptable `max_tokens` to the client?

> [!question] L7+: Design the semantic cache so that a wrong hit costs at most a bounded, detectable error: what goes in the key and what do you refuse to cache?
>
> > [!success]- Answer
> > The scope must contain the tenant, model, sampling temperature, and a hash of the system prompt, and the similarity threshold applies only inside that scope.
> > Cache only deterministic (`temperature == 0`), completed, usage-reported streams, never partial ones.
> > Refuse requests whose answer depends on literals, identity, or time: the lab measures cosine 0.8 between `100 dollars` and `900 dollars`, and learned embeddings behave the same way.
> > Sample hits against fresh generations and alert on divergence.
> >
> > Follow-up: how do you prevent the cache from leaking across tenants through timing?

> [!question] L7+: Your gateway holds headers until the first token and product wants a reasoning model with a 90 s time to first token, so what changes?
>
> > [!success]- Answer
> > Holding headers for 90 s runs into every proxy and client idle timeout, so commit early with `200` and SSE comment keep-alives (WHATWG HTML Section 9.2.7 suggests about every 15 seconds).
> > That gives up status-code failover for this model class; failures become `event: error`, and the TTFT deadline becomes an in-band timeout.
> > Quota admission still happens before the commit.
> >
> > Follow-up: how do you keep the disconnect watcher working during the keep-alive phase?

> [!question] L7+: How do you prove the TPM ledger has no leaks under disconnects, provider errors, and gateway restarts?
>
> > [!success]- Answer
> > State the invariant: reserved minus settled equals the sum of live reservations, and every code path after `reserve` ends in `settle` exactly once.
> > In tests, drive each exit path (completion, mid-stream error, disconnect on both ASGI paths, all providers down, cancellation during TTFT) and assert the bucket level and `Reservation.settled`.
> > Across restarts, an in-memory reservation is lost, which errs toward over-admission; a Redis-backed ledger needs reservation expiry so a crashed gateway's holds time out.
> >
> > Follow-up: which direction should the expiry error, and what does that cost the tenant?

## Related

Prerequisites: [[System-Design-Drill-High-Fan-Out-Webhook-and-Event-Delivery-Platform]]

Next: [[System-Design-Drill-Ten-Year-API-Versioning-and-Zero-Downtime-Schema-Evolution-Engine]]

See also: [[System-Design-Drill-Multi-Tenant-Global-Rate-Limiter-and-Quota-Gateway]], [[Token-Aware-Rate-Limiting-Pre-Flight-Reservation-and-Post-Stream-Reconciliation]], [[Streaming-LLM-Token-APIs-SSE-Framing-Heartbeats-and-Mid-Stream-Errors]], [[Propagating-Client-Disconnects-to-Cancel-Upstream-GPU-Inference]], [[AI-Gateway-Engineering-Semantic-Caching-Provider-Fallbacks-and-Guardrail-Pipelines]], [[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]], [[Circuit-Breakers-State-Machines-Half-Open-Probing-and-When-Not-to-Use-Them]], [[Cancellation-Semantics-CancelledError-Swallowing-and-Shielded-Cleanup]], [[End-to-End-Backpressure-TCP-Windows-ASGI-Send-Await-and-Bounded-Queues]], [[Real-Time-Push-Protocols-Compared-WebSockets-vs-SSE-vs-HTTP-2-3-Streaming-vs-Long-Polling]], [[Uvicorn-Internals-Server-Lifecycle-Protocols-and-Flow-Control]]

- Lab: `labs/tests/f25_interview_drills_and_design_reviews/test_system_design_drill_multi_model_streaming_ai_gateway_with_tpm_quotas.py`

## Further reading

- RFC 9110 Sections 10.2.3, 15.5.21, 15.6.3 to 15.6.5: `Retry-After` and the status codes the gateway chooses between.
- RFC 6585 Section 4: the definition of `429` and the rule that it must not be cached.
- RFC 9457: problem details, the body shape for the gateway's error responses.
- RFC 9111 Section 5.2.2.6: `no-transform`, why streams should carry it.
- RFC 9112 Section 7.1, RFC 9113 Sections 6.1, 6.4, 8.1, and RFC 9114 Sections 4.1, 4.1.1, 7.2.1: how a token stream is framed and cancelled on HTTP/1.1, HTTP/2, and HTTP/3.
- ASGI HTTP and WebSocket specification, "Disconnected Client - send exception": why spec version 2.4 changes what `send` does after a disconnect.
- WHATWG HTML Section 9.2: the SSE grammar, interpretation rules, and the keep-alive authoring note.
- `draft-ietf-httpapi-ratelimit-headers` (as of 2026-11, revision 12): the in-progress standard for `RateLimit` and `RateLimit-Policy`.
- OpenAI rate limits guide and chat streaming reference: how `max_tokens` counts and when the usage chunk is missing.
- Anthropic rate limits, streaming, and errors pages: OTPM and cache-aware ITPM accounting, mid-stream `event: error`, and the spend-cap `429`.
- Gu et al., "Auditing Prompt Caching in Language Model APIs" (arXiv 2502.07776): the timing side channel that bounds how a cache may be shared.
- OWASP API Security 2023 API4 and OWASP LLM Top 10 2025 LLM10: the threat model for unbounded consumption.
- Starlette 1.10.0 `starlette/responses.py` (`StreamingResponse.__call__`) and uvicorn 0.54.0 `h11_impl.py` (`RequestResponseCycle.receive`, `send`): the source of the two disconnect paths.
