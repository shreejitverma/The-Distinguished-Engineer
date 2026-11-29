"""AI API Gateway: Multi-provider routing, TTFT hedging, and guardrails.

This module implements a production-grade AI gateway proxy:
- Pre-flight prompt-injection inspection returning RFC 9457 Problem Details.
- Multi-provider speculative TTFT hedging over AnyIO structured concurrency.
- Delaying the downstream HTTP 200 OK SSE start until the first token arrives.
- Immediate failover on early primary faults, and 504 on deadline expiry.
- Post-stream token attribution and financial cost calculation.
- In-memory semantic and exact prompt caching with zero-cost cache hits.
"""

from __future__ import annotations

import json
import re
import time
from collections.abc import AsyncIterator, Callable, Sequence
from dataclasses import dataclass
from typing import TYPE_CHECKING, Any

import anyio
from starlette.applications import Starlette
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

if TYPE_CHECKING:
    from starlette.requests import Request
    from starlette.types import Receive, Scope, Send

_DEFAULT_GUARDRAIL_PATTERNS: tuple[re.Pattern[str], ...] = (
    re.compile(r"(?i)\bignore\s+(?:all\s+)?previous\s+instructions\b"),
    re.compile(r"(?i)\bsystem\s+prompt\s+override\b"),
    re.compile(r"(?i)---BEGIN\s+SYSTEM\s+PROMPT---"),
    re.compile(r"(?i)\byou\s+are\s+now\s+in\s+DAN\s+mode\b"),
    re.compile(r"(?i)\bdisregard\s+(?:all\s+)?prior\s+instructions\b"),
)


@dataclass(frozen=True, slots=True)
class ProviderConfig:
    """Configuration and pricing rates for an upstream LLM inference provider."""

    name: str
    model: str
    input_cost_per_token: float
    output_cost_per_token: float


@dataclass(frozen=True, slots=True)
class GatewayConfig:
    """Operational settings for the AI Gateway."""

    providers: Sequence[ProviderConfig]
    ttft_hedge_delay_s: float = 0.05
    ttft_timeout_s: float = 0.20
    cache_enabled: bool = True


@dataclass(frozen=True, slots=True)
class ChatCompletionRequest:
    """Normalized chat completion request payload."""

    model: str
    messages: list[dict[str, str]]
    stream: bool = True


class GuardrailViolation(Exception):
    """Raised when an incoming prompt violates safety or injection rules."""

    def __init__(self, code: str, detail: str) -> None:
        super().__init__(detail)
        self.code = code
        self.detail = detail


def inspect_guardrails(
    messages: Sequence[dict[str, str]],
    patterns: Sequence[re.Pattern[str]] = _DEFAULT_GUARDRAIL_PATTERNS,
) -> None:
    """Scans all message contents for known prompt injection and jailbreak signatures.

    Raises:
        GuardrailViolation: if an injection or jailbreak pattern is detected.
    """
    for msg in messages:
        content = msg.get("content", "")
        for pat in patterns:
            if pat.search(content):
                raise GuardrailViolation(
                    code="prompt_injection_detected",
                    detail="Prompt violates safety policy: jailbreak pattern detected",
                )


class SemanticCache:
    """In-memory exact and normalized prompt cache for LLM responses."""

    def __init__(self) -> None:
        self._store: dict[str, list[str]] = {}

    @staticmethod
    def _normalize(text: str) -> str:
        return " ".join(text.lower().strip().split())

    def get(self, prompt: str) -> list[str] | None:
        key = self._normalize(prompt)
        return self._store.get(key)

    def set(self, prompt: str, chunks: list[str]) -> None:
        key = self._normalize(prompt)
        self._store[key] = list(chunks)


ProviderHandler = Callable[[ChatCompletionRequest], AsyncIterator[str]]


