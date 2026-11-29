"""Baseline suppression ratchets, severity tiers, and zero-regression CI gates for API linting.

Provides RFC 6901-compliant canonical path fingerprinting, three-tier rule categorization,
and monotonic downward ratchet mechanics across OpenAPI and Protobuf contracts.
"""

from __future__ import annotations

import hashlib
import json
import re
from collections.abc import Mapping, Sequence
from dataclasses import asdict, dataclass, field
from enum import IntEnum, StrEnum
from typing import Any, cast


class Severity(IntEnum):
    """Spectral / Vacuum diagnostic severity levels where 0 is most critical."""

    ERROR = 0
    WARN = 1
    INFO = 2
    HINT = 3


class SeverityTier(StrEnum):
    """Governance severity tiers dictating suppression admissibility and gating policy."""

    TIER_1_CRITICAL = "tier1_critical"  # Spec invalidity, compile errors; unsuppressible
    TIER_2_GOVERNANCE = "tier2_governance"  # Naming, error schemas; suppressible via ratchet
    TIER_3_ADVISORY = "tier3_advisory"  # Docs, descriptions, style hints; non-blocking advisory


class RatchetMode(StrEnum):
    """Ratchet execution mode in CI/CD pipelines."""

    CHECK = "check"  # Fails on new violations or unsuppressible Tier 1 errors
    STRICT_RATCHET = "strict_ratchet"  # Fails on new violations AND on stale baseline entries
    AUTO_UPDATE = "auto_update"  # Fails on new violations; prunes resolved violations in place
    GENERATE = "generate"  # Snapshots all current suppressible violations into a fresh baseline


@dataclass(frozen=True, slots=True)
class LintViolation:
    """A single diagnostic finding emitted by an OpenAPI or Protobuf linter."""

    rule_id: str
    path: str  # RFC 6901 JSON Pointer (e.g. #/paths/~1orders~1{id}/get) or Proto symbol
    message: str
    severity: Severity
    tier: SeverityTier
    fingerprint: str


@dataclass(frozen=True, slots=True)
class BaselineEntry:
    """A recorded legacy violation suppressed by the baseline."""

    rule_id: str
    path: str
    fingerprint: str
    first_observed: str
    expires_at: str | None = None


@dataclass(slots=True)
class BaselineManifest:
    """Committed repository baseline tracking suppressed legacy debt."""

    version: int = 1
    generated_at: str = "2026-11-26T00:00:00Z"
    total_suppressed: int = 0
    entries: dict[str, BaselineEntry] = field(default_factory=dict[str, BaselineEntry])


@dataclass(frozen=True, slots=True)
class RatchetResult:
    """Outcome of a baseline-gated lint execution run."""

    passed: bool
    exit_code: int
    new_violations: list[LintViolation]
    suppressed_violations: list[LintViolation]
    resolved_entries: list[BaselineEntry]
    unsuppressible_violations: list[LintViolation]
    updated_manifest: BaselineManifest | None = None


def escape_json_pointer_token(token: str | int) -> str:
    """Escape an RFC 6901 JSON Pointer reference token (~ to ~0, / to ~1)."""
    s = str(token)
    return s.replace("~", "~0").replace("/", "~1")


def canonical_json_pointer(tokens: tuple[str | int, ...]) -> str:
    """Construct an RFC 6901 URI fragment JSON Pointer from path tokens."""
    if not tokens:
        return "#"
    escaped = [escape_json_pointer_token(t) for t in tokens]
    return "#/" + "/".join(escaped)


def compute_fingerprint(rule_id: str, path: str) -> str:
    """Compute a deterministic, location-independent fingerprint for a violation.

    Uses SHA-256 over rule_id and canonical path, truncated to 16 hex characters.
    """
    normalized_path = path.strip()
    payload = f"{rule_id}:{normalized_path}".encode()
    return hashlib.sha256(payload).hexdigest()[:16]


