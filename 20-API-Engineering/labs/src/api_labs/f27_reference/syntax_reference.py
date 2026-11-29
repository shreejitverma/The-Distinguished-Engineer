"""Machine-checked side-by-side reference for OpenAPI 3.0.4, 3.1.2, 3.2.1 and JSON Schema 2020-12.

Every row of the note's reference tables is data in this module, and the matching test module
re-derives the verdicts from the pinned validators instead of trusting the table.
"""

from __future__ import annotations

import copy
import json
import re
from dataclasses import dataclass
from functools import cache
from importlib.resources import files
from typing import TYPE_CHECKING, Any, Final, Literal, cast

from jsonschema import Draft202012Validator, FormatChecker  # type: ignore[import-untyped]
from jsonschema_specifications import REGISTRY as SPEC_REGISTRY  # type: ignore[import-untyped]
from openapi_schema_validator import OAS30Validator, OAS31Validator, OAS32Validator
from openapi_spec_validator import (
    OpenAPIV30SpecValidator,
    OpenAPIV31SpecValidator,
    OpenAPIV32SpecValidator,
)
from referencing import Registry, Resource

if TYPE_CHECKING:
    from collections.abc import Sequence

type JsonObject = dict[str, Any]
type Version = Literal["3.0", "3.1", "3.2"]

VERSIONS: Final[tuple[Version, ...]] = ("3.0", "3.1", "3.2")
PATCH: Final[dict[Version, str]] = {"3.0": "3.0.4", "3.1": "3.1.2", "3.2": "3.2.1"}
VOCAB_BASE: Final = "https://json-schema.org/draft/2020-12/"

type Placement = Literal[
    "root",
    "info",
    "schema",
    "parameter",
    "path_item",
    "response",
    "media_type",
    "link",
    "example",
    "components",
    "security_scheme",
    "tags",
    "servers",
]


def feature_set(document: JsonObject) -> Version:
    """Return the `major.minor` feature set that the `openapi` field selects (patch is ignored)."""
    prefix = str(document.get("openapi", ""))[:3]
    if prefix == "3.0":
        return "3.0"
    if prefix == "3.1":
        return "3.1"
    if prefix == "3.2":
        return "3.2"
    raise ValueError(f"unsupported openapi version: {document.get('openapi')!r}")


def spec_errors(document: JsonObject) -> tuple[str, ...]:
    """Validate a whole document against the bundled meta-schema of its feature set."""
    version = feature_set(document)
    if version == "3.0":
        found = OpenAPIV30SpecValidator(document).iter_errors()
    elif version == "3.1":
        found = OpenAPIV31SpecValidator(document).iter_errors()
    else:
        found = OpenAPIV32SpecValidator(document).iter_errors()
    return tuple(sorted(str(error.message).splitlines()[0] for error in found))


def verdicts(
    version: Version, schema: JsonObject | bool, instances: Sequence[object]
) -> tuple[bool, ...]:
    """Validate instances against one Schema Object under the keyword set of `version`."""
    if version == "3.0":
        validator = OAS30Validator(schema)
    elif version == "3.1":
        validator = OAS31Validator(schema)
    else:
        validator = OAS32Validator(schema)
    return tuple(bool(validator.is_valid(instance)) for instance in instances)


def base_document(version: Version) -> JsonObject:
    """Return the smallest valid document of a feature set, with one operation to hang rows on."""
    return {
        "openapi": PATCH[version],
        "info": {"title": "Reference", "version": "1.0.0"},
        "paths": {
            "/items": {
                "get": {
                    "operationId": "listItems",
                    "responses": {"200": {"description": "The items."}},
                }
            }
        },
    }


