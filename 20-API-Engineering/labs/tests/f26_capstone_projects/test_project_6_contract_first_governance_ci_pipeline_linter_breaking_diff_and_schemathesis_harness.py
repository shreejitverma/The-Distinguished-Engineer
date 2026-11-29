"""Acceptance suite for the governance pipeline: 12 synthetic pull requests and the stage rules."""

from __future__ import annotations

import copy
import inspect
from collections.abc import Callable
from datetime import date
from typing import Any, cast

import pytest

from api_labs.f08_openapi_json_schema_and_contracts.semantic_openapi_diff import Change, Level
from api_labs.f26_capstone_projects.governance_pipeline import (
    ORDERS_SPEC,
    Defect,
    SdkGenerationError,
    Waiver,
    build_orders_app,
    classify,
    evaluate,
    generate_sdk,
    lint,
    run_fuzz_gate,
    sdk_breaks,
    wire_extras,
)

TODAY = date(2026, 11, 29)
type Doc = dict[str, Any]
type Mutation = Callable[[Doc], None]


def _problem(code: str) -> Doc:
    return {
        "description": f"problem {code}",
        "content": {
            "application/problem+json": {"schema": {"$ref": "#/components/schemas/Problem"}}
        },
    }


def _json(ref: str) -> Doc:
    return {"application/json": {"schema": {"$ref": f"#/components/schemas/{ref}"}}}


def base_spec() -> Doc:
    """An OAS 3.2.1 Orders contract that is lint-clean."""
    order_id: Doc = {
        "name": "orderId",
        "in": "path",
        "required": True,
        "schema": {"type": "string"},
    }
    return {
        "openapi": "3.2.1",
        "info": {"title": "Orders", "version": "2.0.0"},
        "security": [{"apiKey": []}],
        "paths": {
            "/orders": {
                "get": {
                    "operationId": "listOrders",
                    "parameters": [
                        {"name": "limit", "in": "query", "schema": {"type": "integer"}},
                        {"name": "status", "in": "query", "schema": {"type": "array"}},
                    ],
                    "responses": {
                        "200": {"description": "page", "content": _json("OrderPage")},
                        "default": _problem("default"),
                    },
                },
                "post": {
                    "operationId": "createOrder",
                    "requestBody": {"required": True, "content": _json("NewOrder")},
                    "responses": {
                        "201": {"description": "created", "content": _json("Order")},
                        "422": _problem("422"),
                        "default": _problem("default"),
                    },
                },
            },
            "/orders/{orderId}": {
                "parameters": [order_id],
                "get": {
                    "operationId": "getOrder",
                    "responses": {
                        "200": {"description": "the order", "content": _json("Order")},
                        "404": _problem("404"),
                        "default": _problem("default"),
                    },
                },
                "delete": {
                    "operationId": "deleteOrder",
                    "responses": {
                        "204": {"description": "deleted"},
                        "404": _problem("404"),
                        "default": _problem("default"),
                    },
                },
            },
        },
        "components": {
            "securitySchemes": {
                "apiKey": {"type": "apiKey", "in": "header", "name": "X-API-Key"},
                "oauth": {"type": "oauth2", "flows": {}},
            },
            "schemas": {
                "Problem": {
                    "type": "object",
                    "required": ["title", "status"],
                    "properties": {"title": {"type": "string"}, "status": {"type": "integer"}},
                },
                "NewOrder": {
                    "type": "object",
                    "required": ["sku"],
                    "properties": {
                        "sku": {"type": "string", "maxLength": 32},
                        "quantity": {"type": "integer"},
                    },
                },
                "Order": {
                    "type": "object",
                    "required": ["id", "sku", "status"],
                    "properties": {
                        "id": {"type": "string"},
                        "sku": {"type": "string"},
                        "status": {"enum": ["open", "shipped"]},
                        "class": {"type": "string"},
                    },
                },
                "OrderPage": {
                    "type": "object",
                    "required": ["items"],
                    "properties": {
                        "items": {"type": "array", "items": {"$ref": "#/components/schemas/Order"}}
                    },
                },
            },
        },
    }


