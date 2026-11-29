---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://martinfowler.com/bliki/StranglerFigApplication.html"
  - "https://learn.microsoft.com/en-us/azure/architecture/patterns/strangler-fig"
  - "https://learn.microsoft.com/en-us/azure/architecture/patterns/anti-corruption-layer"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://www.rfc-editor.org/rfc/rfc9745.txt"
  - "https://www.rfc-editor.org/rfc/rfc8594.txt"
  - "https://www.rfc-editor.org/rfc/rfc9457.txt"
  - "https://kubernetes.io/docs/reference/using-api/deprecation-policy/"
  - "https://kubernetes.io/docs/reference/using-api/deprecation-guide/"
  - "https://prometheus.io/docs/practices/naming/"
  - "https://www.hyrumslaw.com/"
  - "https://raw.githubusercontent.com/github/scientist/master/README.md"
  - "https://raw.githubusercontent.com/twitter/diffy/master/README.md"
  - "https://docs.python.org/3/library/ast.html"
  - "https://docs.python.org/3/whatsnew/3.13.html"
  - "https://docs.python.org/3/library/asyncio-task.html"
  - "https://libcst.readthedocs.io/en/latest/why_libcst.html"
  - "https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/route/v3/route_components.proto"
  - "https://nginx.org/en/docs/http/ngx_http_split_clients_module.html"
  - "https://github.com/Kludex/starlette/blob/1.10.0/starlette/routing.py"
  - "https://github.com/Kludex/starlette/blob/1.10.0/starlette/responses.py"
  - "https://github.com/encode/httpx/blob/0.28.1/httpx/_transports/asgi.py"
  - "https://www.rfc-editor.org/rfc/rfc9113.txt"
  - "https://www.rfc-editor.org/rfc/rfc9114.txt"
  - "https://owasp.org/API-Security/editions/2023/en/0xa9-improper-inventory-management/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa1-broken-object-level-authorization/"
  - "https://peps.python.org/pep-0701/"
  - "https://docs.python.org/3.12/whatsnew/3.12.html"
  - "https://kubernetes.io/blog/2021/07/14/upcoming-changes-in-kubernetes-1-22/"
---

# Leading Multi-Year API Migrations: Strangler Fig Gateway Routing, Per-Client Endpoint Usage Dashboards, Automated Migration Codemods, and Contract Cutover

> [!summary] Claim
> A multi-year API migration ends only when a per-client telemetry ledger proves that nobody is left on the old surface, so the work is four coupled mechanisms: a facade that moves one route at a time with a sticky per-client rollout, a dual-read comparison that measures regressions net of noise, codemods that move callers you can reach, and a cutover gate that names every caller you cannot.

