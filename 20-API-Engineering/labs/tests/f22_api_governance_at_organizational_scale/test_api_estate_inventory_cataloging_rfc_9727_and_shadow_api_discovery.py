"""Tests for RFC 9727 api-catalog aggregation and gateway reconciliation.

All tests are unit tests running in-memory without external sockets or network access.
"""

from __future__ import annotations

from typing import Any

import pytest

from api_labs.f22_api_governance_at_organizational_scale.estate_inventory import (
    RFC_9727_PROFILE_URI,
    EndpointState,
    EstateInventoryReconciler,
    GatewayAccessLog,
    MatchStatus,
    OperationMetadata,
    RouteRegistry,
    collapse_path_parameters,
    normalize_path,
    parse_rfc9727_catalog,
)


@pytest.mark.unit
def test_rfc9727_linkset_parsing_valid() -> None:
    """Verifies parsing of an RFC 9264 / RFC 9727 application/linkset+json document."""
    payload: dict[str, Any] = {
        "linkset": [
            {
                "anchor": "https://api.example.com/v1/payments",
                "service-desc": [
                    {
                        "href": "https://api.example.com/specs/payments-openapi.json",
                        "type": "application/vnd.oai.openapi+json",
                        "profile": RFC_9727_PROFILE_URI,
                    }
                ],
                "service-doc": [
                    {
                        "href": "https://developer.example.com/docs/payments",
                        "type": "text/html",
                    }
                ],
                "service-meta": [
                    {
                        "href": "https://api.example.com/meta/payments",
                        "type": "application/json",
                    }
                ],
                "status": [
                    {
                        "href": "https://status.example.com/services/payments",
                        "title": "Payments Health Indicator",
                    }
                ],
                "item": [
                    {"href": "https://api.example.com/v1/payments/charges"},
                    {"href": "https://api.example.com/v1/payments/refunds"},
                ],
                "api-catalog": [
                    {
                        "href": "https://identity.example.net/.well-known/api-catalog",
                        "title": "Identity Domain Catalog",
                    }
                ],
            }
        ]
    }

    doc = parse_rfc9727_catalog(payload)
    assert len(doc.anchors) == 1
    anchor = doc.anchors[0]
    assert anchor.anchor == "https://api.example.com/v1/payments"

    # service-desc assertions
    assert len(anchor.service_desc) == 1
    desc = anchor.service_desc[0]
    assert desc.href == "https://api.example.com/specs/payments-openapi.json"
    assert desc.type == "application/vnd.oai.openapi+json"
    assert desc.profile == RFC_9727_PROFILE_URI

    # nested catalogs assertions
    assert len(doc.all_child_catalogs) == 1
    assert doc.all_child_catalogs[0].href == "https://identity.example.net/.well-known/api-catalog"


@pytest.mark.unit
def test_rfc9727_linkset_parsing_invalid() -> None:
    """Verifies that malformed catalog payloads raise ValueError."""
    with pytest.raises(ValueError, match="top-level 'linkset' array"):
        parse_rfc9727_catalog({"not_a_linkset": []})

    with pytest.raises(ValueError, match="must be a list"):
        parse_rfc9727_catalog({"linkset": "invalid_string_not_list"})


@pytest.mark.unit
def test_route_pattern_precedence_concrete_over_parameter() -> None:
    """Verifies OpenAPI 3.1.0 Section 4.8.8.2: concrete paths match before templated ones."""
    registry = RouteRegistry()
    registry.register_route(
        "/api/v1/users/{userId}",
        "GET",
        OperationMetadata(operation_id="getUserById"),
    )
    registry.register_route(
        "/api/v1/users/export",
        "GET",
        OperationMetadata(operation_id="exportAllUsers"),
    )

    # Concrete segment /export must match exportAllUsers, not getUserById with userId='export'
    res_export = registry.match_route("/api/v1/users/export", "GET")
    assert res_export.status == MatchStatus.MATCHED
    assert res_export.matched_template == "/api/v1/users/export"
    assert res_export.operation_metadata is not None
    assert res_export.operation_metadata.operation_id == "exportAllUsers"
    assert res_export.path_parameters == {}

    # Dynamic ID must match getUserById with captured userId parameter
    res_user = registry.match_route("/api/v1/users/12345", "GET")
    assert res_user.status == MatchStatus.MATCHED
    assert res_user.matched_template == "/api/v1/users/{userId}"
    assert res_user.operation_metadata is not None
    assert res_user.operation_metadata.operation_id == "getUserById"
    assert res_user.path_parameters == {"userId": "12345"}


