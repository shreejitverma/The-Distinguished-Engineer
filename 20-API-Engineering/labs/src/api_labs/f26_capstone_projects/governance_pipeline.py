"""Contract-first governance pipeline: linter, breaking-change gate, typed SDK, fuzzing gate.

One pull request changes an OpenAPI document from ``base`` to ``revision``. The pipeline runs
four stages and folds them into one exit status:

1. ``lint``: rules the document must satisfy on its own (OAS 3.1.x versus 3.2.x dialect,
   operationId hygiene, RFC 9457 error media types, security, RFC 9745 / RFC 8594 headers,
   and a refusal of external ``$ref`` values).
2. ``classify``: every change from ``base`` to ``revision``, from the f08 semantic differ plus
   three wire rules it does not have (security tightened, parameter serialization changed) and
   the SDK surface diff (a renamed operationId breaks generated clients, not the wire).
3. ``evaluate``: the CI verdict, with expiring waivers keyed by change fingerprint.
4. ``run_fuzz_gate``: a Schemathesis run (stateful phase included) against an in-process
   ASGI implementation of the contract.

Nothing here opens a socket or reads the network.
"""

from __future__ import annotations

import keyword
import re
from collections.abc import Callable, Iterator, Mapping
from dataclasses import dataclass, field
from enum import StrEnum
from typing import TYPE_CHECKING, Any, Final, cast

import schemathesis
from schemathesis.engine import events, from_schema
from starlette.applications import Starlette
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from api_labs.f08_openapi_json_schema_and_contracts.semantic_openapi_diff import (
    METHODS as DIFF_METHODS,
)
from api_labs.f08_openapi_json_schema_and_contracts.semantic_openapi_diff import (
    Change,
    Direction,
    Effect,
    ExternalRefError,
    Level,
    diff_specs,
)

if TYPE_CHECKING:
    from datetime import date

    from starlette.requests import Request
    from starlette.types import ASGIApp

type Spec = Mapping[str, Any]

FIXED_METHODS: Final = ("get", "put", "post", "delete", "options", "head", "patch", "trace")
PROBLEM_JSON: Final = "application/problem+json"
CAMEL_CASE: Final = re.compile(r"^[a-z][A-Za-z0-9]*$")
OAS_VERSION: Final = re.compile(r"^3\.(\d+)\.(\d+)$")
DEFAULT_STYLE: Final = {"query": "form", "path": "simple", "header": "simple", "cookie": "form"}


# ---------------------------------------------------------------------------------------------
# Shared helpers
# ---------------------------------------------------------------------------------------------


def _obj(value: object) -> Mapping[str, Any]:
    return cast("Mapping[str, Any]", value) if isinstance(value, Mapping) else {}


def _seq(value: object) -> list[Any]:
    return cast("list[Any]", value) if isinstance(value, list) else []  # type: ignore[redundant-cast]


def minor_of(spec: Spec) -> int | None:
    """The OAS minor version (1 for 3.1.x, 2 for 3.2.x); the patch never matters (OAS 3.2.1 2.1)."""
    match = OAS_VERSION.match(str(spec.get("openapi", "")))
    return int(match.group(1)) if match and match.group(1) in ("1", "2") else None


@dataclass(frozen=True, slots=True)
class Op:
    """One Operation Object with where it lives."""

    template: str
    method: str
    node: Mapping[str, Any]
    item: Mapping[str, Any]

    @property
    def pointer(self) -> str:
        return f"paths.{self.template}.{self.method}"


def operations(spec: Spec, *, minor: int) -> Iterator[Op]:
    """Every Operation Object; ``query`` and ``additionalOperations`` exist only from 3.2."""
    methods = (*FIXED_METHODS, "query") if minor >= 2 else FIXED_METHODS
    for template, raw in _obj(spec.get("paths")).items():
        item = _obj(raw)
        for method in methods:
            if isinstance(item.get(method), Mapping):
                yield Op(template, method, _obj(item[method]), item)
        if minor >= 2:
            for name, node in _obj(item.get("additionalOperations")).items():
                yield Op(template, name, _obj(node), item)


def snake(name: str) -> str:
    """``getOrder`` -> ``get_order``; ``X-Request-Id`` -> ``x_request_id``; keywords get ``_``."""
    spaced = re.sub(r"(?<=[a-z0-9])(?=[A-Z])", "_", name)
    out = re.sub(r"\W+", "_", spaced).strip("_").lower()
    return out + "_" if keyword.iskeyword(out) or keyword.issoftkeyword(out) else out


