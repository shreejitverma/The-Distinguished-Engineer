---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://www.rfc-editor.org/rfc/rfc9700.html"
  - "https://www.rfc-editor.org/rfc/rfc8725.html"
  - "https://docs.python.org/3/library/graphlib.html"
  - "https://asgi.readthedocs.io/en/latest/specs/main.html"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2023-44487"
---

# Study Plans and Reading Paths Through 20-API-Engineering by Track: Backend SDE (L4-L5), Staff API/Platform Engineer (L6), Security Engineer, AI Engineer, and Principal/Distinguished (L7-L8+)

> [!summary] Claim
> A reading path through 374 notes is only trustworthy if it is prerequisite-closed, topologically ordered, and packed into weekly time boxes without reordering, and this note ships five such paths whose size, order, and schedule are computed and tested by a small lab rather than asserted.

Part of [Reference](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: a track is a map from folder number to chosen notes; `close_prerequisites` adds every transitive prerequisite folder as a three-note skim, `topological_order` emits folders lowest-number-first among the ready ones, and `schedule` packs 90-minute note blocks into weeks in that order.
- Contract rule: a path is valid only if `prerequisite_violations(path) == []`, meaning every prerequisite folder is present and earlier; the five shipped tracks and 60 hypothesis-generated (derandomized) folder selections all satisfy it.
- Trap: weekly hours are not fungible, because a 10 h/week budget holds six 90-minute notes (540 min) and wastes 60, so the 374-note principal path takes 63 weeks, not the 57 that total minutes suggest.
- Portability: the planner is stdlib-only and was run on CPython 3.14.6 only; the folder counts were checked against the vault README files on 2026-11-29 (27 folders, 374 notes, zero mismatches).
- When not to use: do not follow a path for an incident, an interview next week, or a lookup; use the sibling reference notes and the folder READMEs instead, and treat the hour figures as planning assumptions, not measurements.

## Mental model

```mermaid
flowchart LR
    R["Folder README files<br/>Learning order lists"] --> C["CATALOG<br/>27 folders, 374 notes,<br/>editorial prerequisite edges"]
    T["Track<br/>folder -> chosen notes"] --> K["close_prerequisites<br/>add missing prerequisite folders<br/>as 3-note skims"]
    C --> K
    K --> O["topological_order<br/>Kahn, lowest folder number first"]
    O --> S["schedule<br/>pack 90 min note blocks<br/>into weeks, never reorder"]
    S --> W["Weekly plan<br/>weeks, folders, notes"]
    O --> V["prerequisite_violations<br/>must return an empty list"]
```

The folder README files supply the note counts and the canonical order inside each folder, and the catalog adds one editorial layer on top: which folders must be read before which.
A track names the folders and notes a role needs; `close_prerequisites` repairs that selection by pulling in any folder it depends on but omitted, so a security engineer who asks for authorization is never handed a plan that starts before TLS.
`topological_order` linearizes the closed set, and `schedule` cuts that sequence into weeks at note boundaries.
`prerequisite_violations` is the independent checker: it recomputes positions and reports any dependent that precedes (or lacks) a prerequisite, which is what the tests use to prove the pipeline.

## How it works

### The unit of study

The unit is one note plus its lab, planned at 90 minutes: 60 minutes of reading and 30 minutes of running and mutating the lab (`READ_MINUTES`, `LAB_MINUTES`).
Each visited folder also costs a 15-minute README read (`README_MINUTES`).
These three constants are planning assumptions chosen by the author of this note; they are not measurements of any reader, and the tests pin them only so that a change is deliberate.
Every note in `20-API-Engineering` maps to exactly one lab test module `tests/fNN_<slug>/test_<stem_snake>.py` by the naming rule in the labs README ("Naming and traceability rules"), which is why a note and its lab are a single study unit.

### The catalog and its edges

The catalog has 27 folders with the note counts below, each the number of files other than `README.md` (as of 2026-11-29), and the prerequisite edges are editorial: derived from the concept map in the book README (wire, contract, runtime, security and resilience, paradigms, organization), not from any specification.

| Folder | Notes | Direct prerequisites | Why (editorial) |
|---|---:|---|---|
| 01 HTTP Semantics and Wire Protocols | 18 | none | Everything else rides on the HTTP message abstraction ([[HTTP-Message-Abstraction-RFC-9110]]). |
| 02 TLS Connections and Intermediaries | 14 | 01 | TLS and proxies carry HTTP messages. |
| 03 HTTP Caching and Conditional Requests | 14 | 01 | Caching is defined over HTTP messages and validators. |
| 04 REST and Resource Modeling | 16 | 01 | Method semantics and status codes are the vocabulary of resource design. |
| 05 Pagination Filtering and Query Patterns | 13 | 04 | Collections are a resource-design concern. |
| 06 Bulk Long Running and Error Contracts | 14 | 04 | Errors and operations are resources and status codes. |
| 07 Versioning Evolution and API Guidelines | 14 | 04 | Compatibility is a property of a resource contract. |
| 08 OpenAPI JSON Schema and Contracts | 16 | 04 | A machine-readable contract describes resources. |
| 09 Pydantic v2 Internals and Validation | 18 | none | Self-contained; needs only Python typing. |
| 10 ASGI and Starlette Internals | 15 | 01 | ASGI maps HTTP onto a callable contract. |
| 11 FastAPI Internals and Patterns | 18 | 09, 10 | FastAPI is Starlette plus Pydantic ([[FastAPI-Architecture-What-FastAPI-Adds-Over-Starlette-and-Pydantic]]). |
| 12 ASGI Servers and Async Runtime | 16 | 10 | Servers drive the ASGI contract on an event loop. |
| 13 Database Access and Transactions for APIs | 16 | 12 | Async sessions, greenlets, and pools sit on the event loop. |
| 14 API Authentication and Identity | 16 | 01, 02 | Sender-constrained tokens touch TLS (mTLS binding, DPoP). |
| 15 API Authorization and OWASP Security | 16 | 10, 14 | Guards live in middleware and build on identity. |
| 16 Resilience Rate Limiting and Idempotency | 16 | 04, 12 | Retries and idempotency depend on method semantics and concurrency. |
| 17 API Gateways Proxies and Edge Architecture | 13 | 02, 16 | Edge behavior combines connection handling and retry policy. |
| 18 Observability Profiling and Operations | 14 | 12 | Loop lag, tracing across tasks, and profiling need the runtime model. |
| 19 gRPC and Protocol Buffers | 13 | 01 | gRPC is framed over HTTP/2. |
| 20 GraphQL JSON RPC and Event APIs | 14 | 11 | The Python GraphQL labs run on FastAPI. |
| 21 AI and LLM API Engineering | 10 | 10, 16 | Streaming, disconnects, and token rate limits. |
| 22 API Governance at Organizational Scale | 10 | 07, 08 | Governance gates enforce versioning rules and contracts. |
| 23 History and Primary Sources | 10 | 01 | History reads best after the artifacts exist. |
| 24 API Failure Case Studies | 12 | 15, 16, 17 | Postmortems combine security, resilience, and edge behavior. |
| 25 Interview Drills and Design Reviews | 12 | 11, 13, 15, 16 | Drills integrate framework, database, security, and resilience. |
| 26 Capstone Projects | 6 | 08, 11, 13, 14, 16 | Capstones integrate contracts, framework, data, identity, and resilience. |
| 27 Reference | 10 | none | Lookup material, readable at any point. |

The edge set is a judgment, so treat it as the maintained part of the system: when a note's real dependencies change, edit `CATALOG` in [implementation](../labs/src/api_labs/f27_reference/study_paths.py) and the test `test_catalog_pins_27_folders_and_374_notes` plus the closure tests tell you what moved.
The README Learning order in each folder is the canonical order inside a folder and the planner never reorders it; it only selects a subsequence.

### Prerequisite closure

`close_prerequisites(selection)` first validates every pick (`1 <= pick <= notes`, non-empty, known folder), then walks a worklist: for each folder on the path, every direct prerequisite that is not yet on the path is added with notes `1..min(3, notes)` and origin `"prerequisite"`.
A folder the track selects explicitly keeps its explicit picks even when it is also someone's prerequisite, which `test_closure_keeps_explicit_picks_for_a_folder_that_is_also_a_prerequisite` pins.
Closure is transitive: selecting folder 17 alone yields folders 01, 02, 04, 10, 12, 16, 17, because 17 needs 02 and 16, 02 needs 01, 16 needs 04 and 12, and 12 needs 10 (`test_closure_pulls_transitive_prerequisites_as_three_note_skims`).
The skim size of three is a policy: the first notes of a folder are its foundation, but a skim is not mastery, and a dependent folder may lean on a later note you skipped.
That residual risk is why a prerequisite stop is labelled `prerequisite` in every table below.

### Topological order, and why not graphlib

`topological_order` is Kahn's algorithm over the closed set with a min-heap of ready folders, so among folders whose prerequisites are done the lowest number goes first (`test_ready_ties_are_broken_by_lowest_folder_number`).
The standard library has `graphlib.TopologicalSorter`, whose documentation states that when several orderings are valid "the order between them is determined by the order of insertion" and that a cycle raises `graphlib.CycleError` from `prepare()` (Python docs, `graphlib` module).
The planner needs a canonical order that does not depend on dictionary insertion, so a reviewer can diff two generated plans, hence the heap.
A cycle raises `PrerequisiteCycleError` listing the folders left unprocessed, which `test_cycle_is_reported_with_the_stuck_folders` pins as `[1, 2]` for a two-folder loop with an innocent third folder.
Complexity is O(V log V + E) for V folders and E edges (each folder is pushed and popped once, each edge only decrements a counter), which is trivial at V = 27 and matters only if the same code is reused for note-level graphs.

### Scheduling

`schedule(path, hours_per_week)` flattens the path into items (a README item with `note == 0`, then each picked note), then fills weeks greedily: an item that would push the week over capacity starts the next week, and nothing is split or moved earlier.
Greedy next-fit without backfilling is deliberate, because backfilling a small item into an earlier week could place a note before its prerequisite.
The cost of that rule is the packing waste measured below.
The budget must be at least one note: 1 h/week (60 min) raises `InvalidBudgetError`, 2 h/week (120 min) is the smallest valid budget (`test_budget_below_one_note_is_rejected_and_two_hours_is_enough`).
A tightness test asserts that every week except the last is full to within the next item: `capacity - week.minutes < next_week.items[0].minutes`, so a scheduler that breaks a week early fails.

### Parsing the Learning order

Each folder README has a `## Learning order` section with a numbered list of `[Title](Stem.md)` links.
`parse_learning_order` reads only that section and requires numbering `1..n` without gaps.
Titles may contain brackets and parentheses, for example the folder 05 item whose title includes `(price[gte])`, so the pattern anchors on the last `](target.md)` on the line: `^(?P<index>\d+)\.\s+\[.*\]\((?P<target>[^()\s]+)\.md\)\s*$` (`LEARNING_ITEM` in the lab).
The tempting pattern `^(\d+)\.\s+\[([^\]]*)\]\(([^)]*)\.md\)\s*$` (`NAIVE_LEARNING_ITEM`) stops at the first `]` and silently skips such lines; on the real vault it misses 6 of the 374 items (measured, below), which would shift every later index and, without the gap check, produce a plausible but wrong order.

### The five tracks

Levels (`L4` to `L8+`) are the vault's own scale from `tools/vault_schema.py`, not an industry standard; the tracks overlap deliberately, and the table of weeks is the output of `build_path` and `schedule` for the stated weekly budget.
Each plan below lists the exact notes by Learning-order index; `all N` means every note in the folder.

#### Track 1: Backend SDE (L4-L5), 6 h/week

Audience: an engineer who ships and owns endpoints and needs correct HTTP, validation, data access, and security habits.
The path follows the book README's SDE sequence (01, 03, 04, 05, 06, 08, 09, 10, 11, 13, 14, 15, 16, then 25) with note-level picks; the README labels that sequence L4-L6, and this note splits L6 off into Track 2.
One deviation, worth knowing about: the README sequence omits folders 02 and 12, but folder 14 depends on 02 (mTLS binding) and folders 13 and 16 depend on 12 (event loop, cancellation), so closure adds both as three-note skims.
Exit criteria: explain `Content-Length` versus `Transfer-Encoding` framing from [[HTTP-1-1-Framing-Keep-Alive-and-Chunked-Encoding]]; show why a blocking call in `async def` stalls a worker; write a tenant-scoped query that survives a BOLA review; pass the six drills in folder 25 without notes.
Primary reading to pair with it: RFC 9110 Section 6 (Message Abstraction), Section 9 (Methods), and Section 15 (Status Codes), and RFC 9457 Section 3 (The Problem Details JSON Object).

| Folder | Origin | Weeks | Notes |
|---|---|---|---|
| 01 HTTP Semantics and Wire Protocols | selected | 1-2 | 1 [[HTTP-Message-Abstraction-RFC-9110]]; 2 [[URI-Syntax-Resolution-and-Templates-RFC-6570]]; 3 [[HTTP-1-1-Framing-Keep-Alive-and-Chunked-Encoding]]; 6 [[HTTP-2-Binary-Framing-and-Stream-State-Machine]]; 15 [[Content-Negotiation-Media-Types-and-Charsets]]; 17 [[Range-Requests-Partial-Content-and-206-Semantics]] |
| 02 TLS Connections and Intermediaries | prerequisite | 2-3 | 1 [[TLS-1-3-Handshake-Cipher-Suites-and-ALPN-RFC-9846]]; 2 [[TLS-Session-Resumption-0-RTT-Early-Data-and-425-Too-Early]]; 3 [[X509-Certificates-Chain-Validation-SAN-and-OCSP-Stapling]] |
| 03 HTTP Caching and Conditional Requests | selected | 3-5 | 1 [[HTTP-Caching-Architecture-Private-Shared-and-Gateway-Caches]]; 2 [[Cache-Control-Directives-and-Freshness-Lifetime-Calculation]]; 3 [[Strong-vs-Weak-Validators-ETag-and-Last-Modified]]; 5 [[Conditional-GET-Revalidation-and-304-Not-Modified]]; 6 [[Optimistic-Concurrency-Control-If-Match-and-412-Precondition-Failed]]; 7 [[Vary-Header-Mechanics-and-Cache-Hit-Collapse]] |
| 04 REST and Resource Modeling | selected | 5-7 | 3 [[Resource-Oriented-Design-Collections-Resources-and-Subresources]]; 4 [[Resource-Identifiers-UUIDv4-vs-UUIDv7-ULID-and-Public-IDs]]; 5 [[HTTP-Method-Semantics-Safety-and-Idempotency-Invariants]]; 7 [[HTTP-Status-Code-Taxonomy-and-Selection-Decision-Trees]]; 8 [[Full-Replacement-PUT-and-Upsert-Semantics]]; 9 [[Partial-Updates-JSON-Merge-Patch-RFC-7396-vs-JSON-Patch-RFC-6902]] |
| 05 Pagination Filtering and Query Patterns | selected | 7-8 | 1 [[Offset-Limit-Pagination-Mechanics-Cost-and-Window-Drift]]; 2 [[Keyset-Seek-Pagination-and-Composite-Tie-Breaker-Cursors]]; 3 [[Opaque-Cursor-Encoding-HMAC-Integrity-and-Filter-Binding]]; 6 [[Total-Count-Antipattern-and-Estimated-Counts]] |
| 06 Bulk Long Running and Error Contracts | selected | 8-9 | 1 [[Problem-Details-for-HTTP-APIs-RFC-9457]]; 3 [[Error-Taxonomy-Retryability-and-Client-Contract-Design]]; 5 [[Batch-Get-and-Bulk-Mutation-Design-AIP-231-to-AIP-235]]; 8 [[Long-Running-Operations-202-Accepted-and-Operation-Resources-AIP-151]]; 14 [[Idempotent-Request-Identification-and-Request-ID-Correlation-AIP-155]] |
| 08 OpenAPI JSON Schema and Contracts | selected | 10-11 | 1 [[JSON-Schema-2020-12-Core-and-Validation-Vocabularies]]; 3 [[OpenAPI-3-1-Architecture-and-JSON-Schema-Alignment]]; 7 [[Design-First-vs-Code-First-OpenAPI-and-CI-Drift-Gates]]; 10 [[Generating-Pydantic-v2-Models-from-OpenAPI-with-Datamodel-Code-Generator]] |
| 09 Pydantic v2 Internals and Validation | selected | 11-13 | 1 [[Pydantic-v2-Architecture-CoreSchema-and-Rust-Pydantic-Core]]; 2 [[Lax-vs-Strict-Validation-Modes-and-Coercion-Tables]]; 4 [[TypeAdapter-for-Validating-and-Serializing-Arbitrary-Types]]; 5 [[Annotated-Constraints-Field-Metadata-and-Custom-Types]]; 6 [[Functional-Validators-Before-After-Wrap-and-Plain]]; 7 [[Model-Validators-ValidationInfo-Context-and-Cross-Field-Invariants]]; 9 [[Discriminated-Unions-Tag-and-Callable-Discriminator-Dispatch]] |
| 10 ASGI and Starlette Internals | selected | 13-14 | 2 [[ASGI-3-0-Callable-Contract-Scope-Receive-and-Send]]; 3 [[ASGI-HTTP-and-Disconnect-Event-Lifecycle]]; 5 [[Starlette-Routing-Internals-Regex-Compilation-and-Mount-Dispatch]]; 8 [[Pure-ASGI-Middleware-Onion-Architecture-and-Send-Receive-Wrapping]]; 14 [[In-Process-Testing-of-ASGI-Apps-with-HTTPX-ASGITransport]] |
| 11 FastAPI Internals and Patterns | selected | 14-16 | 1 [[FastAPI-Architecture-What-FastAPI-Adds-Over-Starlette-and-Pydantic]]; 3 [[Request-Parameter-Validation-Path-Query-Header-Cookie-and-Body-Models]]; 4 [[Dependency-Injection-Engine-DAG-Resolution-and-Use-Cache-Mechanics]]; 5 [[Yield-Dependencies-AsyncExitStack-Cleanup-Timing-and-Scope]]; 7 [[Async-Def-vs-Def-Endpoints-and-AnyIO-Threadpool-Limiter-Semantics]]; 11 [[Exception-Handling-in-FastAPI-HTTPException-vs-RequestValidationError]]; 15 [[Testing-FastAPI-Applications-AsyncClient-Lifespan-and-Dependency-Overrides]] |
| 12 ASGI Servers and Async Runtime | prerequisite | 16-17 | 1 [[CPython-Asyncio-Event-Loop-Internals-Selectors-Ready-Queue-and-Timers]]; 2 [[Eager-Task-Factory-in-Python-3-12-to-3-15-and-Execution-Order-Shifts]]; 3 [[Uvloop-and-Httptools-Internals-Libuv-and-C-HTTP-Parsing]] |
| 13 Database Access and Transactions for APIs | selected | 17-19 | 2 [[Session-Internals-Identity-Map-Unit-of-Work-Flush-and-Expire-On-Commit]]; 3 [[Async-SQLAlchemy-Under-the-Hood-Greenlet-Bridge-and-MissingGreenlet]]; 5 [[Connection-Pooling-Internals-QueuePool-AsyncAdaptedQueuePool-and-Pre-Ping]]; 7 [[Why-Sharing-an-AsyncSession-Across-Concurrent-Tasks-Corrupts-State]]; 8 [[Request-Scoped-Transaction-Patterns-Commit-As-You-Go-vs-Unit-of-Work]]; 9 [[Transaction-Isolation-Levels-and-Concurrency-Anomalies-in-APIs]]; 12 [[Eliminating-N-Plus-1-Queries-Selectinload-Joinedload-Subqueryload-and-Raiseload]] |
| 14 API Authentication and Identity | selected | 19-21 | 1 [[API-Authentication-Architecture-Edge-Verification-vs-Zero-Trust-Propagation]]; 2 [[API-Key-Engineering-Prefixed-Entropy-Hashed-Storage-and-Zero-Downtime-Rotation]]; 4 [[OAuth-2-0-to-OAuth-2-1-and-RFC-9700-Security-BCP]]; 7 [[JWT-JWS-JWK-Structure-and-RFC-9068-Access-Token-Profile]]; 8 [[JWT-Cryptographic-Pitfalls-and-RFC-8725-Best-Current-Practices]] |
| 15 API Authorization and OWASP Security | selected | 21-22 | 1 [[Authorization-Models-Scopes-RBAC-ABAC-and-Zanzibar-ReBAC]]; 3 [[OWASP-API-Security-Top-10-2023-Complete-Threat-Model]]; 4 [[Defeating-BOLA-API1-2023-Tenant-Scoped-Queries-and-PostgreSQL-RLS]]; 5 [[Defeating-BOPLA-and-Mass-Assignment-API3-2023-Strict-Input-Output-Schemas]]; 6 [[Defeating-BFLA-API5-2023-Function-Level-Guards-and-Deny-By-Default-Routers]] |
| 16 Resilience Rate Limiting and Idempotency | selected | 22-23 | 1 [[Rate-Limiting-Algorithms-Token-Bucket-Leaky-Bucket-and-Sliding-Window]]; 4 [[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]]; 5 [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]]; 8 [[Retries-Exponential-Backoff-Full-vs-Decorrelated-Jitter-and-Stamina]] |
| 25 Interview Drills and Design Reviews | selected | 24-25 | 1 [[What-Happens-When-a-Client-Calls-Your-FastAPI-Endpoint-End-to-End]]; 2 [[Predict-the-Output-Pydantic-v2-Coercion-Validators-and-Serialization-Edge-Cases]]; 3 [[Predict-the-Output-FastAPI-Dependencies-Yield-Scopes-and-Starlette-Middleware]]; 4 [[Predict-the-Output-Asyncio-TaskGroups-Cancellation-and-SQLAlchemy-Sessions]]; 5 [[Debug-This-API-Production-Incident-Exercises-in-FastAPI-and-SQLAlchemy]]; 6 [[API-Design-Review-Drill-Critiquing-and-Fixing-a-Flawed-REST-OpenAPI-Spec]] |