@pytest.mark.unit
def test_route_pattern_method_not_allowed() -> None:
    """Verifies method matching and detection of undocumented/disallowed HTTP methods."""
    registry = RouteRegistry()
    registry.register_route(
        "/api/v1/orders/{orderId}",
        "GET",
        OperationMetadata(operation_id="getOrder"),
    )
    registry.register_route(
        "/api/v1/orders/{orderId}",
        "PUT",
        OperationMetadata(operation_id="updateOrder"),
    )

    # Valid methods
    res_get = registry.match_route("/api/v1/orders/ORD-99", "GET")
    assert res_get.status == MatchStatus.MATCHED

    # Undocumented method on valid route
    res_delete = registry.match_route("/api/v1/orders/ORD-99", "DELETE")
    assert res_delete.status == MatchStatus.METHOD_NOT_ALLOWED
    assert res_delete.matched_template == "/api/v1/orders/{orderId}"
    assert res_delete.allowed_methods == frozenset({"GET", "PUT"})


@pytest.mark.unit
def test_uri_path_normalization() -> None:
    """Verifies RFC 3986 path normalization removes dot-segments and duplicate slashes."""
    assert normalize_path("/api/v1//users///list") == "/api/v1/users/list"
    assert normalize_path("/api/v1/internal/../users/123") == "/api/v1/users/123"
    assert normalize_path("/api/v1/users/./export?query=test#hash") == "/api/v1/users/export"
    assert normalize_path("api/v1/users") == "/api/v1/users"
    # posixpath.normpath keeps exactly two leading slashes; the normalizer must not.
    assert normalize_path("//admin/keys") == "/admin/keys"
    # RFC 3986 Section 5.2.4: a final ".." leaves a trailing slash; ".." never climbs above root.
    assert normalize_path("/a/b/..") == "/a/"
    assert normalize_path("/../admin") == "/admin"
    # RFC 3986 Section 6.2.2.2: encoded unreserved dots are decoded before dot removal.
    assert normalize_path("/public/%2e%2E/admin") == "/admin"
    # Reserved %2F stays encoded (hex upper-cased), so it is not treated as a separator.
    assert normalize_path("/public%2f..%2fadmin") == "/public%2F..%2Fadmin"


@pytest.mark.unit
def test_high_cardinality_parameter_collapse() -> None:
    """Verifies collapsing UUIDs, integer IDs, and hashes into normalized placeholders."""
    p_uuid = collapse_path_parameters(
        "/api/v1/tenants/550e8400-e29b-41d4-a716-446655440000/profiles"
    )
    assert p_uuid == "/api/v1/tenants/{uuid}/profiles"

    p_id = collapse_path_parameters("/api/v1/users/982341/orders/4019")
    assert p_id == "/api/v1/users/{id}/orders/{id}"

    p_hex = collapse_path_parameters("/api/v1/blobs/507f1f77bcf86cd799439011/raw")
    assert p_hex == "/api/v1/blobs/{hex_id}/raw"

    collapsed_auth_route = collapse_path_parameters(
        "/api/v1/sessions/eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9/validate"
    )
    assert collapsed_auth_route == "/api/v1/sessions/{token}/validate"


