---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "http://www.melconway.com/Home/Committees_Paper.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://martinfowler.com/articles/microservices.html"
  - "https://martinfowler.com/bliki/BoundedContext.html"
  - "https://martinfowler.com/bliki/EvansClassification.html"
  - "https://www.hyrumslaw.com/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa1-broken-object-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa3-broken-object-property-level-authorization/"
  - "https://www.uber.com/blog/microservice-architecture/"
  - "https://nvd.nist.gov/vuln/detail/CVE-2012-2055"
  - "https://www.rfc-editor.org/rfc/rfc9562.html"
  - "https://ics.uci.edu/~fielding/pubs/dissertation/rest_arch_style.htm"
  - "https://github.blog/news-insights/the-library/public-key-security-vulnerability-and-mitigation/"
  - "https://homakov.blogspot.com/2012/03/how-to.html"
  - "https://martinfowler.com/bliki/ConwaysLaw.html"
  - "https://samnewman.io/patterns/architectural/bff/"
  - "https://docs.postgrest.org/en/stable/explanations/schema_isolation.html"
  - "https://wiki.postgresql.org/wiki/Locale_data_changes"
  - "https://www.domainlanguage.com/wp-content/uploads/2016/05/DDD_Reference_2015-03.pdf"
  - "https://web.archive.org/web/2012id_/http://www.objectmentor.com/resources/articles/stability.pdf"
  - "https://web.archive.org/web/2010id_/http://www.objectmentor.com/resources/articles/Principles_and_Patterns.pdf"
  - "https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/about-code-owners"
  - "https://docs.python.org/3.14/library/datetime.html"
  - "https://docs.python.org/3.14/library/uuid.html"
---

# Conway's Law in API Architecture: Why Exposing Internal Database Tables or Microservice Org Charts as Public APIs Guarantees Breaking Changes

> [!summary] Claim
> Exposing internal database tables or team organizational charts as public API contracts guarantees breaking changes because it directly binds the external consumer interface to internal storage refactoring and corporate reorganizations instead of stable domain capabilities.