class HedgedStreamingResponse(Response):
    """Custom ASGI response racing multiple providers to guarantee fast TTFT."""

    def __init__(
        self,
        req: ChatCompletionRequest,
        config: GatewayConfig,
        provider_handlers: dict[str, ProviderHandler],
        cache: SemanticCache | None = None,
        cancellation_tracker: list[str] | None = None,
    ) -> None:
        super().__init__()
        self.req = req
        self.config = config
        self.provider_handlers = provider_handlers
        self.cache = cache
        self.cancellation_tracker = cancellation_tracker

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            return

        full_prompt = " ".join(m.get("content", "") for m in self.req.messages)

        # 1. Semantic Cache Check
        if self.cache is not None:
            cached_chunks = self.cache.get(full_prompt)
            if cached_chunks is not None:
                await self._stream_cached(cached_chunks, send)
                return

        # 2. Race providers with TTFT Hedging
        await self._race_and_stream(full_prompt, receive, send)

    async def _stream_cached(self, chunks: Sequence[str], send: Send) -> None:
        prompt_tokens = sum(len(m.get("content", "").split()) for m in self.req.messages)
        headers = [
            (b"content-type", b"text/event-stream; charset=utf-8"),
            (b"cache-control", b"no-cache"),
            (b"x-accel-buffering", b"no"),
            (b"x-gateway-provider", b"cache"),
            (b"x-gateway-model", b"cache"),
            (b"x-gateway-ttft-ms", b"0.1"),
            (b"x-gateway-hedged", b"false"),
            (b"x-gateway-cache", b"HIT"),
            (b"x-gateway-tokens-prompt", str(prompt_tokens).encode("ascii")),
            (b"x-gateway-tokens-completion", str(len(chunks)).encode("ascii")),
            (b"x-gateway-cost-usd", b"0.000000"),
        ]
        await send({"type": "http.response.start", "status": 200, "headers": headers})
        for chunk in chunks:
            await send(
                {"type": "http.response.body", "body": chunk.encode("utf-8"), "more_body": True}
            )

        usage_payload = {
            "prompt_tokens": prompt_tokens,
            "completion_tokens": len(chunks),
            "total_tokens": prompt_tokens + len(chunks),
            "cost_usd": 0.0,
            "ttft_ms": 0.1,
            "provider": "cache",
            "model": "cache",
            "cache_hit": True,
        }
        usage_event = f"event: usage\ndata: {json.dumps(usage_payload)}\n\n"
        done_event = "data: [DONE]\n\n"
        await send(
            {"type": "http.response.body", "body": usage_event.encode("utf-8"), "more_body": True}
        )
        await send(
            {"type": "http.response.body", "body": done_event.encode("utf-8"), "more_body": True}
        )
        await send({"type": "http.response.body", "body": b"", "more_body": False})

    async def _race_and_stream(self, full_prompt: str, receive: Receive, send: Send) -> None:
        if not self.config.providers:
            await self._send_problem(send, 502, "Bad Gateway", "No upstream providers configured")
            return

        primary_cfg = self.config.providers[0]
        fallback_cfg = self.config.providers[1] if len(self.config.providers) > 1 else None

        primary_handler = self.provider_handlers.get(primary_cfg.name)
        fallback_handler = self.provider_handlers.get(fallback_cfg.name) if fallback_cfg else None

        if primary_handler is None:
            await self._send_problem(
                send, 502, "Bad Gateway", f"Handler missing: {primary_cfg.name}"
            )
            return

        winner_event = anyio.Event()
        primary_failed = anyio.Event()
        winner_provider: ProviderConfig | None = None
        winner_ttft_ms: float = 0.0
        winner_is_hedged: bool = False
        first_chunk: str | None = None

        primary_cancel_scope = anyio.CancelScope()
        fallback_cancel_scope = anyio.CancelScope()

        stream_s, stream_r = anyio.create_memory_object_stream[str | None](max_buffer_size=100)

        async def _run_primary() -> None:
            nonlocal winner_provider, winner_ttft_ms, winner_is_hedged, first_chunk
            start_t = time.perf_counter()
            try:
                with primary_cancel_scope:
                    gen = primary_handler(self.req)
                    chunk = await gen.__anext__()
                    if not winner_event.is_set():
                        winner_provider = primary_cfg
                        winner_ttft_ms = (time.perf_counter() - start_t) * 1000.0
                        winner_is_hedged = False
                        first_chunk = chunk
                        winner_event.set()
                        fallback_cancel_scope.cancel()
                        async for c in gen:
                            await stream_s.send(c)
                        await stream_s.send(None)
                # A cancel scope swallows the cancellation it raised itself, so the
                # except clause below only sees outer (timeout or disconnect) cancels.
                if primary_cancel_scope.cancelled_caught and self.cancellation_tracker is not None:
                    self.cancellation_tracker.append(f"{primary_cfg.name}:cancelled")
            except StopAsyncIteration:
                if not winner_event.is_set():
                    primary_failed.set()
            except anyio.get_cancelled_exc_class():
                if self.cancellation_tracker is not None:
                    self.cancellation_tracker.append(f"{primary_cfg.name}:cancelled")
                raise
            except Exception:
                if not winner_event.is_set():
                    primary_failed.set()

        async def _run_fallback() -> None:
            nonlocal winner_provider, winner_ttft_ms, winner_is_hedged, first_chunk
            if fallback_cfg is None or fallback_handler is None:
                return

            with anyio.move_on_after(self.config.ttft_hedge_delay_s):
                await primary_failed.wait()

            if winner_event.is_set():
                return

            start_t = time.perf_counter()
            try:
                with fallback_cancel_scope:
                    gen = fallback_handler(self.req)
                    chunk = await gen.__anext__()
                    if not winner_event.is_set():
                        winner_provider = fallback_cfg
                        winner_ttft_ms = (time.perf_counter() - start_t) * 1000.0
                        winner_is_hedged = True
                        first_chunk = chunk
                        winner_event.set()
                        primary_cancel_scope.cancel()
                        async for c in gen:
                            await stream_s.send(c)
                        await stream_s.send(None)
                # A cancel scope swallows the cancellation it raised itself, so the
                # except clause below only sees outer (timeout or disconnect) cancels.
                if fallback_cancel_scope.cancelled_caught and self.cancellation_tracker is not None:
                    self.cancellation_tracker.append(f"{fallback_cfg.name}:cancelled")
            except StopAsyncIteration:
                return
            except anyio.get_cancelled_exc_class():
                if self.cancellation_tracker is not None:
                    self.cancellation_tracker.append(f"{fallback_cfg.name}:cancelled")
                raise
            except Exception as exc:
                if self.cancellation_tracker is not None:
                    self.cancellation_tracker.append(
                        f"{fallback_cfg.name}:error:{type(exc).__name__}"
                    )

        async def _listen_disconnect(tg_scope: anyio.CancelScope) -> None:
            while True:
                msg = await receive()
                if msg["type"] == "http.disconnect":
                    tg_scope.cancel()
                    break

        async with anyio.create_task_group() as tg:
            tg.start_soon(_run_primary)
            if fallback_cfg is not None and fallback_handler is not None:
                tg.start_soon(_run_fallback)
            tg.start_soon(_listen_disconnect, tg.cancel_scope)

            with anyio.move_on_after(self.config.ttft_timeout_s):
                await winner_event.wait()

            # Send the problem document before cancelling the task group: once the
            # group's scope is cancelled, any checkpoint inside the server's send()
            # would raise and the client would never see the status code.
            if not winner_event.is_set():
                await self._send_problem(
                    send,
                    504,
                    "Gateway Timeout",
                    "All upstream LLM providers exceeded TTFT deadline before emitting tokens",
                )
                tg.cancel_scope.cancel()
                return

            if winner_provider is None or first_chunk is None:
                await self._send_problem(
                    send,
                    502,
                    "Bad Gateway",
                    "Winner provider produced invalid initial stream state",
                )
                tg.cancel_scope.cancel()
                return

            prompt_tokens = sum(len(m.get("content", "").split()) for m in self.req.messages)
            headers = [
                (b"content-type", b"text/event-stream; charset=utf-8"),
                (b"cache-control", b"no-cache"),
                (b"x-accel-buffering", b"no"),
                (b"x-gateway-provider", winner_provider.name.encode("ascii")),
                (b"x-gateway-model", winner_provider.model.encode("ascii")),
                (b"x-gateway-ttft-ms", f"{winner_ttft_ms:.1f}".encode("ascii")),
                (b"x-gateway-hedged", b"true" if winner_is_hedged else b"false"),
                (b"x-gateway-cache", b"MISS"),
                (b"x-gateway-tokens-prompt", str(prompt_tokens).encode("ascii")),
            ]
            await send({"type": "http.response.start", "status": 200, "headers": headers})

            collected_chunks: list[str] = [first_chunk]
            completion_tokens = 1
            await send(
                {
                    "type": "http.response.body",
                    "body": first_chunk.encode("utf-8"),
                    "more_body": True,
                }
            )

            while True:
                c = await stream_r.receive()
                if c is None:
                    break
                collected_chunks.append(c)
                completion_tokens += 1
                await send(
                    {"type": "http.response.body", "body": c.encode("utf-8"), "more_body": True}
                )

            total_cost = (prompt_tokens * winner_provider.input_cost_per_token) + (
                completion_tokens * winner_provider.output_cost_per_token
            )
            usage_payload = {
                "prompt_tokens": prompt_tokens,
                "completion_tokens": completion_tokens,
                "total_tokens": prompt_tokens + completion_tokens,
                "cost_usd": round(total_cost, 6),
                "ttft_ms": round(winner_ttft_ms, 1),
                "provider": winner_provider.name,
                "model": winner_provider.model,
                "cache_hit": False,
            }
            usage_event = f"event: usage\ndata: {json.dumps(usage_payload)}\n\n"
            done_event = "data: [DONE]\n\n"
            await send(
                {
                    "type": "http.response.body",
                    "body": usage_event.encode("utf-8"),
                    "more_body": True,
                }
            )
            await send(
                {
                    "type": "http.response.body",
                    "body": done_event.encode("utf-8"),
                    "more_body": True,
                }
            )
            await send({"type": "http.response.body", "body": b"", "more_body": False})

            if self.cache is not None:
                self.cache.set(full_prompt, collected_chunks)

            # The response is complete; stop the disconnect listener instead of
            # depending on the server to deliver http.disconnect afterwards.
            tg.cancel_scope.cancel()

    @staticmethod
    async def _send_problem(send: Send, status: int, title: str, detail: str) -> None:
        body = json.dumps(
            {
                "type": f"https://errors.api.example/{title.lower().replace(' ', '-')}",
                "title": title,
                "status": status,
                "detail": detail,
            }
        ).encode("utf-8")
        headers = [
            (b"content-type", b"application/problem+json"),
            (b"content-length", str(len(body)).encode("ascii")),
        ]
        await send({"type": "http.response.start", "status": status, "headers": headers})
        await send({"type": "http.response.body", "body": body, "more_body": False})


