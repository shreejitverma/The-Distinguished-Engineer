"""Lab: Idempotent Usage Event Ingestion, Rollup Windows, and Quota Hard-Caps vs Overages."""

from __future__ import annotations

import httpx
import pytest

from api_labs.f22_api_governance_at_organizational_scale.usage_metering import (
    DeterministicClock,
    MeterAggregationType,
    QuotaPlan,
    QuotaPolicyType,
    UsageEvent,
    UsageMeteringEngine,
    create_metered_app,
)


@pytest.mark.unit
def test_idempotent_event_deduplication() -> None:
    """Verify that duplicate event IDs within the deduplication window are not double-counted."""
    clock = DeterministicClock(initial_time=0.0)
    engine = UsageMeteringEngine(clock=clock, dedup_ttl_seconds=86_400)
    engine.register_meter("llm_tokens", MeterAggregationType.SUM)

    # First event submission: accepted as novel
    ev1 = UsageEvent(
        event_id="evt_unique_101",
        customer_id="cus_alpha",
        meter_slug="llm_tokens",
        amount=500.0,
        timestamp=0.0,
    )
    res1 = engine.ingest_event(ev1)
    assert res1.accepted is True
    assert res1.duplicate is False
    assert engine.get_current_usage("cus_alpha", "llm_tokens") == 500.0

    # Second submission with same event_id: idempotent replay, ignored
    res2 = engine.ingest_event(ev1)
    assert res2.accepted is True
    assert res2.duplicate is True
    assert engine.get_current_usage("cus_alpha", "llm_tokens") == 500.0

    # Prune store before TTL: nothing pruned
    assert engine.prune_dedup_store() == 0

    # Advance clock past dedup TTL
    clock.advance(86_401.0)
    assert engine.prune_dedup_store() == 1


@pytest.mark.unit
def test_tumbling_hourly_rollups_and_late_arrival_grace_period() -> None:
    """Verify tumbling hourly rollup buckets and late-arrival grace period boundaries."""
    clock = DeterministicClock(initial_time=7_200.0)  # Hour 2 start
    engine = UsageMeteringEngine(clock=clock, bucket_size_seconds=3_600)
    engine.register_meter("api_calls", MeterAggregationType.SUM)

    plan = QuotaPlan(
        customer_id="cus_beta",
        meter_slug="api_calls",
        limit=10_000.0,
        late_arrival_grace_seconds=3_600,  # 1 hour grace period
    )
    engine.set_quota_plan(plan, cycle_start_epoch=0)

    # Event in current hour (7200s -> hour 2)
    ev_now = UsageEvent(
        event_id="evt_h2",
        customer_id="cus_beta",
        meter_slug="api_calls",
        amount=10.0,
        timestamp=7_250.0,
    )
    res_now = engine.ingest_event(ev_now)
    assert res_now.accepted is True

    # Event in previous hour within 1-hour grace period (4000s -> hour 1, diff=3200s <= 3600s)
    ev_late_ok = UsageEvent(
        event_id="evt_h1_grace",
        customer_id="cus_beta",
        meter_slug="api_calls",
        amount=5.0,
        timestamp=4_000.0,
    )
    res_late_ok = engine.ingest_event(ev_late_ok)
    assert res_late_ok.accepted is True
    assert res_late_ok.dropped_late is False

    # Event older than grace period (2000s -> hour 0, diff=5200s > 3600s)
    ev_too_late = UsageEvent(
        event_id="evt_h0_expired",
        customer_id="cus_beta",
        meter_slug="api_calls",
        amount=20.0,
        timestamp=2_000.0,
    )
    res_too_late = engine.ingest_event(ev_too_late)
    assert res_too_late.accepted is False
    assert res_too_late.dropped_late is True

    # Total usage reflects hour 2 (10) + hour 1 (5) = 15, excluding dropped hour 0
    assert engine.get_current_usage("cus_beta", "api_calls") == 15.0