def _template_key(path: str) -> str:
    return re.sub(r"\{[^{}]*\}", "{}", path)


def _external_refs(node: object, where: str = "") -> Iterator[tuple[str, str]]:
    if isinstance(node, Mapping):
        for key, value in cast("Mapping[str, Any]", node).items():
            if key == "$ref" and isinstance(value, str) and not value.startswith("#"):
                yield where, value
            else:
                yield from _external_refs(value, f"{where}.{key}" if where else str(key))
    elif isinstance(node, list):
        for index, value in enumerate(cast("list[Any]", node)):  # type: ignore[redundant-cast]
            yield from _external_refs(value, f"{where}[{index}]")


# ---------------------------------------------------------------------------------------------
# Stage 1: the linter
# ---------------------------------------------------------------------------------------------


@dataclass(frozen=True, slots=True, order=True)
class Finding:
    """A lint result: a rule id, where it fired, and how severe it is."""

    rule: str
    where: str
    message: str = field(compare=False)
    level: Level = field(default=Level.ERR, compare=False)


type Rule = Callable[[Spec, int], Iterator[Finding]]


def _rule_dialect(spec: Spec, minor: int) -> Iterator[Finding]:
    if minor >= 2:
        return
    for template, raw in _obj(spec.get("paths")).items():
        item = _obj(raw)
        for key in ("query", "additionalOperations"):
            if key in item:
                msg = f"`{key}` is a Path Item field only from OAS 3.2 (3.1.x has no such field)"
                yield Finding("gov-dialect-field", f"paths.{template}.{key}", msg)


def _rule_path_templates(spec: Spec, _minor: int) -> Iterator[Finding]:
    seen: dict[str, str] = {}
    for template, raw in _obj(spec.get("paths")).items():
        key = _template_key(template)
        if key in seen:
            msg = f"{template} and {seen[key]} are identical once templated (OAS 4.8.2)"
            yield Finding("gov-path-template-collision", f"paths.{template}", msg)
        seen.setdefault(key, template)
        declared = {
            str(p.get("name"))
            for owner in (_obj(raw), *(_obj(raw.get(m)) for m in FIXED_METHODS if m in raw))
            for p in map(_obj, _seq(owner.get("parameters")))
            if p.get("in") == "path"
        }
        for name in re.findall(r"\{([^{}]*)\}", template):
            if name not in declared:
                msg = f"path template expression {{{name}}} has no `in: path` parameter"
                yield Finding("gov-path-parameter-undeclared", f"paths.{template}", msg)


def _rule_operation_ids(spec: Spec, minor: int) -> Iterator[Finding]:
    seen: dict[str, str] = {}
    sdk_names: dict[str, str] = {}
    for op in operations(spec, minor=minor):
        value = op.node.get("operationId")
        where = f"{op.pointer}.operationId"
        if not isinstance(value, str) or not value:
            yield Finding("gov-operation-id-missing", where, "operationId is required")
            continue
        if value in seen:
            yield Finding("gov-operation-id-duplicate", where, f"{value!r} also at {seen[value]}")
        seen.setdefault(value, op.pointer)
        if not CAMEL_CASE.match(value):
            yield Finding("gov-operation-id-style", where, f"{value!r} is not lowerCamelCase")
            continue
        method = snake(value)
        if method in sdk_names and sdk_names[method] != value:
            msg = f"{value!r} and {sdk_names[method]!r} both generate SDK method {method}()"
            yield Finding("gov-operation-id-sdk-collision", where, msg)
        sdk_names.setdefault(method, value)


def _rule_responses(spec: Spec, minor: int) -> Iterator[Finding]:
    for op in operations(spec, minor=minor):
        responses = _obj(op.node.get("responses"))
        if not any(
            str(code).upper() in ("2XX",) or str(code).startswith("2") for code in responses
        ):
            yield Finding("gov-success-response", op.pointer, "no 2xx response is declared")
        for code, raw in responses.items():
            code = str(code)
            if not (code[:1] in ("4", "5") or code == "default"):
                continue
            if PROBLEM_JSON not in _obj(_obj(raw).get("content")) and "$ref" not in _obj(raw):
                msg = f"{code} must offer {PROBLEM_JSON} (RFC 9457 Section 3)"
                yield Finding("gov-error-problem-json", f"{op.pointer}.responses.{code}", msg)


