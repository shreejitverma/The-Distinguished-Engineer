"""End-to-end deadline budget propagation and httpx timeout taxonomy.

Provides ASGI middleware, contextvars deadline propagation, dynamic timeout clamping,
and an httpx transport wrapper to enforce SLA budgets across distributed call graphs.
"""

from __future__ import annotations

import asyncio
import math
import re
import time
from collections.abc import AsyncIterator, Awaitable, Callable, Mapping, MutableMapping
from contextvars import ContextVar, Token
from typing import Any

import httpx

DEADLINE_HEADER = "x-request-deadline-ms"
ENVOY_EXPECTED_TIMEOUT_HEADER = "x-envoy-expected-rq-timeout-ms"
GRPC_TIMEOUT_HEADER = "grpc-timeout"

# gRPC PROTOCOL-HTTP2.md: TimeoutValue is a positive integer of at most 8 ASCII digits.
_GRPC_TIMEOUT_RE = re.compile(r"([0-9]{1,8})([HMSmun])")
_GRPC_UNIT_TO_MS = {
    "n": 1e-6,  # nanoseconds -> ms
    "u": 1e-3,  # microseconds -> ms
    "m": 1.0,  # milliseconds -> ms
    "S": 1000.0,  # seconds -> ms
    "M": 60000.0,  # minutes -> ms
    "H": 3600000.0,  # hours -> ms
}

ASGIApp = Callable[
    [
        MutableMapping[str, Any],
        Callable[[], Awaitable[MutableMapping[str, Any]]],
        Callable[[MutableMapping[str, Any]], Awaitable[None]],
    ],
    Awaitable[None],
]


class Deadline:
    """Monotonic deadline tracking an absolute point in time."""

    __slots__ = ("expires_at",)

    def __init__(self, expires_at: float) -> None:
        self.expires_at = expires_at

    @classmethod
    def from_timeout_seconds(cls, seconds: float) -> Deadline:
        return cls(expires_at=time.monotonic() + max(0.0, seconds))

    @classmethod
    def from_timeout_ms(cls, timeout_ms: float) -> Deadline:
        return cls.from_timeout_seconds(timeout_ms / 1000.0)

    def remaining_seconds(self) -> float:
        return max(0.0, self.expires_at - time.monotonic())

    def remaining_ms(self) -> int:
        return int(self.remaining_seconds() * 1000)

    def is_expired(self) -> bool:
        return time.monotonic() >= self.expires_at

    def __repr__(self) -> str:
        return f"Deadline(remaining={self.remaining_seconds():.3f}s)"


CURRENT_DEADLINE: ContextVar[Deadline | None] = ContextVar("current_deadline", default=None)


def get_current_deadline() -> Deadline | None:
    """Return the active deadline from the current async context."""
    return CURRENT_DEADLINE.get()


def set_current_deadline(deadline: Deadline | None) -> Token[Deadline | None]:
    """Set the active deadline in the current async context."""
    return CURRENT_DEADLINE.set(deadline)


def reset_current_deadline(token: Token[Deadline | None]) -> None:
    """Reset the active deadline in the current async context using a token."""
    CURRENT_DEADLINE.reset(token)


def parse_deadline_header(headers: Mapping[str, str]) -> float | None:
    """Extract a deadline budget in milliseconds from incoming request headers.

    Checks 'x-request-deadline-ms', 'x-envoy-expected-rq-timeout-ms', and 'grpc-timeout'.
    Non-numeric and non-finite values ('nan', 'inf', '1e999') are treated as absent.
    """
    for header_name in (DEADLINE_HEADER, ENVOY_EXPECTED_TIMEOUT_HEADER):
        val = headers.get(header_name)
        if val is not None:
            try:
                parsed = float(val.strip())
            except ValueError:
                continue
            if math.isfinite(parsed):
                return parsed

    grpc_val = headers.get(GRPC_TIMEOUT_HEADER)
    if grpc_val is not None:
        return parse_grpc_timeout(grpc_val)

    return None