@pytest.mark.unit
def test_meter_aggregation_models() -> None:
    """Verify SUM, COUNT, MAX, LAST, and DISTINCT_COUNT aggregation semantics."""
    clock = DeterministicClock(initial_time=0.0)
    engine = UsageMeteringEngine(clock=clock, bucket_size_seconds=3_600)

    engine.register_meter("m_sum", MeterAggregationType.SUM)
    engine.register_meter("m_count", MeterAggregationType.COUNT)
    engine.register_meter("m_max", MeterAggregationType.MAX)
    engine.register_meter("m_last", MeterAggregationType.LAST)
    engine.register_meter("m_distinct", MeterAggregationType.DISTINCT_COUNT)

    test_data = [
        ("m_sum", 10.0, None),
        ("m_sum", 25.0, None),
        ("m_count", 1.0, None),
        ("m_count", 1.0, None),
        ("m_count", 1.0, None),
        ("m_max", 42.0, None),
        ("m_max", 105.0, None),
        ("m_max", 88.0, None),
        ("m_last", 15.0, None),
        ("m_last", 99.0, None),
        ("m_distinct", 1.0, "user_A"),
        ("m_distinct", 1.0, "user_B"),
        ("m_distinct", 1.0, "user_A"),  # duplicate distinct key
    ]

    for idx, (m_slug, amt, dist_id) in enumerate(test_data):
        engine.ingest_event(
            UsageEvent(
                event_id=f"e_{idx}",
                customer_id="cus_multi",
                meter_slug=m_slug,
                amount=amt,
                timestamp=10.0 + idx,
                distinct_id=dist_id,
            )
        )

    assert engine.get_current_usage("cus_multi", "m_sum") == 35.0
    assert engine.get_current_usage("cus_multi", "m_count") == 3.0
    assert engine.get_current_usage("cus_multi", "m_max") == 105.0
    assert engine.get_current_usage("cus_multi", "m_last") == 99.0
    assert engine.get_current_usage("cus_multi", "m_distinct") == 2.0


@pytest.mark.unit
def test_soft_warning_webhook_at_threshold() -> None:
    """Verify that a warning webhook triggers at 80% usage exactly once per billing cycle."""
    clock = DeterministicClock(initial_time=0.0)
    engine = UsageMeteringEngine(clock=clock)
    engine.register_meter("compute_seconds", MeterAggregationType.SUM)

    plan = QuotaPlan(
        customer_id="cus_warn",
        meter_slug="compute_seconds",
        limit=1_000.0,
        window_seconds=86_400,
        warning_threshold_ratio=0.80,
    )
    engine.set_quota_plan(plan, cycle_start_epoch=0)

    # 1. Ingest 750 units (75%) -> no alert
    engine.ingest_event(
        UsageEvent(
            event_id="e_75",
            customer_id="cus_warn",
            meter_slug="compute_seconds",
            amount=750.0,
            timestamp=10.0,
        )
    )
    assert len(engine.dispatched_webhooks) == 0

    # 2. Ingest 60 units -> total 810 (81%) -> triggers 80% alert
    engine.ingest_event(
        UsageEvent(
            event_id="e_81",
            customer_id="cus_warn",
            meter_slug="compute_seconds",
            amount=60.0,
            timestamp=20.0,
        )
    )
    assert len(engine.dispatched_webhooks) == 1
    alert = engine.dispatched_webhooks[0]
    assert alert.event_type == "quota.threshold_warning"
    assert alert.customer_id == "cus_warn"
    assert alert.current_usage == 810.0
    assert alert.threshold_ratio == 0.80

    # 3. Ingest another 50 units (86%) -> alert does not repeat in same cycle
    engine.ingest_event(
        UsageEvent(
            event_id="e_86",
            customer_id="cus_warn",
            meter_slug="compute_seconds",
            amount=50.0,
            timestamp=30.0,
        )
    )
    assert len(engine.dispatched_webhooks) == 1


@pytest.mark.unit
def test_quota_hard_cap_enforcement_and_headers() -> None:
    """Verify that reaching 100% under HARD_CAP emits 429 Too Many Requests with IETF headers."""
    clock = DeterministicClock(initial_time=0.0)
    engine = UsageMeteringEngine(clock=clock)
    engine.register_meter("tokens", MeterAggregationType.SUM)

    plan = QuotaPlan(
        customer_id="cus_hard",
        meter_slug="tokens",
        limit=500.0,
        window_seconds=3_600,
        policy_type=QuotaPolicyType.HARD_CAP,
    )
    engine.set_quota_plan(plan, cycle_start_epoch=0)

    # Ingest 490 units
    engine.ingest_event(
        UsageEvent(
            event_id="e_init",
            customer_id="cus_hard",
            meter_slug="tokens",
            amount=490.0,
            timestamp=100.0,
        )
    )

    # Request costing 5 units -> allowed (total 495 <= 500)
    eval_ok = engine.evaluate_request("cus_hard", "tokens", cost_units=5.0)
    assert eval_ok.allowed is True
    assert eval_ok.status_code == 200
    assert eval_ok.headers["RateLimit-Policy"] == '"tokens";q=500;w=3600'
    assert eval_ok.headers["RateLimit"] == '"tokens";a=10;w=3600;c=5'
    assert eval_ok.headers["X-RateLimit-Remaining"] == "10"

    # Ingest the 5 units
    engine.ingest_event(
        UsageEvent(
            event_id="e_5",
            customer_id="cus_hard",
            meter_slug="tokens",
            amount=5.0,
            timestamp=200.0,
        )
    )

    # Next request costing 10 units -> projected 505 > 500 -> blocked with 429
    eval_blocked = engine.evaluate_request("cus_hard", "tokens", cost_units=10.0)
    assert eval_blocked.allowed is False
    assert eval_blocked.status_code == 429
    assert eval_blocked.remaining == 0.0
    assert eval_blocked.headers["Retry-After"] == "3600"
    assert eval_blocked.headers["RateLimit"] == '"tokens";a=0;w=3600;c=10'
    assert eval_blocked.problem_details is not None
    assert (
        eval_blocked.problem_details["type"]
        == "https://iana.org/assignments/http-problem-types#quota-exceeded"
    )
    assert eval_blocked.problem_details["status"] == 429
    assert eval_blocked.problem_details["violated-policies"] == ["tokens"]