Part of [API Governance at Organizational Scale](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: Conway's Law constrains systems to mirror organizational communication structures, causing teams to publish APIs that reflect their immediate internal storage schemas or team reporting lines rather than cohesive domain aggregate boundaries.
- Contract rule: Public APIs must be defined outside-in as Domain-Driven Design (DDD) Aggregate Roots and Published Languages behind an Anti-Corruption Layer (ACL), so internal table normalization or microservice reorganizations change the ACL instead of the external contract.
- Trap: Exposing relational database tables as CRUD endpoints invites mass-assignment vulnerabilities (OWASP API3:2023), leaks relational foreign keys and database constraint errors, and turns every split or normalization of an exposed table into an external breaking change.
- Portability: The accompanying lab passes under CPython `3.14.6` on macOS 27.3 arm64 (other matrix legs not run); the pattern relies solely on standard HTTP semantics (RFC 9110) and machine-readable problem details (RFC 9457).
- When not to use it: A strictly private single-team service with a single tightly coupled web client under continuous co-deployment can temporarily use direct schema binding, but any multi-consumer or public API requires an Anti-Corruption Layer.

## Mental model

```mermaid
flowchart TD
    subgraph Antipatterns["Lethal Antipatterns: Inside-Out Coupling"]
        direction TB
        DB_T["Internal SQL Tables<br/>users, orders, order_items<br/>Auto-increment IDs, version columns"] -->|"Direct CRUD Exposure<br/>Leaking foreign keys & schemas"| API_DB["Table-Backed API<br/>/db/users, /db/orders<br/>Breaks on schema migrations!"]
        TEAM_S["Internal Team Org Charts<br/>Billing Team, Warehouse Team, Inventory Team"] -->|"Siloed Microservice Exposure<br/>Chatty orchestration"| API_ORG["Org-Chart API<br/>/billing-team/..., /warehouse-team/...<br/>Breaks on corporate reorgs!"]
    end

    subgraph Solution["Decoupled Architecture: Domain-Driven Boundary"]
        direction TB
        AGG["Domain Aggregate Root<br/>Order Management Context<br/>Customer-aligned intent"] -->|"Published Language<br/>Strict OpenAPI contract"| PUB_API["Public API Contract<br/>POST /v1/orders<br/>RFC 9457 Problem Details"]
        PUB_API -->|"Domain DTOs<br/>extra='forbid'"| ACL["Anti-Corruption Layer (ACL)<br/>Translates domain intents to internal ops"]
        ACL -->|"Private SQL writes"| INT_DB[("Normalized SQL Storage<br/>users, accounts, ledgers")]
        ACL -->|"Private RPC / Events"| INT_SVC["Internal Microservices Fleet<br/>Supply chain, billing, ledger"]
    end

    API_DB -.->|"Mass Assignment (BOPLA)<br/>Schema drift breaking changes"| CLIENT_FAIL["Broken External Clients"]
    API_ORG -.->|"410 Gone on Team Reorg<br/>High latency & partial failures"| CLIENT_FAIL
    PUB_API ==>|"Stable Contract<br/>Internal migrations absorbed by the ACL"| CLIENT_OK["Resilient External Consumers"]
```

The top half of the diagram illustrates inside-out architectural antipatterns where internal storage schemas or team reporting silos are directly exposed to clients.
When an API exposes database tables directly, every internal schema alteration (such as table partitioning, column normalization, or audit additions) propagates outward as an immediate contract breaking change.
When an API mirrors internal organizational teams, clients must make multiple chatty network calls across organizational silos to complete a single business transaction, and any internal corporate reorg breaks the client's routing endpoints.
The bottom half illustrates the decoupled domain architecture where external consumers interact with a unified Aggregate Root through a Published Language.
The Anti-Corruption Layer (ACL) sits at the trust boundary, translating external domain commands into whatever internal database writes or internal microservice invocations are required, so internal organizational and structural churn is absorbed by the ACL instead of reaching the external contract; a change in what the domain itself means still requires a versioned contract change.

## How it works

### Melvin Conway's Law and Socio-Technical System Dynamics

In April 1968, computer scientist Melvin Conway published his seminal paper "How Do Committees Invent?" in Datamation.
Conway formulated the foundational thesis: "organizations which design systems (in the broad sense used here) are constrained to produce designs which are copies of the communication structures of these organizations."
Conway demonstrated that system architecture is not dictated merely by abstract engineering specifications, but by the social and organizational boundaries of the humans creating the system.
If two teams work in organizational silos separated by reporting structures, budgets, and physical or virtual distance, the software components they build will communicate across an explicit interface that mirrors that exact organizational boundary.

Conway's own argument is quantitative: "the number of possible communication paths in an organization is approximately half the square of the number of people in the organization."
In an organization of $n$ individuals or teams, the exact count of pairwise channels $C$ is:

$$C = \frac{n(n - 1)}{2} \approx \frac{n^2}{2}$$

Conway continues: "Even in a moderately small organization it becomes necessary to restrict communication in order that people can get some 'work' done."
Management therefore restricts communication channels along administrative hierarchies, and software architecture tends to reflect those boundaries unless engineers deliberately apply the Inverse Conway Maneuver.
The term Inverse Conway Maneuver was coined by Jonny LeRoy and Matt Simons in the December 2010 Cutter IT Journal (per Martin Fowler's "Conway's Law" bliki, 2022) and operationalized in Team Topologies (2019); it asserts that organizations must evolve team structures to match the desired software architecture, rather than letting organizational happenstance dictate the software architecture.

When teams design APIs "inside-out", Conway's Law asserts itself destructively in two distinct antipatterns:
1. The Table-Backed Entity API Antipattern (Storage Mirroring).
2. The Org-Chart Mirrored Microservice Fleet Antipattern (Organizational Mirroring).

### Antipattern 1: The Table-Backed Entity API (CRUD over Storage)

The Table-Backed Entity API antipattern occurs when a development team exposes internal relational database tables, document collections, or key-value schemas directly over HTTP.
In HTTP protocol terms, "HTTP does not limit the nature of a resource; it merely defines an interface that might be used to interact with resources" (RFC 9110 Section 3.1), so nothing in the protocol ties a resource to a physical row in a storage engine.
RFC 9110 Section 3.2 defines a representation as "information that is intended to reflect a past, current, or desired state of a given resource, in a format that can be readily communicated via the protocol."
The definition of a resource as "a conceptual mapping to a set of entities" comes from Fielding's REST dissertation (2000, Section 5.2.1.1), not from RFC 9110.
When an engineering team maps SQL table columns 1:1 to JSON fields in HTTP representations, several catastrophic failure modes arise.

First, relational normalization and denormalization cycles leak directly into the public contract.
Relational databases evolve continuously: a single `users` table is split into `users`, `user_credentials`, and `user_profiles` to optimize page cache locality and separate write frequencies.
An address column stored as a text field in `orders` is normalized into an `addresses` table joined through an `order_address_mappings` association table.
In a table-backed API, this internal optimization forces a public contract breaking change: endpoints like `POST /db/order_addresses` appear, existing field structures vanish, and external consumers must rewrite their payload mappings.

Second, internal storage mechanics leak across the boundary.
Internal auto-increment primary keys (`id: 10423`) expose business velocity to competitors, facilitate sequential resource enumeration attacks (BOLA / IDOR, OWASP API1:2023), and make horizontal database partitioning or distributed key generation a public contract change instead of an internal one.
Optimistic locking version counters (`version: 4`), soft-delete flags (`is_deleted: true`), internal database timestamps, and collation markers become visible to consumers.
Hyrum's Law states: "With a sufficient number of users of an API, it does not matter what you promise in the contract: all observable behaviors of your system will be depended on by somebody."
Clients begin filtering on `is_deleted` or relying on specific database auto-increment order, permanently paralyzing the backend team from migrating to a distributed key-value store or changing their soft-delete indexing strategy.

Third, storage-tier constraints leak as raw exceptions.
When a client submits an invalid foreign key reference, a table-backed API surfaces a database constraint violation (such as Python `sqlite3.IntegrityError: FOREIGN KEY constraint failed`, reproduced here with `PRAGMA foreign_keys=ON`, or PostgreSQL `SQLSTATE 23503 foreign_key_violation`).
These errors leak table names, constraint identifiers, and database engine signatures in HTTP 500 responses instead of returning an RFC 9457 `application/problem+json` domain error indicating that a referenced business entity was not found; RFC 9457 Section 5 explicitly warns that problem details risk "leaking information that can be exploited to compromise the system".

Fourth, mass assignment vulnerabilities (OWASP API3:2023 Broken Object Property Level Authorization) become trivial.
Because the HTTP request payload is bound directly to the database model or ORM entity, an attacker can submit undeclared fields such as `{"is_admin": true, "credit_balance_cents": 1000000}`.
When the handler copies the raw request dictionary (or the attacker-controlled keys of it) onto the persistence model, the persistence tier commits the injected fields directly into the database.
The defense is an explicit, domain-governed Data Transfer Object (DTO) that declares only client-writable fields: under the Pydantic v2 default (`extra` defaults to `'ignore'`, pydantic 2.14.3 pydantic/config.py, ConfigDict.extra) undeclared keys are already dropped silently, and `extra = "forbid"` additionally turns them into a loud `extra_forbidden` validation error; neither setting helps if the DTO itself declares a privileged field such as `is_admin`.

### Antipattern 2: The Org-Chart Mirrored Microservice Fleet (Siloed APIs)

The Org-Chart Mirrored API antipattern occurs when an organization publishes APIs that reflect its internal team structure or internal microservice fleet topology.
For example, an enterprise with a "Billing Team", a "Warehouse Team", and an "Inventory Team" deploys three public microservices:
- `POST /org/billing-team/invoices`
- `POST /org/inventory-team/reservations`
- `POST /org/warehouse-team/dispatches`

To accomplish a single business task ("Purchase and Ship Goods"), an external customer must act as a distributed transaction coordinator.
The consumer must invoke the billing endpoint, capture the invoice identifier, invoke the inventory endpoint to lock inventory, and invoke the warehouse endpoint to schedule delivery.
This creates severe systemic failures:

1. Network and latency amplification:
   If an operation requires $k$ sequential round-trips over the public internet, total latency equals $\sum_{i=1}^k (RTT_i + T_{process, i})$.
   If each service has a tail latency percentile $p99 = 200\text{ms}$, the probability that a client experiences at least one $p99$ latency hit across $k$ independent service invocations is:
   
   $$P(\text{tail hit}) = 1 - (1 - 0.01)^k$$
   
   For $k = 4$, $P(\text{tail hit}) \approx 3.94\%$, meaning nearly 4 out of every 100 client workflows hit tail latency.

2. Distributed partial failure and orphaned state:
   If the inventory reservation succeeds but the warehouse dispatch fails with an HTTP `503 Service Unavailable` (RFC 9110 Section 15.6.4), the external client is left holding an orphaned reservation.
   Because external clients lack two-phase commit coordinators or distributed saga orchestration, internal enterprise data stays inconsistent until a timeout, a reconciliation job, or a human compensates for it.

3. Complete contract breakage upon corporate reorganizations:
   Corporate reorganizations occur frequently in engineering organizations.
   When company leadership merges the "Inventory Team" and the "Warehouse Team" into a unified "Supply Chain Organization", internal systems are consolidated.
   The separate inventory reservation endpoint is eliminated in favor of an automated pipeline within fulfillment.
   Because the external API mirrored the defunct team structure, the client's integration breaks with an HTTP `410 Gone` error, which RFC 9110 Section 15.5.11 defines as the target resource being no longer available with the condition "likely to be permanent".

### Decoupling with Domain-Driven Design (DDD) and Anti-Corruption Layers

The permanent cure for Conway's Law antipatterns in API engineering is Domain-Driven Design (DDD) Strategic Design, originally articulated by Eric Evans.
The system is partitioned into Bounded Contexts, each governing an isolated Ubiquitous Language and domain model.

```
+-------------------------------------------------------------------------------+
|                           External Consumer Space                             |
|                                                                               |
|       Client Request: POST /v1/orders { customer_reference, items, ... }      |
+-------------------------------------------------------------------------------+
                                       |
                                       v (Public Contract: Published Language / DTO)
+-------------------------------------------------------------------------------+
|                   Open Host Service / Domain Boundary                         |
|                                                                               |
|   Aggregate Root: Order                                                       |
|   - Enforces business invariants (minimum order value, valid SKUs)            |
|   - Rejects unmapped / privileged fields (extra = "forbid")                   |
|   - Formats errors as RFC 9457 application/problem+json                       |
+-------------------------------------------------------------------------------+
                                       |
                                       v (Domain Commands / Events)
+-------------------------------------------------------------------------------+
|                       Anti-Corruption Layer (ACL)                             |
|                                                                               |
|   Translates domain commands into internal representations:                   |
|   - Maps public order IDs and customer references to internal keys            |
|   - Coordinates internal microservice RPCs (Billing, Inventory, Shipping)     |
|   - Absorbs database schema refactoring and microservice reorganizations      |
+-------------------------------------------------------------------------------+
           |                                                 |
           v                                                 v
+-----------------------+                         +-----------------------------+
| Internal Storage Tier |                         | Internal Microservices Fleet|
| Normalized SQL Tables |                         | Private gRPC / Event Bus    |
+-----------------------+                         +-----------------------------+
```

1. Aggregate Roots as API Resources:
   External APIs must expose Aggregate Roots, never subordinate entities or raw tables.
   An `Order` is an Aggregate Root; `OrderLineItem` and `ShippingAddress` are internal parts of the aggregate.
   Clients interact exclusively with `/v1/orders`.
   Subordinate entities cannot be manipulated via independent root endpoints like `/db/order_line_items` because doing so bypasses the Aggregate Root's consistency boundaries and invariant validations.

2. Published Language and Open Host Service (OHS):
   The public API contract is an Open Host Service exposing a Published Language (typically defined via an OpenAPI 3.1 specification).
   The Published Language is designed outside-in, centered entirely around consumer workflows and domain intent rather than backend database ergonomics.

3. Anti-Corruption Layer (ACL):
   The Anti-Corruption Layer is an explicit architectural boundary placed between the public domain interface and internal subsystems.
   The ACL performs bidirectional translation:
   - Inbound translation: Translates incoming public DTOs into domain value objects and internal database entity structures.
   - Outbound translation: Translates internal database rows or heterogeneous microservice responses into clean, stable public domain representations.
   When internal engineering teams normalize tables, migrate from PostgreSQL to DynamoDB, split monolithic tables into micro-tables, or merge internal microservice teams, only the ACL is updated.
   The external Published Language stays unchanged for those internal changes; the trade-off is that the ACL is real code with its own translation bugs, latency, and ownership cost, and it cannot hide a change in the business meaning of the domain itself.
   Terminology caveat: in Evans's DDD Reference (2015) the Anticorruption Layer is built by the downstream client ("As a downstream client, create an isolating layer to provide your system with functionality of the upstream system in terms of your own domain model"), while a provider integrated with many consumers defines an Open-host Service ("Define a protocol that gives access to your subsystem as a set of services"), usually combined with a Published Language.
   The lab class `OrderAntiCorruptionLayer` is the provider-side translation layer behind the Open Host Service; it applies the same translation technique at the provider's own edge, so this note uses the name loosely, and each consumer should still build its own anticorruption layer against the published contract.

4. Backend for Frontend (BFF) and API Facades:
   For complex multi-client estates, the Backend for Frontend pattern (described by Sam Newman in 2015, who credits the name to Phil Calcado and its use at SoundCloud and REA) introduces client-specific orchestration layers.
   A Mobile BFF and a Public Partner API each maintain their own ACL, aggregating downstream domain services into unified, coarse-grained resources tailored to client constraints.

### Ownership: context-map relationships and who answers for the contract

Evans's context-map patterns (DDD Reference, 2015) name the team relationship behind every interface, and each one predicts how an API will change:

| Relationship | Evans's rule | What it means for an API |
| :--- | :--- | :--- |
| Customer/Supplier Development | "downstream priorities factor into upstream planning"; "Jointly developed automated acceptance tests ... will free the upstream team to make changes without fear of side effects downstream" | A bounded set of known consumers; consumer-driven contract tests replace a change-request queue. |
| Conformist | "slavishly adhering to the model of the upstream team" | Every consumer of a table-backed API is forced into this role toward the storage model, so storage refactors become the consumer's problem. |
| Shared Kernel | "a very intimate interdependency, which can leverage design work or undermine it" | A shared schema or shared client library; both teams must coordinate every change, which is the opposite of an independent contract. |
| Open-host Service plus Published Language | "Define a protocol that gives access to your subsystem as a set of services"; "Use a well-documented shared language" | The right shape for a public API with many unknown consumers; the owning team changes the protocol additively and absorbs the rest behind it. |
| Big Ball of Mud | "Draw a boundary around the entire mess and designate it a big ball of mud" | A context with no model boundaries; Evans warns to "be alert to the tendency for such systems to sprawl into other contexts". |

Evans also states the socio-technical premise directly: "Well-defined context boundaries only emerge as a result of intellectual choices and social forces."
A boundary nobody owns, or that several teams edit, decays into the last row of the table.

Ownership is operational as well as architectural.
One team should answer for each published contract file: it triages breaking-change reviews, publishes deprecations, and carries the pager for the contract's behavior.
GitHub's `CODEOWNERS` file is the common mechanism for this on the spec file (as of 2026-11, GitHub docs): "Code owners are automatically requested for review when someone opens a pull request that modifies code that they own", and with the branch-protection option "Require review from Code Owners" an approval from any one listed owner satisfies the rule.
The trade-off is that `CODEOWNERS` entries name teams, so they inherit the org chart: after a reorganization a stale team handle either blocks every pull request on a team that no longer exists or silently routes review to the wrong people.
Name owners by stable capability (for example the Order Management team alias) and treat the owner list as part of the reorganization checklist, which is the Inverse Conway Maneuver applied to the review path.
The lab proves only the translation boundary (the ACL and the Published Language); team relationships and review routing are organizational facts it cannot execute.

## Numbers and limits

The following table provides verified operational parameters, architectural coupling metrics, and quantitative boundaries governing socio-technical API design.

| Parameter / Metric | Measured / Standard Value | Specification / Source | Architectural Implication |
| :--- | :--- | :--- | :--- |
| Communication Paths ($C$) | $C = \frac{n(n-1)}{2}$ | Melvin Conway (Datamation, April 1968): "approximately half the square of the number of people" | For $n = 50$ engineers, $C = 1,225$; forces hierarchical silos that mirror into code. |
| API Instability ($I$) | $I = \frac{C_e}{C_a + C_e}$, range $[0, 1]$ | Robert C. Martin, "Stability" (C++ Report, 1997): defines $C_a$ as classes outside the package that depend on it and $C_e$ as classes inside it that depend on outside classes; the article gives no numeric threshold and calls a metric "merely a measurement against an arbitrary standard" | A public API has many afferent dependents ($C_a$), so it should be stable ($I$ near 0) and depend only on abstractions. |
| Exposed Table Schema | $A \approx 0$, $I \approx 0$ | Martin, "Stability" (C++ Report Engineering Notebook, PDF created 1997-03, read 2026-11-28): the (0,0) region is "highly stable and concrete", and "An example would be a database schema. Database Schemas are notoriously volatile and are highly depended upon"; the later "Design Principles and Design Patterns" (2000) calls the point "the zone of pain" | An exposed table is concrete yet depended on by every client, so each migration is painful and breaks them. |
| Tail Latency Amplification | $P = 1 - (1 - p)^k$ | Probability Theory | A client coordinating $k = 5$ independent microservice calls, each with a $1\%$ chance of exceeding its p99, sees $1 - 0.99^5 = 4.90\%$ of workflows hit at least one tail. |
| RFC 9457 Content-Type | `application/problem+json` | RFC 9457 Section 3 | Standard media type for domain error responses, eliminating leaked SQL tracebacks. |
| Mass Assignment Vulnerability | OWASP API3:2023 (BOPLA) | OWASP Foundation (2023) | Table-backed APIs bind unvalidated JSON directly to ORM models, permitting privilege escalation. |
| BOLA / IDOR Risk | OWASP API1:2023 | OWASP Foundation (2023): "Prefer the use of random and unpredictable values as GUIDs for records' IDs." | Sequential table IDs enable trivial resource enumeration; opaque IDs are defense in depth, never a substitute for the per-record authorization check. |
| UUIDv7 timestamp | 48-bit Unix milliseconds in the most significant bits | RFC 9562 Section 5.7 | Time-ordered keys index well but disclose creation time to anyone holding the ID. |
| Lab test run | 7 passed in `0.33s` | Measured once: `uv run --frozen pytest tests/f22_api_governance_at_organizational_scale/test_socio_technical_api_ownership_conways_law_and_domain_boundary_antipatterns.py -v`, CPython 3.14.6, macOS 27.3 arm64 (Darwin 27.3.0) | Single wall-clock sample including pytest startup; shows the ACL and routers run in-process with no sockets, not a benchmark. |

Equations are cited from primary literature; the lab number is one run on the machine stated `(as of 2026-11)`.

## Portability

The portability matrix below details the execution status of the socio-technical API ownership lab across runtime interpreters, ASGI servers, and HTTP protocol revisions.

| Environment / Protocol | Version / Specification | Execution Status | Portability & Compatibility Notes |
| :--- | :--- | :--- | :--- |
| CPython 3.14 (workspace default) | `3.14.6` macOS 27.3 arm64 | PROVEN (7/7 passing, one run) | Workspace interpreter (`labs/.python-version` = `3.14`) with fastapi 0.162.0, pydantic 2.14.3, pydantic-core 2.50.4, starlette 1.10.0, httpx 0.28.1. |
| CPython 3.12 | `3.12.16` | Not run (lab matrix paused by the user, 2026-11-11); declared support only | `labs/pyproject.toml` has `requires-python = ">=3.12,<3.16"`; the lab uses `datetime.UTC`, which the CPython docs mark "Added in version 3.11"; fastapi 0.162.0, pydantic 2.14.3, and starlette 1.10.0 list 3.12 in their package metadata classifiers. |
| CPython 3.13 | `3.13.18` | Not run (matrix paused); declared support only | The same three packages list 3.13 in their classifiers. |
| CPython 3.14 point release | `3.14.10` | Not run (matrix paused); only `3.14.6` was run | Same minor series as the run above; the three packages list 3.14 in their classifiers. |
| CPython 3.15 | `3.15.2` | Not run (matrix paused); partial declared support | pydantic 2.14.3 and starlette 1.10.0 list 3.15 in their classifiers; fastapi 0.162.0 lists 3.10 to 3.14 only, so 3.15 is not declared for it. The workspace pin stops at `<3.16`. |
| CPython 3.15t free-threaded | `3.15.2t` | Not run; only `3.15.0b3+freethreaded` is installed here | No claim is made. The lab's dict-backed storage and `next_*_id` counters are unsynchronized by design (a teaching simulation), so a production port would need locks; the tests issue requests sequentially. |
| Uvicorn | `0.54.0` (installed) | NOT EXERCISED | The tests use `httpx.ASGITransport`, which calls the ASGI app in-process; no server, socket, or lifespan is involved. |
| Hypercorn | `0.18.0` (installed) | NOT EXERCISED | Same in-process transport; the app uses only ASGI 3.0 HTTP scope, so no server-specific behavior is relied on. |
| Granian | `2.8.7` (installed) | NOT EXERCISED | Same in-process transport. |
| HTTP/1.1, HTTP/2, HTTP/3 | RFC 9112, RFC 9113, RFC 9114 | NOT EXERCISED | The lab never touches the wire; status codes and media types are version-independent semantics (RFC 9110). |
| HTTP semantics | RFC 9110 / RFC 9457 | PROVEN in-process | Returns `201 Created`, `410 Gone`, `422 Unprocessable Content` (RFC 9110 Section 15.5.21), and `404 Not Found` with `Content-Type: application/problem+json`. |

Per the user instruction of 2026-11-11, lab checks across the multi-version matrix are paused; only CPython `3.14.6` was run.

## Worked example

The executable lab implementation is located at [implementation](../labs/src/api_labs/f22_api_governance_at_organizational_scale/socio_technical_api_ownership.py) and its test suite is located at [test](../labs/tests/f22_api_governance_at_organizational_scale/test_socio_technical_api_ownership_conways_law_and_domain_boundary_antipatterns.py).
Below is a simplified excerpt of the core implementation showing the strict Pydantic v2 domain models and the Anti-Corruption Layer (ACL); the domain router, the two antipattern routers, and `build_application` are in the lab file:

```python
# Simplified excerpt from labs/src/api_labs/f22_api_governance_at_organizational_scale/socio_technical_api_ownership.py

from __future__ import annotations

import datetime
from typing import Any
import uuid

from fastapi import APIRouter, FastAPI, Request, Response, status
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field


class ProblemDetails(BaseModel):
    """RFC 9457 standard problem details payload."""

    model_config = ConfigDict(extra="forbid")

    type: str = "about:blank"
    title: str
    status: int
    detail: str
    instance: str | None = None


class OrderItemDTO(BaseModel):
    """Domain representation of an order item in Published Language."""

    model_config = ConfigDict(extra="forbid")

    sku: str = Field(min_length=3, max_length=64)
    quantity: int = Field(gt=0, le=1000)
    unit_price_cents: int = Field(gt=0)


class PlaceOrderCommand(BaseModel):
    """Consumer intent to place an order, decoupled from internal storage schemas."""

    model_config = ConfigDict(extra="forbid")

    customer_reference: str = Field(min_length=3, max_length=128)
    items: list[OrderItemDTO] = Field(min_length=1)
    shipping_address: str = Field(min_length=5, max_length=256)


class OrderResourceResponse(BaseModel):
    """Public domain representation returned to clients."""

    model_config = ConfigDict(extra="forbid")

    order_id: str
    customer_reference: str
    status: str
    total_amount_cents: int
    items_count: int
    placed_at: str


class OrderAntiCorruptionLayer:
    """Anti-Corruption Layer (ACL).

    Isolates external consumers from internal database schema migrations,
    relational table restructuring, and microservice fleet reorganizations.
    """

    def __init__(self, storage: Any, fleet: Any) -> None:
        self.storage = storage
        self.fleet = fleet
        # Mapping of public order IDs to internal relational IDs
        self.public_order_map: dict[str, dict[str, Any]] = {}
        # Mapping of public customer references to internal surrogate user keys
        self.customer_key_map: dict[str, int] = {}

    def _resolve_internal_user_id(self, customer_reference: str) -> int:
        """Translates a public customer reference into an internal surrogate key."""
        internal_user_id = self.customer_key_map.get(customer_reference)
        if internal_user_id is None:
            user = self.storage.insert_user(
                username=customer_reference,
                email=f"{customer_reference}@example.com",
                credential_hash="internal_vault_ref",
            )
            internal_user_id = user.id
            self.customer_key_map[customer_reference] = internal_user_id
        return internal_user_id

    def place_order(self, command: PlaceOrderCommand) -> OrderResourceResponse:
        total_cents = sum(item.quantity * item.unit_price_cents for item in command.items)
        public_order_id = f"ord_{uuid.uuid4().hex[:12]}"

        # Step 1: Map the public customer reference to an internal key (never exposed)
        internal_user_id = self._resolve_internal_user_id(command.customer_reference)

        # Step 2: Internal relational storage write (internal schema remains hidden)
        internal_order = self.storage.insert_order(
            user_id=internal_user_id,
            total_amount_cents=total_cents,
            status_code="CONFIRMED",
        )

        # Step 3: Coordinate downstream systems (billing & supply chain) internally
        invoice_id = f"inv_{uuid.uuid4().hex[:8]}"
        self.fleet.billing_invoices[invoice_id] = {
            "invoice_id": invoice_id,
            "customer_id": command.customer_reference,
            "amount_cents": total_cents,
            "status": "BILLED",
        }

        # Step 4: Construct stable public domain response (Published Language)
        placed_at = datetime.datetime.now(datetime.UTC).isoformat()
        response = OrderResourceResponse(
            order_id=public_order_id,
            customer_reference=command.customer_reference,
            status="CONFIRMED",
            total_amount_cents=total_cents,
            items_count=len(command.items),
            placed_at=placed_at,
        )

        self.public_order_map[public_order_id] = {
            "response": response,
            "internal_order_id": internal_order.id,
            "invoice_id": invoice_id,
        }
        return response

    def get_order(self, public_order_id: str) -> OrderResourceResponse | None:
        record = self.public_order_map.get(public_order_id)
        if record is None:
            return None
        return record["response"]
```

Below is the test run captured once on CPython `3.14.6`, macOS 27.3 arm64, from `labs/` (`<labs>` replaces the absolute workspace path):

```text
$ uv run --frozen pytest tests/f22_api_governance_at_organizational_scale/test_socio_technical_api_ownership_conways_law_and_domain_boundary_antipatterns.py -v
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- <labs>/.venv/bin/python
cachedir: .pytest_cache
hypothesis profile 'default'
rootdir: <labs>
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 7 items

tests/f22_api_governance_at_organizational_scale/test_socio_technical_api_ownership_conways_law_and_domain_boundary_antipatterns.py::test_table_backed_api_leaks_storage_internals_and_mass_assignment PASSED [ 14%]
tests/f22_api_governance_at_organizational_scale/test_socio_technical_api_ownership_conways_law_and_domain_boundary_antipatterns.py::test_table_backed_api_leaks_database_integrity_errors PASSED [ 28%]
tests/f22_api_governance_at_organizational_scale/test_socio_technical_api_ownership_conways_law_and_domain_boundary_antipatterns.py::test_org_chart_mirrored_api_breaks_on_reorganization PASSED [ 42%]
tests/f22_api_governance_at_organizational_scale/test_socio_technical_api_ownership_conways_law_and_domain_boundary_antipatterns.py::test_domain_driven_api_rejects_mass_assignment PASSED [ 57%]
tests/f22_api_governance_at_organizational_scale/test_socio_technical_api_ownership_conways_law_and_domain_boundary_antipatterns.py::test_domain_driven_api_insulates_from_storage_and_org_changes PASSED [ 71%]
tests/f22_api_governance_at_organizational_scale/test_socio_technical_api_ownership_conways_law_and_domain_boundary_antipatterns.py::test_domain_driven_api_rfc_9457_problem_details_on_missing_resource PASSED [ 85%]
tests/f22_api_governance_at_organizational_scale/test_socio_technical_api_ownership_conways_law_and_domain_boundary_antipatterns.py::test_acl_maps_each_customer_to_its_own_internal_key_and_hides_it PASSED [100%]

============================== 7 passed in 0.33s ===============================
```

## Pitfalls

> [!warning] The Entity-CRUD Auto-Generation Pitfall
> Trigger: Using schema-reflecting API generators (such as PostgREST, PostGraphile, or Hasura) to generate public HTTP or GraphQL endpoints directly from the tables of a PostgreSQL schema without an explicit Anti-Corruption Layer.
> Symptom: Every column rename, table split, or dropped column is immediately a breaking change for production clients, because the generated contract is the table definition.
> Fix: Follow the generators' own guidance: the PostgREST documentation recommends not exposing tables on the API schema and says to "expose views and functions which insulate the internal details from the outside world"; that dedicated API schema of views and functions is a database-resident ACL, and a hand-crafted OpenAPI or GraphQL schema backed by explicit domain DTOs is the application-tier equivalent.

> [!warning] The GitHub Mass Assignment Privilege Escalation (CVE-2012-2055)
> Trigger: GitHub's public-key update form passed the whole `params[:public_key]` hash to `update_attributes` on the `PublicKey` ActiveRecord model (Homakov's write-up quotes `@key.update_attributes(params[:public_key])`), with no attribute whitelist; NVD describes CVE-2012-2055 as allowing attackers "to set the public_key[user_id] value via a modified URL for the public-key update form".
> Symptom: On 2012-03-04 Egor Homakov added a `public_key[user_id]` field set to the `rails` account's user id (`4223`, per his post) to that form, attached his own SSH key to the `rails` account, and pushed a commit to `rails/rails`; GitHub's post-mortem names the root cause as "a failure to properly check incoming form parameters, a problem known as the mass-assignment vulnerability".
> Fix: Enforce strict input DTO contracts with Pydantic v2 `model_config = ConfigDict(extra="forbid")` or explicit model parameter filtering; never bind unvalidated request dictionaries directly into persistence model constructors.

> [!warning] The Microservice Sprawl and Org-Chart Outage (Uber DOMA Case Study)
> Trigger: Uber grew from "(circa 2012-2013) primarily two monolithic services" to "around 2,200 critical microservices", each owned by different individuals and teams (Adam Gluck, "Introducing Domain-Oriented Microservice Architecture", Uber Engineering, 2020-07-23).
> Symptom: Fine-grained ownership made the dependency graph itself the obstacle: during one investigation "engineers had to work through around 50 services across 12 different teams in order to investigate the root cause", and building a simple feature meant working across multiple services owned by different teams.
> Fix: Domain-Oriented Microservice Architecture (DOMA) classified "2200 microservices into 70 domains", grouped domains into layers, and gave each domain a gateway, "a single point of entry into the collection"; the trade-off is that domain and gateway boundaries are themselves an organizational design that must be governed.

> [!warning] The Leaking Database Collation and Sorting Trap
> Trigger: Exposing database sort orders directly in API queries without explicit domain pagination contracts (e.g. `GET /users?sort=name`).
> Symptom: Moving the database from SQLite (default `BINARY` collation) to PostgreSQL (locale collation) or upgrading the operating system's collation library alters character sort orders, breaking client snapshot tests and causing client sync algorithms to skip items; the PostgreSQL wiki documents that glibc 2.28 (released 2018-08-01) shipped "a major update to the locale data" after which persisted index data "may become inconsistent with the expected sort order".
> Fix: Require explicit cursor-based pagination with deterministic multi-column tie-breakers (e.g. `(created_at, id)`) and document the exact Unicode sorting collation in the API specification.

## Security and robustness

### Broken Object Property Level Authorization (BOPLA / Mass Assignment)

Table-backed APIs represent the primary root cause of OWASP API3:2023 (Broken Object Property Level Authorization).
When an API mirrors a database table, fields intended exclusively for internal system auditing or privileged role assignment exist in the same memory structure as public user-editable fields.
For example, an internal `accounts` table contains `id`, `email`, `hashed_password`, `role`, `is_verified`, and `credit_balance`.
A naive update endpoint:

```python
@router.patch("/accounts/{id}")
async def update_account(id: int, payload: dict[str, Any]):
    account = db.get(id)
    for key, value in payload.items():
        setattr(account, key, value)
    db.commit()
```

allows any authenticated caller to escalate privileges by transmitting `{"role": "superuser", "credit_balance": 999999}`.
Defense in depth requires decoupling:
1. Strict DTO whitelisting: Use separate Pydantic models for `AccountCreateRequest`, `AccountUpdateRequest`, and `AccountPublicResponse`.
2. Forbid unknown properties: Setting `extra = "forbid"` on Pydantic `ConfigDict` makes validation fail with error type `extra_forbidden`, and FastAPI's default handler returns HTTP `422 Unprocessable Content` with the errors under `detail` (fastapi 0.162.0 fastapi/exception_handlers.py, request_validation_exception_handler); the default `'ignore'` already drops unknown keys silently, so `forbid` buys loud client feedback, not the protection itself.
3. Immutability of identity: System-managed fields (`id`, `created_at`, `tenant_id`, `role`) must never be present on consumer-facing mutation DTOs.

### Broken Object Level Authorization (BOLA / IDOR) and Key Exposure

Directly exposing auto-increment relational IDs (`/api/orders/10423`) creates acute vulnerability to OWASP API1:2023 (Broken Object Level Authorization).
Attackers easily predict and iterate through sequential integer keys, exfiltrating adjacent tenant records if authorization checks fail on a single endpoint.
Furthermore, sequential keys expose internal business intelligence: an adversary placing one order per day can calculate the exact daily order volume of an enterprise by observing primary key deltas.
Defense in depth mandates:
- Generate random UUIDv4 (CPython `uuid.uuid4()` reads `os.urandom(16)`) or time-ordered UUIDv7 (CPython 3.14 adds `uuid.uuid7()`) identifiers for public resource references; UUIDv7 places a 48-bit Unix millisecond timestamp in its most significant bits (RFC 9562 Section 5.7), so it discloses creation time.
- Treat opaque IDs as defense in depth only: RFC 9562 Section 8 says UUIDs "MUST NOT be used as security capabilities", and OWASP API1:2023 still requires a per-record authorization check on every access.
- Maintain internal integer surrogate keys strictly within the database boundary if needed for index compression, translating between public UUIDs and internal integers within the Anti-Corruption Layer.
- Enforce tenant-scoped database query filters (e.g. `WHERE id = :order_id AND tenant_id = :authenticated_tenant_id`) at the repository tier.

### Defensive Error Handling and Constraint Encapsulation

Exposing internal storage engines causes raw database errors to leak across the wire when unique constraints, foreign keys, or check constraints are violated.
An unhandled `IntegrityError` in Python or `SQLException` in Java yields an HTTP `500 Internal Server Error`, and when debug tracebacks or exception messages are echoed to the client (as the lab's `/db/orders` endpoint does) the body discloses:
- Database vendor and driver, through exception class names and message formats (e.g. `psycopg.errors.ForeignKeyViolation`, SQLite's `FOREIGN KEY constraint failed`).
- Table names, column names, and constraint identifiers (e.g. `violates foreign key constraint "fk_orders_customer_id"`).
- Internal file paths and ORM query structures.

An attacker leverages this information to craft targeted SQL injection attacks or probe schema boundaries.
To maintain robustness:
- Catch all persistence-layer exceptions within repository implementations or the Anti-Corruption Layer.
- Translate low-level constraint failures into high-level RFC 9457 Problem Details (`application/problem+json`).
- If a referenced customer identifier does not exist, return an HTTP `422 Unprocessable Content` or `404 Not Found` with a sanitized message: `"The referenced customer could not be resolved."`

## The principal's view

At the staff and principal engineering level, API architecture is fundamentally an exercise in socio-technical systems governance.
The code implementing an endpoint is trivial; the long-term organizational contract represented by that endpoint is permanent.
Once an API is published to external partners or distributed client fleets, every exposed field becomes an immutable commitment that outlives the team that wrote it.

A distinguished engineer recognizes that organizational charts are ephemeral:
- Business units merge, rebrand, and split on timescales far shorter than the life of a partner integration.
- Storage technologies shift from monolithic relational databases to distributed key-value stores, cloud native document stores, or event streams.
- Microservices proliferate, consolidate, and get rewritten in new languages.

If public API endpoints mirror either database tables (`/db/order_items`) or team organizational hierarchies (`/billing-dept/invoices`), the enterprise enters a state of architectural gridlock.
Every internal refactor or organizational realignment triggers breaking changes across hundreds of third-party integrations, paralyzing engineering velocity.

The strategic mandate for principal engineers consists of four non-negotiable architectural policies:

1. Mandate Outside-In Contract Design:
   APIs must be designed from the consumer's mental model and business workflows downward, never from the database schema upward.
   Prohibit automated tools that generate public APIs directly from SQL DDL.

2. Enforce the Anti-Corruption Layer (ACL) as a Hard Tier:
   Every domain service exposing public capabilities must maintain an explicit translation boundary.
   No internal database row, ORM entity, or internal RPC proto may be returned across the public edge.
   The public DTO is an immutable Published Language; the internal storage schema is an ephemeral implementation detail.

3. Establish Domain-Oriented Service Boundaries (DOMA):
   Group internal microservices into coarse Bounded Contexts.
   Never expose fine-grained microservices directly to public clients.
   Force external traffic through Domain Gateways or Backend-for-Frontend (BFF) layers that aggregate internal calls and manage distributed failure modes.

4. Decouple Identity from Storage:
   All public resources must be addressed via opaque, globally unique identifiers (UUIDv4 or UUIDv7).
   Auto-increment integer primary keys must be strictly forbidden from appearing in external URLs or JSON payloads.

## Interview questions

> [!question] L5: What is Conway's Law, and how does it manifest as an antipattern in public REST API design?
>
> > [!success]- Answer
> > Conway's Law states that organizations produce software designs that copy their internal communication structures.
> > In public REST API design, this manifests as an antipattern when APIs directly expose internal database tables or team organizational hierarchies.
> > When endpoints mirror database schemas, internal table refactorings immediately break external API clients.
> > When endpoints mirror team reporting lines, external clients must make multiple chatty calls across internal silos to execute a single business task.
> >
> > Follow-up: How do you design an API boundary to prevent internal team reorganizations from impacting external consumers?

> [!question] L5: Why is exposing database auto-increment integer IDs in public APIs considered a security and architectural defect?
>
> > [!success]- Answer
> > Exposing sequential integer IDs facilitates Broken Object Level Authorization (BOLA / IDOR) attacks by allowing adversaries to enumerate resources sequentially.
> > It also leaks sensitive business intelligence, such as daily order volume or total user count, through predictable identifier deltas.
> > Architecturally, sequential IDs bind the system to a single centralized database sequence generator, inhibiting database sharding, replication, and distributed UUID generation.
> > Public APIs should instead expose opaque UUIDv4 or UUIDv7 strings.
> >
> > Follow-up: What is the operational performance impact of using UUIDv4 as primary keys in B-Tree indexed database tables, and how does UUIDv7 mitigate it?

> [!question] L6: Predict the output: What happens when an external client sends an undeclared field `{"is_vip": true}` to a Pydantic v2 endpoint configured with `extra = "forbid"` versus an unconfigured FastAPI endpoint?
>
> > [!success]- Answer
> > When configured with `model_config = ConfigDict(extra="forbid")`, body validation fails and FastAPI raises `RequestValidationError`.
> > FastAPI's default handler returns HTTP `422 Unprocessable Content` with `{"detail": [...]}` (fastapi 0.162.0 fastapi/exception_handlers.py, request_validation_exception_handler), containing an error with `"type": "extra_forbidden"`, `"loc": ["body", "is_vip"]`, and `"msg": "Extra inputs are not permitted"` (checked with pydantic 2.14.3; the lab test asserts the `loc` and type for `is_admin`).
> > On an unconfigured endpoint (where `extra` defaults to `"ignore"`), Pydantic silently strips the field from the parsed model.
> > However, if the endpoint directly unpacks unvalidated request dictionaries into an ORM entity, the field causes a mass assignment vulnerability or a runtime database exception.
> >
> > Follow-up: How does an Anti-Corruption Layer leverage `extra = "forbid"` to enforce strict consumer-driven contracts?

> [!question] L6: Debug this API: an e-commerce platform exposes `/api/v1/billing/invoices`, `/api/v1/inventory/items/{id}/reserve`, and `/api/v1/shipping/parcels`, causing orders to be billed but never shipped due to network disconnects.
>
> > [!success]- Answer
> > The root cause is the Org-Chart Mirrored API antipattern, which forces external clients to coordinate a distributed transaction across three independent microservices over the public internet.
> > When the shipping service fails or experiences network timeouts after billing succeeds, the client lacks distributed rollback capabilities, leaving the system in an inconsistent state.
> > The architectural fix is to introduce a Domain-Driven Aggregate Root endpoint, such as `POST /v1/orders`.
> > The client makes a single request (made safe to retry with an idempotency key) to the Order Domain, while an internal orchestrator or saga behind an Anti-Corruption Layer handles billing, reservation, and shipping, including compensation when a step fails; the cross-service work is still not atomic, but the coordination moves to the side that can see and repair it.
> >
> > Follow-up: In an internal asynchronous architecture, would you use orchestration or choreography for the order fulfillment saga, and why?

> [!question] L6: What is an Anti-Corruption Layer (ACL), and how does it differ from a simple API Gateway routing rule?
>
> > [!success]- Answer
> > An API Gateway routing rule merely rewrites URLs and forwards HTTP traffic directly to an upstream service without semantic translation.
> > An Anti-Corruption Layer (ACL) is a Domain-Driven Design pattern that actively translates between two distinct domain models or bounded contexts.
> > The ACL transforms incoming public Published Language representations into internal domain commands or persistence entities.
> > It translates low-level database constraints and heterogeneous internal microservice responses into unified, stable public DTOs and RFC 9457 error contracts.
> > The ACL keeps internal refactorings and protocol changes out of the public interface, at the cost of owning and testing that translation code.
> >
> > Follow-up: Where should the Anti-Corruption Layer be deployed in a high-throughput microservices topology to minimize latency?

> [!question] L7: How does the Inverse Conway Maneuver inform organizational team topology when migrating a legacy monolithic database to a modern API-first platform?
>
> > [!success]- Answer
> > The Inverse Conway Maneuver aligns team structures with the desired target architecture before or during system implementation.
> > In a monolithic migration, teams are historically structured around technical layers (a DBA team, a backend team, and a frontend team), which perpetuates a table-backed architecture.
> > Applying the maneuver reorganizes engineers into cross-functional, stream-aligned teams organized strictly around business capabilities and bounded contexts (e.g. Identity, Checkout, Fulfillment).
> > Each stream-aligned team owns its domain model, persistence storage, and public API contracts end-to-end.
> > Enabling teams and platform teams support these stream-aligned teams by providing automated contract governance and golden-path scaffolding without imposing cross-team communication bottlenecks.
> >
> > Follow-up: How do you prevent stream-aligned teams from creating duplicative internal services when business domains partially overlap?

> [!question] L7: Formulate the mathematical relationship between the number of upstream microservices invoked by a mobile client API facade, individual service availability, and composite end-to-end availability.
>
> > [!success]- Answer
> > If a client workflow requires invoking $k$ independent upstream microservices sequentially, and each service has an independent availability $A_i$, composite availability is the product of individual availabilities: $A_{\text{composite}} = \prod_{i=1}^k A_i$.
> > For $k = 5$ services each operating at three nines ($99.9\%$), composite availability drops to $0.999^5 \approx 99.50\%$.
> > If any single service experiences an outage, the entire client workflow fails unless the API facade implements fallback degradation or asynchronous decoupling.
> > This mathematical reality demonstrates why coarse-grained domain aggregate endpoints backed by internal eventual consistency or read-model caching are mandatory for resilient public APIs.
> >
> > Follow-up: How do CQRS read models and materialized views eliminate real-time synchronous fan-out in API facades?

> [!question] L7: How do you formally calculate Robert Martin's Package Coupling Metrics (Afferent Coupling $C_a$, Efferent Coupling $C_e$, Instability $I$) for a public API layer, and what is the optimal location on the Abstractness-Instability graph?
>
> > [!success]- Answer
> > Martin ("Stability", C++ Report, 1997) defines Afferent Coupling ($C_a$) as the number of classes outside a package that depend on classes inside it, and Efferent Coupling ($C_e$) as the number of classes inside it that depend on classes outside it; applied to an API layer, $C_a$ counts consuming clients and $C_e$ counts the internal services and storage schemas it depends on.
> > Instability is defined as $I = \frac{C_e}{C_a + C_e}$.
> > A public API interface must be maximally stable ($I \to 0$), because hundreds of external consumers depend on it ($C_a$ is very large) and it should depend only on abstract domain contracts ($C_e$ is small).
> > On the Abstractness-Instability graph, the Main Sequence is the line $A + I = 1$, where $A$ represents abstractness; Martin's distance metric is $D = |A + I - 1| / \sqrt{2}$, with the normalized form $D' = |A + I - 1|$.
> > Because a public API interface should be highly abstract (decoupled from storage) and highly stable ($I \approx 0$), its distance from the main sequence is minimized near the endpoint $A \approx 1$, $I \approx 0$ (Martin names the two endpoints of the main sequence as the most desirable positions).
> > A direct table-backed API makes the table schema itself the published component: it is concrete ($A \approx 0$) and every client depends on it ($I \approx 0$), which is Martin's "Zone of Pain" near $(0, 0)$: concrete packages cannot be extended the way abstract ones can, and with many incoming dependencies "the change will be very painful" (Martin 2000); Martin's own example of a package at $(0, 0)$ is a database schema, "notoriously volatile" and "highly depended upon".
> > The opposite corner $(1, 1)$, abstract and depended on by nobody, is the "Zone of Uselessness".
> >
> > Follow-up: How do contract-testing frameworks (such as Pact) guarantee stability metrics during automated continuous integration runs?

## Related

Prerequisites: [[API-Pricing-Metering-Usage-Based-Billing-and-Idempotent-Usage-Ingestion]]

Next: [[History-of-HTTP-From-HTTP-0-9-and-RFC-2616-to-RFC-9110-9114-and-RFC-10008]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/08-Microservices-and-Messaging]]
- [[Anatomy-of-Breaking-Changes-in-HTTP-and-JSON-APIs]]
- [[API-Gateway-Architecture-Responsibilities-and-Anti-Patterns]]
- [[Architectural-Paradigm-Selection-REST-vs-gRPC-vs-GraphQL-vs-JSON-RPC-vs-Events]]
- [[Additive-Schema-Evolution-and-Tolerant-Reader-Patterns]]
- [[Contract-Governance-in-Monorepos-vs-Polyrepos-Central-Schema-Registries]]
- Lab: `labs/tests/f22_api_governance_at_organizational_scale/test_socio_technical_api_ownership_conways_law_and_domain_boundary_antipatterns.py`

## Further reading

- Melvin Conway, "How Do Committees Invent?", Datamation (1968): The original primary paper formulating Conway's Law and the quadratic scaling of communication channels.
- RFC 9110, "HTTP Semantics" (IETF 2022): Sections 3.1 and 3.2 establishing that HTTP does not limit the nature of a resource and that clients only ever exchange representations of its state.
- RFC 9457, "Problem Details for HTTP APIs" (IETF 2023): The standard specification for machine-readable error responses that prevents raw database exception leakage.
- Eric Evans, "Domain-Driven Design: Tackling Complexity in the Heart of Software" (Addison-Wesley 2003): The foundational text defining Bounded Contexts, Aggregate Roots, Published Languages, and the Anti-Corruption Layer.
- Matthew Skelton and Manuel Pais, "Team Topologies: Organizing Business and Technology Teams for Fast Flow" (IT Revolution 2019): Modern operationalization of the Inverse Conway Maneuver and team interaction modes.
- Eric Evans, "Domain-Driven Design Reference: Definitions and Pattern Summaries" (2015, domainlanguage.com): Evans's own text for Customer/Supplier, Conformist, Anticorruption Layer, Open-host Service, Published Language, and Big Ball of Mud, which fixes who builds which layer.
- Robert C. Martin, "Stability" (C++ Report Engineering Notebook, 1997) and "Design Principles and Design Patterns" (2000): the primary definitions of $C_a$, $C_e$, $I$, $A$, the main sequence, and the Zone of Pain, including the database-schema example.
- GitHub Docs, "About code owners": the review-routing mechanism for assigning a team to a contract file, and its approval semantics.
- Martin Fowler, "BoundedContext" and "EvansClassification" (martinfowler.com): Authoritative analysis of context mapping patterns and organizational boundary management.
- Adam Gluck, "Introducing Domain-Oriented Microservice Architecture", Uber Engineering (2020-07-23): Primary engineering case study detailing the cleanup of microservice org-chart sprawl via domain gateways.
- Hyrum Wright, "Hyrum's Law: An Observation on Software Engineering" (hyrumslaw.com): Primary empirical observation explaining why leaking internal implementation details inevitably produces external breaking changes.
