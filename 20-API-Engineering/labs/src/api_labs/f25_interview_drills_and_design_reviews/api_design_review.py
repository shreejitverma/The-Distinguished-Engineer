"""A design-review linter: 25 architecture, security, and evolvability rules for OpenAPI 3.2.1.

`clean_spec()` is the redesigned e-commerce API.
`FLAWS` holds one mutator per rule that injects exactly that design flaw into a copy of it.
`flawed_spec()` applies all 25.
Every flawed spec is still a valid OpenAPI document: a structural validator cannot see them.
"""

from __future__ import annotations

import copy
import re
from collections.abc import Callable, Iterator, Mapping
from dataclasses import dataclass
from typing import Any, Literal, cast

type Doc = dict[str, Any]
type Category = Literal["architecture", "security", "evolvability"]
type Severity = Literal["blocker", "major", "minor"]

HTTP_METHODS = ("get", "put", "post", "delete", "options", "head", "patch", "trace", "query")
# House policy constants; each is a team choice, not a protocol limit.
MAX_COLLECTION_SEGMENTS = 3
CRUD_VERBS = frozenset(
    {"get", "create", "update", "delete", "remove", "set", "add", "fetch", "list"}
)
ACTION_VERBS = frozenset(
    {"cancel", "refund", "activate", "approve", "ship", "capture", "send", "reset", "confirm"}
)
PATCH_MEDIA = frozenset({"application/merge-patch+json", "application/json-patch+json"})
MONEY_NAME = re.compile(r"(?:^|_)(?:price|amount|total|subtotal|cost|fee|tax|balance)$", re.I)
TIME_NAME = re.compile(r"(?:_at|_on|_date|_time|timestamp)$|[a-z](?:At|Date|Time)$")
SERVER_CONTROLLED = frozenset(
    {"id", "status", "total", "created_at", "updated_at", "owner_id", "role", "is_admin"}
)
SENSITIVE_NAME = re.compile(
    r"password|passwd|secret|ssn|card_number|cvv|internal_|margin|salt", re.I
)
URL_NAME = re.compile(r"url|uri|callback|endpoint|webhook", re.I)
BOUNDED_FORMATS = frozenset({"uuid", "date-time", "date"})


class RefError(ValueError):
    """A `$ref` that is remote, dangling, or circular."""


@dataclass(frozen=True, slots=True)
class Finding:
    code: str
    pointer: str
    message: str


@dataclass(frozen=True, slots=True)
class Rule:
    code: str
    slug: str
    category: Category
    severity: Severity
    standard: str


# --- helpers -----------------------------------------------------------------------------------


def _m(node: object) -> Mapping[str, Any]:
    return cast("Mapping[str, Any]", node) if isinstance(node, Mapping) else {}


def _l(node: object) -> list[Any]:
    return cast("list[Any]", node) if isinstance(node, list) else []  # type: ignore[redundant-cast]


def ptr(*tokens: str) -> str:
    """Build a JSON Pointer URI fragment (RFC 6901): `~` -> `~0`, `/` -> `~1`."""
    return "#/" + "/".join(t.replace("~", "~0").replace("/", "~1") for t in tokens)


def deref(doc: Mapping[str, Any], node: object, where: str) -> tuple[Mapping[str, Any], str]:
    """Follow local `$ref` chains; return the target and the pointer of its definition."""
    seen: set[str] = set()
    cur = _m(node)
    while "$ref" in cur:
        ref = cur["$ref"]
        if not isinstance(ref, str) or not ref.startswith("#/"):
            raise RefError(f"refusing non-local $ref {ref!r}: the linter never fetches")
        if ref in seen:
            raise RefError(f"circular $ref chain through {ref!r}")
        seen.add(ref)
        target: object = doc
        for raw in ref[2:].split("/"):
            token = raw.replace("~1", "/").replace("~0", "~")
            step = _m(target)
            if token not in step:
                raise RefError(f"dangling $ref {ref!r}")
            target = step[token]
        cur, where = _m(target), ref
    return cur, where


def _types(schema: Mapping[str, Any]) -> frozenset[str]:
    t = schema.get("type")
    if isinstance(t, str):
        return frozenset({t})
    return frozenset(x for x in _l(t) if isinstance(x, str))


@dataclass(frozen=True, slots=True)
class Operation:
    template: str
    method: str
    node: Mapping[str, Any]
    item: Mapping[str, Any]
    where: str


def operations(doc: Mapping[str, Any]) -> Iterator[Operation]:
    for template, raw in _m(doc.get("paths")).items():
        item = _m(raw)
        for method in HTTP_METHODS:
            if isinstance(item.get(method), Mapping):
                yield Operation(
                    template, method, _m(item[method]), item, ptr("paths", template, method)
                )


def literal_segments(template: str) -> list[str]:
    return [s for s in template.split("/") if s and not s.startswith("{")]


def is_collection(template: str) -> bool:
    """Heuristic: a path ending in a plural literal segment names a collection."""
    last = template.rstrip("/").rsplit("/", 1)[-1]
    return not last.startswith("{") and last.endswith("s")


