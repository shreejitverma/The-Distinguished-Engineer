"""Hermetic unit tests for public developer platform engineering.

Verifies deterministic test clocks, sandbox partitioning, egress sinkholing,
OpenAPI schema filtering, and semantic contract diffing.
"""

from __future__ import annotations

import httpx
import pytest

from api_labs.f22_api_governance_at_organizational_scale.public_developer_platform import (
    ChangeSeverity,
    ClockStatus,
    OpenApiContractService,
    PlatformEngine,
    create_app,
)


@pytest.fixture
def platform_engine() -> PlatformEngine:
    """Fixture providing a fresh in-memory platform engine."""
    return PlatformEngine()


@pytest.fixture
def app(platform_engine: PlatformEngine) -> httpx.AsyncClient:
    """Fixture providing an async HTTP client for in-process testing."""
    fastapi_app = create_app(platform_engine)
    transport = httpx.ASGITransport(app=fastapi_app)
    return httpx.AsyncClient(transport=transport, base_url="http://test")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_create_and_query_test_clock_sandbox_only(app: httpx.AsyncClient) -> None:
    """Test clock creation succeeds with sandbox key and is rejected with live key."""
    # Attempt creation with live key -> 403 Forbidden
    live_resp = await app.post(
        "/v1/test_helpers/test_clocks",
        json={"name": "Billing Trial Clock", "frozen_time": 1700000000},
        headers={"Authorization": "Bearer sk_live_tenant1_xyz"},
    )
    assert live_resp.status_code == 403
    assert "strictly confined to sandbox" in live_resp.json()["detail"]

    # Creation with sandbox key -> 201 Created
    sandbox_resp = await app.post(
        "/v1/test_helpers/test_clocks",
        json={"name": "Billing Trial Clock", "frozen_time": 1700000000},
        headers={"Authorization": "Bearer sk_test_tenant1_xyz"},
    )
    assert sandbox_resp.status_code == 201
    data = sandbox_resp.json()
    clock_id = data["id"]
    assert clock_id.startswith("clock_")
    assert data["frozen_time"] == 1700000000
    assert data["status"] == ClockStatus.READY

    # Query created clock
    get_resp = await app.get(
        f"/v1/test_helpers/test_clocks/{clock_id}",
        headers={"Authorization": "Bearer sk_test_tenant1_xyz"},
    )
    assert get_resp.status_code == 200
    assert get_resp.json()["name"] == "Billing Trial Clock"

    # Cross-tenant query -> 404 Not Found
    other_tenant_resp = await app.get(
        f"/v1/test_helpers/test_clocks/{clock_id}",
        headers={"Authorization": "Bearer sk_test_tenant2_abc"},
    )
    assert other_tenant_resp.status_code == 404


@pytest.mark.unit
@pytest.mark.asyncio
async def test_advance_clock_monotonicity_and_validation(app: httpx.AsyncClient) -> None:
    """Test clock can only advance strictly forward in time."""
    # Create clock frozen at T0 = 1700000000
    init_resp = await app.post(
        "/v1/test_helpers/test_clocks",
        json={"name": "Monotonicity Test Clock", "frozen_time": 1700000000},
        headers={"Authorization": "Bearer sk_test_tenantA_key1"},
    )
    clock_id = init_resp.json()["id"]

    # Advancing backwards or to same timestamp -> 400 Bad Request
    backward_resp = await app.post(
        f"/v1/test_helpers/test_clocks/{clock_id}/advance",
        json={"frozen_time": 1699999999},
        headers={"Authorization": "Bearer sk_test_tenantA_key1"},
    )
    assert backward_resp.status_code == 400
    assert "must be strictly greater" in backward_resp.json()["detail"]

    equal_resp = await app.post(
        f"/v1/test_helpers/test_clocks/{clock_id}/advance",
        json={"frozen_time": 1700000000},
        headers={"Authorization": "Bearer sk_test_tenantA_key1"},
    )
    assert equal_resp.status_code == 400

    # Advancing forward by 10 days (864000s) -> 200 OK
    forward_resp = await app.post(
        f"/v1/test_helpers/test_clocks/{clock_id}/advance",
        json={"frozen_time": 1700864000},
        headers={"Authorization": "Bearer sk_test_tenantA_key1"},
    )
    assert forward_resp.status_code == 200
    assert forward_resp.json()["frozen_time"] == 1700864000
    assert forward_resp.json()["status"] == ClockStatus.READY


