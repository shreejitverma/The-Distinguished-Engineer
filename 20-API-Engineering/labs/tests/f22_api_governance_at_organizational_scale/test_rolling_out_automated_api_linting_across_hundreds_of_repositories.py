"""Tests for rolling out automated API linting across hundreds of repositories.

Verifies baseline suppression ratchets, severity tiers, and zero-regression CI gates
across OpenAPI 3.x specifications and Protobuf schemas.
"""

from __future__ import annotations

from typing import Any

import pytest

from api_labs.f22_api_governance_at_organizational_scale.lint_ratchet import (
    BaselineEntry,
    BaselineManifest,
    RatchetMode,
    Severity,
    SeverityTier,
    canonical_json_pointer,
    compute_fingerprint,
    create_violation,
    dump_baseline,
    escape_json_pointer_token,
    evaluate_ratchet,
    lint_openapi_contract,
    lint_protobuf_schema,
    load_baseline,
)


@pytest.mark.unit
def test_rfc6901_json_pointer_escaping_and_construction() -> None:
    """RFC 6901 Section 3 requires escaping ~ as ~0 and / as ~1."""
    assert escape_json_pointer_token("orders/items") == "orders~1items"
    assert escape_json_pointer_token("user~profile") == "user~0profile"
    assert escape_json_pointer_token("path~1/segment") == "path~01~1segment"

    ptr = canonical_json_pointer(("paths", "/orders/{order_id}", "get", "responses", "404"))
    assert ptr == "#/paths/~1orders~1{order_id}/get/responses/404"

    empty_ptr = canonical_json_pointer(())
    assert empty_ptr == "#"


@pytest.mark.unit
def test_spectral_style_segment_array_with_integer_index_maps_to_stable_pointer() -> None:
    """Spectral `path` is a Segment[] (string or number); an index must not change identity."""
    spectral_path: tuple[str | int, ...] = ("paths", "/orders/{id}", "get", "parameters", 0)
    ptr = canonical_json_pointer(spectral_path)
    assert ptr == "#/paths/~1orders~1{id}/get/parameters/0"

    # An integer index and its decimal string produce the same pointer, hence the same fingerprint.
    as_strings = tuple(str(t) for t in spectral_path)
    assert canonical_json_pointer(as_strings) == ptr
    assert compute_fingerprint("oas3-parameter-description", ptr) == compute_fingerprint(
        "oas3-parameter-description", canonical_json_pointer(as_strings)
    )


@pytest.mark.unit
def test_fingerprint_deterministic_and_line_number_independent() -> None:
    """Fingerprints are stable across whitespace, line shifts, and file reformatting."""
    rule_id = "acme-error-problem-json"
    path = "#/paths/~1v1~1payments/post/responses/400"

    fp1 = compute_fingerprint(rule_id, path)
    fp2 = compute_fingerprint(rule_id, f"  {path}  ")

    assert fp1 == fp2
    assert len(fp1) == 16
    assert isinstance(fp1, str)


@pytest.mark.unit
def test_tier1_critical_violations_never_suppressed_in_check_or_generate() -> None:
    """Tier 1 syntax and spec validity violations cannot be baselined and always fail CI."""
    t1_violation = create_violation(
        rule_id="oas-spec-version-valid",
        path="#/openapi",
        message="Spec version is missing or unsupported",
        severity=Severity.ERROR,
        tier=SeverityTier.TIER_1_CRITICAL,
    )
    t2_violation = create_violation(
        rule_id="acme-path-kebab-case",
        path="#/paths/~1userOrders",
        message="Path must be kebab-case",
        severity=Severity.ERROR,
        tier=SeverityTier.TIER_2_GOVERNANCE,
    )

    # In GENERATE mode: unsuppressible Tier 1 stops generation and fails exit code
    gen_result = evaluate_ratchet([t1_violation, t2_violation], None, RatchetMode.GENERATE)
    assert not gen_result.passed
    assert gen_result.exit_code == 1
    assert len(gen_result.unsuppressible_violations) == 1
    assert gen_result.unsuppressible_violations[0].rule_id == "oas-spec-version-valid"

    # In CHECK mode with a baseline that attempts to suppress Tier 1: still rejected
    fake_baseline = BaselineManifest(
        version=1,
        generated_at="2026-11-26T00:00:00Z",
        total_suppressed=2,
        entries={
            t1_violation.fingerprint: BaselineEntry(
                rule_id=t1_violation.rule_id,
                path=t1_violation.path,
                fingerprint=t1_violation.fingerprint,
                first_observed="2026-11-20T00:00:00Z",
            ),
            t2_violation.fingerprint: BaselineEntry(
                rule_id=t2_violation.rule_id,
                path=t2_violation.path,
                fingerprint=t2_violation.fingerprint,
                first_observed="2026-11-20T00:00:00Z",
            ),
        },
    )

    check_result = evaluate_ratchet([t1_violation, t2_violation], fake_baseline, RatchetMode.CHECK)
    assert not check_result.passed
    assert check_result.exit_code == 1
    assert len(check_result.unsuppressible_violations) == 1


