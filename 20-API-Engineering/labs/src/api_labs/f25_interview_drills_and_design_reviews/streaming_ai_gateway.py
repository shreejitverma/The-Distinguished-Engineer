"""Lab: a multi-model streaming AI gateway with pre-flight TPM admission.

The gateway decides everything that can still change the HTTP status before the first byte of the
200 response: quota admission, cache lookup, and provider failover up to the first token.
After the first token the status line is committed, so a mid-stream failure becomes an SSE
`error` event, and the TPM reservation is settled exactly once against the tokens actually used.
No network, no wall clock (the clock is injected), deterministic providers.
"""

from __future__ import annotations

import asyncio
import contextlib
import hashlib
import itertools
import json
import math
import re
from collections import OrderedDict
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Annotated, Literal, Protocol

import anyio
from fastapi import FastAPI, Header, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field
from starlette.responses import Response, StreamingResponse

if TYPE_CHECKING:
    from collections.abc import AsyncIterator, Callable, Mapping, Sequence

    from starlette.types import Receive, Scope, Send

RETRYABLE_STATUSES = frozenset({429, 500, 502, 503, 504, 529})
CHARS_PER_TOKEN = 4  # heuristic only; a real gateway uses the provider tokenizer

# ---------------------------------------------------------------------------------------------
# Request model
# ---------------------------------------------------------------------------------------------


class ChatMessage(BaseModel):
    role: Literal["system", "user", "assistant"]
    content: str


class StreamOptions(BaseModel):
    include_usage: bool = False


class ChatRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    model: str
    messages: list[ChatMessage] = Field(min_length=1)
    max_tokens: int | None = Field(default=None, gt=0)
    temperature: float = Field(default=0.0, ge=0.0, le=2.0)
    stream: Literal[True] = True
    stream_options: StreamOptions = Field(default_factory=StreamOptions)


def estimate_prompt_tokens(messages: Sequence[ChatMessage]) -> int:
    """Character-count heuristic: admission needs an upper-ish bound before any tokenizer runs."""
    chars = sum(len(m.content) for m in messages)
    return max(1, math.ceil(chars / CHARS_PER_TOKEN))


# ---------------------------------------------------------------------------------------------
# TPM admission: a continuously refilling token bucket with reserve / settle
# ---------------------------------------------------------------------------------------------


class QuotaExceeded(Exception):
    def __init__(self, retry_after: float, limit: int, remaining: float) -> None:
        super().__init__("tpm quota exceeded")
        self.retry_after = retry_after
        self.limit = limit
        self.remaining = remaining


class RequestTooLarge(Exception):
    """The reservation is larger than the whole bucket: waiting can never help."""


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


@dataclass
class Reservation:
    tenant: str
    model: str
    amount: int
    settled: bool = False


class TpmLimiter:
    def __init__(self, tpm_by_tenant: Mapping[str, int], clock: Callable[[], float]) -> None:
        self._limits = dict(tpm_by_tenant)
        self._clock = clock
        self._buckets: dict[tuple[str, str], TpmBucket] = {}

    def knows(self, tenant: str) -> bool:
        return tenant in self._limits

    def limit(self, tenant: str) -> int:
        return self._limits[tenant]

    def _bucket(self, tenant: str, model: str) -> TpmBucket:
        key = (tenant, model)
        if key not in self._buckets:
            self._buckets[key] = TpmBucket(self._limits[tenant], self._clock)
        return self._buckets[key]

    def available(self, tenant: str, model: str) -> float:
        return self._bucket(tenant, model).available()

    def reserve(self, tenant: str, model: str, amount: int) -> Reservation:
        bucket = self._bucket(tenant, model)
        if amount > bucket.capacity:
            raise RequestTooLarge(f"reservation {amount} exceeds bucket {bucket.capacity}")
        wait = bucket.try_reserve(amount)
        if wait > 0.0:
            raise QuotaExceeded(wait, bucket.capacity, bucket.available())
        return Reservation(tenant, model, amount)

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


# ---------------------------------------------------------------------------------------------
# SSE framing
# ---------------------------------------------------------------------------------------------