def op_parameters(doc: Doc, op: Operation) -> Iterator[tuple[Mapping[str, Any], str]]:
    """Path-item and operation parameters; an operation parameter overrides by (name, in)."""
    merged: dict[tuple[str, str], tuple[Mapping[str, Any], str]] = {}
    for base, owner in ((op.item, ptr("paths", op.template)), (op.node, op.where)):
        for i, raw in enumerate(_l(base.get("parameters"))):
            param, where = deref(doc, raw, f"{owner}/parameters/{i}")
            merged[(str(param.get("name", "")).lower(), str(param.get("in", "")))] = (param, where)
    yield from merged.values()


def header_names(doc: Doc, response: Mapping[str, Any], where: str) -> set[str]:
    res, _ = deref(doc, response, where)
    return {name.lower() for name in _m(res.get("headers"))}


def op_responses(doc: Doc, op: Operation) -> dict[str, tuple[Mapping[str, Any], str]]:
    out: dict[str, tuple[Mapping[str, Any], str]] = {}
    for status, raw in _m(op.node.get("responses")).items():
        out[str(status)] = deref(doc, raw, f"{op.where}/responses/{status}")
    return out


def schemas_in(
    doc: Doc, node: object, where: str, seen: set[str]
) -> Iterator[tuple[Mapping[str, Any], str]]:
    """Every schema reachable from `node` through `$ref`, `properties`, `items`, and composition."""
    schema, where = deref(doc, node, where)
    if where in seen:
        return
    seen.add(where)
    yield schema, where
    for name, sub in _m(schema.get("properties")).items():
        yield from schemas_in(doc, sub, f"{where}/properties/{name}", seen)
    for key in ("items", "additionalProperties", "not"):
        if isinstance(schema.get(key), Mapping):
            yield from schemas_in(doc, schema[key], f"{where}/{key}", seen)
    for key in ("allOf", "anyOf", "oneOf", "prefixItems"):
        for i, sub in enumerate(_l(schema.get(key))):
            yield from schemas_in(doc, sub, f"{where}/{key}/{i}", seen)


def body_schemas(
    doc: Doc, content: Mapping[str, Any], where: str
) -> Iterator[tuple[Mapping[str, Any], str]]:
    seen: set[str] = set()
    for media, body in content.items():
        if "schema" in _m(body):
            yield from schemas_in(doc, _m(body)["schema"], f"{where}/content/{media}/schema", seen)


def request_schemas(doc: Doc) -> Iterator[tuple[Mapping[str, Any], str]]:
    for op in operations(doc):
        if "requestBody" in op.node:
            body, where = deref(doc, op.node["requestBody"], f"{op.where}/requestBody")
            yield from body_schemas(doc, _m(body.get("content")), where)


def response_schemas(doc: Doc) -> Iterator[tuple[Mapping[str, Any], str]]:
    for op in operations(doc):
        for _status, (res, where) in op_responses(doc, op).items():
            yield from body_schemas(doc, _m(res.get("content")), where)


def properties(
    doc: Doc, schema: Mapping[str, Any], where: str
) -> Iterator[tuple[str, Mapping[str, Any], str]]:
    for name, sub in _m(schema.get("properties")).items():
        resolved, _ = deref(doc, sub, f"{where}/properties/{name}")
        yield name, resolved, f"{where}/properties/{name}"


def is_closed(schema: Mapping[str, Any]) -> bool:
    """`additionalProperties: false` beside `allOf` rejects every property the branches declare."""
    if schema.get("unevaluatedProperties") is False:
        return True
    return schema.get("additionalProperties") is False and "allOf" not in schema


# --- the 25 rules --------------------------------------------------------------------------------


def _tokens(segment: str) -> list[str]:
    return [t.lower() for t in re.findall(r"[A-Z]?[a-z]+|[A-Z]+(?![a-z])|\d+", segment)]


def dr01(doc: Doc) -> Iterator[Finding]:
    for template in _m(doc.get("paths")):
        for seg in literal_segments(template):
            first = (_tokens(seg) or [""])[0]
            if first in CRUD_VERBS:
                yield Finding(
                    "DR01", ptr("paths", template), f"segment {seg!r} is a verb; model a noun"
                )


def dr02(doc: Doc) -> Iterator[Finding]:
    for op in operations(doc):
        segs = literal_segments(op.template)
        if op.method in ("get", "head") and segs and (_tokens(segs[-1]) or [""])[0] in ACTION_VERBS:
            yield Finding(
                "DR02", op.where, f"{op.method.upper()} {op.template} names a state change"
            )


def dr03(doc: Doc) -> Iterator[Finding]:
    for op in operations(doc):
        if op.method != "post" or not is_collection(op.template):
            continue
        rs = op_responses(doc, op)
        if "202" in rs:
            continue
        if "201" not in rs:
            yield Finding("DR03", op.where, "POST to a collection must answer 201 (or 202)")
        elif "location" not in header_names(doc, rs["201"][0], rs["201"][1]):
            yield Finding("DR03", f"{op.where}/responses/201", "201 must carry a Location header")