@pytest.mark.unit
def test_baseline_suppression_and_zero_regression_ci_gate() -> None:
    """Legacy Tier 2 violations pass via baseline, while new violations fail the CI gate."""
    legacy_violation = create_violation(
        rule_id="acme-error-problem-json",
        path="#/paths/~1legacy~1checkout/post/responses/404",
        message="Missing RFC 9457 error schema",
        severity=Severity.ERROR,
        tier=SeverityTier.TIER_2_GOVERNANCE,
    )
    new_violation = create_violation(
        rule_id="acme-operation-id-required",
        path="#/paths/~1v2~1orders/get/operationId",
        message="Missing operationId on new endpoint",
        severity=Severity.ERROR,
        tier=SeverityTier.TIER_2_GOVERNANCE,
    )

    baseline = BaselineManifest(
        version=1,
        generated_at="2026-11-26T00:00:00Z",
        total_suppressed=1,
        entries={
            legacy_violation.fingerprint: BaselineEntry(
                rule_id=legacy_violation.rule_id,
                path=legacy_violation.path,
                fingerprint=legacy_violation.fingerprint,
                first_observed="2026-11-01T00:00:00Z",
            )
        },
    )

    # Scenario A: Pull Request touches other files, legacy debt remains -> PASSES
    clean_run = evaluate_ratchet([legacy_violation], baseline, RatchetMode.CHECK)
    assert clean_run.passed
    assert clean_run.exit_code == 0
    assert len(clean_run.suppressed_violations) == 1
    assert len(clean_run.new_violations) == 0

    # Scenario B: Developer adds new unratcheted endpoint with style violation -> FAILS
    regressed_run = evaluate_ratchet([legacy_violation, new_violation], baseline, RatchetMode.CHECK)
    assert not regressed_run.passed
    assert regressed_run.exit_code == 1
    assert len(regressed_run.new_violations) == 1
    assert regressed_run.new_violations[0].path == "#/paths/~1v2~1orders/get/operationId"


@pytest.mark.unit
def test_strict_ratchet_mode_detects_stale_baseline_entries() -> None:
    """Strict ratchet mode fails CI when legacy debt is resolved but baseline is not committed."""
    v1 = create_violation(
        rule_id="acme-path-kebab-case",
        path="#/paths/~1oldApi",
        message="Non-kebab path",
        severity=Severity.ERROR,
        tier=SeverityTier.TIER_2_GOVERNANCE,
    )
    v2 = create_violation(
        rule_id="acme-collection-pagination",
        path="#/paths/~1items",
        message="Missing pagination",
        severity=Severity.WARN,
        tier=SeverityTier.TIER_2_GOVERNANCE,
    )

    baseline = BaselineManifest(
        version=1,
        generated_at="2026-11-01T00:00:00Z",
        total_suppressed=2,
        entries={
            v1.fingerprint: BaselineEntry(
                rule_id=v1.rule_id,
                path=v1.path,
                fingerprint=v1.fingerprint,
                first_observed="2026-11-01T00:00:00Z",
            ),
            v2.fingerprint: BaselineEntry(
                rule_id=v2.rule_id,
                path=v2.path,
                fingerprint=v2.fingerprint,
                first_observed="2026-11-01T00:00:00Z",
            ),
        },
    )

    # Developer refactors and fixes v1, leaving only v2 active
    current = [v2]

    # In normal CHECK mode: passes
    check_run = evaluate_ratchet(current, baseline, RatchetMode.CHECK)
    assert check_run.passed
    assert len(check_run.resolved_entries) == 1
    assert check_run.resolved_entries[0].fingerprint == v1.fingerprint

    # In STRICT_RATCHET mode: fails to enforce ratcheting down baseline in Git
    strict_run = evaluate_ratchet(current, baseline, RatchetMode.STRICT_RATCHET)
    assert not strict_run.passed
    assert strict_run.exit_code == 1
    assert len(strict_run.resolved_entries) == 1


