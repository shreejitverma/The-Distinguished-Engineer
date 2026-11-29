"""Organizational API estate inventory cataloging and gateway traffic reconciliation engine.

Implements RFC 9727 api-catalog aggregation, OpenAPI 3.1 route pattern trie compilation,
Envoy/gateway access log path normalization, high-cardinality parameter collapse,
and deterministic classification of active documented, shadow, zombie, and method-drift endpoints.
"""

from __future__ import annotations

import json
import re
import string
from dataclasses import dataclass, field
from enum import StrEnum
from typing import Any, cast

# RFC 9727 Profile URI registered with IANA
RFC_9727_PROFILE_URI = "https://www.rfc-editor.org/info/rfc9727"
RFC_9727_WELL_KNOWN_PATH = "/.well-known/api-catalog"
LINKSET_JSON_MEDIA_TYPE = "application/linkset+json"

# Standard HTTP methods to evaluate
STANDARD_HTTP_METHODS = frozenset({"GET", "POST", "PUT", "DELETE", "PATCH", "HEAD", "OPTIONS"})

# Common regex patterns for high-cardinality parameter collapse
UUID_REGEX = re.compile(
    r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"
)
INTEGER_ID_REGEX = re.compile(r"^\d+$")
HEX_ID_REGEX = re.compile(r"^[0-9a-fA-F]{24,64}$")
TOKEN_REGEX = re.compile(r"^[A-Za-z0-9_-]{32,}$")

# Path normalization helpers (RFC 3986 Sections 2.3, 6.2.2.1, 6.2.2.2)
_PERCENT_TRIPLET_REGEX = re.compile(r"%([0-9A-Fa-f]{2})")
_UNRESERVED_CHARS = frozenset(string.ascii_letters + string.digits + "-._~")
_SLASH_RUN_REGEX = re.compile(r"/{2,}")

# Sensitive path keywords indicating heightened risk for shadow routes
SENSITIVE_PATH_KEYWORDS = frozenset(
    {
        "admin",
        "debug",
        "internal",
        "secret",
        "token",
        "auth",
        "impersonate",
        "export",
        "dump",
        "private",
        "v0",
        "test",
        "staging",
        "shadow",
    }
)


def _as_dict(value: Any) -> dict[str, Any]:
    """Re-type a value known to be a JSON object."""
    return cast("dict[str, Any]", value)


def _as_list(value: Any) -> list[Any]:
    """Re-type a value known to be a JSON array."""
    return cast("list[Any]", value)


def _empty_catalog_links() -> list[CatalogLink]:
    return []


def _empty_anchors() -> list[CatalogAnchorEntry]:
    return []


def _empty_str_dict() -> dict[str, str]:
    return {}


def _empty_int_dict() -> dict[int, int]:
    return {}


def _empty_str_set() -> set[str]:
    return set()


def _empty_str_list() -> list[str]:
    return []


def _empty_endpoints_list() -> list[ReconciledEndpoint]:
    return []


class EndpointState(StrEnum):
    """Classification states for endpoints during reconciliation."""

    ACTIVE_DOCUMENTED = "active_documented"
    SHADOW_ENDPOINT = "shadow_endpoint"
    ZOMBIE_ENDPOINT = "zombie_endpoint"
    METHOD_DRIFT = "method_drift"
    DEPRECATED_ACTIVE = "deprecated_active"


class MatchStatus(StrEnum):
    """Result status of matching an incoming path against registered routes."""

    MATCHED = "matched"
    METHOD_NOT_ALLOWED = "method_not_allowed"
    NOT_FOUND = "not_found"


@dataclass(frozen=True, slots=True)
class CatalogLink:
    """Link entry inside an RFC 9264 / RFC 9727 linkset."""

    href: str
    rel: str
    type: str | None = None
    title: str | None = None
    profile: str | None = None


@dataclass(frozen=True, slots=True)
class CatalogAnchorEntry:
    """Context anchor entry within an RFC 9727 catalog document."""

    anchor: str
    service_desc: list[CatalogLink] = field(default_factory=_empty_catalog_links)
    service_doc: list[CatalogLink] = field(default_factory=_empty_catalog_links)
    service_meta: list[CatalogLink] = field(default_factory=_empty_catalog_links)
    status: list[CatalogLink] = field(default_factory=_empty_catalog_links)
    items: list[CatalogLink] = field(default_factory=_empty_catalog_links)
    child_catalogs: list[CatalogLink] = field(default_factory=_empty_catalog_links)