def dr04(doc: Doc) -> Iterator[Finding]:
    for op in operations(doc):
        if op.method != "patch" or "requestBody" not in op.node:
            continue
        body, where = deref(doc, op.node["requestBody"], f"{op.where}/requestBody")
        for media in _m(body.get("content")):
            if media.split(";")[0].strip().lower() not in PATCH_MEDIA:
                yield Finding(
                    "DR04", f"{where}/content/{media}", "PATCH body must be a patch media type"
                )


def dr05(doc: Doc) -> Iterator[Finding]:
    for template in _m(doc.get("paths")):
        if len(literal_segments(template)) > MAX_COLLECTION_SEGMENTS:
            yield Finding(
                "DR05",
                ptr("paths", template),
                f"more than {MAX_COLLECTION_SEGMENTS} nested collections",
            )


def dr06(doc: Doc) -> Iterator[Finding]:
    seen: set[str] = set()
    for op in operations(doc):
        for param, where in op_parameters(doc, op):
            schema, _ = deref(doc, param.get("schema"), where)
            if param.get("in") == "path" and "integer" in _types(schema) and where not in seen:
                seen.add(where)
                yield Finding(
                    "DR06", where, "path identifier is an integer: enumerable by a counter"
                )


def dr07(doc: Doc) -> Iterator[Finding]:
    for op in operations(doc):
        if not op.template.rstrip("/").endswith("}"):
            continue
        if op.method in ("put", "patch", "delete"):
            names = {
                str(p.get("name", "")).lower()
                for p, _w in op_parameters(doc, op)
                if p.get("in") == "header"
            }
            if "if-match" not in names:
                yield Finding(
                    "DR07", op.where, "no If-Match: concurrent writers overwrite each other"
                )
        if op.method == "get":
            ok = op_responses(doc, op).get("200")
            if ok and "etag" not in header_names(doc, ok[0], ok[1]):
                yield Finding(
                    "DR07", f"{op.where}/responses/200", "no ETag: clients have no validator"
                )


def dr08(doc: Doc) -> Iterator[Finding]:
    for schema, where in _all_schemas(doc):
        for name, prop, prop_where in properties(doc, schema, where):
            if not MONEY_NAME.search(name):
                continue
            t = _types(prop)
            if "number" in t:
                yield Finding(
                    "DR08", prop_where, f"{name!r} is a binary float; use a decimal string"
                )
            elif "integer" in t and not {"currency", "currency_code"} & set(
                _m(schema.get("properties"))
            ):
                yield Finding(
                    "DR08", prop_where, f"{name!r} is a unit-less integer: add a currency"
                )


def dr09(doc: Doc) -> Iterator[Finding]:
    for schema, where in _all_schemas(doc):
        for name, prop, prop_where in properties(doc, schema, where):
            if TIME_NAME.search(name) and prop.get("format") not in ("date-time", "date"):
                yield Finding("DR09", prop_where, f"{name!r} is not an RFC 3339 date-time")


def dr10(doc: Doc) -> Iterator[Finding]:
    for op in operations(doc):
        for status, (res, where) in op_responses(doc, op).items():
            if not status.startswith("2"):
                continue
            for media, body in _m(res.get("content")).items():
                schema, _ = deref(doc, _m(body).get("schema"), where)
                if "json" in media and "array" in _types(schema):
                    yield Finding("DR10", f"{where}/content/{media}", "top-level array cannot grow")


def dr11(doc: Doc) -> Iterator[Finding]:
    for op in operations(doc):
        if op.method != "get" or not is_collection(op.template):
            continue
        named = {
            str(p.get("name")): (p, w) for p, w in op_parameters(doc, op) if p.get("in") == "query"
        }
        if "cursor" not in named:
            yield Finding("DR11", op.where, "collection has no cursor parameter")
        if "limit" not in named:
            yield Finding("DR11", op.where, "collection has no limit parameter")
        else:
            param, where = named["limit"]
            schema, _ = deref(doc, param.get("schema"), where)
            if "maximum" not in schema:
                yield Finding(
                    "DR11", where, "limit has no maximum: one request can ask for everything"
                )


def dr12(doc: Doc) -> Iterator[Finding]:
    for schema, where in response_schemas(doc):
        if "enum" in schema:
            yield Finding("DR12", where, "closed enum in a response breaks clients on a new value")


def dr13(doc: Doc) -> Iterator[Finding]:
    seen: set[str] = set()
    for op in operations(doc):
        errors = {
            s: v for s, v in op_responses(doc, op).items() if s[:1] in ("4", "5") or s == "default"
        }
        if not errors:
            yield Finding("DR13", f"{op.where}/responses", "no error response documented")
        for status, (res, where) in errors.items():
            if "application/problem+json" not in _m(res.get("content")) and where not in seen:
                seen.add(where)
                yield Finding("DR13", where, f"{status} is not application/problem+json (RFC 9457)")


def dr14(doc: Doc) -> Iterator[Finding]:
    seen: set[str] = set()
    for op in operations(doc):
        limited = op_responses(doc, op).get("429")
        if limited is None:
            yield Finding("DR14", f"{op.where}/responses", "no 429 response documented")
        elif (
            "retry-after" not in header_names(doc, limited[0], limited[1])
            and limited[1] not in seen
        ):
            seen.add(limited[1])
            yield Finding("DR14", limited[1], "429 has no Retry-After header")