def _props(doc: Doc, schema: str) -> Doc:
    return cast("Doc", doc["components"]["schemas"][schema]["properties"])


def _add_optional_request_property(doc: Doc) -> None:
    _props(doc, "NewOrder")["note"] = {"type": "string"}


def _add_endpoint(doc: Doc) -> None:
    doc["paths"]["/orders/{orderId}/events"] = {
        "parameters": [doc["paths"]["/orders/{orderId}"]["parameters"][0]],
        "get": {
            "operationId": "listOrderEvents",
            "responses": {
                "200": {"description": "events", "content": _json("OrderPage")},
                "default": _problem("default"),
            },
        },
    }


def _add_optional_param_and_response_field(doc: Doc) -> None:
    doc["paths"]["/orders/{orderId}"]["get"]["parameters"] = [
        {"name": "expand", "in": "query", "schema": {"type": "string"}}
    ]
    _props(doc, "Order")["note"] = {"type": "string"}


def _widen_request_limit(doc: Doc) -> None:
    _props(doc, "NewOrder")["sku"]["maxLength"] = 64


def _remove_delete(doc: Doc) -> None:
    del doc["paths"]["/orders/{orderId}"]["delete"]


def _new_required_request_property(doc: Doc) -> None:
    _props(doc, "NewOrder")["currency"] = {"type": "string"}
    doc["components"]["schemas"]["NewOrder"]["required"].append("currency")


def _drop_required_response_property(doc: Doc) -> None:
    del _props(doc, "Order")["sku"]
    doc["components"]["schemas"]["Order"]["required"].remove("sku")


def _widen_response_enum(doc: Doc) -> None:
    _props(doc, "Order")["status"]["enum"].append("cancelled")


def _change_success_status(doc: Doc) -> None:
    responses = doc["paths"]["/orders"]["post"]["responses"]
    responses["200"] = responses.pop("201")


def _new_required_query_parameter(doc: Doc) -> None:
    doc["paths"]["/orders"]["get"]["parameters"].append(
        {"name": "region", "in": "query", "required": True, "schema": {"type": "string"}}
    )


def _tighten_security(doc: Doc) -> None:
    doc["paths"]["/orders/{orderId}"]["delete"]["security"] = [{"oauth": ["orders:write"]}]


def _rename_operation_id(doc: Doc) -> None:
    doc["paths"]["/orders/{orderId}"]["get"]["operationId"] = "fetchOrder"


PASSING: dict[str, Mutation] = {
    "pr01-optional-request-property": _add_optional_request_property,
    "pr02-new-endpoint": _add_endpoint,
    "pr03-optional-param-and-response-field": _add_optional_param_and_response_field,
    "pr04-widen-request-max-length": _widen_request_limit,
}

BLOCKED: dict[str, tuple[Mutation, str]] = {
    "pr05-remove-operation": (_remove_delete, "api-removed-without-deprecation"),
    "pr06-new-required-request-property": (
        _new_required_request_property,
        "new-required-request-property",
    ),
    "pr07-drop-required-response-property": (
        _drop_required_response_property,
        "response-required-property-removed",
    ),
    "pr08-widen-response-enum": (_widen_response_enum, "response-property-enum-value-added"),
    "pr09-change-success-status": (_change_success_status, "response-success-status-removed"),
    "pr10-new-required-query-parameter": (
        _new_required_query_parameter,
        "new-required-request-parameter",
    ),
    "pr11-tighten-security": (_tighten_security, "operation-security-tightened"),
    "pr12-rename-operation-id": (_rename_operation_id, "sdk-method-removed"),
}


def revision(mutation: Mutation) -> Doc:
    doc = copy.deepcopy(base_spec())
    mutation(doc)
    return doc


