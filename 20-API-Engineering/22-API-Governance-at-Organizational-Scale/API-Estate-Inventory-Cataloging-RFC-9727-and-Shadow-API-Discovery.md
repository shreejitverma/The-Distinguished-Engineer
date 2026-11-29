---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9727.html"
  - "https://www.rfc-editor.org/rfc/rfc9264.html"
  - "https://www.rfc-editor.org/rfc/rfc8615.html"
  - "https://www.rfc-editor.org/rfc/rfc8288.html"
  - "https://www.rfc-editor.org/rfc/rfc8631.html"
  - "https://www.rfc-editor.org/rfc/rfc6573.html"
  - "https://www.rfc-editor.org/rfc/rfc7284.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://spec.openapis.org/oas/v3.1.0"
  - "https://owasp.org/API-Security/editions/2023/en/0xa9-improper-inventory-management/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa3-broken-object-property-level-authorization/"
  - "https://www.rfc-editor.org/rfc/rfc3986.html"
  - "https://www.rfc-editor.org/rfc/rfc9111.html"
  - "https://www.rfc-editor.org/rfc/rfc8594.html"
  - "https://www.rfc-editor.org/rfc/rfc9745.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://spec.openapis.org/oas/v3.2.0"
  - "https://www.envoyproxy.io/docs/envoy/latest/configuration/observability/access_log/usage"
  - "https://www.envoyproxy.io/docs/envoy/latest/api-v3/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto"
  - "https://nvd.nist.gov/vuln/detail/CVE-2019-9901"
  - "https://nvd.nist.gov/vuln/detail/CVE-2021-29492"
  - "https://github.com/envoyproxy/envoy/blob/main/api/envoy/service/accesslog/v3/als.proto"
  - "https://www.rfc-editor.org/rfc/rfc9727.txt"
---

# Building an Organizational API Estate Inventory: RFC 9727 api-catalog Aggregation, Gateway Traffic Reconciliation, and Detecting Undocumented Shadow/Zombie Endpoints

> [!summary] Claim
> Continuous reconciliation of observed gateway access-log route distributions against an RFC 9727 federated `api-catalog` registry isolates shadow endpoints, zero-traffic zombie versions, and contract drift before unmonitored attack surfaces cause enterprise data breaches.