@dataclass(frozen=True, slots=True)
class ApiCatalogDocument:
    """Parsed representation of an RFC 9727 api-catalog document."""

    anchors: list[CatalogAnchorEntry] = field(default_factory=_empty_anchors)

    @property
    def all_service_descriptions(self) -> list[CatalogLink]:
        """Collect all service-desc links across all anchors."""
        links: list[CatalogLink] = []
        for a in self.anchors:
            links.extend(a.service_desc)
        return links

    @property
    def all_child_catalogs(self) -> list[CatalogLink]:
        """Collect all nested api-catalog links for cross-domain aggregation."""
        links: list[CatalogLink] = []
        for a in self.anchors:
            links.extend(a.child_catalogs)
        return links


def _extract_links_from_item(item: dict[str, Any], rel_name: str) -> list[CatalogLink]:
    """Helper to extract and normalize links from an RFC 9264 linkset anchor dictionary."""
    links: list[CatalogLink] = []
    rel_val: Any = item.get(rel_name)
    if rel_val is None:
        return links
    if isinstance(rel_val, str):
        links.append(CatalogLink(href=rel_val, rel=rel_name))
    elif isinstance(rel_val, list):
        for raw_obj in _as_list(rel_val):
            if isinstance(raw_obj, str):
                links.append(CatalogLink(href=raw_obj, rel=rel_name))
            elif isinstance(raw_obj, dict):
                obj_dict = _as_dict(raw_obj)
                if "href" in obj_dict:
                    href_str = str(obj_dict["href"])
                    type_str = str(obj_dict["type"]) if "type" in obj_dict else None
                    title_str = str(obj_dict["title"]) if "title" in obj_dict else None
                    profile_str = str(obj_dict["profile"]) if "profile" in obj_dict else None
                    links.append(
                        CatalogLink(
                            href=href_str,
                            rel=rel_name,
                            type=type_str,
                            title=title_str,
                            profile=profile_str,
                        )
                    )
    elif isinstance(rel_val, dict):
        rel_dict = _as_dict(rel_val)
        if "href" in rel_dict:
            href_str = str(rel_dict["href"])
            type_str = str(rel_dict["type"]) if "type" in rel_dict else None
            title_str = str(rel_dict["title"]) if "title" in rel_dict else None
            profile_str = str(rel_dict["profile"]) if "profile" in rel_dict else None
            links.append(
                CatalogLink(
                    href=href_str,
                    rel=rel_name,
                    type=type_str,
                    title=title_str,
                    profile=profile_str,
                )
            )
    return links


def parse_rfc9727_catalog(payload: dict[str, Any] | str) -> ApiCatalogDocument:
    """Parse an RFC 9264 linkset JSON document into an ApiCatalogDocument.

    Validates top-level 'linkset' array per RFC 9264 Section 4.2 and RFC 9727 Section 4.
    """
    raw_data: Any = json.loads(payload) if isinstance(payload, str) else payload
    if not isinstance(raw_data, dict) or "linkset" not in raw_data:
        raise ValueError("RFC 9727 document must contain a top-level 'linkset' array")

    raw_dict = _as_dict(raw_data)
    raw_linkset = raw_dict.get("linkset")
    if not isinstance(raw_linkset, list):
        raise ValueError("Top-level 'linkset' must be a list of anchor objects")

    anchors: list[CatalogAnchorEntry] = []
    for raw_item in _as_list(raw_linkset):
        if not isinstance(raw_item, dict):
            continue
        item_dict = _as_dict(raw_item)
        anchor_uri = str(item_dict.get("anchor", ""))

        anchors.append(
            CatalogAnchorEntry(
                anchor=anchor_uri,
                service_desc=_extract_links_from_item(item_dict, "service-desc"),
                service_doc=_extract_links_from_item(item_dict, "service-doc"),
                service_meta=_extract_links_from_item(item_dict, "service-meta"),
                status=_extract_links_from_item(item_dict, "status"),
                items=_extract_links_from_item(item_dict, "item"),
                child_catalogs=_extract_links_from_item(item_dict, "api-catalog"),
            )
        )

    return ApiCatalogDocument(anchors=anchors)