@pytest.mark.unit
def test_the_base_contract_is_lint_clean_for_3_2_1_and_3_1_2() -> None:
    assert lint(base_spec()) == []
    as_31 = base_spec()
    as_31["openapi"] = "3.1.2"
    assert lint(as_31) == []


@pytest.mark.unit
@pytest.mark.parametrize("name", list(PASSING))
def test_additive_pull_request_passes_every_stage(name: str) -> None:
    verdict = evaluate(base_spec(), revision(PASSING[name]), today=TODAY)
    assert verdict.exit_code == 0
    assert verdict.blocking == ()
    assert [f for f in verdict.findings if f.level >= 3] == []


@pytest.mark.unit
@pytest.mark.parametrize("name", list(BLOCKED))
def test_breaking_pull_request_is_blocked_with_its_own_rule(name: str) -> None:
    mutation, rule = BLOCKED[name]
    verdict = evaluate(base_spec(), revision(mutation), today=TODAY)
    assert verdict.exit_code == 1
    assert rule in {c.id for c in verdict.blocking}


@pytest.mark.unit
def test_eight_blocked_pull_requests_hit_eight_distinct_rules() -> None:
    assert len(PASSING) + len(BLOCKED) == 12
    assert len({rule for _, rule in BLOCKED.values()}) == 8


@pytest.mark.unit
def test_operation_id_rename_is_invisible_to_the_wire_diff_but_caught_by_the_sdk_diff() -> None:
    renamed = revision(_rename_operation_id)
    wire_only = [
        c for c in classify(base_spec(), renamed, today=TODAY) if not c.id.startswith("sdk-")
    ]
    assert wire_only == []
    assert [c.id for c in sdk_breaks(base_spec(), renamed)] == ["sdk-method-removed"]


LINT_CASES: list[tuple[Callable[[Doc], object], str | None]] = [
    (lambda d: d.update(openapi="3.0.3"), "gov-version"),
    (lambda d: d["paths"]["/orders"]["get"].pop("operationId"), "gov-operation-id-missing"),
    (
        lambda d: d["paths"]["/orders"]["get"].update(operationId="createOrder"),
        "gov-operation-id-duplicate",
    ),
    (
        lambda d: d["paths"]["/orders"]["get"].update(operationId="list_orders"),
        "gov-operation-id-style",
    ),
    (
        lambda d: d["paths"]["/orders"]["get"]["responses"].pop("default"),
        None,
    ),
    (
        lambda d: d["paths"]["/orders"]["get"]["responses"].update(
            {"500": {"description": "oops", "content": _json("Problem")}}
        ),
        "gov-error-problem-json",
    ),
    (
        lambda d: d["paths"]["/orders"]["get"].update(responses={"default": _problem("d")}),
        "gov-success-response",
    ),
    (lambda d: d.pop("security"), "gov-security-required"),
    (
        lambda d: d["paths"]["/orders/{orderId}"]["delete"].update(deprecated=True),
        "gov-deprecation-headers",
    ),
    (
        lambda d: d["paths"].update({"/orders/{id}": d["paths"]["/orders/{orderId}"]}),
        "gov-path-template-collision",
    ),
    (
        lambda d: d["paths"]["/orders/{orderId}"].pop("parameters"),
        "gov-path-parameter-undeclared",
    ),
    (
        lambda d: d["paths"]["/orders"]["post"]["requestBody"]["content"]["application/json"][
            "schema"
        ].update({"$ref": "https://example.test/NewOrder.json"}),
        "gov-external-ref",
    ),
]


@pytest.mark.unit
@pytest.mark.parametrize(("mutate", "rule"), LINT_CASES)
def test_each_lint_rule_fires_on_its_violation(
    mutate: Callable[[Doc], object], rule: str | None
) -> None:
    doc = base_spec()
    mutate(doc)
    fired = {f.rule for f in lint(doc)}
    if rule is None:
        assert fired == set()  # dropping the optional `default` response breaks nothing
    else:
        assert rule in fired


