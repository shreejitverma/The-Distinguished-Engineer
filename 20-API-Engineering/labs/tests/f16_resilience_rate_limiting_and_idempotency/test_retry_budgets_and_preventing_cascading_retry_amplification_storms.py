"""Tests for multi-hop retry amplification and retry budgets.

Verifies:
1. Multi-hop retry traffic amplification (K^N) under downstream outage.
2. Outermost-only retry policy reducing amplification from K^N to K.
3. Google SRE retry budget capping amplification to <= 1.10x.
4. gRPC gRFC A6 retry throttling threshold behavior.
5. Non-retryable error handling and server pushback (Retry-After).
"""

from __future__ import annotations

import pytest

from api_labs.f16_resilience_rate_limiting_and_idempotency.retry_budgets import (
    ErrorClass,
    GrpcRetryThrottler,
    RetryBudget,
    build_n_tier_chain,
    run_chain_simulation,
)


@pytest.mark.unit
def test_multi_hop_retry_amplification_k_cubed() -> None:
    """Verify an N=3 hop chain with K=3 attempts per hop multiplies traffic by 3^3 = 27x."""
    # 4 nodes: Gateway -> ServiceA -> ServiceB -> LeafDB (3 downstream hops: N=3)
    tiers = ["gateway", "service_a", "service_b", "leaf_db"]
    outermost, leaf = build_n_tier_chain(
        tier_names=tiers,
        retries_per_hop=2,  # 2 retries -> 3 attempts per hop (K=3)
        enable_retry_budget=False,
        retry_only_outermost=False,
        leaf_failure_rate=1.0,  # 100% downstream failure
    )

    result = run_chain_simulation(outermost, leaf, num_requests=10)

    # 10 initial client requests -> exactly 10 * 3^3 = 270 requests received by leaf_db
    assert result.initial_requests == 10
    assert result.leaf_requests_received == 270
    assert result.amplification_factor == 27.0
    assert result.theoretical_k_pow_n == 27
    assert result.client_success_rate == 0.0


@pytest.mark.unit
def test_multi_hop_amplification_with_four_attempts() -> None:
    """Verify an N=3 hop chain with K=4 attempts per hop multiplies traffic by 4^3 = 64x."""
    tiers = ["gateway", "service_a", "service_b", "leaf_db"]
    outermost, leaf = build_n_tier_chain(
        tier_names=tiers,
        retries_per_hop=3,  # 3 retries -> 4 attempts per hop (K=4)
        enable_retry_budget=False,
        retry_only_outermost=False,
        leaf_failure_rate=1.0,
    )

    result = run_chain_simulation(outermost, leaf, num_requests=5)

    # 5 initial client requests -> 5 * 4^3 = 320 requests received by leaf_db
    assert result.initial_requests == 5
    assert result.leaf_requests_received == 320
    assert result.amplification_factor == 64.0
    assert result.theoretical_k_pow_n == 64


@pytest.mark.unit
def test_outermost_only_retry_policy_eliminates_exponential_amplification() -> None:
    """Verify that confining retries to the outermost caller reduces amplification from K^N to K."""
    tiers = ["gateway", "service_a", "service_b", "leaf_db"]
    outermost, leaf = build_n_tier_chain(
        tier_names=tiers,
        retries_per_hop=2,  # K=3 attempts
        enable_retry_budget=False,
        retry_only_outermost=True,  # Intermediate services do NOT retry
        leaf_failure_rate=1.0,
    )

    result = run_chain_simulation(outermost, leaf, num_requests=10)

    # With only Gateway retrying: 10 requests * 3 attempts at gateway = 30 requests hit leaf_db
    # Amplification factor drops from 27.0x to 3.0x
    assert result.initial_requests == 10
    assert result.leaf_requests_received == 30
    assert result.amplification_factor == 3.0
    assert result.total_retries_blocked_policy > 0


@pytest.mark.unit
def test_google_sre_retry_budget_caps_amplification_to_ten_percent() -> None:
    """Verify Google SRE retry budget (10% ratio + outermost retry) caps traffic to 1.10x."""
    tiers = ["gateway", "service_a", "service_b", "leaf_db"]
    # We configure a 10% retry budget on all nodes and enforce outermost-only retries
    outermost, leaf = build_n_tier_chain(
        tier_names=tiers,
        retries_per_hop=2,
        enable_retry_budget=True,
        budget_max_tokens=100.0,
        budget_token_ratio=0.10,  # 10% retry ratio: 1 token earned per 10 successes
        budget_initial_tokens=0.0,
        retry_only_outermost=True,  # Canonical SRE: retries confined to outermost caller
        leaf_failure_rate=1.0,
    )

    # Warmup with 100 successful requests so Gateway earns exactly 100 * 0.10 = 10 retry tokens
    result = run_chain_simulation(outermost, leaf, num_requests=100, warmup_requests=100)

    # During the 100-request outage:
    # Gateway can only retry until its 10 tokens are exhausted.
    # Total leaf requests are capped strictly to 110 (100 baseline + 10 retries = 1.10x),
    # rather than blowing up to 100 * 27 = 2700
    assert result.initial_requests == 100
    assert result.leaf_requests_received == 110  # Baseline 100 + exactly 10 budgeted retries
    assert result.amplification_factor == 1.10
    assert result.total_retries_blocked_budget > 0
    assert result.total_retries_blocked_policy > 0


