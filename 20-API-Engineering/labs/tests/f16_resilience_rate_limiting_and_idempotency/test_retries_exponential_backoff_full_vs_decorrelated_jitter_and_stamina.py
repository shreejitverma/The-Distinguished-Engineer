"""Unit tests for Client Retry Engineering: status codes, jitter, stamina, tenacity."""

from __future__ import annotations

import datetime as dt
import random

import httpx
import pytest
import stamina
import tenacity
from tenacity import stop_after_attempt

from api_labs.f16_resilience_rate_limiting_and_idempotency.retry_jitter_stamina import (
    calculate_decorrelated_jitter,
    calculate_equal_jitter,
    calculate_exponential_backoff,
    calculate_full_jitter,
    calculate_stamina_additive_jitter,
    create_stamina_http_backoff_hook,
    is_retryable_exception,
    is_retryable_status_code,
    parse_retry_after,
    retry_if_http_transient,
    simulate_retry_storm,
    wait_decorrelated_jitter,
)


@pytest.mark.unit
def test_is_retryable_exception_connect_vs_read_semantics() -> None:
    """Connect errors are safe for all methods; Read errors require idempotency."""
    req_get = httpx.Request("GET", "https://api.example.com/v1/items")
    req_post = httpx.Request("POST", "https://api.example.com/v1/items")

    conn_err = httpx.ConnectError("Connection refused", request=req_get)
    conn_timeout = httpx.ConnectTimeout("Connection timed out", request=req_post)
    pool_timeout = httpx.PoolTimeout("Pool exhausted", request=req_post)

    # Pre-transmission connect failures are safe for both GET and POST
    assert is_retryable_exception(conn_err, method="GET") is True
    assert is_retryable_exception(conn_timeout, method="POST") is True
    assert is_retryable_exception(pool_timeout, method="POST", has_idempotency_key=False) is True

    # In-flight read timeouts: server may have already committed state
    read_timeout = httpx.ReadTimeout("Read timed out", request=req_post)
    write_timeout = httpx.WriteTimeout("Write timed out", request=req_post)
    proto_err = httpx.RemoteProtocolError("Server disconnected", request=req_post)

    # Idempotent methods (GET, PUT, DELETE) are safe to retry on ReadTimeout
    assert is_retryable_exception(read_timeout, method="GET") is True
    assert is_retryable_exception(read_timeout, method="PUT") is True
    assert is_retryable_exception(read_timeout, method="DELETE") is True

    # Non-idempotent POST without idempotency key MUST NOT be retried
    assert is_retryable_exception(read_timeout, method="POST", has_idempotency_key=False) is False
    assert is_retryable_exception(write_timeout, method="POST", has_idempotency_key=False) is False
    assert is_retryable_exception(proto_err, method="POST", has_idempotency_key=False) is False

    # Non-idempotent POST WITH idempotency key is safe to retry
    assert is_retryable_exception(read_timeout, method="POST", has_idempotency_key=True) is True
    assert is_retryable_exception(write_timeout, method="POST", has_idempotency_key=True) is True

    # Arbitrary non-network exceptions are never retried
    assert is_retryable_exception(ValueError("boom"), method="GET") is False


@pytest.mark.unit
def test_is_retryable_status_code_rfc_semantics() -> None:
    """RFC 9110 status code classification for safe client retries."""
    # 408 Request Timeout is safe for both GET and POST
    assert is_retryable_status_code(408, method="GET") is True
    assert is_retryable_status_code(408, method="POST") is True

    # 429 Too Many Requests is retryable
    assert is_retryable_status_code(429, method="GET") is True
    assert is_retryable_status_code(429, method="POST") is True

    # 502 Bad Gateway and 503 Service Unavailable: safe for GET, conditional for POST
    assert is_retryable_status_code(502, method="GET") is True
    assert is_retryable_status_code(503, method="GET") is True
    assert is_retryable_status_code(502, method="POST", has_idempotency_key=False) is False
    assert is_retryable_status_code(503, method="POST", has_idempotency_key=False) is False
    assert is_retryable_status_code(502, method="POST", has_idempotency_key=True) is True
    assert is_retryable_status_code(503, method="POST", has_idempotency_key=True) is True

    # 504 Gateway Timeout: proxy timed out, upstream might still be mutating
    assert is_retryable_status_code(504, method="GET") is True
    assert is_retryable_status_code(504, method="POST", has_idempotency_key=False) is False
    assert is_retryable_status_code(504, method="POST", has_idempotency_key=True) is True

    # 500 Internal Server Error is unsafe to retry by default
    assert is_retryable_status_code(500, method="GET") is False
    assert is_retryable_status_code(500, method="POST", has_idempotency_key=True) is False

    # Permanent 4xx client errors are never retryable
    for code in (400, 401, 403, 404, 405, 409, 410, 422):
        assert is_retryable_status_code(code, method="GET") is False
        assert is_retryable_status_code(code, method="PUT", has_idempotency_key=True) is False


