---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://google.aip.dev/1"
  - "https://google.aip.dev/8"
  - "https://google.aip.dev/100"
  - "https://google.aip.dev/155"
  - "https://google.aip.dev/158"
  - "https://google.aip.dev/200"
  - "https://google.aip.dev/211"
  - "https://raw.githubusercontent.com/kubernetes/community/master/sig-architecture/api-review-process.md"
  - "https://raw.githubusercontent.com/googleapis/api-linter/main/docs/configuration.md"
  - "https://raw.githubusercontent.com/microsoft/api-guidelines/vNext/azure/Guidelines.md"
  - "https://opensource.zalando.com/restful-api-guidelines/"
  - "https://www.joelonsoftware.com/2001/04/21/dont-let-architecture-astronauts-scare-you/"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc5789.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://www.rfc-editor.org/rfc/rfc9745.html"
  - "https://www.rfc-editor.org/rfc/rfc8594.html"
  - "https://raw.githubusercontent.com/aip-dev/google.aip.dev/master/aip/general/0001.md"
  - "https://raw.githubusercontent.com/aip-dev/google.aip.dev/master/aip/general/0008.md"
  - "https://raw.githubusercontent.com/aip-dev/google.aip.dev/master/aip/general/0100.md"
  - "https://raw.githubusercontent.com/aip-dev/google.aip.dev/master/aip/general/0155.md"
  - "https://raw.githubusercontent.com/aip-dev/google.aip.dev/master/aip/general/0158.md"
  - "https://raw.githubusercontent.com/aip-dev/google.aip.dev/master/aip/general/0200.md"
  - "https://raw.githubusercontent.com/aip-dev/google.aip.dev/master/aip/general/0211.md"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://www.rfc-editor.org/rfc/rfc5789.txt"
  - "https://www.rfc-editor.org/rfc/rfc9457.txt"
---

# Running an Effective API Design Review Board: Lightweight PR-Driven Design Reviews, Exception Waivers, and Avoiding Architecture Astronautics

> [!summary] Claim
> A design review board scales only if a machine rejects every mechanical defect before a human sees the proposal, every exception is a named, expiring, second-person-approved waiver, and every resource in the proposal is tied to a concrete use case, so reviewers spend their scarce hours on the judgment calls that no linter can make.

