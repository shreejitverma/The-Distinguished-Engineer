"""Proof for the retry-storm and metastable-overload case study (virtual time, no sockets)."""

from __future__ import annotations

import math
from dataclasses import replace
from functools import cache
from typing import TYPE_CHECKING

import pytest

from api_labs.f24_api_failure_case_studies import retry_storm as rs

if TYPE_CHECKING:
    from collections.abc import Callable

WL = rs.Workload()
AFTER = WL.stall_end + 8.0


@cache
def run(client: rs.ClientPolicy, server: rs.ServerPolicy) -> rs.SimResult:
    return rs.simulate(WL, client, server)


def ok_after(result: rs.SimResult) -> float:
    return result.success_ratio(AFTER)


# --- retry gates -------------------------------------------------------------------------


@pytest.mark.unit
def test_unlimited_gate_never_refuses() -> None:
    gate = rs.UnlimitedRetries()
    for _ in range(1000):
        gate.on_failure()
    assert gate.allow_retry()


@pytest.mark.unit
def test_token_bucket_allows_exactly_capacity_retries_when_nothing_succeeds() -> None:
    gate = rs.RetryTokenBucket(capacity=10.0)
    granted = sum(gate.allow_retry() for _ in range(100))
    assert granted == 10


@pytest.mark.unit
def test_token_bucket_earns_a_retry_only_after_enough_successes() -> None:
    gate = rs.RetryTokenBucket(capacity=10.0, success_deposit=0.25)
    while gate.allow_retry():
        pass
    for _ in range(3):
        gate.on_success()
    assert not gate.allow_retry()
    gate.on_success()
    assert gate.allow_retry()
    assert not gate.allow_retry()


@pytest.mark.unit
def test_token_bucket_never_stores_more_than_capacity() -> None:
    gate = rs.RetryTokenBucket(capacity=3.0, success_deposit=1.0)
    for _ in range(50):
        gate.on_success()
    assert gate.tokens == 3.0
    assert sum(gate.allow_retry() for _ in range(10)) == 3


@pytest.mark.unit
def test_grpc_throttle_blocks_retries_at_or_below_half_of_max_tokens() -> None:
    gate = rs.GrpcRetryThrottle(max_tokens=10, token_ratio=0.1)
    for _ in range(4):
        gate.on_failure()
    assert gate.token_count == 6.0
    assert gate.allow_retry()
    gate.on_failure()
    assert gate.token_count == 5.0
    assert not gate.allow_retry()
    gate.on_success()
    assert gate.token_count == pytest.approx(5.1)
    assert gate.allow_retry()


@pytest.mark.unit
def test_grpc_throttle_clamps_token_count_to_zero_and_max() -> None:
    gate = rs.GrpcRetryThrottle(max_tokens=4, token_ratio=1.0)
    for _ in range(20):
        gate.on_failure()
    assert gate.token_count == 0.0
    for _ in range(20):
        gate.on_success()
    assert gate.token_count == 4.0


@pytest.mark.unit
@pytest.mark.parametrize(
    "build",
    [
        lambda: rs.GrpcRetryThrottle(max_tokens=0),
        lambda: rs.GrpcRetryThrottle(max_tokens=1001),
        lambda: rs.GrpcRetryThrottle(token_ratio=0.0),
        lambda: rs.RetryTokenBucket(capacity=0.0),
        lambda: rs.RetryTokenBucket(retry_cost=0.0),
    ],
)
def test_gates_reject_invalid_parameters(build: Callable[[], object]) -> None:
    with pytest.raises(ValueError, match=r"invalid|requires"):
        build()


# --- the model itself --------------------------------------------------------------------


@pytest.mark.unit
def test_a_query_overlapping_the_stall_cannot_finish_before_it_ends() -> None:
    wl = rs.Workload(stall_start=10.0, stall_end=12.0, service_time=0.020)
    assert wl.finish_time(9.0) == pytest.approx(9.020)
    assert wl.finish_time(9.990) == pytest.approx(12.020)
    assert wl.finish_time(11.0) == pytest.approx(12.020)
    assert wl.finish_time(12.0) == pytest.approx(12.020)
    assert wl.finish_time(9.980) == pytest.approx(10.0)


@pytest.mark.unit
def test_an_empty_stall_window_changes_nothing() -> None:
    wl = rs.Workload(stall_start=10.0, stall_end=10.0)
    assert wl.finish_time(10.0) == pytest.approx(10.0 + wl.service_time)
    assert wl.capacity == pytest.approx(1000.0)