@dataclass(frozen=True, slots=True)
class OperationMetadata:
    """Metadata registered for an OpenAPI path operation."""

    operation_id: str | None = None
    summary: str | None = None
    deprecated: bool = False
    tags: tuple[str, ...] = ()
    spec_url: str | None = None


class RouteNodeType(StrEnum):
    """Type of node segment in the route trie."""

    ROOT = "root"
    EXACT = "exact"
    PARAM = "param"


class RouteTrieNode:
    """A node in the OpenAPI route pattern matching trie."""

    __slots__ = (
        "children",
        "methods",
        "node_type",
        "param_child",
        "param_name",
        "segment",
        "template",
    )

    def __init__(
        self,
        segment: str = "",
        node_type: RouteNodeType = RouteNodeType.ROOT,
        param_name: str | None = None,
    ) -> None:
        self.segment: str = segment
        self.node_type: RouteNodeType = node_type
        self.param_name: str | None = param_name
        self.children: dict[str, RouteTrieNode] = {}
        self.param_child: RouteTrieNode | None = None
        self.methods: dict[str, OperationMetadata] = {}
        self.template: str | None = None


@dataclass(frozen=True, slots=True)
class RouteMatchResult:
    """Result of querying the route pattern trie."""

    status: MatchStatus
    matched_template: str | None = None
    operation_metadata: OperationMetadata | None = None
    allowed_methods: frozenset[str] = frozenset()
    path_parameters: dict[str, str] = field(default_factory=_empty_str_dict)


class RouteRegistry:
    """Per-segment route trie implementing OpenAPI 3.1 path template matching.

    OpenAPI 3.1.0 Sections 4.8.8 and 4.8.8.2 match concrete paths before templated
    ones and leave ambiguous cases to tooling; this trie resolves them per segment,
    trying an exact segment before the parameter branch, with backtracking.
    """

    def __init__(self) -> None:
        self._root = RouteTrieNode()
        self._registered_operations: list[tuple[str, str, OperationMetadata | None]] = []

    def _split_path(self, path: str) -> list[str]:
        """Split and normalize path segments, stripping empty segments."""
        normalized = normalize_path(path)
        return [seg for seg in normalized.split("/") if seg]

    def register_route(
        self,
        path_template: str,
        method: str,
        metadata: OperationMetadata | None = None,
    ) -> None:
        """Register an OpenAPI route pattern with an associated HTTP method."""
        clean_template = normalize_path(path_template)
        segments = self._split_path(clean_template)
        upper_method = method.upper()

        current = self._root
        for seg in segments:
            if seg.startswith("{") and seg.endswith("}"):
                param_name = seg[1:-1].strip()
                if current.param_child is None:
                    current.param_child = RouteTrieNode(
                        segment=seg,
                        node_type=RouteNodeType.PARAM,
                        param_name=param_name,
                    )
                current = current.param_child
            else:
                if seg not in current.children:
                    current.children[seg] = RouteTrieNode(
                        segment=seg,
                        node_type=RouteNodeType.EXACT,
                    )
                current = current.children[seg]

        current.template = clean_template
        meta = metadata or OperationMetadata()
        current.methods[upper_method] = meta
        self._registered_operations.append((clean_template, upper_method, meta))

    def match_route(self, path: str, method: str) -> RouteMatchResult:
        """Match an observed concrete path and method against registered templates.

        Evaluates exact static segments before attempting parameterized matches.
        """
        segments = self._split_path(path)
        upper_method = method.upper()
        extracted_params: dict[str, str] = {}

        def _search(
            node: RouteTrieNode, index: int, params: dict[str, str]
        ) -> RouteTrieNode | None:
            if index == len(segments):
                return node if node.template is not None else None

            seg = segments[index]

            # Rule 1: Try exact match first (precedence)
            if seg in node.children:
                res = _search(node.children[seg], index + 1, params)
                if res is not None:
                    return res

            # Rule 2: Try param match
            if node.param_child is not None:
                pname = node.param_child.param_name or f"param_{index}"
                params[pname] = seg
                res = _search(node.param_child, index + 1, params)
                if res is not None:
                    return res
                params.pop(pname, None)

            return None

        matched_node = _search(self._root, 0, extracted_params)

        if matched_node is None:
            return RouteMatchResult(status=MatchStatus.NOT_FOUND)

        allowed = frozenset(matched_node.methods.keys())
        if upper_method not in matched_node.methods:
            return RouteMatchResult(
                status=MatchStatus.METHOD_NOT_ALLOWED,
                matched_template=matched_node.template,
                allowed_methods=allowed,
                path_parameters=extracted_params,
            )

        return RouteMatchResult(
            status=MatchStatus.MATCHED,
            matched_template=matched_node.template,
            operation_metadata=matched_node.methods[upper_method],
            allowed_methods=allowed,
            path_parameters=extracted_params,
        )

    def get_all_registered(
        self,
    ) -> list[tuple[str, str, OperationMetadata | None]]:
        """Return all registered (template, method, metadata) operations."""
        return list(self._registered_operations)