_LINE_BREAKS = re.compile(r"\r\n|\r|\n")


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


SSE_KEEPALIVE = b": keep-alive\n\n"
SSE_DONE = sse_event("[DONE]")


# ---------------------------------------------------------------------------------------------
# Providers, failover, circuit breaker
# ---------------------------------------------------------------------------------------------


@dataclass(frozen=True)
class Usage:
    prompt_tokens: int
    completion_tokens: int

    @property
    def total(self) -> int:
        return self.prompt_tokens + self.completion_tokens


@dataclass(frozen=True)
class Chunk:
    text: str = ""
    finish_reason: str | None = None
    usage: Usage | None = None


class ProviderError(Exception):
    def __init__(self, status: int, retry_after: float | None = None) -> None:
        super().__init__(f"upstream status {status}")
        self.status = status
        self.retry_after = retry_after

    @property
    def retryable(self) -> bool:
        return self.status in RETRYABLE_STATUSES


class UpstreamRejected(Exception):
    """A non-retryable upstream 4xx: failing over would only hide a gateway bug."""


class AllProvidersFailed(Exception):
    def __init__(self, retry_after: float) -> None:
        super().__init__("all providers failed before the first token")
        self.retry_after = retry_after


class ClientGone(Exception):
    """The client disconnected before the first token."""


class Provider(Protocol):
    name: str

    def stream(self, request: ChatRequest) -> AsyncIterator[Chunk]: ...


@dataclass
class CircuitBreaker:
    threshold: int
    cooldown: float
    clock: Callable[[], float]
    failures: int = 0
    opened_at: float | None = None

    def allow(self) -> bool:
        """Closed: yes. Open: no until the cooldown, then one probe per cooldown window."""
        if self.opened_at is None:
            return True
        now = self.clock()
        if now - self.opened_at >= self.cooldown:
            self.opened_at = now
            return True
        return False

    def record_success(self) -> None:
        self.failures = 0
        self.opened_at = None

    def record_failure(self) -> None:
        self.failures += 1
        if self.failures >= self.threshold:
            self.opened_at = self.clock()


@dataclass
class ScriptedProvider:
    """Deterministic upstream. Counts calls, closes, and cancellations so tests can see them."""

    name: str
    tokens: Sequence[str] = ()
    fail_before_first: ProviderError | None = None
    fail_after: tuple[int, ProviderError] | None = None
    stall_before_first: bool = False
    report_usage: bool = True
    gate: asyncio.Queue[str | None] | None = None
    requests: list[ChatRequest] = field(default_factory=lambda: [])
    calls: int = 0
    closed: int = 0
    cancelled: bool = False

    async def stream(self, request: ChatRequest) -> AsyncIterator[Chunk]:
        self.calls += 1
        self.requests.append(request)
        emitted = 0
        try:
            if self.fail_before_first is not None:
                raise self.fail_before_first
            if self.stall_before_first:
                await asyncio.Event().wait()
            async for token in self._tokens():
                if self.fail_after is not None and emitted == self.fail_after[0]:
                    raise self.fail_after[1]
                emitted += 1
                yield Chunk(text=token)
            usage = (
                Usage(estimate_prompt_tokens(request.messages), emitted)
                if self.report_usage
                else None
            )
            yield Chunk(finish_reason="stop", usage=usage)
        except asyncio.CancelledError:
            self.cancelled = True
            raise
        finally:
            self.closed += 1

    async def _tokens(self) -> AsyncIterator[str]:
        if self.gate is None:
            for token in self.tokens:
                yield token
            return
        while (item := await self.gate.get()) is not None:
            yield item


# ---------------------------------------------------------------------------------------------
# Semantic cache (hashed bag-of-words embedding, deterministic, tenant-scoped)
# ---------------------------------------------------------------------------------------------

EMBED_DIM = 256