def parse_grpc_timeout(val: str) -> float | None:
    """Parse a gRPC timeout value (e.g. '100m', '5S', '1M', '2H') into milliseconds.

    Enforces the PROTOCOL-HTTP2.md grammar: 1 to 8 ASCII digits, then one unit letter.
    """
    match = _GRPC_TIMEOUT_RE.fullmatch(val.strip())
    if match is None:
        return None
    return int(match.group(1)) * _GRPC_UNIT_TO_MS[match.group(2)]


def clamp_timeout(
    configured: httpx.Timeout | float | None,
    remaining_seconds: float,
) -> httpx.Timeout:
    """Clamp an httpx Timeout configuration so no phase exceeds remaining_seconds."""
    if configured is None:
        return httpx.Timeout(remaining_seconds)

    if isinstance(configured, (int, float)):
        return httpx.Timeout(min(float(configured), remaining_seconds))

    def _clamp_val(v: float | None) -> float | None:
        if v is None:
            return remaining_seconds
        return min(v, remaining_seconds)

    return httpx.Timeout(
        connect=_clamp_val(configured.connect),
        read=_clamp_val(configured.read),
        write=_clamp_val(configured.write),
        pool=_clamp_val(configured.pool),
    )


class DeadlineMiddleware:
    """ASGI middleware to enforce inbound deadline budgets and propagate them to context."""

    def __init__(
        self,
        app: ASGIApp,
        default_deadline_ms: float | None = None,
        max_deadline_ms: float | None = None,
    ) -> None:
        self.app = app
        self.default_deadline_ms = default_deadline_ms
        self.max_deadline_ms = max_deadline_ms

    async def __call__(
        self,
        scope: MutableMapping[str, Any],
        receive: Callable[[], Awaitable[MutableMapping[str, Any]]],
        send: Callable[[MutableMapping[str, Any]], Awaitable[None]],
    ) -> None:
        if scope.get("type") != "http":
            await self.app(scope, receive, send)
            return

        raw_headers = scope.get("headers", [])
        headers_dict: dict[str, str] = {}
        for k, v in raw_headers:
            headers_dict[k.decode("latin1").lower()] = v.decode("latin1")

        budget_ms = parse_deadline_header(headers_dict)
        if budget_ms is None and self.default_deadline_ms is not None:
            budget_ms = self.default_deadline_ms
        if budget_ms is not None and self.max_deadline_ms is not None:
            # An untrusted caller cannot buy more budget than the service ceiling.
            budget_ms = min(budget_ms, self.max_deadline_ms)

        if budget_ms is not None and budget_ms <= 0:
            # Deadline was already exhausted before request arrived
            await send(
                {
                    "type": "http.response.start",
                    "status": 504,
                    "headers": [
                        (b"content-type", b"application/json"),
                        (b"x-deadline-exceeded", b"true"),
                    ],
                }
            )
            await send(
                {
                    "type": "http.response.body",
                    "body": b'{"detail":"Gateway Timeout: Inbound deadline budget exhausted"}',
                    "more_body": False,
                }
            )
            return

        deadline = Deadline.from_timeout_ms(budget_ms) if budget_ms is not None else None
        token = set_current_deadline(deadline)
        try:
            await self.app(scope, receive, send)
        finally:
            CURRENT_DEADLINE.reset(token)


class DeadlineExceeded(httpx.TimeoutException):
    """The caller's overall deadline budget ran out; retrying cannot succeed.

    Subclasses httpx.TimeoutException so existing handlers still catch it, but it is
    not one of httpcore's phase timeouts, and is_timeout_retryable never retries it.
    """