@pytest.mark.unit
def test_auto_update_mode_produces_monotonic_downward_ratchet() -> None:
    """Auto-update mode prunes resolved violations and decrements total_suppressed."""
    v1 = create_violation(
        rule_id="acme-path-kebab-case",
        path="#/paths/~1legacy_v1",
        message="Non-kebab path",
        severity=Severity.ERROR,
        tier=SeverityTier.TIER_2_GOVERNANCE,
    )
    v2 = create_violation(
        rule_id="acme-error-problem-json",
        path="#/paths/~1legacy_v2/get/responses/500",
        message="Missing RFC 9457 error schema",
        severity=Severity.ERROR,
        tier=SeverityTier.TIER_2_GOVERNANCE,
    )

    baseline = BaselineManifest(
        version=1,
        generated_at="2026-11-01T00:00:00Z",
        total_suppressed=2,
        entries={
            v1.fingerprint: BaselineEntry(
                rule_id=v1.rule_id,
                path=v1.path,
                fingerprint=v1.fingerprint,
                first_observed="2026-11-01T00:00:00Z",
            ),
            v2.fingerprint: BaselineEntry(
                rule_id=v2.rule_id,
                path=v2.path,
                fingerprint=v2.fingerprint,
                first_observed="2026-11-01T00:00:00Z",
            ),
        },
    )

    # Service team resolved v1; only v2 remains
    auto_run = evaluate_ratchet(
        [v2],
        baseline,
        RatchetMode.AUTO_UPDATE,
        current_time="2026-11-26T15:00:00Z",
    )
    assert auto_run.passed
    assert auto_run.exit_code == 0
    assert auto_run.updated_manifest is not None
    assert auto_run.updated_manifest.total_suppressed == 1
    assert v1.fingerprint not in auto_run.updated_manifest.entries
    assert v2.fingerprint in auto_run.updated_manifest.entries


@pytest.mark.unit
def test_baseline_expiration_window_enforcement() -> None:
    """Baseline entries with expired grace periods are treated as new violations."""
    expiring_violation = create_violation(
        rule_id="acme-operation-id-required",
        path="#/paths/~1temp~1export/get/operationId",
        message="Missing operationId",
        severity=Severity.ERROR,
        tier=SeverityTier.TIER_2_GOVERNANCE,
    )

    baseline = BaselineManifest(
        version=1,
        generated_at="2026-09-01T00:00:00Z",
        total_suppressed=1,
        entries={
            expiring_violation.fingerprint: BaselineEntry(
                rule_id=expiring_violation.rule_id,
                path=expiring_violation.path,
                fingerprint=expiring_violation.fingerprint,
                first_observed="2026-09-01T00:00:00Z",
                expires_at="2026-11-01T00:00:00Z",  # Expired before 2026-11-26
            )
        },
    )

    result = evaluate_ratchet(
        [expiring_violation],
        baseline,
        RatchetMode.CHECK,
        current_time="2026-11-26T12:00:00Z",
    )
    assert not result.passed
    assert result.exit_code == 1
    assert len(result.new_violations) == 1
    assert result.new_violations[0].fingerprint == expiring_violation.fingerprint


@pytest.mark.unit
def test_baseline_manifest_serialization_roundtrip() -> None:
    """BaselineManifest serializes to deterministic sorted JSON and loads faithfully."""
    entry1 = BaselineEntry(
        rule_id="acme-error-problem-json",
        path="#/paths/~1users/get/responses/500",
        fingerprint="a1b2c3d4e5f67890",
        first_observed="2026-11-01T10:00:00Z",
        expires_at=None,
    )
    entry2 = BaselineEntry(
        rule_id="FIELD_LOWER_SNAKE_CASE",
        path="acme.billing.v1.Invoice.customerID",
        fingerprint="0987654321fedcba",
        first_observed="2026-11-05T12:00:00Z",
        expires_at="2027-01-01T00:00:00Z",
    )

    manifest = BaselineManifest(
        version=1,
        generated_at="2026-11-26T12:00:00Z",
        total_suppressed=2,
        entries={entry1.fingerprint: entry1, entry2.fingerprint: entry2},
    )

    json_str = dump_baseline(manifest)
    loaded = load_baseline(json_str)

    assert loaded.version == manifest.version
    assert loaded.total_suppressed == 2
    assert loaded.entries[entry1.fingerprint] == entry1
    assert loaded.entries[entry2.fingerprint] == entry2