@pytest.mark.unit
def test_parse_retry_after_delay_seconds_and_http_date() -> None:
    """Parse Retry-After in integer seconds and IMF-fixdate HTTP-date formats."""
    # Delay seconds
    assert parse_retry_after("120") == 120.0
    assert parse_retry_after("0") == 0.0
    assert parse_retry_after("  5  ") == 5.0
    assert parse_retry_after("-10") is None  # negative int not digits

    # delay-seconds is 1*DIGIT: reject decimals, exponents, signs, inf, and nan
    for bad in ("0.05", "1e3", "+5", "inf", "nan", "Infinity"):
        assert parse_retry_after(bad) is None, bad

    # None and empty
    assert parse_retry_after(None) is None
    assert parse_retry_after("") is None
    assert parse_retry_after("invalid-value") is None

    # HTTP-date format (RFC 9110 Section 10.2.3)
    # Target: 2026-11-15T12:00:00Z
    fixed_now = dt.datetime(2026, 11, 15, 11, 58, 0, tzinfo=dt.UTC).timestamp()
    date_header = "Sun, 15 Nov 2026 12:00:00 GMT"
    expected_delay = 120.0
    parsed = parse_retry_after(date_header, now_timestamp=fixed_now)
    assert parsed is not None
    assert pytest.approx(parsed, abs=1e-3) == expected_delay

    # Past date clamps to 0.0
    past_now = dt.datetime(2026, 11, 15, 12, 5, 0, tzinfo=dt.UTC).timestamp()
    parsed_past = parse_retry_after(date_header, now_timestamp=past_now)
    assert parsed_past == 0.0


@pytest.mark.unit
def test_jitter_algorithms_math_and_bounds() -> None:
    """Verify bounds, distribution, and expansion invariants across jitter algorithms."""
    base = 0.1
    cap = 5.0
    factor = 2.0
    rng = random.Random(1337)  # noqa: S311

    # 1. Deterministic exponential backoff
    assert calculate_exponential_backoff(1, base=base, cap=cap) == 0.1
    assert calculate_exponential_backoff(2, base=base, cap=cap) == 0.2
    assert calculate_exponential_backoff(3, base=base, cap=cap) == 0.4
    assert calculate_exponential_backoff(4, base=base, cap=cap) == 0.8
    assert calculate_exponential_backoff(10, base=base, cap=cap) == cap  # Clamped to cap

    # 2. Full Jitter: 0.0 <= sleep <= min(cap, base * 2^(n-1))
    for attempt in range(1, 10):
        ceiling = min(cap, base * (factor ** (attempt - 1)))
        for _ in range(50):
            val = calculate_full_jitter(attempt, base=base, cap=cap, factor=factor, rng=rng)
            assert 0.0 <= val <= ceiling

    # 3. Equal Jitter: v/2 <= sleep <= v
    for attempt in range(1, 8):
        v = min(cap, base * (factor ** (attempt - 1)))
        for _ in range(50):
            val = calculate_equal_jitter(attempt, base=base, cap=cap, factor=factor, rng=rng)
            assert (v / 2.0) <= val <= v

    # 4. Decorrelated Jitter: base <= sleep <= min(cap, prev_sleep * 3)
    curr_sleep = base
    for _ in range(20):
        prev = curr_sleep
        curr_sleep = calculate_decorrelated_jitter(curr_sleep, base=base, cap=cap, rng=rng)
        assert base <= curr_sleep <= cap
        assert curr_sleep <= max(base, prev * 3.0)

    # 5. Stamina additive jitter: base * 2^(n-1) <= sleep <= min(cap, base * 2^(n-1) + max_jitter)
    for attempt in range(1, 6):
        det_base = base * (factor ** (attempt - 1))
        for _ in range(50):
            val = calculate_stamina_additive_jitter(
                attempt, base=base, cap=cap, max_jitter=1.0, factor=factor, rng=rng
            )
            assert det_base <= val <= min(cap, det_base + 1.0)