#### Track 2: Staff API/Platform Engineer (L6), 10 h/week

Audience: the person who sets conventions for several teams, reviews designs, and is on the escalation path.
Depth is full on the runtime (10, 11, 12, 13), resilience (16), failure cases (24), and drills (25), and selective on wire protocols, TLS, caching, and security, where a staff engineer must judge a design but rarely debug the byte layout.
Folder 22 (governance) and two capstone notes (Project 2 and Project 3) are included because L6 is where API guidelines, linting rollout, and versioning policy become part of the job.
Exit criteria: lead a design review using [[Running-an-API-Design-Review-Board-Lightweight-AIPs-and-Review-Checklists]]; size a connection pool across workers and PgBouncer; defend a retry budget with numbers; write a gate that rejects a breaking OpenAPI diff.

| Folder | Origin | Weeks | Notes |
|---|---|---|---|
| 01 HTTP Semantics and Wire Protocols | selected | 1-2 | 1 [[HTTP-Message-Abstraction-RFC-9110]]; 3 [[HTTP-1-1-Framing-Keep-Alive-and-Chunked-Encoding]]; 4 [[HTTP-1-1-Pipelining-and-Head-of-Line-Blocking]]; 5 [[HTTP-Request-Smuggling-CL-TE-and-Desync-Mechanics]]; 6 [[HTTP-2-Binary-Framing-and-Stream-State-Machine]]; 7 [[HTTP-2-Flow-Control-and-Window-Update-Mechanics]]; 8 [[HPACK-Header-Compression-and-Dynamic-Table-Security]]; 11 [[QUIC-Transport-Streams-and-Connection-Migration-RFC-9000]]; 12 [[HTTP-3-Framing-and-QPACK-Header-Compression-RFC-9114]]; 13 [[Alt-Svc-and-HTTP-Version-Negotiation]]; 16 [[HTTP-Compression-Gzip-Brotli-Zstandard-and-BREACH]] |
| 02 TLS Connections and Intermediaries | selected | 2-4 | 1 [[TLS-1-3-Handshake-Cipher-Suites-and-ALPN-RFC-9846]]; 2 [[TLS-Session-Resumption-0-RTT-Early-Data-and-425-Too-Early]]; 3 [[X509-Certificates-Chain-Validation-SAN-and-OCSP-Stapling]]; 6 [[TCP-Connection-Lifecycle-Keep-Alive-and-TIME-WAIT]]; 7 [[Keep-Alive-Timeout-Races-Between-Reverse-Proxies-and-Origins]]; 8 [[Outbound-Connection-Pools-Limits-and-DNS-TTL-Staleness]]; 9 [[HTTP-2-Connection-Coalescing-and-421-Misdirected-Request]]; 11 [[Forwarded-Header-RFC-7239-and-X-Forwarded-For-Spoofing]] |
| 03 HTTP Caching and Conditional Requests | selected | 4-5 | 1 [[HTTP-Caching-Architecture-Private-Shared-and-Gateway-Caches]]; 2 [[Cache-Control-Directives-and-Freshness-Lifetime-Calculation]]; 3 [[Strong-vs-Weak-Validators-ETag-and-Last-Modified]]; 5 [[Conditional-GET-Revalidation-and-304-Not-Modified]]; 6 [[Optimistic-Concurrency-Control-If-Match-and-412-Precondition-Failed]]; 7 [[Vary-Header-Mechanics-and-Cache-Hit-Collapse]]; 8 [[Stale-While-Revalidate-and-Stale-If-Error-RFC-5861]]; 9 [[Cache-Invalidation-Upon-Unsafe-Methods-and-Purge-Patterns]]; 11 [[Cache-Stampede-Singleflight-Coalescing-and-Probabilistic-Early-Expiration]]; 12 [[Caching-Authenticated-and-Multi-Tenant-API-Responses]] |
| 04 REST and Resource Modeling | selected | 5-6 | 1 [[Fieldings-Dissertation-and-the-Six-Constraints-of-REST]]; 3 [[Resource-Oriented-Design-Collections-Resources-and-Subresources]]; 5 [[HTTP-Method-Semantics-Safety-and-Idempotency-Invariants]]; 7 [[HTTP-Status-Code-Taxonomy-and-Selection-Decision-Trees]]; 9 [[Partial-Updates-JSON-Merge-Patch-RFC-7396-vs-JSON-Patch-RFC-6902]]; 10 [[Field-Masks-and-Update-Masks-AIP-134-and-AIP-161]] |
| 05 Pagination Filtering and Query Patterns | selected | 6-7 | 1 [[Offset-Limit-Pagination-Mechanics-Cost-and-Window-Drift]]; 2 [[Keyset-Seek-Pagination-and-Composite-Tie-Breaker-Cursors]]; 3 [[Opaque-Cursor-Encoding-HMAC-Integrity-and-Filter-Binding]]; 5 [[Snapshot-Consistent-Pagination-Across-Point-in-Time-Reads]]; 6 [[Total-Count-Antipattern-and-Estimated-Counts]]; 8 [[Structured-Filter-Expressions-and-AST-Compilation-AIP-160]] |
| 06 Bulk Long Running and Error Contracts | selected | 7-10 | all 14 |
| 07 Versioning Evolution and API Guidelines | selected | 10-11 | 1 [[Compatibility-Taxonomy-Wire-Source-and-Semantic-Compatibility-AIP-180]]; 2 [[Anatomy-of-Breaking-Changes-in-HTTP-and-JSON-APIs]]; 3 [[Additive-Schema-Evolution-and-Tolerant-Reader-Patterns]]; 4 [[API-Versioning-Strategies-URI-Header-Media-Type-and-Channel-AIP-185]]; 5 [[Stripe-Date-Based-Versioning-and-Version-Change-Gates]]; 6 [[Deprecation-Header-RFC-9745-and-Sunset-Header-RFC-8594]]; 9 [[Google-AIP-System-Architecture-and-Core-Tenets]]; 12 [[Synthesizing-an-Organizational-API-Style-Guide]] |
| 08 OpenAPI JSON Schema and Contracts | selected | 11-12 | 1 [[JSON-Schema-2020-12-Core-and-Validation-Vocabularies]]; 3 [[OpenAPI-3-1-Architecture-and-JSON-Schema-Alignment]]; 6 [[Polymorphism-and-Discriminators-in-OpenAPI-and-JSON-Schema]]; 7 [[Design-First-vs-Code-First-OpenAPI-and-CI-Drift-Gates]]; 8 [[OpenAPI-Linting-and-Automated-Style-Governance-with-Vacuum-and-Spectral]]; 9 [[Breaking-Change-Detection-and-Semantic-OpenAPI-Diffing]]; 13 [[Consumer-Driven-Contract-Testing-vs-Bi-Directional-Contract-Verification]]; 14 [[Property-Based-API-Testing-with-Schemathesis-and-Hypothesis]] |
| 09 Pydantic v2 Internals and Validation | selected | 12-14 | 1 [[Pydantic-v2-Architecture-CoreSchema-and-Rust-Pydantic-Core]]; 2 [[Lax-vs-Strict-Validation-Modes-and-Coercion-Tables]]; 3 [[Single-Pass-JSON-Validation-Model-Validate-JSON-vs-JSON-Loads]]; 4 [[TypeAdapter-for-Validating-and-Serializing-Arbitrary-Types]]; 5 [[Annotated-Constraints-Field-Metadata-and-Custom-Types]]; 6 [[Functional-Validators-Before-After-Wrap-and-Plain]]; 7 [[Model-Validators-ValidationInfo-Context-and-Cross-Field-Invariants]]; 9 [[Discriminated-Unions-Tag-and-Callable-Discriminator-Dispatch]]; 10 [[Generic-Models-PEP-695-Syntax-and-Variance]]; 12 [[Custom-Serialization-Field-Model-and-Wrap-Serializers]]; 17 [[Pydantic-v2-Performance-Engineering-vs-MsgSpec-and-ORJSON]] |
| 10 ASGI and Starlette Internals | selected | 14-17 | all 15 |
| 11 FastAPI Internals and Patterns | selected | 17-20 | all 18 |
| 12 ASGI Servers and Async Runtime | selected | 20-22 | all 16 |
| 13 Database Access and Transactions for APIs | selected | 22-25 | all 16 |
| 14 API Authentication and Identity | selected | 25-27 | 1 [[API-Authentication-Architecture-Edge-Verification-vs-Zero-Trust-Propagation]]; 2 [[API-Key-Engineering-Prefixed-Entropy-Hashed-Storage-and-Zero-Downtime-Rotation]]; 4 [[OAuth-2-0-to-OAuth-2-1-and-RFC-9700-Security-BCP]]; 5 [[OAuth-2-0-for-Browser-Based-Applications-BFF-and-Cookies-RFC-10017]]; 7 [[JWT-JWS-JWK-Structure-and-RFC-9068-Access-Token-Profile]]; 8 [[JWT-Cryptographic-Pitfalls-and-RFC-8725-Best-Current-Practices]]; 9 [[JWKS-Discovery-Caching-Key-Rotation-and-Thundering-Herd-Protection]]; 10 [[Refresh-Token-Rotation-Reuse-Detection-and-Token-Revocation-Architectures]]; 11 [[Sender-Constrained-Tokens-DPoP-RFC-9449-and-mTLS-Binding-RFC-8705]]; 12 [[Service-to-Service-Identity-Client-Credentials-and-Token-Exchange-RFC-8693]] |
| 15 API Authorization and OWASP Security | selected | 27-28 | 1 [[Authorization-Models-Scopes-RBAC-ABAC-and-Zanzibar-ReBAC]]; 2 [[Where-Authorization-Lives-Gateway-Middleware-vs-Domain-and-Query-Layer]]; 3 [[OWASP-API-Security-Top-10-2023-Complete-Threat-Model]]; 4 [[Defeating-BOLA-API1-2023-Tenant-Scoped-Queries-and-PostgreSQL-RLS]]; 5 [[Defeating-BOPLA-and-Mass-Assignment-API3-2023-Strict-Input-Output-Schemas]]; 6 [[Defeating-BFLA-API5-2023-Function-Level-Guards-and-Deny-By-Default-Routers]]; 7 [[Unrestricted-Resource-Consumption-API4-2023-Payload-Depth-and-Limit-Guards]]; 8 [[Preventing-SSRF-API7-2023-DNS-Pinning-and-Private-CIDR-Socket-Guards]]; 11 [[CORS-Protocol-Internals-Preflight-Caching-and-Origin-Reflection-Exploits]] |
| 16 Resilience Rate Limiting and Idempotency | selected | 28-31 | all 16 |
| 17 API Gateways Proxies and Edge Architecture | selected | 31-32 | 1 [[L4-vs-L7-Load-Balancing-for-HTTP-1-1-HTTP-2-and-gRPC]]; 3 [[API-Gateway-Architecture-Responsibilities-and-Anti-Patterns]]; 4 [[Envoy-Proxy-Internals-Listeners-Filter-Chains-HCM-and-Clusters]]; 6 [[External-Authorization-Ext-Authz-and-Global-Rate-Limit-Filters]]; 9 [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]]; 10 [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]]; 13 [[Zero-Downtime-Blue-Green-Canary-and-Cell-Based-API-Deployments]] |
| 18 Observability Profiling and Operations | selected | 32-33 | 1 [[RED-and-USE-Metrics-and-OpenTelemetry-HTTP-Semantic-Conventions]]; 2 [[Distributed-Tracing-W3C-Trace-Context-and-Baggage-Propagation]]; 4 [[Structured-Logging-with-Structlog-and-Stripe-Canonical-Log-Lines]]; 5 [[Latency-Histograms-Percentiles-DDSketch-and-Why-Averaging-Percentiles-Is-Wrong]]; 6 [[Health-Check-Engineering-Liveness-Readiness-Startup-and-Cascading-Restarts]]; 8 [[Capacity-Planning-with-Littles-Law-and-the-Universal-Scalability-Law]]; 10 [[SLIs-SLOs-Error-Budgets-and-Multi-Window-Burn-Rate-Alerting]]; 14 [[The-Sixty-Second-API-Incident-Triage-Playbook]] |
| 22 API Governance at Organizational Scale | selected | 33-34 | 1 [[API-Estate-Inventory-Cataloging-RFC-9727-and-Shadow-API-Discovery]]; 2 [[Running-an-API-Design-Review-Board-Lightweight-AIPs-and-Review-Checklists]]; 3 [[Rolling-Out-Automated-API-Linting-Across-Hundreds-of-Repositories]]; 4 [[Golden-Path-API-Service-Templates-and-Internal-Platform-Chassis]]; 10 [[Socio-Technical-API-Ownership-Conways-Law-and-Domain-Boundary-Antipatterns]] |
| 24 API Failure Case Studies | selected | 34-36 | all 12 |
| 25 Interview Drills and Design Reviews | selected | 36-38 | all 12 |
| 26 Capstone Projects | selected | 38 | 2 [[Project-2-Google-AIP-Compliant-Resource-API-with-Cursors-Filtering-ETags-and-RFC-9457]]; 3 [[Project-3-Stripe-Grade-Versioned-API-and-Multi-Phase-Idempotency-Engine]] |