def _rule_security(spec: Spec, minor: int) -> Iterator[Finding]:
    top = _seq(spec.get("security"))
    for op in operations(spec, minor=minor):
        effective = _seq(op.node["security"]) if "security" in op.node else top
        if not any(_obj(alt) for alt in effective) and op.node.get("x-public") is not True:
            msg = "no security requirement applies; mark intentionally open operations `x-public`"
            yield Finding("gov-security-required", op.pointer, msg)


def _rule_deprecation(spec: Spec, minor: int) -> Iterator[Finding]:
    for op in operations(spec, minor=minor):
        if op.node.get("deprecated") is not True:
            continue
        for code, raw in _obj(op.node.get("responses")).items():
            if not str(code).startswith("2"):
                continue
            names = {str(h).lower() for h in _obj(_obj(raw).get("headers"))}
            for header, rfc in (("deprecation", "RFC 9745"), ("sunset", "RFC 8594")):
                if header not in names:
                    msg = f"deprecated operation must declare `{header.title()}` ({rfc})"
                    where = f"{op.pointer}.responses.{code}.headers.{header.title()}"
                    yield Finding("gov-deprecation-headers", where, msg, Level.WARN)


def _rule_external_refs(spec: Spec, _minor: int) -> Iterator[Finding]:
    for where, ref in _external_refs(spec):
        yield Finding("gov-external-ref", where, f"external $ref {ref!r} is refused, never fetched")


RULES: Final[tuple[Rule, ...]] = (
    _rule_dialect,
    _rule_path_templates,
    _rule_operation_ids,
    _rule_responses,
    _rule_security,
    _rule_deprecation,
    _rule_external_refs,
)


def lint(spec: Spec) -> list[Finding]:
    """Run every rule on one document; an unsupported ``openapi`` value short-circuits."""
    minor = minor_of(spec)
    if minor is None:
        msg = f"openapi {spec.get('openapi')!r} is not 3.1.x or 3.2.x"
        return [Finding("gov-version", "openapi", msg)]
    return sorted(finding for rule in RULES for finding in rule(spec, minor))


# ---------------------------------------------------------------------------------------------
# Stage 2a: wire rules the f08 differ does not have
# ---------------------------------------------------------------------------------------------

type Requirement = Mapping[str, frozenset[str]]


def _alternatives(spec: Spec, node: Mapping[str, Any]) -> list[Requirement]:
    """Effective Security Requirement alternatives; no requirement at all means open (``{}``)."""
    raw = _seq(node["security"]) if "security" in node else _seq(spec.get("security"))
    alts: list[Requirement] = [
        {str(k): frozenset(str(s) for s in _seq(v)) for k, v in _obj(alt).items()} for alt in raw
    ]
    return alts or [{}]


def _covers(new_alts: list[Requirement], old: Requirement) -> bool:
    """Some new alternative needs no scheme and no scope that ``old`` does not already present."""
    return any(all(s in old and scopes <= old[s] for s, scopes in new.items()) for new in new_alts)


def _style(param: Mapping[str, Any]) -> tuple[str, bool]:
    style = str(param.get("style") or DEFAULT_STYLE.get(str(param.get("in")), "form"))
    explode = param.get("explode")
    return style, explode if isinstance(explode, bool) else style in ("form", "cookie")


def _resolve_local(spec: Spec, node: object) -> Mapping[str, Any]:
    current = _obj(node)
    for _ in range(32):
        ref = current.get("$ref")
        if not isinstance(ref, str) or not ref.startswith("#/"):
            return current
        target: object = spec
        for token in ref[2:].split("/"):
            target = _obj(target).get(token.replace("~1", "/").replace("~0", "~"))
        current = _obj(target)
    return current


def _parameters(spec: Spec, op: Op) -> dict[tuple[str, str], Mapping[str, Any]]:
    merged: dict[tuple[str, str], Mapping[str, Any]] = {}
    for owner in (op.item, op.node):
        for raw in _seq(owner.get("parameters")):
            param = _resolve_local(spec, raw)
            merged[(str(param.get("in")), str(param.get("name")))] = param
    return merged