def dr15(doc: Doc) -> Iterator[Finding]:
    for op in operations(doc):
        if op.method != "post":
            continue
        found = [
            p
            for p, _w in op_parameters(doc, op)
            if str(p.get("name", "")).lower() == "idempotency-key"
        ]
        if not any(p.get("in") == "header" and p.get("required") is True for p in found):
            yield Finding("DR15", op.where, "POST has no required Idempotency-Key header")


def _secured(doc: Doc, op: Operation) -> bool:
    if op.node.get("x-public") is True:
        return True
    reqs = _l(op.node.get("security", doc.get("security")))
    return bool(reqs) and all(bool(r) for r in reqs)


def dr16(doc: Doc) -> Iterator[Finding]:
    for op in operations(doc):
        if not _secured(doc, op):
            yield Finding("DR16", op.where, "operation is anonymous but not marked x-public")


def _schemes(doc: Doc) -> Mapping[str, Any]:
    return _m(_m(doc.get("components")).get("securitySchemes"))


def dr17(doc: Doc) -> Iterator[Finding]:
    for name, raw in _schemes(doc).items():
        if _m(raw).get("type") == "apiKey" and _m(raw).get("in") == "query":
            yield Finding(
                "DR17", ptr("components", "securitySchemes", name), "API key in the query string"
            )


def dr18(doc: Doc) -> Iterator[Finding]:
    for name, raw in _schemes(doc).items():
        flows = _m(_m(raw).get("flows"))
        for bad in ("implicit", "password"):
            if bad in flows:
                yield Finding(
                    "DR18", ptr("components", "securitySchemes", name, "flows", bad), f"{bad} flow"
                )


def _requirements(doc: Doc) -> Iterator[tuple[Mapping[str, Any], str]]:
    for i, req in enumerate(_l(doc.get("security"))):
        yield _m(req), ptr("security") + f"/{i}"
    for op in operations(doc):
        for i, req in enumerate(_l(op.node.get("security"))):
            yield _m(req), f"{op.where}/security/{i}"


def dr19(doc: Doc) -> Iterator[Finding]:
    for req, where in _requirements(doc):
        for name, scopes in req.items():
            kind = _m(_schemes(doc).get(name)).get("type")
            if kind in ("oauth2", "openIdConnect") and not _l(scopes):
                yield Finding("DR19", where, f"{name} requires no scope: any token passes")


def dr20(doc: Doc) -> Iterator[Finding]:
    for schema, where in request_schemas(doc):
        if "properties" not in schema:
            continue
        if not is_closed(schema):
            yield Finding("DR20", where, "request object accepts unknown properties")
        for name, prop, prop_where in properties(doc, schema, where):
            if name.lower() in SERVER_CONTROLLED and prop.get("readOnly") is not True:
                yield Finding("DR20", prop_where, f"client can write server-controlled {name!r}")


def dr21(doc: Doc) -> Iterator[Finding]:
    for schema, where in response_schemas(doc):
        for name, _prop, prop_where in properties(doc, schema, where):
            if SENSITIVE_NAME.search(name):
                yield Finding("DR21", prop_where, f"response exposes {name!r}")


def dr22(doc: Doc) -> Iterator[Finding]:
    for i, srv in enumerate(_l(doc.get("servers"))):
        if str(_m(srv).get("url", "")).lower().startswith("http://"):
            yield Finding("DR22", ptr("servers") + f"/{i}", "cleartext server URL")


def dr23(doc: Doc) -> Iterator[Finding]:
    for schema, where in request_schemas(doc):
        t = _types(schema)
        unbounded_str = "string" in t and "maxLength" not in schema
        if (
            unbounded_str
            and not ({"enum", "const"} & set(schema))
            and schema.get("format") not in BOUNDED_FORMATS
        ):
            yield Finding("DR23", where, "request string has no maxLength")
        if "array" in t and "maxItems" not in schema:
            yield Finding("DR23", where, "request array has no maxItems")


def dr24(doc: Doc) -> Iterator[Finding]:
    for schema, where in request_schemas(doc):
        for name, prop, prop_where in properties(doc, schema, where):
            https_only = str(prop.get("pattern", "")).startswith("^https://")
            if URL_NAME.search(name) and "string" in _types(prop) and not https_only:
                yield Finding("DR24", prop_where, f"{name!r} accepts any URL: SSRF surface")


def dr25(doc: Doc) -> Iterator[Finding]:
    for op in operations(doc):
        if op.node.get("deprecated") is not True:
            continue
        for status, (res, where) in op_responses(doc, op).items():
            if status.startswith("2"):
                missing = {"deprecation", "sunset"} - header_names(doc, res, where)
                for header in sorted(missing):
                    yield Finding("DR25", where, f"deprecated operation has no {header} header")


