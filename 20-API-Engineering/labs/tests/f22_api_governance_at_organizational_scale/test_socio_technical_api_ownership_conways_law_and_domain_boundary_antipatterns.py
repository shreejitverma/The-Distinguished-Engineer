"""Tests for Socio-Technical API Ownership and Domain Boundary Antipatterns.

Proves:
1. Table-backed endpoints leak internal storage details, allow mass-assignment
   privilege escalation, and leak raw SQL integrity constraints.
2. Org-chart-mirrored endpoints force client orchestration across internal teams
   and break upon internal organizational restructuring.
3. Domain-driven aggregate roots with an Anti-Corruption Layer (ACL) maintain
   a stable contract, reject mass-assignment, use RFC 9457 problem details,
   and insulate clients from database migrations and internal team reorganizations.
"""

from __future__ import annotations

import httpx
import pytest

from api_labs.f22_api_governance_at_organizational_scale.socio_technical_api_ownership import (
    build_application,
)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_table_backed_api_leaks_storage_internals_and_mass_assignment() -> None:
    """Verifies table-backed APIs leak columns and allow mass-assignment."""
    app, storage, _fleet, _acl = build_application()

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        # Client sends payload containing internal audit and privileged columns
        response = await client.post(
            "/db/users",
            json={
                "username": "attacker",
                "email": "attacker@example.com",
                "is_admin": True,  # Mass-assignment injection of privileged field
                "credit_balance_cents": 999999,
            },
        )
        assert response.status_code == 201
        data = response.json()

        # The internal DB fields are directly leaked
        assert data["id"] == 1
        assert "credential_hash" in data
        assert "is_deleted" in data
        assert data["is_admin"] is True  # Privileged field successfully modified
        assert data["credit_balance_cents"] == 999999

        # Stored state reflects the compromised table
        assert storage.users[1].is_admin is True


@pytest.mark.unit
@pytest.mark.asyncio
async def test_table_backed_api_leaks_database_integrity_errors() -> None:
    """Verifies table-backed APIs leak raw SQL constraints instead of domain errors."""
    app, _storage, _fleet, _acl = build_application()

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        # Attempt to create order referencing non-existent user_id foreign key
        response = await client.post(
            "/db/orders",
            json={
                "user_id": 9999,
                "total_amount_cents": 5000,
            },
        )
        assert response.status_code == 500
        error_detail = response.json()["detail"]
        # Internal database implementation leaked
        assert "Database IntegrityError" in error_detail
        assert "Foreign key violation: user_id=9999" in error_detail


