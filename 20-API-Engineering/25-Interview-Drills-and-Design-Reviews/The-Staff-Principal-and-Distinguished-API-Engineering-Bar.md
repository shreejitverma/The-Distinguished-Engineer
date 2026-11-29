---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9413.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://www.rfc-editor.org/rfc/rfc8594.html"
  - "https://www.rfc-editor.org/rfc/rfc9745.html"
  - "https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/"
  - "https://sre.google/sre-book/addressing-cascading-failures/"
  - "https://sre.google/workbook/alerting-on-slos/"
  - "https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/"
  - "https://raw.githubusercontent.com/grpc/proposal/master/A6-client-retries.md"
  - "https://google.aip.dev/180"
  - "https://www.hyrumslaw.com/"
  - "https://blog.cloudflare.com/details-of-the-cloudflare-outage-on-july-2-2019/"
  - "https://www.crowdstrike.com/wp-content/uploads/2024/08/Channel-File-291-Incident-Root-Cause-Analysis-08.06.2024.pdf"
  - "https://owasp.org/API-Security/editions/2023/en/0xa3-broken-object-property-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa9-improper-inventory-management/"
  - "https://datatracker.ietf.org/doc/html/draft-ietf-httpapi-idempotency-key-header"
  - "https://builder.aws.com/content/3EumjoZascWd1oZiEgL8ORlv3qE/timeouts-retries-and-backoff-with-jitter"
  - "https://api-security.owasp.org/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://www.crowdstrike.com/falcon-content-update-remediation-and-guidance-hub/"
  - "https://raw.githubusercontent.com/pydantic/pydantic/v2.14.3/pydantic-core/src/validators/enum_.rs"
---

# The L6 (Staff), L7 (Principal), and L8+ (Distinguished) Bar in API Interviews: How Seniority Shows in Trade-Off Analysis, Failure Modes, and Contract Governance

> [!summary] Claim
> The same API question is asked at every level, and what separates the answers is the radius of consequence the candidate reasons about: L5 makes one endpoint correct, L6 makes a service contract survive failure with numbers, L7 makes several teams' contracts evolvable under partial rollouts, and L8+ makes an organization's invariants hold for a decade through mechanisms rather than reviews.
> The leveling rubric is this vault's opinion; every arithmetic and contract claim under it is executable in the lab.

Part of [Interview Drills and Design Reviews](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: a senior answer turns each design choice into a named trade-off axis, a number, a failure mode with a blast radius, and a rollout that can be reversed; the lab encodes the four calculations that recur (retry amplification, timeout ladders, burn rates, contract direction).
- Contract rule: compatibility is directional, so adding an enum value to a request is safe and adding it to a response is breaking for any closed-enum client (`REQUEST` versus `RESPONSE` in the lab classifier; AIP-180).
- Trap: "additive and therefore safe" is false for responses with closed enums or `extra="forbid"` clients, and false for requests when a client already sends the field name with another type (the lab oracle finds `coupon=1`).
- Portability fact: the lab passes 66 tests on CPython 3.12.13, 3.13.18, 3.14.6, 3.14.10, 3.15.2, and 3.15.0b3 free-threaded (reduced dependency set for the last); the arithmetic is protocol-version independent, but no HTTP/2, HTTP/3, or server leg was exercised.
- When not to use: do not recite the level rubric as a script, and do not apply the retry throttle to non-idempotent writes or to a dependency whose steady failure rate is above the throttle's break-even (about 9.1 percent with the gRPC defaults).

## Mental model

```mermaid
flowchart TD
    Q["Question: design or review an API"] --> C["Constraints with numbers<br/>QPS, latency, availability, tenants"]
    C --> O["Options and trade-off axes<br/>name the downside of each"]
    O --> F["Failure modes<br/>retries, timeouts, overload, bad deploy"]
    F --> B["Blast radius<br/>endpoint, service, team, org"]
    B --> K["Contract and evolution<br/>direction-aware compatibility"]
    K --> G["Governance mechanism<br/>gate, rollout ring, deprecation signal"]
    G --> M["Measurement<br/>SLI, burn rate, client telemetry"]
    M -->|"evidence changes the choice"| O
```

The interview is this loop run at different radii.
An L5 candidate completes `Q -> C -> O` for one endpoint and names one failure.
An L6 candidate closes `F -> B` with arithmetic, so the answer says how much load a retry policy adds and where it stops.
An L7 candidate closes `K -> G`, so the answer says which clients break when the schema changes and which automated gate prevents it from merging.
An L8+ candidate closes `M -> O`, so the answer says how the organization learns that a rule is wrong and changes it without a meeting.

## How it works

### What is scored, and what is not

Leveling ladders are company-specific and there is no standards body, so the table below is this vault's working rubric, not an industry fact.
The dimensions come from what can be checked in an answer: a number, a named failure, a named owner, a reversible step.

| Dimension | L5 (Senior) | L6 (Staff) | L7 (Principal) | L8+ (Distinguished) |
|---|---|---|---|---|
| Scope of the answer | One endpoint or service | One system with its dependencies | Several teams' contracts | Organization-wide invariants |
| Trade-offs | Names two options | Names the axis and quantifies it | Names who pays the cost | Names the incentive that makes people pay it |
| Failure modes | Timeouts and retries exist | Derives amplification and the stopping rule | Designs for partial rollout and mixed versions | Designs the feedback loop that finds unknown failures |
| Contract | Valid request and response schema | Direction-aware compatibility rules | Deprecation, telemetry, and client migration plan | Governance by gate, not by review board |
| Measurement | "Add metrics" | SLI, SLO, burn-rate thresholds | Per-client usage to decide a sunset | Which metric would falsify the whole design |
| Communication | Correct | Structured, states assumptions | States what was deliberately left out | States which decision is hardest to reverse |

Two things are not scored at any level: naming more technologies, and speed of recitation.
A candidate who names Kafka, Envoy, and a service mesh without a number has shown vocabulary, not judgement.

### Trade-off analysis is a four-part sentence

A trade-off statement that scores at L6 has four parts: the axis, the quantity, the cost, and the condition that flips it.
Example for retries, built only from sourced facts:

1. Axis: availability of one call versus load on the dependency.
2. Quantity: retrying 3 times (4 attempts) at each of 3 layers produces up to 4^3 = 64 attempts on the database for one user action (SRE book, Addressing Cascading Failures, "Retries").
3. Cost: during a full outage the dependency receives 64x its normal request rate exactly when it is least able to serve it (lab, `simulate_retry_chain([4, 4, 4], 1.0, ...)`).
4. Flip condition: retry at one layer only, or bound retries with a budget; AWS writes that "for low-cost control-plane and data-plane operations, our best practice is to retry at a single point in the stack" (AWS Builders' Library, Timeouts, retries, and backoff with jitter, "Retries and backoff").

HTTP itself supplies the first filter, before any budget.
An idempotent method is one where "the intended effect on the server of multiple identical requests ... is the same as the effect for a single such request", and `PUT`, `DELETE`, and safe request methods are idempotent (RFC 9110 Section 9.2.2).
"A client SHOULD NOT automatically retry a request with a non-idempotent method unless it has some means to know that the request semantics are actually idempotent" and "A proxy MUST NOT automatically retry non-idempotent requests" (RFC 9110 Section 9.2.2).
"A client SHOULD NOT automatically retry a failed automatic retry" (RFC 9110 Section 9.2.2), which is the HTTP-level statement of the single-layer rule.
For `POST`, the standards-track answer is still a draft: `Idempotency-Key` is an Item Structured Header Field whose value MUST be a String (draft-ietf-httpapi-idempotency-key-header-09 Section 2.1, published 2026-11-21, expires 2027-05-25, as of 2026-11), and the draft's error handling says the resource SHOULD reply `400` for a missing key, `422` for a key reused with a different payload, and `409` for a retry that arrives while the original is still being processed (Section 2.7).
The `422` is only possible with fingerprinting: "A resource that does not use fingerprints cannot detect a key reused with a different payload, and handles such a request as a duplicate" (Section 2.4).
The full state machine belongs to [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]] and the multi-phase ledger version to [[System-Design-Drill-Ledger-and-Payment-Processing-API-with-Idempotency-and-Webhooks]]; this note only uses the rule that a retry policy is unsafe without it.

### Failure-mode analysis: five calculations worth knowing cold

**1. Retry amplification across layers.**
The worst-case attempts at the deepest dependency are the product of per-layer attempt counts (`attempt_amplification`).
The SRE book example is 4^3 = 64 for three layers with 3 retries each.
The AWS article describes "a five-deep stack of service calls" with "three retries at each layer" and reports a 243x load increase; 243 is 3^5, which corresponds to 3 attempts per layer, so "three retries" there is loose wording, and 3 retries (4 attempts) per layer would give 4^5 = 1024 (lab `attempt_amplification([4]*5) == 1024`).
Quote the product formula, not either article's figure, when the attempt count matters.

**2. Bounding retries with a throttle.**
gRPC proposal A6 specifies per-server `retryThrottling` with `maxTokens` and `tokenRatio`.
The client keeps `token_count`, initially `maxTokens`; "Every failed RPC will decrement the `token_count` by 1" and "Every successful RPC will increment the `token_count` by `tokenRatio`"; when the count is "less than or equal to the threshold, defined to be `(maxTokens / 2)`, then RPCs will not be retried" (A6, "Throttling Retry Attempts and Hedged RPCs").
`maxTokens` must be in (0, 1000], `tokenRatio` must be greater than 0 with "Decimal places beyond 3 are ignored", and `maxAttempts` must be greater than 1, with "Values greater than 5 are treated as 5 without being considered a validation error" (A6, "Validation of retryThrottling" and "Validation of retryPolicy"); the 5 is a client-side default that channel arguments can change (A6, "Limits on Retries and Hedges").
Only RPCs that fail with a retryable or non-fatal status code, or receive a pushback telling the client not to retry, count as failures for the throttle, which "avoids conflating server failure with responses to malformed requests (such as the `INVALID_ARGUMENT` status code)"; the lab treats every bottom failure as retryable.
The break-even failure fraction follows from the drift of the count: each call changes it by `+tokenRatio` with probability `1 - f` and `-1` with probability `f`, so retries stay enabled in steady state only while `(1 - f) * tokenRatio > f`, that is `f < tokenRatio / (1 + tokenRatio)`, which is 0.1 / 1.1 = 9.09 percent for the A6 example values.
That derivation is this note's, not A6's; the lab measures it (below) and the measured crossover lies between 5 and 15 percent.
The cost is a deliberate loss of availability above the break-even: the throttle trades user success for protecting a dependency that is already failing.
The SRE book offers the coarser alternative of a server-wide retry budget, with the example "only allow 60 retries per minute in a process" (Addressing Cascading Failures, "Retries"), and AWS describes "limiting retries locally using a token bucket" and states "AWS added this behavior to the AWS SDK in 2016" (AWS Builders' Library, "Retries and backoff").
The resilience-tier mechanics are in [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]] and [[Retries-Exponential-Backoff-Full-vs-Decorrelated-Jitter-and-Stamina]]; the metastable collapse that results when you get this wrong is [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]].

