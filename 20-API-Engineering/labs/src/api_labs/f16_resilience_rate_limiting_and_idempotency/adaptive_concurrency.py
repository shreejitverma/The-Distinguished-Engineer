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


class VegasLimiter:
    """TCP Vegas-inspired adaptive concurrency limiter.

    Estimates queue backlog by comparing actual sample RTT against the minimum
    unloaded baseline RTT (base_rtt). Expands concurrency when estimated queue
    is below alpha; contracts when estimated queue exceeds beta.
    """

    def __init__(
        self,
        initial_limit: float = 10.0,
        min_limit: float = 2.0,
        max_limit: float = 100.0,
        alpha: float = 3.0,
        beta: float = 6.0,
        step_size: float = 1.0,
        backoff_factor: float = 0.8,
    ) -> None:
        self._limit = float(initial_limit)
        self._min_limit = float(min_limit)
        self._max_limit = float(max_limit)
        self._alpha = float(alpha)
        self._beta = float(beta)
        self._step_size = float(step_size)
        self._backoff_factor = float(backoff_factor)
        self._base_rtt_ms: float | None = None

    @property
    def current_limit(self) -> float:
        """Return current float concurrency limit."""
        return self._limit

    @property
    def base_rtt_ms(self) -> float | None:
        """Return minimum observed RTT in milliseconds."""
        return self._base_rtt_ms

    def get_limit(self) -> float:
        """Return current limit ceiling."""
        return self._limit

    def update(
        self,
        sample_rtt_ms: float,
        inflight: int,
        did_drop: bool = False,
    ) -> float:
        """Update Vegas queue backlog estimate and adjust concurrency ceiling."""
        if did_drop:
            self._limit = max(self._min_limit, self._limit * self._backoff_factor)
            return self._limit

        if sample_rtt_ms <= 0.0:
            return self._limit

        if self._base_rtt_ms is None or sample_rtt_ms < self._base_rtt_ms:
            self._base_rtt_ms = sample_rtt_ms

        # Queue size = Limit * (1 - BaseRTT / SampleRTT)
        queue_size = self._limit * (1.0 - (self._base_rtt_ms / sample_rtt_ms))

        if queue_size <= self._alpha:
            self._limit = min(self._max_limit, self._limit + self._step_size)
        elif queue_size >= self._beta:
            self._limit = max(self._min_limit, self._limit - self._step_size)

        return self._limit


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