@pytest.mark.unit
@pytest.mark.asyncio
async def test_org_chart_mirrored_api_breaks_on_reorganization() -> None:
    """Verifies endpoints mirroring team org charts break when teams reorganize."""
    app, _storage, fleet, _acl = build_application()

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        # Phase 1: Client coordinates across multiple team-named endpoints
        inv_res = await client.post(
            "/org/billing-team/invoices",
            json={"customer_id": "cust_123", "amount_cents": 10000},
        )
        assert inv_res.status_code == 200

        res_res = await client.post(
            "/org/inventory-team/reservations",
            json={"sku": "SKU-PROD-01", "qty": 2},
        )
        assert res_res.status_code == 200
        res_data = res_res.json()

        disp_res = await client.post(
            "/org/warehouse-team/dispatches",
            json={
                "reservation_id": res_data["reservation_id"],
                "destination": "123 Main St",
            },
        )
        assert disp_res.status_code == 200

        # Phase 2: Corporate reorganization merges Inventory and Warehouse into SupplyChain
        fleet.reorganize_teams()

        # Phase 3: Client's external integration immediately breaks
        broken_res = await client.post(
            "/org/inventory-team/reservations",
            json={"sku": "SKU-PROD-01", "qty": 2},
        )
        assert broken_res.status_code == 410
        assert "dissolved in 2026 reorg" in broken_res.json()["detail"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_domain_driven_api_rejects_mass_assignment() -> None:
    """Demonstrates that strict domain DTOs forbid extra fields, preventing mass-assignment."""
    app, _storage, _fleet, _acl = build_application()

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        # Attempt to inject extra privileged fields into domain endpoint
        response = await client.post(
            "/v1/orders",
            json={
                "customer_reference": "acme_corp",
                "items": [{"sku": "SKU-PROD-01", "quantity": 5, "unit_price_cents": 2000}],
                "shipping_address": "456 Enterprise Way",
                "is_admin": True,  # Extra forbidden field
            },
        )
        # Pydantic extra='forbid' triggers 422 Unprocessable Entity
        assert response.status_code == 422
        body = response.json()
        assert "detail" in body
        # Confirm that the forbidden field is specifically flagged
        errors = body["detail"]
        assert any(
            err.get("loc") == ["body", "is_admin"] and "extra" in err.get("type", "")
            for err in errors
        )


@pytest.mark.unit
@pytest.mark.asyncio
async def test_domain_driven_api_insulates_from_storage_and_org_changes() -> None:
    """Verifies domain aggregate root remains stable even when internal systems reorganize."""
    app, storage, fleet, _acl = build_application()

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        # Client places order via unified domain endpoint
        response = await client.post(
            "/v1/orders",
            json={
                "customer_reference": "client_alpha",
                "items": [
                    {"sku": "SKU-A", "quantity": 2, "unit_price_cents": 1500},
                    {"sku": "SKU-B", "quantity": 1, "unit_price_cents": 3000},
                ],
                "shipping_address": "789 Horizon Blvd",
            },
        )
        assert response.status_code == 201
        order = response.json()
        assert order["customer_reference"] == "client_alpha"
        assert order["total_amount_cents"] == 6000
        assert order["status"] == "CONFIRMED"
        assert order["items_count"] == 2
        order_id = order["order_id"]

        # Corporate reorg happens internally
        fleet.reorganize_teams()

        # Database schema/state changes internally
        storage.insert_user("new_user", "new@example.com", "hash")

        # Public domain contract is completely unaffected and continues to function
        get_res = await client.get(f"/v1/orders/{order_id}")
        assert get_res.status_code == 200
        assert get_res.json()["order_id"] == order_id
        assert get_res.json()["total_amount_cents"] == 6000


@pytest.mark.unit
@pytest.mark.asyncio
async def test_domain_driven_api_rfc_9457_problem_details_on_missing_resource() -> None:
    """Demonstrates RFC 9457 application/problem+json formatting for missing domain resources."""
    app, _storage, _fleet, _acl = build_application()

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        response = await client.get("/v1/orders/ord_nonexistent")
        assert response.status_code == 404
        assert response.headers["content-type"] == "application/problem+json"
        problem = response.json()
        assert problem["type"] == "https://api.example.com/problems/not-found"
        assert problem["title"] == "Order Not Found"
        assert problem["status"] == 404
        assert "ord_nonexistent" in problem["detail"]
        assert problem["instance"] == "/v1/orders/ord_nonexistent"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_acl_maps_each_customer_to_its_own_internal_key_and_hides_it() -> None:
    """Verifies the ACL translates public references to private keys and never leaks them."""
    app, storage, _fleet, acl = build_application()

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        item = {"sku": "SKU-A", "quantity": 1, "unit_price_cents": 100}
        orders: list[dict[str, object]] = []
        for reference in ("customer_one", "customer_two", "customer_one"):
            response = await client.post(
                "/v1/orders",
                json={
                    "customer_reference": reference,
                    "items": [item],
                    "shipping_address": "1 Domain Street",
                },
            )
            assert response.status_code == 201
            body: dict[str, object] = response.json()
            orders.append(body)

        # Internal surrogate keys, foreign keys, and DB columns never cross the boundary
        for order in orders:
            assert set(order) == {
                "order_id",
                "customer_reference",
                "status",
                "total_amount_cents",
                "items_count",
                "placed_at",
            }

        # Each public reference resolves to exactly one internal user row
        assert len(storage.users) == 2
        one = acl.customer_key_map["customer_one"]
        two = acl.customer_key_map["customer_two"]
        assert one != two
        internal_owners = [storage.orders[i].user_id for i in sorted(storage.orders)]
        assert internal_owners == [one, two, one]