@pytest.mark.unit
@pytest.mark.asyncio
async def test_subscription_lifecycle_and_virtual_clock_renewal(
    app: httpx.AsyncClient,
) -> None:
    """Advancing clock by 30 days triggers subscription renewal and webhook delivery."""
    headers = {"Authorization": "Bearer sk_test_acme_prod1"}
    t0 = 1700000000  # Initial frozen time

    # 1. Create virtual test clock
    clock_resp = await app.post(
        "/v1/test_helpers/test_clocks",
        json={"name": "Subscription Sim Clock", "frozen_time": t0},
        headers=headers,
    )
    clock_id = clock_resp.json()["id"]

    # 2. Create customer attached to test clock
    cust_resp = await app.post(
        "/v1/customers",
        json={"email": "tester@example.com", "test_clock": clock_id},
        headers=headers,
    )
    assert cust_resp.status_code == 201
    cust_id = cust_resp.json()["id"]
    assert cust_resp.json()["test_clock"] == clock_id
    assert cust_resp.json()["is_sandbox"] is True

    # 3. Create 30-day recurring subscription
    sub_resp = await app.post(
        "/v1/subscriptions",
        json={"customer_id": cust_id, "interval_days": 30},
        headers=headers,
    )
    assert sub_resp.status_code == 201
    sub_data = sub_resp.json()
    sub_id = sub_data["id"]
    initial_period_end = t0 + (30 * 86400)
    assert sub_data["current_period_end"] == initial_period_end

    # Verify no webhooks delivered yet
    sink_before = await app.get("/v1/sandbox/webhooks/sink", headers=headers)
    assert sink_before.status_code == 200
    assert len(sink_before.json()) == 0

    # 4. Advance clock by 31 days (triggering renewal at day 30)
    t_target = t0 + (31 * 86400)
    advance_resp = await app.post(
        f"/v1/test_helpers/test_clocks/{clock_id}/advance",
        json={"frozen_time": t_target},
        headers=headers,
    )
    assert advance_resp.status_code == 200
    assert advance_resp.json()["frozen_time"] == t_target

    # 5. Verify webhook delivered to sandbox sinkhole
    sink_after = await app.get("/v1/sandbox/webhooks/sink", headers=headers)
    assert sink_after.status_code == 200
    deliveries = sink_after.json()
    assert len(deliveries) == 1
    wh = deliveries[0]
    assert wh["event_type"] == "invoice.payment_succeeded"
    assert wh["clock_id"] == clock_id
    assert wh["payload"]["subscription_id"] == sub_id
    # Period end advanced by another 30 days
    assert wh["payload"]["current_period_end"] == initial_period_end + (30 * 86400)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_advance_runs_renewals_scheduled_during_the_same_advance(
    app: httpx.AsyncClient,
) -> None:
    """One advance over three 7-day periods runs every renewal, in order, at its own time."""
    headers = {"Authorization": "Bearer sk_test_weekly_key1"}
    t0 = 1700000000
    week = 7 * 86400

    clock_id = (
        await app.post(
            "/v1/test_helpers/test_clocks",
            json={"name": "Weekly Clock", "frozen_time": t0},
            headers=headers,
        )
    ).json()["id"]
    cust_id = (
        await app.post(
            "/v1/customers",
            json={"email": "weekly@example.com"},
            headers={**headers, "X-Test-Clock": clock_id},
        )
    ).json()["id"]
    sub_resp = await app.post(
        "/v1/subscriptions",
        json={"customer_id": cust_id, "interval_days": 7},
        headers=headers,
    )
    assert sub_resp.json()["current_period_end"] == t0 + week

    # Day 22: renewals are due at days 7, 14, and 21; the next one (day 28) is not.
    advance_resp = await app.post(
        f"/v1/test_helpers/test_clocks/{clock_id}/advance",
        json={"frozen_time": t0 + 22 * 86400},
        headers=headers,
    )
    assert advance_resp.status_code == 200
    assert advance_resp.json()["frozen_time"] == t0 + 22 * 86400

    deliveries = (await app.get("/v1/sandbox/webhooks/sink", headers=headers)).json()
    assert [d["delivered_at"] for d in deliveries] == [t0 + week, t0 + 2 * week, t0 + 3 * week]
    assert [d["payload"]["current_period_end"] for d in deliveries] == [
        t0 + 2 * week,
        t0 + 3 * week,
        t0 + 4 * week,
    ]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_sandbox_live_cross_partition_isolation(app: httpx.AsyncClient) -> None:
    """Verifies strict boundary enforcement between live and sandbox partitions."""
    live_headers = {"Authorization": "Bearer sk_live_corp_key1"}
    sandbox_headers = {"Authorization": "Bearer sk_test_corp_key1"}

    # Live customer cannot have a test clock
    bad_live_cust = await app.post(
        "/v1/customers",
        json={"email": "ceo@corp.com", "test_clock": "clock_fake123"},
        headers=live_headers,
    )
    assert bad_live_cust.status_code == 400
    assert "Cannot attach a test clock to a live" in bad_live_cust.json()["detail"]

    # Create legitimate live customer
    live_cust = await app.post(
        "/v1/customers",
        json={"email": "ceo@corp.com"},
        headers=live_headers,
    )
    assert live_cust.status_code == 201
    live_cust_id = live_cust.json()["id"]
    assert live_cust.json()["is_sandbox"] is False

    # Sandbox token attempting to create subscription on live customer -> 403 Forbidden
    cross_sub = await app.post(
        "/v1/subscriptions",
        json={"customer_id": live_cust_id, "interval_days": 30},
        headers=sandbox_headers,
    )
    assert cross_sub.status_code == 403
    assert "Cross-partition access violation" in cross_sub.json()["detail"]

    # Live token attempting to inspect sandbox webhook sinkhole -> 403 Forbidden
    sink_forbidden = await app.get("/v1/sandbox/webhooks/sink", headers=live_headers)
    assert sink_forbidden.status_code == 403


