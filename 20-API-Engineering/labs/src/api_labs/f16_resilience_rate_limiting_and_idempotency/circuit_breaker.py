"""Sliding-window circuit breaker with half-open probe concurrency caps and tenant isolation."""

from __future__ import annotations

import asyncio
import math
import time
from collections import deque
from enum import StrEnum
from typing import TYPE_CHECKING, Any, NamedTuple, TypeVar

from starlette.responses import JSONResponse

if TYPE_CHECKING:
    from collections.abc import Callable, Coroutine

    from starlette.types import ASGIApp, Message, Receive, Scope, Send

T = TypeVar("T")


class CircuitState(StrEnum):
    """Finite state machine states for a circuit breaker."""

    CLOSED = "closed"
    OPEN = "open"
    HALF_OPEN = "half_open"


class CircuitBreakerOpenError(Exception):
    """Raised when an execution attempt is short-circuited by an open circuit."""

    def __init__(self, message: str, retry_after: float) -> None:
        super().__init__(message)
        self.message = message
        self.retry_after = retry_after


class ProbeConcurrencyExceededError(CircuitBreakerOpenError):
    """Raised when probe concurrency in half-open state reaches its configured limit."""


class CallOutcome(NamedTuple):
    """Outcome record of an individual execution attempt."""

    timestamp: float
    is_failure: bool


class SlidingWindow:
    """Sliding window recording call outcomes within a bounded count and time horizon."""

    def __init__(
        self,
        capacity: int = 100,
        time_horizon_seconds: float | None = None,
    ) -> None:
        if capacity <= 0:
            raise ValueError("capacity must be positive")
        self.capacity = capacity
        self.time_horizon_seconds = time_horizon_seconds
        self._buffer: deque[CallOutcome] = deque(maxlen=capacity)

    def record(self, is_failure: bool, timestamp: float | None = None) -> None:
        """Append a call outcome to the sliding window."""
        ts = timestamp if timestamp is not None else time.monotonic()
        self._buffer.append(CallOutcome(timestamp=ts, is_failure=is_failure))

    def _prune_expired(self, current_time: float) -> None:
        """Evict outcomes older than the time horizon if configured."""
        if self.time_horizon_seconds is None:
            return
        cutoff = current_time - self.time_horizon_seconds
        while self._buffer and self._buffer[0].timestamp < cutoff:
            self._buffer.popleft()

    def snapshot(self, current_time: float | None = None) -> tuple[int, int, float]:
        """Return (total_calls, failure_count, failure_rate)."""
        now = current_time if current_time is not None else time.monotonic()
        self._prune_expired(now)
        total = len(self._buffer)
        if total == 0:
            return 0, 0, 0.0
        failures = sum(1 for item in self._buffer if item.is_failure)
        rate = failures / total
        return total, failures, rate

    def clear(self) -> None:
        """Reset the sliding window contents."""
        self._buffer.clear()


