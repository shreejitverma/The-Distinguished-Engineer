---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://spec.openapis.org/oas/"
  - "https://spec.openapis.org/oas/v3.2.1.html"
  - "https://spec.openapis.org/oas/v3.1.2.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://www.rfc-editor.org/rfc/rfc9745.html"
  - "https://www.rfc-editor.org/rfc/rfc8594.html"
  - "https://www.rfc-editor.org/rfc/rfc10008.html"
  - "https://raw.githubusercontent.com/oasdiff/oasdiff/main/docs/BREAKING-CHANGES.md"
  - "https://raw.githubusercontent.com/oasdiff/oasdiff/main/docs/EXTERNAL-REFS.md"
  - "https://schemathesis.readthedocs.io/en/stable/explanations/stateful/"
---

# Project 6: Build an Automated API Governance Toolchain: OpenAPI 3.2.1 / 3.1.2 Custom Linter, Semantic Breaking-Change Detector, Typed SDK Generator, and Stateful Fuzzing Gate

> [!summary] Claim
> A contract-first pipeline is four independent gates over one OpenAPI document (a lint of the revision, a classified diff against the base, a diff of the generated SDK surface, and a stateful fuzz run against the implementation), folded into one fail-closed exit status with expiring waivers, because no single one of the four can see the failures the other three catch.