#### Track 3: Security Engineer, 6 h/week

Audience: an engineer reviewing or attacking API implementations, from HTTP framing to authorization logic.
It goes deep where the attack surface is: framing and smuggling (01), TLS and trust (02), identity (14), authorization and the OWASP list (15), edge behavior (17), and the postmortems (24).
Closure adds folders 04, 08, 12, and 13 as skims: 04 and 12 because folder 16 needs them, 13 because the folder 25 pick needs it, and 08 only because capstone note 4 (the zero-trust resource server) sits in folder 26, which needs 08, 11, 13, 14, and 16 in the edge table.
Measured with a throwaway script on the same machine: dropping the folder 26 pick removes folder 08 and four notes (96 to 92 notes, 148.25 to 141.75 hours), and dropping the folder 25 and 26 picks leaves 87 notes and 133.75 hours (see the interview question on this trade-off).
Primary reading to pair with it, each verified against the fetched RFC text: RFC 9112 Section 11.2 (Request Smuggling), which says the technique "exploits differences in protocol parsing among various recipients to hide additional requests"; RFC 8725 Section 3.1 (Perform Algorithm Verification), where libraries MUST NOT use algorithms outside the caller-specified set; RFC 9700 Section 2.1 (Protecting Redirect-Based Flows), which requires exact string matching of redirection URIs except for the localhost port case; and the OWASP API Security Top 10 2023 list, API1:2023 through API10:2023.
Exit criteria: reproduce a CL.TE desync on a lab parser, name the RFC 9112 Section 6.3 rules that prevent it, and map each OWASP risk to a test you can write (see [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]]).