def embed(version: Version, placement: Placement, fragment: Any) -> JsonObject:
    """Place a fragment into the base document of `version`; `None` values delete a root key."""
    document = base_document(version)
    operation = document["paths"]["/items"]["get"]
    ok = operation["responses"]["200"]
    if placement == "root":
        for key, value in fragment.items():
            if value is None:
                document.pop(key, None)
            else:
                document[key] = copy.deepcopy(value)
    elif placement == "info":
        document["info"].update(copy.deepcopy(fragment))
    elif placement == "schema":
        document["components"] = {"schemas": {"Probe": copy.deepcopy(fragment)}}
    elif placement == "parameter":
        operation["parameters"] = [copy.deepcopy(fragment)]
    elif placement == "path_item":
        document["paths"]["/items"].update(copy.deepcopy(fragment))
    elif placement == "response":
        operation["responses"]["200"] = copy.deepcopy(fragment)
    elif placement == "media_type":
        ok["content"] = {"application/json": copy.deepcopy(fragment)}
    elif placement == "link":
        ok["links"] = {"next": copy.deepcopy(fragment)}
    elif placement == "example":
        document["components"] = {"examples": {"Probe": copy.deepcopy(fragment)}}
    elif placement == "components":
        document["components"] = copy.deepcopy(fragment)
    elif placement == "security_scheme":
        document["components"] = {"securitySchemes": {"probe": copy.deepcopy(fragment)}}
    elif placement == "tags":
        document["tags"] = copy.deepcopy(fragment)
    else:
        document["servers"] = copy.deepcopy(fragment)
    return document


@dataclass(frozen=True)
class SchemaRow:
    """One Schema Object construct spelled for 3.0 and for 3.1/3.2, with behavioral probes."""

    construct: str
    oas30: JsonObject | None
    oas31: JsonObject | bool | None
    probes: tuple[tuple[object, bool], ...]
    rejected_by_30: bool
    inert_in_31: bool


_PNG = {"type": "string", "contentEncoding": "base64", "contentMediaType": "image/png"}

SCHEMA_ROWS: Final[tuple[SchemaRow, ...]] = (
    SchemaRow(
        "nullable",
        {"type": "string", "nullable": True},
        {"type": ["string", "null"]},
        ((None, True), ("x", True), (1, False)),
        rejected_by_30=True,
        inert_in_31=True,
    ),
    SchemaRow(
        "exclusive lower bound",
        {"type": "number", "minimum": 0, "exclusiveMinimum": True},
        {"type": "number", "exclusiveMinimum": 0},
        ((0, False), (0.5, True), (-1, False)),
        rejected_by_30=True,
        inert_in_31=True,
    ),
    SchemaRow(
        "single value",
        {"enum": ["pro"]},
        {"const": "pro"},
        (("pro", True), ("free", False)),
        rejected_by_30=True,
        inert_in_31=False,
    ),
    SchemaRow(
        "tuple",
        None,
        {"type": "array", "prefixItems": [{"type": "string"}, {"type": "integer"}], "items": False},
        ((["a", 1], True), (["a", 1, 2], False), ([1, "a"], False)),
        rejected_by_30=True,
        inert_in_31=False,
    ),
    SchemaRow(
        "conditional",
        None,
        {"if": {"required": ["a"]}, "then": {"required": ["b"]}},
        (({"a": 1, "b": 2}, True), ({"a": 1}, False), ({}, True)),
        rejected_by_30=True,
        inert_in_31=False,
    ),
    SchemaRow(
        "dependent required",
        None,
        {"dependentRequired": {"a": ["b"]}},
        (({"a": 1}, False), ({"a": 1, "b": 1}, True), ({}, True)),
        rejected_by_30=True,
        inert_in_31=False,
    ),
    SchemaRow(
        "closed composition",
        None,
        {
            "allOf": [{"type": "object", "properties": {"a": {}}}],
            "properties": {"b": {}},
            "unevaluatedProperties": False,
        },
        (({"a": 1, "b": 2}, True), ({"a": 1, "z": 3}, False)),
        rejected_by_30=True,
        inert_in_31=False,
    ),
    SchemaRow(
        "several types",
        None,
        {"type": ["string", "integer"]},
        (("a", True), (1, True), (1.5, False), (None, False)),
        rejected_by_30=True,
        inert_in_31=False,
    ),
    SchemaRow(
        "example",
        {"type": "string", "example": "a"},
        {"type": "string", "examples": ["a"]},
        (("a", True), (1, False)),
        rejected_by_30=True,
        inert_in_31=False,
    ),
    SchemaRow(
        "raw binary",
        {"type": "string", "format": "binary"},
        {"contentMediaType": "image/png"},
        (),
        rejected_by_30=True,
        inert_in_31=False,
    ),
    SchemaRow(
        "base64 text",
        {"type": "string", "format": "byte"},
        _PNG,
        (("aGk=", True), (5, False)),
        rejected_by_30=True,
        inert_in_31=False,
    ),
    SchemaRow(
        "dialect declaration",
        None,
        {"$schema": "https://json-schema.org/draft/2020-12/schema", "type": "string"},
        (("a", True), (1, False)),
        rejected_by_30=True,
        inert_in_31=False,
    ),
    SchemaRow(
        "boolean schema",
        None,
        False,
        (("a", False), (None, False)),
        rejected_by_30=True,
        inert_in_31=False,
    ),
)