Part of [API Governance at Organizational Scale](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: the proposal is a short Markdown document in a pull request, a CI readiness gate checks it against a fixed checklist, and only a proposal that passes (or carries valid waivers) enters a prioritized human review queue.
- Contract rule: any departure from the standard is recorded as a waiver with a reason from a closed list, a rationale, an approver who is not the author, and an expiry date, and a departure is never citable as precedent.
- The trap: a board that debates abstractions instead of concrete use cases, or reviews after the code ships, becomes the bottleneck it was created to prevent, and teams route around it.
- Portability fact: the gate and the quorum logic are pure standard-library Python, and the 43 lab tests passed in the drafter's 2026-11-28 matrix run on CPython 3.12.13, 3.13.18, 3.14.10, 3.15.2, and the 3.15.0b3 free-threaded build (as of 2026-11).
- When not to use it: with one team, one deployable, and no external consumers, ordinary code review is the design review, and a board is pure overhead.

## Mental model

```mermaid
flowchart TD
    A["Author opens PR<br/>proposal.md + OpenAPI/proto"] --> B{"Readiness gate in CI<br/>R1-R8 checklist"}
    B -->|"blocking findings"| C["Author fixes or files<br/>a waiver"]
    C --> B
    B -->|"ready or ready-with-waivers"| D["Triage queue<br/>milestone, maturity, size, age"]
    D --> E["Reviewer pair<br/>asynchronous PR comments"]
    E -->|"changes requested"| C
    E -->|"2 distinct non-author approvals<br/>and no objection"| F["Approved: merge,<br/>spec becomes contract"]
    F --> G["Waivers expire on date<br/>or get fixed"]
    G -->|"expired"| B
```

The author's PR enters the gate first, because mechanical defects (a missing `page_token`, an undeclared error type, an unreachable state) are cheap for a machine and expensive for a human.
A blocked proposal loops back to the author, who either fixes it or files a waiver, which the gate re-evaluates against today's date.
A passing proposal enters the queue, where scarce reviewer attention is allocated by a published ordering and not by whoever shouts loudest.
Review is asynchronous comment threads on the PR, and the arrow back to the author means "changes requested" blocks approval until the same reviewer clears it.
Approval needs two distinct non-author reviewers and no open objection, after which the spec is the contract, and the arrow from waivers back to the gate is the part most boards forget: an exception has an end date, and when it passes the gate fails again.

## How it works

### What deserves a review at all

A board that reviews everything reviews nothing, so scope is the first mechanism.
Google's API design review FAQ ties the requirement to the audience that may write code against the API and to the launch stage (AIP-100, "Do I need API design approval?").
The decision tree on that page reduces to a small table.

| Audience that codes against the API | Alpha | Beta | GA with changes from beta | GA unchanged |
|---|---|---|---|---|
| Anyone (public) | recommended | required | required | FYI |
| Partners only, forever | recommended | recommended | recommended | recommended |
| Partners now, anyone eventually | treated as public | treated as public | treated as public | treated as public |
| Internal only, forever | not required | not required | not required | not required |

The same page states that review is "primarily concerned about the API's audience", that network exposure is irrelevant, and that an API called only by a single customer or a small set of customers under contract needs review recommended but not required (AIP-100).
The lab encodes this table as `review_requirement` and pins every row in a parametrized test.
Kubernetes draws the line differently: review is mandatory for anything in "core Kubernetes", including CRDs, flags, configuration files, webhook formats, and the kubelet HTTP API, and voluntary for SIG-sponsored CRDs in `*.x-k8s.io` and sub-projects outside `*.k8s.io` and `*.kubernetes.io`, where "the review comments are considered recommendations" (api-review-process.md, "What APIs need to be reviewed?").
Azure encodes scope in the guideline text itself: each rule is labelled DO, YOU SHOULD, YOU MAY, YOU SHOULD NOT, or DO NOT, and the label decides whether you contact the Azure HTTP/REST Stewardship Board before implementation, disclose a reason during review, or need not notify anyone (Azure Guidelines.md, "Prescriptive Guidance").
The common principle is that the scope rule is published, so nobody has to negotiate whether review applies.

### The proposal is a lightweight AIP in a PR

AIP-1 defines an API Improvement Proposal as "a design document providing high-level, concise documentation" and the means by which "API teams discuss and come to consensus" (AIP-1, "What is an AIP?").
The proposing workflow is deliberately small: open an issue to circulate the idea, which "should generally be possible to describe ... in a couple of pages", then a PR with a new file (AIP-1, "Proposing an AIP").
AIP-8 caps the format: a single discrete topic, no duplication or contradiction of other AIPs, "most AIPs should be able to cover their content in roughly two printed pages", required front matter `id`, `state`, `created`, and `permalink`, and a `## Guidance` section optionally followed by Further reading, Appendices, and Changelog, with Rationale and History shown in its example shell (AIP-8, "Guidance", "File structure", "Document structure").
AIP-8 also separates the actionable from the argued: "Deeper explanations of design justification and tradeoffs must be in the rationale instead of other sections".
AIP-1 states a lifecycle of `draft`, `reviewing`, `approved`, plus `withdrawn`, `rejected`, `deferred`, and `replaced`, and says producers should "rely primarily on AIPs in the approved state" (AIP-1, "States").
Since 2025-01-09 AIP-1 also says proposals "should provide concrete references and/or well-defined examples", meaning an RFC or standard, a corpus of APIs that already align on the pattern, or a concrete unsolved use case; the changelog calls this a "requirement", but the normative word is **should** (AIP-1, Changelog and "Proposing an AIP").
That sentence is the cheapest anti-astronautics rule in any process document, and the lab's R8 turns the same idea into a mechanical check.

The lab uses a machine-readable variant of a lightweight design doc, because a checklist can only be automated if the document has structure.
Front matter carries `owner` and `stage`, `##` sections carry bullet lists, and each endpoint is one pipe-separated line with `key=value` attributes (`scope`, `idempotency`, `pagination`, `errors`, `uses`).
The structure is the price of automation, and the benefit is that reviewers read prose only where prose is needed: alternatives considered, rationale, and use cases.

### The readiness gate: eight checks and where each comes from

The gate runs R1 to R8 and then applies waivers (R9 reports waivers that did not apply).
Only some rules trace to a specification, and the note labels the rest as lab policy so nobody mistakes a house rule for a standard.

| Rule | What it checks | Basis |
|---|---|---|
| `R1-sections` | seven required sections are present and are not `TODO`, `TBD`, `FIXME`, or `<template>` placeholders | lab policy; prior art from AIP-1 (2025-01-09) |
| `R2-resource-hierarchy` | resource patterns alternate `collection/{param}`, at most 3 levels, no generic collection such as `objects` | lab policy |
| `R3-state-transitions` | every state is reachable from the first state by breadth-first search, or an explained `n/a:` | lab policy |
| `R4-idempotency` | `POST`, `PATCH`, and custom `:verb` methods declare a retry-safety strategy; `GET`, `PUT`, `DELETE` do not need to | RFC 9110 Section 9.2.2, RFC 5789 Section 2, AIP-155 |
| `R5-pagination` | a `GET` on a collection declares `page_token` | AIP-158 |
| `R6-auth-scopes` | every method declares a scope and it is not `*` | AIP-211 Guidance; waivers refused by lab policy |
| `R7-error-taxonomy` | every method lists error types, each declared with a 4xx or 5xx status | RFC 9457 Section 3.1 |
| `R8-grounding` | every method cites a declared use case and every resource is touched by a method | AIP-1 (2025-01-09), Joel on Software |

R4 rests on two facts.
RFC 9110 Section 9.2.2 defines an idempotent method as one whose "intended effect on the server of multiple identical requests ... is the same as the effect for a single such request" and says "PUT, DELETE, and safe request methods are idempotent", while a client "SHOULD NOT automatically retry a request with a non-idempotent method unless it has some means to know that the request semantics are actually idempotent".
RFC 5789 Section 2 says "PATCH is neither safe nor idempotent", though a request "can be issued in such a way as to be idempotent", which is why the lab accepts any declared strategy for `PATCH` and `POST` and does not hard-code the `Idempotency-Key` header.
AIP-155 gives the Google strategy, an optional `request_id` field where "providing a request ID must guarantee idempotency" and a duplicate returns "the response for the previously successful request".
The mechanics of the header and its state machine belong to [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]] and [[Idempotent-Request-Identification-and-Request-ID-Correlation-AIP-155]], and the gate only checks that the proposal names a strategy.

R5 exists because pagination is the canonical change that cannot be retrofitted: AIP-158 says collections "must provide pagination at the outset, as it is a backwards-incompatible change to add pagination to an existing method", that `page_size` and `page_token` must not be required, that a size above the maximum is coerced down, and that a negative size is an error.
A reviewer who finds this in review costs a day, and a client who finds it in production costs a migration.
See [[Offset-Limit-Pagination-Mechanics-Cost-and-Window-Drift]] and [[Keyset-Seek-Pagination-and-Composite-Tie-Breaker-Cursors]] for what to choose behind the token.

R7 leans on RFC 9457.
Section 3.1.1 says consumers "MUST use the 'type' URI (after resolution, if necessary) as the problem type's primary identifier", and Section 3.1.2 says the `status` member is "only advisory" and generators "MUST use the same status code in the actual HTTP response".
Section 3.2 says clients "MUST ignore any such extensions that they don't recognize", which is what makes a declared error taxonomy additive over time.
The gate therefore treats each declared error slug as a stable identifier and refuses a status outside 400 to 599.
See [[Problem-Details-for-HTTP-APIs-RFC-9457]] and [[Error-Taxonomy-Retryability-and-Client-Contract-Design]].

R6 is deliberately the one rule that waivers cannot touch.
AIP-211 requires that "Services must check authorization before validating any request", so a design that does not even name the scope an operation requires cannot be reviewed for authorization at all.
That a missing scope is unwaivable is a lab policy, and it mirrors the reasoning behind [[Defeating-BFLA-API5-2023-Function-Level-Guards-and-Deny-By-Default-Routers]].

R8 is the astronautics guard and is covered below.

### Reviewer conduct: asynchronous, complete, and written down