def _all_schemas(doc: Doc) -> Iterator[tuple[Mapping[str, Any], str]]:
    seen: set[str] = set()
    for name, raw in _m(_m(doc.get("components")).get("schemas")).items():
        yield from schemas_in(doc, raw, ptr("components", "schemas", name), seen)
    for gen in (request_schemas(doc), response_schemas(doc)):
        for schema, where in gen:
            if where not in seen:
                seen.add(where)
                yield schema, where


RULES: dict[str, tuple[Rule, Callable[[Doc], Iterator[Finding]]]] = {
    r.code: (r, fn)
    for r, fn in (
        (Rule("DR01", "verb-in-path", "architecture", "major", "RFC 9110 Section 9"), dr01),
        (Rule("DR02", "unsafe-get", "architecture", "blocker", "RFC 9110 Section 9.2.1"), dr02),
        (Rule("DR03", "create-not-201", "architecture", "major", "RFC 9110 Section 9.3.3"), dr03),
        (Rule("DR04", "patch-media-type", "evolvability", "major", "RFC 7396 Section 4"), dr04),
        (
            Rule("DR05", "deep-nesting", "architecture", "minor", "Zalando sub-resource levels"),
            dr05,
        ),
        (Rule("DR06", "integer-path-id", "security", "major", "OWASP API1:2023"), dr06),
        (Rule("DR07", "lost-update", "architecture", "blocker", "RFC 9110 Section 13.1.1"), dr07),
        (Rule("DR08", "money-as-float", "architecture", "blocker", "RFC 8259 Section 6"), dr08),
        (Rule("DR09", "timestamp-format", "architecture", "major", "RFC 3339 Section 5.6"), dr09),
        (Rule("DR10", "bare-array", "evolvability", "major", "Zalando top-level objects"), dr10),
        (Rule("DR11", "unbounded-collection", "security", "blocker", "OWASP API4:2023"), dr11),
        (
            Rule("DR12", "closed-response-enum", "evolvability", "major", "Zalando rules 112, 108"),
            dr12,
        ),
        (
            Rule("DR13", "error-not-problem-json", "evolvability", "major", "RFC 9457 Section 3"),
            dr13,
        ),
        (Rule("DR14", "no-429-retry-after", "security", "major", "RFC 6585 Section 4"), dr14),
        (
            Rule(
                "DR15",
                "missing-idempotency-key",
                "architecture",
                "blocker",
                "Idempotency-Key draft-09",
            ),
            dr15,
        ),
        (Rule("DR16", "unauthenticated-operation", "security", "blocker", "OWASP API2:2023"), dr16),
        (Rule("DR17", "api-key-in-query", "security", "major", "RFC 6750 Section 2.3"), dr17),
        (
            Rule("DR18", "legacy-oauth-flow", "security", "major", "RFC 9700 Sections 2.1.2, 2.4"),
            dr18,
        ),
        (Rule("DR19", "scopeless-oauth", "security", "blocker", "OWASP API5:2023"), dr19),
        (Rule("DR20", "mass-assignment", "security", "blocker", "OWASP API3:2023"), dr20),
        (Rule("DR21", "excessive-exposure", "security", "blocker", "OWASP API3:2023"), dr21),
        (Rule("DR22", "cleartext-server", "security", "blocker", "OWASP API8:2023"), dr22),
        (Rule("DR23", "unbounded-input", "security", "major", "OWASP API4:2023"), dr23),
        (Rule("DR24", "ssrf-url-field", "security", "major", "OWASP API7:2023"), dr24),
        (
            Rule(
                "DR25", "deprecated-without-sunset", "evolvability", "minor", "RFC 8594 Section 3"
            ),
            dr25,
        ),
    )
}


def lint(doc: Doc) -> list[Finding]:
    """Run every rule; findings are deduplicated and ordered by code, pointer, message."""
    found = {f for _rule, fn in RULES.values() for f in fn(doc)}
    return sorted(found, key=lambda f: (f.code, f.pointer, f.message))


def codes(findings: list[Finding]) -> set[str]:
    return {f.code for f in findings}


# --- the redesigned spec -------------------------------------------------------------------------


def _ref(kind: str, name: str) -> dict[str, str]:
    return {"$ref": f"#/components/{kind}/{name}"}


def _ok(
    schema: str, *, status: str = "201", headers: dict[str, Any] | None = None
) -> dict[str, Any]:
    desc = {"200": "OK.", "201": "Created."}[status]
    res: dict[str, Any] = {
        "description": desc,
        "content": {"application/json": {"schema": _ref("schemas", schema)}},
    }
    if headers:
        res["headers"] = headers
    return {status: res}


_LOCATION = {"Location": {"schema": {"type": "string", "format": "uri-reference"}}}
_ETAG = {"ETag": {"schema": {"type": "string"}}}


def _op(opid: str, scope: str, responses: dict[str, Any], **extra: Any) -> dict[str, Any]:
    errors = {"429": _ref("responses", "TooManyRequests"), "default": _ref("responses", "Problem")}
    op: dict[str, Any] = {
        "operationId": opid,
        "security": [{"shopfront_oauth": [scope]}],
        "responses": {**responses, **errors},
    }
    op.update(extra)
    return op


def _body(schema: str, media: str = "application/json") -> dict[str, Any]:
    return {"required": True, "content": {media: {"schema": _ref("schemas", schema)}}}