@dataclass(frozen=True)
class DocRow:
    """One document-level construct and the feature sets whose bundled meta-schema accepts it."""

    construct: str
    placement: Placement
    fragment: Any
    accepted_by: frozenset[Version]


_OP = {"operationId": "queryItems", "responses": {"200": {"description": "ok"}}}
_ALL: Final[frozenset[Version]] = frozenset(VERSIONS)
_NEW31: Final[frozenset[Version]] = frozenset({"3.1", "3.2"})
_NEW32: Final[frozenset[Version]] = frozenset({"3.2"})

DOC_ROWS: Final[tuple[DocRow, ...]] = (
    DocRow("control: plain tag", "tags", [{"name": "a"}], _ALL),
    DocRow(
        "webhooks",
        "root",
        {"webhooks": {"ping": {"post": {"responses": {"200": {"description": "ok"}}}}}},
        _NEW31,
    ),
    DocRow(
        "paths omitted",
        "root",
        {"paths": None, "components": {"schemas": {"A": {"type": "string"}}}},
        _NEW31,
    ),
    DocRow("info.summary", "info", {"summary": "short"}, _NEW31),
    DocRow("license.identifier", "info", {"license": {"name": "A", "identifier": "MIT"}}, _NEW31),
    DocRow(
        "jsonSchemaDialect",
        "root",
        {"jsonSchemaDialect": "https://json-schema.org/draft/2020-12/schema"},
        _NEW31,
    ),
    DocRow("$self", "root", {"$self": "https://example.com/openapi.json"}, _NEW32),
    DocRow("mutualTLS scheme", "security_scheme", {"type": "mutualTLS"}, _NEW31),
    DocRow("path item query", "path_item", {"query": _OP}, _NEW32),
    DocRow("additionalOperations", "path_item", {"additionalOperations": {"COPY": _OP}}, _NEW32),
    DocRow(
        "in: querystring",
        "parameter",
        {
            "name": "q",
            "in": "querystring",
            "content": {"application/x-www-form-urlencoded": {"schema": {"type": "object"}}},
        },
        _NEW32,
    ),
    DocRow(
        "style: cookie",
        "parameter",
        {"name": "s", "in": "cookie", "style": "cookie", "schema": {"type": "string"}},
        _NEW32,
    ),
    DocRow(
        "tag kind and parent",
        "tags",
        [{"name": "a", "summary": "A", "kind": "nav"}, {"name": "b", "parent": "a"}],
        _NEW32,
    ),
    DocRow("server name", "servers", [{"url": "https://example.com", "name": "prod"}], _NEW32),
    DocRow(
        "device authorization flow",
        "security_scheme",
        {
            "type": "oauth2",
            "flows": {
                "deviceAuthorization": {
                    "deviceAuthorizationUrl": "https://example.com/device",
                    "tokenUrl": "https://example.com/token",
                    "scopes": {},
                }
            },
        },
        _NEW32,
    ),
    DocRow(
        "oauth2MetadataUrl",
        "security_scheme",
        {
            "type": "oauth2",
            "flows": {},
            "oauth2MetadataUrl": "https://example.com/.well-known/oauth-authorization-server",
        },
        _NEW32,
    ),
    DocRow(
        "security scheme deprecated",
        "security_scheme",
        {"type": "http", "scheme": "basic", "deprecated": True},
        _NEW32,
    ),
    DocRow("itemSchema", "media_type", {"itemSchema": {"type": "object"}}, _NEW32),
    DocRow(
        "components.mediaTypes",
        "components",
        {"mediaTypes": {"Json": {"schema": {"type": "string"}}}},
        _NEW32,
    ),
    DocRow(
        "dataValue and serializedValue", "example", {"dataValue": 1, "serializedValue": "1"}, _NEW32
    ),
    DocRow("response without description", "response", {"summary": "ok"}, _NEW32),
    DocRow(
        "discriminator defaultMapping",
        "schema",
        {
            "oneOf": [{"type": "object"}],
            "discriminator": {"propertyName": "k", "defaultMapping": "Other"},
        },
        frozenset({"3.0", "3.2"}),
    ),
    DocRow(
        "xml nodeType",
        "schema",
        {"type": "object", "xml": {"nodeType": "element"}},
        _NEW32,
    ),
    DocRow(
        "link server",
        "link",
        {"operationId": "listItems", "server": {"url": "https://example.com"}},
        frozenset({"3.0", "3.2"}),
    ),
)


