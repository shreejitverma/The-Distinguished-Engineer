---
type: case-study
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://spec.graphql.org/October2021/"
  - "https://spec.graphql.org/draft/"
  - "https://graphql.github.io/graphql-over-http/draft/"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2023-26144"
  - "https://github.com/advisories/GHSA-9pv7-vfvm-6vr7"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://docs.github.com/en/graphql/overview/rate-limits-and-query-limits-for-the-graphql-api"
  - "https://www.apollographql.com/docs/apollo-server/data/fetching-data#batching"
  - "https://shopify.dev/docs/api/usage/limits"
  - "https://shopify.dev/docs/apps/build/apis/graphql-admin/rate-limits"
  - "https://docs.gitlab.com/api/graphql/"
  - "https://www.apollographql.com/docs/apollo-server/workflow/requests"
  - "https://www.apollographql.com/docs/apollo-server/api/apollo-server"
  - "https://api-security.owasp.org/editions/2023/en/0xa8-security-misconfiguration/"
  - "https://www.rfc-editor.org/rfc/rfc6585.html"
  - "https://www.rfc-editor.org/rfc/rfc9113.html"
  - "https://www.rfc-editor.org/rfc/rfc9114.html"
  - "https://github.com/graphql-python/graphql-core/releases"
  - "https://github.com/graphql/graphql-js/releases"
  - "https://peps.python.org/pep-0744/"
---

# Case Study: Taking Down a GraphQL Gateway with Circular Fragment Expansion, Deeply Nested Connections, and 1,000-Operation Batch Arrays

> [!summary] Claim
> An unhardened GraphQL gateway exposes three Denial of Service vectors: fragment graphs that are cyclic (rejected by validation, infinite on unvalidated cyclic data) or acyclic but exponential (cheap for the spec executor, exponential for any custom AST walker that expands spreads per path), deeply nested relational connections that compound resolver executions exponentially ($b^d$), and HTTP batch arrays that bundle 1,000 operations into a single `POST` request to bypass Layer 7 rate limiters and starve the event loop; mitigating them requires parse-time token bounding, AST depth inspection, multiplier-weighted complexity budgeting with linear-time analyzers, batch size and cumulative cost caps, or enforcing pre-registered Persisted Queries.