@pytest.mark.unit
def test_retry_budget_zero_initial_tokens_blocks_retries_on_cold_start() -> None:
    """Verify that with zero pre-warmed tokens, retry budget blocks retries immediately."""
    budget = RetryBudget(max_tokens=50.0, token_ratio=0.10, initial_tokens=0.0)

    assert not budget.can_retry()
    assert not budget.try_acquire_retry()
    assert budget.total_retries_rejected == 1

    # Record 9 successes -> 0.9 tokens accumulated (< 1.0 retry cost)
    for _ in range(9):
        budget.record_success()
    assert not budget.can_retry()
    assert not budget.try_acquire_retry()

    # 10th success -> 1.0 token accumulated
    budget.record_success()
    assert budget.can_retry()
    assert budget.try_acquire_retry()
    assert budget.available_tokens == 0.0
    assert not budget.can_retry()


@pytest.mark.unit
def test_grpc_a6_retry_throttling_threshold() -> None:
    """Verify gRPC gRFC A6 retry throttling halts retries at tokens <= maxTokens / 2."""
    throttler = GrpcRetryThrottler(max_tokens=10.0, token_ratio=0.1)

    assert throttler.tokens == 10.0
    assert throttler.threshold == 5.0
    assert not throttler.is_throttled
    assert throttler.allow_retry()

    # Each failure decrements tokens by 1.0
    throttler.record_rpc_result(is_success=False)  # 9.0
    throttler.record_rpc_result(is_success=False)  # 8.0
    throttler.record_rpc_result(is_success=False)  # 7.0
    throttler.record_rpc_result(is_success=False)  # 6.0
    assert not throttler.is_throttled
    assert throttler.allow_retry()

    # 5th failure brings tokens to 5.0 (which is <= threshold 5.0)
    throttler.record_rpc_result(is_success=False)  # 5.0
    assert throttler.is_throttled
    assert not throttler.allow_retry()
    assert throttler.throttled_retries == 1

    # Non-retryable failures do not decrement tokens
    throttler.record_rpc_result(is_success=False, is_retryable_failure=False)
    assert throttler.tokens == 5.0

    # 10 successes increment tokens by 10 * 0.1 = 1.0 -> 6.0 > 5.0, unthrottling
    for _ in range(10):
        throttler.record_rpc_result(is_success=True)
    assert round(throttler.tokens, 2) == 6.0
    assert not throttler.is_throttled
    assert throttler.allow_retry()


@pytest.mark.unit
def test_non_retryable_errors_bypass_retries() -> None:
    """Verify that non-retryable errors (e.g. 400 Bad Request) are never retried."""
    tiers = ["gateway", "leaf_db"]
    outermost, leaf = build_n_tier_chain(
        tier_names=tiers,
        retries_per_hop=3,
        leaf_failure_rate=1.0,
        leaf_error_class=ErrorClass.NON_RETRYABLE,
    )

    result = run_chain_simulation(outermost, leaf, num_requests=5)

    # 5 requests should trigger exactly 5 downstream calls, zero retries
    assert result.initial_requests == 5
    assert result.leaf_requests_received == 5
    assert result.amplification_factor == 1.0
    assert outermost.retries_attempted == 0


@pytest.mark.unit
def test_server_pushback_retry_after_suppresses_immediate_retry() -> None:
    """Verify server pushback (Retry-After) stops immediate cascading retry loops."""
    tiers = ["gateway", "service_a", "leaf_db"]
    outermost, leaf = build_n_tier_chain(
        tier_names=tiers,
        retries_per_hop=3,
        leaf_failure_rate=1.0,
        leaf_error_class=ErrorClass.PUSHBACK_RETRY_AFTER,
        leaf_retry_after=5.0,
    )

    result = run_chain_simulation(outermost, leaf, num_requests=5)

    # Each tier sees PUSHBACK_RETRY_AFTER and immediately returns without executing in-band retries
    assert result.initial_requests == 5
    assert result.leaf_requests_received == 5
    assert result.amplification_factor == 1.0
    assert outermost.retries_attempted == 0