Process documents from three organizations converge on the same conduct rules.
Kubernetes asks that "complete sets of comments/changes" be requested "to avoid excessive back-and-forth cycles", and that reviews "proceed like a normal KEP or PR review" (api-review-process.md, "In Progress / Approved / Changes Requested / Rejected").
AIP-100 says to "add the explanation in the proto comments, rather than the code review conversation" because it "will very often save you a round trip", and that a question too complicated for the review tool can go to a meeting where "most issues can be discussed in 30 minutes" provided "someone documents what is discussed in the CL, so that the history is preserved" (AIP-100, "...to make my review go faster?" and "...if a question is complex and languishing in a CL?").
The reviewer is told to approach the API "the same way that your users will", from the surface and the documentation (AIP-100, "How do reviewers approach my API?"), and from the standpoint of a naive user (AIP-100, "Why is design review important?").

Settled questions stay settled.
AIP-100: "Reviewers want to avoid causing you churn, and therefore usually give deference to previous reviews", and a new reviewer who believes the earlier reviewer made a significant mistake works with the author to decide the course of action (AIP-100, "...if a reviewer is bringing up a previously-settled issue?").
Escalation is bounded: AIP-1 names the TL as final decision-maker (AIP-1, "Stakeholders"), and Kubernetes allows exactly one appeal to the `api-approvers` list ("If that request results in another rejection, there is no further appeal", api-review-process.md, "Rejected").
A bounded appeal path is what stops a board from being re-litigated every release.

Bypassing is a business decision with a named owner: "a director or VP must make an explicit choice to put these other concerns ahead of product excellence when choosing to bypass design review or disregard reviewers' feedback" (AIP-100, "...if I have a launch on a tight deadline?").
Alpha is the explicit pressure valve: an alpha may launch without approval if limited "to a known set of users", and it "does not enshrine that API's decisions", since review is required to reach beta (AIP-100, same section).

### Waivers: closed reasons, a visible marker, and an end date

AIP-200 begins from the observation that standards change after APIs ship, that some violations are intentional, and that mistakes slip through, so exceptions persist and "a standards violation in one API could spill over into other APIs".
Its remedy is to "stop the bleeding": every violation gets an internal comment linking `aip.dev/not-precedent` that explains what violates the standard and why, and "APIs should only be considered to be precedent-setting if they are in beta or GA" (AIP-200, "Guidance").
Six reasons are enumerated, each as a heading: local consistency, pre-existing functionality, adherence to external spec (its example is OAuth), adherence to existing systems, expediency ("API review councils may grant exceptions to ship APIs that violate guidelines due to time and business constraints"), and technical concerns.
AIP-100 ties the two together: a violating API must carry the `aip.dev/not-precedent` comment, "In general, your rationale ... should be in accordance with one of the enumerated reasons listed in AIP-200", and otherwise the author works with the reviewer (AIP-100, "...if my API needs to violate a standard?").

AIP-200 does not define an expiry, an approver, or a rule scope, and each is a gap an organization has to fill.
The lab fills them with four lab policies, all enforced by tests that fail if the rule is removed.

- The reason must be one of the six AIP-200 categories, spelled as a kebab-case slug.
- The approver must exist and must not be the proposal owner, so no team grants itself an exception.
- The expiry is an ISO date no more than 365 days from the evaluation date, so a "temporary" exception cannot be permanent by omission.
- The rationale is at least 20 characters, which only filters one-word answers, so it complements and never replaces human review of the text.

On the machine side, the `api-linter` has the same shape.
A rule can be disabled by the `--disable-rule` flag, by a config file with `included_paths`/`excluded_paths` and `disabled_rules`/`enabled_rules`, or by a proto comment such as `(-- api-linter: core::0140::lower-snake=disabled --)` on a field or at file level (api-linter docs/configuration.md).
AIP-100 gives the cultural counterpart:
it says "If you are disabling the linter at any point, explain why."
It adds that "Reviewers often find that the linter is disabled because it did its job."
A linter-disable comment is therefore a waiver, and a board that does not count them has an invisible exception list; see [[OpenAPI-Linting-and-Automated-Style-Governance-with-Vacuum-and-Spectral]] and [[Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories]].

The lab's waiver is per rule for the whole proposal, with no per-endpoint scope.
That is a simplification: a real implementation scopes a waiver to a `where` (method and path) so a waiver for one endpoint cannot mask a new violation on another endpoint added later.

### The queue: published ordering and deadlines

Reviewer attention is the constrained resource, so the board needs an ordering rule and a clock.
Kubernetes publishes both.
The backlog is prioritized by "whether the change is targeting the current milestone ... the maturity level of the change (generally, GA > beta > alpha changes) ... feedback from SIG leads ... whether this is an initial review or re-review ... size/complexity", and "Reviews are assigned based on reviewer capacity and domain knowledge" (api-review-process.md, "Mechanics", items 3 and 4).
The documented timeline is `t` request, `t+1 week` prioritized and queued, `t+3 weeks` first review complete, `t+4 weeks` subsequent review complete, `t+6 weeks` approved or rejected, with the warning that "API reviews that are requested too late in a release cycle may not complete in time to make the release" (api-review-process.md, "Review lifecycle timing").
Google's FAQ gives different, smaller numbers: incremental changes "generally take a few days", small APIs "around a week", entirely new APIs with large surfaces "no less than a week", and extraordinarily large ones such as Cloud AutoML "a month or more" (AIP-100, "How long does the review process take?").
A moderator role removes administration from reviewers: it "manages the API review backlog", applies state labels, and helps "reviewers spend the majority of their efforts on performing reviews, not doing process administrivia" (api-review-process.md, "The Moderator Role").

The Kubernetes document lists the factors without weights or a direction for every factor, so the lab picks a total order and labels it lab policy: current-milestone first, then GA before beta before alpha, then smaller changes, then older requests, then identifier for determinism.
The lab also encodes the `t+1`, `t+3`, `t+4`, `t+6` week schedule in `review_schedule` and an `overdue` function, which is the starting point for a service-level dashboard.

Why the machine gate matters follows from queueing arithmetic.
Treat four reviewers as servers who each complete 2 reviews per week of attention (a model input, not a measurement of any real board) and compute the Erlang C (M/M/c) mean wait.
The computation below was rerun in verification with `python3 -I` on CPython 3.15.2, macOS 27.3 arm64, and the point is the shape and not the absolute values.

| Arrivals per week | Utilization | P(a request waits) | Mean wait in queue |
|---|---|---|---|
| 4.0 | 0.500 | 0.174 | 0.3 days |
| 6.0 | 0.750 | 0.509 | 1.8 days |
| 7.2 | 0.900 | 0.788 | 6.9 days |
| 7.6 | 0.950 | 0.891 | 15.6 days |
| 7.9 | 0.988 | 0.972 | 68.1 days |