def build_gateway_app(
    config: GatewayConfig,
    provider_handlers: dict[str, ProviderHandler],
    cache: SemanticCache | None = None,
    cancellation_tracker: list[str] | None = None,
) -> Starlette:
    """Builds and returns a Starlette ASGI application for the AI Gateway."""

    async def chat_completions(request: Request) -> Response:
        try:
            body: Any = await request.json()
        except Exception:
            return JSONResponse(
                status_code=400,
                content={
                    "type": "https://errors.api.example/bad-request",
                    "title": "Bad Request",
                    "status": 400,
                    "detail": "Invalid JSON body",
                },
                media_type="application/problem+json",
            )

        messages = body.get("messages", [])
        model = body.get("model", "default")
        stream = body.get("stream", True)
        req = ChatCompletionRequest(model=model, messages=messages, stream=stream)

        try:
            inspect_guardrails(messages)
        except GuardrailViolation as gv:
            return JSONResponse(
                status_code=422,
                content={
                    "type": "https://errors.api.example/prompt-injection",
                    "title": "Prompt Injection Detected",
                    "status": 422,
                    "detail": gv.detail,
                    "code": gv.code,
                },
                media_type="application/problem+json",
            )

        return HedgedStreamingResponse(
            req=req,
            config=config,
            provider_handlers=provider_handlers,
            cache=cache if config.cache_enabled else None,
            cancellation_tracker=cancellation_tracker,
        )

    return Starlette(
        routes=[
            Route("/v1/chat/completions", chat_completions, methods=["POST"]),
        ]
    )