@pytest.mark.unit
def test_a_deprecated_operation_must_declare_both_deprecation_and_sunset() -> None:
    doc = base_spec()
    doc["paths"]["/orders/{orderId}"]["delete"]["deprecated"] = True
    wheres = [f.where.rsplit(".", 1)[1] for f in lint(doc) if f.rule == "gov-deprecation-headers"]
    assert wheres == ["Deprecation", "Sunset"]
    headers = {
        "Deprecation": {"schema": {"type": "string"}},
        "Sunset": {"schema": {"type": "string"}},
    }
    doc["paths"]["/orders/{orderId}"]["delete"]["responses"]["204"]["headers"] = headers
    assert lint(doc) == []


@pytest.mark.unit
def test_two_operation_ids_that_snake_case_alike_collide_in_the_sdk() -> None:
    doc = base_spec()
    doc["paths"]["/orders/{orderId}"]["delete"]["operationId"] = "getORder"
    rules = {f.rule for f in lint(doc)}
    assert "gov-operation-id-sdk-collision" in rules
    assert "gov-operation-id-duplicate" not in rules  # distinct, case-sensitive ids (OAS 4.10.1)


@pytest.mark.unit
def test_query_method_is_a_3_2_field_only() -> None:
    query_op: Doc = {
        "operationId": "searchOrders",
        "requestBody": {"content": _json("NewOrder")},
        "responses": {"200": {"description": "hits", "content": _json("OrderPage")}},
    }
    modern = base_spec()
    modern["paths"]["/orders"]["query"] = query_op
    assert lint(modern) == []
    legacy = copy.deepcopy(modern)
    legacy["openapi"] = "3.1.2"
    assert [f.rule for f in lint(legacy)] == ["gov-dialect-field"]
    removed = copy.deepcopy(modern)
    del removed["paths"]["/orders"]["query"]
    assert "api-removed-without-deprecation" in {
        c.id for c in classify(modern, removed, today=TODAY)
    }


@pytest.mark.unit
def test_the_patch_version_never_changes_lint_or_diff() -> None:
    a, b = base_spec(), base_spec()
    b["openapi"] = "3.2.0"
    assert lint(a) == lint(b)
    assert classify(a, b, today=TODAY) == []


@pytest.mark.unit
def test_external_ref_in_the_revision_is_refused_with_exit_2_before_any_diff() -> None:
    bad = revision(_add_optional_request_property)
    bad["paths"]["/orders"]["post"]["requestBody"]["content"]["application/json"]["schema"] = {
        "$ref": "http://169.254.169.254/latest/meta-data/"
    }
    verdict = evaluate(base_spec(), bad, today=TODAY)
    assert verdict.exit_code == 2
    assert verdict.refused is not None


@pytest.mark.unit
def test_external_ref_in_the_base_is_refused_with_exit_2_by_the_differ() -> None:
    poisoned = base_spec()
    poisoned["paths"]["/orders"]["get"]["responses"]["200"] = {
        "$ref": "https://example.test/200.json"
    }
    verdict = evaluate(poisoned, base_spec(), today=TODAY)
    assert verdict.exit_code == 2


def _breaking(rev: Doc) -> list[Change]:
    return [c for c in classify(base_spec(), rev, today=TODAY) if c.level >= Level.ERR]


@pytest.mark.unit
def test_a_waiver_unblocks_exactly_its_change_until_it_expires() -> None:
    rev = revision(_remove_delete)
    changes = _breaking(rev)
    assert {c.id for c in changes} == {"api-removed-without-deprecation", "sdk-method-removed"}
    reason = "retired with the v1 sunset"
    both = tuple(Waiver(c.fingerprint, date(2026, 12, 31), reason) for c in changes)
    assert evaluate(base_spec(), rev, today=TODAY, waivers=both).exit_code == 0
    only_one = evaluate(base_spec(), rev, today=TODAY, waivers=both[:1])
    assert only_one.exit_code == 1
    assert len(only_one.blocking) == 1
    expired = tuple(Waiver(c.fingerprint, date(2026, 11, 28), reason) for c in changes)
    verdict = evaluate(base_spec(), rev, today=TODAY, waivers=expired)
    assert verdict.exit_code == 1
    assert verdict.stale_waivers == expired