def _normalize_percent_encoding(path: str) -> str:
    """Apply RFC 3986 Sections 6.2.2.1 and 6.2.2.2 to percent-encoded triplets.

    Decodes triplets of unreserved characters (so `%2e%2e` becomes `..` before
    dot-segment removal) and upper-cases the hex digits of every other triplet.
    Reserved characters such as `%2F` stay encoded.
    """

    def _replace(match: re.Match[str]) -> str:
        char = chr(int(match.group(1), 16))
        return char if char in _UNRESERVED_CHARS else "%" + match.group(1).upper()

    return _PERCENT_TRIPLET_REGEX.sub(_replace, path)


def _remove_dot_segments(path: str) -> str:
    """RFC 3986 Section 5.2.4 remove_dot_segments for an absolute path."""
    output: list[str] = []
    segments = path.split("/")[1:]
    for seg in segments:
        if seg == "..":
            if output:
                output.pop()
        elif seg != ".":
            output.append(seg)
    result = "/" + "/".join(output)
    # A final "." or ".." leaves a trailing slash: "/a/b/.." -> "/a/".
    if segments and segments[-1] in {".", ".."} and not result.endswith("/"):
        result += "/"
    return result


def normalize_path(path: str) -> str:
    """Normalize a request path before route matching.

    Strips the query and fragment, normalizes percent-encoding (RFC 3986 Section 6.2.2),
    merges runs of slashes (a gateway convention such as Envoy `merge_slashes`, not part
    of RFC 3986), and removes dot-segments (RFC 3986 Section 5.2.4).
    """
    clean_path = path.split("?")[0].split("#")[0]
    if not clean_path.startswith("/"):
        clean_path = "/" + clean_path
    clean_path = _normalize_percent_encoding(clean_path)
    clean_path = _SLASH_RUN_REGEX.sub("/", clean_path)
    return _remove_dot_segments(clean_path)


def collapse_path_parameters(raw_path: str) -> str:
    """Collapse high-cardinality path segments into parameterized templates.

    Replaces UUIDs, numeric IDs, hex hashes, and base64 tokens with standard placeholders.
    """
    normalized = normalize_path(raw_path)
    segments = [seg for seg in normalized.split("/") if seg]
    collapsed: list[str] = []

    for seg in segments:
        if UUID_REGEX.match(seg):
            collapsed.append("{uuid}")
        elif INTEGER_ID_REGEX.match(seg):
            collapsed.append("{id}")
        elif HEX_ID_REGEX.match(seg):
            collapsed.append("{hex_id}")
        elif TOKEN_REGEX.match(seg):
            collapsed.append("{token}")
        else:
            collapsed.append(seg)

    result = "/" + "/".join(collapsed)
    if normalized.endswith("/") and not result.endswith("/"):
        result += "/"
    return result


@dataclass(frozen=True, slots=True)
class GatewayAccessLog:
    """Structured representation of an incoming gateway access log record."""

    method: str
    raw_path: str
    status_code: int
    host: str = "api.example.com"
    timestamp_iso: str = "2026-11-26T12:00:00Z"
    duration_ms: float = 12.5
    upstream_cluster: str = "cluster_primary"


