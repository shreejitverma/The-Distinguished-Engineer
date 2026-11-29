"""Lab: a 25-rule design review of an OpenAPI 3.2.1 e-commerce spec that a validator accepts."""

from __future__ import annotations

import copy
from collections import Counter
from decimal import Decimal
from typing import Any

import pytest
from jsonschema import Draft202012Validator  # type: ignore[import-untyped]
from openapi_spec_validator import validate

from api_labs.f25_interview_drills_and_design_reviews.api_design_review import (
    FLAWS,
    RULES,
    Doc,
    RefError,
    clean_spec,
    codes,
    deref,
    flawed_spec,
    is_closed,
    lint,
    render,
    schemas_in,
    with_flaws,
)

# A substring that the finding's JSON Pointer must contain: the rule fires where the flaw lives.
WHERE = {
    "DR01": "~1createOrder",
    "DR02": "~1cancel/get",
    "DR03": "~1orders/post",
    "DR04": "patch/requestBody/content/application/json",
    "DR05": "reviews",
    "DR06": "components/parameters/OrderId",
    "DR07": "~1orders~1{orderId}/",
    "DR08": "Order/properties/total",
    "DR09": "Order/properties/created_at",
    "DR10": "~1orders/get/responses/200",
    "DR11": "parameters/Limit",
    "DR12": "Order/properties/status",
    "DR13": "components/responses/Problem",
    "DR14": "TooManyRequests",
    "DR15": "~1payments/post",
    "DR16": "~1items/get",
    "DR17": "securitySchemes/legacy_key",
    "DR18": "flows/implicit",
    "DR19": "~1orders/get/security/0",
    "DR20": "OrderCreate",
    "DR21": "Order/properties/internal_cost",
    "DR22": "servers/1",
    "DR23": "OrderCreate/properties/",
    "DR24": "WebhookSubscriptionCreate/properties/url",
    "DR25": "~1receipt/get/responses/200",
}


def _valid(schema: dict[str, Any], instance: object) -> bool:
    validator: Any = Draft202012Validator(schema)
    return bool(validator.is_valid(instance))


def _schema_doc(**schemas: Any) -> Doc:
    return {"openapi": "3.2.1", "components": {"schemas": schemas}}


@pytest.mark.unit
def test_clean_spec_is_valid_openapi_and_passes_every_rule() -> None:
    doc = clean_spec()
    validate(doc)
    assert lint(doc) == []
    assert sum(len(item) - ("parameters" in item) for item in doc["paths"].values()) == 10


@pytest.mark.unit
def test_flawed_spec_is_valid_openapi_yet_trips_all_25_rules() -> None:
    doc = flawed_spec()
    validate(doc)  # the structural validator cannot see a single one of these defects
    findings = lint(doc)
    assert codes(findings) == set(FLAWS)
    assert len(FLAWS) == 25
    assert len(findings) == 32, render(findings)


@pytest.mark.unit
@pytest.mark.parametrize("code", sorted(FLAWS))
def test_each_flaw_alone_triggers_exactly_its_own_rule_at_the_flaw(code: str) -> None:
    doc = with_flaws(code)
    validate(doc)
    findings = lint(doc)
    assert codes(findings) == {code}, render(findings)
    assert any(WHERE[code] in f.pointer for f in findings), render(findings)


@pytest.mark.unit
def test_rule_registry_matches_the_mutators_and_the_category_split() -> None:
    assert set(RULES) == set(FLAWS)
    split = Counter(rule.category for rule, _fn in RULES.values())
    assert split == {"architecture": 8, "security": 12, "evolvability": 5}
    assert all(code == rule.code for code, (rule, _fn) in RULES.items())


@pytest.mark.unit
def test_lint_is_deterministic_and_never_mutates_the_document() -> None:
    doc = flawed_spec()
    before = copy.deepcopy(doc)
    assert lint(doc) == lint(doc)
    assert doc == before


@pytest.mark.unit
def test_render_puts_code_severity_category_and_pointer_on_one_line() -> None:
    line = render(lint(with_flaws("DR22"))).splitlines()
    assert line == [
        "DR22 blocker security     #/servers/1  cleartext server URL",
    ]