| Folder | Origin | Weeks | Notes |
|---|---|---|---|
| 01 HTTP Semantics and Wire Protocols | selected | 1-2 | 1 [[HTTP-Message-Abstraction-RFC-9110]]; 3 [[HTTP-1-1-Framing-Keep-Alive-and-Chunked-Encoding]]; 5 [[HTTP-Request-Smuggling-CL-TE-and-Desync-Mechanics]]; 6 [[HTTP-2-Binary-Framing-and-Stream-State-Machine]]; 8 [[HPACK-Header-Compression-and-Dynamic-Table-Security]]; 16 [[HTTP-Compression-Gzip-Brotli-Zstandard-and-BREACH]] |
| 02 TLS Connections and Intermediaries | selected | 2-6 | all 14 |
| 03 HTTP Caching and Conditional Requests | selected | 6-7 | 12 [[Caching-Authenticated-and-Multi-Tenant-API-Responses]]; 14 [[Web-Cache-Poisoning-and-Cache-Deception-Attacks]] |
| 04 REST and Resource Modeling | prerequisite | 7-8 | 1 [[Fieldings-Dissertation-and-the-Six-Constraints-of-REST]]; 2 [[Richardson-Maturity-Model-HATEOAS-and-Web-Linking-RFC-8288]]; 3 [[Resource-Oriented-Design-Collections-Resources-and-Subresources]] |
| 08 OpenAPI JSON Schema and Contracts | prerequisite | 8-9 | 1 [[JSON-Schema-2020-12-Core-and-Validation-Vocabularies]]; 2 [[JSON-Schema-Composition-AllOf-AnyOf-OneOf-and-UnevaluatedProperties]]; 3 [[OpenAPI-3-1-Architecture-and-JSON-Schema-Alignment]] |
| 09 Pydantic v2 Internals and Validation | selected | 9-10 | 2 [[Lax-vs-Strict-Validation-Modes-and-Coercion-Tables]]; 5 [[Annotated-Constraints-Field-Metadata-and-Custom-Types]]; 7 [[Model-Validators-ValidationInfo-Context-and-Cross-Field-Invariants]] |
| 10 ASGI and Starlette Internals | selected | 10-11 | 2 [[ASGI-3-0-Callable-Contract-Scope-Receive-and-Send]]; 3 [[ASGI-HTTP-and-Disconnect-Event-Lifecycle]]; 8 [[Pure-ASGI-Middleware-Onion-Architecture-and-Send-Receive-Wrapping]]; 13 [[Starlette-AuthenticationMiddleware-SessionMiddleware-and-TrustedHost]] |
| 11 FastAPI Internals and Patterns | selected | 11-12 | 3 [[Request-Parameter-Validation-Path-Query-Header-Cookie-and-Body-Models]]; 10 [[FastAPI-Security-Utilities-OAuth2-SecurityScopes-and-OpenAPI-Wiring]]; 11 [[Exception-Handling-in-FastAPI-HTTPException-vs-RequestValidationError]] |
| 12 ASGI Servers and Async Runtime | prerequisite | 12-13 | 1 [[CPython-Asyncio-Event-Loop-Internals-Selectors-Ready-Queue-and-Timers]]; 2 [[Eager-Task-Factory-in-Python-3-12-to-3-15-and-Execution-Order-Shifts]]; 3 [[Uvloop-and-Httptools-Internals-Libuv-and-C-HTTP-Parsing]] |
| 13 Database Access and Transactions for APIs | prerequisite | 13-14 | 1 [[SQLAlchemy-2-x-Architecture-Core-vs-ORM-Engine-and-Unified-Select]]; 2 [[Session-Internals-Identity-Map-Unit-of-Work-Flush-and-Expire-On-Commit]]; 3 [[Async-SQLAlchemy-Under-the-Hood-Greenlet-Bridge-and-MissingGreenlet]] |
| 14 API Authentication and Identity | selected | 14-18 | all 16 |
| 15 API Authorization and OWASP Security | selected | 18-22 | all 16 |
| 16 Resilience Rate Limiting and Idempotency | selected | 23-24 | 1 [[Rate-Limiting-Algorithms-Token-Bucket-Leaky-Bucket-and-Sliding-Window]]; 4 [[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]]; 5 [[Idempotency-Key-Header-Specification-and-State-Machine-Draft-08]]; 6 [[Atomic-Idempotency-Phases-and-Failure-Recovery-Across-Network-Drops]]; 15 [[Webhook-Sender-Architecture-Standard-Webhooks-Signatures-and-Fan-Out]]; 16 [[Webhook-Consumer-Engineering-Signature-Verification-Replay-Windows-and-Idempotency]] |
| 17 API Gateways Proxies and Edge Architecture | selected | 24-25 | 3 [[API-Gateway-Architecture-Responsibilities-and-Anti-Patterns]]; 6 [[External-Authorization-Ext-Authz-and-Global-Rate-Limit-Filters]]; 9 [[Proxy-and-Application-Timeout-and-Retry-Interaction-Hazards]]; 10 [[HTTP-Desync-and-Header-Normalization-Across-Multi-Tier-Proxies]] |
| 24 API Failure Case Studies | selected | 26-27 | 1 [[Case-Study-HTTP-2-Rapid-Reset-DDoS-CVE-2023-44487]]; 5 [[Case-Study-JWT-Key-Confusion-and-Unverified-Header-KID-SSRF-Breaches]]; 6 [[Case-Study-Multi-Tenant-BOLA-and-Mass-Assignment-Privilege-Escalation]]; 7 [[Case-Study-HTTP-Request-Smuggling-and-H2C-H2-Downgrade-Desync]]; 8 [[Case-Study-CDN-Cache-Leak-of-Authenticated-PII-Responses]]; 11 [[Case-Study-Webhook-Self-DDoS-and-Cloud-Metadata-SSRF-Exploit]]; 12 [[Case-Study-GraphQL-Batching-and-Circular-Fragment-DoS-Outage]] |
| 25 Interview Drills and Design Reviews | selected | 28 | 5 [[Debug-This-API-Production-Incident-Exercises-in-FastAPI-and-SQLAlchemy]]; 12 [[The-Staff-Principal-and-Distinguished-API-Engineering-Bar]] |
| 26 Capstone Projects | selected | 28 | 4 [[Project-4-Zero-Trust-OAuth-2-1-DPoP-and-Tenant-Isolated-Resource-Server]] |