class CircuitBreaker:
    """Async sliding-window circuit breaker with half-open probe concurrency caps."""

    def __init__(
        self,
        name: str = "default",
        failure_rate_threshold: float = 0.5,
        recovery_timeout: float = 30.0,
        min_volume_threshold: int = 10,
        half_open_max_probes: int = 1,
        half_open_success_threshold: int = 2,
        window_size: int = 100,
        window_duration_seconds: float | None = None,
        is_failure_predicate: Callable[[Exception | Any], bool] | None = None,
    ) -> None:
        if not 0.0 < failure_rate_threshold <= 1.0:
            raise ValueError("failure_rate_threshold must be in (0.0, 1.0]")
        if recovery_timeout <= 0.0:
            raise ValueError("recovery_timeout must be positive")
        if min_volume_threshold <= 0:
            raise ValueError("min_volume_threshold must be positive")
        if half_open_max_probes <= 0:
            raise ValueError("half_open_max_probes must be positive")
        if half_open_success_threshold <= 0:
            raise ValueError("half_open_success_threshold must be positive")

        self.name = name
        self.failure_rate_threshold = failure_rate_threshold
        self.recovery_timeout = recovery_timeout
        self.min_volume_threshold = min_volume_threshold
        self.half_open_max_probes = half_open_max_probes
        self.half_open_success_threshold = half_open_success_threshold
        self.is_failure_predicate = is_failure_predicate or self._default_is_failure

        self._window = SlidingWindow(
            capacity=window_size,
            time_horizon_seconds=window_duration_seconds,
        )
        self._state = CircuitState.CLOSED
        self._opened_at: float = 0.0
        self._lock = asyncio.Lock()

        # Half-open tracking
        self._half_open_active_probes: int = 0
        self._half_open_consecutive_successes: int = 0

    @staticmethod
    def _default_is_failure(result_or_exc: Exception | Any) -> bool:
        """Default failure classifier treating exceptions as failures."""
        return isinstance(result_or_exc, Exception)

    @property
    def state(self) -> CircuitState:
        """Current state of the circuit breaker taking cool-down timeout into account."""
        if self._state == CircuitState.OPEN:
            elapsed = time.monotonic() - self._opened_at
            if elapsed >= self.recovery_timeout:
                return CircuitState.HALF_OPEN
        return self._state

    def get_state(self) -> CircuitState:
        """Return the current dynamic state without property narrowing."""
        return self.state

    @property
    def opened_at(self) -> float:
        """Timestamp when the circuit last entered the OPEN state."""
        return self._opened_at

    def failure_rate(self) -> float:
        """Current failure rate over the active sliding window."""
        _, _, rate = self._window.snapshot()
        return rate

    async def _check_and_update_state(self, now: float) -> None:
        """Transition from OPEN to HALF_OPEN if the cool-down period has elapsed."""
        if self._state == CircuitState.OPEN:
            elapsed = now - self._opened_at
            if elapsed >= self.recovery_timeout:
                self._state = CircuitState.HALF_OPEN
                self._half_open_active_probes = 0
                self._half_open_consecutive_successes = 0

    async def acquire_permission(self) -> None:
        """Check if a call is permitted through the circuit or raise an exception."""
        async with self._lock:
            now = time.monotonic()
            await self._check_and_update_state(now)

            if self._state == CircuitState.OPEN:
                remaining = max(0.001, self.recovery_timeout - (now - self._opened_at))
                raise CircuitBreakerOpenError(
                    f"Circuit breaker '{self.name}' is OPEN",
                    retry_after=remaining,
                )

            if self._state == CircuitState.HALF_OPEN:
                if self._half_open_active_probes >= self.half_open_max_probes:
                    remaining = max(0.001, self.recovery_timeout - (now - self._opened_at))
                    msg = (
                        f"Circuit breaker '{self.name}' probe concurrency limit "
                        f"reached ({self.half_open_max_probes})"
                    )
                    raise ProbeConcurrencyExceededError(
                        msg,
                        retry_after=remaining,
                    )
                self._half_open_active_probes += 1

    async def record_result(self, result_or_exc: Exception | Any) -> None:
        """Record the outcome of an execution and update state transitions."""
        is_failure = self.is_failure_predicate(result_or_exc)
        async with self._lock:
            now = time.monotonic()
            await self._check_and_update_state(now)

            if self._state == CircuitState.HALF_OPEN:
                self._half_open_active_probes = max(0, self._half_open_active_probes - 1)
                if is_failure:
                    # Immediate trip back to OPEN upon any probe failure
                    self._state = CircuitState.OPEN
                    self._opened_at = now
                    self._half_open_consecutive_successes = 0
                else:
                    self._half_open_consecutive_successes += 1
                    if self._half_open_consecutive_successes >= self.half_open_success_threshold:
                        # Trial probes succeeded: close circuit and clear failure history
                        self._state = CircuitState.CLOSED
                        self._window.clear()
                        self._half_open_consecutive_successes = 0
                return

            if self._state == CircuitState.CLOSED:
                self._window.record(is_failure=is_failure, timestamp=now)
                total, _, rate = self._window.snapshot(current_time=now)
                if total >= self.min_volume_threshold and rate >= self.failure_rate_threshold:
                    self._state = CircuitState.OPEN
                    self._opened_at = now

    async def release_permission(self) -> None:
        """Return a half-open probe permit without recording an outcome.

        A call cancelled mid-flight (``asyncio.CancelledError`` is a ``BaseException``) is
        neither a success nor a failure; without this the permit leaks and a breaker whose
        ``half_open_max_probes`` is 1 rejects every later call forever.
        """
        async with self._lock:
            if self._state == CircuitState.HALF_OPEN:
                self._half_open_active_probes = max(0, self._half_open_active_probes - 1)

    async def call(
        self,
        func: Callable[..., Coroutine[Any, Any, T]],
        *args: Any,
        **kwargs: Any,
    ) -> T:
        """Execute an asynchronous function wrapped by this circuit breaker."""
        await self.acquire_permission()
        try:
            result = await func(*args, **kwargs)
        except Exception as exc:
            await self.record_result(exc)
            raise
        except BaseException:
            await asyncio.shield(self.release_permission())
            raise
        else:
            await self.record_result(result)
            return result

    def force_open(self) -> None:
        """Forcefully trip the circuit to OPEN state."""
        self._state = CircuitState.OPEN
        self._opened_at = time.monotonic()

    def force_closed(self) -> None:
        """Forcefully reset the circuit to CLOSED state."""
        self._state = CircuitState.CLOSED
        self._window.clear()
        self._half_open_active_probes = 0
        self._half_open_consecutive_successes = 0