Going from 75 percent to 95 percent utilization multiplies the mean wait by about 8.7, and a gate that removes mechanical findings does two things in this model: it shortens service time per review, which raises capacity, and it cuts the number of re-review round trips that re-enter the queue as new arrivals.
A board that runs near saturation does not slow down gracefully, which is why a published queue and a reviewer pipeline matter.

### Growing the reviewer pool

The Kubernetes process has an explicit pipeline: aspiring reviewers do "training reviews" on non-urgent requests, which an approver then critiques, and an aspiring approver must show, for the prior six-month period, "at least 5 provisional reviews of new API types and 10 provisional reviews of changes to existing API types with no substantive disagreement or additions by approver" (api-review-process.md, "Expanding the Reviewer and Approver Pool").
AIP-1 treats editorship as "by invitation of the current editors" and relaxed approval rules in 2019 by collapsing approvers and editors (AIP-1, "Editors" and Changelog 2019-05-12).
The principle is that review capacity is a trained skill, so a board without a pipeline is a single point of failure.

### Avoiding architecture astronautics

Joel Spolsky's 2001 essay names the failure: "When you go too far up, abstraction-wise, you run out of oxygen," and the astronauts "tend to work for really big companies that can afford to have lots of unproductive people" (Joel on Software, 2001-04-21).
His Napster example is the shape to look for in a design review: the astronaut generalizes "download anything, not just songs" and loses the feature people wanted, which was typing the name of a song and listening to it.
The challenge he poses is the test a reviewer should apply to every abstraction: "Tell me something new that I can do that I couldn't do before."

A board has four concrete defenses, and the lab implements the first two as checks.

1. Every method cites a use case (R8), and every use case names a consumer.
2. Every resource must be touched by at least one method, so a speculative `ledgers/{ledger}` that no endpoint uses fails the gate, and generic collection names such as `objects`, `entities`, `nodes`, `items`, `things`, `elements`, and `records` fail R2.
3. The proposal must list alternatives considered, which forces the author to show the generalization was weighed and rejected for a stated reason (AIP-8 puts this reasoning in Rationale and Appendices).
4. The board's own rules are constrained by a cost test: AIP-8 says guidance "must not be a significant detriment to a client's usability or implementation difficulty", and its example of a detriment is a rename of an established field "for minor improvements in readability".

There is a real tension the board has to manage, which a keyword check cannot resolve.
Zalando's API-first principle wants "generalized business entities / resources, i.e. avoidance of use case specific APIs" and a "clear separation of WHAT vs. HOW concerns".
The same section warns that API first "does not mean that you must have 100% domain and requirement understanding" (Zalando guidelines, "API first").
Read together with the grounding rule: model the domain noun, but each noun must earn its place by a use case that exists now or is committed.
The lab's R8 checks only that the link exists, and whether a use case is actually real remains a human judgment, which is the right division of labour.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| AIP target length | roughly two printed pages | AIP-8, "Guidance" (as of 2026-11) |
| AIP approvals to reach `reviewing` | 1 approver other than the author, no "changes requested" | AIP-1, "States" (as of 2026-11) |
| AIP approvals to reach `approved` | 2 approvers other than the author, no "changes requested" | AIP-1, "States"; "Accepting an AIP" separately requires the domain TL plus one other editor (as of 2026-11) |
| AIP-1 reference requirement added | 2025-01-09 | AIP-1 Changelog |
| Google review duration | few days for increments, about a week for small APIs, one week to a month or more for large | AIP-100 (as of 2026-11) |
| Google meeting length for a stuck issue | about 30 minutes | AIP-100 |
| Kubernetes review timeline | t+1w queued, t+3w first review, t+4w subsequent, t+6w decision | api-review-process.md, "In general, the following timeframe can be expected", dependent on reviewer availability (as of 2026-11) |
| Kubernetes approver qualification | 5 new-type reviews and 10 change reviews in 6 months | api-review-process.md |
| Kubernetes appeals | exactly one | api-review-process.md, "Rejected" |
| Waiver horizon | 365 days maximum | lab policy, test `test_waiver_horizon_boundary_is_365_days` |
| Resource nesting depth | 3 collections maximum | lab policy |
| Queueing model, 4 reviewers at 2 per week | mean wait 1.8 days at 75 percent utilization, 15.6 days at 95 percent | computed with `python3 -I` on CPython 3.15.2, model inputs not measured |
| Lab size | 492-line module, 378-line test file, 43 tests | `wc -l`, `pytest -v`, 2026-11-28 |
| Lab runtime | 0.29 s for 43 tests | CPython 3.14.6, macOS 27.3 arm64, `uv run --frozen pytest ... -q`, one verification run on 2026-11-28 |
| Mutation survival | 0 of 16 mutants survived | the drafter's run on 2026-11-28, not re-run in verification; see the worked example |

## Portability

Every CPython row below except the 3.14.6 workspace row comes from the drafter's run on 2026-11-28 and was not re-run in verification, which ran only the workspace leg; the drafter ran the 43-test file with `uv run --no-project --python <interpreter> --with pytest==9.2.0 pytest -o addopts= -q`, with `PYTHONPATH=src`, on macOS 27.3 arm64.
The module imports only the standard library (`re`, `collections`, `dataclasses`, `datetime`, `enum`, `typing`), so the matrix proves the language features used (`StrEnum`, `dataclass(frozen=True)`, `date.fromisoformat`, `str.partition`).
`-o addopts=` removes the workspace's `--strict-config`, because `pytest-asyncio` is absent in these throwaway environments and its `asyncio_mode` ini key would otherwise be an unknown option, which is the source of the 2 `PytestConfigWarning` lines per run (unknown config options `asyncio_mode` and `asyncio_default_fixture_loop_scope`).

| Axis | Value | Result |
|---|---|---|
| CPython 3.12.13 | uv-managed | 43 passed |
| CPython 3.13.18 | Homebrew | 43 passed |
| CPython 3.14.10 | Homebrew | 43 passed |
| CPython 3.14.6 | workspace `.venv`, full gate | 43 passed, `ruff`, `mypy`, `pyright` clean on the f22 files |
| CPython 3.15.2 | Homebrew | 43 passed |
| CPython 3.15.0b3 free-threaded (`sys._is_gil_enabled()` is `False`) | uv-managed; 3.15.2t was not available here | 43 passed |
| Debian Trixie and Alpine musl containers | not run | the brief paused container checks |
| Uvicorn, Hypercorn, Granian | not applicable | the lab has no server |
| HTTP/1.1, HTTP/2, HTTP/3 | method semantics are version independent | RFC 9110 abstract: it defines "aspects of the protocol that are shared by all versions", and R4 and R5 depend only on those semantics |