@pytest.mark.unit
@pytest.mark.parametrize(("client", "server"), rs.SCENARIOS, ids=lambda p: p.name)
def test_every_attempt_ends_in_exactly_one_accounted_state(
    client: rs.ClientPolicy, server: rs.ServerPolicy
) -> None:
    result = run(client, server)
    c = result.counters
    total = c.served_ok + c.served_wasted + c.dropped_expired + c.rejected + c.unserved_at_end
    assert total == result.attempts_sent
    assert c.served_ok == sum(1 for u in result.users if u.ok)
    assert c.unserved_at_end == 0


@pytest.mark.unit
def test_without_a_trigger_naive_retries_are_invisible() -> None:
    quiet = replace(WL, duration=20.0, stall_end=WL.stall_start)
    result = rs.simulate(quiet, rs.NAIVE_RETRY, rs.FIFO)
    assert result.success_ratio() == 1.0
    assert result.amplification() == 1.0
    assert result.counters.wasted_seconds == 0.0


@pytest.mark.unit
def test_same_seed_reproduces_and_a_different_seed_changes_jittered_retries() -> None:
    a = rs.simulate(WL, rs.BACKOFF_RETRY, rs.FIFO, seed=1)
    b = rs.simulate(WL, rs.BACKOFF_RETRY, rs.FIFO, seed=1)
    c = rs.simulate(WL, rs.BACKOFF_RETRY, rs.FIFO, seed=2)
    assert a.users == b.users
    assert a.users != c.users


@pytest.mark.unit
def test_recovery_time_ignores_a_short_tail_of_good_buckets() -> None:
    wl = rs.Workload(duration=10.0)
    flags = [True, False, False, False, False, False, False, False, True, True]
    users = tuple(rs.UserRecord(float(i), ok, float(i), 1) for i, ok in enumerate(flags))
    result = rs.SimResult("synthetic", wl, users, rs.Counters())
    assert result.recovery_time(0.0, min_run=5) is None
    assert result.recovery_time(0.0, min_run=2) == 8.0


@pytest.mark.unit
def test_recovery_time_restarts_the_run_after_a_dip() -> None:
    wl = rs.Workload(duration=10.0)
    flags = [True, True, False, True, True, True, True, True, True, True]
    users = tuple(rs.UserRecord(float(i), ok, float(i), 1) for i, ok in enumerate(flags))
    result = rs.SimResult("synthetic", wl, users, rs.Counters())
    assert result.recovery_time(0.0, min_run=5) == 3.0


# --- the failure ---------------------------------------------------------------------------


@pytest.mark.unit
def test_the_trigger_alone_is_survivable_without_retries() -> None:
    control = run(rs.NO_RETRY, rs.FIFO)
    assert ok_after(control) >= 0.99
    recovered = control.recovery_time(WL.stall_end)
    assert recovered is not None
    assert recovered <= WL.stall_end + 3.0


@pytest.mark.unit
def test_naive_retries_keep_the_service_down_after_the_database_is_healthy() -> None:
    storm = run(rs.NAIVE_RETRY, rs.FIFO)
    assert WL.finish_time(AFTER) == pytest.approx(AFTER + WL.service_time)
    assert ok_after(storm) == 0.0
    assert storm.recovery_time(WL.stall_end) is None
    assert storm.amplification(AFTER) == pytest.approx(3.0)


@pytest.mark.unit
def test_sustaining_load_exceeds_capacity_while_organic_load_does_not() -> None:
    storm = run(rs.NAIVE_RETRY, rs.FIFO)
    organic = WL.rate
    sustained = WL.rate * storm.amplification(AFTER)
    assert organic < WL.capacity
    assert sustained > WL.capacity


@pytest.mark.unit
def test_in_the_metastable_state_almost_all_server_time_is_wasted() -> None:
    storm = run(rs.NAIVE_RETRY, rs.FIFO)
    c = storm.counters
    assert c.wasted_seconds > 10 * c.useful_seconds
    assert c.max_queue_depth > 10_000
    control = run(rs.NO_RETRY, rs.FIFO)
    assert control.counters.wasted_seconds < 0.1 * c.wasted_seconds


@pytest.mark.unit
@pytest.mark.parametrize(("rate", "recovers"), [(300.0, True), (340.0, False), (400.0, False)])
def test_stable_below_capacity_over_attempts_and_vulnerable_above(
    rate: float, recovers: bool
) -> None:
    wl = replace(WL, rate=rate)
    threshold = wl.capacity / (1 + rs.NAIVE_RETRY.max_retries)
    assert (rate < threshold) is recovers
    result = rs.simulate(wl, rs.NAIVE_RETRY, rs.FIFO)
    ratio = result.success_ratio(wl.stall_end + 8.0)
    assert (ratio >= 0.99) if recovers else (ratio <= 0.01)