Part of [API Failure Case Studies](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: Unbounded GraphQL gateways accept fragment DAGs, deep relational connections, and batched HTTP arrays without upfront cost validation, causing CPU exhaustion in naive AST walkers, event loop starvation, and downstream database saturation.
- Contract rule: Always enforce parser token limits, strict AST selection depth limits, argument-weighted complexity budgets computed in linear time, and batch size caps prior to query execution.
- The trap: Validation catches circular fragment loops but passes acyclic exponential fragment bombs (the Billion Laughs AST attack) with zero errors, a naive cost analyzer that expands every spread becomes the DoS itself, and CDN rate limiters treat an HTTP array of 1,000 operations as a single request.
- Portability fact: `graphql-core 3.3.2` `parse` offers `max_lexical_tokens`, `max_comments`, `max_source_length`, and the deprecated `max_tokens`, all off by default; Strawberry `0.340.0` rejects batch arrays unless `batching_config` is set, and ships opt-in depth and token limiters but no complexity limiter.
- When not to use it: For strictly controlled first-party client architectures, replace dynamic runtime complexity calculation with cryptographic Persisted Queries (Trusted Documents), rejecting all arbitrary incoming query strings at the network edge.

## Mental model

```mermaid
flowchart TD
    subgraph Ingress["HTTP Ingress Layer"]
        Client["Client / Attacker HTTP POST /graphql"] --> Proxy["Layer 7 Reverse Proxy / WAF<br/>(1 HTTP Request Counted)"]
    end

    subgraph Unprotected_Path["Vulnerable Execution Pipeline"]
        Proxy --> NaiveGateway["Naive GraphQL Gateway<br/>(No Batch/Cost Safeguards)"]
        NaiveGateway --> BatchExp["Batch Expansion<br/>([op1, op2, ..., op1000])"]
        BatchExp --> UncheckedParse["Unbounded Parser & Validator<br/>(Token Floods; CVE-2023-26144 Overlap Rule)"]
        UncheckedParse --> FragBomb["Acyclic Fragment Bomb<br/>(2^k Paths for Naive AST Walkers)"]
        FragBomb --> DeepNesting["Nested Connection Loop<br/>(friends.edges.node 10^d)"]
        DeepNesting --> ConcurrentExec["asyncio.gather(*1000 ops)<br/>(Unbounded Worker Saturation)"]
        ConcurrentExec --> Outage["Catastrophic Gateway Outage<br/>(OOM Crash, Event Loop Freeze, DB Saturation)"]
    end

    subgraph Hardened_Pipeline["Production Defense-in-Depth Pipeline"]
        Proxy --> BatchGuard["Batch Size Guard<br/>(Max 10 Ops / Reject HTTP 413)"]
        BatchGuard --> TokenLimiter["Lexer Token Limiter<br/>(Max 1,000 Tokens / Abort Parse)"]
        TokenLimiter --> SpecValidate["Spec Validation Rules<br/>(NoFragmentCyclesRule Check)"]
        SpecValidate --> DepthLimiter["AST Depth Limiter<br/>(Max Selection Depth <= 5)"]
        DepthLimiter --> ComplexityBudget["Field Complexity Analyzer<br/>(Base Cost + Multipliers <= 250)"]
        ComplexityBudget --> CumulativeBudget["Batch Budget Guard<br/>(Sum of Batch Costs <= 500)"]
        CumulativeBudget --> BoundedExec["Sequential / Semaphore Exec<br/>(Controlled Worker Load)"]
        BoundedExec --> DB["Downstream Microservices & DB"]
    end

    BatchGuard -.->|Exceeds Batch Cap| Drop413["Immediate HTTP 413 Content Too Large"]
    TokenLimiter -.->|Token Flood| Drop400["Immediate HTTP 400 Syntax Error"]
    DepthLimiter -.->|Depth Exceeded| DropDepth["Immediate GraphQL Error: Depth Limit"]
    ComplexityBudget -.->|Complexity Exceeded| DropCost["Immediate GraphQL Error: Budget Exceeded"]
```

The diagram contrasts the vulnerable GraphQL execution path against a hardened defense-in-depth gateway architecture.
In the vulnerable upper path, a single HTTP `POST` request containing an array of 1,000 operations traverses the edge reverse proxy unnoticed because Layer 7 rate limiters increment request counters by one.
The naive gateway parses the payload without token bounds, leaving the parser open to token floods, and validates it without a work budget, the class of bug behind CVE-2023-26144 in the graphql-js overlap rule.
If the document uses acyclic fragment chains, validation succeeds with zero errors, and any custom walker that expands spreads per path faces millions of virtual AST nodes.
When nested connections multiply resolver executions exponentially, the gateway spawns concurrent worker tasks across the batch, saturating memory pools, freezing the event loop, and exhausting downstream database connection pools.
In the hardened lower path, the gateway inspects the payload prior to execution across six sequential security barriers.
The batch guard immediately rejects arrays exceeding the maximum operation threshold with HTTP `413 Content Too Large` (RFC 9110 Section 15.5.14).
The lexer bounds token allocations to prevent parser Denial of Service, specification validation flags fragment cycles, the AST depth visitor caps query nesting, and the complexity analyzer enforces static and multiplier-weighted field budgets.
Finally, the cumulative batch budget aggregates complexity scores across all operations, ensuring that total resource consumption remains strictly bounded before any resolver executes.

## How it works

### The Architecture of GraphQL Execution Engines

A GraphQL server implements a declarative, client-specified query execution engine defined by the GraphQL Specification (October 2021).
Unlike REST endpoints that expose fixed request and response shapes, a GraphQL gateway exposes a single HTTP endpoint (typically `POST /graphql`) that accepts arbitrary query documents.
The execution lifecycle consists of five discrete phases: transport deserialization, lexical analysis and parsing, document validation, execution planning, and field resolution.

```
+------------------------------------------------------------------------------------------------+
|                                    GraphQL Execution Pipeline                                  |
|                                                                                                |
|  1. HTTP Transport          2. Lexer & Parser        3. Document Validation                    |
|  [POST /graphql]    ----->  [Lexer: Token Stream] -> [Spec Rules (32)]                         |
|  (JSON Body String)         [Parser: AST Tree]       - NoFragmentCyclesRule                    |
|                                                      - KnownTypeNames, OverlappingFields       |
|                                                              |                                 |
|                                                              v                                 |
|  5. Response Serialization  4. Field Execution       [Cost & Security Guards]                  |
|  [JSON Result Formatted]<-- [ExecuteSync / Async] <- - Lexer Token Limiter (Max Tokens)        |
|  {"data": ..., "errors":}   - Breadth-First Resolv   - AST Depth Visitor                       |
|                             - DataLoader Batching    - Field Complexity Multipliers            |
|                             - Object Allocation      - Batch Array Budget Validator            |
+------------------------------------------------------------------------------------------------+
```

1. Transport Deserialization: The gateway receives an incoming HTTP `POST` request adhering to the GraphQL over HTTP Specification (a Current Working Draft as of 2026-11).
The gateway deserializes the JSON request body, which the specification defines as a single object with `query`, `operationName`, `variables`, and `extensions`; a batch array of query objects (`[{"query": "..."}, ...]`) is a server-specific extension that the specification does not define.

2. Lexical Analysis and Parsing: The lexer scans raw source characters into discrete lexical tokens (names, punctuators, string literals, integers, comments).
The parser consumes this token stream via recursive descent to construct a `DocumentNode` Abstract Syntax Tree (AST), defined in `(graphql-core 3.3.2 graphql/language/parser.py, Parser)`.

3. Document Validation: The engine validates the AST against the schema using the 32 rules in `(graphql-core 3.3.2 graphql/validation/specified_rules.py, specified_rules)`, including type compatibility, argument correctness, and fragment cycle detection (`NoFragmentCyclesRule`).
Those 32 are the Section 5 rules of the specification plus four `@defer`/`@stream` rules and `MaxIntrospectionDepthRule`, which the October 2021 edition does not define.

4. Execution Planning and Field Resolution: The executor resolves operations against data models.
For queries, `ExecuteSelectionSet()` (Section 6.3) may execute the entries of a grouped field set in any order, normally in parallel, while the root fields of a mutation execute serially (Section 6.3.1).
Child fields are resolved recursively by feeding parent resolution values into downstream resolver functions.

5. Response Formatting: The engine aggregates resolved field values into a hierarchical response dictionary matching the client's requested selection set, appending any execution errors into an `errors` array.

### Vector 1: Parser and Validator Denial of Service (Token Floods and CVE-2023-26144)

Before an AST can be validated or executed, raw query text must be transformed into lexical tokens.
The parser imposes no bound by default: every limit parameter of `(graphql-core 3.3.2 graphql/language/parser.py, parse)` defaults to `None`, and its docstring states that parsing happens before validation, so even invalid queries can burn CPU time and memory.
An attacker can craft a 100 KB payload containing thousands of consecutive field aliases or repeated comments:

```graphql
query TokenFlood {
  a1: me { id }
  a2: me { id }
  a3: me { id }
  # ... repeated 20,000 times ...
  a20000: me { id }
}
```

During parsing, the lexer reads each token and chains it into a linked list of `Token` instances, comments included, in `(graphql-core 3.3.2 graphql/language/lexer.py, Lexer.lookahead)`, which `Lexer.advance` calls.
Each token requires memory allocation, reference chaining, and source location tracking.
Deeply nested selections (`{a {a {a ...`) drive the recursive descent parser into the interpreter recursion limit; `parse` catches the `RecursionError` and raises `GraphQLSyntaxError` with `Document is nested too deeply. Parsing aborted.` (graphql-core 3.3.2 graphql/language/parser.py, nested_too_deeply_error), which the verifier reproduced with 20,000 nested levels.
CVE-2023-26144 is not a lexer bug: GHSA-9pv7-vfvm-6vr7 (CVSS 3.1 5.3 Moderate, published 2023-09-20) covers npm `graphql` (graphql-js) `>= 16.3.0, < 16.8.1`, with insufficient checks in `OverlappingFieldsCanBeMergedRule.ts` when parsing large queries, and notes that a process crash was not proven; 16.8.1 fixed it.
It is a validation-phase cost, so a parser token limit alone does not address it.
The graphql-core release notes (as of 2026-11) list the Python counterparts: v3.2.12 and v3.3.0rc1 cite CVE-2026-75507 (GHSA-vj8h-fx38-h3vc) for quadratic and worse running time in `OverlappingFieldsCanBeMerged` from repeated inline fragments, and CVE-2026-75508 (GHSA-r77w-qph3-7vf8) for `max_tokens` not counting skipped comments.
`graphql-core 3.3.2` meters the overlap rule with `MAX_COMPLEXITY_BUDGET = 500_000` (graphql-core 3.3.2 graphql/validation/rules/overlapping_fields_can_be_merged.py, MAX_COMPLEXITY_BUDGET).
For the parser, `parse` accepts `max_tokens` (deprecated, counts comments too), `max_lexical_tokens` (excludes comments), `max_comments`, and `max_source_length` (code points, checked before lexing).
`(graphql-core 3.3.2 graphql/language/parser.py, Parser.advance_lexer)` enforces the two token limits on every consumed token, and `Lexer.lookahead` enforces `max_tokens` while it skips a run of comments, so a comment-padded document is aborted before the whole run is read.
When the counter exceeds the limit, the parser raises a `GraphQLSyntaxError`:

```python
# Dedented excerpt: (graphql-core 3.3.2 graphql/language/parser.py, Parser.advance_lexer)
max_tokens = self._max_tokens
if max_tokens is not None:
    if self._token_counter > max_tokens:
        raise GraphQLSyntaxError(
            lexer.source,
            token.start,
            f"Document contains more than {max_tokens} tokens."
            " Parsing aborted.",
        )
```

### Vector 2: Circular Fragments and the Acyclic Exponential Fragment Bomb

GraphQL fragments allow developers to define reusable field selection sets.
The specification defines two distinct fragment failure modes: circular fragment cycles and acyclic exponential fragment bombs.

#### Circular Fragment Cycles

A circular fragment occurs when a fragment spread directly or indirectly includes itself:

```graphql
query CircularAttack {
  me {
    ...FragA
  }
}

fragment FragA on User {
  friends {
    nodes {
      ...FragB
    }
  }
}

fragment FragB on User {
  friends {
    nodes {
      ...FragA
    }
  }
}
```

Section 5.5.2.2 ("Fragment spreads must not form cycles") of the GraphQL Specification states that the graph of fragment spreads must not form any cycles including spreading itself.
Otherwise, an operation could infinitely spread or infinitely execute on cycles in the underlying data.
This invariant is enforced during the validation phase by `(graphql-core 3.3.2 graphql/validation/rules/no_fragment_cycles.py, NoFragmentCyclesRule)`.
Its `detect_cycle_recursive` method runs a depth-first search (DFS) over fragment definitions, maintaining a stack of spread paths and an index of fragment names on that stack.
When a spread names a fragment already on the stack, the rule reports an error and keeps searching for further cycles rather than stopping; for the query above it reports:

```
Cannot spread fragment 'FragA' within itself via 'FragB'.
```

However, if an application skips validation for performance reasons, or if a custom gateway preprocessor attempts to flatten or resolve fragments before running specification validation, circular fragment graphs induce infinite recursion.
If the underlying data graph contains cyclic references (e.g., an ORM entity where `user.friends` returns `user`), the unvalidated executor recurses until the Python interpreter raises `RecursionError`; graphql-core 3.3.2 reports it as a field error containing `maximum recursion depth exceeded` in `result.errors`, which the lab test `test_circular_fragment_cycle_detection` asserts.

#### The Acyclic Exponential Fragment Bomb (Billion Laughs)

A far more insidious attack vector bypasses `NoFragmentCyclesRule` entirely.
By constructing a Directed Acyclic Graph (DAG) of fragment definitions, an attacker creates an exponential expansion equivalent to the classic XML Billion Laughs attack:

```graphql
query BillionLaughs {
  me {
    ...F1
  }
}

fragment F1 on User { ...F2 ...F2 }
fragment F2 on User { ...F3 ...F3 }
fragment F3 on User { ...F4 ...F4 }
fragment F4 on User { ...F5 ...F5 }
fragment F5 on User { ...F6 ...F6 }
fragment F6 on User { ...F7 ...F7 }
fragment F7 on User { ...F8 ...F8 }
fragment F8 on User { ...F9 ...F9 }
fragment F9 on User { ...F10 ...F10 }
fragment F10 on User { id name email }
```

In this query, there are strictly no cycles: `F1 -> F2 -> F3 -> ... -> F10`.
Every fragment references only fragments defined lower in the hierarchy.
Consequently, `NoFragmentCyclesRule` and the other 31 rules of graphql-core's `specified_rules` pass with exactly zero errors.
However, each fragment spreads its downstream child twice.
At 10 levels of hierarchy, `F10` is expanded $2^9 = 512$ times, so a naive expansion yields $3 \times 512 = 1,536$ field selections.
At 20 levels the document is 791 bytes and `F20` is expanded $2^{19} = 524,288$ times ($1,572,864$ field selections).
At 30 levels the document is 1,181 bytes and `F30` is expanded $2^{29} = 536,870,912$ times ($1,610,612,736$ field selections).
The specification executor does not perform that expansion: `CollectFields` skips a fragment spread whose name is already in `visitedFragments` and otherwise adds the name to it (Section 6.3.2, the `FragmentSpread` branch, re-read at spec.graphql.org/October2021 on 2026-11-28), and `(graphql-core 3.3.2 graphql/execution/collect_fields.py, visit_selection_sets)` keeps the same `visited_fragment_names` map.
Measured by the verifier with an ad hoc script on macOS 27.3 arm64 (Darwin 27.3.0), CPython 3.14.6, `graphql-core 3.3.2`, one run: the 30-level document parsed in 0.65 ms, validated in 3.01 ms, and executed in 0.16 ms, returning `{"me": {"id": "u1", "name": "Alice", "email": "alice@example.com"}}`.
The exponential cost lands on every tool that expands spreads per path instead: custom preprocessors that flatten fragments, query normalizers, tracing that walks selections, and naive depth or cost analyzers.
The draft version of this note's own lab walkers did exactly that: at 20 levels its depth walker took 460.8 ms and its cost walker 633.5 ms, growing about 4x per two added levels (same machine and run), so a 1.2 KB document would have cost about a thousand times more at 30 levels (extrapolated, not run).
The fix is to compute each named fragment's depth and cost once and reuse it, which keeps the walk linear in the document size while still reporting the exponential cost.

### Vector 3: Deeply Nested Connection Traversal and Combinatorial Explosion

GraphQL schemas that model relational graphs typically adopt the Relay Cursor Connections Specification to paginate lists.
In a social or enterprise schema, relational entities are mutually referential: a `User` has `friends`, each `Friend` is a `User` with `posts`, each `Post` has `comments`, and each `Comment` has an `author` (`User`).
Without strict structural depth limits, a client can nest connections recursively:

```graphql
query DeepConnectionAttack {
  me {
    friends(first: 10) {
      edges {
        node {
          friends(first: 10) {
            edges {
              node {
                friends(first: 10) {
                  edges {
                    node {
                      friends(first: 10) {
                        edges {
                          node {
                            name
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
```

The mathematical complexity of this query scales exponentially with depth.
Let $b$ represent the pagination branching factor (`first: 10`), and let $d$ represent the nesting depth of the connection relationship.
The total number of resolved nodes $N$ is expressed by the geometric progression:

$$N = \sum_{i=1}^{d} b^i = \frac{b(b^d - 1)}{b - 1}$$

For $b = 10$:
- At depth $d = 1$: $N = 10$ nodes.
- At depth $d = 2$: $N = 10 + 100 = 110$ nodes.
- At depth $d = 3$: $N = 10 + 100 + 1,000 = 1,110$ nodes.
- At depth $d = 5$: $N = 111,110$ nodes.
- At depth $d = 8$: $N = 111,111,110$ nodes.

Even if the gateway implements `DataLoader` to batch database lookups across identical parent keys, `DataLoader` only optimizes queries within a single event loop tick at a single level of the tree.
It cannot prevent the combinatorial explosion of intermediate Python dictionaries, edges, and cursors.
At depth 6 with branching factor 10, the deepest level alone holds $10^6 = 1,000,000$ user records ($1,111,110$ in total), which saturates downstream relational database connection pools, forces very large SQL `IN (...)` queries, and holds every intermediate object in heap memory until the response is serialized.

### Vector 4: 1,000-Operation HTTP Batch Arrays and Gateway Evaporation

The GraphQL over HTTP Working Draft does not define batching, but many servers accept an array of query operations within a single HTTP `POST` request payload as an extension (Apollo Server behind `allowBatchedHttpRequests`, default `false`; Strawberry behind `StrawberryConfig.batching_config`, default `None`; GitLab supports it as multiplexing):

```json
[
  {"query": "query { me { name } }"},
  {"query": "query { me { email } }"},
  {"query": "query { me { id } }"}
]
```

The feature lets a client combine several screen queries into one round trip without relying on HTTP/2 multiplexing.
However, in unhardened gateways, batch endpoints introduce a denial-of-service vector that OWASP API4:2023 names explicitly ("Number of operations to perform in a single API client request (e.g. GraphQL batching)"):

```
+----------------------------------------------------------------------------------------------------+
|                                    HTTP Batch Array Exploit Loop                                   |
|                                                                                                    |
|  Attacker Client                       Reverse Proxy / WAF                     GraphQL Gateway     |
|  [POST /graphql] --------------> [Counts 1 HTTP Request] ------------> [Unpacks 1,000 Queries]     |
|  Body: [{"query": "..."}, ... x1000] (Passes Rate Limit 10 req/s)      [Runs asyncio.gather()]     |
|                                                                                |                   |
|                                                                                v                   |
|                                                                        [1,000 Parallel Queries]    |
|                                                                        [5,000 DB Operations]       |
|                                                                        [Event Loop Latency Spikes] |
|                                                                        [DB Pool Starvation]        |
+----------------------------------------------------------------------------------------------------+
```

1. Rate Limiting Evasion:
Standard Layer 7 reverse proxies (such as NGINX, Cloudflare, AWS WAF, or Envoy) enforce rate limits based on HTTP request arrivals (e.g., maximum 50 requests per minute per IP address).
When an attacker submits an HTTP `POST` containing an array of 1,000 operations, the proxy increments its counter by exactly 1.
The attacker achieves a $1,000\times$ amplification factor, completely bypassing rate limits.

2. Unbounded Concurrency Saturation:
A naive hand-rolled batch handler processes batched requests using unbounded concurrency (neither Starlette nor FastAPI ships a GraphQL batch handler):
```python
# Vulnerable gateway pattern
results = await asyncio.gather(*(execute_query(op["query"]) for op in payload))
```
Spawning 1,000 concurrent execution pipelines allocates 1,000 ASTs, 1,000 validation contexts, and one task per operation plus every coroutine its resolvers start.
Parsing, validation, and serialization are synchronous CPU work, so `gather` does not parallelize them: the event loop is blocked for their summed duration, interleaved with resolver I/O.
Legitimate health check endpoints (`GET /healthz`) running on the same event loop then miss their deadlines, so liveness probes fail and the orchestrator restarts pods that are merely overloaded.

3. Downstream Connection Exhaustion:
Each operation in the batch executes database queries against backend services.
If each query touches 5 database tables, a single HTTP batch of 1,000 queries triggers 5,000 database operations within milliseconds, exhausting connection pools (e.g., `asyncpg` or SQLAlchemy pool sizes of 20 to 100 connections) and taking down backend databases.

### The Defense-in-Depth Pipeline

Defending a GraphQL gateway requires a layered validation architecture that bounds resource consumption before execution begins:

```
+----------------------------------------------------------------------------------------------------+
|                                     Hardened Gateway Defense Layers                                |
|                                                                                                    |
|  Layer 1: HTTP Gateway Transport                                                                   |
|  - JSON Array Size Bounded: len(payload) <= max_batch_size (e.g. 10; reject with HTTP 413)         |
|  - Payload Byte Size Bounded: Content-Length <= 256 KB                                             |
|                                                                                                    |
|  Layer 2: Lexical Analysis & Parsing                                                               |
|  - Token Count Bound: max_lexical_tokens <= 1,000 plus max_comments (aborts parse)                |
|  - Lexical Nesting Depth: Parser recursion bounded                                                 |
|                                                                                                    |
|  Layer 3: Specification Validation                                                                 |
|  - 32 specified_rules Executed: Enforces NoFragmentCyclesRule; overlap rule budgeted              |
|                                                                                                    |
|  Layer 4: Structural AST Depth Analysis                                                            |
|  - Selection Set Depth Visitor: Max tree depth <= max_depth (e.g. 5 levels)                        |
|                                                                                                    |
|  Layer 5: Field Complexity & Multiplier Budgeting                                                  |
|  - Static Field Cost + (Argument Multiplier x Child Selection Cost) <= max_complexity (e.g. 250)   |
|                                                                                                    |
|  Layer 6: Cumulative Batch Cost Accounting                                                         |
|  - Sum of all Operation Complexities in Batch <= max_batch_complexity (e.g. 500)                    |
|  - Sequential or Semaphore-Throttled Execution (asyncio.Semaphore)                                 |
+----------------------------------------------------------------------------------------------------+
```

1. HTTP Transport Layer: The gateway restricts incoming JSON array lengths.
If an incoming array contains more than `max_batch_size` items (e.g., 10), the lab rejects the request immediately with HTTP `413 Content Too Large` (RFC 9110 Section 15.5.14) without parsing or validating any query string; Strawberry 0.340.0 answers the same case with `400` and `Too many operations` (strawberry-graphql 0.340.0 strawberry/http/base.py, BaseView._validate_batch_request).

2. Lexer Token Bounding: The lab parses the raw query string with `parse(source, max_tokens=config.max_tokens)`.
`max_tokens` is deprecated in graphql-core 3.3.2 but still counts comments and lexical tokens with one counter; new code should pass `max_lexical_tokens` together with `max_comments` or `max_source_length`.
Token-dense payloads or comment-flooded attacks are rejected with a syntax error after at most `max_tokens + 1` tokens, which bounds the tokens and AST nodes allocated before the abort.

3. Specification Validation: The AST is validated against the 32 `specified_rules` using `validate(schema, document)`.
This guarantees that fragment spreads contain no direct or indirect cycles.

4. AST Depth Limitation: An AST walker inspects field selection sets.
Starting at the root operation definition, each field increments depth by 1, and the depth below each named fragment is computed once and reused, with a guard against fragments already on the current path.
If maximum depth exceeds `config.max_depth` (e.g., 5), the query is rejected.

5. Field Complexity and Argument Multipliers: A cost analyzer computes the static and multiplier-weighted cost of the query.
In the lab, scalar fields have a default cost of 1, other object fields 2, and connections 5 (`users` 10); each named fragment's cost is computed once and added at every spread, so the returned cost is exponential for a fragment bomb while the walk stays linear.
When a connection field includes pagination arguments (`first: N`, `limit: N`), the multiplier $N$ is applied to the entire child selection set:

$$\text{Cost}(\text{Field}) = \text{BaseCost} + (\text{Multiplier} \times \sum \text{Cost}(\text{Children}))$$

If total query complexity exceeds `config.max_complexity` (e.g., 250), execution is aborted.

6. Cumulative Batch Budgeting: The gateway calculates complexity across all operations in the batch array.
If the sum of complexities exceeds `config.max_batch_complexity` (e.g., 500), the entire batch is rejected with HTTP `400 Bad Request`.
Validated batch queries are executed sequentially (the lab calls `execute_sync` once per operation) or with a strict concurrency semaphore (e.g., `asyncio.Semaphore(2)`), preventing event loop saturation.

## Numbers and limits

The following table catalogs the architectural thresholds, protocol limits, and complexity bounds governing GraphQL gateway resilience.

| Metric or Constraint | Value or Bound | Scope and Source | Failure Mode if Violated |
| :--- | :--- | :--- | :--- |
| Parser Token Limit | 1,000 tokens (lab default `GraphQLSecurityConfig.max_tokens`) | Lab choice; Strawberry's `MaxTokensLimiter` docstring example also uses 1,000 (strawberry-graphql 0.340.0 strawberry/extensions/max_tokens.py, MaxTokensLimiter); graphql-core 3.3.2 default is `None` | Parser CPU starvation; high memory allocation |
| Overlap Rule Work Budget | 500,000 units | `MAX_COMPLEXITY_BUDGET` (graphql-core 3.3.2 graphql/validation/rules/overlapping_fields_can_be_merged.py) | Quadratic validation time, the CVE-2023-26144 class |
| Max Query Depth | 5 levels (lab default `max_depth`) | Lab choice, not a standard; the GitHub and GitLab GraphQL limit pages (as of 2026-11) state no depth limit | Relational tree combinatorial explosion ($b^d$) |
| Scalar and Object Field Cost | 1 point scalar, 2 object, 5 connection, 10 `users` | Lab `GraphQLSecurityConfig`; GitLab counts about 1 point per field by default (as of 2026-11) | Nested connections costed identically to scalars |
| Maximum Single Query Complexity | 250 points (lab); 1,000 points (Shopify) | Lab default; Shopify: "A single query may not exceed a cost of 1,000 points, regardless of plan limits" (as of 2026-11) | Gateway memory ballooning; slow query stalls |
| Maximum HTTP Batch Size | 10 operations (lab default) | Lab choice; Apollo Server disables batching by default (`allowBatchedHttpRequests` defaults to `false`) and documents no maximum; Strawberry requires `max_operations` once batching is enabled (as of 2026-11) | Rate limit bypass; event loop starvation |
| Maximum Batch Cumulative Cost | 500 points (lab default) | Lab choice; no vendor figure verified | Multi-operation memory exhaustion spikes |
| Maximum Request Size | 10,000 characters per query (GitLab) | GitLab GraphQL limits (as of 2026-11); the size enforced through `Content-Length` (RFC 9110 Section 8.6) and rejected with `413` (RFC 9110 Section 15.5.14) is a deployment choice | Large string memory exhaustion in JSON decoder |
| GitHub Primary Rate Limit | 5,000 points per hour per user; 2,000 points per minute secondary | GitHub GraphQL rate limits page (as of 2026-11); no per-query point cap and no node-limit error name are documented | Primary limit: HTTP `200` with `x-ratelimit-remaining: 0` |
| GitHub Node Limit and Timeout | 500,000 nodes per call; `first`/`last` 1 to 100; 10 seconds | GitHub GraphQL rate limits page (as of 2026-11) | Partial results with a resource-limit error; `502` or `504` on timeout |
| Shopify Admin API Restore Rate | 100, 200, 1,000, 2,000 points per second (Standard, Advanced, Plus, Enterprise) | Shopify GraphQL Admin rate limits page (as of 2026-11); its example response shows `maximumAvailable: 1000` | Throttle state reported in `extensions.cost.throttleStatus` |
| GitLab Maximum Complexity | 200 points unauthenticated, 250 authenticated; 100 nodes per page; 30-second timeout | GitLab GraphQL API documentation (as of 2026-11) | Rejection of heavy anonymous queries |
| Fragment Bomb Walk Cost (draft lab) | 460.8 ms depth, 633.5 ms cost at 20 levels; about 4x per two levels | Measured by the verifier, ad hoc script, macOS 27.3 arm64 (Darwin 27.3.0), CPython 3.14.6, one run | Analyzer itself becomes the DoS |
| Fragment Bomb Walk Calls (fixed lab) | 17 calls per walker at 12 levels | `test_fragment_bomb_analysis_stays_linear` (exact count via `sys.setprofile`) | More than $2^{12}$ calls if fragments are re-expanded |
| Lab Execution Speed | 9 tests in 0.39 seconds | `uv run --frozen pytest tests/f24_api_failure_case_studies/test_case_study_graphql_batching_and_circular_fragment_dos_outage.py -v` from `labs/`, `pytest 9.2.0`, CPython 3.14.6, macOS 27.3 arm64 (Darwin 27.3.0), one run | Slow verification prevents automated CI gating |

## Portability

The table below catalogs compatibility across CPython interpreter releases, asynchronous ASGI servers, and GraphQL execution engines, detailing platform-specific differences in token limits and execution models.

| Runtime / Specification | Version Matrix | Tested Status | Behavior and Portability Traps |
| :--- | :--- | :--- | :--- |
| CPython 3.12 | `3.12.13` | Drafter run (8 passed, 0.64s) on the pre-verification lab; not re-run (lab matrix paused 2026-11-11); the contract pins `3.12.16` | Standard runtime; `graphql-core 3.3.2` enforces `max_tokens` identically. |
| CPython 3.13 | `3.13.18` | Drafter run (8 passed, 0.62s) on the pre-verification lab; not re-run | The experimental JIT is a build-time option, off by default (PEP 744), so no JIT effect is assumed; validation behavior identical. |
| CPython 3.14 | `3.14.6` | Verifier run (9 passed, 0.39s) on the current lab; the contract pins `3.14.10` | Workspace default runtime; ruff, mypy, and pyright clean on the lab files. |
| CPython 3.15 | `3.15.0b3` | Drafter run (8 passed, 0.28s with `-p no:hypothesispytest -p no:schemathesis`); not re-run; the contract pins `3.15.2` | Pure-Python AST walkers and `graphql-core` execute deterministically; the drafter disabled the hypothesis and schemathesis pytest plugins to run. |
| CPython 3.15 Free-Threaded | `3.15.0b3+freethreaded` | Not runnable in workspace (drafter report; not re-run) | Drafter reports no `psycopg-binary==3.3.8` wheel for free-threaded Python on macOS aarch64. |
| `graphql-core` | `3.3.2` | Pinned dependency | Python port of GraphQL.js; its `specified_rules` add `@defer`/`@stream` rules beyond the October 2021 edition; `max_tokens` is deprecated in favor of `max_lexical_tokens` with `max_comments` or `max_source_length`, without a warning. |
| `strawberry-graphql` | `0.340.0` | Pinned dependency | Built on `graphql-core`; batching off unless `batching_config` is set; `QueryDepthLimiter`, `MaxTokensLimiter`, and `MaxAliasesLimiter` are opt-in extensions and there is no complexity extension; `relay_max_results` defaults to 100. |
| Uvicorn | `0.54.0` | Pinned dependency | Async ASGI server; vulnerable to event loop starvation if batches use `asyncio.gather`. |
| Hypercorn | `0.18.0` | Pinned dependency | Serves HTTP/2 (`hypercorn/protocol/h2.py`) and HTTP/3 (`h3.py`), so clients can multiplex separate requests instead of batching. |
| Granian | `2.8.7` | Pinned dependency | Rust-based HTTP server; the JSON body is decoded by the application, so application-level AST guards are still required. |
| HTTP/1.1 Wire Protocol | RFC 9112 Section 9.3.2 | Universal | Responses to pipelined requests return in order, so clients use one request at a time per connection or batch arrays to save round trips. |
| HTTP/2 Wire Protocol | RFC 9113 Section 5 | Universal | Stream multiplexing removes the round-trip motive for batch arrays, and each stream is a separate request that rate limiters count; gateways can disable batching. |
| HTTP/3 over QUIC Wire Protocol | RFC 9114 Section 6.1 | Universal | Every request uses its own client-initiated bidirectional QUIC stream, so requests multiplex and a batch array is not needed to save round trips; a batch array is still one request to a rate limiter. |

The Debian Trixie and Alpine musl container legs, and the pinned patch releases `3.12.16`, `3.13.18`, `3.14.10`, `3.15.2`, and `3.15.2t`, were not run for this note (lab matrix paused 2026-11-11); the CPython rows above show the interpreters that were actually used.
The wire-protocol rows rest on the cited RFC sections, which were re-read on 2026-11-28 (RFC 9112 Section 9.3.2 and RFC 9114 Section 6.1 text fetched from rfc-editor.org).

## Worked example

The complete executable lab implementation is located at [implementation](../labs/src/api_labs/f24_api_failure_case_studies/graphql_dos_mitigation.py) and verified by the pytest module at [test](../labs/tests/f24_api_failure_case_studies/test_case_study_graphql_batching_and_circular_fragment_dos_outage.py).

The following code block is a simplified excerpt from `graphql_dos_mitigation.py` demonstrating the memoized AST depth walker and the multiplier-weighted complexity calculator; the batch gateway controller is `GraphQLGateway.execute_batch` in the same file:

```python
# Simplified excerpt (docstrings removed) from api_labs.f24_api_failure_case_studies.graphql_dos_mitigation

def calculate_query_depth(document: DocumentNode) -> int:
    fragments: dict[str, FragmentDefinitionNode] = {
        defn.name.value: defn
        for defn in document.definitions
        if isinstance(defn, FragmentDefinitionNode)
    }
    fragment_depths: dict[str, int] = {}

    def _depth_below(node: Any, visiting: frozenset[str]) -> int:
        if not hasattr(node, "selection_set") or not node.selection_set:
            return 0

        max_depth = 0
        for sel in node.selection_set.selections:
            if isinstance(sel, FieldNode):
                d = 1 + _depth_below(sel, visiting)
            elif isinstance(sel, FragmentSpreadNode):
                name = sel.name.value
                if name in visiting or name not in fragments:
                    continue
                if name not in fragment_depths:
                    fragment_depths[name] = _depth_below(fragments[name], visiting | {name})
                d = fragment_depths[name]
            elif isinstance(sel, InlineFragmentNode):
                d = _depth_below(sel, visiting)
            else:
                continue
            max_depth = max(max_depth, d)
        return max_depth

    return max(
        (
            _depth_below(defn, frozenset())
            for defn in document.definitions
            if isinstance(defn, OperationDefinitionNode)
        ),
        default=0,
    )


def calculate_query_complexity(
    document: DocumentNode,
    config: GraphQLSecurityConfig,
) -> int:
    fragments: dict[str, FragmentDefinitionNode] = {
        defn.name.value: defn
        for defn in document.definitions
        if isinstance(defn, FragmentDefinitionNode)
    }
    fragment_costs: dict[str, int] = {}

    def _extract_multiplier(field_node: FieldNode) -> int:
        if not field_node.arguments:
            return 1
        for arg in field_node.arguments:
            if arg.name.value in config.multiplier_arguments and isinstance(
                arg.value, IntValueNode
            ):
                return max(1, int(arg.value.value))
        return 1

    def _walk_node(node: Any, visiting: frozenset[str]) -> int:
        if not hasattr(node, "selection_set") or not node.selection_set:
            return 0

        total_cost = 0
        for sel in node.selection_set.selections:
            if isinstance(sel, FieldNode):
                base_cost = config.field_costs.get(
                    sel.name.value,
                    config.default_object_cost if sel.selection_set else config.default_scalar_cost,
                )
                multiplier = _extract_multiplier(sel)
                child_cost = _walk_node(sel, visiting)
                total_cost += base_cost + (multiplier * child_cost)
            elif isinstance(sel, FragmentSpreadNode):
                name = sel.name.value
                if name in visiting or name not in fragments:
                    continue
                if name not in fragment_costs:
                    fragment_costs[name] = _walk_node(fragments[name], visiting | {name})
                total_cost += fragment_costs[name]
            elif isinstance(sel, InlineFragmentNode):
                total_cost += _walk_node(sel, visiting)
        return total_cost

    return sum(
        _walk_node(defn, frozenset())
        for defn in document.definitions
        if isinstance(defn, OperationDefinitionNode)
    )
```

The test suite executes all nine verification vectors deterministically without network access.
The following output was captured by the verifier from one run under CPython 3.14.6 on macOS 27.3 arm64 (Darwin 27.3.0); the session header lines (platform, rootdir with a local absolute path, plugin list) are omitted:

```
$ cd labs && uv run --frozen pytest tests/f24_api_failure_case_studies/test_case_study_graphql_batching_and_circular_fragment_dos_outage.py -v
collecting ... collected 9 items

tests/f24_api_failure_case_studies/test_case_study_graphql_batching_and_circular_fragment_dos_outage.py::test_lexer_token_flood_rejection PASSED [ 11%]
tests/f24_api_failure_case_studies/test_case_study_graphql_batching_and_circular_fragment_dos_outage.py::test_circular_fragment_cycle_detection PASSED [ 22%]
tests/f24_api_failure_case_studies/test_case_study_graphql_batching_and_circular_fragment_dos_outage.py::test_exponential_fragment_bomb_complexity_rejection PASSED [ 33%]
tests/f24_api_failure_case_studies/test_case_study_graphql_batching_and_circular_fragment_dos_outage.py::test_fragment_bomb_analysis_stays_linear PASSED [ 44%]
tests/f24_api_failure_case_studies/test_case_study_graphql_batching_and_circular_fragment_dos_outage.py::test_deeply_nested_connection_depth_rejection PASSED [ 55%]
tests/f24_api_failure_case_studies/test_case_study_graphql_batching_and_circular_fragment_dos_outage.py::test_nested_connection_complexity_multiplier_rejection PASSED [ 66%]
tests/f24_api_failure_case_studies/test_case_study_graphql_batching_and_circular_fragment_dos_outage.py::test_batch_size_limit_rejection PASSED [ 77%]
tests/f24_api_failure_case_studies/test_case_study_graphql_batching_and_circular_fragment_dos_outage.py::test_batch_cumulative_complexity_budget_rejection PASSED [ 88%]
tests/f24_api_failure_case_studies/test_case_study_graphql_batching_and_circular_fragment_dos_outage.py::test_end_to_end_asgi_gateway_execution PASSED [100%]

============================== 9 passed in 0.39s ===============================
```

## Pitfalls

> [!warning] Pitfall 1: Assuming GraphQL Spec Validation Prevents Exponential Fragment Expansion
> - Trigger: Relying exclusively on standard GraphQL specification validation (`validate(schema, document)`) without custom complexity or node-count analysis.
> - Symptom: The query passes validation with zero errors and the spec executor merges it cheaply, but any custom AST walker that expands spreads per path (a cost analyzer, a fragment-flattening preprocessor, selection tracing) pegs a CPU core; this note's own draft lab analyzers took 460.8 ms and 633.5 ms on a 791-byte, 20-level bomb and grew about 4x per two levels.
> - Fix: Charge every expanded copy of a fragment, but compute each named fragment's cost once and reuse it so the analysis stays linear; abort with a validation error if the expanded field count exceeds a budget such as 500.

> [!warning] Pitfall 2: Relying on Layer 7 / CDN Rate Limiters for GraphQL Endpoints
> - Trigger: Configuring reverse proxy rate limiters (Cloudflare, NGINX `limit_req_zone`, AWS WAF) solely on HTTP request counts while enabling JSON batch arrays.
> - Symptom: An attacker sends 10 HTTP requests per second, each containing an array of 500 GraphQL operations, executing 5,000 operations per second while remaining completely undetected by WAF thresholds.
> - Fix: Disable HTTP batching entirely (keep Apollo Server's `allowBatchedHttpRequests` at its default `false`, or Strawberry's `StrawberryConfig.batching_config` at its default `None`), prefer HTTP/2 stream multiplexing, or enforce an application gateway batch size limit of at most 5 to 10 operations per HTTP request.

> [!warning] Pitfall 3: Setting Flat Query Depth Limits Without Connection Argument Multipliers
> - Trigger: Restricting selection depth to 5 levels while permitting unconstrained connection arguments like `friends(first: 1000)`.
> - Symptom: A query with depth 4 requests 1,000 friends, each requesting 1,000 comments, generating 1,000,000 resolver executions and saturating backend databases while passing depth validation.
> - Fix: Couple structural depth limiting with argument-weighted complexity analysis, where list arguments (`first`, `limit`) multiply child selection costs and impose strict per-field pagination ceilings (e.g. `first <= 50`).

> [!warning] Pitfall 4: Executing Batch Array Queries Concurrently via `asyncio.gather`
> - Trigger: Unpacking incoming batch query arrays directly into `asyncio.gather(*(execute(op) for op in batch))` on the main event loop.
> - Symptom: High-volume batch requests spawn thousands of concurrent coroutines, driving event loop latency past probe thresholds and causing Kubernetes to terminate healthy API pods.
> - Fix: Process batch operations sequentially or constrain concurrency using an explicit `asyncio.Semaphore(2)`, and validate the cumulative complexity score across all batch operations before executing any query.

> [!warning] Pitfall 5: Neglecting Parser Token Limits on Raw Query Strings
> - Trigger: Passing raw, unconstrained query strings directly to `graphql.parse(source)` without setting any token, comment, or source length limit, all of which default to `None` in graphql-core 3.3.2.
> - Symptom: A 50 KB payload containing thousands of consecutive `# comment` lines or aliases keeps the worker in the pure-Python lexer and parser loop before validation can run; graphql-core's own release notes record CVE-2026-75508, where `max_tokens` did not count skipped comments.
> - Fix: Pass `max_lexical_tokens=1000` with `max_comments` and `max_source_length` to `graphql.parse()` (or the deprecated `max_tokens=1000`, which counts both), keep graphql-core at a release with the overlap rule budget, and enforce an upstream HTTP `Content-Length` ceiling such as 256 KB at the reverse proxy.

## Security and robustness

### Threat Models and OWASP API Security

The attack vectors analyzed in this case study map directly to the OWASP API Security Top 10 (2023):
- API4:2023 - Unrestricted Resource Consumption: GraphQL's client-specified query capability allows malicious or poorly engineered clients to request exponential data graphs and nested relations, monopolizing CPU, memory, and database connection capacity; the risk page lists "Number of operations to perform in a single API client request (e.g. GraphQL batching)" among its vulnerable conditions.
- API8:2023 - Security Misconfiguration: Exposing HTTP batch arrays without concurrency bounds, leaving introspection enabled in production, and omitting lexer token constraints represent critical gateway misconfigurations.

### Introspection Abuse and Schema Scraping

By default, GraphQL engines support schema introspection via `__schema` and `__type` meta-fields.
While invaluable during development, public introspection allows adversaries to reconstruct the entire internal domain graph, discover hidden administrative mutations, map relational entity linkages, and identify unindexed foreign-key relationships suitable for deep connection DoS attacks.
In production environments, introspection must be disabled for unauthenticated users, or restricted to internal developer VPNs.
Furthermore, GraphQL engines often include field suggestion algorithms (e.g., "Did you mean `passwordHash`?") when a client queries a non-existent field.
Adversaries exploit field suggestions to brute-force hidden schema fields even when introspection is disabled; gateways should disable suggestions in production responses (Strawberry 0.340.0: `StrawberryConfig.disable_field_suggestions`, default `False`).

### Defense in Depth Matrix

A production-grade GraphQL deployment enforces defense in depth across four distinct operational boundaries:

1. Edge Reverse Proxy (Envoy / Cloudflare / NGINX):
   - Enforce maximum `Content-Length` (<= 256 KB).
   - Reject HTTP batch arrays if clients support HTTP/2 multiplexing.
   - Restrict HTTP request rates per authenticated client token.

2. Gateway Parser and Validator:
   - Enforce parser token bounding (`max_lexical_tokens <= 1000` with `max_comments`).
   - Execute the 32 `specified_rules` (`validate()`).
   - Traverse AST to reject queries where depth > 5 or complexity > 250.
   - Enforce cumulative batch complexity limits (<= 500).

3. Resolver Execution Layer:
   - Enforce pagination parameter maximums (e.g., `first <= 50`, `last <= 50`).
   - Implement `DataLoader` with per-request caching to batch N+1 SQL queries.
   - Enforce execution timeouts via `asyncio.timeout(3.0)` to abort runaway resolvers.

4. Backend Database and Downstream Services:
   - Configure statement timeouts at the database level (`SET statement_timeout = '2000ms'`).
   - Isolate database connection pools using tenant bulkheads to prevent full exhaustion.

## The principal's view

### The Architectural Fallacy of Dynamic Execution

From a principal engineer's perspective, dynamic GraphQL execution over public networks is an architectural anti-pattern.
The fundamental premise of GraphQL - allowing arbitrary clients to formulate dynamic queries against an arbitrary relational graph - creates an asymmetric cost structure:

$$\text{Client Cost} = O(1)\text{ (Send 1 KB Query String)} \quad \ll \quad \text{Server Cost} = O(b^d)\text{ (Combinatorial Graph Expansion)}$$

Whenever an API protocol provides unbounded asymmetric leverage to unauthenticated clients, application-level defense mechanisms (depth analysis, complexity weighting, rate limiting) become complex, brittle, and expensive to maintain.
Every schema addition requires careful re-tuning of field complexity weights, and edge cases in AST visitor algorithms frequently introduce security bypasses.

### The Structural Solution: Persisted Queries (Trusted Documents)

The definitive architectural remedy for GraphQL gateway vulnerability is Persisted Queries (also known as Trusted Documents or Prepared Operations):

```
+----------------------------------------------------------------------------------------------------+
|                                Persisted Query (Trusted Document) Architecture                     |
|                                                                                                    |
|  Build Phase (CI/CD Pipeline):                                                                     |
|  [Client Source Code] -----> [Extract Queries] -----> [Hash SHA-256] -----> [Manifest Generated]   |
|                                                                                     |              |
|                                                                                     v              |
|                                                                            [Deploy to Gateway/S3]  |
|                                                                                                    |
|  Runtime Execution Phase:                                                                          |
|  [Mobile / Web Client]                                                     [GraphQL Gateway]       |
|  POST /graphql {"documentId": "a1b2c3..."} ------------------------------> [Lookup Manifest DB]   |
|                                                                            Found: Execute AST      |
|  POST /graphql {"query": "query { ... }"} -------------------------------> Not Found: Reject 403  |
+----------------------------------------------------------------------------------------------------+
```

1. Build-Time Extraction: During client application build and CI/CD compilation, a static analysis tool scans client source code, extracts all GraphQL query strings, and assigns each a deterministic cryptographic hash (such as SHA-256).

2. Manifest Registration: The compiled query manifest is deployed directly to the GraphQL gateway or uploaded to an edge key-value store (e.g., Redis, Cloudflare Workers KV, AWS S3).

3. Runtime Enforcement: At runtime, clients transmit only the document identifier; the parameter name is server-specific, since the GraphQL over HTTP Working Draft defines only `query`, `operationName`, `variables`, and `extensions` (as of 2026-11):
```json
{"documentId": "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08", "variables": {}}
```
The gateway retrieves the pre-parsed, pre-validated AST directly from memory.
Arbitrary query strings transmitted in request bodies are rejected immediately with HTTP `403 Forbidden`.

Persisted Queries completely eliminate the attack surface:
- Parser DoS is impossible because the gateway never parses arbitrary strings at runtime.
- Circular fragments and exponential fragment bombs are impossible because all operations are validated during CI/CD.
- Deeply nested connection bombs are eliminated because every permitted query is audited during development.
- Batching attacks are neutralized because operation IDs are priced individually.
- Bandwidth overhead drops significantly because 50 KB query strings are replaced by SHA-256 identifiers of 32 bytes (64 hex characters).

### When to Choose REST or gRPC Instead

If an engineering organization cannot enforce Persisted Queries (e.g., when exposing public, third-party developer APIs), GraphQL's operational complexity often outweighs its benefits.
For public APIs requiring strict performance and multi-tenant isolation, REST with OpenAPI specifications or gRPC over HTTP/2 should be chosen instead.
REST endpoints naturally enforce static execution paths, bounded relational joins, and predictable database query plans that can be cached at the CDN layer with standard HTTP `Cache-Control` headers.

## Interview questions

> [!question] L5: What error does the GraphQL validator return when evaluating this query, and what happens if validation is skipped on cyclic data?
> ```graphql
> query { me { ...FragA } }
> fragment FragA on User { friend { ...FragB } }
> fragment FragB on User { friend { ...FragA } }
> ```
>
> > [!success]- Answer
> > The standard GraphQL validator returns a validation error: `Cannot spread fragment 'FragA' within itself via 'FragB'.`
> > This is enforced by `NoFragmentCyclesRule` (GraphQL Specification Section 5.5.2.2) via depth-first cycle detection.
> > If validation is bypassed or skipped, the executor evaluates field selections recursively.
> > If the underlying runtime data object contains a circular reference (such as `user.friend = user`), execution recurses until the interpreter raises `RecursionError`, which graphql-core 3.3.2 reports as a field error containing `maximum recursion depth exceeded`.
> >
> > Follow-up: Why does an acyclic fragment chain spreading each child fragment twice pass `NoFragmentCyclesRule`?

> [!question] L5: Why does a standard CDN or NGINX rate limiter fail to protect an API gateway against a GraphQL batching attack?
>
> > [!success]- Answer
> > Layer 7 reverse proxies and CDNs count incoming HTTP requests based on TCP connections and HTTP request headers.
> > In a GraphQL batching attack, an attacker submits a single HTTP `POST` request containing a JSON array of 1,000 independent query objects.
> > The proxy observes exactly one HTTP transaction and increments its rate-limiting counter by one.
> > The application gateway unpacks the array and executes all 1,000 operations, amplifying client load by a factor of 1,000 without tripping upstream rate limits.
> >
> > Follow-up: What HTTP status code should a gateway return when rejecting an oversized batch array?

> [!question] L6: Predict the output and behavior: why does this query pass standard validation with 0 errors, and how many field selections does a naive expansion produce versus how many fields does the executor resolve?
> ```graphql
> query { me { ...F1 } }
> fragment F1 on User { ...F2 ...F2 }
> fragment F2 on User { ...F3 ...F3 }
> fragment F3 on User { name email }
> ```
>
> > [!success]- Answer
> > The query passes validation with 0 errors because the fragment spread graph is a Directed Acyclic Graph (DAG) with no cycles (`F1 -> F2 -> F3`).
> > However, `F1` spreads `F2` twice, and each `F2` spreads `F3` twice, resulting in $2 \times 2 = 4$ expansions of `F3`.
> > Because `F3` contains two scalar fields (`name` and `email`), a naive expansion yields $4 \times 2 = 8$ scalar field instances.
> > The spec executor resolves only 2 fields under `me`: `CollectFields` skips a fragment already in `visitedFragments` (Section 6.3.2), so `F2` and `F3` are each collected once.
> > Extending the hierarchy to 20 levels yields $2^{19} \times 2 = 1,048,576$ field selections for a naive walker from a query string under 1 KB, while the executor still resolves 2 fields.
> >
> > Follow-up: How do you design an AST complexity analyzer to detect exponential DAG expansions before execution?

> [!question] L6: Debug this API gateway code: identify two security and stability vulnerabilities in this FastAPI GraphQL handler.
> ```python
> @app.post("/graphql")
> async def graphql_handler(request: Request) -> Response:
>     payload = await request.json()
>     if isinstance(payload, list):
>         results = await asyncio.gather(*(execute_op(item["query"]) for item in payload))
>         return JSONResponse(results)
>     return JSONResponse(await execute_op(payload["query"]))
> ```
>
> > [!success]- Answer
> > The handler contains two severe vulnerabilities: Unbounded Batch Array Processing and Event Loop Starvation.
> > First, the code does not bound the length of `payload` when it is a list, allowing an attacker to submit an array of 5,000 operations and bypass upstream rate limits.
> > Second, `asyncio.gather(*...)` launches all batch operations concurrently on the main event loop without concurrency throttling.
> > If each query performs database queries or CPU-intensive work, thousands of coroutines saturate the event loop, driving latency to seconds and starving other API endpoints.
> >
> > Follow-up: Refactor this handler to enforce maximum batch bounds and sequential execution with cumulative complexity budgeting.

> [!question] L6: Explain how to calculate query complexity with argument multipliers for nested paginated connections.
>
> > [!success]- Answer
> > Query complexity assigns static base costs to fields and uses pagination arguments as multiplicative factors for child selections.
> > A scalar field has a base cost of 1, while a connection object field has a base cost of 2 to 5.
> > When a connection field specifies a slicing argument such as `first: N` or `limit: N`, the multiplier $N$ scales the sum of all nested child field costs.
> > Mathematically, $\text{Cost}(\text{Field}) = \text{BaseCost} + (N \times \sum \text{Cost}(\text{Children}))$.
> > If a client nests three connections each requesting `first: 10`, the innermost fields are multiplied by $10 \times 10 \times 10 = 1,000$, correctly reflecting backend database load.
> >
> > Follow-up: How do you handle default argument values when a client omits the `first` parameter?

> [!question] L7: Design a resilient GraphQL gateway architecture handling 50,000 requests per second that protects downstream microservices from complexity bombs while supporting dynamic mobile apps.
>
> > [!success]- Answer
> > The architecture divides traffic into two distinct trust tiers: Trusted Operations and Dynamic Operations.
> > For known first-party mobile and web applications, the gateway enforces Persisted Queries via SHA-256 document identifiers cached in Redis/DynamoDB, bypassing runtime validation and achieving zero complexity risk.
> > For dynamic third-party traffic, the gateway routes requests through a distributed Envoy proxy cluster that enforces strict `Content-Length` limits (<= 256 KB) and disables HTTP batching.
> > At the application tier, queries pass through a Rust or Go gateway layer that enforces lexer token limits (<= 1,000 tokens), AST depth limits (<= 6), and multiplier-weighted complexity scoring (<= 500 points).
> > Cost calculations are integrated into a distributed Redis leaky-bucket rate limiter that bills clients based on calculated query complexity points rather than raw HTTP request counts.
> > Downstream microservice calls are protected by `DataLoader` instances with bounded concurrency and strict database connection pool bulkheads.
> >
> > Follow-up: How do you roll out new schema fields without breaking pre-calculated complexity budgets for existing mobile clients?

> [!question] L7: What does CVE-2023-26144 exploit, why does a parser token limit not fix it, and what does `graphql-core 3.3.2` do about each cost?
>
> > [!success]- Answer
> > CVE-2023-26144 (GHSA-9pv7-vfvm-6vr7, CVSS 3.1 5.3) affects npm `graphql` `>= 16.3.0, < 16.8.1`: insufficient checks in `OverlappingFieldsCanBeMergedRule.ts` let large queries drive validation into excessive CPU time; 16.8.1 fixed it, and the advisory notes a crash was not proven.
> > It is a validation-phase cost, so a token limit only helps by shrinking the document the rule sees.
> > `graphql-core 3.3.2` meters the overlap rule with `MAX_COMPLEXITY_BUDGET = 500_000` and aborts validation when the budget runs out.
> > Separately, `Parser.advance_lexer` keeps plain integer counters for `max_tokens` (every token, including skipped comments) and `max_lexical_tokens` (comments excluded), and `Lexer.lookahead` enforces `max_tokens` while skipping a run of comments; exceeding a limit raises `GraphQLSyntaxError` after at most limit + 1 tokens.
> >
> > Follow-up: Why does limiting only returned lexical tokens fail to protect against comment-flooding attacks?

> [!question] L7: Contrast how Node.js (single-threaded event loop), Python asyncio (single-threaded with GIL), and Go (goroutine M:N scheduler) degrade under 1,000-operation GraphQL batch attacks.
>
> > [!success]- Answer
> > In Node.js and Python asyncio, the GraphQL execution engine runs on a single thread.
> > Unpacking a 1,000-operation batch via `Promise.all()` or `asyncio.gather()` floods the event loop task queue with thousands of microtasks.
> > Because CPU-intensive AST traversal, validation, and serialization are synchronous, the main thread blocks continuously, causing event loop latency to surge and health checks to time out.
> > In Go, each GraphQL operation in a batch can be dispatched onto an independent goroutine scheduled across an M:N operating system thread pool (`GOMAXPROCS`).
> > While Go avoids single-threaded event loop starvation, unconstrained concurrency shifts the failure mode to memory exhaustion and downstream database connection pool saturation.
> > Therefore, across all runtimes, the gateway must bound batch size and enforce sequential or semaphore-throttled execution.
> >
> > Follow-up: How would you implement worker threadpool offloading for synchronous AST validation in a Python async framework?

## Related

Prerequisites: [[Case-Study-Webhook-Self-DDoS-and-Cloud-Metadata-SSRF-Exploit]]

Next: [[What-Happens-When-a-Client-Calls-Your-FastAPI-Endpoint-End-to-End]]

See also: [[GraphQL]], [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]], [[Case-Study-Connection-Pool-Exhaustion-from-Holding-DB-Sessions-Across-Slow-Outbound-HTTP-Calls]], [[Case-Study-Blocking-Call-Inside-Async-Def-Freezing-the-Entire-Worker-Fleet]], [[Case-Study-HTTP-2-Rapid-Reset-DDoS-CVE-2023-44487]], [[Case-Study-HTTP-Request-Smuggling-and-H2C-H2-Downgrade-Desync]]