def wire_extras(base: Spec, revision: Spec) -> list[Change]:
    """Security tightened and parameter serialization changed, per surviving operation."""
    out: list[Change] = []
    old_minor, new_minor = minor_of(base) or 1, minor_of(revision) or 1
    old_ops = {(o.template, o.method): o for o in operations(base, minor=old_minor)}
    for new in operations(revision, minor=new_minor):
        old = old_ops.get((new.template, new.method))
        if old is None:
            continue
        new_alts = _alternatives(revision, new.node)
        if any(not _covers(new_alts, alt) for alt in _alternatives(base, old.node)):
            out.append(
                Change(
                    new.template,
                    new.method,
                    "operation-security-tightened",
                    (),
                    Direction.REQUEST,
                    Effect.NARROWS,
                )
            )
        old_params, new_params = _parameters(base, old), _parameters(revision, new)
        for key in sorted(old_params.keys() & new_params.keys()):
            if _style(old_params[key]) != _style(new_params[key]):
                label = f"{key[0]}:{key[1]}"
                rule = "request-parameter-serialization-changed"
                out.append(
                    Change(
                        new.template,
                        new.method,
                        rule,
                        (label,),
                        Direction.REQUEST,
                        Effect.INCOMPARABLE,
                    )
                )
    return out


# ---------------------------------------------------------------------------------------------
# Stage 2b: the typed SDK generator and its public-surface diff
# ---------------------------------------------------------------------------------------------


class SdkGenerationError(ValueError):
    """The document cannot be turned into safe Python source."""


@dataclass(frozen=True, slots=True)
class SdkParam:
    name: str
    required: bool


@dataclass(frozen=True, slots=True)
class SdkMethod:
    name: str
    params: tuple[SdkParam, ...]  # required first (positional), then optional (keyword-only)


_PRIMITIVES: Final = {"string": "str", "integer": "int", "number": "float", "boolean": "bool"}


def _ident(name: str, *, what: str) -> str:
    out = snake(name)
    if not out.isidentifier():
        raise SdkGenerationError(f"{what} {name!r} does not map to a Python identifier")
    return out


def _class_name(name: str) -> str:
    if not name.isidentifier() or keyword.iskeyword(name):
        raise SdkGenerationError(f"component schema name {name!r} is not a safe class name")
    return name


def _py_type(schema: Mapping[str, Any]) -> str:
    ref = schema.get("$ref")
    if isinstance(ref, str):
        return _class_name(ref.rsplit("/", 1)[-1])
    raw: object = schema.get("type")
    kinds = [str(k) for k in _seq(raw)] or ([str(raw)] if raw else [])
    nullable = "null" in kinds
    kinds = [k for k in kinds if k != "null"]
    enum = _seq(schema.get("enum"))
    if enum and all(isinstance(v, str) for v in enum):
        text = "Literal[" + ", ".join(repr(v) for v in enum) + "]"
    elif kinds == ["array"]:
        text = f"list[{_py_type(_obj(schema.get('items')))}]"
    elif len(kinds) == 1 and kinds[0] in _PRIMITIVES:
        text = _PRIMITIVES[kinds[0]]
    else:
        text = "dict[str, Any]" if kinds == ["object"] else "Any"
    return f"{text} | None" if nullable and text != "Any" else text


def _model(name: str, schema: Mapping[str, Any]) -> str:
    required = {str(r) for r in _seq(schema.get("required"))}
    fields = ", ".join(
        f"{key!r}: {'Required' if key in required else 'NotRequired'}[{_py_type(_obj(sub))}]"
        for key, sub in _obj(schema.get("properties")).items()
    )
    return f'{_class_name(name)} = TypedDict("{name}", {{{fields}}})'


def _json_schema(node: Mapping[str, Any]) -> Mapping[str, Any] | None:
    media = _obj(_obj(node.get("content")).get("application/json"))
    return _obj(media.get("schema")) if "schema" in media else None