**3. The timeout ladder.**
Layer `i` waits `T_i` per attempt for layer `i + 1`, which may spend `A_(i+1) * T_(i+1)` before giving up.
If `T_i < A_(i+1) * T_(i+1)` the outer layer abandons a call that the inner layer keeps working on, so the work is wasted and the retry that follows doubles it (`misaligned_timeouts`; backoff ignored, so the check is a lower bound).
The proxy-side hazard catalogue is [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]] and the taxonomy is [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]].

**4. Overload signalling.**
A server that sheds load should say so in a way that stops retries from helping: `429 Too Many Requests` "indicates that the user has sent too many requests in a given amount of time" and MAY carry `Retry-After` (RFC 6585 Section 4); `503 Service Unavailable` indicates "a temporary overload or scheduled maintenance" and the server MAY send `Retry-After` (RFC 9110 Section 15.6.4).
`Retry-After = HTTP-date / delay-seconds`, where `delay-seconds` is a non-negative decimal integer (RFC 9110 Section 10.2.3).
The SRE book's rule is to "return a specific status when overloaded so that clients and other layers back off and do not retry" (Addressing Cascading Failures).
RFC 9110 also notes that a `503` is not mandatory when overloaded: "Some servers might simply refuse the connection" (Section 15.6.4), so a client cannot rely on seeing the signal.

**5. Queueing, Little's law, and series availability.**
For an M/M/1 queue the mean response time is `S / (1 - rho)`, so a 10 ms service time is 20 ms at 50 percent utilization, 100 ms at 90 percent, and 1 s at 99 percent (lab `mm1_mean_response_s`; the M/M/1 model assumes Poisson arrivals and exponential service, which real APIs violate, so use it for the shape of the curve, not for a forecast).
Little's law gives mean in-flight requests as `L = lambda * W`, so 2000 rps at 50 ms is 100 in flight (`littles_law_in_flight`).
Three dependencies in series, each at 99.9 percent availability, give 0.999^3 = 0.997003 if failures are independent (`serial_availability`), which is below any one of them.
Capacity details belong to [[Capacity-Planning-with-Littles-Law-and-the-Universal-Scalability-Law]] and [[Adaptive-Concurrency-Limits-Littles-Law-Vegas-and-Gradient2]].

### Error budgets turn "reliable" into a threshold

The SRE Workbook defines burn rate as "how fast, relative to the SLO, the service consumes the error budget", where a burn rate of 1 over a 30-day window uses exactly the whole budget (Alerting on SLOs, "4: Alert on Burn Rate").
The budget fraction spent in a window is `burn_rate * window / period`, so the threshold for spending a fraction `p` of the budget in `w` hours of a 720-hour period is `p * 720 / w` (`burn_rate_for`).
That reproduces the workbook's recommended table: 2 percent in 1 hour is 14.4 (page), 5 percent in 6 hours is 6 (page), and 10 percent in 3 days is 1 (ticket) (Alerting on SLOs, Table 5-6, in "5: Multiple Burn Rate Alerts").
The workbook states the fourth value only in prose: "Five percent of a 30-day error budget spend over one hour requires a burn rate of 36" (Alerting on SLOs, "4: Alert on Burn Rate").
A single long window resets slowly after an outage ends, so the workbook adds a short window: "A good guideline is to make the short window 1/12 the duration of the long window" (Alerting on SLOs, "6: Multiwindow, Multi-Burn-Rate Alerts").
The workbook's own counterexample: "A 35x burn rate never alerts, but consumes all of the 30-day error budget in 20.5 hours" when the single-window threshold is 36 (Alerting on SLOs, Table 5-5; the lab computes 720 / 35 = 20.57 hours).
The note on the full alerting design is [[SLIs-SLOs-Error-Budgets-and-Multi-Window-Burn-Rate-Alerting]].