- Lab: `labs/tests/f24_api_failure_case_studies/test_case_study_graphql_batching_and_circular_fragment_dos_outage.py`

## Further reading

- GraphQL Specification (October 2021 Edition) formally defines the validation grammar, type system, execution semantics, and Section 5.5.2.2 cycle detection rules.
- GraphQL over HTTP Specification (Current Working Draft) specifies wire transport bindings, JSON media types, and single-request `GET` and `POST` handling; it does not define batching.
- RFC 9110 (HTTP Semantics) defines `400 Bad Request` (Section 15.5.1), `413 Content Too Large` (Section 15.5.14), and `Content-Length` (Section 8.6); `429 Too Many Requests` is defined in RFC 6585 Section 4.
- RFC 9112 (HTTP/1.1) Section 9.3.2 specifies pipelining and in-order responses, the head-of-line constraint that motivates batching on HTTP/1.1.
- CVE-2023-26144 (GHSA-9pv7-vfvm-6vr7) documents the `OverlappingFieldsCanBeMergedRule` validation DoS in graphql-js `>= 16.3.0, < 16.8.1`.
- OWASP API Security Top 10 (2023) classifies Unrestricted Resource Consumption as API4:2023 and Security Misconfiguration as API8:2023.
- GitHub GraphQL API Documentation details the point cost formula, the 5,000 points per hour primary rate limit, the 500,000-node per-call limit, and `first`/`last` bounds.
- Shopify GraphQL Admin API Rate Limits explains the production leaky-bucket rate limiting algorithm and dynamic query cost calculation.
- Apollo Server request and API reference documentation states that HTTP batching is off by default (`allowBatchedHttpRequests: false`) and cannot be combined with incremental delivery.
- graphql-core release notes document the `max_tokens` comment-counting fix, the `max_lexical_tokens`, `max_comments`, and `max_source_length` options, and the overlap rule work budget.
