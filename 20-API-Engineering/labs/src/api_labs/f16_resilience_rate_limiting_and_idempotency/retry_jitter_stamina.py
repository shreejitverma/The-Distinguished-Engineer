"""Client retry engineering: safe status codes, exceptions, jitter models, stamina, and tenacity.

Implements RFC 9110 idempotent request retry policies, network exception classifications,
Full Jitter, Equal Jitter, Decorrelated Jitter, Stamina additive jitter, and Retry-After parsing.
"""

from __future__ import annotations

import datetime as dt
import email.utils
import heapq
import random
import time
from dataclasses import dataclass, field
from typing import TYPE_CHECKING

import httpx
from tenacity import RetryCallState, retry_base
from tenacity.wait import wait_base

if TYPE_CHECKING:
    from collections.abc import Callable

# RFC 9110 Section 9.2.2: Idempotent Methods
IDEMPOTENT_HTTP_METHODS: frozenset[str] = frozenset(
    {"GET", "HEAD", "PUT", "DELETE", "OPTIONS", "TRACE"}
)

# RFC 9110 / RFC 6585 Transient Status Codes
TRANSIENT_STATUS_CODES: frozenset[int] = frozenset({408, 429, 502, 503, 504})

# Permanent Client Errors that must NEVER be retried automatically
NON_RETRYABLE_4XX_CODES: frozenset[int] = frozenset(
    {400, 401, 403, 404, 405, 409, 410, 411, 412, 413, 414, 415, 422}
)

_CUSTOM_DECORR_ATTR = "_tenacity_decorr_sleep"


def is_retryable_exception(
    exc: BaseException,
    method: str = "GET",
    has_idempotency_key: bool = False,
) -> bool:
    """Determine whether a network or transport exception is safe to retry.

    Under RFC 9110 Section 9.2.2, connection-level failures occurring before any
    request bytes are processed by the remote peer are safe for all methods.
    Read timeouts and protocol teardowns mid-transmission are unsafe for
    non-idempotent methods (POST, PATCH) unless an Idempotency-Key is present.
    """
    method_upper = method.upper()
    is_idempotent = method_upper in IDEMPOTENT_HTTP_METHODS or has_idempotency_key

    # Connection failures before wire transmission: safe across all methods
    if isinstance(exc, (httpx.ConnectError, httpx.ConnectTimeout)):
        return True

    # Pool timeouts occur locally inside client connection pool: safe to retry
    if isinstance(exc, httpx.PoolTimeout):
        return True

    # Read timeouts: server might have processed the mutation.
    # Only safe if request is idempotent or protected by Idempotency-Key.
    if isinstance(exc, httpx.ReadTimeout):
        return is_idempotent

    # Write timeouts and general transport/network errors mid-flight:
    # Unsafe for non-idempotent methods because partial writes may have triggered execution.
    if isinstance(exc, (httpx.WriteTimeout, httpx.NetworkError)):
        return is_idempotent

    # Remote protocol error (e.g. server closed connection unexpectedly)
    if isinstance(exc, httpx.RemoteProtocolError):
        return is_idempotent

    return False


def is_retryable_status_code(
    status_code: int,
    method: str = "GET",
    has_idempotency_key: bool = False,
) -> bool:
    """Classify whether an HTTP status code is safe to retry automatically.

    - 408 Request Timeout (RFC 9110 Section 15.5.9): Safe for all requests.
    - 429 Too Many Requests (RFC 6585 Section 4): Retryable after backoff / Retry-After.
    - 502 Bad Gateway (RFC 9110 Section 15.6.3): Safe for idempotent or keyed requests.
    - 503 Service Unavailable (RFC 9110 Section 15.6.4): Safe for idempotent or keyed requests.
    - 504 Gateway Timeout (RFC 9110 Section 15.6.5): Unsafe for unkeyed POST/PATCH.
    - 500 Internal Server Error: Unsafe by default to prevent amplifying server bugs.
    - 4xx Client Errors: Strictly non-retryable without payload/auth modification.
    """
    method_upper = method.upper()
    is_idempotent = method_upper in IDEMPOTENT_HTTP_METHODS or has_idempotency_key

    if status_code == 408:
        return True

    if status_code == 429:
        return True

    if status_code in (502, 503):
        return is_idempotent

    if status_code == 504:
        return is_idempotent

    if status_code == 500:
        return False

    if status_code in NON_RETRYABLE_4XX_CODES:
        return False

    return False