### Contract governance: compatibility has a direction

AIP-180 names three compatibility types: source, wire, and semantic, and says "Existing client code must not be broken by a service updating to a new minor or patch release" (AIP-180, Guidance).
It also scopes itself: the guidance "assumes that APIs are intended to be called from a range of consumers" "with no control over how and when consumers update", and an API with a more limited scope, such as one "only called by client code written by the same team as the API producer", "should carefully consider its own compatibility requirements" (AIP-180, Guidance, notes).
That qualification is what a staff-plus answer uses to avoid over-governing an internal API.

The direction asymmetry is the core of a good contract answer.
In a request the client produces the payload and the server consumes it, so the server may become more permissive but not stricter.
In a response the server produces and the client consumes, so the server may become more constrained but not more varied.
AIP-180 encodes one half of this: "Enum values may be freely added to enums which are only used in request messages" (AIP-180, Adding components), while for response enums "appropriate caution should be used" because "it is possible that user code does not handle new values gracefully", and "New required fields must not be added to existing request messages or resources".
The lab classifier makes the following table executable:

| Change | `REQUEST` (client sends) | `RESPONSE` (server sends) |
|---|---|---|
| Add enum value | `SAFE` | `BREAKING` for closed-enum clients |
| Remove enum value | `BREAKING` | `SAFE` |
| Widen a type | `SAFE` | `BREAKING` |
| Narrow a type | `BREAKING` | `SAFE` |
| Optional to required | `BREAKING` | `SAFE` |
| Required to optional | `SAFE` | `BREAKING` |
| Add required property | `BREAKING` | `SAFE` if old schema is open |
| Add optional property | `RISKY` if typed and old schema is open | `SAFE` if old schema is open, else `BREAKING` |
| Remove property | `RISKY` if new schema is open, else `BREAKING` | `BREAKING` if it was required, else `RISKY` |
| Open or close `additionalProperties` | closing is `BREAKING` | opening is `BREAKING` |

`RISKY` is the class a junior rubric lacks: the schema check passes, but a consumer can still break.
Removing an optional response field passes schema validation yet violates AIP-180's "Any field previously populated by the server must continue to be populated, even if it introduces redundancy" (AIP-180, Adding components).
Adding a typed optional request field passes a "new optional field" rule yet breaks any client that already sends an undeclared field of that name with another type; the lab oracle produces the counterexample `coupon=1` against `{"coupon": {"type": "string"}}`.
That is Hyrum's Law in one instance: "With a sufficient number of users of an API, it does not matter what you promise in the contract: all observable behaviors of your system will be depended on by somebody" (hyrumslaw.com).

The protocol-level counterpart is RFC 9413.
It says extensibility "is sometimes mistaken for an application of the robustness principle", that a well-designed mechanism "establishes clear rules for the handling of elements like new messages or parameters" so that new elements "become entirely expected" (RFC 9413 Section 2.2), and that tolerating unexpected input starts a "pathological feedback cycle" (RFC 9413 Section 4.1, Protocol Decay).
In the RFC's words, "A flaw can become entrenched as a de facto standard" (RFC 9413 Section 4.1).
The practical reading for API contracts: a tolerant reader is a documented rule ("clients MUST ignore unknown members"), not an accident.
RFC 9457 is the model: "Clients consuming problem details MUST ignore any such extensions that they don't recognize; this allows problem types to evolve" (RFC 9457 Section 3.2).
The rules in a team's style guide should say this in the same way; see [[Additive-Schema-Evolution-and-Tolerant-Reader-Patterns]] and [[Compatibility-Taxonomy-Wire-Source-and-Semantic-Compatibility-AIP-180]].

### Deprecation is a signal, not enforcement

`Deprecation` is an Item Structured Header Field whose value MUST be a Date, for example `Deprecation: @1688169599` (RFC 9745 Section 2.1), and `Sunset` carries an HTTP-date (RFC 8594 Section 3).
When both are present, "The timestamp given in the Sunset HTTP header field MUST NOT be earlier than the one given in the Deprecation header field" (RFC 9745 Section 4).
"The act of deprecation does not change any behavior of the resource" (RFC 9745 Section 5), and `Sunset` timestamps are hints: "Clients SHOULD treat Sunset timestamps as hints" (RFC 8594 Section 3).
So a principal-level migration plan pairs the headers with per-client usage telemetry and brownouts, because the header alone cannot tell the producer who has not moved ([[Brownout-Schedules-Per-Client-Usage-Telemetry-and-Safe-Sunsetting]], [[Deprecation-Header-RFC-9745-and-Sunset-Header-RFC-8594]]).

### Governance by mechanism: two postmortems

Both incidents below are contract-governance failures with one structure: two components disagreed about an implicit contract, and a global rollout path had no ring.

CrowdStrike, Channel File 291 (root cause analysis dated 2024-08-06): "The new IPC Template Type defined 21 input parameter fields, but the integration code that invoked the Content Interpreter ... supplied only 20 input values".
The mismatch "evaded multiple layers of build validation and testing", partly because tests used "wildcard matching criteria for the 21st input", and on 2024-07-19 a Template Instance with "a non-wildcard matching criterion for the 21st input parameter" made the interpreter perform "an out-of-bounds memory read beyond the end of the input data array", which held 20 input pointers.
Listed mitigations include "Validate the number of input fields in the Template Type at sensor compile time" (Finding 1) and "Template Instances should have staged deployment" (Finding 6), with canary testing, successive rings, and bake-in time during which telemetry is gathered.
The API lesson is that arity is part of a contract, and a validator that checks content against the declared contract (21) cannot detect that the consumer implements a different one (20); the check has to compare the two sides (CrowdStrike, External Technical Root Cause Analysis, Findings 1 and 6).

Cloudflare, 2019-07-02: a WAF rule with a regular expression that "backtracked enormously and exhausted CPU used for HTTP/HTTPS serving" began deploying automatically at 13:42 UTC through the Quicksilver store, where "On average, we hit a p99 of 2.29s for a change to be distributed to every machine worldwide", and CPU usage spiked to nearly 100 percent across the network; the postmortem says the service "went down for 27 minutes".
"The SOP for a rule change specifically allows it to be pushed globally", unlike Cloudflare's software releases, which go through an internal dogfooding PoP (DOG), then "a small number of customers in an isolated location" (PIG), then Canaries, and only then to the world.
The regex engine "didn't have complexity guarantees" and the test suite "didn't have a way of identifying excessive CPU consumption".
The governance lesson is that an exception to the rollout policy ("by design, the WAF doesn't use this process because of the need to respond rapidly to threats") was granted by default for a whole class of changes, so the fastest path had the largest blast radius.