#### Track 4: AI Engineer, 6 h/week

Audience: an engineer building LLM-backed services: streaming endpoints, tool servers, and gateways.
The path is the book README's AI sequence (01, 04, 06, 08, 09, 10, 11, 14, 16, 21) plus the runtime folder (12), observability basics (18), and a few real-time protocol notes in folder 20, because streaming correctness depends on backpressure and cancellation more than on any model concern.
Closure adds 02, 13, 15, and 17 as skims; folders 15 and 17 enter through the folder 24 and 25 picks, and you can remove those picks to shorten the path.
The book README also pairs this track with [[13-Agentic-AI/Agentic-Harness/README|Agentic Harness]] for the agent side.
Exit criteria: show how a client disconnect cancels upstream inference ([[Propagating-Client-Disconnects-to-Cancel-Upstream-GPU-Inference]]); reconcile a token budget after a mid-stream failure; explain what an MCP tool contract adds over plain JSON-RPC.

| Folder | Origin | Weeks | Notes |
|---|---|---|---|
| 01 HTTP Semantics and Wire Protocols | selected | 1-2 | 1 [[HTTP-Message-Abstraction-RFC-9110]]; 3 [[HTTP-1-1-Framing-Keep-Alive-and-Chunked-Encoding]]; 6 [[HTTP-2-Binary-Framing-and-Stream-State-Machine]]; 15 [[Content-Negotiation-Media-Types-and-Charsets]] |
| 02 TLS Connections and Intermediaries | prerequisite | 2-3 | 1 [[TLS-1-3-Handshake-Cipher-Suites-and-ALPN-RFC-9846]]; 2 [[TLS-Session-Resumption-0-RTT-Early-Data-and-425-Too-Early]]; 3 [[X509-Certificates-Chain-Validation-SAN-and-OCSP-Stapling]] |
| 04 REST and Resource Modeling | selected | 3-4 | 5 [[HTTP-Method-Semantics-Safety-and-Idempotency-Invariants]]; 7 [[HTTP-Status-Code-Taxonomy-and-Selection-Decision-Trees]]; 9 [[Partial-Updates-JSON-Merge-Patch-RFC-7396-vs-JSON-Patch-RFC-6902]] |
| 06 Bulk Long Running and Error Contracts | selected | 4-5 | 1 [[Problem-Details-for-HTTP-APIs-RFC-9457]]; 4 [[Mapping-Pydantic-Validation-Errors-to-RFC-9457-Problem-Details]]; 8 [[Long-Running-Operations-202-Accepted-and-Operation-Resources-AIP-151]]; 9 [[Asynchronous-Job-Result-Expiration-Cancellation-and-Wait-Semantics]]; 14 [[Idempotent-Request-Identification-and-Request-ID-Correlation-AIP-155]] |
| 08 OpenAPI JSON Schema and Contracts | selected | 5-6 | 1 [[JSON-Schema-2020-12-Core-and-Validation-Vocabularies]]; 3 [[OpenAPI-3-1-Architecture-and-JSON-Schema-Alignment]]; 10 [[Generating-Pydantic-v2-Models-from-OpenAPI-with-Datamodel-Code-Generator]] |
| 09 Pydantic v2 Internals and Validation | selected | 6-8 | 1 [[Pydantic-v2-Architecture-CoreSchema-and-Rust-Pydantic-Core]]; 2 [[Lax-vs-Strict-Validation-Modes-and-Coercion-Tables]]; 3 [[Single-Pass-JSON-Validation-Model-Validate-JSON-vs-JSON-Loads]]; 4 [[TypeAdapter-for-Validating-and-Serializing-Arbitrary-Types]]; 5 [[Annotated-Constraints-Field-Metadata-and-Custom-Types]]; 6 [[Functional-Validators-Before-After-Wrap-and-Plain]]; 9 [[Discriminated-Unions-Tag-and-Callable-Discriminator-Dispatch]]; 17 [[Pydantic-v2-Performance-Engineering-vs-MsgSpec-and-ORJSON]] |
| 10 ASGI and Starlette Internals | selected | 9-10 | 2 [[ASGI-3-0-Callable-Contract-Scope-Receive-and-Send]]; 3 [[ASGI-HTTP-and-Disconnect-Event-Lifecycle]]; 8 [[Pure-ASGI-Middleware-Onion-Architecture-and-Send-Receive-Wrapping]]; 11 [[ASGI-WebSockets-Lifecycle-Subprotocols-and-Backpressure]]; 12 [[Server-Sent-Events-SSE-Protocol-Last-Event-ID-and-SSE-Starlette]]; 14 [[In-Process-Testing-of-ASGI-Apps-with-HTTPX-ASGITransport]] |
| 11 FastAPI Internals and Patterns | selected | 10-12 | 1 [[FastAPI-Architecture-What-FastAPI-Adds-Over-Starlette-and-Pydantic]]; 3 [[Request-Parameter-Validation-Path-Query-Header-Cookie-and-Body-Models]]; 4 [[Dependency-Injection-Engine-DAG-Resolution-and-Use-Cache-Mechanics]]; 5 [[Yield-Dependencies-AsyncExitStack-Cleanup-Timing-and-Scope]]; 7 [[Async-Def-vs-Def-Endpoints-and-AnyIO-Threadpool-Limiter-Semantics]]; 8 [[Response-Serialization-Pipeline-Response-Model-and-Double-Validation-Cost]]; 15 [[Testing-FastAPI-Applications-AsyncClient-Lifespan-and-Dependency-Overrides]] |
| 12 ASGI Servers and Async Runtime | selected | 12-14 | 1 [[CPython-Asyncio-Event-Loop-Internals-Selectors-Ready-Queue-and-Timers]]; 4 [[Uvicorn-Internals-Server-Lifecycle-Protocols-and-Flow-Control]]; 8 [[AnyIO-Structured-Concurrency-TaskGroups-CancelScopes-and-ExceptionGroups]]; 9 [[Cancellation-Semantics-CancelledError-Swallowing-and-Shielded-Cleanup]]; 10 [[End-to-End-Backpressure-TCP-Windows-ASGI-Send-Await-and-Bounded-Queues]]; 15 [[Graceful-Shutdown-SIGTERM-Drain-Windows-and-Kubernetes-PreStop-Hooks]] |
| 13 Database Access and Transactions for APIs | prerequisite | 14-15 | 1 [[SQLAlchemy-2-x-Architecture-Core-vs-ORM-Engine-and-Unified-Select]]; 2 [[Session-Internals-Identity-Map-Unit-of-Work-Flush-and-Expire-On-Commit]]; 3 [[Async-SQLAlchemy-Under-the-Hood-Greenlet-Bridge-and-MissingGreenlet]] |
| 14 API Authentication and Identity | selected | 15-16 | 1 [[API-Authentication-Architecture-Edge-Verification-vs-Zero-Trust-Propagation]]; 2 [[API-Key-Engineering-Prefixed-Entropy-Hashed-Storage-and-Zero-Downtime-Rotation]]; 4 [[OAuth-2-0-to-OAuth-2-1-and-RFC-9700-Security-BCP]]; 7 [[JWT-JWS-JWK-Structure-and-RFC-9068-Access-Token-Profile]]; 12 [[Service-to-Service-Identity-Client-Credentials-and-Token-Exchange-RFC-8693]] |
| 15 API Authorization and OWASP Security | prerequisite | 17 | 1 [[Authorization-Models-Scopes-RBAC-ABAC-and-Zanzibar-ReBAC]]; 2 [[Where-Authorization-Lives-Gateway-Middleware-vs-Domain-and-Query-Layer]]; 3 [[OWASP-API-Security-Top-10-2023-Complete-Threat-Model]] |
| 16 Resilience Rate Limiting and Idempotency | selected | 17-19 | 1 [[Rate-Limiting-Algorithms-Token-Bucket-Leaky-Bucket-and-Sliding-Window]]; 3 [[Multi-Tier-Rate-Limiting-Quotas-Concurrency-Limits-and-Cost-Budgets]]; 4 [[Standard-RateLimit-Headers-IETF-Draft-and-429-Retry-After-Semantics]]; 7 [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]]; 8 [[Retries-Exponential-Backoff-Full-vs-Decorrelated-Jitter-and-Stamina]]; 9 [[Retry-Budgets-and-Preventing-Cascading-Retry-Amplification-Storms]] |
| 17 API Gateways Proxies and Edge Architecture | prerequisite | 19-20 | 1 [[L4-vs-L7-Load-Balancing-for-HTTP-1-1-HTTP-2-and-gRPC]]; 2 [[Load-Balancing-Algorithms-Round-Robin-Least-Request-P2C-and-Consistent-Hashing]]; 3 [[API-Gateway-Architecture-Responsibilities-and-Anti-Patterns]] |
| 18 Observability Profiling and Operations | selected | 20-21 | 1 [[RED-and-USE-Metrics-and-OpenTelemetry-HTTP-Semantic-Conventions]]; 2 [[Distributed-Tracing-W3C-Trace-Context-and-Baggage-Propagation]]; 3 [[Trace-Sampling-Strategies-Head-Based-vs-Tail-Based-Sampling]]; 4 [[Structured-Logging-with-Structlog-and-Stripe-Canonical-Log-Lines]] |
| 20 GraphQL JSON RPC and Event APIs | selected | 21-22 | 12 [[Real-Time-Push-Protocols-Compared-WebSockets-vs-SSE-vs-HTTP-2-3-Streaming-vs-Long-Polling]]; 14 [[Architectural-Paradigm-Selection-REST-vs-gRPC-vs-GraphQL-vs-JSON-RPC-vs-Events]] |
| 21 AI and LLM API Engineering | selected | 22-25 | all 10 |
| 24 API Failure Case Studies | selected | 25-26 | 2 [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]]; 3 [[Case-Study-Blocking-Call-Inside-Async-Def-Freezing-the-Entire-Worker-Fleet]]; 4 [[Case-Study-Connection-Pool-Exhaustion-from-Holding-DB-Sessions-Across-Slow-Outbound-HTTP-Calls]]; 12 [[Case-Study-GraphQL-Batching-and-Circular-Fragment-DoS-Outage]] |
| 25 Interview Drills and Design Reviews | selected | 26 | 10 [[System-Design-Drill-Multi-Model-Streaming-AI-Gateway-with-TPM-Quotas]] |