@pytest.mark.unit
def test_a_trigger_shorter_than_the_client_timeout_never_starts_the_loop() -> None:
    brief = replace(WL, stall_end=WL.stall_start + 1.0)
    result = rs.simulate(brief, rs.NAIVE_RETRY, rs.FIFO)
    assert result.success_ratio(brief.stall_end + 8.0) >= 0.99


@pytest.mark.unit
def test_exponential_backoff_with_jitter_does_not_break_the_loop() -> None:
    result = run(rs.BACKOFF_RETRY, rs.FIFO)
    assert ok_after(result) == 0.0
    assert result.amplification(AFTER) > 2.9


# --- the fixes -----------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.parametrize("client", [rs.BUCKET_RETRY, rs.GRPC_RETRY], ids=lambda c: c.name)
def test_a_client_retry_budget_alone_restores_goodput(client: rs.ClientPolicy) -> None:
    result = run(client, rs.FIFO)
    assert ok_after(result) >= 0.99
    assert result.amplification(AFTER) < 1.1
    assert result.amplification(WL.stall_start, WL.stall_end + 1.0) < 1.5
    naive = run(rs.NAIVE_RETRY, rs.FIFO)
    assert result.counters.wasted_seconds < 0.1 * naive.counters.wasted_seconds


@pytest.mark.unit
def test_dropping_expired_work_in_fifo_order_is_not_enough() -> None:
    result = run(rs.NAIVE_RETRY, rs.FIFO_TTL)
    assert result.counters.dropped_expired > 0
    assert ok_after(result) < 0.1
    assert result.recovery_time(WL.stall_end) is None


@pytest.mark.unit
def test_lifo_service_recovers_even_though_clients_still_retry_three_times() -> None:
    result = run(rs.NAIVE_RETRY, rs.LIFO_TTL)
    assert ok_after(result) >= 0.99
    recovered = result.recovery_time(WL.stall_end)
    assert recovered is not None
    assert recovered <= WL.stall_end + 3.0
    naive_waste = run(rs.NAIVE_RETRY, rs.FIFO).counters.wasted_seconds
    assert result.counters.wasted_seconds < 0.05 * naive_waste


@pytest.mark.unit
def test_the_deadline_check_cuts_wasted_server_time_under_lifo() -> None:
    without = rs.simulate(WL, rs.NAIVE_RETRY, rs.ServerPolicy("lifo_only", order="adaptive_lifo"))
    with_ttl = run(rs.NAIVE_RETRY, rs.LIFO_TTL)
    assert ok_after(without) >= 0.99
    assert with_ttl.counters.dropped_expired > 0
    assert with_ttl.counters.wasted_seconds < 0.6 * without.counters.wasted_seconds


@pytest.mark.unit
def test_a_bounded_queue_rejects_instead_of_waiting_and_recovers() -> None:
    result = run(rs.NAIVE_RETRY, rs.BOUNDED)
    assert result.counters.max_queue_depth == 200
    assert result.counters.rejected > 0
    assert ok_after(result) >= 0.99
    naive_waste = run(rs.NAIVE_RETRY, rs.FIFO).counters.wasted_seconds
    assert result.counters.wasted_seconds < 0.05 * naive_waste


@pytest.mark.unit
def test_a_zero_length_queue_fails_every_attempt_at_once_and_retries_are_counted() -> None:
    wl = replace(WL, duration=2.0, stall_end=WL.stall_start)
    result = rs.simulate(wl, rs.NAIVE_RETRY, rs.ServerPolicy("closed", max_queue=0))
    assert result.counters.rejected == result.attempts_sent
    assert result.attempts_sent == 3 * len(result.users)
    assert all(not u.ok and u.finished == u.arrival and u.attempts == 3 for u in result.users)


@pytest.mark.unit
def test_budget_plus_lifo_has_the_least_amplification_and_still_recovers() -> None:
    both = run(rs.BUCKET_RETRY, rs.LIFO_TTL)
    assert ok_after(both) >= 0.99
    assert both.amplification(WL.stall_start, WL.stall_end + 1.0) < run(
        rs.NAIVE_RETRY, rs.LIFO_TTL
    ).amplification(WL.stall_start, WL.stall_end + 1.0)


@pytest.mark.unit
def test_report_lists_every_scenario_with_its_recovery_verdict() -> None:
    text = rs.report()
    lines = text.splitlines()
    assert len(lines) == 1 + len(rs.SCENARIOS)
    for client, server in rs.SCENARIOS:
        assert f"{client.name} / {server.name}" in text
    assert sum(line.rstrip().endswith("never") for line in lines) == 3
    assert math.isfinite(run(rs.NO_RETRY, rs.FIFO).success_ratio())