The `review_board` module has no mutable global state and does not read a clock, so the free-threaded result is not evidence of thread safety under load, only that the import and logic work with the GIL disabled.

## Worked example

Files: [implementation](../labs/src/api_labs/f22_api_governance_at_organizational_scale/review_board.py) and [test](../labs/tests/f22_api_governance_at_organizational_scale/test_running_an_api_design_review_board_lightweight_aips_and_review_checklists.py).

The proposal template is the fixture `GOOD` in the test file, and these are its method lines (excerpt):

```text
## Methods
- POST /v1/payouts | scope=payouts.write | idempotency=Idempotency-Key | errors=invalid | uses=U1
- GET /v1/payouts | scope=payouts.read | pagination=page_size,page_token | errors=invalid | uses=U1
- GET /v1/payouts/{payout} | scope=payouts.read | errors=missing | uses=U1
- PUT /v1/payouts/{payout} | scope=payouts.write | errors=missing | uses=U1
- POST /v1/payouts/{payout}:cancel | scope=payouts.write | idempotency=request_id | errors=conflict | uses=U2
```

The waiver evaluation is the part with the most policy, and it is reproduced here verbatim from the implementation (`review_board.py`, lines 366 to 396):

```python
def _apply_waivers(p: Proposal, findings: list[Finding], today: date) -> list[Finding]:
    owner = p.front.get("owner", "")
    problems: list[Finding] = []
    valid: dict[str, Waiver] = {}
    for w in p.waivers:
        why_not = None
        if w.reason not in WAIVER_REASONS:
            why_not = f"reason {w.reason!r} is not an AIP-200 category"
        elif w.expires < today:
            why_not = f"expired on {w.expires.isoformat()}"
        elif w.expires > today + timedelta(days=MAX_WAIVER_DAYS):
            why_not = f"expires more than {MAX_WAIVER_DAYS} days out"
        elif not w.approver or w.approver == owner:
            why_not = "approver is missing or is the proposal owner"
        elif len(w.why) < 20:
            why_not = "rationale shorter than 20 characters"
        elif any(w.rule == r.value.split("-", 1)[0] for r in UNWAIVABLE):
            why_not = "rule is not waivable"
        if why_not:
            problems.append(Finding(Rule.WAIVER, w.rule, why_not))
        else:
            valid[w.rule] = w
    result = [
        Finding(
            f.rule, f.where, f.message, f.severity, valid[f.rule.value.split("-", 1)[0]].approver
        )
        if f.rule.value.split("-", 1)[0] in valid and f.rule not in UNWAIVABLE
        else f
        for f in findings
    ]
    return result + problems
```

The quorum rule, verbatim (`review_board.py`, lines 423 to 436):

```python
def next_state(state: State, signoffs: list[Signoff], author: str) -> State:
    """Advance on distinct non-author approvals (1 to reviewing, 2 to approved), none objecting.

    A reviewer's latest signoff replaces their earlier one; the author's own signoff is ignored.
    """
    latest = {s.reviewer: s.verdict for s in signoffs if s.reviewer != author}
    if "changes_requested" in latest.values():
        return state
    approvals = sum(1 for v in latest.values() if v == "approve")
    if state is State.DRAFT and approvals >= 1:
        return State.REVIEWING
    if state is State.REVIEWING and approvals >= 2:
        return State.APPROVED
    return state
```

Both functions are simplified relative to AIP-1 in documented ways.
AIP-1 says "two AIP approvers (other than the author)" for `approved` in "States" and, in "Accepting an AIP", the TL for the domain plus one other editor, so the lab implements the first form and does not model a TL role.
The lab also does not model `withdrawn`, `rejected`, `deferred`, or `replaced`.

A driver script (kept outside the lab, importing the test fixture) took the fixture, removed the pagination attribute, added a disconnected state pair, and then added the valid waiver from the test file.
Captured on CPython 3.14.6, macOS 27.3 arm64, with `PYTHONPATH=src:. uv run --frozen python <driver>`:

```text
broken: blocked
  R3-state-transitions   archived                     state unreachable from initial state 'pending'
  R3-state-transitions   deleted                      state unreachable from initial state 'pending'
  R5-pagination          GET /v1/payouts              collection read declares no page_token pagination
with waiver: blocked
  R3-state-transitions   archived                     state unreachable from initial state 'pending'
  R3-state-transitions   deleted                      state unreachable from initial state 'pending'
  R5-pagination          GET /v1/payouts              collection read declares no page_token pagination [waived by bob]
waiver expired: blocked
  R3-state-transitions   archived                     state unreachable from initial state 'pending'
  R3-state-transitions   deleted                      state unreachable from initial state 'pending'
  R5-pagination          GET /v1/payouts              collection read declares no page_token pagination
  R9-waiver-validity     R5                           expired on 2027-03-01
```

The middle block shows the design intent: the waiver silences only the `R5` finding, and the unrelated `R3` findings still block.
The last block was evaluated with `today` set to 2027-03-02, and the waiver stops applying while an `R9` finding records why.

The test run, captured with `uv run --frozen pytest tests/f22_api_governance_at_organizational_scale/test_running_an_api_design_review_board_lightweight_aips_and_review_checklists.py -q` from `labs/`, on CPython 3.14.6, macOS 27.3 arm64:

```text
...........................................                              [100%]
43 passed in 0.29s
```

The drafter checked every test by mutation on 2026-11-28: each of the 16 changes below was applied to `review_board.py` alone, the test file was run with `-x`, and the module was restored afterward.
All 16 were killed; the mutations were not re-run in verification.

