"""Evolutionary mechanisms and schema validators from RFC 4627/8259 to OpenAPI 3.2."""

from __future__ import annotations

import json
from json import JSONDecoder
from typing import Any, cast

from jsonschema import Draft4Validator, Draft202012Validator  # type: ignore[import-untyped]
from openapi_schema_validator import OAS30Validator, OAS31Validator
from openapi_spec_validator import (
    OpenAPIV2SpecValidator,
    OpenAPIV30SpecValidator,
    OpenAPIV31SpecValidator,
    OpenAPIV32SpecValidator,
)

# RFC 8259 Section 6 / IEEE 754-2008 binary64 safe integer bounds
IEEE_754_MAX_SAFE_INTEGER: int = (2**53) - 1
IEEE_754_MIN_SAFE_INTEGER: int = -((2**53) - 1)


def validate_crockford_rfc4627(text: str) -> bool:
    """Validate whether text is a valid JSON text under Crockford's RFC 4627 Section 2.

    Under RFC 4627, a JSON text MUST be a serialized object or array. Top-level primitives
    (strings, numbers, booleans, null) are rejected as invalid JSON texts.
    """
    stripped = text.strip()
    if not stripped:
        return False
    if not (stripped.startswith("{") or stripped.startswith("[")):
        return False
    try:
        val = json.loads(stripped)
        return isinstance(val, (dict, list))
    except (json.JSONDecodeError, ValueError):
        return False


def validate_rfc8259(text: str) -> Any:
    """Validate and parse JSON text per RFC 8259 Section 2.

    Under RFC 8259, any JSON value (object, array, number, string, boolean, null)
    is a conforming top-level JSON text.
    """
    stripped = text.strip()
    if not stripped:
        msg = "Empty string is not conforming JSON text"
        raise ValueError(msg)
    return json.loads(stripped)