A staff-plus answer uses these as pattern evidence, not decoration: for any change class in the design, which ring does it go through, and what is the global-push exception?

### How to run the interview answer

This is practice advice, not sourced fact, and the order is the one that has worked in the vault's drills:

1. Restate the requirement with two or three numbers (request rate, latency target, availability target) and say which you assumed.
2. Give the simplest design that meets them and name its first bottleneck.
3. Walk one failure end to end with arithmetic (a retry or timeout calculation above).
4. State the contract: request and response schemas, error format ([[Problem-Details-for-HTTP-APIs-RFC-9457]]), and the compatibility rule for the next change.
5. State the rollout ring, the SLO and burn-rate threshold, and the metric that would make you reverse the design.
6. Say what you left out and the cost of leaving it out.

The sibling drills apply this loop to concrete systems: [[System-Design-Drill-Multi-Tenant-Global-Rate-Limiter-and-Quota-Gateway]], [[System-Design-Drill-High-Fan-Out-Webhook-and-Event-Delivery-Platform]], [[System-Design-Drill-Multi-Model-Streaming-AI-Gateway-with-TPM-Quotas]], and [[System-Design-Drill-Ten-Year-API-Versioning-and-Zero-Downtime-Schema-Evolution-Engine]].
The review drills are [[API-Design-Review-Drill-Critiquing-and-Fixing-a-Flawed-REST-OpenAPI-Spec]] and [[Debug-This-API-Production-Incident-Exercises-in-FastAPI-and-SQLAlchemy]]; this note covers neither's content.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Attempts at the database, 3 layers, 3 retries each | 4^3 = 64 | SRE book, Addressing Cascading Failures; lab `attempt_amplification([4, 4, 4]) == 64` and measured `bottom/req = 64.0000` at 100 percent failure |
| AWS five-layer example | 243x (equals 3^5) | AWS Builders' Library; lab `attempt_amplification([3]*5) == 243`; 4 attempts per layer gives 1024 in the lab |
| SRE server-wide retry budget example | 60 retries per minute per process | SRE book, Addressing Cascading Failures |
| gRPC `retryThrottling` example | `maxTokens` 10, `tokenRatio` 0.1, retries off at count <= 5 | gRPC A6 |
| gRPC `maxTokens` range, `maxAttempts` cap | (0, 1000]; values above 5 treated as 5 | gRPC A6 validation rules |
| Throttle break-even failure fraction | 0.1 / 1.1 = 9.09 percent | Derived in this note; lab shows throttle and no-throttle results identical at 5 percent and diverging at 15 percent (table below) |
| Burn rate for 2 percent of budget in 1 hour (30-day SLO) | 14.4 | SRE Workbook Table 5-6; lab `burn_rate_for(0.02, 1)` |
| Burn rate for 5 percent in 6 hours; 10 percent in 3 days | 6; 1 | SRE Workbook Table 5-6; lab |
| Hours to exhaust at burn rate 35 | 20.57 (workbook says 20.5) | Lab `hours_to_exhaust(35)`; workbook text |
| Downtime allowed by 99.9 percent over 30 days | 43.2 minutes | Lab `allowed_downtime_minutes(0.999)` |
| Three 99.9 percent dependencies in series | 0.997003 | Lab `serial_availability` (independence assumed) |
| M/M/1 mean response, `S` = 10 ms, `rho` = 0.5, 0.9, 0.99 | 20 ms, 100 ms, 1 s | Lab `mm1_mean_response_s` |
| Cloudflare 2019-07-02 outage duration | 27 minutes | Cloudflare postmortem |
| Cloudflare Quicksilver global propagation | p99 2.29 s on average; about 350 changes per second on average | Cloudflare postmortem |
| 5 percent of a 30-day budget in 1 hour | burn rate 36 | SRE Workbook, "4: Alert on Burn Rate" (prose, not a table); lab `burn_rate_for(0.05, 1)` |
| CrowdStrike Channel File 291 field arity | 21 declared versus 20 supplied | CrowdStrike RCA, 2024-08-06 |
| `Idempotency-Key` draft | draft-ietf-httpapi-idempotency-key-header-09, expires 2027-05-25 | datatracker page, as of 2026-11 |

Measured in the lab (command `uv run --frozen python` on a throwaway script calling `simulate_retry_chain([4, 4, 4], rate, 10000, throttle=...)`, `seed=0`, CPython 3.14.6, macOS 27.3 arm64; re-run in the fact-check on 2026-11-28 with identical results):

| Bottom failure rate | Throttle | Bottom attempts per request | User success |
|---|---|---|---|
| 0.00 | off | 1.0000 | 1.0000 |
| 0.00 | on | 1.0000 | 1.0000 |
| 0.05 | off | 1.0579 | 1.0000 |
| 0.05 | on | 1.0579 | 1.0000 |
| 0.15 | off | 1.1763 | 1.0000 |
| 0.15 | on | 1.0032 | 0.8531 |
| 0.30 | off | 1.4225 | 1.0000 |
| 0.30 | on | 1.0022 | 0.7065 |
| 1.00 | off | 64.0000 | 0.0000 |
| 1.00 | on | 1.0009 | 0.0000 |

Read the table as the whole argument: at 5 percent failure the throttle is free, at 30 percent it gives up 29 percent of user successes (0.7065) to cut dependency load from 1.4225 to 1.0022 attempts per request, and at total outage it is the only thing standing between a dependency and 64x load.
These are simulated counts from an independent-failure model with one Mersenne Twister stream, not production measurements; a real dependency's failures are correlated, which makes retries less effective than shown.

## Portability

| Leg | Result | Evidence |
|---|---|---|
| CPython 3.12.13 | 66 passed | `uv run --frozen --python 3.12 pytest ...` in a separate environment, macOS 27.3 arm64 |
| CPython 3.13.18 | 66 passed | same command with `--python 3.13` |
| CPython 3.14.6 (workspace interpreter) | 66 passed | default `uv run --frozen pytest ...` |
| CPython 3.14.10 (Homebrew) | 66 passed | `--python /opt/homebrew/bin/python3.14` |
| CPython 3.15.2 (Homebrew) | 66 passed | `--python /opt/homebrew/bin/python3.15` |
| CPython 3.15.0b3 free-threaded, GIL disabled (`sys._is_gil_enabled()` is `False`) | 66 passed with a reduced dependency set | the full workspace cannot be installed there (`psycopg-binary 3.3.8` has no `cp315t` wheel); ran with only `pydantic 2.14.3`, `pydantic-core 2.50.4`, `jsonschema 4.26.0`, `pytest 9.2.0`, `pytest-asyncio 1.4.1.post1` |
| CPython 3.15.0b3 (uv-managed) with the full workspace | not green | `pytest` aborts at startup with `ModuleNotFoundError: No module named 'hypothesis._native'` raised from the pinned `hypothesis` package; not investigated further, and it is not a lab-test failure because no test ran; the Homebrew 3.15.2 leg above is the proven one |
| pydantic 2.14.3, pydantic-core 2.50.4, jsonschema 4.26.0 | pinned in `labs/uv.lock` | only these point releases were run |
| Uvicorn, Hypercorn, Granian | not exercised | the lab is in-process arithmetic and schema logic with no server |
| HTTP/1.1, HTTP/2, HTTP/3 | not exercised | RFC 9110 semantics (retry safety, `Retry-After`) are defined independently of the wire version; gRPC A6 applies to gRPC channels |
| Debian Trixie and Alpine containers | not run | container legs are outside this draft's scope |