@dataclass(slots=True)
class EndpointMetrics:
    """Aggregated observation metrics for a candidate or registered endpoint."""

    request_count: int = 0
    status_counts: dict[int, int] = field(default_factory=_empty_int_dict)
    sample_raw_paths: set[str] = field(default_factory=_empty_str_set)

    def record(self, raw_path: str, status_code: int) -> None:
        self.request_count += 1
        self.status_counts[status_code] = self.status_counts.get(status_code, 0) + 1
        if len(self.sample_raw_paths) < 5:
            self.sample_raw_paths.add(raw_path)


@dataclass(frozen=True, slots=True)
class ReconciledEndpoint:
    """Outcome of reconciling an endpoint pattern against traffic and contract."""

    path_pattern: str
    method: str
    state: EndpointState
    request_count: int
    status_counts: dict[int, int]
    is_deprecated: bool = False
    registered_spec_url: str | None = None
    sample_raw_paths: list[str] = field(default_factory=_empty_str_list)
    risk_score: float = 0.0


@dataclass(frozen=True, slots=True)
class EstateReconciliationReport:
    """Comprehensive summary of the API estate reconciliation."""

    total_registered_endpoints: int
    total_observed_requests: int
    active_documented_count: int
    shadow_endpoint_count: int
    zombie_endpoint_count: int
    method_drift_count: int
    deprecated_active_count: int
    catalog_coverage_pct: float
    zombie_ratio_pct: float
    endpoints: list[ReconciledEndpoint] = field(default_factory=_empty_endpoints_list)

    @property
    def shadow_endpoints(self) -> list[ReconciledEndpoint]:
        return [e for e in self.endpoints if e.state == EndpointState.SHADOW_ENDPOINT]

    @property
    def zombie_endpoints(self) -> list[ReconciledEndpoint]:
        return [e for e in self.endpoints if e.state == EndpointState.ZOMBIE_ENDPOINT]

    @property
    def method_drift_endpoints(self) -> list[ReconciledEndpoint]:
        return [e for e in self.endpoints if e.state == EndpointState.METHOD_DRIFT]

    @property
    def deprecated_active_endpoints(self) -> list[ReconciledEndpoint]:
        return [e for e in self.endpoints if e.state == EndpointState.DEPRECATED_ACTIVE]


def calculate_risk_score(
    path_pattern: str,
    method: str,
    state: EndpointState,
    request_count: int,
    status_counts: dict[int, int],
) -> float:
    """Calculate a 0.0 to 10.0 risk score for an endpoint based on security attributes."""
    if state == EndpointState.ACTIVE_DOCUMENTED:
        return 1.0

    score = 3.0  # Base risk for uncataloged or zombie endpoints

    # Check state severity
    if state == EndpointState.SHADOW_ENDPOINT:
        score += 3.0
    elif state == EndpointState.METHOD_DRIFT:
        score += 2.5
    elif state == EndpointState.ZOMBIE_ENDPOINT:
        score += 1.5

    # Check method severity (state-changing methods represent higher risk)
    if method in {"POST", "PUT", "DELETE", "PATCH"}:
        score += 1.5

    # Check sensitive keywords in path
    segments = set(path_pattern.lower().replace("{", "").replace("}", "").split("/"))
    for kw in SENSITIVE_PATH_KEYWORDS:
        if kw in segments:
            score += 2.0
            break

    # Error code ratio adjustment: high 5xx or 403 on shadow paths
    server_errors = sum(v for k, v in status_counts.items() if 500 <= k < 600)
    auth_errors = status_counts.get(401, 0) + status_counts.get(403, 0)
    if request_count > 0:
        if server_errors / request_count > 0.1:
            score += 1.0
        if auth_errors / request_count > 0.1:
            score += 0.5

    return min(10.0, round(score, 1))