def _method_parts(spec: Spec, op: Op) -> tuple[SdkMethod, str]:
    operation_id = op.node.get("operationId")
    if not isinstance(operation_id, str) or not CAMEL_CASE.match(operation_id):
        raise SdkGenerationError(f"{op.pointer} has no usable operationId")
    params: list[tuple[SdkParam, str]] = []  # the parameter and its signature fragment
    wire: dict[str, list[str]] = {}  # location -> "'wireName': identifier" pairs
    for (location, name), param in _parameters(spec, op).items():
        ident = _ident(name, what="parameter")
        is_required = location == "path" or param.get("required") is True
        hint = _py_type(_obj(param.get("schema")))
        params.append(
            (SdkParam(ident, is_required), hint if is_required else f"{hint} | None = None")
        )
        wire.setdefault(location, []).append(f"{name!r}: {ident}")
    body = _obj(op.node.get("requestBody"))
    body_schema = _json_schema(body)
    if body_schema is not None:
        is_required = body.get("required") is True
        hint = _py_type(body_schema)
        params.append(
            (SdkParam("body", is_required), hint if is_required else f"{hint} | None = None")
        )
    required = [(p, h) for p, h in params if p.required]
    optional = [(p, h) for p, h in params if not p.required]
    ret = "None"
    for code, raw in _obj(op.node.get("responses")).items():
        found = _json_schema(_obj(raw))
        if str(code).startswith("2") and found is not None:
            ret = _py_type(found)
            break
    parts = ["self", *(f"{p.name}: {h}" for p, h in required)]
    if optional:
        parts += ["*", *(f"{p.name}: {h}" for p, h in optional)]
    name = _ident(operation_id, what="operationId")
    sent = [f"{loc}={{{', '.join(pairs)}}}" for loc, pairs in wire.items()]
    sent += ["body=body"] if body_schema is not None else []
    call = ", ".join([repr(op.method.upper()), repr(op.template), *sent])
    source = (
        f"    def {name}({', '.join(parts)}) -> {ret}:\n"
        f"        return cast({ret!r}, self._send({call}))\n"
    )
    return SdkMethod(name, tuple(p for p, _ in (*required, *optional))), source


def _all_methods(spec: Spec) -> list[tuple[SdkMethod, str]]:
    minor = minor_of(spec)
    if minor is None:
        raise SdkGenerationError("unsupported openapi version")
    return [_method_parts(spec, op) for op in operations(spec, minor=minor)]


def sdk_surface(spec: Spec) -> dict[str, SdkMethod]:
    """The public method surface a generated client would expose, keyed by method name."""
    return {method.name: method for method, _ in _all_methods(spec)}


def generate_sdk(spec: Spec) -> str:
    """Python source for a typed client; every name that reaches source is vetted or ``repr``-ed."""
    schemas = _obj(_obj(spec.get("components")).get("schemas"))
    models = [_model(name, _obj(schema)) for name, schema in schemas.items()]
    methods = "\n".join(source for _, source in _all_methods(spec))
    header = (
        "from __future__ import annotations\n"
        "from collections.abc import Callable\n"
        "from typing import Any, Literal, NotRequired, Required, TypedDict, cast\n\n"
    )
    client = (
        "\n\nclass Client:\n"
        "    # send(method, template, /, *, path=, query=, header=, cookie=, body=)\n"
        "    def __init__(self, send: Callable[..., object]) -> None:\n"
        "        self._send = send\n\n" + methods
    )
    return header + "\n".join(models) + client


def sdk_breaks(base: Spec, revision: Spec) -> list[Change]:
    """Source-incompatible SDK changes: a removed method, a removed or new-required parameter."""
    old, new = sdk_surface(base), sdk_surface(revision)
    out: list[Change] = []

    def add(rule: str, *args: str) -> None:
        out.append(Change("sdk", "-", rule, args, Direction.NONE, Effect.VIOLATION))

    for name, old_method in sorted(old.items()):
        new_method = new.get(name)
        if new_method is None:
            add("sdk-method-removed", name)
            continue
        old_by = {p.name: p for p in old_method.params}
        new_by = {p.name: p for p in new_method.params}
        for pname in sorted(old_by.keys() - new_by.keys()):
            add("sdk-parameter-removed", name, pname)
        for pname in sorted(new_by.keys() - old_by.keys()):
            if new_by[pname].required:
                add("sdk-required-parameter-added", name, pname)
        for pname in sorted(old_by.keys() & new_by.keys()):
            if new_by[pname].required and not old_by[pname].required:
                add("sdk-parameter-became-required", name, pname)
    return out


# ---------------------------------------------------------------------------------------------
# Stage 3: the verdict
# ---------------------------------------------------------------------------------------------


@dataclass(frozen=True, slots=True)
class Waiver:
    """Accept one known breaking change until ``expires``; a waiver never outlives its date."""

    fingerprint: str
    expires: date
    reason: str