def _obj(required: list[str], props: dict[str, Any]) -> dict[str, Any]:
    return {
        "type": "object",
        "required": required,
        "properties": props,
        "additionalProperties": False,
    }


def _str(max_length: int, **kw: Any) -> dict[str, Any]:
    return {"type": "string", "maxLength": max_length, **kw}


_UUID: dict[str, Any] = {"type": "string", "format": "uuid"}
_TS: dict[str, Any] = {"type": "string", "format": "date-time"}
_STATUS: dict[str, Any] = {"type": "string", "examples": ["pending", "paid", "shipped"]}
_IDEM = [_ref("parameters", "IdempotencyKey")]
_PAGE = [_ref("parameters", "Limit"), _ref("parameters", "Cursor")]
_ORDER_ID = [_ref("parameters", "OrderId")]


def _page(item: str) -> dict[str, Any]:
    return {
        "type": "object",
        "required": ["items"],
        "properties": {
            "items": {"type": "array", "items": _ref("schemas", item)},
            "next_cursor": {"type": ["string", "null"]},
        },
    }


def clean_spec() -> Doc:
    """The redesigned Shopfront API: 10 operations that pass all 25 rules."""
    order_path = {"parameters": _ORDER_ID}
    return {
        "openapi": "3.2.1",
        "info": {"title": "Shopfront API", "version": "2026-11-27"},
        "servers": [{"url": "https://api.shopfront.example/v1"}],
        "paths": {
            "/products": {
                "get": _op("listProducts", "", _ok("ProductPage", status="200"), parameters=_PAGE)
                | {"security": [], "x-public": True},
            },
            "/orders": {
                "get": _op(
                    "listOrders", "orders:read", _ok("OrderPage", status="200"), parameters=_PAGE
                ),
                "post": _op(
                    "createOrder",
                    "orders:write",
                    _ok("Order", headers=_LOCATION),
                    parameters=_IDEM,
                    requestBody=_body("OrderCreate"),
                ),
            },
            "/orders/{orderId}": {
                **order_path,
                "get": _op("getOrder", "orders:read", _ok("Order", status="200", headers=_ETAG)),
                "patch": _op(
                    "patchOrder",
                    "orders:write",
                    _ok("Order", status="200", headers=_ETAG),
                    parameters=[_ref("parameters", "IfMatch")],
                    requestBody=_body("OrderPatch", "application/merge-patch+json"),
                ),
                "delete": _op(
                    "deleteOrder",
                    "orders:admin",
                    {"204": {"description": "Deleted."}},
                    parameters=[_ref("parameters", "IfMatch")],
                ),
            },
            "/orders/{orderId}/payments": {
                **order_path,
                "post": _op(
                    "createPayment",
                    "orders:write",
                    _ok("Payment", headers=_LOCATION),
                    parameters=_IDEM,
                    requestBody=_body("PaymentCreate"),
                ),
            },
            "/orders/{orderId}/items": {
                **order_path,
                "get": _op(
                    "listOrderItems", "orders:read", _ok("ItemPage", status="200"), parameters=_PAGE
                ),
            },
            "/orders/{orderId}/receipt": {
                **order_path,
                "get": _op(
                    "getOrderReceipt",
                    "orders:read",
                    _ok(
                        "Receipt",
                        status="200",
                        headers={
                            "Deprecation": {"schema": {"type": "string"}},
                            "Sunset": {"schema": {"type": "string"}},
                        },
                    ),
                    deprecated=True,
                ),
            },
            "/webhook-subscriptions": {
                "post": _op(
                    "createWebhookSubscription",
                    "webhooks:write",
                    _ok("WebhookSubscription", headers=_LOCATION),
                    parameters=_IDEM,
                    requestBody=_body("WebhookSubscriptionCreate"),
                ),
            },
        },
        "components": {
            "securitySchemes": {
                "shopfront_oauth": {
                    "type": "oauth2",
                    "flows": {
                        "authorizationCode": {
                            "authorizationUrl": "https://auth.shopfront.example/authorize",
                            "tokenUrl": "https://auth.shopfront.example/token",
                            "scopes": {
                                "orders:read": "Read orders.",
                                "orders:write": "Create and change orders.",
                                "orders:admin": "Delete orders.",
                                "webhooks:write": "Manage webhook subscriptions.",
                            },
                        },
                    },
                },
            },
            "parameters": {
                "OrderId": {"name": "orderId", "in": "path", "required": True, "schema": _UUID},
                "Limit": {
                    "name": "limit",
                    "in": "query",
                    "schema": {"type": "integer", "minimum": 1, "maximum": 100, "default": 25},
                },
                "Cursor": {"name": "cursor", "in": "query", "schema": _str(512)},
                "IdempotencyKey": {
                    "name": "Idempotency-Key",
                    "in": "header",
                    "required": True,
                    "schema": _str(255),
                },
                "IfMatch": {
                    "name": "If-Match",
                    "in": "header",
                    "required": True,
                    "schema": _str(1024),
                },
            },
            "responses": {
                "Problem": {
                    "description": "Problem Details (RFC 9457).",
                    "content": {"application/problem+json": {"schema": _ref("schemas", "Problem")}},
                },
                "TooManyRequests": {
                    "description": "Rate limited.",
                    "headers": {"Retry-After": {"schema": {"type": "integer", "minimum": 0}}},
                    "content": {"application/problem+json": {"schema": _ref("schemas", "Problem")}},
                },
            },
            "schemas": {
                "Money": _obj(
                    ["amount", "currency"],
                    {
                        "amount": _str(24, pattern=r"^-?[0-9]{1,15}(\.[0-9]{1,4})?$"),
                        "currency": _str(3, minLength=3, pattern="^[A-Z]{3}$"),
                    },
                ),
                "Order": {
                    "type": "object",
                    "required": ["id", "status", "total", "created_at"],
                    "properties": {
                        "id": {**_UUID, "readOnly": True},
                        "customer_id": _UUID,
                        "status": _STATUS,
                        "total": _ref("schemas", "Money"),
                        "created_at": _TS,
                    },
                },
                "OrderCreate": _obj(
                    ["items"],
                    {
                        "items": {
                            "type": "array",
                            "maxItems": 100,
                            "items": _ref("schemas", "OrderLineCreate"),
                        },
                        "note": _str(500),
                    },
                ),
                "OrderLineCreate": _obj(
                    ["product_id", "quantity"],
                    {
                        "product_id": _UUID,
                        "quantity": {"type": "integer", "minimum": 1, "maximum": 1000},
                    },
                ),
                "OrderPatch": _obj([], {"note": {"type": ["string", "null"], "maxLength": 500}}),
                "OrderPage": _page("Order"),
                "OrderItem": {
                    "type": "object",
                    "required": ["id", "product_id", "quantity"],
                    "properties": {
                        "id": _UUID,
                        "product_id": _UUID,
                        "quantity": {"type": "integer"},
                        "unit_price": _ref("schemas", "Money"),
                    },
                },
                "ItemPage": _page("OrderItem"),
                "Product": {
                    "type": "object",
                    "required": ["id", "name", "price"],
                    "properties": {
                        "id": _UUID,
                        "name": {"type": "string"},
                        "price": _ref("schemas", "Money"),
                    },
                },
                "ProductPage": _page("Product"),
                "Payment": {
                    "type": "object",
                    "required": ["id", "amount", "status", "created_at"],
                    "properties": {
                        "id": _UUID,
                        "amount": _ref("schemas", "Money"),
                        "status": _STATUS,
                        "created_at": _TS,
                    },
                },
                "PaymentCreate": _obj(
                    ["amount", "method"],
                    {
                        "amount": _ref("schemas", "Money"),
                        "method": {"type": "string", "enum": ["card", "bank"]},
                    },
                ),
                "Receipt": {
                    "type": "object",
                    "required": ["order_id", "total", "issued_at"],
                    "properties": {
                        "order_id": _UUID,
                        "total": _ref("schemas", "Money"),
                        "issued_at": _TS,
                    },
                },
                "WebhookSubscriptionCreate": _obj(
                    ["url", "events"],
                    {
                        "url": _str(2048, format="uri", pattern="^https://"),
                        "events": {"type": "array", "maxItems": 20, "items": _str(64)},
                    },
                ),
                "WebhookSubscription": {
                    "type": "object",
                    "required": ["id", "url", "created_at"],
                    "properties": {"id": _UUID, "url": {"type": "string"}, "created_at": _TS},
                },
                "Problem": {
                    "type": "object",
                    "properties": {
                        "type": {"type": "string", "format": "uri-reference"},
                        "title": {"type": "string"},
                        "status": {"type": "integer"},
                        "detail": {"type": "string"},
                        "instance": {"type": "string", "format": "uri-reference"},
                    },
                },
            },
        },
    }