@pytest.mark.unit
def test_retry_storm_simulation_contention_reduction() -> None:
    """Proves that Full Jitter and Decorrelated Jitter eliminate the thundering herd spike."""
    num_clients = 100
    outage = 1.0
    base = 0.1
    cap = 5.0

    # 1. Unconstrained recovery spike test:
    # In unjittered backoff, all 100 clients synchronize identically at recovery
    res_expo = simulate_retry_storm(
        num_clients=num_clients,
        algorithm="exponential",
        outage_duration=outage,
        base_backoff=base,
        cap_backoff=cap,
        seed=42,
    )
    assert res_expo.peak_recovery_concurrency == num_clients

    # Full Jitter: collapses peak recovery concurrency by > 85% (from 100 down to <= 15)
    res_full = simulate_retry_storm(
        num_clients=num_clients,
        algorithm="full_jitter",
        outage_duration=outage,
        base_backoff=base,
        cap_backoff=cap,
        seed=42,
    )
    assert res_full.peak_recovery_concurrency <= 15
    assert res_full.total_calls > 0
    assert res_full.completion_time >= outage

    # Decorrelated Jitter: also eliminates resonance spikes
    res_decorr = simulate_retry_storm(
        num_clients=num_clients,
        algorithm="decorrelated",
        outage_duration=outage,
        base_backoff=base,
        cap_backoff=cap,
        seed=42,
    )
    assert res_decorr.peak_recovery_concurrency <= 20
    assert res_decorr.completion_time >= outage

    # 2. Constrained capacity storm test (e.g. rate limit of 20 req/bucket):
    # Under unjittered backoff, repeated synchronized collisions cause backoff explosion
    res_expo_constrained = simulate_retry_storm(
        num_clients=num_clients,
        algorithm="exponential",
        outage_duration=outage,
        server_capacity_per_bucket=20,
        base_backoff=base,
        cap_backoff=cap,
        seed=42,
    )
    res_decorr_constrained = simulate_retry_storm(
        num_clients=num_clients,
        algorithm="decorrelated",
        outage_duration=outage,
        server_capacity_per_bucket=20,
        base_backoff=base,
        cap_backoff=cap,
        seed=42,
    )
    assert res_expo_constrained.completion_time > 15.0
    assert res_decorr_constrained.completion_time < 5.0


@pytest.mark.unit
def test_tenacity_integration_with_decorrelated_jitter() -> None:
    """Tenacity custom wait strategy and retry predicate with Decorrelated Jitter."""
    call_count = 0
    rng = random.Random(999)  # noqa: S311

    def failing_api() -> str:
        nonlocal call_count
        call_count += 1
        if call_count < 3:
            req = httpx.Request("GET", "https://api.example.com/items")
            resp = httpx.Response(503, request=req)
            raise httpx.HTTPStatusError("Service Unavailable", request=req, response=resp)
        return "success"

    retrier = tenacity.Retrying(
        stop=stop_after_attempt(5),
        wait=wait_decorrelated_jitter(base=0.01, max=0.05, rng=rng),
        retry=retry_if_http_transient(method="GET"),
        reraise=True,
    )

    result = retrier(failing_api)
    assert result == "success"
    assert call_count == 3


@pytest.mark.unit
def test_stamina_integration_with_retry_after_hook() -> None:
    """Stamina BackoffHook handles Retry-After header and stops on non-retryable 4xx."""
    # Ensure stamina is active
    stamina.set_active(True)

    hook = create_stamina_http_backoff_hook(method="GET")

    # 1. 429 response with Retry-After: 0 (delay-seconds, slept verbatim by stamina)
    req = httpx.Request("GET", "https://api.example.com/data")
    resp_429 = httpx.Response(429, headers={"retry-after": "0"}, request=req)
    err_429 = httpx.HTTPStatusError("Too Many Requests", request=req, response=resp_429)

    delay = hook(err_429)
    assert delay == 0.0
    assert delay is not True  # a float delay, not the bare "retry" signal

    # 1b. An RFC-invalid Retry-After falls back to stamina's own backoff (True)
    resp_429_inf = httpx.Response(429, headers={"retry-after": "inf"}, request=req)
    err_429_inf = httpx.HTTPStatusError("Too Many Requests", request=req, response=resp_429_inf)
    assert hook(err_429_inf) is True

    # 2. 400 Bad Request: hook returns False (abort retries)
    resp_400 = httpx.Response(400, request=req)
    err_400 = httpx.HTTPStatusError("Bad Request", request=req, response=resp_400)
    assert hook(err_400) is False

    # 3. Stamina retry loop test with mocked transient error
    attempts_run = 0

    for attempt in stamina.retry_context(
        on=hook,
        attempts=3,
        wait_initial=0.01,
        wait_max=0.05,
    ):
        with attempt:
            attempts_run += 1
            if attempts_run < 2:
                raise err_429
            # Succeeded on attempt 2

    assert attempts_run == 2