Part of [API Governance at Organizational Scale](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: Ingest RFC 9727 `application/linkset+json` catalogs across domains, compile OpenAPI 3.1 path templates into a per-segment route trie, and reconcile normalized gateway access logs into a five-state estate classification.
- Contract rule: a Publisher supporting `/.well-known/api-catalog` SHALL answer HTTPS `GET` with the catalog and `HEAD` with a `Link` header carrying `rel=api-catalog` (RFC 9727 Section 2), MUST use `application/linkset+json` and SHOULD add the profile `https://www.rfc-editor.org/info/rfc9727` (RFC 9727 Section 4.2), while OpenAPI 3.1.0 Section 4.8.8 only says concrete paths match before templated ones.
- The trap: Reconciling raw URL paths without collapsing high-cardinality variable segments (such as UUIDs and auto-increment integers) creates one key per distinct identifier, which exhausts memory and hides one shadow endpoint under millions of distinct route keys.
- Portability fact: the lab is pure Python over in-memory data and was run only on CPython 3.14.6 (macOS 27.3 arm64); the other CPython versions of the contract matrix were not run, and the installed Hypothesis 6.170.14 ships a compiled `hypothesis/_native.cpython-314-darwin.so`, so the pytest plugin depends on an interpreter-specific build.
- When not to use it: Single-monolith services where all routes are statically registered in one framework router and deployed behind a single ingress controller with zero legacy backends do not need cross-domain catalog aggregation.

## Mental model

```mermaid
flowchart TD
    subgraph EstateDiscovery["1. Discovery and Aggregation (RFC 9727)"]
        WK["/.well-known/api-catalog<br/>(RFC 8615 / RFC 9727)"] -->|"GET Accept: application/linkset+json"| LS["RFC 9264 Linkset Document"]
        LS -->|"rel=service-desc"| OAS["OpenAPI 3.1 / 3.2 Specs"]
        LS -->|"rel=api-catalog"| ChildCat["Federated Child Catalogs"]
        ChildCat --> OAS
    end

    subgraph RouteCompilation["2. Contract Compilation"]
        OAS -->|"Extract Paths and Operations"| Trie["OpenAPI Segment Route Trie<br/>(Static Segment Precedence)"]
    end

    subgraph GatewayIngest["3. Gateway Traffic Ingestion"]
        Logs["Envoy / Gateway Access Logs<br/>(%REQUEST_HEADER(:PATH)%, %REQUEST_HEADER(:METHOD)%)"] --> Norm["Path Normalization<br/>(RFC 3986 Dot-Segment Resolution)"]
    end

    subgraph Reconciliation["4. Traffic-to-Contract Reconciliation Engine"]
        Norm --> Matcher{"Trie Matcher &<br/>Parameter Collapser"}
        Trie --> Matcher
        Matcher -->|"Matched Path + Declared Method"| Active["ACTIVE_DOCUMENTED<br/>(Healthy Inventory)"]
        Matcher -->|"Matched Path + Undocumented Method"| Drift["METHOD_DRIFT<br/>(Contract Violation)"]
        Matcher -->|"No Match in Registry"| Collapse["Collapse Variable IDs<br/>(UUID, Int, Hex, Token)"]
        Collapse --> Shadow["SHADOW_ENDPOINT<br/>(OWASP API9:2023 Risk)"]
        Trie -.->|"Zero Traffic in 30/60/90 Days"| Zombie["ZOMBIE_ENDPOINT<br/>(Orphaned / Stale Attack Surface)"]
    end
```

The enterprise API estate discovery engine queries `/.well-known/api-catalog` endpoints across every registered organizational domain to harvest machine-readable `application/linkset+json` documents.
The engine follows `service-desc` link relations to download OpenAPI 3.1 specifications, while recursively crawling `api-catalog` links to federate autonomous subsidiary and team domains into a central registry.
Each registered OpenAPI path template is compiled into a per-segment route trie where, at every level, an exact segment is tried before the parameter branch.
Concurrently, L7 gateway access logs from Envoy or Kong stream into a normalizer that strips query strings, normalizes percent-encoding, merges slashes, and removes RFC 3986 dot-segments.
The reconciliation engine cross-references normalized traffic against the compiled route trie, classifying every endpoint into active documented routes, deprecated-but-active routes, method drift violations, zero-traffic zombie contracts, or high-cardinality collapsed shadow endpoints.

## How it works

### RFC 9727 Well-Known URI and Linkset Wire Structure

RFC 9727 standardizes automated API discovery by establishing the permanent well-known URI suffix `api-catalog` under RFC 8615 at `/.well-known/api-catalog`.
When an HTTP client or governance crawler issues an HTTPS `GET` request to `/.well-known/api-catalog`, the server returns a catalog document structured as an RFC 9264 linkset.
The Publisher MUST use the media type `application/linkset+json` (RFC 9727 Section 4.2, defined in RFC 9264 Section 4.2), and the linkset SHOULD carry the `profile` media type parameter (RFC 9264 Section 5) with the value `https://www.rfc-editor.org/info/rfc9727` (RFC 9727 Section 4.2), a Profile URI registered under RFC 7284 (RFC 9727 Section 7.3).
Because the profile is only a SHOULD, a crawler that rejects catalogs lacking it drops conforming documents.

```http
GET /.well-known/api-catalog HTTP/1.1
Host: api.example.com
Accept: application/linkset+json
User-Agent: Enterprise-Estate-Crawler/1.0

HTTP/1.1 200 OK
Content-Type: application/linkset+json; profile="https://www.rfc-editor.org/info/rfc9727"
Link: </api-catalog.json>; rel="api-catalog"
Cache-Control: max-age=3600, stale-while-revalidate=86400
Content-Length: 910

{
  "linkset": [
    {
      "anchor": "https://api.example.com/v1/payments",
      "service-desc": [
        {
          "href": "https://api.example.com/specs/payments-v1.json",
          "type": "application/vnd.oai.openapi+json;version=3.1"
        }
      ],
      "service-doc": [
        {
          "href": "https://developer.example.com/docs/payments",
          "type": "text/html"
        }
      ],
      "status": [
        {
          "href": "https://status.example.com/services/payments",
          "title": "Payments Health Status"
        }
      ],
      "item": [
        { "href": "https://api.example.com/v1/payments/charges" },
        { "href": "https://api.example.com/v1/payments/refunds" }
      ],
      "api-catalog": [
        {
          "href": "https://identity.example.net/.well-known/api-catalog",
          "title": "Identity Subdomain Catalog"
        }
      ]
    }
  ]
}
```

RFC 9727 defines only the `api-catalog` relation itself; its catalog examples reuse relations from other standards:
1. `service-desc` (RFC 8631 Section 4.2): links to a service description primarily intended for machine consumption (an OpenAPI, YAML, or JSON file) consumed by linters, SDK generators, and gateways.
2. `service-doc` (RFC 8631 Section 4.1): links to documentation primarily intended for human consumption.
3. `service-meta` (RFC 8631 Section 4.3): links to other machine-readable service metadata, such as usage policies, ownership manifests, and security classification schemes.
4. `status` (RFC 8631 Section 5, registered in Section 6.4): links to a resource representing service status, such as an API health indication (RFC 9727 Appendix A.1).
5. `item` (RFC 6573 Section 2.1; its catalog meaning in RFC 9727 Section 3.1): identifies an API that is a member of the catalog.
6. `api-catalog` (RFC 9727 Section 3, nesting in Section 4.3): points to another API catalog, enabling hierarchical cross-domain aggregation.

RFC 9264 Section 4.2.4.1 fixes the JSON shape of the RFC 8288 target attributes (`title` and `type` are strings, `hreflang` is an array), and Section 4.2.4.3 requires every extension target attribute to be an array even when it has one value.
A per-link `"profile": "..."` string is therefore not conforming; the RFC 9727 profile belongs on the catalog's media type, not on each `service-desc` link.
The lab parser (`_extract_links_from_item` in `estate_inventory.py`) accepts that string form and stringifies whatever it finds, so it does not enforce Section 4.2.4.3.

When lightweight discovery probes issue an HTTPS `HEAD` request to `/.well-known/api-catalog`, RFC 9727 Section 2 requires the response to include a `Link` header with the `api-catalog` relation; as for any `HEAD`, the response carries no content (RFC 9110 Section 9.3.2):

```http
HEAD /.well-known/api-catalog HTTP/1.1
Host: api.example.com

HTTP/1.1 200 OK
Link: </specs/api-catalog.json>; rel="api-catalog"
Content-Type: application/linkset+json; profile="https://www.rfc-editor.org/info/rfc9727"
```

### OpenAPI 3.1 Route Pattern Trie Compilation

OpenAPI 3.1.0 Section 3.2 defines path templating: template expressions delimited by curly braces `{}` mark a section of a URL path as replaceable by a path parameter, and parameter values MUST NOT contain unescaped `/`, `?`, or `#`, so one expression never spans a segment boundary.
OpenAPI 3.1.0 Section 4.8.8 states that "concrete (non-templated) paths would be matched before their templated counterparts", that templated paths differing only in parameter names (`/pets/{petId}` and `/pets/{name}`) MUST NOT coexist, and that "in case of ambiguous matching, it's up to the tooling to decide which one to use".
Section 4.8.8.2 gives `/pets/mine` over `/pets/{petId}` as the concrete-first example and `/{entity}/me` versus `/books/{id}` as an ambiguous pair; OpenAPI 3.2.0 (published 2025-09-19) keeps the same rules in Sections 4.8 and 4.8.2.1 and adds an ABNF in Section 4.8.2 in which one segment may mix literals and expressions, such as `{name}.{ext}`.
So given `GET /api/v1/users/export` and `GET /api/v1/users/{userId}`, a request to `/api/v1/users/export` matches the concrete `export` operation rather than binding `userId = "export"`.
The lab goes further than the specification: it resolves every case per segment, exact segment first, which is one tooling choice for the ambiguous pairs (the lab matches `/books/me` to `/books/{id}`), not a rule OpenAPI mandates.

The inventory compiler represents path templates inside a per-segment route trie (one node per path segment, not a compressed radix tree):

```
               (root)
                 |
               api
                 |
                v1
                 |
               users
              /     \
   [EXACT] export   {userId} [PARAM]
         |             |
      (GET)          (GET)
```

Each trie node contains:
1. `children: dict[str, RouteTrieNode]`: map of static segments for average O(1) exact lookups.
2. `param_child: RouteTrieNode | None`: pointer to the single dynamic parameter child node.
3. `methods: dict[str, OperationMetadata]`: map of upper-case HTTP methods to operation metadata, including `operationId`, `deprecated: bool`, and specification URLs.

When evaluating an observed request path, the search algorithm evaluates exact static segment keys first.
If the static branch has no child for the segment, or its subtree fails to match the rest of the path, the algorithm backtracks into `param_child` and binds the path parameter value.

The lab has three limits worth knowing before reusing it.
`register_openapi_spec` keeps only `GET`, `POST`, `PUT`, `DELETE`, `PATCH`, `HEAD`, and `OPTIONS` (`STANDARD_HTTP_METHODS`), so a documented OpenAPI 3.1 `trace` operation (Path Item Object, Section 4.8.9.1) or a 3.2 `query` operation is silently dropped and its traffic is later reported as `METHOD_DRIFT`, or as `SHADOW_ENDPOINT` when it was the path's only operation.
Each node has one `param_child`, so the first registered parameter name wins: after registering `/users/{id}` and `/users/{userId}/orders`, matching `/users/7/orders` returns `path_parameters == {"id": "7"}`.
A segment is a parameter only if it both starts with `{` and ends with `}`, so the 3.2 mixed form `report.{format}` is stored as a literal and never matches, while `{name}.{ext}` becomes one parameter that matches any segment.

### Gateway Access Log Ingestion and RFC 3986 Normalization

Production API gateways emit structured access logs for every processed request.
In an Envoy proxy mesh, structured access logs are written through Envoy access log formatters or streamed over gRPC to the Access Log Service, `envoy.service.accesslog.v3.AccessLogService` with the streaming RPC `StreamAccessLogs` (`api/envoy/service/accesslog/v3/als.proto`).
When no custom format is set, Envoy writes this default format (Envoy access logging docs, as of 2026-11), whose second field is the original path before any rewrite:

```text
[%START_TIME%] "%REQUEST_HEADER(:METHOD)% %REQUEST_HEADER(X-ENVOY-ORIGINAL-PATH?:PATH)% %PROTOCOL%" %RESPONSE_CODE% %RESPONSE_FLAGS% %BYTES_RECEIVED% %BYTES_SENT% %DURATION% %RESPONSE_HEADER(X-ENVOY-UPSTREAM-SERVICE-TIME)% "%REQUEST_HEADER(X-FORWARDED-FOR)%" "%REQUEST_HEADER(USER-AGENT)%" "%REQUEST_HEADER(X-REQUEST-ID)%" "%REQUEST_HEADER(:AUTHORITY)%" "%UPSTREAM_HOST%"
```

Before an observed path can be evaluated against the route trie, `normalize_path` in the lab applies, in order:
1. Split off query strings (`?foo=bar`) and URI fragments (`#section`).
2. Percent-encoding normalization (RFC 3986 Sections 6.2.2.1 and 6.2.2.2): decode triplets of unreserved characters, so `%2e%2E` becomes `..` before dot removal, and upper-case the hex of every other triplet, so a reserved `%2f` stays encoded as `%2F` and is not treated as a separator.
3. Collapse runs of slashes (`//` and `///`) into one `/`; this is not part of RFC 3986, and Envoy documents its own `merge_slashes` option (default `false`) as "not part of HTTP spec and is provided for convenience".
4. Remove dot-segments with the RFC 3986 Section 5.2.4 algorithm, so `/a/b/..` becomes `/a/` and `/../admin` becomes `/admin`.
5. Preserve case: RFC 9110 Section 4.2.3 makes only the scheme and host case-insensitive; "all other components are compared in a case-sensitive manner".

The gateway must apply the same rules before policy evaluation, not only the inventory job: Envoy's HTTP connection manager has `normalize_path` (RFC 3986 normalization, default `false` "but will default true in the future"), `merge_slashes`, and `path_with_escaped_slashes_action` for `%2F`, `%2f`, `%5C`, and `%5c`.

### High-Cardinality Parameter Collapse for Shadow Discovery

When an incoming request path fails to match any registered route in the trie, it represents a candidate shadow API.
However, in high-throughput production environments, uncataloged endpoints are routinely queried with variable identifiers, such as database primary keys, tenant UUIDs, or cryptographic tokens:

```text
POST /api/v1/internal/users/10001/impersonate
POST /api/v1/internal/users/10002/impersonate
POST /api/v1/internal/users/10003/impersonate
```

If an inventory engine stores raw URL paths, a single uncataloged endpoint receiving 10,000,000 requests with distinct IDs generates 10,000,000 unique records.
This causes cardinality explosion in the time-series storage and monitoring backends.
The parameter collapse engine executes deterministic heuristic generalization:
- UUID collapse: matches `^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$` and transforms the segment to `{uuid}`.
- Integer collapse: matches `^\d+$` and transforms the segment to `{id}`.
- Hexadecimal hash collapse: matches `^[0-9a-fA-F]{24,64}$` (covering MongoDB ObjectIds, MD5, and SHA256 digests) and transforms the segment to `{hex_id}`.
- Base64URL token collapse: matches `^[A-Za-z0-9_-]{32,}$` and transforms the segment to `{token}`.

This transformation collapses millions of raw log entries into a single normalized route signature: `POST /api/v1/internal/users/{id}/impersonate`.
The four patterns are tried in that order (`collapse_path_parameters`), so order changes the answer: an all-digit 24-character hash becomes `{id}`, a 32-character MD5 becomes `{hex_id}` before the token rule sees it, and a mixed segment such as `123abc` is left alone.
The token rule is the dangerous one: any segment of 32 or more letters, digits, `-`, or `_` collapses, so a long static slug such as `/v1/customer-notification-preferences` becomes `/v1/{token}` and distinct shadow routes merge into one key.

### Estate Classification Five-State Model

Reconciliation computes a complete estate distribution across five operational states:

| Classification State | Catalog Contract Status | Gateway Traffic Status | Operational Significance |
| :--- | :--- | :--- | :--- |
| `ACTIVE_DOCUMENTED` | Registered in OpenAPI | Observed (> 0 requests) | Fully governed, healthy production API asset. |
| `SHADOW_ENDPOINT` | Not registered in catalog | Observed (> 0 requests) | Undocumented endpoint; primary target for OWASP API9:2023 vulnerabilities. |
| `ZOMBIE_ENDPOINT` | Registered in OpenAPI | Zero traffic (0 requests) | Abandoned code or stale documentation; unmonitored maintenance liability. |
| `METHOD_DRIFT` | Path registered, method missing | Observed (> 0 requests) | Contract drift; client invoking unapproved verbs (e.g. `DELETE` on a read-only endpoint). |
| `DEPRECATED_ACTIVE` | Registered with `deprecated: true` | Observed (> 0 requests) | Sunset phase lagging; clients continue invoking deprecated legacy code. |

## Numbers and limits

The operational thresholds, memory limits, and performance parameters below bound catalog aggregation and gateway traffic reconciliation engines.

| Metric / Dimension | Production Boundary | Source / Verification Method | Operational Consequence of Violation |
| :--- | :--- | :--- | :--- |
| RFC 9727 Well-Known URI | `/.well-known/api-catalog` | RFC 9727 Section 2 / RFC 8615 Section 3 | Misconfigured paths cause 404s on catalog crawlers; breaks automated discovery. |
| Linkset JSON Media Type | `application/linkset+json` (MUST) | RFC 9727 Sections 4.2 and 6.2; RFC 9264 Section 4.2 | Gateways returning generic `application/json` fail MIME negotiation during aggregation. |
| Profile URI Parameter | `https://www.rfc-editor.org/info/rfc9727` (SHOULD) | RFC 9727 Section 4.2; registered in Section 7.3 | Missing profile leaves crawlers to guess that a linkset is a catalog; it is not grounds to reject it. |
| Route Trie Lookup Latency | 2.58 to 2.69 microseconds per `match_route` call | Measured: `timeit.repeat`, 5 runs of 200,000 calls, 6-segment path against 203 registered templates, macOS 27.3 arm64 (Darwin 27.3.0), CPython 3.14.6, lab `.venv` | About 370,000 matches per second on one core; normalization runs inside each call. |
| Parameter Collapse Overhead | 2.91 to 3.19 microseconds per `collapse_path_parameters` call | Measured: same harness, path `/api/v1/internal/users/10001/impersonate` | Collapse runs only on `NOT_FOUND` paths, so registered traffic never pays it. |
| High-Cardinality Collapse Ratio | 100,000 distinct raw paths -> 1 shadow key | Measured: 100,000 `POST /api/v1/internal/users/{i}/impersonate` records through `reconcile_traffic`, same machine | The ratio equals the number of distinct IDs; it shows the key count stays at 1, not a general constant. |
| Zombie Classification Window | 30 to 90 calendar days | No standard sets this; a policy choice this note recommends | Shorter windows cause false positives on monthly billing or quarterly payroll APIs. |
| Max Aggregation Hop Depth | No limit in the standard | RFC 9727 Section 4.3 permits nesting and sets no depth bound | A crawler must pick its own cap (for example 5 hops) and keep a visited set, or cyclic `api-catalog` links loop forever. |
| Catalog Response Payload Limit | No numeric limit in the standard | RFC 9727 Section 5.3 recommends grouping APIs into per-group catalogs linked from the main one, and caching and compression | A crawler must still enforce its own body-size limit against hostile or runaway catalogs. |

## Portability

The table below covers runtime versions, ASGI servers, and HTTP protocol revisions.
Only the CPython 3.14.6 row was executed; the lab matrix was not run (paused by the user on 2026-11-11), so every other CPython row records that and states only what the lab package metadata or code shows.
The lab is pure Python over in-memory data and opens no socket, so it never exercises a server or an HTTP version; those rows state what the specification or the installed package provides, not a lab result.

| Environment / Runtime | Version | Status | Verification Mechanism / Authoritative Reference |
| :--- | :--- | :--- | :--- |
| CPython | 3.12.16 | Not run | The lab `pyproject.toml` declares `requires-python = ">=3.12,<3.16"`, so 3.12 is in range; no result is claimed. |
| CPython | 3.13.18 | Not run | In the declared range; no result is claimed. |
| CPython | 3.14.6 | Passed | Verified 2026-11-28: 7 passed in 0.36s, macOS 27.3 arm64, lab `.venv`; the contract pins 3.14.10, which was not run. |
| CPython | 3.15.2 | Not run | In the declared range (`<3.16`); Hypothesis 6.170.14 lists a 3.15 classifier, but its installed native module is the file `_native.cpython-314-darwin.so`, so a 3.15 run needs a matching build; no result is claimed. |
| CPython free-threaded | 3.15.2t | Not run | `RouteRegistry` mutates plain dicts and lists without locks (read from `estate_inventory.py`), so concurrent `register_route` calls are not claimed safe on any build. |
| Uvicorn ASGI server | 0.54.0 (installed) | Not exercised | The lab serves no HTTP; serving the catalog means setting `Content-Type: application/linkset+json` in the application. |
| Granian server | 2.8.7 (installed) | Not exercised | The lab serves no HTTP; path case preservation is required by RFC 9110 Section 4.2.3, not tested here. |
| Hypercorn server | 0.18.0 (installed) | Not exercised | Hypercorn ships `hypercorn/protocol/h3.py` and supports HTTP/3 through the `h3` extra (`aioquic`, per its package metadata). |
| HTTP wire | HTTP/1.1 | Specification | RFC 9112 Section 7.1 chunked transfer coding lets a server stream a large catalog without a known `Content-Length`. |
| HTTP wire | HTTP/2 | Specification | RFC 9113 multiplexes streams on one connection, removing HTTP-level head-of-line blocking; TCP-level blocking remains. |
| HTTP wire | HTTP/3 over QUIC | Specification | RFC 9114 runs over QUIC, which combines the transport and TLS handshakes and avoids TCP head-of-line blocking across streams. |

## Worked example

The runnable lab implementation is located at [implementation](../labs/src/api_labs/f22_api_governance_at_organizational_scale/estate_inventory.py).
The corresponding unit test suite is located at [test](../labs/tests/f22_api_governance_at_organizational_scale/test_api_estate_inventory_cataloging_rfc_9727_and_shadow_api_discovery.py).

Below is a simplified excerpt of `RouteRegistry` (not byte-identical: it drops path-parameter capture, the docstrings, and the `_split_path` helper):

```python
# Simplified excerpt from api_labs/f22_api_governance_at_organizational_scale/estate_inventory.py

class RouteRegistry:
    """Per-segment route trie implementing OpenAPI 3.1 path template matching."""

    def __init__(self) -> None:
        self._root = RouteTrieNode()
        self._registered_operations: list[tuple[str, str, OperationMetadata | None]] = []

    def register_route(
        self, path_template: str, method: str, metadata: OperationMetadata | None = None
    ) -> None:
        clean_template = normalize_path(path_template)
        segments = [s for s in clean_template.split("/") if s]
        current = self._root
        for seg in segments:
            if seg.startswith("{") and seg.endswith("}"):
                if current.param_child is None:
                    current.param_child = RouteTrieNode(
                        segment=seg,
                        node_type=RouteNodeType.PARAM,
                        param_name=seg[1:-1].strip(),
                    )
                current = current.param_child
            else:
                if seg not in current.children:
                    current.children[seg] = RouteTrieNode(
                        segment=seg, node_type=RouteNodeType.EXACT
                    )
                current = current.children[seg]
        current.template = clean_template
        current.methods[method.upper()] = metadata or OperationMetadata()
        self._registered_operations.append((clean_template, method.upper(), metadata))

    def match_route(self, path: str, method: str) -> RouteMatchResult:
        segments = [s for s in normalize_path(path).split("/") if s]
        upper_method = method.upper()

        def _search(node: RouteTrieNode, idx: int) -> RouteTrieNode | None:
            if idx == len(segments):
                return node if node.template is not None else None
            seg = segments[idx]
            # Rule 1: Concrete exact segments take precedence
            if seg in node.children:
                res = _search(node.children[seg], idx + 1)
                if res is not None:
                    return res
            # Rule 2: Fall back to dynamic parameter matching
            if node.param_child is not None:
                return _search(node.param_child, idx + 1)
            return None

        matched_node = _search(self._root, 0)
        if matched_node is None:
            return RouteMatchResult(status=MatchStatus.NOT_FOUND)
        if upper_method not in matched_node.methods:
            return RouteMatchResult(
                status=MatchStatus.METHOD_NOT_ALLOWED,
                matched_template=matched_node.template,
                allowed_methods=frozenset(matched_node.methods.keys()),
            )
        return RouteMatchResult(
            status=MatchStatus.MATCHED,
            matched_template=matched_node.template,
            operation_metadata=matched_node.methods[upper_method],
        )
```

The output below was captured on 2026-11-28 from `labs/` on macOS 27.3 arm64 (Darwin 27.3.0) with CPython 3.14.6 from uv:

```text
$ uv run --frozen pytest tests/f22_api_governance_at_organizational_scale/test_api_estate_inventory_cataloging_rfc_9727_and_shadow_api_discovery.py -v -p no:cacheprovider
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/API-Estate-Inventory-Cataloging-RFC-9727-and-Shadow-API-Discovery/verify/labs/.venv/bin/python
hypothesis profile 'default'
rootdir: /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/API-Estate-Inventory-Cataloging-RFC-9727-and-Shadow-API-Discovery/verify/labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 7 items

tests/f22_api_governance_at_organizational_scale/test_api_estate_inventory_cataloging_rfc_9727_and_shadow_api_discovery.py::test_rfc9727_linkset_parsing_valid PASSED [ 14%]
tests/f22_api_governance_at_organizational_scale/test_api_estate_inventory_cataloging_rfc_9727_and_shadow_api_discovery.py::test_rfc9727_linkset_parsing_invalid PASSED [ 28%]
tests/f22_api_governance_at_organizational_scale/test_api_estate_inventory_cataloging_rfc_9727_and_shadow_api_discovery.py::test_route_pattern_precedence_concrete_over_parameter PASSED [ 42%]
tests/f22_api_governance_at_organizational_scale/test_api_estate_inventory_cataloging_rfc_9727_and_shadow_api_discovery.py::test_route_pattern_method_not_allowed PASSED [ 57%]
tests/f22_api_governance_at_organizational_scale/test_api_estate_inventory_cataloging_rfc_9727_and_shadow_api_discovery.py::test_uri_path_normalization PASSED [ 71%]
tests/f22_api_governance_at_organizational_scale/test_api_estate_inventory_cataloging_rfc_9727_and_shadow_api_discovery.py::test_high_cardinality_parameter_collapse PASSED [ 85%]
tests/f22_api_governance_at_organizational_scale/test_api_estate_inventory_cataloging_rfc_9727_and_shadow_api_discovery.py::test_estate_reconciliation_tri_state_and_metrics PASSED [100%]

============================== 7 passed in 0.36s ===============================
```

## Pitfalls

> [!warning] Pitfall 1: Internal API leakage through public `/.well-known/api-catalog`
> Trigger: Publishing a consolidated root catalog on public edge domains without filtering out private administrative or staging endpoints.
> Symptom: Attackers scrape `https://api.example.com/.well-known/api-catalog` and discover internal debugging tools, unauthenticated administrative backdoors, and confidential partner endpoints (RFC 9727 Section 8).
> Fix: Enforce split-horizon catalog aggregation where edge gateways publish linksets containing public endpoints only, while private internal microservices register exclusively with authenticated internal service-mesh registries.

> [!warning] Pitfall 2: Metric cardinality explosion from uncollapsed dynamic paths
> Trigger: Emitting Prometheus time-series metrics or database entries directly using raw request paths from gateway access logs without variable segment collapse.
> Symptom: Gateway monitoring dashboards crash with out-of-memory errors as millions of unique IDs (`/users/1001`, `/users/1002`) flood the time-series index.
> Fix: Pipe all unmatched gateway routes through high-cardinality regex collapse (`{uuid}`, `{id}`, `{hex_id}`, `{token}`) before writing to time-series storage or generating shadow candidate alerts.

> [!warning] Pitfall 3: Routing ambiguity and template collision in OpenAPI matching
> Trigger: Registering overlapping path templates such as `/orders/{id}` and `/orders/status` without enforcing static segment precedence.
> Symptom: Route trie matches `/orders/status` as a parameterized order lookup with `id = "status"`, hiding shadow routes or triggering spurious 404 errors.
> Fix: Enforce the OpenAPI 3.1.0 Section 4.8.8 concrete-before-templated rule in the matcher by trying static segments before parameterized branches, and lint specs for the ambiguous pairs (such as `/{entity}/me` and `/books/{id}`) that Section 4.8.8.2 leaves to tooling.

> [!warning] Pitfall 4: Path normalization discrepancy between gateway and backend
> Trigger: The gateway matches policy against the raw path while the backend server normalizes or decodes it.
> Symptom: A block on `/admin` misses `something/../admin` (CVE-2019-9901: "Envoy 1.9.0 and before does not normalize HTTP URL paths") or `/something%2F..%2Fadmin` (CVE-2021-29492: Envoy 1.18.2 and before does not decode `%2F` and `%5C`), and the backend serves the admin route.
> Fix: Enable Envoy `normalize_path` and set `path_with_escaped_slashes_action` (patched in 1.18.3, 1.17.3, 1.16.4, and 1.15.5 per CVE-2021-29492), and run the inventory job's normalizer with the same rules, so policy, logs, and reconciliation see one path.

> [!warning] Pitfall 5: Decommissioning active legacy backends based on zero-traffic false positives
> Trigger: Running a 7-day zombie detection window over an estate containing batch billing, quarterly reporting, or disaster-recovery endpoints.
> Symptom: Platform engineering abruptly severs traffic or unpublishes routing configurations for vital business services that run exclusively on monthly or quarterly schedules.
> Fix: Set minimum observation windows for zombie decommission candidate status to at least 90 calendar days, accompanied by mandatory synthetic probe verification and owner notification workflows.

## Security and robustness

### OWASP API Security Threat Modeling

OWASP tracks this risk as API9:2023 Improper Inventory Management, whose threat agents "usually get unauthorized access through old API versions or endpoints left running unpatched", and whose vulnerability list includes missing or stale documentation and no retirement plan per API version.
OWASP does not use the words shadow or zombie; RFC 9727 Section 8 does, calling zombie APIs "legacy/obsolete APIs that should no longer be available", which is broader than this note's zero-traffic test.
Shadow and zombie endpoints frequently bypass perimeter defenses because they run unmonitored:
1. Forgotten Authentication Filters: Developers deploy quick debugging or migration endpoints (e.g., `POST /v1/test/export-all`) that bypass corporate OAuth 2.0 / OIDC middleware, leaving backends exposed to unauthenticated data exfiltration.
2. Zombie Legacy Versions: When teams launch `/v2/` of a resource with strict rate limiting and object-level authorization, `/v1/` often remains running on obsolete container infrastructure.
   Attackers target the zombie `/v1/` endpoint to exploit unpatched libraries, missing rate limits, and Broken Object Level Authorization (OWASP API1:2023 BOLA).
3. Shadow Parameters and Mass Assignment: Undocumented query parameters and payload fields (e.g., `role=admin`, `is_verified=true`) left active in backend models allow privilege escalation; OWASP API3:2023 Broken Object Property Level Authorization covers this as its "previously named: Mass Assignment" case.
   Path-level reconciliation cannot see this class; it needs request-body schema validation against the registered contract.

### Boundary Enforcement and Defense-in-Depth Pipeline

Enterprise estate governance requires a multi-layered boundary defense:

```
[ Inbound Client Request ]
           |
           v
[ L7 API Gateway (Envoy / Kong) ]
  |-- 1. RFC 3986 Path Normalization (Strip dot-segments, collapse duplicate slashes)
  |-- 2. Perimeter AuthN / JWT Validation
  \-- 3. Streaming Access Log Collector (Envoy ALS / Kafka)
           |
           v
[ Estate Reconciliation Engine ]
  |-- Trie Match: Match against RFC 9727 Aggregated OpenAPI Registry
  |-- Status: Shadow -> High-Cardinality Collapse -> Calculate Risk Score
  \-- Alerting: Automated PagerDuty / Jira ticket to owning service team
           |
           v
[ Automated Quarantine Policy ]
  \-- Unregistered shadow routes exceeding risk threshold (>= 8.0) 
      automatically blocked with 403 Forbidden or routed to honeytoken traps
```

### Risk Scoring Heuristics

The lab's `calculate_risk_score` is a heuristic, not a standard, and computes a score capped at 10.0 for every endpoint:
- Base Risk: `ACTIVE_DOCUMENTED` endpoints return 1.0 immediately, with no further terms.
  Every other state starts at 3.0 and adds a state term: shadow +3.0 (6.0), method drift +2.5 (5.5), zombie +1.5 (4.5), and deprecated active +0 (3.0).
- State-Changing Verbs: `POST`, `PUT`, `DELETE`, or `PATCH` add 1.5.
- Sensitive Keyword Matching: 2.0 is added once if any path segment equals one of `admin`, `debug`, `internal`, `secret`, `token`, `auth`, `impersonate`, `export`, `dump`, `private`, `v0`, `test`, `staging`, or `shadow`; the match is whole-segment, so `/admin-tools` scores 6.0, not 8.0.
- Error Anomalies: 5xx responses above 10% of requests add 1.0, and `401` plus `403` above 10% add 0.5, for any non-active state.
The test's shadow route `POST /api/v1/internal/debug/users/{id}/impersonate` with one `500` in two requests sums to 10.5 and is capped at 10.0.

## The principal's view

At staff-plus and principal engineering levels, API estate inventory is not a documentation problem; it is a fundamental architectural boundary control that governs enterprise risk, Conway's Law compliance, and capital allocation.
Without automated traffic-to-contract reconciliation, an organization's actual running API topology drifts irrecoverably from its documented architecture.
Decentralized development velocity naturally generates shadow microservices, temporary debugging endpoints that become permanent dependencies, and abandoned legacy routes that remain live because no team wants to risk breaking unknown downstream clients.

The principal engineer must reject manual cataloging initiatives and static wiki inventories.
A hand-maintained inventory goes stale with every deploy that nobody records, and RFC 9727 Section 5.4 asks Publishers to remove stale entries "as part of their API release lifecycle" for that reason.
Instead, establish a bidirectional estate synchronization loop:
1. Ingress Enforcement: Integrate RFC 9727 catalog publishing into the organization's Golden Path chassis, ensuring every deployed service automatically exposes its `/.well-known/api-catalog` endpoint upon boot.
   Link this closely to [[Golden-Path-API-Service-Templates-and-Internal-Platform-Chassis]].
2. Active Contract Governance: Connect the catalog aggregator directly to the organization's schema registry and CI/CD pipelines, enforcing lint rules and contract compatibility checks before deployment.
   Link this to [[Contract-Governance-in-Monorepos-vs-Polyrepos-Central-Schema-Registries]] and [[Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories]].
3. Traffic-Driven Deprecation: Use continuous gateway reconciliation to detect zombie routes and track client migration telemetry during multi-year migrations, replacing fear-based maintenance with telemetry-verified decommissioning.
   Link this to [[Multi-Year-API-Migrations-Strangler-Fig-Proxies-and-Client-Telemetry-Tracking]] and [[Socio-Technical-API-Ownership-Conways-Law-and-Domain-Boundary-Antipatterns]].

When deciding whether to block shadow traffic at the gateway or passively alert:
- Phase 1 (Audit): Reconcile access logs passively for 60 days to map true topology without impacting production availability.
- Phase 2 (Soft Gate): Alert owning teams via automated tickets and signal callers in-band; do not use `Warning: 299`, because RFC 9111 Section 5.5 obsoletes the `Warning` header field, and for a route being retired send `Deprecation` (RFC 9745) and `Sunset` (RFC 8594) instead.
- Phase 3 (Hard Gate): Configure the edge gateway to reject uncataloged endpoints returning `404 Not Found` or `403 Forbidden`, turning the OpenAPI catalog into an active authorization allowlist.

## Interview questions

> [!question] L5: How does RFC 9727 utilize RFC 8615 well-known URIs and RFC 9264 linksets to solve cross-domain API discovery?
>
> > [!success]- Answer
> > RFC 9727 registers the permanent well-known URI suffix `api-catalog` at `/.well-known/api-catalog` under RFC 8615 to provide a standardized discovery entry point across HTTP domains.
> > When queried with `Accept: application/linkset+json`, the server MUST return an RFC 9264 linkset as `application/linkset+json` and SHOULD add the profile parameter `https://www.rfc-editor.org/info/rfc9727` (RFC 9727 Section 4.2).
> > The linkset reuses link relations from RFC 8631, `service-desc` (Section 4.2) for machine-readable specifications like OpenAPI, `service-doc` (Section 4.1) for human documentation, and `status` (Section 5) for health, plus `item` (RFC 6573) for member APIs and `api-catalog` (RFC 9727 Sections 3 and 4.3) to nest catalogs across domains.
> >
> > Follow-up: What HTTP header must the server return when a client sends an HTTPS `HEAD` request to `/.well-known/api-catalog`? (A `Link` header with the `api-catalog` relation, RFC 9727 Section 2.)

> [!question] L5: What is the primary difference between a shadow API and a zombie API, and where do they sit in the OWASP API Security Top 10?
>
> > [!success]- Answer
> > A shadow API is an active, undocumented endpoint observed receiving production traffic that has no registered contract or governance record in the enterprise API catalog.
> > A zombie API is a documented or previously registered legacy endpoint that continues running on infrastructure but receives zero production traffic over an extended observation window.
> > OWASP does not use either word, but both fall under API9:2023 Improper Inventory Management (undocumented endpoints, and old versions "left running unpatched"); RFC 9727 Section 8 uses "zombie" for legacy or obsolete APIs that should no longer be available, whether or not they still get traffic.
> >
> > Follow-up: Why is decommission risk particularly high when analyzing zero-traffic zombie endpoints over short time windows?

> [!question] L6: Predict the output: Given a route registry containing `GET /api/v1/users/{userId}` and `GET /api/v1/users/export`, what does the trie matcher return for an incoming request `GET /api/v1/users/export`?
>
> > [!success]- Answer
> > The matcher returns the concrete operation `GET /api/v1/users/export` with an empty path parameter map.
> > OpenAPI 3.1.0 Section 4.8.8 matches concrete paths before their templated counterparts, and the lab's trie implements that by trying the exact segment first.
> > The search algorithm tests the exact match child node `export` before attempting to bind the dynamic variable `{userId}` with the string `"export"`.
> >
> > Follow-up: If a client sends `DELETE /api/v1/users/export`, what match status and allowed methods should the trie return? (The lab returns `METHOD_NOT_ALLOWED` with `allowed_methods == frozenset({"GET"})`; it does not fall back to `{userId}`.)

> [!question] L6: Debug this API: How do you identify the root cause and fix a gateway reconciliation pipeline aggregating catalogs across 50 microservices that crashes nightly with out-of-memory errors while processing access logs?
>
> > [!success]- Answer
> > The root cause is high-cardinality metric and state explosion caused by aggregating raw URL paths for uncataloged shadow requests containing variable resource identifiers.
> > When uncataloged endpoints (such as `/v1/debug/transactions/{uuid}`) receive millions of requests, storing each distinct raw path creates millions of individual entries in memory.
> > The fix is to implement a high-cardinality parameter collapse pre-filter that uses regular expressions to generalize UUIDs, numeric IDs, and cryptographic hashes into normalized template tokens (`{uuid}`, `{id}`, `{hex_id}`) prior to aggregation.
> >
> > Follow-up: How do you prevent regex collapse overhead from degrading latency on high-throughput streaming access log pipelines?

> [!question] L6: Explain how an attacker can exploit path normalization discrepancies between an edge reverse proxy and a backend ASGI application to access an internal shadow API.
>
> > [!success]- Answer
> > If an edge gateway applies routing and security policies against raw URI paths without resolving RFC 3986 dot-segments, while the backend web framework automatically resolves dot-segments, a path discrepancy vulnerability occurs.
> > An attacker crafts a request such as `GET /public/../internal/admin/keys`.
> > The gateway treats the path as starting with `/public` and permits the request past the perimeter firewall, but the backend normalizes the path to `/internal/admin/keys` and executes the unauthenticated internal endpoint.
> >
> > Follow-up: What specific CVEs have documented this path matching and traversal discrepancy?

> [!question] L7: Design an automated zero-downtime deprecation and decommission architecture for enterprise zombie APIs across 500 microservices.
>
> > [!success]- Answer
> > The architecture uses an asynchronous four-phase pipeline driven by continuous gateway telemetry.
> > First, the reconciliation engine flags registered OpenAPI routes that receive zero gateway requests across a rolling 90-day observation window as zombie candidates.
> > Second, the engine triggers automated synthetic probes to verify that the endpoint is not a low-frequency seasonal or disaster-recovery service.
> > Third, the API gateway adds `Deprecation` (RFC 9745) and `Sunset` (RFC 8594, an HTTP-date) response headers on any subsequent request, alerting stray callers; the old `Warning: 299` field is obsolete (RFC 9111 Section 5.5).
> > Fourth, after an additional 30 days with verified zero client invocations, an automated PR is opened against the service repository to delete the route handler, and the gateway answers the retired route with `410 Gone` (RFC 9110 Section 15.5.11).
> >
> > Follow-up: How do you handle zombie detection for internal service-mesh traffic that bypasses the centralized edge gateway?

> [!question] L7: How would you architect a hierarchical RFC 9727 catalog federation system for an enterprise with 200 autonomous business units across independent cloud accounts?
>
> > [!success]- Answer
> > The architecture establishes a decentralized hub-and-spoke federation model using RFC 9727 nested linkset pointers.
> > Each autonomous team or business unit deploys its own micro-catalog at `https://team.corp.internal/.well-known/api-catalog` via automated CI/CD pipeline service chassis templates.
> > The root enterprise gateway hosts a canonical catalog at `https://api.corp.internal/.well-known/api-catalog` that contains top-level organizational domain anchors with `rel="api-catalog"` links pointing to each team catalog.
> > A central governance crawler periodically crawls the root catalog, resolves child catalog links with a visited set and a depth cap it chooses (for example 5 hops, since RFC 9727 Section 4.3 sets no bound), checks the media type and the optional profile parameter, and aggregates all OpenAPI specifications into a unified enterprise schema registry.
> >
> > Follow-up: How do you prevent cyclic reference loops and network denial-of-service when federating hundreds of distributed linksets?

> [!question] L7: In a Zero-Trust architecture, what are the trade-offs between implementing gateway-enforced shadow endpoint blocking (deny-by-default) versus passive out-of-band discovery?
>
> > [!success]- Answer
> > Gateway-enforced deny-by-default guarantees that no undocumented code or backdoor can be accessed in production, eliminating OWASP API9:2023 vulnerabilities at the perimeter.
> > However, strict enforcement tightly couples deployments: if a feature team deploys code before its OpenAPI contract updates in the central gateway registry, valid client requests fail with 403 or 404 errors, directly impacting availability.
> > Passive out-of-band discovery decouples deployment velocity from governance and guarantees zero availability impact, but permits a window of exposure where newly deployed shadow routes remain exploitable until detected and manually remediated.
> > A distinguished approach begins with passive out-of-band discovery to establish baseline inventory coverage, migrates to soft-gating with alert headers, and enforces deny-by-default only on mature, high-security tier-1 domains.
> >
> > Follow-up: How does distributed tracing (W3C Trace Context) augment access-log reconciliation when identifying the internal upstream caller of an internal shadow endpoint?

## Related

Prerequisites: [[AI-Gateway-Engineering-Semantic-Caching-Provider-Fallbacks-and-Guardrail-Pipelines]]

Next: [[Running-an-API-Design-Review-Board-Lightweight-AIPs-and-Review-Checklists]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/07-Auth-and-Security]], [[Contract-Governance-in-Monorepos-vs-Polyrepos-Central-Schema-Registries]], [[Golden-Path-API-Service-Templates-and-Internal-Platform-Chassis]], [[Multi-Year-API-Migrations-Strangler-Fig-Proxies-and-Client-Telemetry-Tracking]], [[Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories]], [[Socio-Technical-API-Ownership-Conways-Law-and-Domain-Boundary-Antipatterns]]