def doc_row_support(row: DocRow) -> frozenset[Version]:
    """Return the feature sets whose meta-schema accepts the row, as measured by the validators."""
    return frozenset(
        version
        for version in VERSIONS
        if not spec_errors(embed(version, row.placement, row.fragment))
    )


@dataclass(frozen=True)
class Keyword:
    """One JSON Schema 2020-12 keyword, its behavior class, and the spec section that defines it."""

    name: str
    kind: Literal["identifier", "reserved", "applicator", "assertion", "annotation"]
    section: str


KEYWORDS: Final[dict[str, tuple[Keyword, ...]]] = {
    "core": (
        Keyword("$id", "identifier", "Core 8.2.1"),
        Keyword("$schema", "identifier", "Core 8.1.1"),
        Keyword("$ref", "applicator", "Core 8.2.3.1"),
        Keyword("$anchor", "identifier", "Core 8.2.2"),
        Keyword("$dynamicRef", "applicator", "Core 8.2.3.2"),
        Keyword("$dynamicAnchor", "identifier", "Core 8.2.2"),
        Keyword("$vocabulary", "identifier", "Core 8.1.2"),
        Keyword("$comment", "reserved", "Core 8.3"),
        Keyword("$defs", "reserved", "Core 8.2.4"),
    ),
    "applicator": (
        Keyword("prefixItems", "applicator", "Core 10.3.1.1"),
        Keyword("items", "applicator", "Core 10.3.1.2"),
        Keyword("contains", "applicator", "Core 10.3.1.3"),
        Keyword("additionalProperties", "applicator", "Core 10.3.2.3"),
        Keyword("properties", "applicator", "Core 10.3.2.1"),
        Keyword("patternProperties", "applicator", "Core 10.3.2.2"),
        Keyword("dependentSchemas", "applicator", "Core 10.2.2.4"),
        Keyword("propertyNames", "applicator", "Core 10.3.2.4"),
        Keyword("if", "applicator", "Core 10.2.2.1"),
        Keyword("then", "applicator", "Core 10.2.2.2"),
        Keyword("else", "applicator", "Core 10.2.2.3"),
        Keyword("allOf", "applicator", "Core 10.2.1.1"),
        Keyword("anyOf", "applicator", "Core 10.2.1.2"),
        Keyword("oneOf", "applicator", "Core 10.2.1.3"),
        Keyword("not", "applicator", "Core 10.2.1.4"),
    ),
    "unevaluated": (
        Keyword("unevaluatedItems", "applicator", "Core 11.2"),
        Keyword("unevaluatedProperties", "applicator", "Core 11.3"),
    ),
    "validation": (
        Keyword("type", "assertion", "Validation 6.1.1"),
        Keyword("const", "assertion", "Validation 6.1.3"),
        Keyword("enum", "assertion", "Validation 6.1.2"),
        Keyword("multipleOf", "assertion", "Validation 6.2.1"),
        Keyword("maximum", "assertion", "Validation 6.2.2"),
        Keyword("exclusiveMaximum", "assertion", "Validation 6.2.3"),
        Keyword("minimum", "assertion", "Validation 6.2.4"),
        Keyword("exclusiveMinimum", "assertion", "Validation 6.2.5"),
        Keyword("maxLength", "assertion", "Validation 6.3.1"),
        Keyword("minLength", "assertion", "Validation 6.3.2"),
        Keyword("pattern", "assertion", "Validation 6.3.3"),
        Keyword("maxItems", "assertion", "Validation 6.4.1"),
        Keyword("minItems", "assertion", "Validation 6.4.2"),
        Keyword("uniqueItems", "assertion", "Validation 6.4.3"),
        Keyword("maxContains", "assertion", "Validation 6.4.4"),
        Keyword("minContains", "assertion", "Validation 6.4.5"),
        Keyword("maxProperties", "assertion", "Validation 6.5.1"),
        Keyword("minProperties", "assertion", "Validation 6.5.2"),
        Keyword("required", "assertion", "Validation 6.5.3"),
        Keyword("dependentRequired", "assertion", "Validation 6.5.4"),
    ),
    "meta-data": (
        Keyword("title", "annotation", "Validation 9.1"),
        Keyword("description", "annotation", "Validation 9.1"),
        Keyword("default", "annotation", "Validation 9.2"),
        Keyword("deprecated", "annotation", "Validation 9.3"),
        Keyword("readOnly", "annotation", "Validation 9.4"),
        Keyword("writeOnly", "annotation", "Validation 9.4"),
        Keyword("examples", "annotation", "Validation 9.5"),
    ),
    "format-annotation": (Keyword("format", "annotation", "Validation 7.2.1"),),
    "content": (
        Keyword("contentEncoding", "annotation", "Validation 8.3"),
        Keyword("contentMediaType", "annotation", "Validation 8.4"),
        Keyword("contentSchema", "annotation", "Validation 8.5"),
    ),
}