def embed(text: str) -> tuple[float, ...]:
    vec = [0.0] * EMBED_DIM
    for word in re.findall(r"[a-z0-9]+", text.lower()):
        digest = hashlib.blake2b(word.encode(), digest_size=4).digest()
        vec[int.from_bytes(digest, "big") % EMBED_DIM] += 1.0
    norm = math.sqrt(sum(v * v for v in vec)) or 1.0
    return tuple(v / norm for v in vec)


def cosine(a: tuple[float, ...], b: tuple[float, ...]) -> float:
    return sum(x * y for x, y in zip(a, b, strict=True))


@dataclass(frozen=True)
class CacheEntry:
    vector: tuple[float, ...]
    texts: tuple[str, ...]
    usage: Usage


class SemanticCache:
    def __init__(self, threshold: float, max_entries: int = 1024) -> None:
        self.threshold = threshold
        self.max_entries = max_entries
        self._entries: OrderedDict[tuple[str, ...], list[CacheEntry]] = OrderedDict()

    @staticmethod
    def scope(tenant: str, request: ChatRequest) -> tuple[str, ...]:
        """Everything that can change the answer, besides the user turn, belongs in the scope."""
        system = "\n".join(m.content for m in request.messages if m.role == "system")
        digest = hashlib.blake2b(system.encode(), digest_size=8).hexdigest()
        return (tenant, request.model, f"{request.temperature}", digest)

    @staticmethod
    def cacheable(request: ChatRequest) -> bool:
        return request.temperature == 0.0

    @staticmethod
    def key_text(request: ChatRequest) -> str:
        return "\n".join(m.content for m in request.messages if m.role != "system")

    def lookup(self, scope: tuple[str, ...], text: str) -> CacheEntry | None:
        vec = embed(text)
        best: CacheEntry | None = None
        best_score = self.threshold
        for entry in self._entries.get(scope, ()):
            score = cosine(vec, entry.vector)
            if score >= best_score:
                best, best_score = entry, score
        return best

    def store(self, scope: tuple[str, ...], text: str, texts: Sequence[str], usage: Usage) -> None:
        self._entries.setdefault(scope, []).append(CacheEntry(embed(text), tuple(texts), usage))
        while sum(len(v) for v in self._entries.values()) > self.max_entries:
            oldest = next(iter(self._entries))
            self._entries[oldest].pop(0)
            if not self._entries[oldest]:
                del self._entries[oldest]


# ---------------------------------------------------------------------------------------------
# The gateway
# ---------------------------------------------------------------------------------------------


@dataclass(frozen=True)
class GatewayConfig:
    ttft_deadline_s: float = 2.0
    default_max_tokens: int = 256


@dataclass
class Opened:
    provider: Provider
    stream: AsyncIterator[Chunk]
    first: Chunk


async def _aclose(stream: AsyncIterator[Chunk]) -> None:
    """Close an upstream stream even while the caller's cancel scope is already cancelled."""
    closer = getattr(stream, "aclose", None)
    if closer is not None:
        with anyio.CancelScope(shield=True), contextlib.suppress(Exception):
            await closer()


def chunk_json(request_id: str, model: str, text: str, finish: str | None) -> str:
    delta = {"content": text} if text else {}
    body = {
        "id": request_id,
        "object": "chat.completion.chunk",
        "model": model,
        "choices": [{"index": 0, "delta": delta, "finish_reason": finish}],
    }
    return json.dumps(body, separators=(",", ":"))


def usage_json(request_id: str, model: str, usage: Usage) -> str:
    body: dict[str, object] = {
        "id": request_id,
        "object": "chat.completion.chunk",
        "model": model,
        "choices": [],
        "usage": {
            "prompt_tokens": usage.prompt_tokens,
            "completion_tokens": usage.completion_tokens,
            "total_tokens": usage.total,
        },
    }
    return json.dumps(body, separators=(",", ":"))