def parse_retry_after(
    header_value: str | None,
    now_timestamp: float | None = None,
) -> float | None:
    """Parse HTTP Retry-After header per RFC 9110 Section 10.2.3.

    Supports either:
    1. delay-seconds = 1*DIGIT (e.g. '120'); signs, decimals, exponents,
       'inf', and 'nan' are rejected, so a hostile header cannot yield an
       infinite or fractional sleep.
    2. HTTP-date (e.g. 'Fri, 31 Dec 1999 23:59:59 GMT'); email.utils also
       accepts the obsolete RFC 850 and asctime forms RFC 9110 Section 5.6.7
       requires recipients to accept.

    Returns relative delay in seconds clamped to >= 0.0, or None if missing or unparseable.
    """
    if not header_value:
        return None

    cleaned = header_value.strip()
    if not cleaned:
        return None

    # Format 1: delay-seconds, a non-negative decimal integer (1*DIGIT)
    if cleaned.isascii() and cleaned.isdigit():
        return float(int(cleaned))

    # Format 2: HTTP-date (IMF-fixdate / RFC 7231 / RFC 9110)
    try:
        target_dt = email.utils.parsedate_to_datetime(cleaned)
        if target_dt.tzinfo is None:
            target_dt = target_dt.replace(tzinfo=dt.UTC)
        target_ts = target_dt.timestamp()
        current_ts = now_timestamp if now_timestamp is not None else time.time()
        return max(0.0, target_ts - current_ts)
    except (TypeError, ValueError):
        return None


def calculate_exponential_backoff(
    attempt: int,
    base: float = 0.1,
    cap: float = 10.0,
    factor: float = 2.0,
) -> float:
    """Deterministic exponential backoff without jitter.

    Formula: min(cap, base * (factor ** (attempt - 1)))
    """
    if attempt < 1:
        attempt = 1
    try:
        val = base * (factor ** (attempt - 1))
        return min(cap, val)
    except OverflowError:
        return cap


def calculate_full_jitter(
    attempt: int,
    base: float = 0.1,
    cap: float = 10.0,
    factor: float = 2.0,
    rng: random.Random | None = None,
) -> float:
    """Marc Brooker (AWS 2015) Full Jitter backoff.

    Formula: Uniform(0, min(cap, base * (factor ** (attempt - 1))))
    Spreads retries uniformly from 0 up to the exponential ceiling.
    """
    high = calculate_exponential_backoff(attempt=attempt, base=base, cap=cap, factor=factor)
    generator = rng if rng is not None else random
    return generator.uniform(0.0, high)


def calculate_equal_jitter(
    attempt: int,
    base: float = 0.1,
    cap: float = 10.0,
    factor: float = 2.0,
    rng: random.Random | None = None,
) -> float:
    """Marc Brooker (AWS 2015) Equal Jitter backoff.

    Formula: (v / 2) + Uniform(0, v / 2) where v = min(cap, base * 2^(attempt-1))
    Guarantees a lower bound of v / 2 to prevent short sleeps.
    """
    high = calculate_exponential_backoff(attempt=attempt, base=base, cap=cap, factor=factor)
    half = high / 2.0
    generator = rng if rng is not None else random
    return half + generator.uniform(0.0, half)


def calculate_decorrelated_jitter(
    prev_sleep: float,
    base: float = 0.1,
    cap: float = 10.0,
    rng: random.Random | None = None,
) -> float:
    """Marc Brooker (AWS 2015) Decorrelated Jitter backoff.

    Formula: min(cap, Uniform(base, prev_sleep * 3))
    Maintains a floor at base and decorrelates sleep duration from attempt count.
    """
    generator = rng if rng is not None else random
    upper = prev_sleep * 3.0
    if upper < base:
        upper = base
    return min(cap, generator.uniform(base, upper))


def calculate_stamina_additive_jitter(
    attempt: int,
    base: float = 0.1,
    cap: float = 10.0,
    max_jitter: float = 1.0,
    factor: float = 2.0,
    rng: random.Random | None = None,
) -> float:
    """Stamina (26.1.0) additive jitter algorithm.

    Formula: min(cap, base * (factor ** (attempt - 1)) + Uniform(0, max_jitter))
    Adds fixed additive noise onto the deterministic exponential curve.
    """
    if attempt < 1:
        attempt = 1
    generator = rng if rng is not None else random
    jitter = generator.uniform(0.0, max_jitter) if max_jitter > 0 else 0.0
    try:
        val = base * (factor ** (attempt - 1)) + jitter
        return min(cap, val)
    except OverflowError:
        return cap


class wait_decorrelated_jitter(wait_base):
    """Tenacity custom wait strategy implementing Decorrelated Jitter."""

    def __init__(
        self,
        base: float = 0.1,
        max: float = 10.0,
        rng: random.Random | None = None,
    ) -> None:
        self.base = base
        self.max = max
        self.rng = rng or random.Random()  # noqa: S311

    def __call__(self, retry_state: RetryCallState) -> float:
        prev_sleep = getattr(retry_state, _CUSTOM_DECORR_ATTR, self.base)
        sleep_val = calculate_decorrelated_jitter(
            prev_sleep=prev_sleep,
            base=self.base,
            cap=self.max,
            rng=self.rng,
        )
        setattr(retry_state, _CUSTOM_DECORR_ATTR, sleep_val)
        return sleep_val