@pytest.mark.unit
def test_a_waiver_for_a_change_that_no_longer_exists_goes_stale() -> None:
    orphan = Waiver("000000000000", date(2026, 12, 31), "left over from a reverted PR")
    verdict = evaluate(base_spec(), base_spec(), today=TODAY, waivers=(orphan,))
    assert verdict.exit_code == 1
    assert verdict.stale_waivers == (orphan,)


@pytest.mark.unit
def test_a_waiver_without_a_reason_waives_nothing() -> None:
    rev = revision(_remove_delete)
    silent = tuple(Waiver(c.fingerprint, date(2026, 12, 31), "  ") for c in _breaking(rev))
    assert evaluate(base_spec(), rev, today=TODAY, waivers=silent).exit_code == 1


@pytest.mark.unit
def test_security_widening_and_scope_reduction_are_not_flagged_but_tightening_is() -> None:
    widened = revision(
        lambda d: d["paths"]["/orders"]["post"].update(security=[{"apiKey": []}, {}])
    )
    assert wire_extras(base_spec(), widened) == []
    scoped = base_spec()
    scoped["security"] = [{"oauth": ["orders:read", "orders:write"]}]
    fewer = copy.deepcopy(scoped)
    fewer["security"] = [{"oauth": ["orders:read"]}]
    assert wire_extras(scoped, fewer) == []
    assert [c.id for c in wire_extras(fewer, scoped)] == ["operation-security-tightened"] * 4


@pytest.mark.unit
def test_changing_style_or_explode_is_a_wire_break_even_when_the_type_is_unchanged() -> None:
    exploded = revision(
        lambda d: d["paths"]["/orders"]["get"]["parameters"][1].update(explode=False)
    )
    assert [c.id for c in wire_extras(base_spec(), exploded)] == [
        "request-parameter-serialization-changed"
    ]
    same = revision(
        lambda d: d["paths"]["/orders"]["get"]["parameters"][1].update(style="form", explode=True)
    )
    assert wire_extras(base_spec(), same) == []


def _load_sdk(spec: Doc) -> tuple[dict[str, Any], list[tuple[Any, ...]]]:
    calls: list[tuple[Any, ...]] = []

    def send(method: str, template: str, /, **parts: object) -> object:
        calls.append((method, template, parts))
        return {"id": "o1"}

    namespace: dict[str, Any] = {}
    exec(compile(generate_sdk(spec), "<generated-sdk>", "exec"), namespace)  # noqa: S102
    namespace["client"] = namespace["Client"](send)
    return namespace, calls


@pytest.mark.unit
def test_generated_sdk_has_typed_signatures_and_calls_through_the_transport() -> None:
    ns, calls = _load_sdk(base_spec())
    client = ns["client"]
    signature = inspect.signature(client.get_order)
    assert list(signature.parameters) == ["order_id"]
    create = inspect.signature(client.create_order)
    assert create.parameters["body"].kind is inspect.Parameter.POSITIONAL_OR_KEYWORD
    listing = inspect.signature(client.list_orders)
    assert all(p.kind is inspect.Parameter.KEYWORD_ONLY for p in listing.parameters.values())
    assert client.get_order("o1") == {"id": "o1"}
    client.list_orders(limit=5)
    client.create_order({"sku": "a"})
    assert calls == [
        ("GET", "/orders/{orderId}", {"path": {"orderId": "o1"}}),
        ("GET", "/orders", {"query": {"limit": 5, "status": None}}),
        ("POST", "/orders", {"body": {"sku": "a"}}),
    ]
    order = ns["Order"]
    assert order.__required_keys__ == frozenset({"id", "sku", "status"})
    assert order.__optional_keys__ == frozenset({"class"})