# --- one mutator per rule ------------------------------------------------------------------------


def _paths(d: Doc) -> dict[str, Any]:
    return cast("dict[str, Any]", d["paths"])


def _comp(d: Doc, kind: str) -> dict[str, Any]:
    return cast("dict[str, Any]", d["components"][kind])


def _clone(d: Doc, template: str, method: str, new_template: str, opid: str) -> dict[str, Any]:
    """Add a path whose operation is a deep copy of an existing, clean one."""
    source = _paths(d)[template]
    item = copy.deepcopy({k: v for k, v in source.items() if k in (method, "parameters")})
    item[method]["operationId"] = opid
    _paths(d)[new_template] = item
    return cast("dict[str, Any]", item)


def f01(d: Doc) -> None:
    _clone(d, "/orders", "post", "/createOrder", "createOrderRpc")


def f02(d: Doc) -> None:
    _clone(d, "/orders/{orderId}", "get", "/orders/{orderId}/cancel", "cancelOrderViaGet")


def f03(d: Doc) -> None:
    post = _paths(d)["/orders"]["post"]
    post["responses"]["200"] = {
        "description": "OK.",
        "content": post["responses"].pop("201")["content"],
    }


def f04(d: Doc) -> None:
    patch = _paths(d)["/orders/{orderId}"]["patch"]["requestBody"]["content"]
    patch["application/json"] = patch.pop("application/merge-patch+json")