class retry_if_http_transient(retry_base):
    """Tenacity retry predicate for HTTP status errors and transient network exceptions."""

    def __init__(
        self,
        method: str = "GET",
        has_idempotency_key: bool = False,
    ) -> None:
        self.method = method
        self.has_idempotency_key = has_idempotency_key

    def __call__(self, retry_state: RetryCallState) -> bool:
        if retry_state.outcome is None:
            return False
        if not retry_state.outcome.failed:
            return False

        exc = retry_state.outcome.exception()
        if exc is None:
            return False

        if isinstance(exc, httpx.HTTPStatusError):
            return is_retryable_status_code(
                exc.response.status_code,
                method=self.method,
                has_idempotency_key=self.has_idempotency_key,
            )

        if isinstance(exc, httpx.HTTPError):
            return is_retryable_exception(
                exc,
                method=self.method,
                has_idempotency_key=self.has_idempotency_key,
            )

        return False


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

            # Check for Retry-After header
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


@dataclass
class SimulationStats:
    algorithm: str
    num_clients: int
    total_calls: int
    total_failures: int
    peak_concurrency: int
    peak_recovery_concurrency: int
    completion_time: float
    time_histogram: dict[int, int] = field(default_factory=lambda: dict[int, int]())


def simulate_retry_storm(
    num_clients: int = 100,
    algorithm: str = "full_jitter",
    outage_duration: float = 1.0,
    base_backoff: float = 0.1,
    cap_backoff: float = 5.0,
    bucket_size: float = 0.1,
    server_capacity_per_bucket: int | None = None,
    seed: int = 42,
) -> SimulationStats:
    """Discrete-event simulation modeling synchronized clients recovering from an outage.

    Demonstrates how unjittered exponential backoff generates synchronized retry spikes,
    whereas Full Jitter and Decorrelated Jitter eliminate resonance peaks.
    """
    rng = random.Random(seed)  # noqa: S311
    # Event priority queue: (event_time, client_id, attempt_num, prev_sleep)
    events: list[tuple[float, int, int, float]] = []

    for client_id in range(num_clients):
        # All clients experience initial failure at t=0
        events.append((0.0, client_id, 1, base_backoff))

    heapq.heapify(events)

    total_calls = 0
    total_failures = 0
    time_histogram: dict[int, int] = {}
    recovery_histogram: dict[int, int] = {}
    max_time = 0.0

    while events:
        event_time, client_id, attempt, prev_sleep = heapq.heappop(events)
        total_calls += 1
        max_time = max(max_time, event_time)

        bucket = int(event_time / bucket_size)
        time_histogram[bucket] = time_histogram.get(bucket, 0) + 1

        is_recovered = event_time >= outage_duration
        if is_recovered:
            recovery_histogram[bucket] = recovery_histogram.get(bucket, 0) + 1

        # Service fails during outage or when bucket exceeds server capacity
        is_capacity_exceeded = (
            server_capacity_per_bucket is not None
            and time_histogram[bucket] > server_capacity_per_bucket
        )

        if not is_recovered or is_capacity_exceeded:
            total_failures += 1
            if algorithm == "exponential":
                sleep = calculate_exponential_backoff(
                    attempt=attempt,
                    base=base_backoff,
                    cap=cap_backoff,
                )
            elif algorithm == "full_jitter":
                sleep = calculate_full_jitter(
                    attempt=attempt,
                    base=base_backoff,
                    cap=cap_backoff,
                    rng=rng,
                )
            elif algorithm == "equal_jitter":
                sleep = calculate_equal_jitter(
                    attempt=attempt,
                    base=base_backoff,
                    cap=cap_backoff,
                    rng=rng,
                )
            elif algorithm == "decorrelated":
                sleep = calculate_decorrelated_jitter(
                    prev_sleep=prev_sleep,
                    base=base_backoff,
                    cap=cap_backoff,
                    rng=rng,
                )
            elif algorithm == "stamina_additive":
                sleep = calculate_stamina_additive_jitter(
                    attempt=attempt,
                    base=base_backoff,
                    cap=cap_backoff,
                    max_jitter=1.0,
                    rng=rng,
                )
            else:
                msg = f"Unknown algorithm: {algorithm}"
                raise ValueError(msg)

            next_time = event_time + sleep
            heapq.heappush(events, (next_time, client_id, attempt + 1, sleep))
        else:
            # Request successfully processed!
            pass

    peak_concurrency = max(time_histogram.values()) if time_histogram else 0
    peak_recovery = max(recovery_histogram.values()) if recovery_histogram else 0

    return SimulationStats(
        algorithm=algorithm,
        num_clients=num_clients,
        total_calls=total_calls,
        total_failures=total_failures,
        peak_concurrency=peak_concurrency,
        peak_recovery_concurrency=peak_recovery,
        completion_time=max_time,
        time_histogram=time_histogram,
    )