class DeadlineBoundStream(httpx.AsyncByteStream):
    """Response body stream that fails once the overall deadline passes.

    httpx calls transport.handle_async_request, which returns after the response
    headers, and only then reads the body; a wrapper around handle_async_request alone
    does not bound a body that trickles in under the per-read idle timer.
    """

    def __init__(self, inner: httpx.AsyncByteStream, deadline: Deadline, url: httpx.URL) -> None:
        self._inner = inner
        self._deadline = deadline
        self._url = url

    async def __aiter__(self) -> AsyncIterator[bytes]:
        chunks = self._inner.__aiter__()
        while True:
            remaining = self._deadline.remaining_seconds()
            if remaining <= 0.0:
                msg = f"Overall request deadline exceeded while reading body: {self._url}"
                raise DeadlineExceeded(msg)
            try:
                async with asyncio.timeout(remaining):
                    chunk = await anext(chunks)
            except StopAsyncIteration:
                return
            except TimeoutError as exc:
                msg = f"Overall request deadline exceeded while reading body: {self._url}"
                raise DeadlineExceeded(msg) from exc
            yield chunk

    async def aclose(self) -> None:
        await self._inner.aclose()


def _clamp_phase(configured: float | None, remaining: float) -> float:
    """Clamp one phase timeout; None (unbounded) becomes the remaining budget."""
    if configured is None:
        return remaining
    return min(configured, remaining)


class DeadlineAwareTransport(httpx.AsyncBaseTransport):
    """Transport wrapper that clamps httpx timeouts and injects deadline headers."""

    def __init__(
        self,
        transport: httpx.AsyncBaseTransport,
        transit_buffer_ms: float = 5.0,
    ) -> None:
        self.inner_transport = transport
        self.transit_buffer_ms = transit_buffer_ms

    async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
        deadline = get_current_deadline()
        if deadline is None:
            return await self.inner_transport.handle_async_request(request)

        remaining = deadline.remaining_seconds()
        if remaining <= 0.0 or deadline.is_expired():
            raise DeadlineExceeded(
                f"Overall request deadline exceeded before dispatch: {request.url}"
            )

        # Inject remaining budget to downstream hop
        downstream_ms = max(0, int((remaining - (self.transit_buffer_ms / 1000.0)) * 1000))
        request.headers[DEADLINE_HEADER] = str(downstream_ms)

        # Clamp individual operation timeouts in extensions
        raw_timeouts = request.extensions.get("timeout", {})
        request.extensions["timeout"] = {
            phase: _clamp_phase(raw_timeouts.get(phase), remaining)
            for phase in ("connect", "read", "write", "pool")
        }

        # Bound the phase up to the response headers as one total deadline
        try:
            async with asyncio.timeout(remaining):
                response = await self.inner_transport.handle_async_request(request)
        except TimeoutError as exc:
            msg = f"Overall request deadline ({remaining:.3f}s) exceeded: {request.url}"
            raise DeadlineExceeded(msg) from exc

        # Bound the body too: httpx reads it after this method returns
        if isinstance(response.stream, httpx.AsyncByteStream):
            response.stream = DeadlineBoundStream(response.stream, deadline, request.url)
        return response

    async def aclose(self) -> None:
        await self.inner_transport.aclose()


def is_timeout_retryable(
    exc: Exception,
    method: str,
    has_idempotency_key: bool = False,
) -> bool:
    """Determine whether an httpx exception can be retried safely.

    - ConnectTimeout and PoolTimeout are always safe (no bytes sent to server).
    - ReadTimeout and WriteTimeout require an idempotent method or idempotency key.
    - DeadlineExceeded is never retryable: the overall budget is already spent.
    """
    if isinstance(exc, DeadlineExceeded):
        return False

    if isinstance(exc, (httpx.ConnectTimeout, httpx.PoolTimeout)):
        return True

    if isinstance(exc, (httpx.ReadTimeout, httpx.WriteTimeout, httpx.TimeoutException)):
        if has_idempotency_key:
            return True
        idempotent_methods = {"GET", "HEAD", "PUT", "DELETE", "OPTIONS", "TRACE"}
        return method.upper() in idempotent_methods

    return False