Part of [Capstone Projects](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: `evaluate(base, revision)` lints the revision, classifies every change from base to revision (wire, semantic, and generated-SDK), applies expiring waivers keyed by change fingerprint, and returns exit `0`, `1`, or `2`; `run_fuzz_gate` then drives Schemathesis against the implementation, with the stateful phase on.
- Contract rule: the OpenAPI document is the source of truth and the PR diff of that document is the unit of review; a change is judged by what it does to the set of payloads each side accepts, never by how large the textual diff is.
- Trap: a wire-level differ reports a renamed `operationId` as no change at all, yet every generated SDK loses a method; a fuzzer run without the stateful phase reports a `DELETE` that never deletes as green.
- Portability: only CPython 3.14.6 on macOS arm64 was executed (48 tests pass); other interpreters, free-threaded 3.15.2t, Linux, and containers were not run, and no result is claimed for them.
- Not for: a single-consumer internal API where consumer-driven contract tests already pin the exact payloads, a gRPC or GraphQL surface (use `buf breaking` or schema diffing instead), or a team that ships no generated SDK, where the SDK-surface gate is noise.

## Mental model

```mermaid
flowchart TD
    PR["Pull request<br/>base.yaml -> revision.yaml"] --> LINT["Stage 1 lint(revision)<br/>13 rule ids"]
    LINT -->|"gov-version or gov-external-ref"| REFUSE["Refuse: exit 2<br/>never fetch, never diff"]
    LINT --> DIFF["Stage 2 classify(base, revision)<br/>wire + semantic + SDK surface"]
    DIFF --> WAIVE["Stage 3 waivers<br/>fingerprint, expiry, reason"]
    WAIVE -->|"unwaived ERR, lint ERR, or stale waiver"| FAIL["Exit 1"]
    WAIVE -->|"nothing blocking"| PASS["Exit 0"]
    PASS --> MAIN["Stage 4 on the implementation<br/>Schemathesis: examples, fuzzing, stateful"]
    MAIN -->|"failed check"| FAIL
```

The pull request enters stage 1, which judges the revision alone, and a revision that declares an unsupported `openapi` value or an external `$ref` is refused with exit `2` before any analysis, because analysing it could mean fetching an attacker-chosen URL.
Stage 2 compares the two documents and emits changes at level `INFO`, `WARN`, or `ERR`; stage 3 subtracts changes covered by an unexpired, justified waiver and adds any waiver that no longer matches a change as its own failure.
Stages 1 to 3 are pure functions of two documents and a date, so they run on every PR in milliseconds (all 12 lab PRs through `evaluate` took 4.2 ms in one verification run, CPython 3.14.6, macOS 27.3 arm64, on a four-operation contract); stage 4 needs the implementation, so it runs where an in-process or deployed instance exists.
Nothing in stages 1 to 3 trusts the implementation, and nothing in stage 4 trusts the document: the document says what is promised, the fuzzer checks the promise is kept.

## How it works

### Dialects and versions

The `openapi` field identifies the specification version the document uses (OAS 3.2.1 Section 4.1.1).
Only the `major.minor` part selects the feature set; the patch "SHOULD NOT be considered by tooling, making no distinction between 3.1.0 and 3.1.1 for example" (OAS 3.2.1 Section 2.1).
The lab follows that: `minor_of` returns `1` for `3.1.x`, `2` for `3.2.x`, and `None` otherwise, and the test `test_the_patch_version_never_changes_lint_or_diff` shows `3.2.1` and `3.2.0` produce identical lint and an empty diff.
The revision history lists `3.2.1` released 2026-09-10 and `3.2.0` and `3.1.2` released 2025-09-19 (OAS 3.2.1 Appendix A).

The two minors differ in what a Path Item may contain.
3.2.1 adds a fixed `query` field ("A definition of a QUERY operation, as defined in [RFC10008]") and `additionalOperations`, a map keyed by the HTTP method "with the same capitalization that is to be sent in the request", which MUST NOT repeat a method that has a fixed field (OAS 3.2.1 Section 4.9.1).
The 3.1.2 Path Item has no `query` field: the string "QUERY operation" does not occur in the 3.1.2 text I fetched.
The pinned `openapi-spec-validator` 0.9.0 enforces this: for a document whose only path is `paths: {"/a": {"query": {"responses": {"200": {"description": "ok"}}}}}`, `validate` raised `OpenAPIValidationError: Unevaluated properties are not allowed ('query' was unexpected)` under `3.1.2` and accepted it under `3.2.1` and `3.2.0` (CPython 3.14.6, macOS 27.3 arm64, rerun in verification).
Rule `gov-dialect-field` catches this at lint time with a message a human can act on, and `operations(spec, minor=...)` is the single place in this module that decides whether `query` and `additionalOperations` are operations at all, so the linter, the differ extras, and the SDK generator can never disagree about the dialect.
The f08 `diff_specs` does not use it: its own `METHODS` tuple includes `query` for both minors and it never walks `additionalOperations`, so removing an `additionalOperations` entry is caught only by `sdk_breaks` (lab source `f08_openapi_json_schema_and_contracts/semantic_openapi_diff.py`, `METHODS`).

### The linter

Each rule is a function `(spec, minor) -> Iterator[Finding]`, registered in the tuple `RULES`, and `lint` sorts the union.
The 13 rule ids and the clause each enforces:

| Rule id | Level | What it enforces | Source |
|---|---|---|---|
| `gov-version` | ERR | `openapi` is `3.1.x` or `3.2.x` | OAS 3.2.1 Section 4.1.1 |
| `gov-dialect-field` | ERR | `query` and `additionalOperations` only on 3.2.x | OAS 3.2.1 Section 4.9.1 |
| `gov-path-template-collision` | ERR | two paths identical once `{names}` are erased | OAS 3.2.1 Sections 4.8.1 and 4.8.2.1 |
| `gov-path-parameter-undeclared` | ERR | every `{name}` has an `in: path` parameter on the Path Item or on at least one fixed-method operation | OAS 3.2.1 Section 4.8.2 |
| `gov-operation-id-missing` | ERR | `operationId` present | OAS 3.2.1 Section 4.10.1 |
| `gov-operation-id-duplicate` | ERR | unique, case-sensitive | OAS 3.2.1 Section 4.10.1 |
| `gov-operation-id-style` | ERR | `^[a-z][A-Za-z0-9]*$`, so it is a safe SDK identifier | house rule, "RECOMMENDED to follow common programming naming conventions" |
| `gov-operation-id-sdk-collision` | ERR | two ids that `snake()` to the same method name | house rule; `getOrder` and `getORder` both become `get_order` (tested) |
| `gov-success-response` | ERR | at least one `2xx` or `2XX` | house rule |
| `gov-error-problem-json` | ERR | every `4xx`, `5xx`, `default` offers `application/problem+json` | RFC 9457 Section 3 |
| `gov-security-required` | ERR | an effective security requirement, or explicit `x-public: true` | OAS 3.2.1 Sections 4.10.1 and 4.30 |
| `gov-deprecation-headers` | WARN | a deprecated operation's `2xx` declares `Deprecation` and `Sunset` | RFC 9745 Section 2.1, RFC 8594 Section 3 |
| `gov-external-ref` | ERR | no `$ref` that does not start with `#` | OAS 3.2.1 Section 6.5 |

Three rules need a note on why they say what they say.

`gov-path-template-collision` normalizes with `re.sub(r"\{[^{}]*\}", "{}", path)`, because the specification states that "Templated paths with the same hierarchy but different templated names MUST NOT exist as they are identical" and lists `/pets/{petId}` and `/pets/{name}` as invalid (OAS 3.2.1 Sections 4.8.1 and 4.8.2.1).
It deliberately does not flag the "may lead to ambiguous resolution" example (`/{entity}/me` against `/books/{id}`), which the specification leaves to tooling.
Its sibling `gov-path-parameter-undeclared` is looser than the specification, which requires each template expression to have a path parameter "included in the Path Item itself and/or in each of the Path Item's Operations" (OAS 3.2.1 Section 4.8.2): the lab accepts a declaration on any one fixed-method operation, does not look inside `query` or `additionalOperations`, and does not apply the empty-Path-Item exception.

`gov-security-required` implements the Security Requirement semantics exactly.
An operation's `security` overrides the top-level one, and "To remove a top-level security declaration, an empty array can be used" (OAS 3.2.1 Section 4.10.1).
An empty Security Requirement Object `{}` "indicates anonymous access is supported" (OAS 3.2.1 Section 4.30), so a document that wants an open endpoint must say `x-public: true` where a reviewer will see it, and the rule rejects `security: []`, `security: [{}]`, and a missing declaration otherwise (it passes when at least one alternative names a scheme).

`gov-error-problem-json` accepts a `$ref` response without chasing it, because the lab linter never resolves anything outside the node it is looking at; a response declared as a `$ref` is assumed to be a shared component that was linted where it is defined.
That is a stated limitation, not a proof (see Pitfalls).

### The classifier: three sources of changes

`classify(base, revision, today=...)` concatenates three lists and sorts them.

1. `diff_specs` from the f08 semantic differ ([[Breaking-Change-Detection-and-Semantic-OpenAPI-Diffing]]) owns the payload-set rules: a request schema is the server's input, so narrowing it breaks old clients; a response schema is the client's input, so widening it breaks old clients.
   That note owns the variance law.
   This capstone consumes it unchanged, including the rule ids and the 12-hex-character `fingerprint` (SHA-256 of rule id, method, path, and arguments).
2. `wire_extras` adds two wire rules the differ lacks: security tightened and parameter serialization changed.
3. `sdk_breaks` diffs the generated client surface.

**Security tightened.**
Each operation's effective security is a list of alternatives, and "only one of the entries in the list needs to be satisfied to authorize the request" (OAS 3.2.1 Section 4.30; Section 4.10.1 says the same for the operation field); a single requirement naming several schemes needs all of them (OAS 3.2.1 Section 4.30).
A client that satisfied an old alternative `old` still gets in only if some new alternative asks for no scheme and no scope that `old` does not present:

```python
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
```

`wire_extras` reports `operation-security-tightened` (effect `NARROWS`, direction `REQUEST`, so level `ERR` by the f08 law) when any old alternative is not covered.
Adding an anonymous alternative `{}` covers everything and is not flagged; removing a scope is not flagged; requiring a new scope or a new scheme is.
A model caveat: this compares scheme names and scope sets only, and cannot know that renaming scheme `apiKey` to `apiKeyV2` while accepting the same credential is harmless, so it errs toward blocking.

**Serialization changed.**
Parameter `style` and `explode` are part of the wire format.
The defaults are by location: `query` -> `form`, `path` -> `simple`, `header` -> `simple`, `cookie` -> `form`; and `explode` defaults to `true` when `style` is `form` or `cookie`, otherwise `false` (OAS 3.2.1 Section 4.12.2.2).
`_style` computes the effective pair, so writing the default explicitly is not a change (tested), while flipping `explode` on an array parameter is `request-parameter-serialization-changed` with effect `INCOMPARABLE`: the same logical value now travels as `status=a&status=b` or `status=a,b`.

**SDK surface.**
See the next subsection; `sdk_breaks` is a diff of two `sdk_surface` dictionaries, not of two documents.

### The typed SDK generator

`generate_sdk(spec)` emits one Python module: a `TypedDict` per component schema and a `Client` class with one method per operation.
It is a deliberate miniature of what [[Generating-Typed-Async-SDKs-with-OpenAPI-Python-Client-and-OpenAPI-Generator]] covers at production scale; here it exists so the pipeline can answer one question with evidence: what is the public surface a generated client exposes, and did this PR change it incompatibly.

Design decisions, each with the failure it prevents:

- Models use the functional `TypedDict("Order", {"id": Required[str], "class": NotRequired[str]})` form with every key `repr`-quoted, because a property named `class` or `x'}); import os #` is a legal JSON key but not a legal class-body field name, and quoting through `repr` means a key can never terminate the string it sits in (tested with a hostile key).
- Method names come from `snake(operationId)`, which splits camelCase and appends `_` to Python keywords and soft keywords (`import` -> `import_`); a name that is still not an identifier raises `SdkGenerationError` instead of being written to source.
- Required parameters are positional, optional ones are keyword-only after `*`, so adding an optional parameter can never break a positional call site, which is exactly the rule `sdk_breaks` applies.
- The transport is `send(method, template, /, *, path=, query=, header=, cookie=, body=)` with wire names as dictionary keys (`path={"orderId": order_id}`), so the Python identifier and the wire name are independent; `method` and `template` must be positional-only, since `path` is also a keyword the generated code passes (a collision I hit and fixed while writing the lab).

`sdk_breaks` emits `Effect.VIOLATION` (level `ERR`) for: a removed method, a removed parameter, a new required parameter, and an optional parameter that became required.
The motivating case is `getOrder` -> `fetchOrder`: the wire diff is empty (the test `test_operation_id_rename_is_invisible_to_the_wire_diff_but_caught_by_the_sdk_diff` asserts exactly that), yet `client.get_order` no longer exists in the regenerated SDK.
The OAS text explains why this is legitimate to gate: "Tools and libraries MAY use the operationId to uniquely identify an operation" (OAS 3.2.1 Section 4.10.1), so the identifier is a de facto API for every code generator.

### Verdict, waivers, and exit codes

```python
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
```

`Verdict.exit_code` is `2` if `refused`, else `1` if any lint finding is `ERR`, any change is blocking, or any waiver is stale, else `0`.
Three properties are deliberate:

- `today` is a parameter, never `date.today()`, so the verdict is a pure function and the expiry tests need no clock mocking.
- A waiver that no longer matches any change is itself a failure (`stale_waivers`), so a waiver cannot outlive the PR it was granted for and cannot be pre-registered against a future breaking change.
- A single removed operation yields two blocking changes (`api-removed-without-deprecation` and `sdk-method-removed`), so it needs two waivers; waiving one leaves exit `1` (tested), which forces the author to acknowledge both the wire and the SDK consequence.

The three-valued exit mirrors oasdiff, where every change has a level (`ERR` definite break, `WARN` cannot be confirmed from the spec, `INFO` non-breaking), `--fail-on ERR` exits `1` on an error and `--fail-on WARN` on an error or warning, and a refused external `$ref` exits `123` "so a CI step can tell a refused `$ref` from any other reason a spec failed to load" (oasdiff `docs/BREAKING-CHANGES.md` and `docs/EXTERNAL-REFS.md`).
The lab uses `2` for the same distinction; the number is a local choice.

### The fuzzing gate

`run_fuzz_gate(app, spec, phases=..., max_examples=25, seed=7)` loads the contract with `schemathesis.openapi.from_dict`, binds the ASGI app to it (`schema.app = app`, so calls are in-process and no socket is opened), and consumes the events of `from_schema(schema).execute()` (schemathesis 4.33.1 `schemathesis/engine/__init__.py`, `from_schema`; the CLI calls the same `from_schema(schema).execute()` in `schemathesis/cli/commands/run/executor.py`).
Each failed check on each `ScenarioFinished` event becomes a `FuzzFinding(phase, operation, check)`.
The configuration is pinned for reproducibility: `seed`, `generation.deterministic`, `generation.database = "none"`, `cache.enabled = false`, and `generation.mode = "positive"` so that only schema-valid inputs are generated and every finding is a real contract violation rather than a negative-testing opinion.

The stateful phase exists because "Single-operation phases (examples, coverage, fuzzing) find input-handling bugs in one request", while the stateful phase "reaches bugs that need a sequence: reading a resource after it was updated, using it after it was deleted, or creating one resource from another" (Schemathesis documentation, Understanding Stateful Testing, as of 2026-11).
It needs connections between operations, which come from schema analysis, URLs in responses, and explicit OpenAPI Links.
The lab spec declares Links on `createOrder`'s `201` response (`GetOrder` and `DeleteOrder`, with `orderId: $response.body#/id`), so a generated scenario is `POST /orders`, then `DELETE /orders/{id}`, then `GET /orders/{id}`.
The check that fails on the last step is `use_after_free` (schemathesis 4.33.1 `schemathesis/specs/openapi/checks.py`, `use_after_free`).
Reading its source: it ignores responses outside `200 <= status < 400`; it skips `DELETE` itself and any method outside `_NON_CREATION_METHODS = frozenset(("get", "head", "options", "query", "delete", "patch"))`, so `PUT` and `POST` are treated as possible re-creation; it requires the `DELETE` and its parent step to have answered `2xx`; it requires the `DELETE` to have path parameters (a collection `DELETE` is not a deletion of a resource) and the read path to sit under the deleted path (`_is_prefix_operation`); and it skips the finding when the resource was re-created in between (`_resource_recreated_after_delete`).
The other two checks the table below relies on are `response_schema_conformance` (same file) and `not_a_server_error` (schemathesis 4.33.1 `schemathesis/checks.py`, `not_a_server_error`).

The in-process implementation, `build_orders_app(defect)`, is about 50 lines of Starlette routing and carries at most one deliberate bug:

| `Defect` | Behavior | What detects it |
|---|---|---|
| `NONE` | conforming | nothing; the gate must be silent |
| `RESPONSE_DRIFT` | `POST /orders` omits the required `status` | `response_schema_conformance`, in `fuzzing` and `stateful` |
| `SERVER_ERROR` | `quantity == 99` answers `500` | `not_a_server_error`, in `fuzzing` |
| `USE_AFTER_DELETE` | `DELETE` answers `204` but the order stays readable | `use_after_free`, in `stateful` only |

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Latest OAS patch per minor (as of 2026-11) | 3.2.1 (2026-09-10), 3.1.2 (2025-09-19) | OAS 3.2.1 Appendix A, OAS 3.1.2 Appendix A |
| Published schema iterations (as of 2026-11) | 3.2: `2026-11-12`; 3.1: `2026-11-05` | spec.openapis.org/oas/ index page |
| Schema iteration dates and patch dates | "not intended to be correlated" | spec.openapis.org/oas/ index page |
| Default parameter `style` by location | `query` form, `path` simple, `header` simple, `cookie` form | OAS 3.2.1 Section 4.12.2.2 |
| Default `explode` | `true` for `form` and `cookie`, else `false` | OAS 3.2.1 Section 4.12.2.2 |
| `Deprecation` value type | Structured Fields Date, e.g. `@1688169599` | RFC 9745 Section 2.1 |
| `Sunset` value type | HTTP-date, "SHOULD be a timestamp in the future" | RFC 8594 Section 3 |
| oasdiff exit code, refused external `$ref` | `123` | oasdiff `docs/EXTERNAL-REFS.md` |
| Lint rule ids | 13 | counted in the lab module |
| Synthetic PRs | 12: 4 pass, 8 block on 8 distinct classes | lab test `test_eight_blocked_pull_requests_hit_eight_distinct_rules` |
| Blocking changes per PR | 1 for four PRs (06, 09, 11, 12); 2 for removal and for a new required query parameter (wire plus SDK); 3 for PR 07 and PR 08, one per response that embeds `Order` (`GET /orders` via `OrderPage.items`, `POST /orders` `201`, `GET /orders/{orderId}` `200`) | captured output below |
| Lab test count and wall time | 48 tests, `48 passed in 11.19s` | measured in verification: `uv run --frozen pytest <test> -q`, CPython 3.14.6, macOS 27.3 arm64, one run (first run of the session, so it includes cold imports) |
| Clean fuzz gate, all three phases, `max_examples=25`, `seed=7` | 1.85 s | measured in verification: one run of the script that produced the output below, same machine; it is the first gate run in the process, so it includes warm-up |
| `use_after_free` run (`Defect.USE_AFTER_DELETE`) | 0.60 s with all three phases, 0.24 s with `("stateful",)` only | measured, same process, one run each |
| Module and test size | `governance_pipeline.py` 823 lines, test module 595 lines | `wc -l` |

Limits of the lab, stated as limits: the differ handles `application/json` bodies and local `#/` references only (f08 `semantic_openapi_diff.py` scope); `allOf`, `oneOf`, and `anyOf` are not merged; the SDK generator maps a fixed type vocabulary and falls back to `Any`; the fuzz gate checks one small service, so its timings say nothing about a real API.
No latency or throughput claim is made about any production tool.

## Portability

| Cell | Result | Evidence |
|---|---|---|
| CPython 3.12.13, 3.13.18, 3.14.10, 3.15.2 | not run | the interpreters are installed here (`uv python list --only-installed`, 2026-11-28), but the cross-version matrix was not executed in verification (the user paused matrix runs on 2026-11-11), so no pass or fail is claimed for them |
| CPython 3.15.2t (free-threaded) | not run | only `3.15.0b3+freethreaded` is installed here (`uv python list --only-installed`), not 3.15.2t |
| Debian Trixie, Alpine musl | not run | container legs are outside this job; every result above is macOS only |
| `openapi-spec-validator` 0.9.0 | accepts `3.1.2`, `3.2.0`, and `3.2.1` by minor; rejects `query` under 3.1.2 | measured in verification; `openapi_spec_validator/versions/consts.py` defines `OPENAPIV31` and `OPENAPIV32` with `minor="1"` and `minor="2"` and no patch field |
| Schemathesis 4.33.1, Hypothesis 6.170.14, Starlette 1.10.0 | the pinned versions the 48 tests ran against | `labs/pyproject.toml` |
| Uvicorn, Hypercorn, Granian | not run | the gate drives the ASGI callable in-process; a networked run would use a URL-based schema loader, not exercised here |
| HTTP/1.1, HTTP/2, HTTP/3 | not run | no sockets are opened; transport has no bearing on stages 1 to 3 |

Do not read the matrix as portability to Linux or to other CPython releases: the only executed leg is 3.14.6 on Darwin.

## Worked example

Implementation: [implementation](../labs/src/api_labs/f26_capstone_projects/governance_pipeline.py).
Test: [test](../labs/tests/f26_capstone_projects/test_project_6_contract_first_governance_ci_pipeline_linter_breaking_diff_and_schemathesis_harness.py).

The acceptance suite builds one lint-clean OAS 3.2.1 contract (`base_spec()`: `listOrders`, `createOrder`, `getOrder`, `deleteOrder`, top-level `apiKey` security) and applies twelve mutations.
Simplified excerpt of the test table:

```python
PASSING = {
    "pr01-optional-request-property": _add_optional_request_property,
    "pr02-new-endpoint": _add_endpoint,
    "pr03-optional-param-and-response-field": _add_optional_param_and_response_field,
    "pr04-widen-request-max-length": _widen_request_limit,
}
BLOCKED = {
    "pr05-remove-operation": (_remove_delete, "api-removed-without-deprecation"),
    "pr06-new-required-request-property": (_new_required_request_property, "new-required-request-property"),
    "pr07-drop-required-response-property": (_drop_required_response_property, "response-required-property-removed"),
    "pr08-widen-response-enum": (_widen_response_enum, "response-property-enum-value-added"),
    "pr09-change-success-status": (_change_success_status, "response-success-status-removed"),
    "pr10-new-required-query-parameter": (_new_required_query_parameter, "new-required-request-parameter"),
    "pr11-tighten-security": (_tighten_security, "operation-security-tightened"),
    "pr12-rename-operation-id": (_rename_operation_id, "sdk-method-removed"),
}
```

Captured verdicts (`PYTHONPATH=. uv run --frozen python <script that calls evaluate on each PR>` from `labs/`, CPython 3.14.6, macOS 27.3 arm64, rerun in verification):

```text
pr01-optional-request-property             exit=0 blocking=[]
pr02-new-endpoint                          exit=0 blocking=[]
pr03-optional-param-and-response-field     exit=0 blocking=[]
pr04-widen-request-max-length              exit=0 blocking=[]
pr05-remove-operation                      exit=1 blocking=['api-removed-without-deprecation', 'sdk-method-removed']
pr06-new-required-request-property         exit=1 blocking=['new-required-request-property']
pr07-drop-required-response-property       exit=1 blocking=['response-required-property-removed', 'response-required-property-removed', 'response-required-property-removed']
pr08-widen-response-enum                   exit=1 blocking=['response-property-enum-value-added', 'response-property-enum-value-added', 'response-property-enum-value-added']
pr09-change-success-status                 exit=1 blocking=['response-success-status-removed']
pr10-new-required-query-parameter          exit=1 blocking=['new-required-request-parameter', 'sdk-required-parameter-added']
pr11-tighten-security                      exit=1 blocking=['operation-security-tightened']
pr12-rename-operation-id                   exit=1 blocking=['sdk-method-removed']
```

PR 07 and PR 08 each report three changes because `Order` is reachable from three responses, and each change has its own fingerprint (`args` carry the JSON path and the status, for example `('items[]/sku', 'status=200')` for `GET /orders`), so waiving such a PR takes three waivers.
Each of the eight blocked PRs is a different failure class, and the direction column is the variance law the f08 note derives:

| PR | Change | Rule | Why it breaks |
|---|---|---|---|
| 05 | `DELETE /orders/{orderId}` removed, not deprecated | `api-removed-without-deprecation` | the operation set shrank |
| 06 | `NewOrder` gains required `currency` | `new-required-request-property` | request set narrowed: old clients omit it |
| 07 | `Order` stops promising `sku` | `response-required-property-removed` | response set widened: old clients read a field that may be absent |
| 08 | `Order.status` gains `cancelled` | `response-property-enum-value-added` | response set widened: old clients meet an unknown value |
| 09 | `201` replaced by `200` | `response-success-status-removed` | clients keyed on the declared success status |
| 10 | `GET /orders` requires `region` | `new-required-request-parameter` | request set narrowed (and a new required SDK argument) |
| 11 | `DELETE` now needs `oauth: [orders:write]` | `operation-security-tightened` | no new alternative is covered by the old credential |
| 12 | `getOrder` -> `fetchOrder` | `sdk-method-removed` | wire identical, SDK method gone |

The generated SDK for the base contract (captured, abridged: the import header, the `Problem`, `NewOrder`, and `OrderPage` models, and the `delete_order` method are omitted):

```python
Order = TypedDict("Order", {'id': Required[str], 'sku': Required[str], 'status': Required[Literal['open', 'shipped']], 'class': NotRequired[str]})

class Client:
    # send(method, template, /, *, path=, query=, header=, cookie=, body=)
    def __init__(self, send: Callable[..., object]) -> None:
        self._send = send

    def list_orders(self, *, limit: int | None = None, status: list[Any] | None = None) -> OrderPage:
        return cast('OrderPage', self._send('GET', '/orders', query={'limit': limit, 'status': status}))

    def create_order(self, body: NewOrder) -> Order:
        return cast('Order', self._send('POST', '/orders', body=body))

    def get_order(self, order_id: str) -> Order:
        return cast('Order', self._send('GET', '/orders/{orderId}', path={'orderId': order_id}))
```

The lint output for a document with no top-level `security`, a deprecated `DELETE`, and a `500` without `application/problem+json`:

```text
WARN gov-deprecation-headers paths./orders/{orderId}.delete.responses.204.headers.Deprecation
WARN gov-deprecation-headers paths./orders/{orderId}.delete.responses.204.headers.Sunset
ERR gov-error-problem-json paths./orders.get.responses.500
ERR gov-security-required paths./orders.get
ERR gov-security-required paths./orders.post
ERR gov-security-required paths./orders/{orderId}.delete
ERR gov-security-required paths./orders/{orderId}.get
```

The fuzz gate, one defect per run, all three phases (`examples`, `fuzzing`, `stateful`), `max_examples=25`, `seed=7`; each line is `defect, seconds, [(phase, operation, check)]` (rerun in verification, one run each in one process, CPython 3.14.6, macOS 27.3 arm64; the first line includes process warm-up):

```text
none 1.85 []
response-drift 0.40 [('stateful', 'None', 'response_schema_conformance'), ('fuzzing', 'POST /orders', 'response_schema_conformance')]
use-after-delete 0.60 [('stateful', 'None', 'use_after_free')]
server-error 0.42 [('fuzzing', 'POST /orders', 'not_a_server_error')]
```

The operation label is `None` for stateful findings because the scenario spans several operations.
Two negative controls in the test module make the table above falsifiable: `test_use_after_delete_is_visible_only_to_the_stateful_phase` asserts the same implementation is clean under `("examples", "fuzzing")` and fails `use_after_free` under `("stateful",)`, and `test_fuzz_gate_passes_a_conforming_implementation` asserts the gate is silent for a correct service.

The full test run on the final code:

```text
$ cd labs
$ uv run --frozen pytest tests/f26_capstone_projects/test_project_6_contract_first_governance_ci_pipeline_linter_breaking_diff_and_schemathesis_harness.py -q
................................................                         [100%]
48 passed in 11.19s
```

CPython 3.14.6, macOS 27.3 arm64 (Darwin 27.3.0), `uv 0.11.26`, pinned versions from `labs/uv.lock`, rerun in verification.
Mutation testing was not run for this draft or in verification (the user paused lab checks on 2026-11-11); the discrimination argument is by construction and is spelled out in `report.md`.

## Pitfalls

> [!warning] A CI job that follows an external `$ref` in a pull-request spec
> Trigger: the base or revision, authored by a contributor, contains `$ref: 'http://169.254.169.254/latest/meta-data/iam/security-credentials/'`, and the differ resolves it.
> Symptom: the CI runner makes an outbound request to the cloud metadata endpoint and credentials can leak through the resulting error or artifact.
> Fix: refuse, never fetch: `gov-external-ref` plus `ExternalRefError` give exit `2`; oasdiff documents the same hazard and the flag `--allow-external-refs=false`, with the caveat that a boolean flag needs `=` to be set to `false` (oasdiff `docs/EXTERNAL-REFS.md`); the specification itself warns that external resources "may be hosted on different domains that may be untrusted" (OAS 3.2.1 Section 6.5).

> [!warning] Branching on the OpenAPI patch version
> Trigger: tooling that treats `3.2.0` and `3.2.1` differently, or rejects `3.1.2` because the table only lists `3.1.0`.
> Symptom: a spec bump that the OpenAPI Initiative calls a clarification breaks every pipeline that pinned the exact string.
> Fix: key on the minor only (OAS 3.2.1 Section 2.1); `minor_of` does, and `openapi-spec-validator` 0.9.0 does too (it validated `3.2.0`, `3.2.1`, and `3.1.2` in one run).

> [!warning] Declaring `query` under `openapi: 3.1.2`
> Trigger: copying a 3.2 `query` operation into a 3.1 document.
> Symptom: the pinned validator answers `Unevaluated properties are not allowed ('query' was unexpected)`; a tool that does not validate may simply never see the operation, so the endpoint is missing from docs and SDKs.
> Fix: lint rule `gov-dialect-field`, and bump `openapi` to `3.2.x` in the same PR that adds the operation.

> [!warning] A wire-only differ and a renamed `operationId`
> Trigger: a refactor renames `operationId` from `getOrder` to `fetchOrder` for consistency.
> Symptom: the oasdiff-style comparison of paths, parameters, and schemas is identical, CI is green, and every generated client loses `get_order`.
> Fix: gate the generated surface, not only the document (`sdk_breaks`), and make `operationId` an explicit review item since "Tools and libraries MAY use the operationId to uniquely identify an operation" (OAS 3.2.1 Section 4.10.1).

> [!warning] Mixing the `Deprecation` and `Sunset` value formats
> Trigger: emitting `Deprecation: Sat, 31 Dec 2026 23:59:59 GMT` because `Sunset` looks like that.
> Symptom: `Deprecation` is an Item Structured Header whose value "MUST be a Date" in the Structured Fields sense, written `@1688169599` (RFC 9745 Section 2.1); an HTTP-date there does not parse, while `Sunset` is an HTTP-date (RFC 8594 Section 3).
> Fix: the lint rule only checks that both headers are declared; generate the values from one timestamp through two formatters and test both, and treat `Sunset` as a hint (RFC 8594 Section 3 says clients "SHOULD treat Sunset timestamps as hints").

> [!warning] Fuzzing without the stateful phase, or with no links
> Trigger: a CI config that enables `examples` and `fuzzing` only, or a contract without Links on the creating operation.
> Symptom: the `DELETE` that never deletes stays green, because every single-operation phase sees a valid `204`; measured here, `use_after_free` appears only when `stateful` runs.
> Fix: enable `stateful` and declare Links (or rely on the connections Schemathesis infers from the schema and from response URLs), and assert in a test that a known sequence bug is caught, as `test_use_after_delete_is_visible_only_to_the_stateful_phase` does.

> [!warning] Waivers that never expire
> Trigger: an ignore list or a waiver file with no end date.
> Symptom: the exception outlives the migration, then silently waives the next unrelated break with the same fingerprint, or accumulates until the gate means nothing.
> Fix: every waiver has `expires` and a non-blank `reason`; an expired, reasonless, or unmatched waiver fails the build (`stale_waivers`).

> [!warning] Security scheme names that look like URIs
> Trigger: a Security Requirement Object that names a scheme by URI while a component has an identical name.
> Symptom: component-name lookup takes precedence over URI resolution, so the requirement resolves to the component, which a referenced document can supply to hijack the lookup (OAS 3.2.1 Section 6.3).
> Fix: the lab's `_covers` compares names verbatim and does not resolve schemes; a production linter should additionally flag security names containing `:` or `/`.

## Security and robustness

- Treat both documents as untrusted input from a pull request.
  Stage 1 refuses any `$ref` that does not start with `#`, so no network or file access happens in stages 1 to 3; reference cycles are the other resource-exhaustion path, and "Tooling must detect and handle cycles to prevent resource exhaustion" (OAS 3.2.1 Section 6.6): `_resolve_local` caps chains at 32 hops, and the f08 differ raises `RefCycleError`.
- Run the gate from trusted configuration.
  The waiver file, rule set, and thresholds must come from the base branch, not the PR, otherwise a PR can waive itself.
- Defend the generator as a code generator.
  Every identifier that reaches source is validated (`str.isidentifier`, keyword check) or `repr`-quoted; the tests feed a hostile `operationId` (`x(): import os; os.system('id')`), a hostile property key, and a keyword name, and assert the first raises `SdkGenerationError`, the second never executes, and the third gets a safe name.
- OWASP API Security Top 10 2023 mapping: API9:2023 Improper Inventory Management is what the document-as-source-of-truth plus the diff gate addresses (see [[OWASP-API-Security-Top-10-2023-Complete-Threat-Model]]); API8:2023 Security Misconfiguration is what `gov-security-required` and `operation-security-tightened` police; API7:2023 SSRF is the external `$ref` hazard ([[Preventing-SSRF-API7-2023-DNS-Pinning-and-Private-CIDR-Socket-Guards]]).
- Markdown and HTML in `description` fields is untrusted when rendered: "It is the responsibility of tooling to appropriately sanitize the Markdown" (OAS 3.2.1 Section 6.7).
  The lab never renders it, and any portal built on this pipeline must.
- The fuzz gate sends requests.
  Point it at an in-process app or an ephemeral environment, never production; `generation.mode = "positive"` keeps the traffic schema-valid, and `deterministic` plus `seed` makes a failure replayable.
  A `DELETE` fuzz against a shared database is destructive by design.
- Fail closed.
  Unknown `openapi` versions, unresolved external references, and expired waivers all stop the build; the only way to exit `0` is for every stage to have positively passed.
- A gate that is easy to bypass gets bypassed: keep the waiver path cheap (a one-line entry with a reason and a date) so engineers prefer it to disabling the check.

## The principal's view

The decision is where governance lives and who pays for false positives.
A platform team that owns the pipeline gets consistency (one rule set, one waiver format, one exit-code contract) and pays with a bottleneck: every new rule is a change to every team's CI, which is why [[Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories]] stages rules through `WARN` before `ERR`.
The cheaper default is to adopt existing tools for the generic layer (a ruleset linter, oasdiff, Schemathesis) and build only what is organization-specific: the house rules (`gov-operation-id-style`, `gov-security-required`), the SDK-surface gate if you ship generated SDKs, and the waiver policy.
Build rather than adopt only where a tool cannot express the invariant; the security-alternatives covering relation in this note is an example, and it still needs the production hardening a real linter has.

Three trade-offs to name explicitly.
First, a blocking gate on `WARN`-level uncertainty (an unknown-effect change) trades safety for friction; oasdiff exposes the dial as `--fail-on ERR` versus `--fail-on WARN`, and the lab fails only on `ERR`.
Second, the SDK-surface gate couples API evolution to one generator's naming rules, so a generator upgrade can break the baseline; pin the generator in the pipeline (see [[Multi-Language-SDK-Engineering-Idiomatic-Generators-Retries-and-Pagination-Iterators]]).
Third, the document-first stance assumes the document is authoritative; if the team is code-first, the pipeline must compare the document generated from code, and a drift gate ([[Design-First-vs-Code-First-OpenAPI-and-CI-Drift-Gates]]) must precede stage 2 or the diff measures the wrong thing.

When to choose something else: with a small, known consumer set, consumer-driven contract tests ([[Consumer-Driven-Contract-Testing-vs-Bi-Directional-Contract-Verification]]) say precisely which payloads matter and produce fewer false positives than a full-surface diff; for gRPC the schema language itself carries a breaking-change tool; for event streams the schema registry's compatibility modes play this role.
Where an organization has many repositories, [[Contract-Governance-in-Monorepos-vs-Polyrepos-Central-Schema-Registries]] decides where the base document comes from.

## Interview questions

> [!question] L5: What does `evaluate` return for a PR that adds an optional request property and a new endpoint, and why is that not a breaking change?
>
> > [!success]- Answer
> > It returns exit `0` with no blocking changes.
> > Adding an optional request property widens the set of requests the server accepts, so every old request is still valid.
> > A new endpoint adds surface and removes nothing, so no existing client can be affected.
> > The lab asserts both with `pr01` and `pr02`, and also asserts the revision has no `ERR` lint findings.
> >
> > Follow-up: Which response change would make an added property breaking, and why?

> [!question] L5: Why does the pipeline lint the revision before it diffs anything, and what happens if the revision contains an external `$ref`?
>
> > [!success]- Answer
> > Linting first lets the pipeline refuse input it must not analyse.
> > A `$ref` that does not start with `#` is reported as `gov-external-ref`, and `evaluate` returns exit `2` without calling the differ.
> > Resolving it could make the CI runner fetch an attacker-chosen URL such as a cloud metadata address, which oasdiff documents as an SSRF risk.
> > Exit `2` is separate from exit `1` so a CI step can tell "refused" from "policy violation".
> >
> > Follow-up: The base document is also untrusted in a fork PR; what does the lab do if the base contains an external `$ref`?

> [!question] L5: What is the difference between OpenAPI 3.1.2 and 3.2.1 that the linter has to know about?
>
> > [!success]- Answer
> > Only the minor version selects the feature set; the patch is ignored (OAS 3.2.1 Section 2.1).
> > 3.2 adds a fixed `query` Path Item field (for the HTTP `QUERY` method of RFC 10008) and `additionalOperations`, which 3.1 does not have.
> > So `gov-dialect-field` rejects `query` under `3.1.x`, and `operations()` includes it only when the minor is at least 2.
> > The pinned validator agrees: it rejects `query` under `3.1.2` and accepts it under `3.2.1`.
> >
> > Follow-up: How should a gate treat a PR that bumps `openapi` from `3.1.2` to `3.2.1` and changes nothing else?

> [!question] L6: Predict what `wire_extras` reports on one operation when `security` changes from `[{apiKey: []}]` to revision A `[{apiKey: []}, {}]` and, separately, to revision B `[{oauth: ["orders:write"]}]`?
>
> > [!success]- Answer
> > Revision A reports nothing.
> > The old alternative `{"apiKey": frozenset()}` is covered by the new alternative `{apiKey: []}` (every scheme it names is present in `old` with a subset of scopes), so no client that could get in before is locked out; the added `{}` only widens access.
> > Revision B reports one `operation-security-tightened`.
> > The only new alternative names `oauth`, which is not in the old alternative, so `_covers` is false and old credentials no longer satisfy the operation.
> > The change has effect `NARROWS` in direction `REQUEST`, hence level `ERR`.
> >
> > Follow-up: Revision C is `[{apiKey: ["extra"]}]`; is it reported, and what does that say about how scopes are compared?

> [!question] L6: Why does this pipeline block a PR that renames `operationId: getOrder` to `fetchOrder` when the oasdiff-style comparison is empty, and how would you let it through on purpose?
>
> > [!success]- Answer
> > The wire contract is unchanged, but the generated client method `get_order` disappears, which `sdk_breaks` reports as `sdk-method-removed` with level `ERR`.
> > The specification says tools MAY use `operationId` to identify an operation, so it is a de facto API for generators.
> > To allow it deliberately, add a `Waiver` for that change's fingerprint with a non-blank reason and an expiry date.
> > The waiver is only honored until `expires`, and fails the build as stale if the change is no longer present.
> >
> > Follow-up: Removing an operation produces two blocking changes; how many waivers does it need and why?

> [!question] L6: Debug this API: the team's CI runs Schemathesis with phases `examples` and `fuzzing` and is green, yet production clients can still `GET /orders/{id}` after a successful `DELETE`, so what is wrong with the gate and what would you change?
>
> > [!success]- Answer
> > Every single-operation phase sees a valid `204` for `DELETE` and a valid `200` or `404` for `GET`, so none of them can observe the defect.
> > The bug exists only across a sequence, which is what the `stateful` phase generates from Links or inferred connections, and the `use_after_free` check fires on the final `GET`.
> > In the lab, `Defect.USE_AFTER_DELETE` is clean under `("examples", "fuzzing")` and fails `use_after_free` under `("stateful",)`.
> > Fix the gate: enable `stateful`, declare Links on the creating operation (`orderId: $response.body#/id`), and keep a regression test that this exact bug is caught.
> >
> > Follow-up: Which conditions make `use_after_free` skip a finding even in the stateful phase?

> [!question] L6: Why are `Deprecation` and `Sunset` both required on a deprecated operation's responses, and what is the type of each value?
>
> > [!success]- Answer
> > They answer different questions: `Deprecation` says the resource is or will be deprecated, and `Sunset` says when it is expected to become unresponsive.
> > `Deprecation` is an Item Structured Header whose value MUST be a Date (RFC 9745 Section 2.1), written like `@1688169599`.
> > `Sunset` is an HTTP-date and SHOULD be in the future (RFC 8594 Section 3), and clients should treat it as a hint.
> > The lint rule is a `WARN` because the specification makes both advisory for clients, but a deprecated operation with neither gives consumers no machine-readable notice.
> >
> > Follow-up: Why does the differ treat removing a deprecated operation before its sunset date differently from removing one with no deprecation?

> [!question] L7+: Design the trust boundary for running this pipeline on pull requests from forks, including where waivers and rules are read from.
>
> > [!success]- Answer
> > Both documents are attacker-controlled, so stages 1 to 3 must be pure and offline: no external `$ref` is resolved, reference chains are capped, and refusal is exit `2`.
> > The rule set, thresholds, and waiver file are read from the base branch (or a protected ref), because a PR that can edit its own waivers can approve itself.
> > Stage 4 runs the implementation, which means running PR code; do that only in an ephemeral, network-restricted environment with no production credentials, after review for fork PRs.
> > Generated SDK source is also built from the untrusted document, so identifiers are validated or `repr`-quoted before they are written.
> > The same hazard is why a gate that emits comments or artifacts must not echo document text into a shell.
> >
> > Follow-up: What would you require before letting this pipeline auto-merge a PR that exits `0`?

> [!question] L7+: How do you roll out turning `WARN`-level findings into blocking failures across 300 repositories, and what do you measure?
>
> > [!success]- Answer
> > Ship the rule as `WARN` first with the finding counts reported per repository, because a rule that fires on a large fraction of repositories is either wrong or needs a migration, not a gate.
> > Promote a rule to `ERR` per repository when its count reaches zero, with an expiring waiver for the stragglers so exceptions are visible and finite.
> > Measure false positives (waivers granted with the reason "rule is wrong"), time-to-green for PRs, and the number of breaking changes caught in review versus after release.
> > Pin the tool and generator versions so a tool upgrade does not move the baseline under every repository at once.
> > The cost model is the principal-level point: the gate is worth it only while the cost of a blocked PR is below the cost of the breaking changes it prevents.
> >
> > Follow-up: When would you remove a rule entirely rather than keep it as `WARN`?

> [!question] L7+: Why can the document diff, the SDK diff, the linter, and the fuzzer not be collapsed into one tool, and what failure does each uniquely catch in this lab?
>
> > [!success]- Answer
> > The linter judges one document and catches violations that need no comparison, such as a missing `operationId` or an external `$ref`.
> > The document diff judges a change and catches the payload-set and operation-set breaks, such as a new required property or a removed success status.
> > The SDK diff judges a derived artifact and uniquely catches the `operationId` rename, which leaves the wire diff empty.
> > The fuzzer judges the implementation against the document and uniquely catches drift between them, such as a response missing a required member, a `500` on an edge input, or a `DELETE` that does not delete.
> > Each blind spot is demonstrated by a test where the other three stages are green.
> >
> > Follow-up: Which of the four needs a running implementation, and where in the delivery pipeline do you place it?

## Related

Prerequisites: [[Project-5-Transactional-Outbox-and-Signed-Webhook-Delivery-Engine-with-OpenTelemetry]]

Next: [[HTTP-Methods-Status-Codes-and-Headers-Complete-Reference-RFC-9110-to-RFC-10008]]

See also: [[Breaking-Change-Detection-and-Semantic-OpenAPI-Diffing]], [[OpenAPI-Linting-and-Automated-Style-Governance-with-Vacuum-and-Spectral]], [[Generating-Typed-Async-SDKs-with-OpenAPI-Python-Client-and-OpenAPI-Generator]], [[Property-Based-API-Testing-with-Schemathesis-and-Hypothesis]], [[Stateful-API-State-Machine-Testing-with-OpenAPI-Links-and-Schemathesis]], [[OpenAPI-3-2-Additions-QUERY-Method-Streaming-and-Tag-Hierarchies]], [[Design-First-vs-Code-First-OpenAPI-and-CI-Drift-Gates]], [[Compatibility-Taxonomy-Wire-Source-and-Semantic-Compatibility-AIP-180]], [[Deprecation-Header-RFC-9745-and-Sunset-Header-RFC-8594]], [[Problem-Details-for-HTTP-APIs-RFC-9457]], [[Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories]], [[Response-Schema-Conformance-Enforcement-in-Test-Suites]]

- Lab: `labs/tests/f26_capstone_projects/test_project_6_contract_first_governance_ci_pipeline_linter_breaking_diff_and_schemathesis_harness.py`

## Further reading

- [OpenAPI Specification v3.2.1](https://spec.openapis.org/oas/v3.2.1.html): Sections 2.1 (patch versions), 4.8.2 (path templating), 4.9.1 (`query`, `additionalOperations`), 4.10.1 (`operationId`, `security`), 4.12.2.2 (`style` and `explode` defaults), 4.30 (Security Requirement), and 6.3 to 6.7 (security considerations).
- [OpenAPI Specification v3.1.2](https://spec.openapis.org/oas/v3.1.2.html): the Path Item field list that has no `query`.
- [OpenAPI Specification index](https://spec.openapis.org/oas/): published versions and schema iteration dates.
- [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457.html): Problem Details, Section 3 (`application/problem+json`) and Section 3.2 (clients MUST ignore unrecognized extension members).
- [RFC 9745](https://www.rfc-editor.org/rfc/rfc9745.html): the `Deprecation` header and its Structured Fields Date value.
- [RFC 8594](https://www.rfc-editor.org/rfc/rfc8594.html): the `Sunset` header.
- [RFC 10008](https://www.rfc-editor.org/rfc/rfc10008.html): the HTTP `QUERY` method that OAS 3.2 models with a fixed field.
- [oasdiff breaking changes](https://raw.githubusercontent.com/oasdiff/oasdiff/main/docs/BREAKING-CHANGES.md): levels `ERR`, `WARN`, `INFO` and `--fail-on`.
- [oasdiff external references](https://raw.githubusercontent.com/oasdiff/oasdiff/main/docs/EXTERNAL-REFS.md): the SSRF example, `--allow-external-refs=false`, and exit code `123`.
- [Schemathesis: Understanding Stateful Testing](https://schemathesis.readthedocs.io/en/stable/explanations/stateful/): how producers, consumers, Links, and response URLs become sequences.