class StreamSession:
    """Owns one admitted request: relays chunks, counts tokens, and settles exactly once."""

    def __init__(
        self,
        *,
        request: ChatRequest,
        request_id: str,
        opened: Opened,
        reservation: Reservation,
        limiter: TpmLimiter,
        prompt_estimate: int,
        on_complete: Callable[[Sequence[str], Usage], None] | None,
    ) -> None:
        self.request = request
        self.request_id = request_id
        self.opened = opened
        self.reservation = reservation
        self.limiter = limiter
        self.prompt_estimate = prompt_estimate
        self.on_complete = on_complete
        self.texts: list[str] = []
        self.usage: Usage | None = None
        self.finish: str | None = None
        self.error: ProviderError | None = None
        self.charged: int | None = None
        self._finalized = False

    async def body(self) -> AsyncIterator[bytes]:
        model = self.request.model
        chunk: Chunk | None = self.opened.first
        while chunk is not None:
            if chunk.text:
                self.texts.append(chunk.text)
                yield sse_event(chunk_json(self.request_id, model, chunk.text, None))
            if chunk.usage is not None:
                self.usage = chunk.usage
            if chunk.finish_reason is not None:
                self.finish = chunk.finish_reason
                yield sse_event(chunk_json(self.request_id, model, "", chunk.finish_reason))
            try:
                chunk = await anext(self.opened.stream, None)
            except ProviderError as exc:
                self.error = exc
                payload = {"error": {"type": "upstream_error", "status": exc.status}}
                yield sse_event(json.dumps(payload), event="error")
                return
        if self.usage is not None and self.request.stream_options.include_usage:
            yield sse_event(usage_json(self.request_id, model, self.usage))
        yield SSE_DONE

    @property
    def completed(self) -> bool:
        return self.finish == "stop" and self.error is None

    def actual_tokens(self) -> int:
        """Provider usage when reported; otherwise a lower bound from what we relayed."""
        if self.usage is not None:
            return self.usage.total
        return self.prompt_estimate + len(self.texts)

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


def problem(
    status: int, slug: str, title: str, detail: str, headers: Mapping[str, str] | None = None
) -> JSONResponse:
    """RFC 9457 problem details (`application/problem+json`)."""
    body = {
        "type": f"https://gateway.example/problems/{slug}",
        "title": title,
        "status": status,
        "detail": detail,
    }
    return JSONResponse(body, status, dict(headers or {}), media_type="application/problem+json")