#### Track 5: Principal/Distinguished (L7-L8+), 10 h/week

Audience: the engineer who owns the architecture and the standards.
The book README says "everything, with particular weight on" 01 and 02, 12, 16 and 17, 22, 24, and at least two capstones; the lab encodes "everything" literally (all 27 folders, all 374 notes) and leaves the weighting to how you spend your time inside each week.
Because the planner never reorders, folder 23 (history) and 27 (reference) land late, which suits history read after the artifacts exist; read the reference notes whenever you need them rather than at week 62.
Exit criteria: complete at least two capstones from folder 26 against their acceptance tests, write a primary-source-grounded answer to every prompt in [[The-Staff-Principal-and-Distinguished-API-Engineering-Bar]], and be able to teach any folder to the previous track.

| Folder | Origin | Weeks | Notes |
|---|---|---|---|
| 01 HTTP Semantics and Wire Protocols | selected | 1-3 | all 18 |
| 02 TLS Connections and Intermediaries | selected | 3-6 | all 14 |
| 03 HTTP Caching and Conditional Requests | selected | 6-8 | all 14 |
| 04 REST and Resource Modeling | selected | 8-11 | all 16 |
| 05 Pagination Filtering and Query Patterns | selected | 11-13 | all 13 |
| 06 Bulk Long Running and Error Contracts | selected | 13-15 | all 14 |
| 07 Versioning Evolution and API Guidelines | selected | 15-18 | all 14 |
| 08 OpenAPI JSON Schema and Contracts | selected | 18-20 | all 16 |
| 09 Pydantic v2 Internals and Validation | selected | 20-23 | all 18 |
| 10 ASGI and Starlette Internals | selected | 23-26 | all 15 |
| 11 FastAPI Internals and Patterns | selected | 26-29 | all 18 |
| 12 ASGI Servers and Async Runtime | selected | 29-31 | all 16 |
| 13 Database Access and Transactions for APIs | selected | 31-34 | all 16 |
| 14 API Authentication and Identity | selected | 34-37 | all 16 |
| 15 API Authorization and OWASP Security | selected | 37-39 | all 16 |
| 16 Resilience Rate Limiting and Idempotency | selected | 39-42 | all 16 |
| 17 API Gateways Proxies and Edge Architecture | selected | 42-44 | all 13 |
| 18 Observability Profiling and Operations | selected | 44-47 | all 14 |
| 19 gRPC and Protocol Buffers | selected | 47-49 | all 13 |
| 20 GraphQL JSON RPC and Event APIs | selected | 49-51 | all 14 |
| 21 AI and LLM API Engineering | selected | 51-53 | all 10 |
| 22 API Governance at Organizational Scale | selected | 53-54 | all 10 |
| 23 History and Primary Sources | selected | 54-56 | all 10 |
| 24 API Failure Case Studies | selected | 56-58 | all 12 |
| 25 Interview Drills and Design Reviews | selected | 58-60 | all 12 |
| 26 Capstone Projects | selected | 60-61 | all 6 |
| 27 Reference | selected | 61-63 | all 10 |

### Using the reference notes beside a path

The nine sibling reference notes are lookup tools, not path stops: keep [[HTTP-Methods-Status-Codes-and-Headers-Complete-Reference-RFC-9110-to-RFC-10008]] open while reading folders 01 and 04, [[OpenAPI-3-0-vs-3-1-vs-3-2-and-JSON-Schema-2020-12-Syntax-Reference]] with folder 08, [[Pydantic-v2-ConfigDict-Validators-Serializers-and-Types-Cheat-Sheet]] with 09, [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]] with 10 and 11, [[SQLAlchemy-2-x-Async-Query-Loading-Locking-and-Pool-Reference]] with 13, [[Numbers-Every-API-Engineer-Should-Know-Latencies-Limits-and-Throughput]] with 12, 16, and 18, [[Google-AIP-Microsoft-Zalando-and-Stripe-Guidelines-Cross-Reference-Matrix]] with 04 and 07, and [[API-Engineering-Glossary]] whenever a term is new.

## Numbers and limits

Counts are from the vault README files and directory listings on 2026-11-29; the track figures were produced by `summarize(track)` on CPython 3.14.6, macOS 27.3 (Darwin 27.3.0, arm64) via `uv run --frozen python -I` from `labs/`.
Minutes use the planning assumptions of 60 + 30 per note and 15 per README.

| Quantity | Value | Source |
|---|---|---|
| Folders, notes (all) | 27, 374 | measured: README Learning orders parsed, 0 mismatches against directory contents |
| Learning-order lines a naive `[^]]*` title pattern misses | 6 of 374 | measured with `LEARNING_ITEM` versus `NAIVE_LEARNING_ITEM` on the vault |
| Time per note, per folder README | 90 min, 15 min | assumption (constants in the module) |
| Minimum weekly budget | 2 h (120 min) | enforced: `InvalidBudgetError` below 90 min |
| Backend SDE: folders, notes, hours, weeks at 6 h | 16, 83, 128.50, 25 | measured; lower bound ceil(7710 / 360) = 22 |
| Staff: folders, notes, hours, weeks at 10 h | 22, 228, 347.50, 38 | measured; lower bound 35 |
| Security: folders, notes, hours, weeks at 6 h | 17, 96, 148.25, 28 | measured; lower bound 25 |
| AI: folders, notes, hours, weeks at 6 h | 19, 86, 133.75, 26 | measured; lower bound 23 |
| Principal: folders, notes, hours, weeks at 10 h | 27, 374, 567.75, 63 | measured; lower bound 57 |
| Prerequisite-added folders per track | SDE 2 (02, 12), staff 0, security 4 (04, 08, 12, 13), AI 4 (02, 13, 15, 17), principal 0 | measured |
| Waste from 90-min units in a 600-min week | 60 min (6 notes = 540) | arithmetic from the constants; principal gap 63 versus 57 weeks |

The gap between weeks and the lower bound (3 weeks for each of the four shorter tracks, 6 for principal) is the cost of never splitting or reordering an item.
A 10 h/week budget (600 min) holds six notes (540 min) plus 60 minutes that only README items (15 min each) can use, so extra time buys no extra note until a seventh fits at 630 min (10.5 h); `schedule` takes whole hours, so 11 h/week is the next budget it accepts.