- Lab: `labs/tests/f22_api_governance_at_organizational_scale/test_api_estate_inventory_cataloging_rfc_9727_and_shadow_api_discovery.py`

## Further reading

- [RFC 9727: api-catalog: A Well-Known URI and Link Relation to Help Discovery of APIs](https://www.rfc-editor.org/rfc/rfc9727.html): The authoritative IETF standard defining the `api-catalog` well-known URI, media type, and discovery protocol.
- [RFC 9264: Linkset: Media Types and a Link Relation Type for Link Sets](https://www.rfc-editor.org/rfc/rfc9264.html): Defines the JSON linkset model (`application/linkset+json`) used to encode RFC 9727 API catalog documents.
- [RFC 8615: Well-Known Uniform Resource Identifiers (URIs)](https://www.rfc-editor.org/rfc/rfc8615.html): Establishes the operational constraints and registration rules for `/.well-known/` path prefixes.
- [RFC 8631: Link Relation Types for Web Services](https://www.rfc-editor.org/rfc/rfc8631.html): Defines the web service link relations `service-desc`, `service-doc`, `service-meta`, and `status`.
- [RFC 8288: Web Linking](https://www.rfc-editor.org/rfc/rfc8288.html): Specifies HTTP `Link` header semantics, link relation target attributes, and context anchor models.
- [RFC 3986: Uniform Resource Identifier (URI): Generic Syntax](https://www.rfc-editor.org/rfc/rfc3986.html): Section 5.2.4 details the normative algorithm for resolving and removing dot-segments in URI paths.
- [OpenAPI Specification v3.1.0](https://spec.openapis.org/oas/v3.1.0): Section 3.2 defines path templating, and Sections 4.8.8 and 4.8.8.2 give concrete-before-templated matching and leave ambiguity to tooling.
- [OpenAPI Specification v3.2.0](https://spec.openapis.org/oas/v3.2.0): Section 4.8.2 adds the path-template ABNF that lets one segment mix literals and expressions.
- [RFC 9745: The Deprecation HTTP Response Header Field](https://www.rfc-editor.org/rfc/rfc9745.html): The standard header for announcing that a cataloged API is deprecated.
- [Envoy HTTP connection manager reference](https://www.envoyproxy.io/docs/envoy/latest/api-v3/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto): Defines `normalize_path`, `merge_slashes`, and `path_with_escaped_slashes_action`, the gateway side of path normalization.
- [OWASP API Security Top 10 - API9:2023 Improper Inventory Management](https://owasp.org/API-Security/editions/2023/en/0xa9-improper-inventory-management/): Threat models, vulnerability patterns, and security risks associated with undocumented shadow and zombie APIs.