| Mutation | First failing assertion |
|---|---|
| drop `PATCH` from the idempotency check | `Rule.IDEMPOTENCY` missing from blocking rules |
| waiver expiry `<` changed to `<=` | verdict `blocked` instead of `ready-with-waivers` on the last valid day |
| count the author's approval | state `reviewing` instead of `draft` |
| ignore `changes_requested` | state `approved` instead of `reviewing` |
| flip the maturity rank | `alpha-now` sorted before `ga-now` |
| waiver horizon `>` changed to `>=` | verdict `blocked` at exactly 365 days |
| make the auth rule waivable | verdict `ready-with-waivers` instead of `blocked` |
| disable the pagination check | no `R5` finding |
| make `beta` only recommended | `recommended` instead of `required` |
| `overdue` uses `>=` | `queued` reported on its due date |
| first review at 2 weeks, not 3 | schedule dates differ |
| remove `TBD` from the placeholder pattern | `TBD` section accepted |
| count one reviewer's repeated approvals twice | state `approved` instead of `reviewing` |
| let the owner approve their own waiver | verdict `ready-with-waivers` instead of `blocked` |
| skip the reachability check | no `R3` findings |
| disable the unreferenced-resource check | no `R8` finding |

## Pitfalls

> [!warning] The board is a synchronous gate
> Trigger: every API change needs a meeting slot or a named approver who is also doing their day job.
> Symptom: utilization approaches 1 and the queue wait grows nonlinearly; in the model above, mean wait goes from 1.8 days at 75 percent utilization to 68.1 days at 98.8 percent.
> Fix: automate every mechanical check, publish a prioritization rule and a moderator, train new reviewers, and put a scope rule (AIP-100) in front so internal or unchanged APIs do not enter the queue.
> The Kubernetes document itself lists "We should automate mechanical API review checks" (api-review-process.md, "Aspirations for future iterations of this process").
> The same section says "Ideally this process should lend itself to some automation. It currently does not.", so even a large project treats automation as unfinished work.

> [!warning] Review after the implementation exists
> Trigger: the spec is posted for peer review after the service is integrated or live.
> Symptom: every finding is now a migration, so reviewers learn not to raise them.
> Zalando's guidelines call this out as "the bad practice of publishing API specifications and asking for peer review after the service integration or even the service productive operation has started".
> AIP-100 gives the cost argument for alpha: "launching an alpha requires building an implementation which then takes engineering effort to update if the API design review at the beta stage raises concerns".
> Fix: gate on the spec PR, not on the code PR, and require an approved design before the implementation PR (Kubernetes limits an implementation review to differences from the approved design, api-review-process.md "Approval").

> [!warning] Waivers that never end and quietly become precedent
> Trigger: an exception is recorded in a chat thread or as an unexplained lint-disable.
> Symptom: the next team cites "an approved API already does it", and AIP-200 describes exactly this spillover.
> Fix: a waiver is a record with a closed reason, an approver who is not the author, an expiry, and the `aip.dev/not-precedent` marker; only beta and GA APIs are precedent-setting, so an alpha shortcut must not be cited.