## Portability

Every cell is either a test I ran (CPython and OS stated) or says it was not run; the lab checks matrix was paused for this note by the user's instruction of 2026-11-11, so only one interpreter was exercised.

| Axis | Result | Evidence |
|---|---|---|
| CPython 3.14.6 (workspace interpreter), macOS 27.3 arm64 | 35 tests passed in 0.37 s (independent verification run); mypy strict and pyright strict were reported clean on the two files by the drafter and were not rerun at verification (lab checks paused) | ran 2026-11-29 |
| CPython 3.12, 3.13, 3.15, 3.15t | not run | the module uses `dataclass(slots=True)`, `X \| None` evaluated at import, and `itertools.pairwise` (tests), all valid on the 3.12 floor in `requires-python`, but that is reading, not proof |
| Free-threaded 3.15t | not run | the planner has no shared mutable state, but this is an argument, not a result |
| Debian Trixie, Alpine musl | not run | no containers in this workspace yet |
| Library point releases | pytest 9.2.0, hypothesis 6.170.14 as pinned in `uv.lock`; the planner imports no third-party package | `labs/pyproject.toml` |
| Uvicorn, Hypercorn, Granian; HTTP/1.1, HTTP/2, HTTP/3 | not applicable | no server or protocol is exercised; the reading content is what covers them |
| Directory layout dependence | the parser needs the `## Learning order` heading and `N. [Title](Stem.md)` form | verified on all 27 README files |

## Worked example

The implementation is [implementation](../labs/src/api_labs/f27_reference/study_paths.py) and the tests are [test](../labs/tests/f27_reference/test_api_engineering_study_plans_and_reading_paths_by_role_and_level.py); there are 35 test cases, including one hypothesis property over random folder selections.

Simplified excerpt of the closure and the scheduler (docstrings, validation, and typing details omitted):

```python
def close_prerequisites(selection, catalog=CATALOG):
    stops = {n: Stop(n, _resolve(catalog[n], p), "selected") for n, p in selection.items()}
    pending = list(stops)
    while pending:
        for pre in catalog[pending.pop()].prereqs:
            if pre not in stops:
                skim = tuple(range(1, min(PREREQ_SKIM, catalog[pre].notes) + 1))
                stops[pre] = Stop(pre, skim, "prerequisite")
                pending.append(pre)
    return stops


def schedule(path, hours_per_week):
    capacity = hours_per_week * 60
    items = [i for stop in path for i in (Item(stop.folder, 0), *(Item(stop.folder, n) for n in stop.notes))]
    weeks, current, used = [], [], 0
    for item in items:
        if used + item.minutes > capacity:
            weeks.append(Week(len(weeks) + 1, tuple(current), used))
            current, used = [], 0
        current.append(item)
        used += item.minutes
    if current:
        weeks.append(Week(len(weeks) + 1, tuple(current), used))
    return tuple(weeks)
```

The exact-packing test is the one that fails if the boundary comparison or the no-split rule changes.
Four notes at 3 h/week (180 min) must pack as `[README 15, note 1 90]` = 105, `[note 2, note 3]` = 180, `[note 4]` = 90, because note 2 does not fit beside note 1 (195 > 180) and the second week lands exactly on capacity (the test, verbatim from the lab):

```python
@pytest.mark.unit
def test_exact_packing_example_never_splits_or_reorders() -> None:
    path = (Stop(1, (1, 2, 3, 4), "selected"),)
    weeks = schedule(path, 3)
    assert [[(i.folder, i.note) for i in w.items] for w in weeks] == [
        [(1, 0), (1, 1)],
        [(1, 2), (1, 3)],
        [(1, 4)],
    ]
    assert [w.minutes for w in weeks] == [105, 180, 90]
```

Captured output, run once from `labs/` on CPython 3.14.6, macOS 27.3 arm64 (independent verification run, 2026-11-29):

```text
$ uv run --frozen pytest tests/f27_reference/test_api_engineering_study_plans_and_reading_paths_by_role_and_level.py -q -p no:cacheprovider
...................................                                      [100%]
35 passed in 0.37s
```

Track summaries, from a throwaway script that called `summarize(track)` for each entry of `TRACKS` and compared the catalog with the vault README files (`uv run --frozen python -I`, same machine, rerun at verification):

```text
folders checked 27, mismatches 0, items parsed 374
naive parser misses: 6
sde L4-L5 6h/wk TrackSummary(key='sde', folders=16, notes=83, prerequisite_folders=2, minutes=7710, weeks=25)
staff L6 10h/wk TrackSummary(key='staff', folders=22, notes=228, prerequisite_folders=0, minutes=20850, weeks=38)
security L5-L7 6h/wk TrackSummary(key='security', folders=17, notes=96, prerequisite_folders=4, minutes=8895, weeks=28)
ai L4-L7 6h/wk TrackSummary(key='ai', folders=19, notes=86, prerequisite_folders=4, minutes=8025, weeks=26)
principal L7-L8+ 10h/wk TrackSummary(key='principal', folders=27, notes=374, prerequisite_folders=0, minutes=34065, weeks=63)
```

Mutation testing was not run (paused by instruction); the discriminating design is argued per test instead: the order tests use graphs where a stack-based sort, a FIFO, or an unsorted heap gives a different answer; the checker test feeds a reversed path and a path with a dropped root; and the parser test asserts that the naive pattern fails on the same line.

## Pitfalls

> [!warning] Reading by folder number instead of by dependency
> Trigger: following the SDE sequence in the book README literally (01, 03, 04, 05, 06, 08, 09, 10, 11, 13, 14, 15, 16, 25).
> Symptom: folder 13 opens with greenlets and the event loop, and folder 14 assumes TLS vocabulary, neither of which a reader has seen.
> Fix: close the selection over prerequisites; the lab adds 02 and 12 as skims and labels them.

> [!warning] Treating weekly hours as fungible
> Trigger: dividing total hours by the weekly budget (567.75 / 10 = 57 weeks for the principal path).
> Symptom: a plan that slips by six weeks because only six 90-minute notes fit in 600 minutes.
> Fix: schedule in note-sized units and report the measured week count, or plan in notes per week instead of hours.

> [!warning] A title regex that stops at the first bracket
> Trigger: parsing README Learning order lines with a `[^]]*` title group.
> Symptom: 6 of 374 items vanish, including the folder 05 filtering note, and every later index is wrong.
> Fix: anchor on the last `](target.md)` and require numbering `1..n`; `test_parser_rejects_a_numbering_gap` fails loudly instead.

> [!warning] Reading about an attack without reading the specification text
> Trigger: learning request smuggling or JWT pitfalls only from case studies.
> Symptom: you can recite an incident but cannot name the rule that prevents it.
> Fix: pair each security note with its RFC section, for example RFC 9112 Section 11.2 and Section 6.3, RFC 8725 Section 3.1, and RFC 9700 Section 2.1; the NVD record for CVE-2023-44487 describes the HTTP/2 flaw as one where "request cancellation can reset many streams quickly, as exploited in the wild in August through October 2023" (NVD, published 2023-10-10), which maps to [[Case-Study-HTTP-2-Rapid-Reset-DDoS-CVE-2023-44487]].

> [!warning] Skimming as if it were mastery
> Trigger: counting a three-note prerequisite skim as having done the folder.
> Symptom: a later note assumes a concept from note 7 of the skimmed folder.
> Fix: when a dependent note stalls you, read the missing note and record it; the tables mark every skim as `prerequisite`.

> [!warning] Stale versions in a long plan
> Trigger: a 25-week plan started now and finished after library upgrades.
> Symptom: notes pin versions such as FastAPI 0.162.0 and Starlette 1.10.0 (as of 2026-11), which change.
> Fix: re-read the folder README and the pinned versions in `labs/pyproject.toml` at the start of each folder.

## Security and robustness

The planner is a build-time tool over trusted repository text, but the habits it encodes are the point of this section.
Input validation: picks outside `1..notes`, an empty pick set, and an unknown folder number are rejected before any path is built (`InvalidPickError`, `UnknownFolderError`), and the budget is validated before scheduling.
The parser regex has one greedy `.*`, but the target class `[^()\s]+` stops at every delimiter, so backtracking stays linear: on CPython 3.14.6, macOS 27.3 arm64, `LEARNING_ITEM.match` on five adversarial non-matching line shapes (unclosed `[`, repeated `](x`, `](a.md`, `](a.md)x`, and `]`) roughly doubled from 40,000 to 80,000 repeats (ratios 1.88 to 2.0, at most 6 ms at 80,000) rather than quadrupling; cap the line length anyway if the input is not trusted.
Stems come from `[^()\s]+` and can contain `/` or `..`; a tool that opens a file by stem must confine it to the folder, which the lab does not do because it never opens files.
For the Security track, the OWASP API Security Top 10 2023 risks and the nearest folder 15 notes are: API1 BOLA ([[Defeating-BOLA-API1-2023-Tenant-Scoped-Queries-and-PostgreSQL-RLS]]), API2 Broken Authentication (folder 14), API3 BOPLA ([[Defeating-BOPLA-and-Mass-Assignment-API3-2023-Strict-Input-Output-Schemas]]), API4 Unrestricted Resource Consumption ([[Unrestricted-Resource-Consumption-API4-2023-Payload-Depth-and-Limit-Guards]]), API5 BFLA ([[Defeating-BFLA-API5-2023-Function-Level-Guards-and-Deny-By-Default-Routers]]), API6 Unrestricted Access to Sensitive Business Flows ([[Protecting-Sensitive-Business-Flows-API6-2023-Anti-Automation-and-Bot-Defense]]), API7 SSRF ([[Preventing-SSRF-API7-2023-DNS-Pinning-and-Private-CIDR-Socket-Guards]]), API9 and API10 ([[Improper-Inventory-Management-API9-2023-and-Unsafe-Consumption-of-APIs-API10-2023]]); API8 Security Misconfiguration has no dedicated note, and the nearest are [[CORS-Protocol-Internals-Preflight-Caching-and-Origin-Reflection-Exploits]] and [[Security-Headers-for-HTTP-APIs-HSTS-Nosniff-Cache-Control-and-Security-Txt]] (my judgement, not an OWASP mapping).
Defense in depth for a learning program: gate every note on a runnable lab, keep the vault link and style checks in CI, and treat a plan as a reviewed artifact whose edges are edited by pull request.