class Gateway:
    def __init__(
        self,
        *,
        routes: Mapping[str, Sequence[Provider]],
        limiter: TpmLimiter,
        cache: SemanticCache | None = None,
        clock: Callable[[], float],
        config: GatewayConfig | None = None,
        breaker_threshold: int = 3,
        breaker_cooldown: float = 30.0,
    ) -> None:
        self.routes = routes
        self.limiter = limiter
        self.cache = cache
        self.config = config or GatewayConfig()
        self.breakers = {
            p.name: CircuitBreaker(breaker_threshold, breaker_cooldown, clock)
            for providers in routes.values()
            for p in providers
        }
        self.sessions: list[StreamSession] = []
        self._ids = itertools.count(1)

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

    async def _open_unless_disconnected(
        self, http_request: Request, request: ChatRequest
    ) -> Opened:
        """Race the TTFT wait against the client: nothing else notices a disconnect before bytes."""
        outcome: list[Opened | Exception] = []

        async with anyio.create_task_group() as group:

            async def opener() -> None:
                try:
                    outcome.append(await self.open_upstream(request))
                except Exception as exc:
                    outcome.append(exc)
                group.cancel_scope.cancel()

            async def watcher() -> None:
                while (await http_request.receive())["type"] != "http.disconnect":
                    pass
                group.cancel_scope.cancel()

            group.start_soon(opener)
            group.start_soon(watcher)

        if not outcome:
            raise ClientGone
        result = outcome[0]
        if isinstance(result, Exception):
            raise result
        return result

    async def handle(
        self, request: ChatRequest, tenant: str | None, http_request: Request
    ) -> Response:
        if tenant is None or not self.limiter.knows(tenant):
            return problem(401, "unknown-tenant", "Unknown tenant", "Send a valid x-tenant-id.")
        if request.model not in self.routes:
            return problem(404, "unknown-model", "Unknown model", request.model)

        max_tokens = request.max_tokens or self.config.default_max_tokens
        prompt_estimate = estimate_prompt_tokens(request.messages)
        try:
            reservation = self.limiter.reserve(tenant, request.model, prompt_estimate + max_tokens)
        except RequestTooLarge as exc:
            return problem(422, "request-too-large", "Reservation exceeds quota", str(exc))
        except QuotaExceeded as exc:
            retry = max(1, math.ceil(exc.retry_after))
            return problem(
                429,
                "tpm-quota-exceeded",
                "Tokens-per-minute quota exceeded",
                f"Retry in {retry}s.",
                {
                    "retry-after": str(retry),
                    "x-ratelimit-limit-tokens": str(exc.limit),
                    "x-ratelimit-remaining-tokens": str(max(0, int(exc.remaining))),
                },
            )

        effective = request.model_copy(update={"max_tokens": max_tokens})
        request_id = f"chatcmpl-lab-{next(self._ids)}"
        headers = {
            "cache-control": "no-cache, no-transform",
            "x-accel-buffering": "no",
            "x-ratelimit-limit-tokens": str(self.limiter.limit(tenant)),
            "x-ratelimit-remaining-tokens": str(
                max(0, int(self.limiter.available(tenant, request.model)))
            ),
        }

        scope = SemanticCache.scope(tenant, effective)
        key_text = SemanticCache.key_text(effective)
        if self.cache is not None and SemanticCache.cacheable(effective):
            hit = self.cache.lookup(scope, key_text)
            if hit is not None:
                self.limiter.settle(reservation, 0)
                return StreamingResponse(
                    self._replay(effective, request_id, hit),
                    media_type="text/event-stream",
                    headers={**headers, "x-gateway-cache": "hit"},
                )

        try:
            opened = await self._open_unless_disconnected(http_request, effective)
        except ClientGone:
            self.limiter.settle(reservation, 0)
            return Response(status_code=499)
        except AllProvidersFailed as exc:
            self.limiter.settle(reservation, 0)
            wait = str(max(1, math.ceil(exc.retry_after)))
            return problem(
                503,
                "providers-unavailable",
                "No provider answered",
                "Retry later.",
                {"retry-after": wait},
            )
        except UpstreamRejected as exc:
            self.limiter.settle(reservation, 0)
            return problem(502, "upstream-rejected", "Upstream rejected the request", str(exc))
        except BaseException:
            self.limiter.settle(reservation, 0)
            raise

        on_complete: Callable[[Sequence[str], Usage], None] | None = None
        if self.cache is not None and SemanticCache.cacheable(effective):
            cache = self.cache

            def store(texts: Sequence[str], usage: Usage) -> None:
                cache.store(scope, key_text, texts, usage)

            on_complete = store

        session = StreamSession(
            request=effective,
            request_id=request_id,
            opened=opened,
            reservation=reservation,
            limiter=self.limiter,
            prompt_estimate=prompt_estimate,
            on_complete=on_complete,
        )
        self.sessions.append(session)
        return ReconcilingStreamingResponse(
            session,
            {**headers, "x-gateway-provider": opened.provider.name, "x-gateway-cache": "miss"},
        )

    async def _replay(
        self, request: ChatRequest, request_id: str, hit: CacheEntry
    ) -> AsyncIterator[bytes]:
        for text in hit.texts:
            yield sse_event(chunk_json(request_id, request.model, text, None))
        yield sse_event(chunk_json(request_id, request.model, "", "stop"))
        if request.stream_options.include_usage:
            usage = Usage(hit.usage.prompt_tokens, 0)
            yield sse_event(usage_json(request_id, request.model, usage))
        yield SSE_DONE


def create_app(gateway: Gateway) -> FastAPI:
    app = FastAPI()

    @app.post("/v1/chat/completions")
    async def chat(  # pyright: ignore[reportUnusedFunction]
        body: ChatRequest,
        http_request: Request,
        x_tenant_id: Annotated[str | None, Header()] = None,
    ) -> Response:
        return await gateway.handle(body, x_tenant_id, http_request)

    return app