def metaschema_keywords(vocabulary: str) -> frozenset[str]:
    """Return the keyword names that a published 2020-12 vocabulary meta-schema declares."""
    contents = cast("JsonObject", SPEC_REGISTRY.contents(f"{VOCAB_BASE}meta/{vocabulary}"))
    return frozenset(cast("JsonObject", contents["properties"]))


def catalog_keywords(vocabulary: str) -> frozenset[str]:
    """Return the keyword names that this module's catalog lists for a vocabulary."""
    return frozenset(keyword.name for keyword in KEYWORDS[vocabulary])


@dataclass(frozen=True)
class Semantic:
    """A JSON Schema behavior that surprises people, with the verdict the spec section requires."""

    name: str
    schema: JsonObject
    instance: Any
    valid: bool
    section: str


SEMANTICS: Final[tuple[Semantic, ...]] = (
    Semantic(
        "ref siblings apply",
        {"$ref": "#/$defs/s", "maxLength": 2, "$defs": {"s": {"type": "string"}}},
        "abc",
        False,
        "Core 8.2.3.1",
    ),
    Semantic(
        "additionalProperties ignores allOf",
        {
            "allOf": [{"properties": {"a": True}}],
            "properties": {"b": True},
            "additionalProperties": False,
        },
        {"a": 1},
        False,
        "Core 10.3.2.3",
    ),
    Semantic(
        "unevaluatedProperties sees allOf",
        {
            "allOf": [{"properties": {"a": True}}],
            "properties": {"b": True},
            "unevaluatedProperties": False,
        },
        {"a": 1},
        True,
        "Core 11.3",
    ),
    Semantic(
        "items starts after prefixItems",
        {"prefixItems": [{"type": "string"}], "items": {"type": "integer"}},
        ["a", 1, "x"],
        False,
        "Core 10.3.1.2",
    ),
    Semantic(
        "minContains zero disables contains",
        {"contains": {"type": "string"}, "minContains": 0},
        [1, 2],
        True,
        "Validation 6.4.5",
    ),
    Semantic(
        "format is an annotation by default",
        {"type": "string", "format": "email"},
        "not-an-email",
        True,
        "Validation 7.2.1",
    ),
    Semantic(
        "contentMediaType is not validated",
        {"type": "string", "contentMediaType": "application/json"},
        "{not json",
        True,
        "Validation 8.2",
    ),
    Semantic("integer accepts 1.0", {"type": "integer"}, 1.0, True, "Validation 6.1.1"),
    Semantic("uniqueItems equates 1 and 1.0", {"uniqueItems": True}, [1, 1.0], False, "Core 4.2.2"),
    Semantic(
        "uniqueItems keeps 1 and true apart", {"uniqueItems": True}, [1, True], True, "Core 4.2.2"
    ),
    Semantic("enum keeps true and 1 apart", {"enum": [1]}, True, False, "Core 4.2.2"),
    Semantic("pattern is unanchored", {"pattern": "es"}, "expression", True, "Core 6.4"),
    Semantic(
        "maxLength counts code points", {"maxLength": 1}, "\U0001f600", True, "Validation 6.3.1"
    ),
    Semantic(
        "if alone changes nothing", {"if": {"required": ["a"]}}, {"a": 1}, True, "Core 10.2.2"
    ),
    Semantic(
        "then without if is ignored", {"then": {"required": ["b"]}}, {"a": 1}, True, "Core 10.2.2"
    ),
    Semantic("required need not be declared", {"required": ["x"]}, {}, False, "Validation 6.5.3"),
    Semantic("keywords do not imply type", {"minLength": 3}, 5, True, "Validation 6.3.2"),
    Semantic(
        "multipleOf with a float divisor", {"multipleOf": 0.1}, 0.3, False, "Validation 6.2.1"
    ),
)