Part of [API Governance at Organizational Scale](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: a facade (the Strangler Fig, Fowler 2024; Azure Architecture Center) routes each `v1` request by route stage (`legacy` -> `dual_read` -> `canary` -> `new` -> `retired`) using a stable hash of the client id, counts every call by (client, route, version), and serves the new backend through an adapter so unmigrated callers still see the old shape.
- Contract rule: the old surface is a contract that Hyrum's Law says every observable behavior of will be depended on, so "done" is defined by evidence (no `v1` caller in a quiet window longer than your slowest client cycle, a dual-read excess mismatch rate of zero), never by a date and never by the absence of tickets.
- The trap: telemetry that cannot name a caller turns the cutover into a guess; a quiet window shorter than the quarterly batch job, a client label that falls into an `__other__` bucket, or a `410 Gone` without `Cache-Control: no-store` each retire the API while somebody still depends on it.
- Portability fact: the lab ran on CPython 3.14.6 on macOS only (as of 2026-11); the pause on matrix runs means 3.12, 3.13, 3.15, and 3.15t were not run, and the codemod relies on `ast` columns being UTF-8 byte offsets, which the current Python documentation states (not checked per release).
- When not to use it: if the old API has few callers you can enumerate, email them and flip the switch; if you can afford to keep translating forever (the Stripe model, see [[Stripe-Date-Based-Versioning-and-Version-Change-Gates]]), never retire at all; a facade is transitional architecture with its own cost (Azure Architecture Center).

## Mental model

```mermaid
flowchart LR
    C["Clients<br/>(v1 and v2 callers)"] --> F["Strangler facade<br/>route table + sticky bucket"]
    F -->|"stage legacy / dual_read"| L["Legacy v1 backend"]
    F -->|"stage canary: bucket < canary_bp<br/>stage new"| A["Adapter<br/>new shape -> v1 shape"]
    A --> N["New v2 backend"]
    F -->|"v2 prefix"| N
    F -->|"stage retired"| G["410 Gone<br/>problem+json, no-store"]
    L -. "after response: shadow call" .-> D["Dual-read diff<br/>net of legacy-vs-legacy noise"]
    N -.-> D
    F --> T["Telemetry ledger<br/>client x route x version"]
    T --> X["Cutover gate<br/>blocking reasons"]
    D --> X
    M["Codemod<br/>rewrites reachable callers"] -.->|"v1 -> v2 literals"| C
```

The facade is the only component every caller crosses, so it is both the router and the sensor.
Solid arrows are the request path: a `v1` call goes to the legacy backend until the route reaches `canary`, where clients whose bucket is below `canary_bp` are served by the new backend through the adapter, and after `new` everybody is; a `v2` call always goes to the new backend; a retired `v1` call gets `410 Gone`.
Dashed arrows are the evidence path: in `dual_read` the facade answers from legacy and only afterwards replays the request against the new backend and a second legacy call, so a broken candidate never reaches the client, and every request increments the ledger.
The codemod acts on the callers rather than on the facade, shrinking the `v1` row of the ledger; the gate reads both the ledger and the diff statistics and refuses to say "safe" while either names a blocker.

## How it works

### The strangler facade

Fowler's account is that the modernization proceeds by building new behavior alongside the legacy system and moving pieces over, accepting transitional architecture because "the reduced risk and earlier value from the gradual approach outweigh its costs" (Fowler, Strangler Fig, 2024-08-22).
The Azure Architecture Center states the mechanism for APIs: a facade (proxy) intercepts requests to the legacy back end and routes them to the legacy application or to new services, initially routing most to legacy and shifting incrementally; at the end it routes everything to the new system and is then removed or kept as an adapter for legacy clients (Azure Architecture Center, Strangler Fig pattern, page dated 2026-05-29).
That page also lists the preconditions that decide whether the pattern applies at all: requests to the back end must be interceptable, you need to be able to modify the legacy system to disable migrated features, and it is a poor fit for a small system or when the original must be decommissioned quickly.

The lab facade is a pure ASGI callable, not a framework router, because it must forward arbitrary paths without owning them ([implementation](../labs/src/api_labs/f22_api_governance_at_organizational_scale/strangler_migration.py), `StranglerProxy.__call__`).
Starlette's own `Router.app` iterates its routes and takes the first `Match.FULL`, falls back to the first `Match.PARTIAL` (the `405` case), and only then, with `redirect_slashes`, toggles the trailing slash and redirects if some route matches the toggled path (starlette 1.10.0 starlette/routing.py, `Router.app`), using a `RedirectResponse` whose default status is `307` (starlette 1.10.0 starlette/responses.py, `RedirectResponse`); a facade placed in front of a Starlette or FastAPI legacy service therefore sees `307` redirects as ordinary upstream responses and must forward them untouched rather than follow them.

Each `Route` carries a legacy prefix (`/v1/orders`), a new prefix (`/v2/orders`), a `Stage`, a `canary_bp` in basis points, an optional response adapter, and optional `Deprecation` and `Sunset` instants.
Matching is by path segment (`path == prefix or path.startswith(prefix + "/")`), so `/v1/orders-archive/1` does not match `/v1/orders`; the lab test `test_unknown_path_is_404_and_not_counted` pins that.

The routing decision is the whole of `pick` (simplified excerpt):

```python
def pick(self, route: Route, version: str, client: str) -> str:
    if version == "v2":
        return "new"
    if route.stage is Stage.RETIRED:
        return "gone"
    if route.stage is Stage.NEW:
        return "new"
    if route.stage is Stage.CANARY and bucket(client, route.name, self._salt) < route.canary_bp:
        return "new"
    return "legacy"
```

Two properties matter.
First, a `v2` caller is never sent to legacy in any stage, which is what makes migrated callers immune to a rollback of the route.
Second, rollback is `set_route(route with stage=LEGACY)`: one dictionary assignment, no deploy, which is the reason the stage lives in data and not in code (compare [[Feature-Flags-Dynamic-Configuration-and-Safe-Kill-Switches-in-APIs]]).

### Sticky canary buckets

A canary that re-rolls a die per request gives one client a different backend on each call, so a client sees the legacy shape on one call and a subtly different behavior on the next, and its bug reports are not reproducible.
The lab hashes `salt|route|client` with SHA-256, takes 8 bytes as a big-endian integer, and reduces modulo 10,000 (`bucket`), so a client's bucket is a constant and the canary set at `canary_bp = 1000` is a strict subset of the set at `canary_bp = 5000` (monotonic: raising the percentage only adds clients, never swaps them; test `test_bucket_is_sticky_and_canary_is_monotonic`).
Including the route name decorrelates routes: without it the same 10 percent of clients would be the guinea pigs for every route in the migration.

The same idea is how production proxies do it.
nginx `split_clients` hashes the original string with MurmurHash2 over a 32-bit space, so 0.5 percent maps hash values 0 to 21474835 and 2 percent maps 21474836 to 107374180 (nginx docs, ngx_http_split_clients_module).
Envoy's `runtime_fraction` is the opposite design for the same job: every time the route is considered "a random number in the range [0,D) is selected", so it is per-request and not sticky, and Envoy offers `WeightedCluster` (the type of `RouteAction.weighted_clusters`) with `header_name` or `use_hash_policy` precisely to get "consistent cluster picking across multiple proxy levels" (Envoy v1.40.2 api/envoy/config/route/v3/route_components.proto, `RouteMatch.runtime_fraction`, `WeightedCluster.header_name`, `WeightedCluster.use_hash_policy`; as of 2026-11).
The consequence is a design rule: use a per-request fraction for stateless reads where flapping is harmless, and a hash of a stable client identity when the client can observe the difference.

Anonymous callers are the edge case: every request with no client id hashes to the same bucket (`unknown`), so the whole anonymous population flips at one threshold; give anonymous traffic its own explicit stage decision.

### Identifying the caller

A per-client dashboard is only as good as the client key.
The lab prefers an explicit `x-client-id` header (an organizational convention, not an IETF field), then the first `User-Agent` product token, then `unknown` (`identify_client`).
RFC 9110 Section 10.1.5 defines `User-Agent = product *( RWS ( product / comment ) )` with `product = token ["/" product-version]`, tells senders to limit it to what is necessary to identify the product, and says its purpose includes helping servers "identify the scope of reported interoperability problems", which is exactly this use; it is advisory and trivially spoofable, so it is a fallback and not an identity.
The robust key is one the platform issues: an API key id, an OAuth `client_id`, or an mTLS certificate subject, resolved by the gateway before the strangler sees the request (see [[API-Estate-Inventory-Cataloging-RFC-9727-and-Shadow-API-Discovery]] for tying that identity to an owner).

### Telemetry with a cardinality budget

Every request records `(client, route, version)` into a counter and stamps `last_seen` from an injected clock (`UsageTelemetry.record`).
The Prometheus guidance is explicit that "every unique combination of key-value label pairs represents a new time series" and that you must not use labels for dimensions with high cardinality such as user IDs or email addresses (Prometheus, Metric and label naming).
The lab therefore caps distinct client labels at `max_clients` and folds the tail into `__other__` (test `test_telemetry_caps_client_cardinality`: with a cap of 3 and 40 callers there are exactly 4 series, and `__other__` counts 37 calls).
The cap bounds memory; it also creates the main analytical hazard, covered under Pitfalls: callers in `__other__` cannot be named, so the cutover gate must treat a non-empty `__other__` on the `v1` row as a blocker, and the per-client truth must live in a log or warehouse (the canonical log line, see [[RED-and-USE-Metrics-and-OpenTelemetry-HTTP-Semantic-Conventions]]), not only in a metric.

Kubernetes ships this exact mechanism for its own API migrations, which makes it the best-documented real example.
Since v1.19 a request to a deprecated endpoint returns a `Warning` header, adds a `k8s.io/deprecated: "true"` annotation to the audit event, and sets an `apiserver_requested_deprecated_apis` gauge to 1, with labels `group`, `version`, `resource`, `subresource`, and `removed_release`, joinable to `apiserver_request_total` (Kubernetes, Deprecation Policy).
The documented query is `apiserver_requested_deprecated_apis{removed_release="1.22"} * on(group,version,resource,subresource) group_right() apiserver_request_total`, and the migration guide tells operators to "use client warnings, metrics, and audit information available in 1.19+ to locate use of deprecated APIs" (Kubernetes, Deprecated API Migration Guide).
Note what the metric does not carry: a client identity; that comes from the audit log, which is why the Kubernetes design uses a low-cardinality metric to find out that someone is calling and the audit event to find out who.

### Dual-read: measuring regression net of noise

A dual-read runs the candidate beside the control and compares.
The pattern is GitHub Scientist's: wrap the old path in `use` (the control) and the new in `try` (the candidate), where the experiment always returns the control's value, randomizes the order, measures time, compares, "swallow[s] and record[s] exceptions raised in the `try` block when overriding `raised`", and publishes (Scientist README).
Scientist also supplies the two refinements the lab keeps: `ignore` blocks for known, understood mismatches, and a `run_if` and percent-enabled switch so the experiment can be turned off.
Twitter's Diffy adds the idea that makes the numbers trustworthy: it multicasts each request to a candidate, a primary running known-good code, and a secondary running the same known-good code, then compares candidate against primary (raw differences) and primary against secondary (non-deterministic noise); "if these measurements are roughly the same, then Diffy determines that there is nothing wrong" (Diffy README; the repository is archived, and the original author maintains Opendiffy).
Scientist's README gives the same calibration in its own terms: to account for false negatives from conditions outside the change, start with an experiment in which both `try` and `use` invoke the control method, then introduce the candidate (Scientist README).

The lab implements both ideas in `StranglerProxy._shadow`, run after the client response has been sent:

- The legacy response goes to the client first; the shadow is an `asyncio` task, kept in a set because "the event loop only keeps weak references to tasks" and an unreferenced task "may get garbage collected at any time" (Python docs, asyncio-task, `create_task`), and bounded by `asyncio.timeout` (Python docs, `asyncio.timeout`).
- The candidate and a second legacy call both run; `DualReadStats.excess_rate()` is the candidate mismatch rate minus the legacy-vs-legacy noise rate, floored at zero, and `ready(min_samples)` also requires `candidate_errors == 0`.
- Only safe methods are shadowed (`GET`, `HEAD`, `OPTIONS`, three of the four methods RFC 9110 Section 9.2.1 defines as safe; `TRACE` is the fourth and a facade has no reason to replay it), because replaying `POST` against a second backend duplicates its effects; the comparison of mutating endpoints needs a different design (a read-back of resulting state, or a sandbox with its own database).
- Each shadow call replays the client's own method, so a `HEAD` is compared against `HEAD` (test `test_dual_read_replays_the_client_method_not_get`; the first draft replayed every shadowed method as `GET`).
- Status is compared first (`$status`), then JSON structurally with paths (`diff_json`), where `True` never equals `1` and `1` equals `1.0` (JSON has one number type; Python has three), and `ignore_paths` removes known-volatile fields such as timestamps.

The adapter matters here: when the route has `to_legacy_shape`, the candidate body is passed through it before comparison, so the diff measures whether the adapter and the new backend together reproduce the old contract, which is the claim you are about to make to every unmigrated caller.
The Kubernetes migration guide is a catalogue of what such a diff finds: moving `Deployment` from `extensions/v1beta1` to `apps/v1` changed defaults (`spec.progressDeadlineSeconds` now defaults to 600 seconds, `spec.revisionHistoryLimit` to 10, and `maxSurge` and `maxUnavailable` to 25 percent) and made `spec.selector` required and immutable, none of which a schema diff of field names shows (Kubernetes, Deprecated API Migration Guide).

### Adapters and the anti-corruption layer

When the new backend serves a `v1` caller, an adapter translates the new response into the old shape (`to_legacy_shape`) and the facade rewrites the path prefix.
The Azure Architecture Center names this the Anti-Corruption Layer and gives the discipline: decide up front whether it is permanent or retired after the migration, plan observability with correlation IDs and structured logging for translation failures, and, where the two systems differ little semantically, "focus the anti-corruption layer on translation logic" and "avoid placing business rules or orchestration in the layer" (Azure Architecture Center, Anti-corruption Layer pattern, page dated 2026-05-28).
Kubernetes encodes the same constraint as a rule for API objects: "API objects must be able to round-trip between API versions in a given release without information loss" (Kubernetes Deprecation Policy, Rule #2), which is the test of whether your adapter is lossless: a new field with no `v1` representation must be representable (an annotation, in Kubernetes' words) or the `v1` caller silently loses it.

### Signals to clients

While `v1` is served, the facade adds `Deprecation: @<unix-seconds>` and `Sunset: <HTTP-date>` to `v1` responses only (`test_v1_responses_carry_deprecation_and_sunset_but_v2_does_not`).
RFC 9745 Section 2.1 says the `Deprecation` value "MUST be a Date as per Section 3.3.7 of [RFC9651]", Section 4 says the `Sunset` timestamp "MUST NOT be earlier than" the `Deprecation` timestamp, and Section 5 says "the act of deprecation does not change any behavior of the resource" (RFC 9745 Sections 2.1, 4, and 5); RFC 9745 Section 3 defines the `deprecation` link relation type, and Section 3.1 shows it in a `Link` field pointing at documentation.
The consequence is the premise of the whole note: the signals are hints that only change behavior if a human reads them, so they never substitute for the ledger; the full treatment and the brownout rehearsal are in [[Deprecation-Header-RFC-9745-and-Sunset-Header-RFC-8594]] and [[Brownout-Schedules-Per-Client-Usage-Telemetry-and-Safe-Sunsetting]], and this note covers the campaign that those mechanisms serve.

### Codemods: migrating the callers you can reach

Telemetry tells you who is calling; a codemod changes the code of those who live in repositories you can open.
The lab codemod uses the standard library `ast` module to find string constants that start with the legacy prefix, then splices the replacement into the original bytes (`migrate_source`), instead of `ast.unparse`, because a round trip through the AST loses comments and formatting: LibCST's own motivation is that the AST is lossy, so from it alone the original source cannot be reprinted, "the comment we left at the line is gone", and whitespace between arguments is lost, which is why it provides a lossless concrete syntax tree (LibCST, Why LibCST).
The old route to this problem, `lib2to3` and the `2to3` tool, no longer exists: Python 3.13 removed them, deprecated since 3.11 (What's New in Python 3.13, Removed).

The detail that bites is the position model.
`ast` nodes carry `lineno`, `col_offset`, `end_lineno`, and `end_col_offset`, where the columns "are the corresponding UTF-8 byte offsets of the first and last tokens", recorded "because the parser uses UTF-8 internally", and the end positions are optional (Python docs, ast).
A codemod that slices the decoded `str` by `col_offset` therefore corrupts any line with non-ASCII text before the literal; the lab encodes each line and splices bytes (test `test_codemod_uses_utf8_byte_offsets_on_lines_with_non_ascii_text`).
Simplified excerpt of the splice step:

```python
raw = encoded[node.lineno - 1][node.col_offset : node.end_col_offset]
index = raw.find(legacy_prefix.encode())
if index < 0:
    manual.append(node.lineno)        # escapes, or implicit concatenation
    continue
start = node.col_offset + index
edits.append((node.lineno - 1, start, start + len(needle), new_prefix.encode()))
```

Rules the lab enforces, each with a test: bare string statements (docstrings, and any other string-expression statement) are skipped, including one whose text starts with the legacy prefix; a literal that spans lines (implicit concatenation) or whose raw text does not contain the prefix (an escape like `"\x2fv1/orders"`) is not edited but reported by line number in `CodemodResult.manual`; edits apply in reverse order so earlier offsets stay valid; the transform is idempotent (a second run rewrites 0) and its output must compile.
What a literal-rewrite codemod cannot do is as important: it cannot follow a prefix built at runtime (`base + "/orders"`), cannot know that `/v1/orders` in a test fixture should stay, and cannot change what the response means (Kubernetes makes the same point about its own `kubectl convert`: because it is "a mechanical conversion, you might need to go in and change the manifest to adjust defaults", Kubernetes blog, 2021-07-14), so it handles the mechanical cases and its `manual` list becomes the human work queue, per owner, from the estate inventory.
Ship the codemod as pull requests per repository through the existing review path, and gate the new calls with the lint rollout in [[Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories]] so new code cannot reintroduce `v1`.

### The cutover gate

`cutover_blockers` returns the reasons the legacy surface cannot be retired and an empty list only when all hold: the route stage is `new`, the dual-read is clean (`ready(min_samples)`), and no client appears in the `v1` ledger with `last_seen` inside the quiet window.
It returns names, not a boolean: "client mobile-ios called v1 in the last 3600s" is a work item with an owner, and a gate that only says "no" gets bypassed (test `test_cutover_blockers_name_clients_and_clear_after_quiet_window`).
The retired state answers `410 Gone` with `application/problem+json` and `Cache-Control: no-store`.
RFC 9110 Section 15.5.11 says `410` "indicates that access to the target resource is no longer available at the origin server and that this condition is likely to be permanent", falls back to `404` when permanence is unknown, and "is heuristically cacheable"; the `no-store` keeps a cache from serving the failure after a rollback (a `308 Permanent Redirect` is also heuristically cacheable, RFC 9110 Section 15.4.9, and a redirect is the wrong tool here because it tells clients the old URI maps to the new one when the representations differ).
The body follows RFC 9457: `application/problem+json`, with `type` defaulting to `about:blank` (RFC 9457 Section 4.2.1), and a `title` that matches the status phrase.

### Intermediary hygiene

A facade is an HTTP intermediary and inherits the obligations.
RFC 9110 Section 7.6.1 requires an intermediary to parse `Connection` and remove every header named in it before forwarding, and Section 7.6.3 requires a proxy to send `Via` and each hop to append its own entry, so the lab strips a fixed hop-by-hop set plus the headers nominated by `Connection` (`_connection_options`), recomputes `Content-Length` after httpx has decoded the body, and sets `Via: 1.1 strangler` (test `test_proxy_strips_hop_by_hop_headers_and_appends_via`, which found a gap in the first draft: only the fixed list was stripped).
It buffers the request body up to `max_body` and answers `413` before any upstream call (`test_oversized_body_is_rejected_before_any_upstream_call`).
The multi-tier desync hazards that a second proxy layer adds are in [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]], and timeout and retry stacking across the facade and the upstream in [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]].

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Kubernetes beta API: time to removal after deprecation | no longer served 9 months or 3 minor releases after deprecation, whichever is longer | Kubernetes Deprecation Policy, Rule #4a (as of 2026-11) |
| Kubernetes GA API versions | may be deprecated but must not be removed within a major version | Kubernetes Deprecation Policy, Rule #4a (as of 2026-11) |
| Kubernetes release cadence used in the policy's example | about 4 months, 3 per year | Kubernetes Deprecation Policy (as of 2026-11) |
| Kubernetes user-facing CLI element, GA | must work 12 months or 2 releases after announced deprecation, whichever is longer | Kubernetes Deprecation Policy, Rule #5a (as of 2026-11) |
| Kubernetes stable metric | must function 3 releases or 9 months after announced deprecation, whichever is longer; the STABLE class itself must function at least 4 releases or 12 months (Rule #11a) | Kubernetes Deprecation Policy, Rule #11b (as of 2026-11) |
| Kubernetes deprecated-API telemetry available | from v1.19: `Warning` header, audit annotation `k8s.io/deprecated`, `apiserver_requested_deprecated_apis` | Kubernetes Deprecation Policy (as of 2026-11) |
| nginx `split_clients` hash space | MurmurHash2, 0 to 4294967295; 0.5 percent is values 0 to 21474835 | nginx docs, ngx_http_split_clients_module |
| Lab bucket space | 10,000 buckets (basis points), SHA-256 first 8 bytes modulo 10,000 | lab `bucket` |
| Lab cardinality cap in tests | 3 client labels plus `__other__`: 4 series for 40 callers | lab test, CPython 3.14.6, macOS arm64 |
| Lab suite | 24 tests, 0.37 s wall time (one run, as reported by pytest) | `uv run --frozen pytest <test file> -v`, CPython 3.14.6, pytest 9.2.0, macOS 27.3 (Darwin 27.3.0) arm64 |
| Series upper bound for the ledger | `(max_clients + 1) x routes x 2 versions` | lab design, `UsageTelemetry` |
| Time to retire a surface | no universal figure exists in any source read for this note; it is set by the slowest client release cycle, which you must measure from your own ledger | n/a |

Read the Kubernetes rows as an existence proof of deliberate numbers, not as a recommendation: its budget is tuned for operators who upgrade a few times a year, and a public API with mobile apps needs the slowest app-store adoption curve you observe, not a copied constant.
The series bound is the practical one: at 100 labels, 40 routes, and 2 versions the facade emits at most 8,080 series for this one counter, which is fine, whereas an uncapped client label is bounded only by your customer count.

## Portability

| Dimension | Result | Evidence |
|---|---|---|
| CPython 3.14.6 on macOS arm64 | all 24 lab tests pass | ran: `uv run --frozen pytest <test file> -v`, 24 passed in 0.37 s, macOS 27.3 (Darwin 27.3.0) |
| CPython 3.12, 3.13, 3.15, 3.15 free-threaded | not run (matrix runs paused by the user's instruction of 2026-11-11) | no claim; the lab needs `type` aliases, `StrEnum`, and `asyncio.timeout`, so 3.12 is the floor in `requires-python` |
| `ast` columns are UTF-8 byte offsets | stated for the documented API, no version qualifier | Python docs, ast (the lab proves it only on 3.14.6) |
| Rewriting an f-string literal (`f"/v1/orders/{name}/items"`) | the lab test passes on 3.14.6 only; f-string tokenization and parsing were rewritten in 3.12 (PEP 701), the lab's floor, but no source read for this note states what `ast` reports for the constant pieces inside a `JoinedStr` on 3.12, 3.13, or 3.15, so no cross-version claim is made | ran on 3.14.6; PEP 701 (Status Final, Python-Version 3.12) and What's New in Python 3.12 (PEP 701 section) read, neither specifies those node positions |
| `lib2to3` | removed in 3.13 | What's New in Python 3.13, Removed |
| Uvicorn, Hypercorn, Granian | not run; the facade is a pure ASGI callable using only `scope`, `receive`, `send` | no claim about server differences; `http.disconnect` and body streaming were not exercised |
| HTTP/1.1, HTTP/2, HTTP/3 | not run; the facade removes connection-specific headers and recomputes length | RFC 9110 Section 7.6.1 for HTTP/1.1 semantics; HTTP/2 forbids connection-specific fields and allows `TE` only as `trailers` (RFC 9113 Section 8.2.2), HTTP/3 forbids them too (RFC 9114 Section 4.2); the deprecation signals are ordinary fields in every version, see [[Deprecation-Header-RFC-9745-and-Sunset-Header-RFC-8594]] |
| httpx 0.28.1 `ASGITransport` | awaits the whole ASGI call before returning, so work scheduled with `create_task` is not finished when the response object returns | httpx 0.28.1 `httpx/_transports/asgi.py`, `ASGITransport.handle_async_request`; the lab calls `drain()` |
| Starlette 1.10.0 | `Router.app` first `Match.FULL` wins, partial match used for `405`, slash redirect otherwise | starlette 1.10.0 `starlette/routing.py`, `Router.app` (read in the pinned venv) |

## Worked example

Code: [implementation](../labs/src/api_labs/f22_api_governance_at_organizational_scale/strangler_migration.py), [test](../labs/tests/f22_api_governance_at_organizational_scale/test_multi_year_api_migrations_strangler_fig_proxies_and_client_telemetry_tracking.py).
The lab wires two in-process ASGI upstreams (a `v1` app returning `{"id", "total", "ok", "served_at"}` and a `v2` app returning `total_cents`) behind the facade with `httpx.ASGITransport`, no sockets.
Simplified excerpt of the dual-read comparison, the part that turns "looks fine" into a number:

```python
stats.samples += 1
diffs = _compare(legacy_status, legacy_payload, cand.status_code, shaped, route.ignore_paths)
if diffs:
    stats.mismatches += 1
    stats.by_path.update(diffs)
if self._noise:
    stats.noise_samples += 1
    if _compare(legacy_status, legacy_payload, twin.status_code, twin.content, route.ignore_paths):
        stats.noise_mismatches += 1
```

What the tests prove, by name:

- `test_canary_serves_each_client_consistently_from_one_backend`: 60 clients x 3 rounds, every client gets the same backend each time, and the split equals `bucket(client) < 5000`.
- `test_noise_baseline_separates_volatile_fields_from_real_regressions`: with no `ignore_paths`, `served_at` differs between every pair, so 10 of 10 candidate comparisons mismatch and 10 of 10 legacy-vs-legacy comparisons mismatch; `excess_rate()` is 0.0 and the route is `ready`.
- `test_dual_read_detects_divergence_and_reports_the_path`: an adapter that corrupts `total` produces 4 of 4 mismatches, all attributed to `$.total`, and the route is not ready.
- `test_failing_candidate_never_changes_the_client_response`: the candidate raises, the client still gets `200`, `candidate_errors == 1`, and `ready` is false even with `min_samples=0`.
- `test_dual_read_never_shadows_unsafe_methods`: `POST` and `DELETE` produce no candidate call.
- `test_dual_read_replays_the_client_method_not_get`: a client `HEAD` reaches the candidate as `HEAD` and legacy twice as `HEAD`, and yields one sample.
- `test_codemod_rewrites_literals_preserves_comments_and_skips_docstrings`: 5 rewrites, both docstrings untouched (one starts with `/v1/orders`, so the skip rule is what protects it), trailing comments preserved, and the implicit-concatenation literal on line 8 reported in `manual`.

Captured run (command `cd labs && uv run --frozen pytest tests/f22_api_governance_at_organizational_scale/test_multi_year_api_migrations_strangler_fig_proxies_and_client_telemetry_tracking.py -v`; CPython 3.14.6, pytest 9.2.0, macOS 27.3 (Darwin 27.3.0) arm64; test ids shortened to the function name and the percentage column removed):

```text
collected 24 items
test_bucket_is_sticky_and_canary_is_monotonic PASSED
test_identify_client_prefers_explicit_header_then_user_agent_product PASSED
test_diff_json_distinguishes_bool_from_int_and_reports_paths PASSED
test_telemetry_caps_client_cardinality PASSED
test_legacy_stage_routes_to_v1_and_counts_per_client_and_version PASSED
test_canary_serves_each_client_consistently_from_one_backend PASSED
test_new_backend_serving_v1_caller_gets_legacy_shape_and_path_rewrite PASSED
test_retired_v1_answers_410_no_store_but_v2_still_works PASSED
test_proxy_strips_hop_by_hop_headers_and_appends_via PASSED
test_v1_responses_carry_deprecation_and_sunset_but_v2_does_not PASSED
test_oversized_body_is_rejected_before_any_upstream_call PASSED
test_unknown_path_is_404_and_not_counted PASSED
test_dual_read_returns_legacy_and_counts_clean_comparisons PASSED
test_dual_read_detects_divergence_and_reports_the_path PASSED
test_noise_baseline_separates_volatile_fields_from_real_regressions PASSED
test_failing_candidate_never_changes_the_client_response PASSED
test_dual_read_never_shadows_unsafe_methods PASSED
test_dual_read_replays_the_client_method_not_get PASSED
test_stats_are_not_ready_without_samples PASSED
test_cutover_blockers_name_clients_and_clear_after_quiet_window PASSED
test_codemod_rewrites_literals_preserves_comments_and_skips_docstrings PASSED
test_codemod_uses_utf8_byte_offsets_on_lines_with_non_ascii_text PASSED
test_codemod_is_idempotent_and_output_still_parses PASSED
test_codemod_reports_escaped_literals_for_manual_review PASSED
============================== 24 passed in 0.37s ==============================
```

Honest scope: these tests were not mutation-checked (that step is paused), so "every test fails if its behavior were absent" is a design intent here, not a demonstrated property; the independent review found two gaps by reading the code (the shadow replayed `HEAD` and `OPTIONS` as `GET`, and the docstring-skip test used a docstring that did not start with the prefix, so it passed without the rule), and both now have tests; two tests were corrected during development because their expected numbers were wrong (legacy sees 10 calls, not 15, in a 5-request dual-read, and the codemod fixture has 5 rewrites plus 1 manual literal), which is a reminder to derive expectations from the mechanism, not from the output.

## Pitfalls

> [!warning] Quiet window shorter than the slowest client cycle
> Trigger: the gate uses "no `v1` traffic for 7 days" and a partner runs a monthly or quarterly reconciliation job.
> Symptom: the ledger is clean, you retire, and the job fails on its next run with a `410`, discovered weeks later and attributed to the platform team.
> Fix: derive the quiet window from the longest observed gap between calls per client (the ledger holds `last_seen`), take the maximum over clients you cannot contact, and brown out first (see [[Brownout-Schedules-Per-Client-Usage-Telemetry-and-Safe-Sunsetting]]).
> Kubernetes documents the same rehearse-then-revert move for its own removals: operators start `kube-apiserver` with `--runtime-config=<group>/<version>=false` to switch the deprecated beta APIs off before the upgrade, test their clients, and revert if needed (Kubernetes blog, "Kubernetes API and Feature Removals In 1.22", 2021-07-14; guidance, not a postmortem).

> [!warning] Callers hidden in the cardinality tail
> Trigger: the label cap folds the 101st distinct client into `__other__`, and the gate looks only at named clients.
> Symptom: dashboards show three laggards while an unnamed long tail still calls `v1`.
> Fix: treat any `__other__` on the `v1` row as a blocker, join the metric to a warehouse log by client id, and size the cap to the number of clients you can act on (Prometheus guidance on cardinality).

> [!warning] Hyrum's Law: the shape you did not promise
> Trigger: the new backend returns the same fields in a different order, a different default, or a different error text.
> Symptom: dual-read passes on schema and a customer breaks on key order, the `404` versus `410` distinction, or a changed default; the Kubernetes `Deployment` migration changed `maxSurge` and `maxUnavailable` defaults while keeping the field names (Kubernetes migration guide), and Hyrum's statement is that with enough users "all observable behaviors of your system will be depended on by somebody" (hyrumslaw.com).
> Fix: compare status, headers you care about, and value-level behavior in dual-read, list what you deliberately ignore in `ignore_paths` and review that list as a contract change.

> [!warning] Dual-read that mutates or doubles load
> Trigger: shadowing every method, or shadowing at 100 percent during peak.
> Symptom: duplicate writes, a candidate that melts a shared database, or a legacy backend whose load rose 2x from the noise twin (the lab issues two extra calls per shadowed read).
> Fix: shadow safe methods only (RFC 9110 Section 9.2.1), sample, give the candidate its own data stores, and see [[Shadow-Traffic-Dark-Launches-and-Request-Mirroring-at-the-Gateway]].

> [!warning] A `410` that a cache remembers
> Trigger: serving the retired response without `Cache-Control: no-store`.
> Symptom: after a rollback the surface works at the origin but a shared cache keeps replaying `410`, because the response is heuristically cacheable (RFC 9110 Section 15.5.11).
> Fix: set `no-store`, and rehearse with the brownout windows before the permanent flip.

> [!warning] Codemod that corrupts non-ASCII lines
> Trigger: slicing a decoded `str` with `col_offset`.
> Symptom: replacement text lands a few characters off on any line with accented text before the literal, and the rewritten file may still parse.
> Fix: splice on the UTF-8 encoded line (Python docs, ast), and run the output through `compile` in CI; the lab test pins the byte-offset behavior on one non-ASCII line (not mutation-checked).

> [!warning] Calling `v1` "deprecated" without a campaign
> Trigger: adding `Deprecation` and `Sunset` headers and waiting.
> Symptom: nothing changes, because RFC 9745 Section 5 says deprecation changes no behavior and few clients parse the header.
> Fix: pair the signal with owner-addressed outreach from the ledger, codemod pull requests, and an announced brownout.

## Security and robustness

- Client identity is attacker-influenced: `x-client-id` and `User-Agent` are caller-supplied, so an abusive caller can claim to be any partner and, worse, can open distinct fake ids until the label cap is full, pushing real clients into `__other__` where they cannot be named; the control is deriving the label from an authenticated credential issued by you, not from a header.
- The legacy surface itself is the risk OWASP API9:2023 Improper Inventory Management names: "Lack of assets inventory and retirement strategies leads to running unpatched systems", and attackers "may exploit deprecated endpoints available in old API versions" (OWASP API Security Top 10 2023, API9), which is why the campaign has to end in removal rather than in a facade nobody owns.
- Facade authorization must not weaken: the strangler forwards `Authorization` and the cookies unchanged, so the new backend must make the same authorization decision for the same principal (OWASP API1:2023 Broken Object Level Authorization is the failure when a new service rebuilds object checks); the dual-read should include a denial case (`403` and `404`) for each route, since status equality is part of the comparison.
- The shadow path is a confused-deputy risk: replaying a caller's credentials against a candidate that logs request headers can leak tokens into new log pipelines; strip or redact in the candidate and keep the candidate on the same trust zone.
- The facade is a single point of failure and a bottleneck candidate (Azure Architecture Center): keep its logic data-driven and small, set explicit timeouts and a retry budget per upstream (the lab sets only the shadow timeout, and a production facade needs more), and fail closed to `legacy` if route configuration cannot be loaded.
- Request bodies are buffered up to `max_body` and rejected with `413` before any upstream call; a streaming facade needs a different design, and chunked request bodies with trailers are not handled by this lab.
- The lab's single hop-by-hop set also drops a request's `Content-Encoding` while forwarding the body unchanged, which is right for the decoded response but would mislabel a compressed request body; a production facade keeps `Content-Encoding` on requests and strips it only where it decodes.
- A permanent redirect is the wrong cutover: `308` is heuristically cacheable and tells clients the old URI is replaced (RFC 9110 Section 15.4.9), which is false while representations differ.
- Robustness of the evidence: `DualReadStats` returns an excess rate of 1.0 with zero samples, so an empty experiment is never "clean", and `ready` requires zero candidate errors, so a crashing candidate cannot pass by producing no comparisons.

## The principal's view

A migration is a product with a customer base, a schedule, and a budget, and the principal's decisions are about scope and honesty of evidence, not about the proxy.
First, decide whether to migrate at all: the Azure page itself lists small systems and "need to fully decommission the original solution quickly" as poor fits, and a date-versioned model that translates old versions indefinitely, as in [[Stripe-Date-Based-Versioning-and-Version-Change-Gates]], trades the migration for permanent adapter cost; choose by comparing the run cost of the legacy surface plus the risk it carries against the campaign cost.
Second, fund the sensor before the first route moves: the per-client ledger, the owner mapping from [[API-Estate-Inventory-Cataloging-RFC-9727-and-Shadow-API-Discovery]], and the dual-read harness are the deliverable that lets leadership ask "who is left" and get names; without them the schedule is a hope.
Third, set the contract of the contract: published stages, the quiet-window rule, who may extend a date, and what a customer receives (codemod pull request, adapter, extended sunset) so that escalation is routine and not political; the ownership and Conway's Law side of that is in [[Socio-Technical-API-Ownership-Conways-Law-and-Domain-Boundary-Antipatterns]].
Fourth, plan the end state on day one: either remove the facade (the Azure page ends the migration by removing the facade and reconfiguring clients to talk directly to the new system) or keep it as a permanent adapter for legacy clients, but never let a transitional facade become unowned infrastructure; put its removal in the same backlog as the legacy removal.
Different tools win elsewhere: for an internal API with a dozen known callers, a coordinated release is cheaper than a facade; for a protocol change (REST to gRPC), the facade becomes a translating gateway and the dual-read compares decoded messages, which belongs with [[API-Gateway-Architecture-Responsibilities-and-Anti-Patterns]]; for data-layer migrations, apply the Azure pattern's database variant (an ETL load into a per-domain database, change data capture to keep it in sync, and a consistency check before that domain's cutover) before moving the API.

## Interview questions

> [!question] L5: Why does a canary route use a hash of the client id instead of a random draw per request?
>
> > [!success]- Answer
> > A per-request draw sends one client to both backends, so the client sees two behaviors and its bugs are not reproducible.
> > A hash gives each client a constant bucket, so a client is either in the canary or not.
> > Raising the percentage then only adds clients, because the set at 10 percent is a subset of the set at 50 percent.
> > Include the route name in the hash input so the same clients are not the canary for every route.
> >
> > Follow-up: What happens to clients with no identity, and what would you do about them?

> [!question] L5: Why can the dual-read shadow only `GET`, `HEAD`, and `OPTIONS`?
>
> > [!success]- Answer
> > Those are safe methods (RFC 9110 Section 9.2.1, which also lists `TRACE`), so the client requests no state change and replaying them against a second backend is expected to cause none.
> > Replaying a `POST` would perform the effect twice, once for the control and once for the candidate.
> > Mutating endpoints need a different check, such as comparing the resulting state read back from each system's own isolated store.
> >
> > Follow-up: A `GET` that triggers a side effect, such as marking a message read, is allowed by the method rules; what do you do?

> [!question] L6: Your dual-read shows a 3 percent mismatch rate; how do you decide whether the candidate is wrong?
>
> > [!success]- Answer
> > Compute the noise rate by comparing legacy against a second legacy call, as Diffy does with its primary and secondary instances.
> > If legacy disagrees with itself 3 percent of the time, the excess is zero and the mismatches are non-determinism such as timestamps or ordering.
> > Then look at `by_path`: a few paths explain nearly all mismatches, and each is either added to `ignore_paths` with a written reason or fixed in the adapter.
> > The route is ready only when the excess rate is zero over at least `min_samples` and the candidate had no errors.
> >
> > Follow-up: The noise twin doubles load on legacy; how would you reduce that cost without losing the baseline?

> [!question] L6: Predict the output.
> ```python
> diff_json({"a": 1, "b": [1, 2]}, {"a": True, "b": [1]})
> ```
>
> > [!success]- Answer
> > The result is `['$.a', '$.b.length']`.
> > `bool` is checked before numbers, so `1` versus `True` is a mismatch at `$.a` even though `1 == True` in Python.
> > Lists of different lengths report a single `$.b.length` path and stop descending.
> > This was run in the lab environment on CPython 3.14.6.
> >
> > Follow-up: Why is JSON `1` versus `1.0` treated as equal here, and when would that be wrong?

> [!question] L6: Debug this API: the dashboard showed no `v1` callers for 30 days, you retired `/v1/reports`, and a partner's quarterly job now fails with `410`; what went wrong, and what do you change?
>
> > [!success]- Answer
> > The quiet window (30 days) was shorter than the partner's call cycle (about 90 days), so the ledger could not contain them.
> > Change the rule so the window is at least the longest gap between calls for any client you cannot contact, ask the partner list owners directly, and require a brownout that is longer than the slowest cycle.
> > Also check whether the partner was in `__other__` or `unknown` because of the label cap or a missing client id.
> > Short term, roll the route back by setting its stage to `legacy`, which is a configuration change, and confirm the `410` was sent with `no-store` so no cache keeps replaying it.
> >
> > Follow-up: How do you find such low-frequency callers before the retirement date?

> [!question] L6: A teammate's codemod rewrites call sites with `ast.unparse`; what is wrong, and how would you fix it?
>
> > [!success]- Answer
> > `ast.unparse` regenerates source from the tree, which drops comments and original formatting, so the diff touches every line and deletes comments.
> > Either use a lossless tree such as LibCST or locate nodes with `ast` and splice the original text.
> > If you splice, remember that `col_offset` and `end_col_offset` are UTF-8 byte offsets, so slice the encoded line.
> > Skip docstrings, report literals you could not edit, make the transform idempotent, and compile the output in CI.
> >
> > Follow-up: What kinds of call sites can no literal-based codemod migrate?

> [!question] L7+: Design the exit criteria for retiring a public `v1` API with 4,000 clients, 200 of which you cannot identify.
>
> > [!success]- Answer
> > Define evidence, not a date: stage `new`, dual-read excess rate zero over a sample large enough to cover every route and error path, and no `v1` call from a named client inside a quiet window set by the slowest observed cycle.
> > For the 200 unidentified, you have three options: make identity mandatory on `v1` by a dated change that returns `400` for no credential, accept them as a known risk with a long brownout schedule, or leave a permanent adapter.
> > Publish the stages, the rule for extending a date, and the owner of each exception.
> > Run announced brownouts that use the same response as the final cutover, then flip.
> > Keep the rollback as a data change and keep it until the legacy backend is actually deleted.
> >
> > Follow-up: Who has the authority to extend the date, and what stops the campaign from sliding forever?

> [!question] L7+: When is the Strangler Fig facade the wrong choice?
>
> > [!success]- Answer
> > When you cannot intercept requests, cannot change the legacy system to disable migrated features, the system is small enough to replace at once, or you must decommission quickly (Azure Architecture Center, Strangler Fig pattern).
> > It is also wrong when the real cost is a data model migration: the facade moves requests, and the shared database still couples both systems, so extract the data first with change data capture and validate before routing.
> > And when permanent version translation is cheaper than a campaign, as with date-versioned APIs, build the translation layer and never retire.
> >
> > Follow-up: How do you keep a transitional facade from becoming a permanent unowned dependency?

> [!question] L7+: Argue for and against putting per-client labels in a Prometheus counter.
>
> > [!success]- Answer
> > For: it gives the live dashboard that names laggards and drives outreach, and it is cheap at tens or hundreds of clients.
> > Against: every unique label combination is a new time series, and the Prometheus guidance is not to use unbounded dimensions such as user IDs.
> > So cap the label set and fold the tail, but then the tail is unnamed, so the evidence for cutover must come from a log or warehouse that keeps the full client id.
> > Kubernetes follows this split: a low-cardinality metric says that deprecated calls exist, and the audit log says who made them.
> >
> > Follow-up: How would an attacker degrade the dashboard, and what prevents it?

## Related

Prerequisites: [[Contract-Governance-in-Monorepos-vs-Polyrepos-Central-Schema-Registries]]

Next: [[Public-Developer-Platform-Engineering-Sandboxes-Docs-and-Changelog-Automation]]

See also: [[Brownout-Schedules-Per-Client-Usage-Telemetry-and-Safe-Sunsetting]], [[Deprecation-Header-RFC-9745-and-Sunset-Header-RFC-8594]], [[Shadow-Traffic-Dark-Launches-and-Request-Mirroring-at-the-Gateway]], [[Zero-Downtime-Blue-Green-Canary-and-Cell-Based-API-Deployments]], [[API-Versioning-Strategies-URI-Header-Media-Type-and-Channel-AIP-185]], [[Anatomy-of-Breaking-Changes-in-HTTP-and-JSON-APIs]], [[Additive-Schema-Evolution-and-Tolerant-Reader-Patterns]], [[Stripe-Date-Based-Versioning-and-Version-Change-Gates]], [[API-Estate-Inventory-Cataloging-RFC-9727-and-Shadow-API-Discovery]], [[Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories]], [[Socio-Technical-API-Ownership-Conways-Law-and-Domain-Boundary-Antipatterns]], [[Feature-Flags-Dynamic-Configuration-and-Safe-Kill-Switches-in-APIs]], [[API-Gateway-Architecture-Responsibilities-and-Anti-Patterns]], [[RED-and-USE-Metrics-and-OpenTelemetry-HTTP-Semantic-Conventions]], [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]], [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]]