> [!warning] Linter suppressions as an invisible exception list
> Trigger: teams disable `api-linter` rules per file to get green.
> Symptom: the board reviews a spec that passes every rule because the rules were switched off, and AIP-100 notes reviewers often find "that the linter is disabled because it did its job".
> Fix: count disables per rule and per team, require an explanation next to each, and treat a rule with many waivers as a candidate for changing the rule (see the principal's view).

> [!warning] Debating the abstraction instead of the use case
> Trigger: the review discussion moves to a generic resource, a meta-model, or hypermedia purity that no consumer asked for.
> Symptom: proposals grow, reviews lengthen, and teams ship a "temporary" private API outside the board.
> Joel Spolsky's account of Groove versus Napster, where the generalization dropped the one feature users wanted, is the pattern.
> Fix: R8-style grounding (a named use case for every method, a method for every resource) and a required alternatives section.

> [!warning] The checker verifies declarations, not behavior
> Trigger: a proposal declares `idempotency=Idempotency-Key` and the board approves it.
> Symptom: the implementation never stores the key, and a retried `POST` creates a duplicate, because nothing connected the declaration to a test.
> Fix: pair the readiness gate with contract and conformance tests for the declared behavior; see [[Atomic-Idempotency-Phases-and-Failure-Recovery-Across-Network-Drops]] and [[Design-First-vs-Code-First-OpenAPI-and-CI-Drift-Gates]].

> [!warning] A waiver scoped to a rule, not to an endpoint
> Trigger: a proposal waives `R5` for one legacy collection and later adds a new collection without pagination.
> Symptom: the lab's gate reports `ready-with-waivers` for the new collection, because the waiver is keyed by rule alone.
> Fix: key waivers by rule and `where`; this is a known simplification of the lab, noted under the waivers subsection of How it works.

No public postmortem of a design review board's failure was fetched for this note, so the pitfalls above cite the process documents that describe the failure modes, not an incident.

## Security and robustness

The review process has its own threat model, and the lab encodes the controls that are cheap to automate.

| Threat | Control | Where it lives |
|---|---|---|
| A team grants itself an exception | approver must differ from the owner; the author's own sign-off is ignored by the quorum | `_apply_waivers`, `next_state` |
| A temporary exception persists forever | 365-day horizon, expiry re-evaluated on every gate run | `MAX_WAIVER_DAYS` |
| Authorization left undefined | missing or `*` scope blocks and is unwaivable | `R6`, `UNWAIVABLE` |
| Retried non-idempotent writes duplicate effects | `POST`, `PATCH`, and custom methods must name a strategy (RFC 9110 Section 9.2.2) | `R4` |
| Unbounded collections | `page_token` required, and AIP-158 says to coerce `page_size` above the maximum | `R5` |
| A `GET` that carries a body | RFC 9110 Section 9.3.1: content in a `GET` "has no generally defined semantics" and "might lead some implementations to reject the request and close the connection because of its potential as a request smuggling attack"; a checker should flag it | not in the lab, a candidate rule |
| Attacker-controlled proposal text in CI | the parser is line-based and uses no `eval`; three of the four regexes are anchored, but `_PLACEHOLDER` is not, and its `<[^>]+>` branch is quadratic on a line of unclosed `<` (8000 characters took 0.024 s and doubling the length quadruples the time, CPython 3.15.2, macOS 27.3 arm64), so cap line and proposal size | `parse_proposal`, `_PLACEHOLDER` |
| Dead or ungoverned APIs | an inventory feeds the board so unreviewed endpoints are found | see below |

Two robustness points are not enforced by the lab.
The parser reads whatever text the PR contains, so a production CI job should cap the proposal size and run the gate with no secrets and no network, the same way any untrusted-input job is run.
The gate also trusts the declared `scope` string, and whether the scope is enforced at runtime is a separate control in [[Where-Authorization-Lives-Gateway-Middleware-vs-Domain-and-Query-Layer]] and [[Authorization-Models-Scopes-RBAC-ABAC-and-Zanzibar-ReBAC]].
Defense in depth means the board review, the machine gate, the contract tests, and the gateway each catch a different failure, and no single layer is trusted to catch all of them.
APIs that never entered the process are found by [[API-Estate-Inventory-Cataloging-RFC-9727-and-Shadow-API-Discovery]] and the risk is named in [[Improper-Inventory-Management-API9-2023-and-Unsafe-Consumption-of-APIs-API10-2023]].

## The principal's view

The decision is how much of the review to turn into a rule, and the answer changes as the organization grows.
Start with peer review in the normal PR flow and a written style guide.
Add a board when inconsistency between teams costs more than the review does, which is the problem AIP-100 states as its purpose: "a simple, intuitive, and consistent API experience throughout our API corpus", checked against precedent because "many customers use multiple APIs".

Four decisions define a board that works.

- Scope: publish the rule for what needs review (audience and stage) before the first review, so scope is never a negotiation.
- Automation boundary: everything a regular expression or a graph walk can decide goes into the gate, and humans review naming, resource modeling, cross-API consistency, and whether the use case is real.
- Exceptions: a waiver is data with an owner and an end date, and the exception count per rule is the board's main feedback signal.
- Ownership of the rules: rules change through the same lightweight AIP process, with an editor quorum, so the board is bound by its own standard.

A rule with many waivers is a rule that is wrong, expensive, or badly worded, and the right response is a revision through the AIP process, not more waivers.
The metrics to watch are time in queue at the 50th and 90th percentile, share of findings caught by the gate versus by humans, the age distribution of open waivers, and the rework rate between spec approval and release.
The organizational trade-off is autonomy against consistency: a board centralizes taste, which gives consumers a coherent surface and costs teams latency, and the control for that cost is the queue discipline described above.

When to choose something else.
For internal-only services, follow the AIP-100 scope rule and skip review.
For a protobuf estate, the machine gate is `buf` or `api-linter` and the board reviews the same decisions on `.proto` files; see [[Google-AIP-System-Architecture-and-Core-Tenets]] and [[Synthesizing-an-Organizational-API-Style-Guide]].
When the real problem is team boundaries and not API style, no board fixes it; see [[Socio-Technical-API-Ownership-Conways-Law-and-Domain-Boundary-Antipatterns]].

## Interview questions

> [!question] L5: What is the difference between a linter finding and a design review comment, and which belongs in the board's queue?
>
> > [!success]- Answer
> > A linter finding is mechanical and decidable by a rule, such as a missing `page_token` or an undeclared error type.
> > A design review comment is a judgment about modeling, naming, or consistency across APIs.
> > Mechanical findings belong in the CI gate and block the PR before a human looks, so the queue holds only judgment.
> > The queueing argument is that reviewer attention is the server and mechanical findings are wasted service time.
> >
> > Follow-up: What do you do when a team disables the linter rule to get green?

> [!question] L5: Why does the gate require `POST` and `PATCH` to declare an idempotency strategy but not `PUT` or `DELETE`?
>
> > [!success]- Answer
> > RFC 9110 Section 9.2.2 defines `PUT`, `DELETE`, and the safe methods as idempotent, so a client can retry them after a lost response.
> > RFC 5789 Section 2 says `PATCH` is neither safe nor idempotent, and `POST` is not idempotent by definition.
> > A client should not retry those automatically without some means to know the request is idempotent, so the design must provide one, such as an `Idempotency-Key` or a `request_id` (AIP-155).
> >
> > Follow-up: Is a `PUT` that appends to a list idempotent in the RFC sense?

> [!question] L6: Predict the output of `next_state(State.REVIEWING, [bob approve, alice approve, carol approve, carol changes_requested], "alice")`, and say what changes if a final `carol approve` is appended.
>
> > [!success]- Answer
> > It returns `State.REVIEWING`, which the lab confirmed by running it.
> > Alice's own approval is ignored, Carol's latest signoff replaces her earlier approval, and any `changes_requested` blocks advancement.
> > With a final `carol approve`, the approvals are Bob and Carol, there is no objection, and it returns `State.APPROVED`.
> >
> > Follow-up: Which GitHub review behavior does the "latest signoff wins" rule mirror, given that AIP-1 counts "changes requested" on the GitHub PR, and what does the lab not model?

> [!question] L6: Which fields does a waiver record need, and what must the gate verify before honoring it?
>
> > [!success]- Answer
> > The record has the rule, a reason from a closed list (AIP-200's six categories), a rationale, an approver, and an expiry date.
> > The gate verifies that the reason is in the list, the approver exists and is not the proposal owner, the expiry is in the future and within a maximum horizon, and the rule is waivable at all.
> > It re-evaluates on every run, so expiry fails the build without anyone remembering.
> > AIP-200 specifies the reasons and the `aip.dev/not-precedent` marker but not expiry, approver, or scope, so those are organizational policy.
> >
> > Follow-up: Why scope a waiver to an endpoint and not just a rule?

> [!question] L6: Debug this API review in which `POST /v1/charges` was approved with `idempotency=Idempotency-Key` and a client retry after a timeout created two charges two weeks after launch: what went wrong in the process, and what do you change?
>
> > [!success]- Answer
> > The gate checks that a strategy is declared and the board approves a design, and neither checks that the implementation honors the declaration.
> > The service probably never stored the key or the response, or stored it after the side effect so a crash window allows a duplicate.
> > Change the process so a declared idempotency contract is tied to a conformance test that replays the same key and asserts one side effect and an identical response.
> > Also review the failure path (concurrent duplicate, key reuse with a different body), which the Idempotency-Key specification covers.
> >
> > Follow-up: Which part of the idempotency state machine breaks if the key is written after the charge?

> [!question] L6: How do you handle a reviewer who wants a proposal rejected because "a similar API at the company already does it the other way"?
>
> > [!success]- Answer
> > First check whether that API was approved or waived, and whether it is beta or GA, because AIP-200 says only beta and GA APIs are precedent-setting and a violation should carry `aip.dev/not-precedent`.
> > If it is a recorded exception, it is not precedent and the standard wins.
> > If the earlier decision was a deliberate standard-conforming choice, AIP-100 says reviewers usually defer to earlier reviews, and the new reviewer should reference the earlier review.
> > If the earlier decision was a mistake, the reviewer and author decide together, and the correction goes through the rule-change process.
> >
> > Follow-up: What do you do when the standard and the existing API conflict for a good reason?

> [!question] L7+: How do you diagnose and cut a four-week median review wait without hiring more reviewers?
>
> > [!success]- Answer
> > Measure arrival rate, service time per review, and re-review rate, because an M/M/c model shows wait is nonlinear in utilization and a small increase near saturation causes a large delay.
> > Cut service time by moving mechanical findings into the CI gate, cut arrivals by a published scope rule (internal and unchanged APIs skip review), and cut round trips by requiring complete comment sets and explanations in the spec.
> > Add a moderator for triage and a training pipeline for new reviewers, as Kubernetes does.
> > Verify with the 50th and 90th percentile time in queue, not the mean.
> >
> > Follow-up: What would make you add reviewers anyway?

> [!question] L7+: How do you stop the board from becoming an architecture-astronaut committee?
>
> > [!success]- Answer
> > Require concrete references and use cases for every proposal, which AIP-1 has asked for with a **should** since 2025-01-09.
> > Mechanically require every resource to be touched by a method and every method to cite a use case, ban generic collection names, and require an alternatives-considered section.
> > Bind the board's own guidance to AIP-8's cost test, that guidance must not significantly harm client usability or implementation difficulty.
> > Remember the tension with the API-first advice to model generalized business entities, so the rule is to model the domain noun but justify it by a real use case.
> >
> > Follow-up: What signal tells you the board is already an astronaut committee?

> [!question] L7+: Decide: should a waiver granted for an alpha API be allowed to justify the same shape in a new beta API?
>
> > [!success]- Answer
> > No.
> > AIP-200 says APIs should only be considered precedent-setting if they are in beta or GA, and that a violating API should carry a `not-precedent` marker so others do not copy it.
> > The new beta API needs its own waiver with its own reason and approver, or it follows the standard.
> > An alpha launched without full review "does not enshrine that API's decisions" (AIP-100), and review is required before beta.
> >
> > Follow-up: How do you detect that a team copied a waived shape without a waiver?

> [!question] L7+: Which board decisions should be automated, which should stay human, and what do you measure to move the line?
>
> > [!success]- Answer
> > Automate what a rule decides: required sections, hierarchy shape, reachability of states, declared pagination, idempotency, scopes, error types, waiver validity.
> > Keep human the questions of modeling, naming, consistency with other APIs, and whether a use case is real.
> > Measure the share of findings that humans raise and that were mechanically checkable, which is the candidate list for new rules, and the waiver count per rule, which is the candidate list for rule revision.
> > Distrust a high gate pass rate on its own, because it can mean the rules are too weak.
> >
> > Follow-up: What is the risk of automating a rule that has many legitimate exceptions?

## Related

Prerequisites: [[API-Estate-Inventory-Cataloging-RFC-9727-and-Shadow-API-Discovery]]

Next: [[Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories]]

See also: [[Golden-Path-API-Service-Templates-and-Internal-Platform-Chassis]], [[Contract-Governance-in-Monorepos-vs-Polyrepos-Central-Schema-Registries]], [[Socio-Technical-API-Ownership-Conways-Law-and-Domain-Boundary-Antipatterns]], [[Multi-Year-API-Migrations-Strangler-Fig-Proxies-and-Client-Telemetry-Tracking]], [[Google-AIP-System-Architecture-and-Core-Tenets]], [[Synthesizing-an-Organizational-API-Style-Guide]], [[Zalando-RESTful-API-and-Event-Guidelines-in-Depth]], [[Microsoft-Azure-REST-API-Guidelines-in-Depth]], [[OpenAPI-Linting-and-Automated-Style-Governance-with-Vacuum-and-Spectral]], [[Problem-Details-for-HTTP-APIs-RFC-9457]], [[Error-Taxonomy-Retryability-and-Client-Contract-Design]], [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]], [[Deprecation-Header-RFC-9745-and-Sunset-Header-RFC-8594]], [[Anatomy-of-Breaking-Changes-in-HTTP-and-JSON-APIs]]

- Lab: `labs/tests/f22_api_governance_at_organizational_scale/test_running_an_api_design_review_board_lightweight_aips_and_review_checklists.py`

## Further reading

- [AIP-1: AIP Purpose and Guidelines](https://google.aip.dev/1) - the states, approval quorum, and proposal workflow, including the 2025-01-09 rule that proposals should provide references.
- [AIP-8: AIP Style and Guidance](https://google.aip.dev/8) - how to keep a design document to one topic and about two pages, and the cost test for guidance.
- [AIP-100: API Design Review FAQ](https://google.aip.dev/100) - who needs review, how long it takes, precedent, and the bypass rule.
- [AIP-200: Precedent](https://google.aip.dev/200) - the closed list of reasons for violating a standard and the `not-precedent` marker.
- [AIP-155: Request identification](https://google.aip.dev/155) and [AIP-158: Pagination](https://google.aip.dev/158) - the rationale behind the idempotency and pagination checks.
- [Kubernetes API review process](https://raw.githubusercontent.com/kubernetes/community/master/sig-architecture/api-review-process.md) - the public backlog, priority factors, timeline, moderator, and reviewer pipeline.
- [api-linter configuration](https://raw.githubusercontent.com/googleapis/api-linter/main/docs/configuration.md) - the machine-visible waiver mechanisms.
- [Azure REST API Guidelines](https://raw.githubusercontent.com/microsoft/api-guidelines/vNext/azure/Guidelines.md) - the DO/SHOULD labels that decide when the Stewardship Board is involved.
- [Zalando RESTful API Guidelines](https://opensource.zalando.com/restful-api-guidelines/) - the API-first principle and the lightweight review process.
- [Don't Let Architecture Astronauts Scare You](https://www.joelonsoftware.com/2001/04/21/dont-let-architecture-astronauts-scare-you/) - the original statement of the astronaut failure mode.
- [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html) Sections 9.2.2 and 9.3.1 - idempotent methods and the semantics of a `GET` with content.
- [RFC 5789](https://www.rfc-editor.org/rfc/rfc5789.html) Section 2 - `PATCH` is neither safe nor idempotent.
- [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457.html) Section 3 - the problem details members the error check relies on.
- [RFC 9745](https://www.rfc-editor.org/rfc/rfc9745.html) and [RFC 8594](https://www.rfc-editor.org/rfc/rfc8594.html) - the `Deprecation` and `Sunset` header fields a waiver's end date should eventually surface in.