def semantic_verdict(case: Semantic, *, assert_formats: bool = False) -> bool:
    """Evaluate one semantic case with `Draft202012Validator`, optionally asserting `format`."""
    validator: Any = (
        Draft202012Validator(case.schema, format_checker=FormatChecker())
        if assert_formats
        else Draft202012Validator(case.schema)
    )
    return bool(validator.is_valid(case.instance))


_TREE: Final[JsonObject] = {
    "$schema": "https://json-schema.org/draft/2020-12/schema",
    "$id": "https://example.com/tree",
    "$dynamicAnchor": "node",
    "type": "object",
    "properties": {"data": True, "children": {"type": "array", "items": {"$dynamicRef": "#node"}}},
}
_STRICT: Final[JsonObject] = {
    "$schema": "https://json-schema.org/draft/2020-12/schema",
    "$id": "https://example.com/strict-tree",
    "$dynamicAnchor": "node",
    "$ref": "tree",
    "unevaluatedProperties": False,
}


def tree_validity(instance: Any, *, dynamic: bool) -> bool:
    """Validate against `strict-tree`, which closes the extensible `tree` schema.

    With `dynamic=True` the tree recurses through `$dynamicRef`, so the closing keyword also reaches
    the children; with `dynamic=False` it recurses through `$ref: "#"` and only the root is closed.
    """
    tree = copy.deepcopy(_TREE)
    if not dynamic:
        del tree["$dynamicAnchor"]
        tree["properties"]["children"]["items"] = {"$ref": "#"}
    strict = copy.deepcopy(_STRICT)
    empty: Registry[Any] = Registry()
    registry = empty.with_resources(
        [
            (str(tree["$id"]), Resource.from_contents(tree)),
            (str(strict["$id"]), Resource.from_contents(strict)),
        ]
    )
    validator: Any = Draft202012Validator(strict, registry=registry)
    return bool(validator.is_valid(instance))