@pytest.mark.unit
def test_openapi_schema_filtering_strips_internal_extensions(
    platform_engine: PlatformEngine,
) -> None:
    """Public OpenAPI explorer schema strips routes and components tagged x-internal."""
    fastapi_app = create_app(platform_engine)
    raw_openapi = fastapi_app.openapi()

    # Raw OpenAPI contains the internal sinkhole route
    assert "/v1/sandbox/webhooks/sink" in raw_openapi["paths"]
    assert "/v1/internal/health" in raw_openapi["paths"]

    # Filtered OpenAPI removes internal routes
    filtered = OpenApiContractService.filter_public_schema(raw_openapi)
    assert "/v1/sandbox/webhooks/sink" not in filtered["paths"]
    assert "/v1/internal/health" not in filtered["paths"]

    # Public routes remain intact
    assert "/v1/customers" in filtered["paths"]
    assert "/v1/subscriptions" in filtered["paths"]
    assert "/v1/test_helpers/test_clocks" in filtered["paths"]


@pytest.mark.unit
def test_semantic_contract_diff_detects_breaking_changes() -> None:
    """OpenAPI diff engine accurately classifies breaking removals and non-breaking additions."""
    v1_spec = {
        "paths": {
            "/v1/customers": {
                "get": {"operationId": "listCustomers"},
                "post": {"operationId": "createCustomer"},
            },
            "/v1/charges": {
                "post": {"operationId": "createCharge", "deprecated": False},
            },
        }
    }

    # v2 removes /v1/customers GET (breaking), deprecates /v1/charges POST (non-breaking),
    # and adds /v1/refunds (non-breaking)
    v2_spec = {
        "paths": {
            "/v1/customers": {
                "post": {"operationId": "createCustomer"},
            },
            "/v1/charges": {
                "post": {"operationId": "createCharge", "deprecated": True},
            },
            "/v1/refunds": {
                "post": {"operationId": "createRefund"},
            },
        }
    }

    changes = OpenApiContractService.diff_contracts(v1_spec, v2_spec)
    assert len(changes) == 3

    # Categorize changes
    breaking = [c for c in changes if c.severity == ChangeSeverity.BREAKING]
    non_breaking = [c for c in changes if c.severity == ChangeSeverity.NON_BREAKING]

    assert len(breaking) == 1
    assert breaking[0].change_type == "operation_removed"
    assert breaking[0].path == "/v1/customers"
    assert breaking[0].method == "GET"

    assert len(non_breaking) == 2
    types = {c.change_type for c in non_breaking}
    assert types == {"operation_deprecated", "path_added"}