The matrix versions in the style contract (3.12.16, 3.13.18, 3.14.10, 3.15.2, 3.15.2t) are not all the ones this machine provides; the table lists the releases that actually ran.
The fact-check on 2026-11-28 re-ran only the 3.14.6 workspace leg (66 passed); the other legs are the drafter's runs, not repeated because lab matrix checks are paused.
The lab uses `enum.StrEnum` (3.11+) and `zip(..., strict=True)` (3.10+), both inside the `requires-python = ">=3.12"` floor.
A Python `Enum` with a `_missing_` classmethod makes pydantic 2.14.3 return the fallback member instead of raising, which `test_tolerant_reader_survives_both_additive_changes` asserts; the source states that "the `_missing_` hook of the enum class is now called by the enum validator" (pydantic-core 2.50.4 `pydantic_core/core_schema.py`, `enum_schema`).
The Rust validator confirms it: when the member lookup misses, `EnumValidator::validate` "Fall[s] back to calling the enum class (it handles calling `_missing_()` and such)", maps a `ValueError` to the `enum` validation error, and propagates any other exception, so a `_missing_` that returns a non-member surfaces its `TypeError` (pydantic-core 2.50.4 `src/validators/enum_.rs`, `EnumValidator::validate`, read at the `pydantic` v2.14.3 tag under `pydantic-core/`, whose `Cargo.toml` version is 2.50.4; the standalone `pydantic-core` repository tag returns 404 because the crate moved into the `pydantic` monorepo).
In strict mode with Python input the same function rejects a non-member before that fallback, so the tolerant mapping applies to lax validation, which is what the lab uses.

## Worked example

The implementation is [implementation](../labs/src/api_labs/f25_interview_drills_and_design_reviews/seniority_bar.py) and the test is [test](../labs/tests/f25_interview_drills_and_design_reviews/test_the_staff_principal_and_distinguished_api_engineering_bar.py).
The module has four parts that mirror the sections above: retry amplification and the A6 throttle, timeout ladder and SLO arithmetic, a direction-aware compatibility classifier cross-checked by a `jsonschema` oracle, and the closed-enum client trap.

The A6 throttle, copied from the module:

```python
class RetryThrottle:
    """Per-server token bucket from gRPC proposal A6 (`retryThrottling`).

    The count starts at `max_tokens`, a failed RPC subtracts 1, a successful RPC adds
    `token_ratio`, and retries are refused while the count is <= `max_tokens / 2`.
    """

    def __init__(self, max_tokens: int = 10, token_ratio: float = 0.1) -> None:
        if not 0 < max_tokens <= 1000:
            raise ValueError("max_tokens must be in (0, 1000]")
        if token_ratio <= 0:
            raise ValueError("token_ratio must be > 0")
        self.max_tokens = float(max_tokens)
        self.token_ratio = token_ratio
        self.tokens = float(max_tokens)

    def allows_retry(self) -> bool:
        return self.tokens > self.max_tokens / 2

    def record_failure(self) -> None:
        self.tokens = max(0.0, self.tokens - 1.0)

    def record_success(self) -> None:
        self.tokens = min(self.max_tokens, self.tokens + self.token_ratio)
```

The chain simulation (simplified excerpt: signature type annotations, the docstring, and the `noqa` comment trimmed; the lab file has the full text):

```python
def simulate_retry_chain(attempts_per_layer, bottom_failure_rate, requests, *, throttle, seed=0):
    rng = random.Random(seed)
    throttles = [RetryThrottle() if throttle else None for _ in attempts_per_layer]
    bottom_attempts = 0

    def bottom() -> bool:
        nonlocal bottom_attempts
        bottom_attempts += 1
        return rng.random() >= bottom_failure_rate

    def call(depth: int) -> bool:
        if depth == len(attempts_per_layer):
            return bottom()
        layer_throttle = throttles[depth]
        for attempt in range(attempts_per_layer[depth]):
            if attempt > 0 and layer_throttle is not None and not layer_throttle.allows_retry():
                break
            ok = call(depth + 1)
            if layer_throttle is not None:
                if ok:
                    layer_throttle.record_success()
                else:
                    layer_throttle.record_failure()
            if ok:
                return True
        return False

    successes = sum(1 for _ in range(requests) if call(0))
    return StormResult(requests, bottom_attempts, successes)
```

Each layer owns its throttle, as a per-process budget would; the first attempt is always sent and only retries consult `allows_retry`.

The direction logic (simplified excerpt: only the per-property rules, with type annotations, comments, the `out` list setup, the `enum-replaced` branch, and the `return` trimmed; `_types`, `_enum`, and the property add and remove branches are in the lab file):

```python
def _property_changes(name, old, new, was_required, now_required, d):
    request = d is Direction.REQUEST
    if was_required != now_required:
        breaking = now_required if request else was_required
        out.append(Change(name, "required-changed", _verdict(breaking)))
    old_t, new_t = _types(old), _types(new)
    if old_t != new_t:
        widened = new_t is None if old_t is None or new_t is None else old_t < new_t
        out.append(Change(name, "type-widened" if widened else "type-narrowed",
                          _verdict(widened != request)))
    old_e, new_e = _enum(old), _enum(new)
    if old_e != new_e:
        widened = new_e is None if old_e is None or new_e is None else old_e < new_e
        rule = "enum-value-added" if widened else "enum-value-removed"
        out.append(Change(name, rule, _verdict(widened != request)))
```

The expression `widened != request` is the whole direction asymmetry in one comparison: widening is breaking exactly when the payload is a response, and narrowing is breaking exactly when it is a request.

The oracle is independent of those rules.
It enumerates instances over a finite product of sample values (`absent`, `1`, `"a"`, `"z"`, `None`, every enum value, plus an undeclared `extra` property) and asks `jsonschema` 4.26.0 `Draft202012Validator` whether any instance valid for the producer is invalid for the consumer.
Every `BREAKING` verdict must have a counterexample, every `SAFE` verdict must have none, and the `RISKY` verdicts are pinned to the two that are schema-pessimistic (`SCHEMA_PESSIMISTIC` in the test) and the one that is silent loss of behavior.

The closed-enum trap and its tolerant counterpart:

```python
class StrictOrder(BaseModel):
    """A client model written the way many generated SDKs are: closed enum, no extras."""

    model_config = ConfigDict(extra="forbid")

    id: int
    status: Literal["pending", "paid"]


class TolerantOrder(BaseModel):
    """Tolerant reader: ignores unknown fields (pydantic default) and maps unknown enum values."""

    id: int
    status: OrderStatus
```

