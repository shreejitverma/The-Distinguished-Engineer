---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc6901.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://www.rfc-editor.org/rfc/rfc9535.html"
  - "https://spec.openapis.org/oas/v3.1.1.html"
  - "https://spec.openapis.org/oas/v3.2.0.html"
  - "https://github.com/stoplightio/spectral"
  - "https://github.com/daveshanley/vacuum"
  - "https://buf.build/docs/lint/overview"
  - "https://buf.build/docs/breaking/overview"
  - "https://buf.build/docs/configuration/v2/buf-yaml"
  - "https://www.rfc-editor.org/rfc/rfc9727.html"
  - "https://spec.openapis.org/oas/v3.0.4.html"
  - "https://protobuf.dev/programming-guides/proto3/"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://github.com/stoplightio/spectral/blob/v6.17.1/packages/cli/src/commands/lint.ts"
  - "https://github.com/stoplightio/spectral/blob/v6.17.1/docs/guides/4d-overrides.md"
  - "https://github.com/stoplightio/types/blob/master/src/diagnostics.ts"
  - "https://github.com/daveshanley/vacuum/blob/v0.43.0/cmd/exit_codes.go"
  - "https://github.com/daveshanley/vacuum/blob/v0.43.0/cmd/lint_cmd.go"
  - "https://github.com/daveshanley/vacuum/blob/v0.43.0/cmd/generate_ignorefile.go"
  - "https://github.com/bufbuild/buf/blob/v1.75.0/private/buf/bufctl/bufctl.go"
  - "https://github.com/bufbuild/buf/blob/v1.75.0/cmd/buf/internal/command/breaking/breaking.go"
  - "https://github.com/bufbuild/buf/blob/v1.75.0/private/bufpkg/bufcheck/bufcheckserver/internal/bufcheckserverbuild/bufcheckserverbuild.go"
  - "https://github.com/bufbuild/buf/blob/v1.75.0/private/bufpkg/bufconfig/buf_yaml_file.go"
  - "https://github.com/Redocly/redocly-cli/blob/main/packages/cli/src/wrapper.ts"
  - "https://github.com/Redocly/redocly-cli/blob/main/packages/cli/src/commands/lint.ts"
  - "https://pkg.go.dev/buf.build/go/app@v0.3.0#GetExitCode"
  - "https://github.com/bufbuild/buf/blob/v1.75.0/go.mod"
  - "https://github.com/daveshanley/vacuum/blob/v0.43.0/model/rules.go"
  - "https://github.com/stoplightio/types/blob/master/src/parsers.ts"
  - "https://github.com/stoplightio/spectral/blob/v6.17.1/packages/core/package.json"
  - "https://github.com/advisories/GHSA-pppg-cpfq-h7wr"
  - "https://github.com/advisories/GHSA-gh88-3pxp-6fm8"
  - "https://docs.python.org/3/library/enum.html#enum.StrEnum"
  - "https://github.com/bufbuild/buf/blob/v1.75.0/private/bufpkg/bufanalysis/bufanalysis.go"
---

# Rolling Out Automated OpenAPI and Protobuf Linting Across an Existing Estate: Baseline Suppression Ratchets, Severity Tiers, and Zero-Regression CI Gates

> [!summary] Claim
> Rolling out automated contract linting across hundreds of existing repositories without blocking product velocity requires a tripartite severity taxonomy, location-independent RFC 6901 JSON Pointer fingerprints, and a committed baseline ratchet that guarantees monotonic debt reduction by failing CI solely on newly introduced violations while automatically pruning resolved debt.