class EstateInventoryReconciler:
    """Orchestrates catalog ingestion, route registry matching, and log reconciliation."""

    def __init__(self) -> None:
        self.registry = RouteRegistry()
        self.catalog_docs: list[ApiCatalogDocument] = []

    def ingest_catalog(self, catalog_doc: ApiCatalogDocument) -> None:
        """Ingest a parsed RFC 9727 catalog document."""
        self.catalog_docs.append(catalog_doc)

    def register_openapi_spec(self, spec_data: dict[str, Any], spec_url: str | None = None) -> None:
        """Register all paths and operations from an OpenAPI 3.0/3.1 document."""
        raw_paths = spec_data.get("paths")
        if not isinstance(raw_paths, dict):
            return
        paths_dict = _as_dict(raw_paths)

        for raw_path_tpl, raw_path_item in paths_dict.items():
            if not isinstance(raw_path_item, dict):
                continue
            path_tpl_str = str(raw_path_tpl)
            path_item_dict = _as_dict(raw_path_item)

            for raw_method, raw_op_data in path_item_dict.items():
                upper_m = str(raw_method).upper()
                if upper_m not in STANDARD_HTTP_METHODS:
                    continue

                op_dict: dict[str, Any] = (
                    _as_dict(raw_op_data) if isinstance(raw_op_data, dict) else {}
                )
                op_id = (
                    str(op_dict["operationId"])
                    if "operationId" in op_dict and op_dict["operationId"] is not None
                    else None
                )
                summary_val = (
                    str(op_dict["summary"])
                    if "summary" in op_dict and op_dict["summary"] is not None
                    else None
                )
                dep_val = bool(op_dict.get("deprecated", False))
                raw_tags = op_dict.get("tags")
                tags_tuple: tuple[str, ...] = ()
                if isinstance(raw_tags, (list, tuple)):
                    tag_list = _as_list(raw_tags)
                    tags_tuple = tuple(str(t) for t in tag_list)

                meta = OperationMetadata(
                    operation_id=op_id,
                    summary=summary_val,
                    deprecated=dep_val,
                    tags=tags_tuple,
                    spec_url=spec_url,
                )
                self.registry.register_route(path_tpl_str, upper_m, meta)

    def reconcile_traffic(self, logs: list[GatewayAccessLog]) -> EstateReconciliationReport:
        """Reconcile observed gateway access logs against the registered route catalog."""
        # 1. Map registered operations
        registered_ops = self.registry.get_all_registered()
        registered_keys: set[tuple[str, str]] = {(tpl, m) for tpl, m, _ in registered_ops}
        registered_meta_map: dict[tuple[str, str], OperationMetadata | None] = {
            (tpl, m): meta for tpl, m, meta in registered_ops
        }

        # 2. Track traffic observation per endpoint
        matched_metrics: dict[tuple[str, str], EndpointMetrics] = {}
        shadow_metrics: dict[tuple[str, str], EndpointMetrics] = {}
        method_drift_metrics: dict[tuple[str, str], EndpointMetrics] = {}

        total_requests = len(logs)

        for log in logs:
            clean_path = normalize_path(log.raw_path)
            upper_method = log.method.upper()

            res = self.registry.match_route(clean_path, upper_method)

            if res.status == MatchStatus.MATCHED:
                key = (res.matched_template or clean_path, upper_method)
                if key not in matched_metrics:
                    matched_metrics[key] = EndpointMetrics()
                matched_metrics[key].record(log.raw_path, log.status_code)

            elif res.status == MatchStatus.METHOD_NOT_ALLOWED:
                key = (res.matched_template or clean_path, upper_method)
                if key not in method_drift_metrics:
                    method_drift_metrics[key] = EndpointMetrics()
                method_drift_metrics[key].record(log.raw_path, log.status_code)

            else:  # MatchStatus.NOT_FOUND -> Shadow endpoint candidate
                collapsed_template = collapse_path_parameters(clean_path)
                key = (collapsed_template, upper_method)
                if key not in shadow_metrics:
                    shadow_metrics[key] = EndpointMetrics()
                shadow_metrics[key].record(log.raw_path, log.status_code)

        # 3. Classify all endpoints into reconciled list
        reconciled: list[ReconciledEndpoint] = []

        # A. Evaluate registered operations: Active Documented, Deprecated Active, or Zombie
        for template, method in registered_keys:
            meta = registered_meta_map.get((template, method))
            is_dep = meta.deprecated if meta is not None else False
            spec_url = meta.spec_url if meta is not None else None

            if (template, method) in matched_metrics:
                m_metric = matched_metrics[(template, method)]
                state = (
                    EndpointState.DEPRECATED_ACTIVE if is_dep else EndpointState.ACTIVE_DOCUMENTED
                )
                risk = calculate_risk_score(
                    template,
                    method,
                    state,
                    m_metric.request_count,
                    m_metric.status_counts,
                )
                reconciled.append(
                    ReconciledEndpoint(
                        path_pattern=template,
                        method=method,
                        state=state,
                        request_count=m_metric.request_count,
                        status_counts=dict(m_metric.status_counts),
                        is_deprecated=is_dep,
                        registered_spec_url=spec_url,
                        sample_raw_paths=sorted(m_metric.sample_raw_paths),
                        risk_score=risk,
                    )
                )
            else:
                # 0 traffic observed -> Zombie
                state = EndpointState.ZOMBIE_ENDPOINT
                risk = calculate_risk_score(template, method, state, 0, {})
                reconciled.append(
                    ReconciledEndpoint(
                        path_pattern=template,
                        method=method,
                        state=state,
                        request_count=0,
                        status_counts={},
                        is_deprecated=is_dep,
                        registered_spec_url=spec_url,
                        sample_raw_paths=[],
                        risk_score=risk,
                    )
                )

        # B. Add Method Drift endpoints
        for (template, method), md_metric in method_drift_metrics.items():
            state = EndpointState.METHOD_DRIFT
            risk = calculate_risk_score(
                template,
                method,
                state,
                md_metric.request_count,
                md_metric.status_counts,
            )
            reconciled.append(
                ReconciledEndpoint(
                    path_pattern=template,
                    method=method,
                    state=state,
                    request_count=md_metric.request_count,
                    status_counts=dict(md_metric.status_counts),
                    is_deprecated=False,
                    registered_spec_url=None,
                    sample_raw_paths=sorted(md_metric.sample_raw_paths),
                    risk_score=risk,
                )
            )

        # C. Add Shadow endpoints
        for (template, method), s_metric in shadow_metrics.items():
            state = EndpointState.SHADOW_ENDPOINT
            risk = calculate_risk_score(
                template,
                method,
                state,
                s_metric.request_count,
                s_metric.status_counts,
            )
            reconciled.append(
                ReconciledEndpoint(
                    path_pattern=template,
                    method=method,
                    state=state,
                    request_count=s_metric.request_count,
                    status_counts=dict(s_metric.status_counts),
                    is_deprecated=False,
                    registered_spec_url=None,
                    sample_raw_paths=sorted(s_metric.sample_raw_paths),
                    risk_score=risk,
                )
            )

        # 4. Compute aggregate statistics
        active_documented = sum(1 for e in reconciled if e.state == EndpointState.ACTIVE_DOCUMENTED)
        deprecated_active = sum(1 for e in reconciled if e.state == EndpointState.DEPRECATED_ACTIVE)
        shadow_count = sum(1 for e in reconciled if e.state == EndpointState.SHADOW_ENDPOINT)
        zombie_count = sum(1 for e in reconciled if e.state == EndpointState.ZOMBIE_ENDPOINT)
        method_drift_count = sum(1 for e in reconciled if e.state == EndpointState.METHOD_DRIFT)

        total_reg = len(registered_keys)
        total_observed_unique = (
            active_documented + deprecated_active + shadow_count + method_drift_count
        )

        catalog_cov = (
            (active_documented + deprecated_active)
            / (total_observed_unique if total_observed_unique > 0 else 1)
        ) * 100.0

        zombie_pct = (zombie_count / total_reg * 100.0) if total_reg > 0 else 0.0

        return EstateReconciliationReport(
            total_registered_endpoints=total_reg,
            total_observed_requests=total_requests,
            active_documented_count=active_documented,
            shadow_endpoint_count=shadow_count,
            zombie_endpoint_count=zombie_count,
            method_drift_count=method_drift_count,
            deprecated_active_count=deprecated_active,
            catalog_coverage_pct=round(catalog_cov, 2),
            zombie_ratio_pct=round(zombie_pct, 2),
            endpoints=sorted(reconciled, key=lambda x: (-x.risk_score, x.path_pattern)),
        )