def create_violation(
    rule_id: str,
    path: str,
    message: str,
    severity: Severity,
    tier: SeverityTier,
) -> LintViolation:
    """Create a LintViolation with its computed fingerprint."""
    fp = compute_fingerprint(rule_id, path)
    return LintViolation(
        rule_id=rule_id,
        path=path,
        message=message,
        severity=severity,
        tier=tier,
        fingerprint=fp,
    )


def load_baseline(raw_json: str) -> BaselineManifest:
    """Parse a JSON string into a BaselineManifest."""
    data = cast("dict[str, Any]", json.loads(raw_json))
    version = int(data.get("version", 1))
    generated_at = str(data.get("generated_at", ""))
    raw_entries = cast("dict[str, Any]", data.get("entries", {}))
    entries: dict[str, BaselineEntry] = {}

    for fp_key, item in raw_entries.items():
        if isinstance(item, dict):
            item_dict = cast("dict[str, Any]", item)
            exp = item_dict.get("expires_at")
            expires_at = str(exp) if exp is not None else None
            entries[str(fp_key)] = BaselineEntry(
                rule_id=str(item_dict.get("rule_id", "")),
                path=str(item_dict.get("path", "")),
                fingerprint=str(fp_key),
                first_observed=str(item_dict.get("first_observed", "")),
                expires_at=expires_at,
            )
    return BaselineManifest(
        version=version,
        generated_at=generated_at,
        total_suppressed=len(entries),
        entries=entries,
    )


def dump_baseline(manifest: BaselineManifest) -> str:
    """Serialize a BaselineManifest to formatted, deterministic JSON."""
    raw_entries: dict[str, dict[str, Any]] = {}
    for fp in sorted(manifest.entries.keys()):
        entry = manifest.entries[fp]
        d = asdict(entry)
        del d["fingerprint"]
        raw_entries[fp] = d

    payload = {
        "version": manifest.version,
        "generated_at": manifest.generated_at,
        "total_suppressed": len(manifest.entries),
        "entries": raw_entries,
    }
    return json.dumps(payload, indent=2, sort_keys=True) + "\n"


def evaluate_ratchet(
    current_violations: list[LintViolation],
    baseline: BaselineManifest | None,
    mode: RatchetMode,
    *,
    current_time: str = "2026-11-26T12:00:00Z",
    fail_on_advisory: bool = False,
) -> RatchetResult:
    """Evaluate current lint violations against baseline under the specified ratchet mode."""
    unsuppressible: list[LintViolation] = []
    suppressible: list[LintViolation] = []
    advisory: list[LintViolation] = []

    for v in current_violations:
        if v.tier == SeverityTier.TIER_1_CRITICAL:
            unsuppressible.append(v)
        elif v.tier == SeverityTier.TIER_2_GOVERNANCE:
            suppressible.append(v)
        else:
            advisory.append(v)

    if mode == RatchetMode.GENERATE:
        new_entries: dict[str, BaselineEntry] = {}
        for v in suppressible:
            new_entries[v.fingerprint] = BaselineEntry(
                rule_id=v.rule_id,
                path=v.path,
                fingerprint=v.fingerprint,
                first_observed=current_time,
                expires_at=None,
            )
        manifest = BaselineManifest(
            version=1,
            generated_at=current_time,
            total_suppressed=len(new_entries),
            entries=new_entries,
        )
        passed = len(unsuppressible) == 0
        exit_code = 0 if passed else 1
        return RatchetResult(
            passed=passed,
            exit_code=exit_code,
            new_violations=[],
            suppressed_violations=suppressible if passed else [],
            resolved_entries=[],
            unsuppressible_violations=unsuppressible,
            updated_manifest=manifest,
        )

    base = baseline or BaselineManifest()
    suppressed: list[LintViolation] = []
    new_violations: list[LintViolation] = []
    seen_fps: set[str] = set()

    for v in suppressible:
        seen_fps.add(v.fingerprint)
        entry = base.entries.get(v.fingerprint)
        if entry is not None:
            if entry.expires_at and entry.expires_at <= current_time:
                new_violations.append(v)
            else:
                suppressed.append(v)
        else:
            new_violations.append(v)

    resolved: list[BaselineEntry] = []
    for fp, entry in base.entries.items():
        if fp not in seen_fps:
            resolved.append(entry)

    sorted_resolved = sorted(resolved, key=lambda e: (e.rule_id, e.path))

    updated_manifest: BaselineManifest | None = None
    if mode == RatchetMode.AUTO_UPDATE:
        remaining_entries = {fp: e for fp, e in base.entries.items() if fp in seen_fps}
        updated_manifest = BaselineManifest(
            version=base.version,
            generated_at=current_time,
            total_suppressed=len(remaining_entries),
            entries=remaining_entries,
        )

    has_unsuppressible = len(unsuppressible) > 0
    has_new = len(new_violations) > 0
    has_advisory_fail = fail_on_advisory and len(advisory) > 0
    has_stale_baseline = (mode == RatchetMode.STRICT_RATCHET) and len(sorted_resolved) > 0

    failed = has_unsuppressible or has_new or has_advisory_fail or has_stale_baseline
    exit_code = 1 if failed else 0

    return RatchetResult(
        passed=not failed,
        exit_code=exit_code,
        new_violations=new_violations,
        suppressed_violations=suppressed,
        resolved_entries=sorted_resolved,
        unsuppressible_violations=unsuppressible,
        updated_manifest=updated_manifest,
    )