def f05(d: Doc) -> None:
    deep = "/customers/{customerId}/orders/{orderId}/items/{itemId}/reviews"
    item = _clone(d, "/orders/{orderId}/items", "get", deep, "listItemReviews")
    item["parameters"] = [
        {"name": n, "in": "path", "required": True, "schema": _UUID}
        for n in ("customerId", "orderId", "itemId")
    ]


def f06(d: Doc) -> None:
    _comp(d, "parameters")["OrderId"]["schema"] = {"type": "integer", "format": "int64"}


def f07(d: Doc) -> None:
    item = _paths(d)["/orders/{orderId}"]
    del item["get"]["responses"]["200"]["headers"]
    del item["patch"]["parameters"], item["delete"]["parameters"]


def f08(d: Doc) -> None:
    _comp(d, "schemas")["Order"]["properties"]["total"] = {"type": "number", "format": "double"}


def f09(d: Doc) -> None:
    _comp(d, "schemas")["Order"]["properties"]["created_at"] = {
        "type": "integer",
        "format": "int64",
    }


def f10(d: Doc) -> None:
    ok = _paths(d)["/orders"]["get"]["responses"]["200"]["content"]["application/json"]
    ok["schema"] = {"type": "array", "items": _ref("schemas", "Order")}


def f11(d: Doc) -> None:
    del _comp(d, "parameters")["Limit"]["schema"]["maximum"]
    _paths(d)["/products"]["get"]["parameters"] = [_ref("parameters", "Limit")]


def f12(d: Doc) -> None:
    _comp(d, "schemas")["Order"]["properties"]["status"] = {
        "type": "string",
        "enum": ["pending", "paid", "shipped"],
    }


def f13(d: Doc) -> None:
    _comp(d, "responses")["Problem"]["content"] = {
        "application/json": {
            "schema": {"type": "object", "properties": {"error": {"type": "string"}}}
        }
    }


def f14(d: Doc) -> None:
    del _comp(d, "responses")["TooManyRequests"]["headers"]
    del _paths(d)["/products"]["get"]["responses"]["429"]


def f15(d: Doc) -> None:
    del _paths(d)["/orders/{orderId}/payments"]["post"]["parameters"]


def f16(d: Doc) -> None:
    _paths(d)["/orders/{orderId}/items"]["get"]["security"] = []


def f17(d: Doc) -> None:
    _comp(d, "securitySchemes")["legacy_key"] = {"type": "apiKey", "in": "query", "name": "api_key"}


def f18(d: Doc) -> None:
    flows = _comp(d, "securitySchemes")["shopfront_oauth"]["flows"]
    flows["implicit"] = {
        "authorizationUrl": "https://auth.shopfront.example/authorize",
        "scopes": {},
    }


def f19(d: Doc) -> None:
    _paths(d)["/orders"]["get"]["security"] = [{"shopfront_oauth": []}]


def f20(d: Doc) -> None:
    create = _comp(d, "schemas")["OrderCreate"]
    create["properties"]["status"] = _str(32)
    create["properties"]["is_admin"] = {"type": "boolean"}
    del create["additionalProperties"]


def f21(d: Doc) -> None:
    _comp(d, "schemas")["Order"]["properties"]["internal_cost"] = _ref("schemas", "Money")


def f22(d: Doc) -> None:
    d["servers"].append({"url": "http://api.shopfront.example/v1"})


def f23(d: Doc) -> None:
    create = _comp(d, "schemas")["OrderCreate"]["properties"]
    del create["items"]["maxItems"], create["note"]["maxLength"]


def f24(d: Doc) -> None:
    del _comp(d, "schemas")["WebhookSubscriptionCreate"]["properties"]["url"]["pattern"]


def f25(d: Doc) -> None:
    del _paths(d)["/orders/{orderId}/receipt"]["get"]["responses"]["200"]["headers"]["Sunset"]


FLAWS: dict[str, Callable[[Doc], None]] = {
    f"DR{i:02d}": fn
    for i, fn in enumerate(
        (
            f01,
            f02,
            f03,
            f04,
            f05,
            f06,
            f07,
            f08,
            f09,
            f10,
            f11,
            f12,
            f13,
            f14,
            f15,
            f16,
            f17,
            f18,
            f19,
            f20,
            f21,
            f22,
            f23,
            f24,
            f25,
        ),
        start=1,
    )
}


def with_flaws(*which: str) -> Doc:
    """The clean spec with the named flaws injected."""
    doc = clean_spec()
    for code in which:
        FLAWS[code](doc)
    return doc


def flawed_spec() -> Doc:
    return with_flaws(*FLAWS)


def render(findings: list[Finding]) -> str:
    lines: list[str] = []
    for f in findings:
        rule = RULES[f.code][0]
        lines.append(f"{f.code} {rule.severity:<7} {rule.category:<12} {f.pointer}  {f.message}")
    return "\n".join(lines)


if __name__ == "__main__":
    report = lint(flawed_spec())
    print(render(report))
    print(f"{len(report)} findings, {len(codes(report))} distinct rules")