@dataclass(frozen=True, slots=True)
class Verdict:
    findings: tuple[Finding, ...]
    blocking: tuple[Change, ...]
    waived: tuple[Change, ...]
    stale_waivers: tuple[Waiver, ...]
    refused: str | None = None

    @property
    def exit_code(self) -> int:
        """0 pass, 1 policy violation, 2 the pipeline could not analyse the input."""
        if self.refused is not None:
            return 2
        failing = any(f.level >= Level.ERR for f in self.findings)
        return int(failing or bool(self.blocking) or bool(self.stale_waivers))


def classify(base: Spec, revision: Spec, *, today: date) -> list[Change]:
    """Every wire, semantic, and SDK change that can break a consumer, base to revision."""
    changes = [
        *diff_specs(base, revision, today=today),
        *wire_extras(base, revision),
        *sdk_breaks(base, revision),
    ]
    return sorted(changes)


def evaluate(
    base: Spec, revision: Spec, *, today: date, waivers: tuple[Waiver, ...] = ()
) -> Verdict:
    """Lint the revision, classify the change, and apply waivers. Order is fail-closed."""
    findings = tuple(lint(revision))
    if any(f.rule == "gov-external-ref" or f.rule == "gov-version" for f in findings):
        return Verdict(findings, (), (), (), refused="refusing to analyse the revision")
    try:
        changes = classify(base, revision, today=today)
    except ExternalRefError as exc:
        return Verdict(findings, (), (), (), refused=f"external $ref {exc} in the base")
    live = {w.fingerprint: w for w in waivers if w.expires >= today and w.reason.strip()}
    breaking = [c for c in changes if c.level >= Level.ERR]
    blocking = tuple(c for c in breaking if c.fingerprint not in live)
    waived = tuple(c for c in breaking if c.fingerprint in live)
    stale = tuple(
        w
        for w in waivers
        if w.expires < today
        or not w.reason.strip()
        or w.fingerprint not in {c.fingerprint for c in changes}
    )
    return Verdict(findings, blocking, waived, stale)


# ---------------------------------------------------------------------------------------------
# Stage 4: the stateful fuzzing gate against an in-process implementation of the contract
# ---------------------------------------------------------------------------------------------

_PROBLEM: Final = {
    "type": "object",
    "required": ["title", "status"],
    "properties": {"title": {"type": "string"}, "status": {"type": "integer"}},
}
_ORDER_ID: Final = {"name": "orderId", "in": "path", "required": True, "schema": {"type": "string"}}


def _problem(code: str) -> dict[str, Any]:
    return {
        "description": f"problem {code}",
        "content": {PROBLEM_JSON: {"schema": {"$ref": "#/components/schemas/Problem"}}},
    }


ORDERS_SPEC: Final[dict[str, Any]] = {
    "openapi": "3.1.2",
    "info": {"title": "Orders", "version": "1.0.0"},
    "paths": {
        "/orders": {
            "post": {
                "operationId": "createOrder",
                "x-public": True,
                "requestBody": {
                    "required": True,
                    "content": {
                        "application/json": {"schema": {"$ref": "#/components/schemas/NewOrder"}}
                    },
                },
                "responses": {
                    "201": {
                        "description": "created",
                        "content": {
                            "application/json": {"schema": {"$ref": "#/components/schemas/Order"}}
                        },
                        "links": {
                            "GetOrder": {
                                "operationId": "getOrder",
                                "parameters": {"orderId": "$response.body#/id"},
                            },
                            "DeleteOrder": {
                                "operationId": "deleteOrder",
                                "parameters": {"orderId": "$response.body#/id"},
                            },
                        },
                    },
                    "422": _problem("422"),
                    "default": _problem("default"),
                },
            }
        },
        "/orders/{orderId}": {
            "get": {
                "operationId": "getOrder",
                "x-public": True,
                "parameters": [_ORDER_ID],
                "responses": {
                    "200": {
                        "description": "the order",
                        "content": {
                            "application/json": {"schema": {"$ref": "#/components/schemas/Order"}}
                        },
                    },
                    "404": _problem("404"),
                    "default": _problem("default"),
                },
            },
            "delete": {
                "operationId": "deleteOrder",
                "x-public": True,
                "parameters": [_ORDER_ID],
                "responses": {
                    "204": {"description": "deleted"},
                    "404": _problem("404"),
                    "default": _problem("default"),
                },
            },
        },
    },
    "components": {
        "schemas": {
            "Problem": _PROBLEM,
            "NewOrder": {
                "type": "object",
                "required": ["sku", "quantity"],
                "additionalProperties": False,
                "properties": {
                    "sku": {
                        "type": "string",
                        "minLength": 1,
                        "maxLength": 12,
                        "pattern": "^[a-z]+$",
                    },
                    "quantity": {"type": "integer", "minimum": 1, "maximum": 99},
                },
            },
            "Order": {
                "type": "object",
                "required": ["id", "sku", "quantity", "status"],
                "properties": {
                    "id": {"type": "string"},
                    "sku": {"type": "string"},
                    "quantity": {"type": "integer"},
                    "status": {"enum": ["open", "shipped"]},
                },
            },
        },
    },
}