@pytest.mark.unit
def test_hostile_operation_id_never_reaches_generated_source() -> None:
    doc = base_spec()
    doc["paths"]["/orders"]["get"]["operationId"] = "x(): import os; os.system('id')"
    with pytest.raises(SdkGenerationError):
        generate_sdk(doc)
    assert "gov-operation-id-style" in {f.rule for f in lint(doc)}


@pytest.mark.unit
def test_python_keyword_operation_id_gets_a_safe_method_name() -> None:
    doc = base_spec()
    doc["paths"]["/orders/{orderId}"]["delete"]["operationId"] = "import"
    assert "def import_(" in generate_sdk(doc)


@pytest.mark.unit
def test_hostile_schema_property_names_are_repr_quoted_in_generated_source() -> None:
    doc = base_spec()
    _props(doc, "Order")["x'}); import os #"] = {"type": "string"}
    source = generate_sdk(doc)
    namespace: dict[str, Any] = {}
    exec(compile(source, "<generated-sdk>", "exec"), namespace)  # noqa: S102
    assert "x'}); import os #" in namespace["Order"].__optional_keys__
    assert "os" not in namespace


@pytest.mark.unit
def test_sdk_surface_diff_flags_required_additions_but_not_optional_ones() -> None:
    optional_added = revision(
        lambda d: d["paths"]["/orders/{orderId}"]["get"].update(
            parameters=[{"name": "expand", "in": "query", "schema": {"type": "string"}}]
        )
    )
    assert sdk_breaks(base_spec(), optional_added) == []
    required_added = revision(_new_required_query_parameter)
    assert [(c.id, c.args) for c in sdk_breaks(base_spec(), required_added)] == [
        ("sdk-required-parameter-added", ("list_orders", "region"))
    ]
    removed = revision(lambda d: d["paths"]["/orders"]["get"].pop("parameters"))
    assert {c.id for c in sdk_breaks(base_spec(), removed)} == {"sdk-parameter-removed"}


@pytest.mark.unit
def test_orders_contract_is_lint_clean_and_sdk_generates() -> None:
    assert lint(ORDERS_SPEC) == []
    assert "def create_order(" in generate_sdk(ORDERS_SPEC)


ALL_PHASES = ("examples", "fuzzing", "stateful")


@pytest.mark.unit
def test_fuzz_gate_passes_a_conforming_implementation() -> None:
    assert run_fuzz_gate(build_orders_app(), ORDERS_SPEC, phases=ALL_PHASES) == []


@pytest.mark.unit
def test_fuzz_gate_catches_response_schema_drift() -> None:
    found = run_fuzz_gate(build_orders_app(Defect.RESPONSE_DRIFT), ORDERS_SPEC, phases=ALL_PHASES)
    assert {f.check for f in found} == {"response_schema_conformance"}


@pytest.mark.unit
def test_fuzz_gate_catches_a_server_error_on_an_edge_input() -> None:
    found = run_fuzz_gate(build_orders_app(Defect.SERVER_ERROR), ORDERS_SPEC, phases=ALL_PHASES)
    assert {(f.operation, f.check) for f in found} == {("POST /orders", "not_a_server_error")}


@pytest.mark.unit
def test_use_after_delete_is_visible_only_to_the_stateful_phase() -> None:
    app = build_orders_app(Defect.USE_AFTER_DELETE)
    assert run_fuzz_gate(app, ORDERS_SPEC, phases=("examples", "fuzzing")) == []
    stateful = run_fuzz_gate(app, ORDERS_SPEC, phases=("stateful",))
    assert [(f.phase, f.check) for f in stateful] == [("stateful", "use_after_free")]