`ConfigDict(extra=...)` accepts `'allow'`, `'ignore'`, or `'forbid'` and defaults to `'ignore'` (pydantic 2.14.3 `pydantic/config.py`, `ConfigDict.extra`).
On the server side the mirror image exists in FastAPI: when a `response_model` is declared and the returned value fails validation, `serialize_response` raises `ResponseValidationError`, so a server-side closed enum that lags behind a data change turns into a `500` (fastapi 0.162.0 `fastapi/routing.py`, `serialize_response`).

Captured run, command `uv run --frozen pytest tests/f25_interview_drills_and_design_reviews/test_the_staff_principal_and_distinguished_api_engineering_bar.py -q` from `labs/`, CPython 3.14.6, macOS 27.3 arm64:

```text
..................................................................       [100%]
66 passed in 0.58s
```

Captured ad-hoc output (a throwaway script importing the module, not part of the lab), same interpreter:

```text
REQUEST [Change(path='status', rule='enum-value-added', verdict=<Verdict.SAFE: 'safe'>)]
RESPONSE [Change(path='status', rule='enum-value-added', verdict=<Verdict.BREAKING: 'breaking'>)]
None
id=1 status=<OrderStatus.UNKNOWN: 'unknown'>
```

The last two lines are `parse_with(StrictOrder, {"id": 1, "status": "refunded"})` and `parse_with(TolerantOrder, {"id": 1, "status": "refunded", "coupon": "X"})`.

Mutation testing was not run for this draft or its fact-check by instruction, so the claim that each test fails when its mechanism is removed rests on the tests' structure (for example the oracle cross-check and exact-value assertions such as `bottom_attempts == 64 * 100`), not on a recorded mutation run.

## Pitfalls

> [!warning] Retrying at every layer
> Trigger: client, gateway, service, and database driver each retry 3 times on `5xx` or timeout.
> Symptom: a dependency brownout becomes an outage because load on it multiplies by the product of attempts (64x for three layers at 4 attempts), and retry-rate graphs look like a symptom rather than the cause (SRE book, Addressing Cascading Failures).
> Fix: retry at one layer, add a budget or A6-style throttle, and return `429` or `503` with `Retry-After` so upstream layers stop; see [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]].

> [!warning] "Additive" treated as "safe" for responses
> Trigger: a new enum value or new field ships in a response because "adding is backward compatible".
> Symptom: a client with `Literal` or a closed enum, or with `extra="forbid"`, rejects the payload; the lab's `StrictOrder` returns `None` for both `status="refunded"` and an extra `coupon` field while the `TolerantOrder` parses both.
> Fix: publish the rule that clients must ignore unknown members and handle unknown enum values (RFC 9457 Section 3.2 is the model wording), mark response enums as open in the schema, and gate with a direction-aware diff ([[Breaking-Change-Detection-and-Semantic-OpenAPI-Diffing]]).

> [!warning] A throttle set without knowing the dependency's steady failure rate
> Trigger: A6-style `maxTokens` 10 and `tokenRatio` 0.1 on a dependency that fails 15 to 30 percent of calls in normal operation.
> Symptom: retries are disabled most of the time and user success falls (lab, 10,000 requests, `seed=0`: 0.7065 at 30 percent bottom failure and 0.8531 at 15 percent; a 20,000-request run at 15 percent gives 0.8528).
> Fix: set `tokenRatio` from the steady failure rate (break-even `r / (1 + r)`), or fix the dependency; do not tune the throttle to hide a chronic error rate.

> [!warning] Inverted timeout ladder
> Trigger: the outer layer waits 1.0 s for a callee that makes 3 attempts of 0.5 s each.
> Symptom: the outer layer retries while the callee is still working on the first call, so the dependency sees the abandoned and the new request at once (`misaligned_timeouts([1.0, 0.5, 0.2], [1, 3, 3]) == [0, 1]`).
> Fix: outer timeout at least the callee's worst case, or propagate a deadline and cancel downstream work ([[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]]).

> [!warning] A global-push exception for "fast" change classes
> Trigger: configuration, rules, or content updates are exempt from rollout rings because they must respond to threats quickly.
> Symptom: the exempt class has the largest blast radius: Cloudflare 2019-07-02 (27 minutes, global) and CrowdStrike 2024-07-19 (a content update parsed against a different arity than the validator assumed).
> Fix: rings and bake time for every change class, with an explicit, audited emergency path that is not the default.

> [!warning] Treating `Deprecation` or `Sunset` as enforcement
> Trigger: a team announces a retirement and sets the headers.
> Symptom: the date arrives, large clients are still on the old version, and the team either extends indefinitely or breaks them; RFC 9745 Section 5 states deprecation "does not change any behavior of the resource" and RFC 8594 Section 3 calls `Sunset` a hint.
> Fix: pair headers with per-client usage telemetry, direct outreach, and scheduled brownouts.

