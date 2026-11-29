"""Unit tests for the evolutionary lineage of JSON, JSON Schema, and OpenAPI."""

from typing import Any

import pytest
from jsonschema import Draft4Validator, Draft202012Validator  # type: ignore[import-untyped]
from jsonschema.exceptions import SchemaError  # type: ignore[import-untyped]
from openapi_spec_validator import (
    OpenAPIV2SpecValidator,
    OpenAPIV30SpecValidator,
    OpenAPIV31SpecValidator,
    OpenAPIV32SpecValidator,
)

from api_labs.f23_history_and_primary_sources.json_schema_openapi_evolution import (
    IEEE_754_MAX_SAFE_INTEGER,
    build_openapi32_showcase,
    evaluate_composition_allof,
    exclusive_minimum_semantics,
    ieee754_integer_loss_detection,
    json_integer_roundtrip,
    migrate_openapi30_to_openapi31_schema,
    migrate_swagger2_to_openapi30,
    nullable_null_instance_verdicts,
    parse_json_text_sequence,
    parse_json_with_duplicate_keys,
    validate_all_spec_eras,
    validate_crockford_rfc4627,
    validate_rfc8259,
)


@pytest.mark.unit
def test_crockford_rfc4627_top_level_constraint() -> None:
    """RFC 4627 Section 2 requires root object/array, rejecting standalone primitives."""
    # Objects and arrays are valid JSON texts under RFC 4627
    assert validate_crockford_rfc4627('{"user": "alice", "active": true}') is True
    assert validate_crockford_rfc4627('["alpha", "beta", 42]') is True
    assert validate_crockford_rfc4627("{}") is True
    assert validate_crockford_rfc4627("[]") is True

    # Standalone primitives violate RFC 4627 Section 2
    assert validate_crockford_rfc4627('"standalone string"') is False
    assert validate_crockford_rfc4627("12345") is False
    assert validate_crockford_rfc4627("true") is False
    assert validate_crockford_rfc4627("null") is False
    assert validate_crockford_rfc4627("") is False


@pytest.mark.unit
def test_rfc8259_root_values() -> None:
    """RFC 8259 Section 2 allows any JSON value at the root level."""
    assert validate_rfc8259('"standalone string"') == "standalone string"
    assert validate_rfc8259("12345") == 12345
    assert validate_rfc8259("true") is True
    assert validate_rfc8259("false") is False
    assert validate_rfc8259("null") is None
    assert validate_rfc8259('{"key": "value"}') == {"key": "value"}
    assert validate_rfc8259("[1, 2, 3]") == [1, 2, 3]

    with pytest.raises(ValueError, match="Empty string"):
        validate_rfc8259("")


@pytest.mark.unit
def test_rfc8259_duplicate_key_policies() -> None:
    """RFC 8259 Section 4 duplicate key policies: last, first, and error."""
    payload = '{"role": "user", "access": 1, "role": "admin"}'

    # Policy last (standard Python/ECMAScript behavior)
    res_last, dups_last = parse_json_with_duplicate_keys(payload, policy="last")
    assert res_last["role"] == "admin"
    assert dups_last == 1

    # Policy first
    res_first, dups_first = parse_json_with_duplicate_keys(payload, policy="first")
    assert res_first["role"] == "user"
    assert dups_first == 1

    # Policy error
    with pytest.raises(ValueError, match="Duplicate key detected: role"):
        parse_json_with_duplicate_keys(payload, policy="error")


@pytest.mark.unit
def test_rfc8259_ieee754_integer_loss_boundary() -> None:
    """RFC 8259 Section 6 safe integer bounds and precision degradation."""
    safe_val = IEEE_754_MAX_SAFE_INTEGER  # 9,007,199,254,740,991
    is_safe, orig, as_flt = ieee754_integer_loss_detection(safe_val)
    assert is_safe is True
    assert int(as_flt) == orig

    # 9,007,199,254,740,993 exceeds 2**53 - 1 and loses precision in 64-bit float
    unsafe_val = safe_val + 2  # 9007199254740993
    is_safe_u, orig_u, as_flt_u = ieee754_integer_loss_detection(unsafe_val)
    assert is_safe_u is False
    # Float representation rounds 9007199254740993 down to 9007199254740992
    assert int(as_flt_u) != orig_u
    assert int(as_flt_u) == 9007199254740992