# Reference rule evaluators demonstrating Tier 1, 2, and 3 classifications.

KEBAB_CASE = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")
SNAKE_CASE = re.compile(r"^[a-z0-9]+(_[a-z0-9]+)*$")
OPENAPI_VERSION = re.compile(r"3\.([0-2])\.\d+")

# Protobuf field numbers: 1 to 2^29 - 1, excluding 19000-19999 (reserved for the implementation).
PROTO_MAX_FIELD_NUMBER = 536_870_911
PROTO_RESERVED_FIELD_NUMBERS = range(19_000, 20_000)


def lint_openapi_contract(spec: Mapping[str, Any]) -> list[LintViolation]:
    """Scan an OpenAPI 3.x document and return classified violations."""
    violations: list[LintViolation] = []

    # Tier 1: Spec validity check (3.0.x, 3.1.x, or 3.2.x; "3.10.0" is not 3.1)
    openapi_version = str(spec.get("openapi", ""))
    version_match = OPENAPI_VERSION.fullmatch(openapi_version)
    if version_match is None:
        violations.append(
            create_violation(
                rule_id="oas-spec-version-valid",
                path="#/openapi",
                message="Spec must declare a supported OpenAPI 3.0, 3.1, or 3.2 version header",
                severity=Severity.ERROR,
                tier=SeverityTier.TIER_1_CRITICAL,
            )
        )

    # Tier 1: OAS 3.0 requires `paths`; OAS 3.1 and 3.2 require at least one of
    # `paths`, `components`, or `webhooks`.
    paths_raw = spec.get("paths")
    if not isinstance(paths_raw, Mapping):
        minor = version_match.group(1) if version_match is not None else "0"
        has_alternative = any(isinstance(spec.get(k), Mapping) for k in ("components", "webhooks"))
        if minor == "0" or not has_alternative:
            violations.append(
                create_violation(
                    rule_id="oas-paths-object-required",
                    path="#/paths",
                    message=(
                        "OAS 3.0 requires a root 'paths' object; OAS 3.1 and 3.2 require "
                        "at least one of 'paths', 'components', or 'webhooks'"
                    ),
                    severity=Severity.ERROR,
                    tier=SeverityTier.TIER_1_CRITICAL,
                )
            )
        return sorted(violations, key=lambda v: (v.tier.value, v.path, v.rule_id))

    paths = cast("Mapping[str, Any]", paths_raw)
    seen_op_ids: dict[str, str] = {}

    for template, item in paths.items():
        if not isinstance(item, Mapping):
            continue
        path_item = cast("Mapping[str, Any]", item)

        # Tier 2: Path segment naming rule (must be kebab-case)
        segments = [
            s for s in template.split("/") if s and not (s.startswith("{") and s.endswith("}"))
        ]
        for seg in segments:
            if not KEBAB_CASE.match(seg):
                ptr = canonical_json_pointer(("paths", template))
                violations.append(
                    create_violation(
                        rule_id="acme-path-kebab-case",
                        path=ptr,
                        message=f"Path segment '{seg}' in '{template}' must be kebab-case",
                        severity=Severity.ERROR,
                        tier=SeverityTier.TIER_2_GOVERNANCE,
                    )
                )

        methods = ("get", "put", "post", "delete", "patch", "options", "head")
        for method in methods:
            op = path_item.get(method)
            if not isinstance(op, Mapping):
                continue
            op_dict = cast("Mapping[str, Any]", op)
            op_ptr = canonical_json_pointer(("paths", template, method))

            # Tier 2: operationId presence & uniqueness
            op_id = op_dict.get("operationId")
            if not op_id or not isinstance(op_id, str) or not op_id.strip():
                violations.append(
                    create_violation(
                        rule_id="acme-operation-id-required",
                        path=f"{op_ptr}/operationId",
                        message=f"Operation '{method.upper()} {template}' requires operationId",
                        severity=Severity.ERROR,
                        tier=SeverityTier.TIER_2_GOVERNANCE,
                    )
                )
            else:
                op_id_str = op_id.strip()
                if op_id_str in seen_op_ids:
                    first = seen_op_ids[op_id_str]
                    violations.append(
                        create_violation(
                            rule_id="acme-operation-id-unique",
                            path=f"{op_ptr}/operationId",
                            message=(
                                f"Duplicate operationId '{op_id_str}' already defined at {first}"
                            ),
                            severity=Severity.ERROR,
                            tier=SeverityTier.TIER_2_GOVERNANCE,
                        )
                    )
                else:
                    seen_op_ids[op_id_str] = op_ptr

            # Tier 2: RFC 9457 Problem Details error responses (4xx/5xx)
            responses = cast("Mapping[str, Any]", op_dict.get("responses") or {})
            for code, resp_node in responses.items():
                is_err = str(code).startswith(("4", "5")) or code == "default"
                if is_err and isinstance(resp_node, Mapping):
                    resp_map = cast("Mapping[str, Any]", resp_node)
                    content = cast("Mapping[str, Any]", resp_map.get("content") or {})
                    if "application/problem+json" not in content:
                        resp_ptr = f"{op_ptr}/responses/{code}"
                        violations.append(
                            create_violation(
                                rule_id="acme-error-problem-json",
                                path=resp_ptr,
                                message=f"Response {code} must offer application/problem+json",
                                severity=Severity.ERROR,
                                tier=SeverityTier.TIER_2_GOVERNANCE,
                            )
                        )

            # Tier 2: Collection GET pagination
            if method == "get" and not template.endswith("}"):
                params_list = cast("list[Any]", op_dict.get("parameters") or [])
                query_params: set[str] = set()
                for p in params_list:
                    if isinstance(p, Mapping):
                        p_map = cast("Mapping[str, Any]", p)
                        if p_map.get("in") == "query":
                            query_params.add(str(p_map.get("name")))
                for req_p in ("limit", "cursor"):
                    if req_p not in query_params:
                        violations.append(
                            create_violation(
                                rule_id="acme-collection-pagination",
                                path=op_ptr,
                                message=(
                                    f"Collection GET '{template}' must declare query parameter "
                                    f"'{req_p}'"
                                ),
                                severity=Severity.WARN,
                                tier=SeverityTier.TIER_2_GOVERNANCE,
                            )
                        )

            # Tier 3: Advisory documentation (summary/description)
            if not op_dict.get("description"):
                violations.append(
                    create_violation(
                        rule_id="acme-operation-description",
                        path=f"{op_ptr}/description",
                        message=(f"Operation '{method.upper()} {template}' is missing description"),
                        severity=Severity.INFO,
                        tier=SeverityTier.TIER_3_ADVISORY,
                    )
                )

    return sorted(violations, key=lambda v: (v.tier.value, v.path, v.rule_id))