@pytest.mark.unit
def test_anonymous_access_needs_x_public_and_inherits_the_global_requirement() -> None:
    doc = clean_spec()
    items = doc["paths"]["/orders/{orderId}/items"]["get"]
    items["security"] = [{}]  # RFC-style optional auth: anonymous is allowed
    assert codes(lint(doc)) == {"DR16"}
    items["x-public"] = True
    assert lint(doc) == []
    del items["security"], items["x-public"]
    assert codes(lint(doc)) == {"DR16"}  # no global security to inherit
    doc["security"] = [{"shopfront_oauth": ["orders:read"]}]
    assert lint(doc) == []


@pytest.mark.unit
def test_operation_parameter_overrides_the_path_item_parameter() -> None:
    doc = clean_spec()
    path = doc["paths"]["/orders/{orderId}/payments"]
    key: dict[str, Any] = {
        "name": "Idempotency-Key",
        "in": "header",
        "required": True,
        "schema": {},
    }
    path["parameters"].append(key)
    del path["post"]["parameters"]
    assert lint(doc) == []  # declared once, on the path item
    path["post"]["parameters"] = [{**key, "required": False}]
    assert codes(lint(doc)) == {"DR15"}  # the operation's optional copy wins


@pytest.mark.unit
def test_post_to_a_collection_may_answer_202_but_201_needs_location() -> None:
    doc = clean_spec()
    responses = doc["paths"]["/orders"]["post"]["responses"]
    del responses["201"]["headers"]
    assert [f.pointer for f in lint(doc)] == ["#/paths/~1orders/post/responses/201"]
    responses["202"] = {"description": "Accepted."}
    assert lint(doc) == []


@pytest.mark.unit
def test_unit_less_integer_money_is_flagged_but_a_currency_sibling_clears_it() -> None:
    bad = _schema_doc(Fee={"type": "object", "properties": {"fee": {"type": "integer"}}})
    assert codes(lint(bad)) == {"DR08"}
    good = _schema_doc(
        Fee={
            "type": "object",
            "properties": {"fee": {"type": "integer"}, "currency": {"type": "string"}},
        }
    )
    assert lint(good) == []


@pytest.mark.unit
def test_binary_float_and_json_number_range_are_why_money_is_a_string() -> None:
    assert sum([0.1] * 3) != 0.3
    assert sum([0.1] * 3) == 0.30000000000000004
    assert float(2**53 + 1) == float(2**53)  # an integer a binary64 JSON consumer cannot hold
    assert Decimal("19.99") * 3 == Decimal("59.97")


@pytest.mark.unit
def test_additional_properties_false_beside_allof_closes_the_wrong_door() -> None:
    branch = {"properties": {"a": {"type": "integer"}}}
    naive = {"allOf": [branch], "additionalProperties": False}
    correct = {"allOf": [branch], "unevaluatedProperties": False}
    assert not _valid(naive, {"a": 1})  # rejects the branch's own property
    assert _valid(correct, {"a": 1})
    assert not _valid(correct, {"a": 1, "is_admin": True})
    assert not is_closed(naive)
    assert is_closed(correct)
    assert is_closed({"properties": {}, "additionalProperties": False})


@pytest.mark.unit
def test_server_controlled_field_is_allowed_only_when_read_only() -> None:
    doc = clean_spec()
    create = doc["components"]["schemas"]["OrderCreate"]["properties"]
    create["id"] = {"type": "string", "format": "uuid"}
    assert codes(lint(doc)) == {"DR20"}
    create["id"]["readOnly"] = True
    assert lint(doc) == []


@pytest.mark.unit
def test_refs_must_be_local_acyclic_and_resolvable() -> None:
    doc: Doc = {"a": {"$ref": "#/b"}, "b": {"$ref": "#/a"}}
    with pytest.raises(RefError, match="circular"):
        deref(doc, doc["a"], "#/a")
    with pytest.raises(RefError, match="dangling"):
        deref(doc, {"$ref": "#/nope"}, "#")
    with pytest.raises(RefError, match="non-local"):
        deref(doc, {"$ref": "https://evil.example/s.json"}, "#")
    assert deref({"s": {"type": "string"}}, {"$ref": "#/s"}, "#") == ({"type": "string"}, "#/s")


@pytest.mark.unit
def test_schema_walk_terminates_on_a_self_referential_schema() -> None:
    ref = {"$ref": "#/components/schemas/Node"}
    doc = _schema_doc(Node={"type": "object", "properties": {"child": ref}})
    visited = [where for _s, where in schemas_in(doc, ref, "#", set())]
    assert visited == ["#/components/schemas/Node"]