@pytest.mark.unit
def test_quota_overage_policy_and_financial_accounting() -> None:
    """Verify that reaching 100% under OVERAGE allows requests, tracking overage units and cost."""
    clock = DeterministicClock(initial_time=0.0)
    engine = UsageMeteringEngine(clock=clock)
    engine.register_meter("storage_gb", MeterAggregationType.SUM)

    plan = QuotaPlan(
        customer_id="cus_over",
        meter_slug="storage_gb",
        limit=100.0,
        window_seconds=86_400,
        policy_type=QuotaPolicyType.OVERAGE,
        overage_unit_price_cents=5.0,  # 5 cents ($0.05) per GB over limit
    )
    engine.set_quota_plan(plan, cycle_start_epoch=0)

    # Ingest 100 GB (100% capacity)
    engine.ingest_event(
        UsageEvent(
            event_id="e_base",
            customer_id="cus_over",
            meter_slug="storage_gb",
            amount=100.0,
            timestamp=10.0,
        )
    )

    # Additional 25 GB request -> allowed in overage
    eval_res = engine.evaluate_request("cus_over", "storage_gb", cost_units=25.0)
    assert eval_res.allowed is True
    assert eval_res.status_code == 200
    assert eval_res.in_overage is True
    assert eval_res.overage_units == 25.0
    assert eval_res.overage_cost_cents == 125.0  # 25 * 5.0 cents = 125 cents ($1.25)
    assert eval_res.headers["X-Billing-Overage-Active"] == "true"
    assert eval_res.headers["X-Billing-Overage-Units"] == "25.00"
    assert eval_res.headers["X-Billing-Overage-Cost-Cents"] == "125.00"