@pytest.mark.unit
def test_rfc7464_json_text_sequence_parsing() -> None:
    """RFC 7464 JSON Text Sequence parses 0x1E records and skips truncated frames."""
    raw_stream = (
        b"\x1e" + b'{"id": "rec-1", "temp": 21.5}\n'
        b"\x1e" + b'{"id": "rec-2", "temp": \n'  # truncated
        b"\x1e" + b"42\n"  # primitive number allowed in RFC 7464 Section 2.4
    )
    records = parse_json_text_sequence(raw_stream)
    assert len(records) == 2
    assert records[0] == {"id": "rec-1", "temp": 21.5}
    assert records[1] == 42


@pytest.mark.unit
def test_swagger2_to_openapi30_migration() -> None:
    """Swagger 2.0 to OpenAPI 3.0.3 structural migration and schema validation."""
    swagger_doc: dict[str, Any] = {
        "swagger": "2.0",
        "info": {"title": "Inventory API", "version": "1.0.0"},
        "host": "inventory.example.com",
        "basePath": "/v2",
        "schemes": ["https"],
        "paths": {
            "/items": {
                "post": {
                    "summary": "Create item",
                    "parameters": [
                        {
                            "name": "body",
                            "in": "body",
                            "required": True,
                            "schema": {"$ref": "#/definitions/Item"},
                        }
                    ],
                    "responses": {
                        "200": {
                            "description": "Item created",
                            "schema": {"$ref": "#/definitions/Item"},
                        }
                    },
                }
            }
        },
        "definitions": {
            "Item": {
                "type": "object",
                "required": ["sku", "quantity"],
                "properties": {
                    "sku": {"type": "string"},
                    "quantity": {"type": "integer"},
                },
            }
        },
    }

    # Validate Swagger 2.0
    val_v2 = OpenAPIV2SpecValidator(swagger_doc)
    assert val_v2.is_valid() is True

    # Migrate to OpenAPI 3.0.3
    oas30_doc = migrate_swagger2_to_openapi30(swagger_doc)
    assert oas30_doc["openapi"] == "3.0.3"
    assert oas30_doc["servers"] == [{"url": "https://inventory.example.com/v2"}]
    assert "requestBody" in oas30_doc["paths"]["/items"]["post"]
    assert "components" in oas30_doc
    assert "Item" in oas30_doc["components"]["schemas"]

    # Validate OpenAPI 3.0.3
    val_v30 = OpenAPIV30SpecValidator(oas30_doc)
    assert val_v30.is_valid() is True


@pytest.mark.unit
def test_openapi30_vs_31_nullable_and_type_arrays() -> None:
    """OpenAPI 3.0 forbids array types; OpenAPI 3.1 aligns with Draft 2020-12."""
    spec_30_invalid_type_array: dict[str, Any] = {
        "openapi": "3.0.3",
        "info": {"title": "Test", "version": "1.0"},
        "paths": {
            "/test": {
                "get": {
                    "responses": {
                        "200": {
                            "description": "OK",
                            "content": {
                                "application/json": {"schema": {"type": ["string", "null"]}}
                            },
                        }
                    }
                }
            }
        },
    }
    # OpenAPI 3.0 validator MUST reject type array
    v30 = OpenAPIV30SpecValidator(spec_30_invalid_type_array)
    assert v30.is_valid() is False

    spec_30_valid_nullable: dict[str, Any] = {
        "openapi": "3.0.3",
        "info": {"title": "Test", "version": "1.0"},
        "paths": {
            "/test": {
                "get": {
                    "responses": {
                        "200": {
                            "description": "OK",
                            "content": {
                                "application/json": {"schema": {"type": "string", "nullable": True}}
                            },
                        }
                    }
                }
            }
        },
    }
    # OpenAPI 3.0 validator accepts nullable: true
    assert OpenAPIV30SpecValidator(spec_30_valid_nullable).is_valid() is True

    # Migrate schema to 3.1
    schema_30 = {"type": "string", "nullable": True}
    schema_31 = migrate_openapi30_to_openapi31_schema(schema_30)
    assert schema_31 == {"type": ["string", "null"]}

    spec_31: dict[str, Any] = {
        "openapi": "3.1.0",
        "info": {"title": "Test", "version": "1.0"},
        "paths": {
            "/test": {
                "get": {
                    "responses": {
                        "200": {
                            "description": "OK",
                            "content": {"application/json": {"schema": schema_31}},
                        }
                    }
                }
            }
        },
    }
    assert OpenAPIV31SpecValidator(spec_31).is_valid() is True