## The principal's view

The decision is to treat a curriculum as a dependency graph with generated schedules, not as a list: the edges are the maintained asset, the schedules are derived, and a CI check that parses every folder README against the catalog (what the throwaway script did once) is cheaper than the confusion of a stale path.
The organizational trade-off is breadth against depth per role: the SDE path trades protocol depth for shipping skills, the Staff path trades byte-level debugging for design-review judgment, the Security path trades breadth for attack-surface depth, and the Principal path is the only one that buys everything, at about 568 hours (about 63 weeks at 10 h/week).
The downside of any fixed path is that it encodes one author's idea of the role; the level labels here are the vault's own and a hiring or promotion committee should not read them as a standard.
Choose a different mechanism when the goal is not knowledge transfer: on-call shadowing, a design-review rotation, or a project with real traffic teach judgment that reading cannot, and a team that needs one skill this month should read one folder, not a track.
Reading is also the cheap part: the capstones in folder 26 and the drills in folder 25 are the evidence that a track worked, and a principal should ask for those artifacts rather than for completed hours.

## Interview questions

> [!question] L5: Why must a reading path be prerequisite-closed, and what does the planner do when a track omits a prerequisite?
>
> > [!success]- Answer
> > A note in a dependent folder assumes vocabulary and mechanisms from its prerequisite folders, so a path that omits them is unsound.
> > `close_prerequisites` adds each missing transitive prerequisite as a skim of the first three notes and marks it with origin `"prerequisite"`.
> > It never overwrites explicit picks for a folder the track already selected.
> >
> > Follow-up: What is the risk of a three-note skim, and how would you detect it?

> [!question] L5: Predict the output of `sorted(close_prerequisites({17: None}))` and `close_prerequisites({17: None})[2].notes`.
>
> > [!success]- Answer
> > The folders are `[1, 2, 4, 10, 12, 16, 17]`, because 17 needs 02 and 16, 02 needs 01, 16 needs 04 and 12, and 12 needs 10.
> > The notes of folder 02 are `(1, 2, 3)`, the three-note skim.
> > Folder 17 keeps all 13 notes `(1, ..., 13)` and has origin `"selected"`.
> >
> > Follow-up: What changes if folder 02 had only two notes?

> [!question] L5: Why does this lab pair every note with a runnable test instead of just reading?
>
> > [!success]- Answer
> > A claim that can be executed should be, and a lab that fails when the mechanism is removed proves you understood it rather than recognized it.
> > The planner budgets 30 of each note's 90 minutes for running and mutating the lab.
> > That ratio is an assumption, not a measurement.
> >
> > Follow-up: How would you measure the real reading-to-lab ratio for a cohort?

> [!question] L6: Why does the 567.75-hour principal path take 63 weeks at 10 h/week rather than 57?
>
> > [!success]- Answer
> > Items are indivisible 90-minute notes, and a 600-minute week holds six (540 minutes), leaving 60 minutes that cannot hold a seventh.
> > The scheduler is next-fit and never backfills, because moving a small item earlier could place it before its prerequisite.
> > The lower bound is `ceil(34065 / 600) = 57`, and the 6-week gap is the price of those two rules.
> >
> > Follow-up: At which weekly budget does a seventh note fit, and what would you change to recover the waste safely?

> [!question] L6: Debug this API: why does `GET /plans/security?extra=40` return `500 Internal Server Error` from the handler below, and what should it return?
>
> ```python
> @app.get("/plans/{track}")
> def plan(track: str, extra: str = ""):
>     selection = TRACK_BY_KEY[track].selection()
>     selection.update({int(n): None for n in extra.split(",") if n})
>     return [s.folder for s in build_path(selection)]
> ```
>
> > [!success]- Answer
> > Folder 40 is not in the catalog, so `close_prerequisites` raises `UnknownFolderError`, which is a client mistake escaping as a `500`.
> > An unknown `track` raises `KeyError` and a non-numeric `extra` raises `ValueError` the same way.
> > Map `PlanError` and the parse errors to `422` with an `application/problem+json` body whose members follow RFC 9457 Section 3.1 (`type`, `title`, `status`, `detail`), and map an unknown track to `404`.
> > Also bound the number of extra folders so the request cannot be used for unbounded work.
> >
> > Follow-up: Which status code and problem `type` would you use for a cycle in the catalog, and why is that a server error?

> [!question] L6: Why does the planner implement Kahn's algorithm with a heap instead of calling `graphlib.TopologicalSorter.static_order()`?
>
> > [!success]- Answer
> > The `graphlib` documentation says the order among valid candidates is determined by insertion order, so the output depends on how the dict was built.
> > A canonical rule (lowest folder number among ready folders) makes generated plans diffable and testable, and `test_ready_ties_are_broken_by_lowest_folder_number` pins it.
> > The cost is a few lines of code and an O(V log V + E) bound that is irrelevant at 27 folders.
> >
> > Follow-up: When would insertion-order stability be the better contract?

> [!question] L7+: The security track pulls in folder 08 only because of one capstone pick; do you keep the pick?
>
> > [!success]- Answer
> > Closure is doing its job: folder 26 needs contracts, the framework, data access, identity, and resilience in the edge table, so selecting it pulls in folder 08 as a skim.
> > Only folder 08 and four notes are attributable to that pick: the measured path goes from 96 notes (148.25 h) to 92 notes (141.75 h) without it.
> > Keep it if the goal is to build a zero-trust resource server, because the skims are the minimum vocabulary for it.
> > Drop it if the goal is review skill, and spend the time on the folder 24 postmortems.
> > The decision is about the exit artifact, not about the folder count.
> >
> > Follow-up: How do you keep the edge table honest when a capstone is rewritten?

> [!question] L7+: How would you keep these paths from rotting as 374 notes change?
>
> > [!success]- Answer
> > Generate the tables from the lab, and in CI parse every folder README with the same parser and compare note counts and stems with `CATALOG`; a mismatch fails the build.
> > Version the edge table in review, and require a changed edge to name the note that needs it.
> > Record completion data per note if you can, to replace the 90-minute assumption with measured medians.
> >
> > Follow-up: What failure does the gap check on Learning order numbering prevent that a stem comparison would not?

> [!question] L7+: A VP wants one track for every engineer; what do you say?
>
> > [!success]- Answer
> > One track optimizes for no role: the SDE path leaves out failure modes a staff engineer is paid to see, and the principal path costs about 568 hours.
> > Give a shared core (01, 04, 10, 11 skims), role tracks on top, and judge outcomes by artifacts (drills and capstones) rather than hours.
> > Name the downside plainly: tracks encode one author's judgement and need an owner.
> >
> > Follow-up: Which metric would tell you the SDE track is too long?

## Related

Prerequisites: [[API-Engineering-Glossary]]

Next: [[Annotated-Primary-Source-Reading-Canon-for-Distinguished-API-Engineers]], [[The-Staff-Principal-and-Distinguished-API-Engineering-Bar]]

See also: [[HTTP-Methods-Status-Codes-and-Headers-Complete-Reference-RFC-9110-to-RFC-10008]], [[Google-AIP-Microsoft-Zalando-and-Stripe-Guidelines-Cross-Reference-Matrix]], [[OpenAPI-3-0-vs-3-1-vs-3-2-and-JSON-Schema-2020-12-Syntax-Reference]], [[Pydantic-v2-ConfigDict-Validators-Serializers-and-Types-Cheat-Sheet]], [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]], [[SQLAlchemy-2-x-Async-Query-Loading-Locking-and-Pool-Reference]], [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]], [[Numbers-Every-API-Engineer-Should-Know-Latencies-Limits-and-Throughput]], [[13-Agentic-AI/Agentic-Harness/README|Agentic Harness]], [[04-System-Design/04-APIs-and-Protocols/README|APIs and Protocols]]

- Lab: `labs/tests/f27_reference/test_api_engineering_study_plans_and_reading_paths_by_role_and_level.py`

## Further reading

- [RFC 9110 HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.html): Section 6 (Message Abstraction), Section 9 (Methods), Section 15 (Status Codes), and Section 17 (Security Considerations) are the spine of folders 01 and 04.
- [RFC 9112 HTTP/1.1](https://www.rfc-editor.org/rfc/rfc9112.html): Section 6.3 (Message Body Length) and Section 11.2 (Request Smuggling) anchor the Security track.
- [RFC 9457 Problem Details for HTTP APIs](https://www.rfc-editor.org/rfc/rfc9457.html): Section 3 defines the error body that the debug-this-API question asks for.
- [RFC 9700 Best Current Practice for OAuth 2.0 Security](https://www.rfc-editor.org/rfc/rfc9700.html): Section 2 lists the current best practices that folder 14 builds on.
- [RFC 8725 JSON Web Token Best Current Practices](https://www.rfc-editor.org/rfc/rfc8725.html): Section 3 gives the verification rules behind the JWT notes.
- [ASGI specification](https://asgi.readthedocs.io/en/latest/specs/main.html): the contract that folders 10 to 12 teach.
- [OWASP API Security Top 10 2023](https://owasp.org/API-Security/editions/2023/en/0x11-t10/): the risk list that folder 15 maps note by note.
- [Python graphlib documentation](https://docs.python.org/3/library/graphlib.html): defines the tie-breaking and `CycleError` behavior this planner replaces with a canonical order.
- [NVD record for CVE-2023-44487](https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2023-44487): the primary record for the HTTP/2 Rapid Reset flaw in folder 24.