- Lab: `labs/tests/f22_api_governance_at_organizational_scale/test_multi_year_api_migrations_strangler_fig_proxies_and_client_telemetry_tracking.py`

## Further reading

- [Strangler Fig](https://martinfowler.com/bliki/StranglerFigApplication.html) (Martin Fowler, 2024): the origin of the metaphor and the four activities of incremental modernization.
- [Strangler Fig pattern](https://learn.microsoft.com/en-us/azure/architecture/patterns/strangler-fig) (Azure Architecture Center): the facade mechanics, preconditions, and when the pattern does not fit.
- [Anti-corruption Layer pattern](https://learn.microsoft.com/en-us/azure/architecture/patterns/anti-corruption-layer) (Azure Architecture Center): scope and permanence of the adapter.
- [Kubernetes Deprecation Policy](https://kubernetes.io/docs/reference/using-api/deprecation-policy/): numeric lifetimes, round-tripping, and the deprecated-API metric, warning, and audit annotation.
- [Kubernetes Deprecated API Migration Guide](https://kubernetes.io/docs/reference/using-api/deprecation-guide/): a catalogue of the behavioral changes hidden inside a version bump.
- [Hyrum's Law](https://www.hyrumslaw.com/): why a documented contract is not the real contract.
- [Scientist README](https://raw.githubusercontent.com/github/scientist/master/README.md): control and candidate experiments, `ignore`, `run_if`, and publishing.
- [Diffy README](https://raw.githubusercontent.com/twitter/diffy/master/README.md): candidate, primary, and secondary instances and the noise baseline.
- [Prometheus metric and label naming](https://prometheus.io/docs/practices/naming/): the cardinality caution behind the label cap.
- [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html): Sections 7.6.1, 7.6.3, 9.2.1, 10.1.5, 15.4.9, and 15.5.11.
- [RFC 9745](https://www.rfc-editor.org/rfc/rfc9745.html) and [RFC 8594](https://www.rfc-editor.org/rfc/rfc8594.html): the `Deprecation` and `Sunset` header fields.
- [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457.html): problem details for the `410` body.
- [Python ast module](https://docs.python.org/3/library/ast.html): node positions are UTF-8 byte offsets.
- [PEP 701](https://peps.python.org/pep-0701/): the 3.12 rewrite of f-string tokenization that the codemod portability row refers to.
- [Kubernetes API and Feature Removals In 1.22](https://kubernetes.io/blog/2021/07/14/upcoming-changes-in-kubernetes-1-22/): rehearsing a removal with `--runtime-config` and the limits of mechanical conversion.
- [LibCST: Why LibCST](https://libcst.readthedocs.io/en/latest/why_libcst.html): why AST round trips lose comments and what a lossless tree gives you.
- [Envoy route components](https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/route/v3/route_components.proto) and [nginx split_clients](https://nginx.org/en/docs/http/ngx_http_split_clients_module.html): per-request fractions versus hashed splits.