> [!warning] Alerting on a single long window
> Trigger: one 6-hour or 36-hour window at a fixed threshold.
> Symptom: the alert keeps firing long after the outage ends, or never fires for a burn rate just under the threshold (the workbook's 35x example exhausts the budget in 20.5 hours without alerting).
> Fix: multi-window, multi-burn-rate alerts with a short window of one twelfth of the long one (Alerting on SLOs, "6: Multiwindow, Multi-Burn-Rate Alerts").

> [!warning] Performing seniority instead of showing it
> Trigger: a candidate lists technologies and patterns without quantities.
> Symptom: the interviewer cannot check any claim, so every follow-up exposes a missing number.
> Fix: for each claim, give the number, the failure it causes, and the measurement that would show it; this is the vault's rubric and the part of the note most open to disagreement.

## Security and robustness

Threat model for the topics in this note: the attacker is either a traffic source that exploits amplification, a client that exploits a permissive contract, or an internal change that bypasses a gate.

- Resource consumption: OWASP API4:2023 Unrestricted Resource Consumption is the security framing of retry amplification and missing limits; it lists missing "Execution timeouts" as a vulnerability condition and its prevention list includes rate limiting ("Implement a limit on how often a client can interact with the API within a defined timeframe").
  A retrying client population is a self-inflicted version of the attack, so retry budgets and `Retry-After` belong in the threat model ([[Multi-Tier-Rate-Limiting-Quotas-Concurrency-Limits-and-Cost-Budgets]]).
- Property-level exposure: OWASP API3:2023 Broken Object Property Level Authorization covers property-level exposure and modification, and its 2023 text marks those two cases "previously named" Excessive Data Exposure and Mass Assignment.
  The `extra` setting is a security control as well as a compatibility one: `forbid` on request models rejects unknown properties, while `ignore` silently drops them; on responses, a declared `response_model` limits what leaves the server.
  The trade-off is real: `forbid` on a request model protects against mass assignment but turns every additive client-side change into a `4xx`, so apply it to request bodies you own and not to payloads you merely forward.
- Inventory: OWASP API9:2023 Improper Inventory Management warns that "Running multiple versions of an API requires additional management resources from the API provider and expands the attack surface", and that attackers get in "through old API versions or endpoints left running unpatched and using weaker security requirements".
  A deprecation that never completes is therefore a vulnerability, not only an inconvenience ([[API-Estate-Inventory-Cataloging-RFC-9727-and-Shadow-API-Discovery]]).
- Tolerance and security: RFC 9413 Section 6 (Security Considerations) states "Hiding the consequences of protocol variations encourages the hiding of issues, which can conceal bugs and make them difficult to discover", and that the consequences are "especially acute for any protocol where security depends on agreement about semantics of protocol elements".
  A tolerant reader must therefore ignore unknown members without acting on them: ignoring is safe, interpreting an unknown value as the nearest known one is not (the lab maps to `UNKNOWN`, not to `PENDING`).
- Retries and side effects: an automatic retry of a non-idempotent write without a key duplicates the side effect; the safe pattern is a key with payload fingerprinting, which lets the server reply `422` when the same key is reused with a different payload (draft-09 Sections 2.4 and 2.7).
- Defense in depth for rollout: validation at author time, validation at the consumer's declared contract (the CrowdStrike gap), staged deployment with telemetry, and a kill switch that does not depend on the failing system (Cloudflare wrote "with our Access service down we couldn't authenticate to our internal control panel"; the global WAF terminate was proposed at 14:02 and executed at 14:07).

## The principal's view

The decision a staff-plus engineer makes about interview-grade API thinking is where to place enforcement: in people, in process, or in the toolchain.
The consistent answer across the sources in this note is the toolchain, because its cost per change is constant while review capacity is not.

- Compatibility: encode the direction-aware rules as a diff gate on every schema change, and keep a human exception path for the `RISKY` class, since that class is where judgement about real clients is needed ([[Running-an-API-Design-Review-Board-Lightweight-AIPs-and-Review-Checklists]], [[Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories]]).
  The trade-off: a strict gate slows internal teams that control their own clients, which AIP-180 itself says may follow looser rules.
- Retries: put the retry policy in one place (a client library or the mesh), version its defaults, and make the budget visible; the organizational downside is a shared dependency that every team must trust ([[Golden-Path-API-Service-Templates-and-Internal-Platform-Chassis]]).
- Rollout: every change class gets a ring, including configuration and content; the cost is slower emergency response, paid for by a documented emergency path.
- Deprecation: measure per-client usage before announcing a date, because the headers are hints.
- Protocol choice: where compatibility must be mechanical, a schema language with field numbers and a breaking-change linter (Protocol Buffers with `buf`) makes some of the `RISKY` class impossible to express, at the cost of tooling and a binary wire format; GraphQL moves the evolution burden to field deprecation and client-driven selection.
  JSON with OpenAPI is the lowest common denominator, which is why its compatibility rules need the explicit direction table above.
- When to choose differently: for an internal API with one consumer team deployed in lockstep, spend nothing on versioning ceremony and use a typed shared library; for a public API with unknown clients, spend on telemetry and brownouts.

The organizational trade-off at L8+ is that mechanisms encode today's understanding, so every gate needs an owner and a way to be wrong cheaply.
The question to leave a room with is not "is this design right" but "which assumption in this design, if false, is hardest to detect and most expensive to reverse".

## Interview questions

> [!question] L5: A client retries a failed `POST /payments` after a read timeout, so what can go wrong and what do you add?
>
> > [!success]- Answer
> > The original request may have succeeded, so the retry can create a second charge.
> > RFC 9110 Section 9.2.2 says a client SHOULD NOT automatically retry a non-idempotent method unless it can know the semantics are idempotent or detect that the original was never applied.
> > Add a client-generated `Idempotency-Key`, store the key with a fingerprint of the request, and return the stored result for a repeat.
> > The IETF draft (draft-ietf-httpapi-idempotency-key-header-09 Section 2.7) says the resource SHOULD reply `422` for a reused key with a different payload and `409` for a retry that arrives while the original is still being processed.
> >
> > Follow-up: how long must the server keep keys, and what happens to a retry that arrives after expiry?

> [!question] L5: What is the difference between `429` and `503`, and what header helps the client?
>
> > [!success]- Answer
> > `429` means this user sent too many requests in a given time (RFC 6585 Section 4); `503` means the server is temporarily overloaded or in maintenance (RFC 9110 Section 15.6.4).
> > Both MAY carry `Retry-After`, whose value is an HTTP-date or a non-negative integer number of seconds (RFC 9110 Section 10.2.3).
> > The distinction matters because `429` tells the caller to slow down while `503` tells every caller the service is struggling.
> > A server under heavy load may drop connections instead of sending either (RFC 9110 Section 15.6.4 note).
> >
> > Follow-up: should a client retry a `429` at all, and for which methods?

> [!question] L5: Is it a breaking change to add a new value `refunded` to a `status` field in a `GET` response?
>
> > [!success]- Answer
> > It is breaking for any client with a closed enum, and AIP-180 says response enums "which are expected to receive new values should document this" and that "appropriate caution should be used" when adding them (AIP-180, Adding components).
> > Adding the same value to a request enum is safe, because the server only becomes more permissive.
> > The fix is a documented rule that clients must tolerate unknown values, plus a schema that marks the enum as open.
> >
> > Follow-up: how would a generated SDK in a statically typed language surface an unknown value?

> [!question] L6: What does this code print?
> ```python
> t = RetryThrottle(10, 0.1)
> for _ in range(5):
>     t.record_failure()
> print(t.tokens, t.allows_retry())
> t.record_success()
> print(t.tokens, t.allows_retry())
> ```
>
> > [!success]- Answer
> > The output is `5.0 False` and then `5.1 True`.
> > The count starts at 10, five failures bring it to 5.0, and A6 disables retries while the count is less than or equal to `maxTokens / 2`, which is 5.0.
> > One success adds `tokenRatio`, giving 5.1, which is above the threshold, so a single retry is allowed again.
> > This is the captured output from the lab module on CPython 3.14.6.
> >
> > Follow-up: with `tokenRatio` 0.1, how many consecutive successes does it take to buy back one retry from the lowest enabled state, and what does that say about steady-state retry rate?

> [!question] L6: When three chained services each retry 3 times (4 attempts) and the database fails for 60 seconds, what load does the database see and how do you fix it?
>
> > [!success]- Answer
> > The worst case is 4 x 4 x 4 = 64 attempts per user request (SRE book, Addressing Cascading Failures; lab `attempt_amplification`).
> > In the lab simulation with a total outage and no throttle the bottom dependency received exactly 64.0 attempts per request.
> > Fix it by retrying at one layer, adding a per-process retry budget or an A6-style throttle (which held the simulated load to 1.0009 attempts per request), returning `503` with `Retry-After`, and aligning timeouts so outer layers do not abandon in-flight work.
> > The cost of the throttle is lost user success when the dependency's steady failure rate is above about 9 percent with the default values.
> >
> > Follow-up: what changes if the call is a non-idempotent write, and where would the budget live in a service mesh?

> [!question] L6: Debug this API: after a deploy the mobile app (version 3.2) shows "something went wrong" on the orders screen while the integration tests and `curl` look fine.
>
> > [!success]- Answer
> > The deploy added `status="refunded"` and a `coupon` field to `GET /orders/{id}`; the app's generated model has a closed enum and rejects unknown fields, so it fails to parse, as the lab's `StrictOrder` does (`parse_with(StrictOrder, {"id": 1, "status": "refunded"})` returns `None`).
> > Integration tests pass because they use the new client or raw JSON, not the oldest deployed client.
> > Immediate fix: roll the value back behind a flag or gate it by client version, then publish the tolerant-reader rule and regenerate the SDK with an `UNKNOWN` member.
> > Prevention: a direction-aware diff gate that flags `enum-value-added` on a response as `BREAKING`, and a contract test that replays recorded payloads against the oldest supported client.
> >
> > Follow-up: how would you find which client versions are still in the field before the next change?

> [!question] L6: Why are burn-rate thresholds 14.4, 6, and 1, and why does the alert need two windows?
>
> > [!success]- Answer
> > A threshold is `budget_fraction * period_hours / window_hours`: 2 percent in 1 hour is 0.02 x 720 / 1 = 14.4, 5 percent in 6 hours is 6, and 10 percent in 3 days is 1 (SRE Workbook Table 5-6; lab `burn_rate_for`).
> > A single long window keeps firing after the outage ends, because the long average stays above the threshold; a short window one twelfth the length resets in about that time.
> > Page on the fast burns and ticket on the slow one, so the response matches how soon the budget would be exhausted.
> >
> > Follow-up: what does a 35x burn rate do to a 30-day budget when your page threshold is 36?

> [!question] L7: How do you change the meaning of a response field on a public API with 4,000 clients?
>
> > [!success]- Answer
> > Treat it as a semantic compatibility break (AIP-180, Semantic changes: "Code will often depend on API behavior and semantics, even when such behavior is not explicitly supported or documented") and do not change the field in place.
> > Add a new field or a new version, keep populating the old one, announce with `Deprecation` and `Sunset` (the latter not earlier than the former, RFC 9745 Section 4), and measure per-client usage of the old field.
> > Use brownouts to find silent consumers, because the headers do not change behavior (RFC 9745 Section 5).
> > Decide the end date from telemetry, not from the calendar, and record who was granted an extension and why.
> >
> > Follow-up: what do you do about a top-five customer who will not migrate by the sunset date?

> [!question] L7: What do you change when your organization's last two incidents were both global config pushes?
>
> > [!success]- Answer
> > Find the exemption: both Cloudflare 2019-07-02 and CrowdStrike 2024-07-19 had a change class that bypassed staged rollout by policy or by omission (Cloudflare's SOP "specifically allows it to be pushed globally"; CrowdStrike's mitigations added staged deployment and compile-time validation of field counts).
> > Put every change class through rings with bake time and automatic rollback on telemetry, make the emergency path explicit and audited, and validate producer and consumer against each other rather than each against its own declaration.
> > Also test the break-glass path itself, because Cloudflare's team could not authenticate to the control panel during the outage.
> >
> > Follow-up: how do you keep the ring process from becoming the reason people route around it?

> [!question] L8+: Design the governance for API compatibility across 300 services without a central review board.
>
> > [!success]- Answer
> > Encode the contract rules as a gate: a direction-aware schema diff on every pull request with a small, owned list of `RISKY` rules that require an explicit waiver, so humans are spent only where the rules cannot decide.
> > Give each service an SLO and burn-rate alerts, publish per-client usage so deprecation decisions are data, and add a catalog so zombie versions are visible (OWASP API9:2023).
> > Make the policy itself versioned and measurable: record false positives and waivers, review them quarterly, and retire any rule that the data says is wrong.
> > The failure to design against is a gate that everyone bypasses; keep the paved road faster than the bypass.
> >
> > Follow-up: which single metric would tell you the governance is failing before an incident does?

## Related

Prerequisites: [[System-Design-Drill-Ten-Year-API-Versioning-and-Zero-Downtime-Schema-Evolution-Engine]]

Next: [[Project-1-Minimal-ASGI-3-0-Server-and-Router-from-Asyncio-Sockets-and-H11]]

See also: [[What-Happens-When-a-Client-Calls-Your-FastAPI-Endpoint-End-to-End]], [[Predict-the-Output-Pydantic-v2-Coercion-Validators-and-Serialization-Edge-Cases]], [[Predict-the-Output-FastAPI-Dependencies-Yield-Scopes-and-Starlette-Middleware]], [[Predict-the-Output-Asyncio-TaskGroups-Cancellation-and-SQLAlchemy-Sessions]], [[Anatomy-of-Breaking-Changes-in-HTTP-and-JSON-APIs]], [[Breaking-Change-Detection-and-Semantic-OpenAPI-Diffing]], [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]], [[Error-Taxonomy-Retryability-and-Client-Contract-Design]], [[SLIs-SLOs-Error-Budgets-and-Multi-Window-Burn-Rate-Alerting]], [[Zero-Downtime-Blue-Green-Canary-and-Cell-Based-API-Deployments]], [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]]