@pytest.mark.unit
def test_cycle_advancement_resets_quota_window() -> None:
    """Verify that advancing clock past the billing window resets quota and allows new usage."""
    clock = DeterministicClock(initial_time=0.0)
    engine = UsageMeteringEngine(clock=clock)
    engine.register_meter("queries", MeterAggregationType.SUM)

    plan = QuotaPlan(
        customer_id="cus_cycle",
        meter_slug="queries",
        limit=100.0,
        window_seconds=3_600,
        policy_type=QuotaPolicyType.HARD_CAP,
    )
    engine.set_quota_plan(plan, cycle_start_epoch=0)

    # Exhaust limit
    engine.ingest_event(
        UsageEvent(
            event_id="e_fill",
            customer_id="cus_cycle",
            meter_slug="queries",
            amount=100.0,
            timestamp=100.0,
        )
    )
    assert engine.evaluate_request("cus_cycle", "queries", cost_units=1.0).allowed is False

    # Advance clock past 1-hour cycle (3601 seconds)
    clock.advance(3_601.0)

    # Usage in new cycle is reset to 0.0, request is allowed
    assert engine.get_current_usage("cus_cycle", "queries") == 0.0
    eval_new = engine.evaluate_request("cus_cycle", "queries", cost_units=1.0)
    assert eval_new.allowed is True
    assert eval_new.remaining == 100.0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_asgi_metered_app_http_endpoints() -> None:
    """Verify end-to-end HTTP endpoints for event ingestion, batch, and service quota."""
    clock = DeterministicClock(initial_time=0.0)
    engine = UsageMeteringEngine(clock=clock)
    engine.register_meter("api_requests", MeterAggregationType.SUM)

    plan = QuotaPlan(
        customer_id="cus_http",
        meter_slug="api_requests",
        limit=20.0,
        window_seconds=3_600,
        policy_type=QuotaPolicyType.HARD_CAP,
    )
    engine.set_quota_plan(plan, cycle_start_epoch=0)

    app = create_metered_app(engine)

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        # 1. Ingest batch of events
        batch_payload = {
            "events": [
                {
                    "event_id": f"batch_{i}",
                    "customer_id": "cus_http",
                    "meter_slug": "api_requests",
                    "amount": 5.0,
                    "timestamp": 10.0,
                }
                for i in range(3)
            ]
        }
        res_batch = await client.post("/v1/usage/events/batch", json=batch_payload)
        assert res_batch.status_code == 200
        assert res_batch.json()["accepted_count"] == 3
        assert engine.get_current_usage("cus_http", "api_requests") == 15.0

        # 2. Re-ingest same batch: all marked duplicates
        res_batch_dup = await client.post("/v1/usage/events/batch", json=batch_payload)
        assert res_batch_dup.status_code == 200
        assert res_batch_dup.json()["duplicate_count"] == 3
        assert engine.get_current_usage("cus_http", "api_requests") == 15.0

        # 3. Invoke protected service with cost 3 -> allowed (15 + 3 = 18 <= 20)
        res_invoke = await client.post(
            "/v1/service/invoke?cost=3.0",
            headers={"X-Customer-ID": "cus_http"},
        )
        assert res_invoke.status_code == 200
        assert res_invoke.headers["RateLimit-Policy"] == '"api_requests";q=20;w=3600'
        assert engine.get_current_usage("cus_http", "api_requests") == 18.0

        # 4. Invoke service with cost 5 -> blocked (18 + 5 = 23 > 20) -> 429 Problem Details
        res_blocked = await client.post(
            "/v1/service/invoke?cost=5.0",
            headers={"X-Customer-ID": "cus_http"},
        )
        assert res_blocked.status_code == 429
        assert res_blocked.headers["Content-Type"] == "application/problem+json"
        assert "Retry-After" in res_blocked.headers
        body = res_blocked.json()
        assert body["type"] == "https://iana.org/assignments/http-problem-types#quota-exceeded"
        assert body["status"] == 429
        assert body["violated-policies"] == ["api_requests"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_service_invoke_meters_each_request_once() -> None:
    """Verify every admitted call is metered, and a retried Idempotency-Key is metered once."""
    clock = DeterministicClock(initial_time=0.0)
    engine = UsageMeteringEngine(clock=clock)
    plan = QuotaPlan(customer_id="cus_inv", meter_slug="api_requests", limit=100.0)
    engine.set_quota_plan(plan, cycle_start_epoch=0)
    app = create_metered_app(engine)

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        # Three distinct requests without a key: each is a separate billable event
        for _ in range(3):
            res = await client.post(
                "/v1/service/invoke?cost=2.0", headers={"X-Customer-ID": "cus_inv"}
            )
            assert res.status_code == 200
        assert engine.get_current_usage("cus_inv", "api_requests") == 6.0

        # One request retried twice with the same Idempotency-Key: billed once,
        # and every retry replays the original response and headers
        retry_headers = {"X-Customer-ID": "cus_inv", "Idempotency-Key": "req-42"}
        first = await client.post("/v1/service/invoke?cost=4.0", headers=retry_headers)
        assert first.status_code == 200
        for _ in range(2):
            res = await client.post("/v1/service/invoke?cost=4.0", headers=retry_headers)
            assert res.status_code == 200
            assert res.json() == first.json()
            assert res.headers["RateLimit"] == first.headers["RateLimit"]
        assert engine.get_current_usage("cus_inv", "api_requests") == 10.0

        # Reusing the key for a different request is refused and not metered
        res_reuse = await client.post("/v1/service/invoke?cost=50.0", headers=retry_headers)
        assert res_reuse.status_code == 422
        assert engine.get_current_usage("cus_inv", "api_requests") == 10.0


@pytest.mark.unit
def test_future_dated_events_are_rejected() -> None:
    """Verify events dated beyond the clock-skew allowance cannot dodge the current cycle."""
    clock = DeterministicClock(initial_time=1_000.0)
    engine = UsageMeteringEngine(clock=clock, max_future_skew_seconds=300)
    plan = QuotaPlan(customer_id="cus_fut", meter_slug="tokens", limit=1_000.0)
    engine.set_quota_plan(plan, cycle_start_epoch=0)

    within_skew = UsageEvent(
        event_id="e_skew_ok",
        customer_id="cus_fut",
        meter_slug="tokens",
        amount=7.0,
        timestamp=1_300.0,
    )
    far_future = UsageEvent(
        event_id="e_next_year",
        customer_id="cus_fut",
        meter_slug="tokens",
        amount=900.0,
        timestamp=1_000.0 + 31_536_000.0,
    )
    batch = engine.ingest_batch([within_skew, far_future])
    assert batch.accepted_count == 1
    assert batch.rejected_future_count == 1
    assert batch.results[1].accepted is False
    assert batch.results[1].rejected_future is True
    assert engine.get_current_usage("cus_fut", "tokens") == 7.0

    # A rejected event is not recorded for dedup, so a corrected resend is accepted
    corrected = UsageEvent(
        event_id="e_next_year",
        customer_id="cus_fut",
        meter_slug="tokens",
        amount=900.0,
        timestamp=1_000.0,
    )
    assert engine.ingest_event(corrected).accepted is True
    assert engine.get_current_usage("cus_fut", "tokens") == 907.0