class Defect(StrEnum):
    """A deliberate implementation bug, each one only a particular check can see."""

    NONE = "none"
    RESPONSE_DRIFT = "response-drift"  # a response omits the required `status` member
    USE_AFTER_DELETE = "use-after-delete"  # DELETE answers 204 but the order stays readable
    SERVER_ERROR = "server-error"  # the largest quantity answers 500 instead of an order


def build_orders_app(defect: Defect = Defect.NONE) -> ASGIApp:
    """An in-memory Orders service that implements ``ORDERS_SPEC``, with at most one defect."""
    store: dict[str, dict[str, Any]] = {}
    counter = {"n": 0}

    def problem(status: int, title: str) -> Response:
        body = {"title": title, "status": status}
        return JSONResponse(body, status, media_type=PROBLEM_JSON)

    async def create(request: Request) -> Response:
        payload = cast("dict[str, Any]", await request.json())
        if defect is Defect.SERVER_ERROR and payload.get("quantity") == 99:
            return problem(500, "boom")
        counter["n"] += 1
        order = {
            "id": f"o{counter['n']}",
            "sku": payload["sku"],
            "quantity": payload["quantity"],
            "status": "open",
        }
        store[order["id"]] = order
        shown = {
            k: v
            for k, v in order.items()
            if not (defect is Defect.RESPONSE_DRIFT and k == "status")
        }
        return JSONResponse(shown, 201)

    async def read(request: Request) -> Response:
        order = store.get(request.path_params["orderId"])
        return JSONResponse(order) if order else problem(404, "not found")

    async def delete(request: Request) -> Response:
        key = request.path_params["orderId"]
        if key not in store:
            return problem(404, "not found")
        if defect is not Defect.USE_AFTER_DELETE:
            del store[key]
        return Response(status_code=204)

    return Starlette(
        routes=[
            Route("/orders", create, methods=["POST"]),
            Route("/orders/{orderId}", read, methods=["GET"]),
            Route("/orders/{orderId}", delete, methods=["DELETE"]),
        ]
    )


@dataclass(frozen=True, slots=True)
class FuzzFinding:
    phase: str
    operation: str
    check: str


def run_fuzz_gate(
    app: ASGIApp, spec: Spec, *, phases: tuple[str, ...], max_examples: int = 25, seed: int = 7
) -> list[FuzzFinding]:
    """Run the Schemathesis engine on ``spec`` against ``app`` and return every failed check."""
    every = ("examples", "coverage", "fuzzing", "stateful")
    config = schemathesis.Config.from_dict(  # pyright: ignore[reportUnknownMemberType]
        {
            "seed": seed,
            "cache": {"enabled": False},
            "generation": {
                "mode": "positive",
                "deterministic": True,
                "database": "none",
                "max-examples": max_examples,
            },
            "phases": {name: {"enabled": name in phases} for name in every},
        }
    )
    schema = schemathesis.openapi.from_dict(dict(spec), config=config)
    schema.app = app
    found: set[FuzzFinding] = set()
    for event in from_schema(schema).execute():
        if isinstance(event, events.FatalError):
            raise RuntimeError(f"Schemathesis engine failed: {event.exception!r}")
        if not isinstance(event, events.ScenarioFinished):
            continue
        for nodes in event.recorder.checks.values():
            for node in nodes:
                if node.failure_info is not None:
                    found.add(FuzzFinding(str(event.phase), str(event.label), node.name))
    return sorted(found, key=lambda f: (f.operation, f.phase, f.check))


__all__ = [
    "DIFF_METHODS",
    "ORDERS_SPEC",
    "Defect",
    "Finding",
    "FuzzFinding",
    "SdkGenerationError",
    "Verdict",
    "Waiver",
    "build_orders_app",
    "classify",
    "evaluate",
    "generate_sdk",
    "lint",
    "run_fuzz_gate",
    "sdk_breaks",
    "sdk_surface",
    "wire_extras",
]