- Lab: `labs/tests/f25_interview_drills_and_design_reviews/test_the_staff_principal_and_distinguished_api_engineering_bar.py`

## Further reading

- RFC 9110 Sections 9.2.2, 10.2.3, and 15.6.4 (https://www.rfc-editor.org/rfc/rfc9110.html): the retry-safety rules, `Retry-After`, and `503`.
- RFC 6585 Section 4 (https://www.rfc-editor.org/rfc/rfc6585.html): the definition of `429 Too Many Requests`.
- RFC 9413 (https://www.rfc-editor.org/rfc/rfc9413.html): why unplanned tolerance entrenches flaws and what extensibility must specify.
- RFC 9457 Section 3.2 (https://www.rfc-editor.org/rfc/rfc9457.html): the normative "ignore unrecognized extensions" rule for error bodies.
- RFC 9745 and RFC 8594 (https://www.rfc-editor.org/rfc/rfc9745.html, https://www.rfc-editor.org/rfc/rfc8594.html): `Deprecation` and `Sunset` syntax, ordering, and the statement that they do not change behavior.
- draft-ietf-httpapi-idempotency-key-header-09 (https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/): the in-progress standard for safe `POST` retries.
- Google SRE book, Addressing Cascading Failures (https://sre.google/sre-book/addressing-cascading-failures/): the 64x retry example and retry budgets.
- Google SRE Workbook, Alerting on SLOs (https://sre.google/workbook/alerting-on-slos/): burn rates and the multiwindow table.
- AWS Builders' Library, Timeouts, retries, and backoff with jitter (https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/): single-point retries and token-bucket retry limiting.
- gRPC proposal A6 (https://raw.githubusercontent.com/grpc/proposal/master/A6-client-retries.md): the normative retry and throttling algorithm used by the lab.
- Google AIP-180 (https://google.aip.dev/180): source, wire, and semantic compatibility rules.
- Hyrum's Law (https://www.hyrumslaw.com/): the statement of implicit interfaces.
- Cloudflare, "Details of the Cloudflare outage on July 2, 2019" (https://blog.cloudflare.com/details-of-the-cloudflare-outage-on-july-2-2019/): a global-push exception causing a global outage.
- CrowdStrike, "Channel File 291 Incident Root Cause Analysis" (https://www.crowdstrike.com/wp-content/uploads/2024/08/Channel-File-291-Incident-Root-Cause-Analysis-08.06.2024.pdf): an arity mismatch between a validator and a consumer.
- OWASP API Security Top 10 2023, API3, API4, and API9 (https://owasp.org/API-Security/editions/2023/en/0xa3-broken-object-property-level-authorization/): the security framing of properties, resource consumption, and inventory.