type LogicalObject = Literal[
    "info",
    "contact",
    "license",
    "server",
    "server-variable",
    "components",
    "path-item",
    "operation",
    "parameter",
    "request-body",
    "media-type",
    "encoding",
    "response",
    "link",
    "header",
    "tag",
    "example",
    "external-documentation",
    "oauth-flows",
    "reference",
    "security-scheme",
]

_DEF_30: Final[dict[str, tuple[str, ...]]] = {
    "info": ("Info",),
    "contact": ("Contact",),
    "license": ("License",),
    "server": ("Server",),
    "server-variable": ("ServerVariable",),
    "components": ("Components",),
    "path-item": ("PathItem",),
    "operation": ("Operation",),
    "parameter": ("Parameter",),
    "request-body": ("RequestBody",),
    "media-type": ("MediaType",),
    "encoding": ("Encoding",),
    "response": ("Response",),
    "link": ("Link",),
    "header": ("Header",),
    "tag": ("Tag",),
    "example": ("Example",),
    "external-documentation": ("ExternalDocumentation",),
    "oauth-flows": ("OAuthFlows",),
    "reference": ("Reference",),
    "security-scheme": (
        "APIKeySecurityScheme",
        "HTTPSecurityScheme",
        "OAuth2SecurityScheme",
        "OpenIdConnectSecurityScheme",
    ),
}

LOGICAL_OBJECTS: Final[tuple[str, ...]] = tuple(_DEF_30)


@cache
def bundled_schema(version: Version) -> JsonObject:
    """Load the meta-schema `openapi-spec-validator` bundles for a feature set (do not mutate)."""
    resource = files("openapi_spec_validator").joinpath(f"resources/schemas/v{version}/schema.json")
    loaded: JsonObject = json.loads(resource.read_text(encoding="utf-8"))
    return loaded


def bundled_schema_id(version: Version) -> str:
    """Return the `$id` (or 3.0's `id`) of the bundled meta-schema, which names its iteration."""
    schema = bundled_schema(version)
    return str(schema.get("$id") or schema["id"])


_PATTERN_NAME = re.compile(r"^\^\(?([\\$\w|]+?)\)?\$$")


def _pattern_names(pattern: str) -> set[str]:
    """Read literal names out of anchored patterns such as `^(get|put)$` or `^\\$ref$`."""
    match = _PATTERN_NAME.match(pattern)
    if match is None:
        return set()
    return {name.replace("\\", "") for name in match.group(1).split("|")}


def _collect(node: Any, root: JsonObject, seen: set[str]) -> set[str]:
    if not isinstance(node, dict):
        return set()
    schema = cast("JsonObject", node)
    found: set[str] = set(schema.get("properties", {}))
    for pattern in schema.get("patternProperties", {}):
        found |= _pattern_names(str(pattern))
    for sub in schema.get("allOf", []):
        found |= _collect(sub, root, seen)
    for key in ("if", "then", "else"):
        found |= _collect(schema.get(key), root, seen)
    for sub in schema.get("dependentSchemas", {}).values():
        found |= _collect(sub, root, seen)
    ref = schema.get("$ref")
    if isinstance(ref, str) and ref.startswith("#/") and ref not in seen:
        seen.add(ref)
        target: Any = root
        for part in ref[2:].split("/"):
            target = target[part]
        found |= _collect(target, root, seen)
    return found


def object_fields(version: Version, logical: str) -> frozenset[str]:
    """Return the field names of an Object in the bundled meta-schema of a feature set."""
    root = bundled_schema(version)
    if version == "3.0":
        definitions: JsonObject = root["definitions"]
        names = _DEF_30[logical]
    else:
        definitions = root["$defs"]
        names = (logical,)
    fields: set[str] = set()
    for name in names:
        fields |= _collect(definitions[name], root, set())
    return frozenset(fields)


def field_delta(old: Version, new: Version, logical: str) -> tuple[frozenset[str], frozenset[str]]:
    """Return `(added, removed)` field names between two feature sets for one Object."""
    before, after = object_fields(old, logical), object_fields(new, logical)
    return after - before, before - after