class TenantCircuitBreakerRegistry:
    """Registry maintaining per-tenant isolated circuit breaker instances."""

    def __init__(self, breaker_factory: Callable[[str], CircuitBreaker] | None = None) -> None:
        def default_factory(tenant_name: str) -> CircuitBreaker:
            return CircuitBreaker(name=tenant_name)

        self._factory: Callable[[str], CircuitBreaker] = breaker_factory or default_factory
        self._breakers: dict[str, CircuitBreaker] = {}
        self._lock = asyncio.Lock()

    async def get(self, tenant_id: str) -> CircuitBreaker:
        """Retrieve or create an isolated circuit breaker for the given tenant ID."""
        async with self._lock:
            if tenant_id not in self._breakers:
                self._breakers[tenant_id] = self._factory(tenant_id)
            return self._breakers[tenant_id]

    def has_breaker(self, tenant_id: str) -> bool:
        """Check if a breaker exists for the given tenant ID."""
        return tenant_id in self._breakers


class CircuitBreakerMiddleware:
    """ASGI middleware short-circuiting requests with HTTP 503 when the circuit is open."""

    def __init__(
        self,
        app: ASGIApp,
        breaker: CircuitBreaker,
    ) -> None:
        self.app = app
        self.breaker = breaker

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        try:
            await self.breaker.acquire_permission()
        except CircuitBreakerOpenError as exc:
            retry_seconds = max(1, math.ceil(exc.retry_after))
            response = JSONResponse(
                status_code=503,
                content={
                    "type": "https://errors.example.com/circuit-breaker-open",
                    "title": "Service Unavailable",
                    "status": 503,
                    # Never echo exc.message: it names the internal dependency.
                    "detail": "The service is temporarily unavailable; retry after Retry-After.",
                },
                headers={
                    "Retry-After": str(retry_seconds),
                    "Content-Type": "application/problem+json",
                },
            )
            await response(scope, receive, send)
            return

        response_status_code: int = 500

        async def send_wrapper(message: Message) -> None:
            nonlocal response_status_code
            if message["type"] == "http.response.start":
                response_status_code = message["status"]
            await send(message)

        try:
            await self.app(scope, receive, send_wrapper)
        except Exception as exc:
            await self.breaker.record_result(exc)
            raise
        except BaseException:
            await asyncio.shield(self.breaker.release_permission())
            raise
        else:
            # Classify 5xx as failure, 4xx and 2xx/3xx as non-failure
            is_infra_failure = response_status_code >= 500
            pseudo_exc = RuntimeError(f"HTTP {response_status_code}") if is_infra_failure else None
            await self.breaker.record_result(pseudo_exc or response_status_code)