Part of [API Governance at Organizational Scale](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: A lint runner evaluates schemas against an organizational ruleset, canonicalizes each violation into an RFC 6901 pointer or Protobuf symbol fingerprint, and partitions findings against a committed `baseline.json` manifest to suppress historical debt while gating pull requests.
- Contract rule: Violations are partitioned into three immutable tiers: Tier 1 (spec invalidity and compiler errors) is unsuppressible and blocks CI with exit code `1` or `100`; Tier 2 (contract standards and operational hazards) is suppressible via the ratchet; Tier 3 (advisory documentation) emits non-blocking diagnostics.
- Trap: Baselining violations by source file line numbers causes baseline rot whenever lines shift, whereas unversioned central rulesets distributed via mutable Git tags or floating npm dependencies trigger simultaneous CI breakage across hundreds of repos during routine rule releases.
- Portability fact: Spectral 6.17.1 exits `1` when any result meets `-F`/`--fail-severity` (default `error`) and `2` on execution errors; Vacuum 0.43.0 uses the same `0`/`1`/`2` codes and adds a native `--ignore-file` mapping rule IDs to result paths; Buf 1.75.0 exits `100` whenever it prints file annotations (lint, breaking, and compile errors) (as of 2026-11).
- When not to use it: Do not use baseline suppression to bypass semantic versioning or mask breaking changes on public contracts; breaking changes require an explicit major version lifecycle or a parallel namespace rather than an entry in an ignore file.

## Mental model

```mermaid
flowchart TD
    PR["Developer Pull Request<br/>Touched OpenAPI or Proto specs"] --> CentralRules["Central Governance Ruleset<br/>Pinned SemVer package or OCI artifact"]
    CentralRules --> LintExec["Linter Execution Engine<br/>Spectral, Vacuum, or Buf"]
    LintExec --> Diagnostics["Raw Diagnostic Stream<br/>rule_id, AST node, severity, message"]
    Diagnostics --> Fingerprint["Canonical Fingerprinting Engine<br/>RFC 6901 pointer / Proto symbol + rule_id"]
    Fingerprint --> TierCheck{"Tier 1 Violation?<br/>Spec invalidity, proto syntax"}
    TierCheck -- "yes" --> FailCI["Exit 1 / 100<br/>CI Gate Fails Immediately"]
    TierCheck -- "no" --> Tier3Check{"Tier 3 Advisory?<br/>Docs, descriptions"}
    Tier3Check -- "yes" --> AdvisoryLog["Log Advisory Warning<br/>PR comment / review annotation"]
    Tier3Check -- "no" --> BaselineDiff{"Matches Committed<br/>baseline.json Fingerprint?"}
    BaselineDiff -- "no (new violation)" --> FailCI
    BaselineDiff -- "yes (legacy debt)" --> ExpireCheck{"Grace Period<br/>expires_at exceeded?"}
    ExpireCheck -- "yes" --> FailCI
    ExpireCheck -- "no" --> Suppress["Suppress Diagnostic<br/>Treated as passed legacy debt"]
    Suppress --> StaleCheck{"Any Baseline Entry<br/>Resolved / Missing?"}
    StaleCheck -- "no" --> PassCI["Exit 0<br/>CI Gate Passes"]
    StaleCheck -- "yes (Strict Mode)" --> StaleFail["Exit 1<br/>Reject Stale Baseline: Prompt Ratchet"]
    StaleCheck -- "yes (Auto-Update Mode)" --> PruneManifest["Prune Resolved Fingerprints<br/>Commit Decremented baseline.json"]
    PruneManifest --> PassCI
```

The pull request triggers contract verification using an organization-wide, immutably pinned ruleset.
The linter parses the interface definition and emits raw diagnostics that are immediately mapped from physical file lines to location-independent canonical identifiers (RFC 6901 JSON Pointers for OpenAPI and fully qualified symbol descriptors for Protobuf).
Tier 1 syntax and compiler failures bypass the baseline entirely and terminate CI execution with an immediate failure code.
Tier 2 governance violations are evaluated against the committed `baseline.json` manifest: if a violation fingerprint matches an unexpired legacy entry, it is suppressed; if it is novel or its grace period has elapsed, the CI gate blocks the merge.
Finally, the ratchet checks whether previously recorded violations were eliminated by the PR: in strict mode, it rejects the build until the baseline file is updated to lock in the improvement, while in auto-update mode, it prunes the resolved entries to ensure historical debt monotonically decreases toward zero.

## How it works

### The organizational failure mode of big-bang lint rollouts

Introducing API style and contract governance across a mature enterprise with 200 to 1,000 repositories is fundamentally an organizational change problem governed by feedback loop dynamics.
When a platform team authors a strict Spectral or Buf ruleset containing 40 rules and enables it globally in standard CI pipelines with `set -e` or `--fail-severity=error`, the rollout immediately triggers thousands of failures across existing repositories.
Feature teams working on unrelated business deliverables find their pull requests blocked by pre-existing style non-conformances, such as missing RFC 9457 `application/problem+json` error responses, snake_case query parameters, or missing `operationId` fields authored years earlier.
This creates immediate PR gridlock, adversarial friction between product engineering and platform infrastructure, and executive escalation that routinely results in the governance gate being disabled or degraded to non-blocking advisory warnings.
Once a gate is degraded to advisory mode, diagnostic noise increases monotonically because engineers ignore non-blocking warnings under delivery pressure, permanently compromising enterprise contract consistency.

The baseline suppression ratchet resolves this impasse through the zero-regression principle: legacy technical debt is frozen and tolerated on untouched legacy surfaces, while introducing even a single new violation on any new or modified surface is strictly forbidden.

### The three severity tiers

Enterprise contract rules must be classified into three distinct tiers that dictate whether baseline suppression is structurally permitted:

| Severity Tier | Scope and Invariants | Examples | Suppression Policy | CI Exit Code |
|---|---|---|---|---|
| Tier 1: Critical Protocol & Schema Validity | Structural specification validity, compiler parseability, and wire breaking changes | Malformed YAML/JSON syntax, unsupported OpenAPI version headers, missing root `paths` object (required in OAS 3.0; OAS 3.1 and 3.2 require at least one of `paths`, `components`, or `webhooks`), invalid Protobuf field numbers (outside `1` to `536,870,911`, inside the reserved `19000` to `19999`, or duplicated), uncompilable field options | Strictly unsuppressible under any circumstances | `1` (OpenAPI) / `100` (Buf) |
| Tier 2: Enterprise Contract Standards | Architectural design standards, resource naming conventions, error envelopes, and operational resilience patterns | Non-kebab-case URI path segments, missing unique `operationId`, missing RFC 9457 `application/problem+json` 4xx/5xx responses, collection GET missing `limit`/`cursor` pagination, integer ID exposure (OWASP API1), Protobuf non-snake_case field names, non-standard RPC request/response type names | Suppressible via committed `baseline.json` ratchet | `1` on new or expired violations; `0` on suppressed debt |
| Tier 3: Advisory Documentation | Developer experience improvements, schema readability, and documentation completeness | Missing endpoint descriptions, missing operation summaries, missing field examples, tag taxonomy recommendations, markdown formatting within docstrings | Non-blocking advisory; logged via PR review bots or GitHub Check annotations | `0` (always passes CI unless the lab's `evaluate_ratchet(..., fail_on_advisory=True)` is used) |

Tier 1 rules represent invariants that downstream tooling (such as API gateways, code generators, mock servers, and binary deserializers) requires to function without crashing.
Allowing a team to suppress an invalid OpenAPI schema version or a duplicate Protobuf tag would produce downstream runtime panics in service mesh proxies or serialization failure in client SDKs.
Consequently, the ratchet engine evaluates Tier 1 violations before baseline matching occurs; if any Tier 1 finding exists, the run aborts immediately.

Tier 2 rules represent company-wide design conventions established by the API Design Review Board.
These are fully suppressible for pre-existing contracts via the baseline, but are enforced with zero tolerance on any new endpoint or newly authored Protobuf message.

Tier 3 rules represent documentation hygiene.
Failing a production deployment because an internal RPC lacks a long-form description generates developer cynicism; these rules are surfaced exclusively through asynchronous PR comments.

### Canonical fingerprinting: why line numbers fail

Early lint suppression tools relied on physical file locations, storing tuples of `(file_path, line_number, rule_id)`.
In active codebases, line-number baselines suffer from catastrophic invalidation:

1. Inserting a five-line copyright header or license comment at the top of an OpenAPI specification shifts every subsequent element down by five lines.
2. A single whitespace reformatting or sorting of properties causes 100% of line-number baselines to mismatch.
3. The linter interprets shifted legacy violations as brand-new violations at their new lines, failing CI on unrelated PRs.
4. Conversely, if a new violation happens to land on a line number previously occupied by an old violation, the new regression is silently masked ("ghost suppression").

Robust API governance ratchets require location-independent canonical fingerprinting.
For OpenAPI documents, identity is established via RFC 6901 JSON Pointers combined with the rule identifier (RFC 6901 Section 3).
RFC 6901 defines a string syntax for identifying a specific value within a JSON document using a sequence of reference tokens separated by `/`.
Because `~` and `/` have special meanings in JSON Pointer itself, RFC 6901 Section 3 encodes `~` as `~0` and `/` as `~1` inside a reference token, and Section 4 decodes `~1` before `~0` so that `~01` correctly becomes `~1`.
The URI fragment form is a separate step: RFC 6901 Section 6 percent-encodes every character the RFC 3986 `fragment` rule does not allow, which includes `{` and `}`.
For example, the path template `/orders/{order_id}` under the `paths` object yields the pointer string:

`/paths/~1orders~1{order_id}/get/responses/404`

whose strict URI fragment form is `#/paths/~1orders~1%7Border_id%7D/get/responses/404`.
The lab (`canonical_json_pointer` in `lint_ratchet.py`) prefixes `#` but does not percent-encode, so its identifiers are stable fingerprint keys, not valid URI fragments for templated paths.

Even if 2,000 lines of new endpoints are inserted above `/orders/{order_id}`, its canonical RFC 6901 pointer remains invariant.
For Protobuf schemas, the canonical identity is the fully qualified symbol descriptor path:

`acme.orders.v1.OrderService.CreateOrder.request_type`

To prevent whitespace or formatting variations from destabilizing the manifest, the fingerprint $F$ is computed as a deterministic cryptographic digest:

$$F = \text{SHA-256}(\text{rule\_id} \mathbin{\Vert} \text{":"} \mathbin{\Vert} \text{canonical\_path})[0:16]$$

Truncating the SHA-256 digest to 16 hexadecimal characters (64 bits) keeps diffs readable in Git; by the birthday bound, the chance of any collision among `n` fingerprints is about `n^2 / 2^65`, roughly `2.7e-8` for one million distinct findings in one baseline.

### From engine output to a fingerprint

The ratchet is only as stable as its path canonicalization, and each engine reports locations differently.
Spectral's `IDiagnostic.path` is a `JsonPath`, an array of `string | number` segments, so the integer `0` in `parameters/0` is a number, not a string (`@stoplight/types` `src/parsers.ts`).
Vacuum's `RuleFunctionResult.Path` is a JSONPath string, with the full list in `Paths` and the source in `Origin` (`vacuum` v0.43.0 `model/rules.go`).
Buf reports each finding as a `FileAnnotation` with start and end line and a `Type` that is the rule ID (Buf 1.75.0 `private/bufpkg/bufanalysis/bufanalysis.go`, `FileAnnotation`), so the symbol path used as the fingerprint input must be built from the descriptor, not the line.
The lab's `canonical_json_pointer` accepts Spectral-style segment tuples directly and is pinned by `test_spectral_style_segment_array_with_integer_index_maps_to_stable_pointer`: an integer index and its decimal string give the same pointer and therefore the same fingerprint.
Converting Vacuum's JSONPath string into segments is a parsing step the lab does not implement.

### Ratchet mathematics and state transitions

Let $R$ be the set of rules in the active governance ruleset.
Let $S$ be the schema document under evaluation.
Let $C$ be the set of all Tier 2 violations produced by evaluating $R$ against $S$:

$$C = \{ v = (r, p, f) \mid r \in R, p \in \text{Pointers}(S), f = \text{Fingerprint}(r, p) \}$$

Let $B$ be the set of suppressed violation entries stored in the committed `baseline.json`:

$$B = \{ b = (r, p, f, t_{\text{seen}}, t_{\text{expire}}) \}$$

The ratchet engine partitions the evaluation into three disjoint sets:

1. Active Suppressed Debt ($S_{\text{debt}}$): Violations present in both the current run and the baseline whose optional expiration timestamp has not elapsed:
   $$S_{\text{debt}} = \{ v \in C \mid \exists b \in B : b.f = v.f \land (b.t_{\text{expire}} = \text{null} \lor b.t_{\text{expire}} > t_{\text{current}}) \}$$

2. New Violations ($N$): Violations introduced by the current change or legacy violations whose grace period has expired:
   $$N = \{ v \in C \mid \forall b \in B : b.f \neq v.f \} \cup \{ v \in C \mid \exists b \in B : b.f = v.f \land b.t_{\text{expire}} \le t_{\text{current}} \}$$

3. Resolved Debt ($R_{\text{resolved}}$): Baseline entries that no longer match any active violation in the schema:
   $$R_{\text{resolved}} = \{ b \in B \mid \forall v \in C : v.f \neq b.f \}$$

The CI gate policy is governed by the selected execution mode.
`lint-ratchet` in this note is a hypothetical CLI wrapper around the lab's `evaluate_ratchet` (`RatchetMode`); the lab exposes only the Python function, whose `RatchetResult.exit_code` is `0` or `1` for OpenAPI and Protobuf findings alike.

- `CHECK` Mode (Standard CI Gate):
  The check passes if and only if $N = \emptyset$ and Tier 1 violations are absent.
  Pre-existing debt $S_{\text{debt}}$ is ignored.
  If $|N| > 0$, CI exits with code `1`, printing the exact AST pointers and rules of the new infractions.

- `STRICT_RATCHET` Mode (Zero-Drift CI Gate):
  The check passes if and only if $N = \emptyset$ AND $R_{\text{resolved}} = \emptyset$.
  If a developer refactors an endpoint and fixes 3 legacy violations, $R_{\text{resolved}}$ becomes non-empty.
  The strict ratchet fails CI with an explicit instruction, for example (illustrative wrapper text; the lab returns `resolved_entries` and prints nothing):
  `"Baseline is stale: 3 legacy violations were resolved. Run 'lint-ratchet --mode=auto-update' and commit baseline.json to lock in improvements."`
  This prevents baseline files from accumulating zombie suppressions for deleted endpoints.

- `AUTO_UPDATE` Mode (Local Pre-Commit Hook & Automated PR Bot):
  Computes the updated baseline $B' = B \setminus R_{\text{resolved}}$.
  The new baseline $B'$ is written back to disk; because $B' \subseteq B$ and the mode never adds entries (new violations still fail), total suppressed debt $|B'| \le |B|$ never increases over time.

- `GENERATE` Mode (Initial Estate Onboarding):
  Executes once during repository onboarding to bootstrap $B = C$ for all current Tier 2 violations.
  Fails if any Tier 1 violation is present.

### Multi-repository rollout architecture across hundreds of repositories

Deploying governance across an enterprise estate of 500+ microservice repositories requires an orchestrated four-phase operational pipeline.
The phases are sequenced so that no repository sees a failing gate before its baseline is merged:

| Phase | Actor | Action | Gate state for service teams |
|---|---|---|---|
| 0. Discovery and shadow audit | Platform team | Inventory every OpenAPI and `.proto` file (for example through an RFC 9727 `api-catalog` or a Git inventory), then run the proposed ruleset in dry-run mode and publish an estate audit report | No gate; nothing is enforced |
| 1. Baseline onboarding | Multi-repo batch PR bot | Per repository: check out, run the `GENERATE` mode of the ratchet, commit `api-lint-baseline.json` and the CI step, open one PR | Gate lands already green, because every existing Tier 2 finding is in the baseline |
| 2. Active zero-regression gating | CI on each feature PR | Run `CHECK` mode against the committed baseline; exit `1` on any new, expired, or Tier 1 finding | New violations block the PR; legacy debt does not |
| 3. Pinned ruleset upgrades | Platform team plus the bot | Canary the new ruleset version against the whole catalog, compute the blast radius, then open baseline-merge PRs on exactly the affected repositories together with the version bump | Bump PR is green before it merges |

The ordering is the point: Phase 1 must merge everywhere before Phase 2 is switched on, otherwise a repository with no baseline fails on its first unrelated PR.

#### 1. Central ruleset distribution and semantic versioning

A cardinal mistake in API governance is referencing a mutable ruleset URL, such as `extends: ["https://internal.corp/spectral-latest.yaml"]` or tracking Git `main`.
When the platform team adds a new rule to `spectral-latest.yaml`, hundreds of pipelines across the company break simultaneously, halting deployment queues.

Rulesets must be published as versioned artifacts adhering to Semantic Versioning:
- OpenAPI: Pinned npm packages (e.g. `@acme/spectral-ruleset: 1.4.0`) or OCI registry container images.
- Protobuf: Buf Schema Registry (BSR) modules or pinned `buf.yaml` dependencies.

Every service repository pins the exact ruleset version in its configuration:

```yaml
# .spectral.yaml in individual service repository
extends:
  - "@acme/spectral-ruleset@1.4.0"
```

#### 2. Canary testing and blast radius analysis

Before publishing a minor or major bump of `@acme/spectral-ruleset`, the platform team runs a central canary job.
The canary script clones the latest contracts from the Enterprise API Catalog (discovered via RFC 9727 or Git inventory) and executes the proposed ruleset against all 500 specifications in shadow mode.
The blast radius metric is calculated:

$$\text{Blast Radius} = \frac{\text{Repositories with New Violations}}{\text{Total Repositories}} \times 100\%$$

If the blast radius exceeds 0% for an existing minor release, the rule cannot be enabled as an immediate Tier 2 blocking check.
Instead, it is either introduced as Tier 3 Advisory, or the platform team's batch PR bot dispatches automated baseline updates to all affected repositories simultaneously with the ruleset version bump.

## Numbers and limits

| Metric / Parameter | Value / Bound | Source / Measurement |
|---|---|---|
| Spectral diagnostic severity levels | `Error = 0`, `Warning = 1`, `Information = 2`, `Hint = 3` (ruleset names `error`, `warn`, `info`, `hint`) | `@stoplight/types` `src/diagnostics.ts`, `DiagnosticSeverity` (as of 2026-11) |
| Spectral CLI default fail severity | `error`; `-F` / `--fail-severity` choices `error`, `warn`, `info`, `hint` | `@stoplight/spectral-cli` 6.17.1 `packages/cli/src/commands/lint.ts`, `lintCommand` builder (as of 2026-11) |
| Spectral exit codes | `0` = no result at or above fail severity, `1` = results at or above fail severity, `2` = `CLIError` or any thrown error | `@stoplight/spectral-cli` 6.17.1 `packages/cli/src/commands/lint.ts`, `severeEnoughToFail` and `fail` |
| Vacuum CLI fail severity options | `-n` / `--fail-severity`: `error` (default), `warn`, `info`, `hint`, `none` | Vacuum 0.43.0 `cmd/lint_cmd.go` flag help (as of 2026-11) |
| Vacuum CLI exit codes | `0` = success, `1` = violations at threshold, `2` = tool or input error | Vacuum 0.43.0 `cmd/exit_codes.go`, `ExitCodeViolations`, `ExitCodeInputError` |
| Buf CLI exit codes | `100` = file annotations printed (lint, breaking, compile and missing-import errors); `1` for any other error, because `app.GetExitCode` returns `1` for an error that carries no explicit code, and `newAppError` coerces an explicit `0` to `1` | Buf 1.75.0 `private/buf/bufctl/bufctl.go`, `ExitCodeFileAnnotation`; `buf.build/go/app` v0.3.0 (the version pinned in Buf 1.75.0 `go.mod`) `app.go`, `GetExitCode`, and `app_error.go`, `newAppError` (as of 2026-11) |
| RFC 6901 Pointer escape expansion | `~` -> `~0` (2 bytes), `/` -> `~1` (2 bytes) | RFC 6901 Section 3 |
| Protobuf field number range | `1` to `536,870,911` (`2^29 - 1`), excluding `19,000` to `19,999` | protobuf.dev proto3 language guide, "Assigning Field Numbers" (as of 2026-11) |
| Violation fingerprint width | 16 hexadecimal chars (64-bit truncated SHA-256); collision chance about `n^2 / 2^65` | Lab design choice, `lint_ratchet.py` `compute_fingerprint` |
| Lab test run | 21 tests (13 functions, one parametrized over 9 field numbers) passed in 0.18 s | `uv run --frozen pytest tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py -v`, macOS 27.3 arm64 (Darwin 27.3.0), CPython 3.14.6, 2026-11-28 |

## Portability

| Implementation / Runtime | Baseline Mechanism | Gating CLI Flags | Exit Code on Lint Finding | Exit Code on System Error |
|---|---|---|---|---|
| Spectral 6.17.1 (Node.js) | No ignore file; external ratchet wrapper, or ruleset `overrides` whose `files` entries take a glob plus an RFC 6901 pointer, for example `"legacy/**/*.oas.json#/paths/~1Pets~1%7BpetId%7D/get/parameters/0"`, with the rule set to `"off"` (`docs/guides/4d-overrides.md`; ignored when the overriding ruleset is pulled in through `extends`) | `spectral lint spec.yaml -F error` | `1` | `2` |
| Vacuum 0.43.0 (Go) | Native `--ignore-file <file.yaml>` (repeatable) mapping rule IDs to lists of result paths; `vacuum generate-ignorefile <report.json> <out.yaml>` builds one from a lint report | `vacuum lint -n error --ignore-file baseline.yaml spec.yaml` | `1` | `2` |
| Buf 1.75.0 (Go) | `buf.yaml` v2 `lint.ignore_only` and `breaking.ignore_only` (rule ID -> file or directory paths inside the module, so file-level, not symbol-level) or a custom baseline wrapper | `buf lint` / `buf breaking --against '.git#branch=main'` | `100` | `1` (`buf.build/go/app` v0.3.0 `app.go`, `GetExitCode`, default for errors without an explicit code) |
| Redocly CLI 2.84.0 (Node.js) | Native `redocly lint --generate-ignore-file` writing `.redocly.lint-ignore.yaml` | `redocly lint spec.yaml` | `1` | `2` if the config fails to load, `1` for errors after it loads (`packages/cli/src/wrapper.ts` on `main`, as of 2026-11) |
| Python ratchet lab (CPython 3.14.6, macOS 27.3 arm64) | `BaselineManifest` JSON model with RFC 6901 SHA-256 fingerprints; 21 tests pass | `evaluate_ratchet(violations, baseline, RatchetMode.CHECK)` | `exit_code == 1` (OpenAPI and Protobuf alike) | none; the lab raises Python exceptions |
| Python ratchet lab (CPython 3.12.16, 3.13.18, 3.14.10, 3.15.2, 3.15.2t) | Not run: the multi-version matrix was paused by the user on 2026-11-11, so no cell is claimed beyond 3.14.6. The workspace declares `requires-python = ">=3.12,<3.16"` (`labs/pyproject.toml`), and the module uses only the standard library; `enum.StrEnum` needs 3.11 or later (Python docs, `enum.StrEnum`, "Added in version 3.11") | same | same | same |
| HTTP/1.1, HTTP/2, HTTP/3; Uvicorn, Hypercorn, Granian | Not applicable: the lab and the lint engines process documents offline and open no sockets | none | none | none |

## Worked example

The runnable implementation is located at [implementation](../labs/src/api_labs/f22_api_governance_at_organizational_scale/lint_ratchet.py) and its test suite is at [test](../labs/tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py).

Below is a simplified excerpt illustrating the core ratchet algorithm and canonical RFC 6901 fingerprint computation:

```python
# Simplified excerpt from api_labs/f22_api_governance_at_organizational_scale/lint_ratchet.py

import hashlib
from collections.abc import Mapping
from dataclasses import dataclass
from enum import IntEnum, StrEnum


class Severity(IntEnum):
    ERROR = 0
    WARN = 1
    INFO = 2
    HINT = 3


class SeverityTier(StrEnum):
    TIER_1_CRITICAL = "tier1_critical"  # Spec invalidity; unsuppressible
    TIER_2_GOVERNANCE = "tier2_governance"  # Contract standards; suppressible
    TIER_3_ADVISORY = "tier3_advisory"  # Documentation; non-blocking


class RatchetMode(StrEnum):
    CHECK = "check"  # Fails on new violations or Tier 1
    STRICT_RATCHET = "strict_ratchet"  # Fails on new violations OR stale baseline
    AUTO_UPDATE = "auto_update"  # Prunes resolved violations in place
    GENERATE = "generate"  # Snapshots initial baseline


@dataclass(frozen=True, slots=True)
class LintViolation:
    rule_id: str
    path: str  # Canonical RFC 6901 JSON Pointer: #/paths/~1orders~1{id}/get
    message: str
    severity: Severity
    tier: SeverityTier
    fingerprint: str


def compute_fingerprint(rule_id: str, path: str) -> str:
    """Compute location-independent 16-hex fingerprint from rule ID and RFC 6901 path."""
    payload = f"{rule_id}:{path.strip()}".encode()
    return hashlib.sha256(payload).hexdigest()[:16]


def evaluate_ratchet(
    current_violations: list[LintViolation],
    baseline: BaselineManifest | None,
    mode: RatchetMode,
    current_time: str = "2026-11-26T12:00:00Z",
) -> RatchetResult:
    # 1. Tier 1 violations are strictly unsuppressible
    unsuppressible = [v for v in current_violations if v.tier == SeverityTier.TIER_1_CRITICAL]
    suppressible = [v for v in current_violations if v.tier == SeverityTier.TIER_2_GOVERNANCE]

    base = baseline or BaselineManifest()
    suppressed: list[LintViolation] = []
    new_violations: list[LintViolation] = []
    seen_fps: set[str] = set()

    # 2. Partition suppressible violations against baseline fingerprints
    for v in suppressible:
        seen_fps.add(v.fingerprint)
        entry = base.entries.get(v.fingerprint)
        if entry is not None:
            if entry.expires_at and entry.expires_at <= current_time:
                new_violations.append(v)  # Expired debt triggers CI failure
            else:
                suppressed.append(v)
        else:
            new_violations.append(v)

    # 3. Detect resolved debt (entries in baseline no longer found in current run)
    resolved = [entry for fp, entry in base.entries.items() if fp not in seen_fps]

    # 4. Enforce mode policies
    stale_failure = (mode == RatchetMode.STRICT_RATCHET) and len(resolved) > 0
    failed = len(unsuppressible) > 0 or len(new_violations) > 0 or stale_failure
    exit_code = 1 if failed else 0

    return RatchetResult(
        passed=not failed,
        exit_code=exit_code,
        new_violations=new_violations,
        suppressed_violations=suppressed,
        resolved_entries=resolved,
        unsuppressible_violations=unsuppressible,
    )
```

The test suite validates RFC 6901 pointer normalization, fingerprint stability across whitespace reformatting, unsuppressible Tier 1 enforcement, strict ratchet stale detection, monotonic auto-updates, expiration windows, the version-dependent OpenAPI document shape rule, the Protobuf field number range, and integer-index segment handling for Spectral-style paths.
Below is the captured output from executing the test suite (macOS 27.3 arm64, CPython 3.14.6, 2026-11-28):

```text
$ cd labs && uv run --frozen pytest tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py -v
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories/verify/labs/.venv/bin/python
cachedir: .pytest_cache
hypothesis profile 'default'
rootdir: /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories/verify/labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 21 items

tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_rfc6901_json_pointer_escaping_and_construction PASSED [  4%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_spectral_style_segment_array_with_integer_index_maps_to_stable_pointer PASSED [  9%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_fingerprint_deterministic_and_line_number_independent PASSED [ 14%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_tier1_critical_violations_never_suppressed_in_check_or_generate PASSED [ 19%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_baseline_suppression_and_zero_regression_ci_gate PASSED [ 23%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_strict_ratchet_mode_detects_stale_baseline_entries PASSED [ 28%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_auto_update_mode_produces_monotonic_downward_ratchet PASSED [ 33%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_baseline_expiration_window_enforcement PASSED [ 38%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_baseline_manifest_serialization_roundtrip PASSED [ 42%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_openapi_spec_multi_tier_linter_evaluation PASSED [ 47%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_protobuf_schema_multi_tier_linter_evaluation PASSED [ 52%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_openapi_tier1_document_shape_follows_spec_version PASSED [ 57%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_protobuf_field_number_range[1-True] PASSED [ 61%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_protobuf_field_number_range[18999-True] PASSED [ 66%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_protobuf_field_number_range[19000-False] PASSED [ 71%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_protobuf_field_number_range[19999-False] PASSED [ 76%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_protobuf_field_number_range[20000-True] PASSED [ 80%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_protobuf_field_number_range[536870911-True] PASSED [ 85%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_protobuf_field_number_range[536870912-False] PASSED [ 90%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_protobuf_field_number_range[0-False] PASSED [ 95%]
tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py::test_protobuf_field_number_range[-1-False] PASSED [100%]

============================== 21 passed in 0.18s ==============================
```

## Pitfalls

> [!warning] Pitfall 1: Line-number baseline shifting causes ghost regressions
> - Trigger: Generating a baseline file that records violation locations by line number (e.g. `openapi.yaml:142`) instead of RFC 6901 JSON Pointers.
> - Symptom: Adding a license banner or formatting a docstring shifts line 142 to line 150; CI fails on an untouched endpoint, falsely claiming a new violation was introduced, while a true violation introduced at line 142 is suppressed.
> - Fix: Base violation fingerprints exclusively on the canonical AST pointer or symbol descriptor: `f"{rule_id}:{canonical_json_pointer(path)}"`.

> [!warning] Pitfall 2: Unversioned floating ruleset tags trigger simultaneous multi-repo pipeline outages
> - Trigger: Configuring service repositories to fetch the organizational ruleset via `https://.../latest.yaml` or an unpinned npm tag `@acme/spectral-ruleset: latest`.
> - Symptom: The API governance team publishes a new rule; within minutes, 300 developers across 80 product teams find their feature PRs blocked by unexpected lint failures on legacy code.
> - Fix: Mandate strict Semantic Versioning for central rulesets; distribute updates as immutable npm packages or BSR releases, and require central blast radius dry-runs against the enterprise schema catalog before bumping minor versions.
> - Precedent: the same failure shape hit the npm ecosystem when versions of `colors` after 1.4.0 shipped an infinite loop and any project whose version range admitted them could pick it up on its next install; the advisory's remediation is to pin `1.4.0` (GHSA-gh88-3pxp-6fm8, CVE-2021-23567, published 2022-01-21).

> [!warning] Pitfall 3: Baseline stuffing via blanket path wildcards
> - Trigger: Frustrated developers manually editing `baseline.json`, a Spectral `overrides` block, a Vacuum `--ignore-file`, or `.redocly.lint-ignore.yaml` to add broad matches such as `**#/paths` or `**/*.proto` to silence lint gates (Spectral has no ignore file of its own; its `overrides` accept globs plus JSON Pointers).
> - Symptom: The repository passes CI, but subsequent new API endpoints bypass all governance checks, allowing undocumented endpoints and integer IDs into production.
> - Fix: Enforce a strict schema on `baseline.json` that disallows wildcards; require `CODEOWNERS` approval from the API Platform team on any modification to `baseline.json` or ignore files.

> [!warning] Pitfall 4: Fingerprints computed from different engines' path formats never match
> - Trigger: Running Spectral and Vacuum side by side in a hybrid estate and writing one shared `baseline.json` whose fingerprints are built from each engine's raw result path.
> - Symptom: Spectral's diagnostic `path` is a `JsonPath`, an array of `string | number` segments (`@stoplight/types` `src/parsers.ts`, `Segment` and `JsonPath`; `src/diagnostics.ts`, `IDiagnostic.path`), while Vacuum's `RuleFunctionResult.Path` is a JSONPath string and a separate `Paths` list holds alternatives (`vacuum` v0.43.0 `model/rules.go`, `RuleFunctionResult`).
>   Hashing the two shapes, or even two spellings of one shape, yields different fingerprints for the same finding, so every legacy entry reads as new on the first run after an engine change.
> - Fix: Convert every engine's result to one canonical RFC 6901 pointer before fingerprinting (the lab's `canonical_json_pointer` takes a segment tuple and renders integer indices and their decimal strings identically), pin one engine per contract type, and lint pre-bundled documents so reference resolution cannot change which node a result points at.

> [!warning] Pitfall 5: Permanent baseline stagnation without burndown incentives
> - Trigger: Deploying baseline suppression without expiration dates (`expires_at`) or strict ratchet enforcement.
> - Symptom: Legacy debt remains permanently frozen; teams never remediate historical violations, and the baseline file grows into an unmaintained artifact containing thousands of entries.
> - Fix: Enable `STRICT_RATCHET` mode in CI to automatically prevent re-introduction of fixed issues, attach 90-day expiration timestamps to non-critical suppressions, and publish a monthly burndown leaderboard tracking estate debt velocity.

## Security and robustness

### Threat modeling and boundary enforcement

Automated linting gates in CI serve as the primary automated barrier against security anti-patterns reaching production environments.
Key security and integrity considerations include:

1. OWASP API Security Rule Enforcement:
   Governance rulesets routinely enforce critical security hygiene, including OWASP API1:2023 (Broken Object Level Authorization) prevention by forbidding sequential auto-incrementing integer IDs in path parameters (`acme-no-numeric-ids`), and OWASP API2:2023 (Broken Authentication) by requiring explicit security schemes on all operations.
   If malicious or negligent developers can manipulate `baseline.json` to suppress these rules on newly authored administrative endpoints, security protections are bypassed.
   Defense: CI runners must compute the Git diff of `baseline.json` against `origin/main`.
   If a PR adds new fingerprints to `baseline.json` without cryptographic authorization or a corresponding label approved by the security team, the build fails.

2. Tamper-Proof Baseline Storage:
   In polyrepo environments, developers possess write access to their own repositories.
   To prevent unauthorized suppression of security rules:
   - Configure GitHub `CODEOWNERS` or GitLab Protected Files to require approval from `@acme/api-platform` or `@acme/security` whenever `baseline.json`, `.spectral.yaml`, or `buf.yaml` is touched.
   - Alternatively, store baselines in a centralized read-only metadata registry where CI retrieves the authorized baseline keyed by repository hash and commit SHA.

3. ReDoS and Catastrophic Backtracking in Custom Rules:
   Linter engines evaluate regular expressions across thousands of paths and schemas.
   A poorly constructed regex in a custom rule (e.g. `^([a-z0-9]+-?)+$`) evaluated against a long URI template will cause catastrophic backtracking, hanging CI workers and exhausting build runners (CWE-1333).
   Defense: Lint all custom regex patterns using linear-time regular expression engines (such as RE2 in Go for Vacuum, or testing rulesets against synthetic adversarial long-string inputs).

4. The Ruleset and the Lint Runner Are Executable Supply Chain:
   Spectral evaluates each rule's `given` JSONPath with `jsonpath-plus` (`packages/core/package.json` at Spectral v6.17.1 depends on `jsonpath-plus ^10.3.0`), and `jsonpath-plus` versions before 10.2.0 allow remote code execution through a crafted path expression (GHSA-pppg-cpfq-h7wr, CVE-2024-21534, patched in 10.2.0, published 2024-10-11).
   A ruleset is therefore code that runs on every CI worker, not data.
   Defense: pin the linter version and the ruleset version together, review ruleset changes like application code, and never `extends` a ruleset from a URL you do not control.

## The principal's view

At staff-plus and distinguished level, API governance is not about enforcing cosmetic preferences like kebab-case versus camelCase; it is an architectural risk management strategy designed to protect the organization from irreversible API entropy.
Every public or cross-service API contract is a permanent commitment: once published, backward compatibility requirements prevent breaking changes for years [[Multi-Year-API-Migrations-Strangler-Fig-Proxies-and-Client-Telemetry-Tracking]].
A single poorly designed endpoint that leaks database auto-increment keys or returns inconsistent error structures imposes downstream costs on every client SDK generator [[Multi-Language-SDK-Engineering-Idiomatic-Generators-Retries-and-Pagination-Iterators]], monitoring dashboard, and API gateway filter [[API-Gateway-Architecture-Responsibilities-and-Anti-Patterns]].

The principal engineer's core architectural decision is choosing between **governance by fiat** and **progressive ratcheting**:

- Governance by fiat (mandating 100% compliance across all legacy repos before allowing new features) fails because it creates an existential conflict between platform hygiene and business delivery.
- Progressive ratcheting succeeds because it shifts the contract from punishment to zero-regression containment:
  *"You do not have to fix the sins of the past today, but you are strictly forbidden from making the estate worse tomorrow."*

### Monorepo vs polyrepo governance mechanics

The underlying repository architecture dictates the enforcement mechanism:

In a **monorepo**, governance rollout is relatively straightforward.
A single ruleset version resides at the repository root.
Baseline generation is performed in a single atomic commit across all packages.
Canary testing is trivial: running the updated linter against the monorepo AST immediately reveals every affected service.
Tooling can enforce `STRICT_RATCHET` globally because all changes land via trunk-based development with centralized CI.

In a **polyrepo estate** (e.g. 500+ independent Git repositories), governance requires a distributed platform infrastructure [[Contract-Governance-in-Monorepos-vs-Polyrepos-Central-Schema-Registries]].
The platform team cannot make atomic commits across 500 repositories.
They must operate a central API catalog [[API-Estate-Inventory-Cataloging-RFC-9727-and-Shadow-API-Discovery]], orchestrate automated pull request campaigns via automated batch bots, and maintain backward-compatible ruleset release cadences.
The baseline ratchet is what makes polyrepo governance viable: it decouples the platform team's ruleset releases from individual service teams' sprint cycles.

## Interview questions

> [!question] L5: Why is suppressing lint violations by file name and line number considered an anti-pattern in automated API governance?
>
> > [!success]- Answer
> > Line-number suppressions are fragile because any modification that alters file layout (such as inserting comments, reordering schemas, or formatting with Prettier) shifts all subsequent line numbers down or up.
> > When lines shift, pre-existing legacy violations no longer match their baseline coordinates and are erroneously reported as new violations, causing CI to fail on unrelated pull requests.
> > Furthermore, if a developer introduces a brand-new violation on a line number that previously hosted a suppressed legacy violation, the new regression is silently ignored (ghost suppression).
> > Robust governance tools solve this by identifying violations using location-independent canonical selectors, such as RFC 6901 JSON Pointers for OpenAPI and fully qualified symbol names for Protobuf schemas.
> >
> > Follow-up: How do you handle canonical pointer resolution when an OpenAPI operation references a schema via `$ref` in another file?

> [!question] L6: Explain the difference between `CHECK`, `STRICT_RATCHET`, and `AUTO_UPDATE` modes in a baseline lint runner.
>
> > [!success]- Answer
> > `CHECK` mode is the standard gating mode used in pull request CI pipelines; it passes if no new violations are introduced and no Tier 1 violations exist, ignoring whether legacy debt was fixed.
> > `STRICT_RATCHET` mode fails CI if new violations are introduced OR if any baseline violation was resolved, forcing developers who fix legacy issues to update and commit `baseline.json` to lock in the improvement.
> > `AUTO_UPDATE` mode evaluates the schema, suppresses active legacy debt, and automatically prunes resolved entries from the manifest in memory or on disk, ensuring total suppressed debt never increases ($|B_{t+1}| \le |B_t|$; it is unchanged when nothing was fixed).
> > Organizations typically use `AUTO_UPDATE` in local pre-commit hooks or automated PR bots, and `STRICT_RATCHET` or `CHECK` in merge-queue CI gates.
> >
> > Follow-up: Why might running `AUTO_UPDATE` directly in CI fail if developers do not have write permissions to push commits back to the PR branch?

> [!question] L6 (Predict the output): Predict the exit code and result of this ratchet execution.
> Given a baseline containing:
> `{"entries": {"fp1": {"rule_id": "acme-kebab-case", "path": "#/paths/~1orders"}}}`
> And an OpenAPI spec evaluated in `STRICT_RATCHET` mode that produces:
> 1. `LintViolation(rule_id="acme-kebab-case", path="#/paths/~1orders", tier=TIER_2_GOVERNANCE)` (fingerprint `fp1`)
> 2. `LintViolation(rule_id="acme-operation-description", path="#/paths/~1orders/get/description", tier=TIER_3_ADVISORY)` (fingerprint `fp2`)
> What is the exit code and why?
>
> > [!success]- Answer
> > The execution terminates with exit code `0` (Success).
> > The first violation (`acme-kebab-case`) is a Tier 2 governance violation that matches the committed baseline fingerprint `fp1`, so it is suppressed as legacy debt.
> > The second violation (`acme-operation-description`) is classified as Tier 3 Advisory, which emits a non-blocking diagnostic and does not fail CI by default.
> > Because there are zero new Tier 2 violations, zero unsuppressible Tier 1 violations, and zero resolved baseline entries (fingerprint `fp1` is still active), `STRICT_RATCHET` passes completely.
> >
> > Follow-up: What would the exit code be if the developer renamed `#/paths/~1orders` to `#/paths/~1v1~1orders` without updating `baseline.json`?

> [!question] L7: How do you orchestrate the rollout of a new breaking API lint rule across 500 independent polyrepo repositories without breaking active deployment pipelines?
>
> > [!success]- Answer
> > First, author the rule in the central ruleset repository under an experimental or Tier 3 Advisory severity (`warn` or `info`), tagging a minor release (e.g. `v1.4.0`).
> > Second, run an automated shadow canary scan across all 500 specifications fetched from the central API catalog to calculate the blast radius and identify every non-conforming repository.
> > Third, dispatch an automated batch PR campaign using a platform bot that checks out each affected repository, captures the new rule's violations into each repo's `baseline.json`, and merges the baseline updates; `AUTO_UPDATE` cannot do this because it only prunes, and the lab's `GENERATE` rebuilds the whole manifest (resetting `first_observed` and dropping `expires_at`), so a production bot must merge only the new fingerprints into the existing entries.
> > Fourth, once all repositories have baselined the rule, promote the rule severity to Tier 2 (`error`) in a subsequent ruleset release (`v1.5.0`) and update golden path service chassis templates.
> > This multi-stage process guarantees that zero development teams experience pipeline interruptions while ensuring all future API changes conform to the new standard.
> >
> > Follow-up: How do you prevent repository teams from ignoring the rule indefinitely once it is captured in their baseline?

> [!question] L6 (Debug this API): A team complains that their CI pipeline suddenly started failing with exit code 100 on an untouched `.proto` file after another team updated a shared dependency. What happened?
>
> > [!success]- Answer
> > Exit code `100` is Buf's `ExitCodeFileAnnotation`: Buf 1.75.0 returns it whenever it has printed file annotations, which covers lint findings, breaking-change findings, and compile or missing-import errors (Buf 1.75.0 `private/buf/bufctl/bufctl.go`, `ExitCodeFileAnnotation`).
> > Because the local `.proto` file was untouched, the likely causes are:
> > 1. The updated dependency removed or renamed a type the local file imports, so the untouched file no longer compiles and Buf reports the compile error as an annotation with exit `100`.
> > 2. `buf breaking` checks imported files too unless `--exclude-imports` is passed (the flag defaults to `false` in Buf 1.75.0 `cmd/buf/internal/command/breaking/breaking.go`), so a breaking change inside the dependency is reported in this repo's run.
> > To fix it, read the annotations printed before the exit to see which file and rule fired, pin the dependency version in `buf.lock` until the owners agree on the change, and pass `--exclude-imports` if the repo should gate only its own files; `ignore_only` is the wrong tool here, because its values are file or directory paths resolved against the module directory (Buf 1.75.0 `private/bufpkg/bufconfig/buf_yaml_file.go`, `getRelPathsForLintOrBreakingExternalPaths`), not dependency module names.
> >
> > Follow-up: Why does Buf use exit code 100 instead of exit code 1 for lint errors?

> [!question] L5: Why must syntax invalidity and Protobuf compiler errors (Tier 1) be unsuppressible by baseline manifests?
>
> > [!success]- Answer
> > Tier 1 errors represent fundamental syntax or semantic invalidity that prevents compilers, code generators, and network proxies from constructing an Abstract Syntax Tree or wire serialization schema.
> > If a developer were permitted to baseline a duplicate Protobuf field number or an invalid OpenAPI version header, downstream systems (such as gateway route compilation or client SDK codegen) would crash at runtime.
> > Governance baselines exist to manage design debt, not compiler invalidity; therefore, Tier 1 violations must always abort CI execution immediately with a non-zero exit code.
> >
> > Follow-up: How does the ratchet runner differentiate between a Tier 1 parser error and a Tier 2 style error?

> [!question] L6: How do you design violation fingerprints to prevent "stealth regressions" where an engineer substantially modifies a legacy endpoint while keeping it covered by an old baseline suppression?
>
> > [!success]- Answer
> > A basic fingerprint consisting solely of `(rule_id, json_pointer)` will continue to suppress an endpoint even if the developer completely rewrites its request or response schema.
> > To prevent stealth regressions on modified endpoints, the fingerprint can incorporate a contextual AST content hash:
> > $$F = \text{SHA-256}(\text{rule\_id} \mathbin{\Vert} \text{json\_pointer} \mathbin{\Vert} \text{NormalizedNodeHash}(node))[0:16]$$
> > If the developer alters the parameters, HTTP method, or payload schema of the legacy endpoint, `NormalizedNodeHash` changes, invalidating the baseline entry and requiring the modified endpoint to adhere to full governance standards.
> > This enforces the "boy scout rule": if you touch a legacy endpoint, you must upgrade it to modern standards.
> >
> > Follow-up: What is the downside of including node content hashes in the fingerprint for large legacy estates?

> [!question] L7: Compare the performance characteristics and execution throughput of Node.js-based linters (Spectral) versus Go-based linters (Vacuum / Buf) across an enterprise CI matrix.
>
> > [!success]- Answer
> > Node.js-based linters like Spectral run on the V8 JavaScript engine and evaluate JSONPath selectors over in-memory JavaScript object trees, so each CI job pays Node.js startup and parses the full document into JavaScript objects.
> > Go-based linters like Vacuum and Buf ship as single native binaries with no runtime to install, which shortens CI container setup and pre-commit hook latency.
> > The throughput gap depends on the ruleset, document size, and `$ref` depth, so measure it on your own estate: time both tools over a sample of real specs with the same rules before deciding.
> > This note quotes no throughput figures for either engine, because none could be sourced from upstream or measured in this lab.
> > For enterprise-wide catalog sweeps across 500+ repositories, total runtime is usually dominated by cloning and per-job startup, which is where a native binary helps most.
> >
> > Follow-up: When might an enterprise still choose Spectral over Vacuum despite the throughput disadvantage?

## Related

Prerequisites: [[Running-an-API-Design-Review-Board-Lightweight-AIPs-and-Review-Checklists]]

Next: [[Golden-Path-API-Service-Templates-and-Internal-Platform-Chassis]]

See also:
- [[API-Estate-Inventory-Cataloging-RFC-9727-and-Shadow-API-Discovery]]
- [[Contract-Governance-in-Monorepos-vs-Polyrepos-Central-Schema-Registries]]
- [[OpenAPI-Linting-and-Automated-Style-Governance-with-Vacuum-and-Spectral]]
- [[Protobuf-Governance-Linting-and-Breaking-Change-Gates-with-Buf]]
- [[Anatomy-of-Breaking-Changes-in-HTTP-and-JSON-APIs]]
- [[Design-First-vs-Code-First-OpenAPI-and-CI-Drift-Gates]]
- [[Multi-Language-SDK-Engineering-Idiomatic-Generators-Retries-and-Pagination-Iterators]]
- [[Multi-Year-API-Migrations-Strangler-Fig-Proxies-and-Client-Telemetry-Tracking]]

- Lab: `labs/tests/f22_api_governance_at_organizational_scale/test_rolling_out_automated_api_linting_across_hundreds_of_repositories.py`

## Further reading

- [RFC 6901: JavaScript Object Notation (JSON) Pointer](https://www.rfc-editor.org/rfc/rfc6901.html). Specifies the canonical syntax and reference token escaping rules (`~0` and `~1`) required for location-independent OpenAPI AST addressing.
- [RFC 9457: Problem Details for HTTP APIs](https://www.rfc-editor.org/rfc/rfc9457.html). Defines the standard error response schema enforced under Tier 2 governance rules for all 4xx and 5xx responses.
- [RFC 9535: JSONPath: Query Expressions for JSON](https://www.rfc-editor.org/rfc/rfc9535.html). The standard query expression specification underlying Spectral and Vacuum selector expressions.
- [OpenAPI Specification v3.1.1 and v3.2.0](https://spec.openapis.org/oas/v3.2.0.html). The official structural contracts defining Operation Objects, Path Items, and parameter schemas.
- [Stoplight Spectral Documentation and Core Rulesets](https://github.com/stoplightio/spectral). Upstream documentation for Spectral CLI severity models, overrides, and ruleset authoring.
- [Vacuum Documentation (Dave Shanley)](https://github.com/daveshanley/vacuum). High-performance OpenAPI linter documentation covering `--fail-severity` and native `--ignore-file` JSONPath mapping.
- [Buf CLI Lint and Breaking Change Documentation](https://buf.build/docs/lint/overview). Upstream documentation for Protobuf lint and breaking rules and `buf.yaml` v2 configuration; the exit code `100` contract is defined in source (`private/buf/bufctl/bufctl.go`, `ExitCodeFileAnnotation`), not on these pages.
- [Google API Improvement Proposals (AIPs)](https://google.aip.dev/). Industry-standard design guide detailing standard naming conventions, resource structures, and RPC request/response patterns.