@pytest.mark.unit
def test_estate_reconciliation_tri_state_and_metrics() -> None:
    """Reconcile catalog OpenAPI contracts against simulated gateway traffic."""
    reconciler = EstateInventoryReconciler()

    # 1. Register OpenAPI specification
    openapi_spec: dict[str, Any] = {
        "openapi": "3.1.0",
        "info": {"title": "Core Banking API", "version": "1.0.0"},
        "paths": {
            "/api/v1/accounts": {
                "get": {
                    "operationId": "listAccounts",
                    "summary": "List customer accounts",
                },
                "post": {
                    "operationId": "createAccount",
                    "summary": "Create account",
                },
            },
            "/api/v1/accounts/{id}": {
                "get": {
                    "operationId": "getAccount",
                    "summary": "Get account details",
                }
            },
            "/api/v1/legacy/transfers": {
                "get": {
                    "operationId": "listLegacyTransfers",
                    "summary": "Deprecated transfer listing",
                    "deprecated": True,
                }
            },
            "/api/v1/abandoned/reports": {
                "get": {
                    "operationId": "getAbandonedReports",
                    "summary": "Never called endpoint",
                }
            },
        },
    }
    reconciler.register_openapi_spec(
        openapi_spec, spec_url="https://api.example.com/specs/banking.json"
    )

    # 2. Simulate gateway access logs
    logs: list[GatewayAccessLog] = [
        # Active documented calls
        GatewayAccessLog(method="GET", raw_path="/api/v1/accounts", status_code=200),
        GatewayAccessLog(method="GET", raw_path="/api/v1/accounts", status_code=200),
        GatewayAccessLog(method="POST", raw_path="/api/v1/accounts", status_code=201),
        GatewayAccessLog(method="GET", raw_path="/api/v1/accounts/1001", status_code=200),
        GatewayAccessLog(method="GET", raw_path="/api/v1/accounts/1002", status_code=200),
        GatewayAccessLog(method="GET", raw_path="/api/v1/accounts/1003", status_code=404),
        # Deprecated active call
        GatewayAccessLog(method="GET", raw_path="/api/v1/legacy/transfers", status_code=200),
        # Method drift: DELETE on /api/v1/accounts/{id} (path exists, DELETE is not in spec)
        GatewayAccessLog(method="DELETE", raw_path="/api/v1/accounts/1001", status_code=204),
        # Undocumented shadow endpoint: debug backdoor with high-cardinality IDs
        GatewayAccessLog(
            method="POST",
            raw_path="/api/v1/internal/debug/users/4501/impersonate",
            status_code=200,
        ),
        GatewayAccessLog(
            method="POST",
            raw_path="/api/v1/internal/debug/users/9821/impersonate",
            status_code=500,
        ),
    ]

    report = reconciler.reconcile_traffic(logs)

    # Summary metric assertions: 5 registered ops across 4 paths
    assert report.total_registered_endpoints == 5
    assert report.total_observed_requests == 10

    # Active documented: GET /accounts, POST /accounts, GET /accounts/{id} -> 3
    assert report.active_documented_count == 3
    # Deprecated active: GET /legacy/transfers -> 1
    assert report.deprecated_active_count == 1
    # Zombie: GET /abandoned/reports -> 1
    assert report.zombie_endpoint_count == 1
    # Method drift: DELETE /api/v1/accounts/{id} -> 1
    assert report.method_drift_count == 1
    # Shadow endpoint: POST /api/v1/internal/debug/users/{id}/impersonate -> 1
    assert report.shadow_endpoint_count == 1

    # Check shadow endpoints list and risk scoring
    shadows = report.shadow_endpoints
    assert len(shadows) == 1
    shadow = shadows[0]
    assert shadow.path_pattern == "/api/v1/internal/debug/users/{id}/impersonate"
    assert shadow.method == "POST"
    assert shadow.state == EndpointState.SHADOW_ENDPOINT
    assert shadow.request_count == 2
    assert shadow.status_counts == {200: 1, 500: 1}
    # shadow 6.0 + POST 1.5 + keyword 2.0 + 5xx share 1.0 = 10.5, capped at 10.0
    assert shadow.risk_score == 10.0
    assert len(shadow.sample_raw_paths) == 2

    # Check zombie endpoint
    zombies = report.zombie_endpoints
    assert len(zombies) == 1
    zombie = zombies[0]
    assert zombie.path_pattern == "/api/v1/abandoned/reports"
    assert zombie.state == EndpointState.ZOMBIE_ENDPOINT
    assert zombie.request_count == 0

    # Check coverage calculations
    # Total unique observed routes: active(3) + dep(1) + shadow(1) + drift(1) = 6
    # Catalog coverage: (3 + 1) / 6 = 66.67%
    assert report.catalog_coverage_pct == pytest.approx(66.67, 0.01)
    # Zombie ratio: 1 / 5 = 20.0%
    assert report.zombie_ratio_pct == 20.0