@pytest.mark.unit
def test_json_schema_composition_allof_unevaluated() -> None:
    """allOf fails with additionalProperties (Draft-04) but works with unevaluatedProperties."""
    valid_composed = {"id": "item-101", "name": "Telemetry Node"}

    # In Draft-04 / OpenAPI 3.0, additionalProperties: false in root rejects keys from allOf
    assert evaluate_composition_allof(valid_composed, use_unevaluated=False) is False

    # In Draft 2020-12 / OpenAPI 3.1, unevaluatedProperties: false sees annotations from allOf
    assert evaluate_composition_allof(valid_composed, use_unevaluated=True) is True

    # Genuine undeclared extra properties are correctly rejected
    invalid_composed = {"id": "item-101", "name": "Telemetry Node", "rogue": True}
    assert evaluate_composition_allof(invalid_composed, use_unevaluated=True) is False


@pytest.mark.unit
def test_openapi32_spec_showcase_validates() -> None:
    """OpenAPI 3.2 showcase exercises itemSchema, QUERY operation, tags, and device auth."""
    doc = build_openapi32_showcase()
    validator = OpenAPIV32SpecValidator(doc)
    assert validator.is_valid() is True

    # Verify structural contents
    assert doc["openapi"] == "3.2.0"
    assert doc["$self"] == "https://api.example.com/openapi/v3.2.json"

    # Tags hierarchy
    tags = doc["tags"]
    assert len(tags) == 2
    assert tags[1]["parent"] == "root-ops"
    assert tags[1]["kind"] == "internal"

    # Path item query operation and streaming response
    path_item = doc["paths"]["/records"]
    assert "query" in path_item
    query_op = path_item["query"]
    assert query_op["parameters"][0]["in"] == "querystring"
    resp_200 = query_op["responses"]["200"]
    assert "itemSchema" in resp_200["content"]["text/event-stream"]

    # Security device flow
    flows = doc["components"]["securitySchemes"]["deviceOAuth"]["flows"]
    assert "deviceAuthorization" in flows


@pytest.mark.unit
def test_all_eras_validation_suite() -> None:
    """Comprehensive validation across all four specification eras."""
    v2_doc: dict[str, Any] = {
        "swagger": "2.0",
        "info": {"title": "V2", "version": "1.0"},
        "paths": {},
    }
    v30_doc: dict[str, Any] = {
        "openapi": "3.0.3",
        "info": {"title": "V30", "version": "1.0"},
        "paths": {},
    }
    v31_doc: dict[str, Any] = {
        "openapi": "3.1.0",
        "info": {"title": "V31", "version": "1.0"},
        "paths": {},
    }
    v32_doc = build_openapi32_showcase()

    v2_ok, v30_ok, v31_ok, v32_ok = validate_all_spec_eras(v2_doc, v30_doc, v31_doc, v32_doc)
    assert v2_ok is True
    assert v30_ok is True
    assert v31_ok is True
    assert v32_ok is True


@pytest.mark.unit
def test_python_json_integers_are_exact_until_converted_to_float() -> None:
    """RFC 8259 Section 6: Python keeps the int exact; the float conversion rounds it."""
    exact, as_float = json_integer_roundtrip("9007199254740993")
    assert exact == 9007199254740993
    assert as_float == 9007199254740992.0
    exact_safe, float_safe = json_integer_roundtrip(str(IEEE_754_MAX_SAFE_INTEGER))
    assert float_safe == float(exact_safe)
    with pytest.raises(TypeError):
        json_integer_roundtrip("1.5")


@pytest.mark.unit
def test_exclusive_minimum_changed_from_boolean_modifier_to_number() -> None:
    """Draft-04 exclusiveMinimum is a boolean beside minimum; 2020-12 makes it a number."""
    assert exclusive_minimum_semantics(0) == (False, False)
    assert exclusive_minimum_semantics(1) == (True, True)
    with pytest.raises(SchemaError):
        Draft4Validator.check_schema({"exclusiveMinimum": 0})
    with pytest.raises(SchemaError):
        Draft202012Validator.check_schema({"exclusiveMinimum": True})


@pytest.mark.unit
def test_nullable_only_means_something_in_openapi_30() -> None:
    """Bumping `openapi` to 3.1 without rewriting `nullable` silently rejects null."""
    nullable_schema: dict[str, Any] = {"type": "string", "nullable": True}
    assert nullable_null_instance_verdicts(nullable_schema) == (True, False)
    assert nullable_null_instance_verdicts({"type": ["string", "null"]})[1] is True
    migrated = migrate_openapi30_to_openapi31_schema(nullable_schema)
    assert nullable_null_instance_verdicts(migrated)[1] is True