def parse_json_with_duplicate_keys(text: str, policy: str = "last") -> tuple[dict[str, Any], int]:
    """Parse JSON and handle duplicate keys per specified policy (RFC 8259 Section 4).

    RFC 8259 Section 4 notes that duplicate names make receiver behavior unpredictable.
    Policies:
      - 'last': keeps the last occurrence (default Python/JS behavior)
      - 'first': keeps the first occurrence
      - 'error': raises ValueError on duplicate key
    Returns:
      (parsed_dict, duplicate_count)
    """
    duplicates_detected = 0

    def pairs_hook(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
        nonlocal duplicates_detected
        seen: set[str] = set()
        res: dict[str, Any] = {}
        for key, val in pairs:
            if key in seen:
                duplicates_detected += 1
                if policy == "error":
                    msg = f"Duplicate key detected: {key}"
                    raise ValueError(msg)
                if policy == "first":
                    continue
                # policy == "last"
                res[key] = val
            else:
                seen.add(key)
                res[key] = val
        return res

    decoder = JSONDecoder(object_pairs_hook=pairs_hook)
    result = decoder.decode(text)
    if not isinstance(result, dict):
        msg = "Root JSON value must be an object"
        raise TypeError(msg)
    return cast("dict[str, Any]", result), duplicates_detected


def ieee754_integer_loss_detection(val: int) -> tuple[bool, int, float]:
    """Check integer against RFC 8259 Section 6 safe integer bounds.

    Returns (is_safe, original_int, float_representation).
    """
    is_safe = IEEE_754_MIN_SAFE_INTEGER <= val <= IEEE_754_MAX_SAFE_INTEGER
    as_float = float(val)
    return is_safe, val, as_float


def parse_json_text_sequence(stream_bytes: bytes) -> list[Any]:
    """Parse an RFC 7464 JSON text sequence.

    Each record begins with Record Separator (0x1E) and ends with LF (0x0A).
    Malformed or truncated records are discarded per RFC 7464 Section 2.1.
    """
    records: list[Any] = []
    # Split by Record Separator \x1e
    raw_chunks = stream_bytes.split(b"\x1e")
    for chunk in raw_chunks:
        if not chunk:
            continue
        # Each record must terminate with LF \x0a per RFC 7464 Section 2.2
        if not chunk.endswith(b"\n"):
            continue
        cleaned = chunk.rstrip(b"\n").strip()
        if not cleaned:
            continue
        try:
            val = json.loads(cleaned.decode("utf-8"))
            records.append(val)
        except (json.JSONDecodeError, UnicodeDecodeError):
            continue
    return records


def migrate_swagger2_to_openapi30(spec: dict[str, Any]) -> dict[str, Any]:
    """Migrate a Swagger 2.0 specification to OpenAPI 3.0.3.

    Translates:
      - swagger: "2.0" -> openapi: "3.0.3"
      - host, basePath, schemes -> servers
      - in: "body" parameter -> requestBody
      - produces -> responses content map
      - definitions -> components.schemas
    """
    if spec.get("swagger") != "2.0":
        msg = "Input spec must be Swagger 2.0"
        raise ValueError(msg)

    schemes: list[str] = spec.get("schemes", ["https"])
    host: str = spec.get("host", "localhost")
    base_path: str = spec.get("basePath", "")
    servers = [{"url": f"{schemes[0]}://{host}{base_path}"}]

    out_paths: dict[str, Any] = {}
    for path, path_item in spec.get("paths", {}).items():
        out_paths[path] = {}
        for method, operation in path_item.items():
            if method.lower() not in [
                "get",
                "post",
                "put",
                "delete",
                "options",
                "head",
                "patch",
            ]:
                continue
            new_op: dict[str, Any] = {
                "summary": operation.get("summary", ""),
                "responses": {},
            }
            params: list[dict[str, Any]] = operation.get("parameters", [])
            new_params: list[dict[str, Any]] = []
            for param in params:
                if param.get("in") == "body":
                    schema = param.get("schema", {})
                    # rewrite $ref from #/definitions/ to #/components/schemas/
                    schema_str = json.dumps(schema).replace(
                        "#/definitions/", "#/components/schemas/"
                    )
                    new_op["requestBody"] = {
                        "required": param.get("required", False),
                        "content": {"application/json": {"schema": json.loads(schema_str)}},
                    }
                else:
                    new_params.append(param)
            if new_params:
                new_op["parameters"] = new_params

            for status, resp in operation.get("responses", {}).items():
                new_resp: dict[str, Any] = {"description": resp.get("description", "")}
                if "schema" in resp:
                    resp_schema_str = json.dumps(resp["schema"]).replace(
                        "#/definitions/", "#/components/schemas/"
                    )
                    new_resp["content"] = {
                        "application/json": {"schema": json.loads(resp_schema_str)}
                    }
                new_op["responses"][str(status)] = new_resp
            out_paths[path][method] = new_op

    defs_str = json.dumps(spec.get("definitions", {})).replace(
        "#/definitions/", "#/components/schemas/"
    )
    migrated: dict[str, Any] = {
        "openapi": "3.0.3",
        "info": spec.get("info", {"title": "Migrated API", "version": "1.0.0"}),
        "servers": servers,
        "paths": out_paths,
        "components": {"schemas": json.loads(defs_str)},
    }
    return migrated


def migrate_openapi30_to_openapi31_schema(schema: dict[str, Any]) -> dict[str, Any]:
    """Convert an OpenAPI 3.0 schema to OpenAPI 3.1 / JSON Schema 2020-12.

    Replaces:
      - 'nullable: true' -> type: [type, "null"] or anyOf
      - tuple 'items: [schemaA, schemaB]' -> 'prefixItems: [schemaA, schemaB]'
    """
    raw_copy = json.loads(json.dumps(schema))
    if not isinstance(raw_copy, dict):
        msg = "Schema must be a dictionary"
        raise TypeError(msg)
    updated = cast("dict[str, Any]", raw_copy)

    def _transform(node: Any) -> None:
        if isinstance(node, dict):
            typed_dict = cast("dict[str, Any]", node)
            if typed_dict.get("nullable") is True:
                del typed_dict["nullable"]
                if "type" in typed_dict and isinstance(typed_dict["type"], str):
                    typed_dict["type"] = [typed_dict["type"], "null"]
                elif "anyOf" in typed_dict and isinstance(typed_dict["anyOf"], list):
                    any_of_raw = typed_dict["anyOf"]  # pyright: ignore[reportUnknownVariableType]
                    any_of_raw.append({"type": "null"})  # pyright: ignore[reportUnknownMemberType]
                elif "$ref" in typed_dict:
                    ref_val = str(typed_dict.pop("$ref"))
                    typed_dict["anyOf"] = [{"$ref": ref_val}, {"type": "null"}]
            if "items" in typed_dict and isinstance(typed_dict["items"], list):
                typed_dict["prefixItems"] = typed_dict.pop("items")
                typed_dict["items"] = False
            for v in list(typed_dict.values()):
                _transform(v)
        elif isinstance(node, list):
            for item in node:  # pyright: ignore[reportUnknownVariableType]
                _transform(item)  # pyright: ignore[reportUnknownArgumentType]

    _transform(updated)
    return updated


def evaluate_composition_allof(instance: dict[str, Any], use_unevaluated: bool) -> bool:
    """Demonstrate the allOf composition difference between Draft-04 and Draft 2020-12.

    In Draft-04 / OpenAPI 3.0, additionalProperties: false evaluates each subschema
    in isolation, failing on composed schemas.
    In Draft 2020-12 / OpenAPI 3.1, unevaluatedProperties: false sees annotations from
    all allOf branches.
    """
    if not use_unevaluated:
        schema_d4: dict[str, Any] = {
            "allOf": [
                {
                    "type": "object",
                    "properties": {"id": {"type": "string"}},
                    "required": ["id"],
                },
                {
                    "type": "object",
                    "properties": {"name": {"type": "string"}},
                    "required": ["name"],
                },
            ],
            "additionalProperties": False,
        }
        val_d4 = Draft4Validator(schema_d4)
        is_ok = bool(val_d4.is_valid(instance))  # pyright: ignore[reportUnknownMemberType]
        return is_ok

    schema_2020: dict[str, Any] = {
        "allOf": [
            {
                "type": "object",
                "properties": {"id": {"type": "string"}},
                "required": ["id"],
            },
            {
                "type": "object",
                "properties": {"name": {"type": "string"}},
                "required": ["name"],
            },
        ],
        "unevaluatedProperties": False,
    }
    val_2020 = Draft202012Validator(schema_2020)
    is_valid_2020 = bool(val_2020.is_valid(instance))  # pyright: ignore[reportUnknownMemberType]
    return is_valid_2020


def build_openapi32_showcase() -> dict[str, Any]:
    """Construct a full conforming OpenAPI 3.2.0 document exercising 3.2 innovations.

    Exercises:
      - openapi: '3.2.0'
      - root $self canonical URI
      - Tag hierarchy with parent, summary, and kind
      - HTTP QUERY method operation on path item
      - Streaming response with text/event-stream and itemSchema
      - Parameter with in: 'querystring' and content map
      - OAuth 2.0 deviceAuthorization flow
    """
    doc: dict[str, Any] = {
        "openapi": "3.2.0",
        "$self": "https://api.example.com/openapi/v3.2.json",
        "info": {
            "title": "OpenAPI 3.2 Advanced Specification Showcase",
            "version": "1.0.0",
            "summary": "Demonstrates streaming, QUERY method, and hierarchical tags",
        },
        "tags": [
            {"name": "root-ops", "summary": "Root Taxonomy", "kind": "public"},
            {
                "name": "search-ops",
                "parent": "root-ops",
                "summary": "Search Taxonomy",
                "kind": "internal",
            },
        ],
        "paths": {
            "/records": {
                "query": {
                    "summary": "Execute safe and idempotent query via HTTP QUERY",
                    "tags": ["search-ops"],
                    "parameters": [
                        {
                            "name": "filter",
                            "in": "querystring",
                            "content": {
                                "application/x-www-form-urlencoded": {
                                    "schema": {
                                        "type": "object",
                                        "properties": {"q": {"type": "string"}},
                                    }
                                }
                            },
                        }
                    ],
                    "responses": {
                        "200": {
                            "description": "Stream of matching records",
                            "content": {
                                "text/event-stream": {
                                    "itemSchema": {
                                        "type": "object",
                                        "properties": {
                                            "id": {"type": "string"},
                                            "score": {"type": "number"},
                                        },
                                        "required": ["id"],
                                    }
                                }
                            },
                        }
                    },
                }
            }
        },
        "components": {
            "securitySchemes": {
                "deviceOAuth": {
                    "type": "oauth2",
                    "flows": {
                        "deviceAuthorization": {
                            "deviceAuthorizationUrl": "https://auth.example.com/device",
                            "tokenUrl": "https://auth.example.com/token",
                            "scopes": {"read:stream": "Stream read access"},
                        }
                    },
                }
            }
        },
    }
    return doc


def validate_all_spec_eras(
    v2_spec: dict[str, Any],
    v30_spec: dict[str, Any],
    v31_spec: dict[str, Any],
    v32_spec: dict[str, Any],
) -> tuple[bool, bool, bool, bool]:
    """Validate specifications across all four major specification validators."""
    v2_ok = bool(OpenAPIV2SpecValidator(v2_spec).is_valid())
    v30_ok = bool(OpenAPIV30SpecValidator(v30_spec).is_valid())
    v31_ok = bool(OpenAPIV31SpecValidator(v31_spec).is_valid())
    v32_ok = bool(OpenAPIV32SpecValidator(v32_spec).is_valid())
    return v2_ok, v30_ok, v31_ok, v32_ok


def json_integer_roundtrip(text: str) -> tuple[int, float]:
    """Parse an integer JSON number and return (exact Python int, binary64 float of it).

    Python's json module keeps integers exact; the loss RFC 8259 Section 6 warns about
    appears only when the value is converted to an IEEE 754 binary64 float.
    """
    exact = json.loads(text)
    if not isinstance(exact, int) or isinstance(exact, bool):
        msg = "Input must be a JSON integer"
        raise TypeError(msg)
    return exact, float(exact)


def exclusive_minimum_semantics(value: float) -> tuple[bool, bool]:
    """Return (Draft-04 boolean-modifier verdict, Draft 2020-12 numeric verdict) for value > 0.

    Draft-04 writes {"minimum": 0, "exclusiveMinimum": true}; Draft 2020-12 writes
    {"exclusiveMinimum": 0}. Each dialect rejects the other's spelling at schema-check time.
    """
    draft4 = Draft4Validator({"minimum": 0, "exclusiveMinimum": True})
    draft2020 = Draft202012Validator({"exclusiveMinimum": 0})
    return bool(draft4.is_valid(value)), bool(draft2020.is_valid(value))  # pyright: ignore[reportUnknownMemberType]


def nullable_null_instance_verdicts(schema: dict[str, Any]) -> tuple[bool, bool]:
    """Return (OAS 3.0 verdict, OAS 3.1 verdict) for validating JSON null against schema.

    OAS 3.0 gives `nullable: true` meaning; the OAS 3.1 Schema Object is plain JSON Schema
    2020-12, where `nullable` is an unknown keyword and is ignored.
    """
    oas30 = OAS30Validator(schema)
    oas31 = OAS31Validator(schema)
    return bool(oas30.is_valid(None)), bool(oas31.is_valid(None))