def lint_protobuf_schema(symbols: Sequence[Mapping[str, Any]]) -> list[LintViolation]:
    """Scan simulated Protobuf descriptors and return classified violations."""
    violations: list[LintViolation] = []

    for sym in symbols:
        kind = str(sym.get("kind", ""))
        name = str(sym.get("name", ""))
        package = str(sym.get("package", ""))
        sym_path = f"{package}.{name}" if package else name

        # Tier 1: Protobuf syntax/compilation validity
        if not name or " " in name:
            violations.append(
                create_violation(
                    rule_id="PROTO_COMPILER_SYNTAX",
                    path=sym_path,
                    message=f"Invalid protobuf symbol name '{name}'",
                    severity=Severity.ERROR,
                    tier=SeverityTier.TIER_1_CRITICAL,
                )
            )
            continue

        if kind == "message":
            fields = cast("list[Mapping[str, Any]]", sym.get("fields") or [])
            seen_numbers: set[int] = set()
            for f_info in fields:
                f_name = str(f_info.get("name", ""))
                f_num = int(f_info.get("number", 0))
                f_ptr = f"{sym_path}.{f_name}"

                # Tier 1: Field numbers must be in 1..2^29-1, outside 19000-19999, and unique
                if (
                    f_num <= 0
                    or f_num > PROTO_MAX_FIELD_NUMBER
                    or f_num in PROTO_RESERVED_FIELD_NUMBERS
                    or f_num in seen_numbers
                ):
                    violations.append(
                        create_violation(
                            rule_id="PROTO_FIELD_TAG_INVALID",
                            path=f_ptr,
                            message=f"Field tag {f_num} on '{f_name}' is invalid or duplicated",
                            severity=Severity.ERROR,
                            tier=SeverityTier.TIER_1_CRITICAL,
                        )
                    )
                seen_numbers.add(f_num)

                # Tier 2: Field naming must be lower_snake_case
                if not SNAKE_CASE.match(f_name):
                    violations.append(
                        create_violation(
                            rule_id="FIELD_LOWER_SNAKE_CASE",
                            path=f_ptr,
                            message=(
                                f"Field '{f_name}' on message '{name}' must be lower_snake_case"
                            ),
                            severity=Severity.ERROR,
                            tier=SeverityTier.TIER_2_GOVERNANCE,
                        )
                    )

        elif kind == "service":
            rpcs = cast("list[Mapping[str, Any]]", sym.get("rpcs") or [])
            for rpc in rpcs:
                rpc_name = str(rpc.get("name", ""))
                req = str(rpc.get("request_type", ""))
                resp = str(rpc.get("response_type", ""))
                rpc_ptr = f"{sym_path}.{rpc_name}"

                # Tier 2: Buf STANDARD rules RPC_REQUEST_STANDARD_NAME / RPC_RESPONSE_STANDARD_NAME
                # (simplified: Buf also accepts ServiceNameRPCNameRequest/Response).
                expected_req = f"{rpc_name}Request"
                expected_resp = f"{rpc_name}Response"
                if req != expected_req:
                    violations.append(
                        create_violation(
                            rule_id="RPC_REQUEST_STANDARD_NAME",
                            path=rpc_ptr,
                            message=(
                                f"RPC '{rpc_name}' request type '{req}' should be '{expected_req}'"
                            ),
                            severity=Severity.WARN,
                            tier=SeverityTier.TIER_2_GOVERNANCE,
                        )
                    )
                if resp != expected_resp:
                    violations.append(
                        create_violation(
                            rule_id="RPC_RESPONSE_STANDARD_NAME",
                            path=rpc_ptr,
                            message=(
                                f"RPC '{rpc_name}' response '{resp}' should be '{expected_resp}'"
                            ),
                            severity=Severity.WARN,
                            tier=SeverityTier.TIER_2_GOVERNANCE,
                        )
                    )

    return sorted(violations, key=lambda v: (v.tier.value, v.path, v.rule_id))