@pytest.mark.unit
def test_openapi_spec_multi_tier_linter_evaluation() -> None:
    """OpenAPI evaluator correctly classifies Tier 1, Tier 2, and Tier 3 violations."""
    sample_spec: dict[str, Any] = {
        "openapi": "3.1.0",
        "info": {"title": "Acme API", "version": "1.0.0"},
        "paths": {
            "/userAccounts": {  # Tier 2: non-kebab path
                "get": {
                    "operationId": "getUserAccounts",
                    "responses": {
                        "200": {"description": "OK"},
                        "404": {
                            "description": "Not Found",
                            "content": {"application/json": {}},  # Tier 2: missing problem+json
                        },
                    },
                    # Tier 2: Collection GET missing limit and cursor pagination params
                    # Tier 3: missing description
                },
                "post": {
                    "operationId": "getUserAccounts",  # Tier 2: duplicate operationId
                    "responses": {
                        "201": {"description": "Created"},
                    },
                },
            }
        },
    }

    violations = lint_openapi_contract(sample_spec)
    rule_ids = {v.rule_id for v in violations}

    assert "acme-path-kebab-case" in rule_ids
    assert "acme-error-problem-json" in rule_ids
    assert "acme-collection-pagination" in rule_ids
    assert "acme-operation-id-unique" in rule_ids
    assert "acme-operation-description" in rule_ids

    # Verify tiers
    tier_map = {v.rule_id: v.tier for v in violations}
    assert tier_map["acme-path-kebab-case"] == SeverityTier.TIER_2_GOVERNANCE
    assert tier_map["acme-error-problem-json"] == SeverityTier.TIER_2_GOVERNANCE
    assert tier_map["acme-operation-description"] == SeverityTier.TIER_3_ADVISORY


@pytest.mark.unit
def test_protobuf_schema_multi_tier_linter_evaluation() -> None:
    """Protobuf evaluator identifies invalid tag numbers (Tier 1) and casing (Tier 2)."""
    proto_symbols: list[dict[str, Any]] = [
        {
            "kind": "message",
            "name": "CreateOrderRequest",
            "package": "acme.orders.v1",
            "fields": [
                {"name": "orderID", "number": 1, "type": "string"},  # Tier 2: not snake_case
                {"name": "badTagField", "number": 0, "type": "int32"},  # Tier 1: tag 0 invalid
            ],
        },
        {
            "kind": "service",
            "name": "OrderService",
            "package": "acme.orders.v1",
            "rpcs": [
                {
                    "name": "CreateOrder",
                    "request_type": "CreateOrderRequest",
                    "response_type": "OrderResult",  # Tier 2: expected CreateOrderResponse
                }
            ],
        },
    ]

    violations = lint_protobuf_schema(proto_symbols)
    rule_map = {v.rule_id: v for v in violations}

    assert "PROTO_FIELD_TAG_INVALID" in rule_map
    assert rule_map["PROTO_FIELD_TAG_INVALID"].tier == SeverityTier.TIER_1_CRITICAL

    assert "FIELD_LOWER_SNAKE_CASE" in rule_map
    assert rule_map["FIELD_LOWER_SNAKE_CASE"].tier == SeverityTier.TIER_2_GOVERNANCE

    assert "RPC_RESPONSE_STANDARD_NAME" in rule_map
    assert rule_map["RPC_RESPONSE_STANDARD_NAME"].tier == SeverityTier.TIER_2_GOVERNANCE


@pytest.mark.unit
def test_openapi_tier1_document_shape_follows_spec_version() -> None:
    """OAS 3.0 requires `paths`; OAS 3.1+ accepts `components` or `webhooks` instead."""

    def tier1_rules(spec: dict[str, Any]) -> set[str]:
        violations = lint_openapi_contract(spec)
        return {v.rule_id for v in violations if v.tier == SeverityTier.TIER_1_CRITICAL}

    components_only: dict[str, Any] = {"components": {"schemas": {}}}
    assert tier1_rules({"openapi": "3.1.1", **components_only}) == set()
    assert tier1_rules({"openapi": "3.2.0", "webhooks": {}}) == set()
    assert tier1_rules({"openapi": "3.0.4", **components_only}) == {"oas-paths-object-required"}
    assert tier1_rules({"openapi": "3.1.1"}) == {"oas-paths-object-required"}
    # A prefix match would accept "3.10.0" as 3.1; the full match rejects it.
    assert tier1_rules({"openapi": "3.10.0", "paths": {}}) == {"oas-spec-version-valid"}


@pytest.mark.unit
@pytest.mark.parametrize(
    ("number", "valid"),
    [
        (1, True),
        (18_999, True),
        (19_000, False),
        (19_999, False),
        (20_000, True),
        (536_870_911, True),
        (536_870_912, False),
        (0, False),
        (-1, False),
    ],
)
def test_protobuf_field_number_range(number: int, valid: bool) -> None:
    """Field numbers are 1 to 2^29 - 1, and 19000-19999 are reserved."""
    symbols: list[dict[str, Any]] = [
        {
            "kind": "message",
            "name": "Order",
            "package": "acme.orders.v1",
            "fields": [{"name": "order_id", "number": number}],
        }
    ]
    rule_ids = {v.rule_id for v in lint_protobuf_schema(symbols)}
    assert ("PROTO_FIELD_TAG_INVALID" not in rule_ids) is valid
