---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://ics.uci.edu/~fielding/pubs/dissertation/top.htm"
  - "https://ics.uci.edu/~fielding/pubs/dissertation/abstract.htm"
  - "https://ics.uci.edu/~fielding/pubs/dissertation/introduction.htm"
  - "https://ics.uci.edu/~fielding/pubs/dissertation/software_arch.htm"
  - "https://ics.uci.edu/~fielding/pubs/dissertation/net_app_arch.htm"
  - "https://ics.uci.edu/~fielding/pubs/dissertation/net_arch_styles.htm"
  - "https://ics.uci.edu/~fielding/pubs/dissertation/web_arch_domain.htm"
  - "https://ics.uci.edu/~fielding/pubs/dissertation/rest_arch_style.htm"
  - "https://ics.uci.edu/~fielding/pubs/dissertation/evaluation.htm"
  - "https://roy.gbiv.com/untangled/2008/rest-apis-must-be-hypertext-driven"
  - "https://martinfowler.com/articles/richardsonMaturityModel.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9205.html"
  - "https://www.rfc-editor.org/rfc/rfc8288.html"
  - "https://www.rfc-editor.org/rfc/rfc8259.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://www.rfc-editor.org/rfc/rfc3986.html"
  - "https://www.rfc-editor.org/rfc/rfc2616.txt"
  - "https://www.rfc-editor.org/rfc/rfc4627.txt"
  - "https://jsonapi.org/format/"
  - "https://datatracker.ietf.org/doc/html/draft-kelly-json-hal-11"
  - "https://spec.openapis.org/oas/v3.1.0.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://www.rfc-editor.org/rfc/rfc9205.txt"
  - "https://www.rfc-editor.org/rfc/rfc8288.txt"
  - "https://www.rfc-editor.org/rfc/rfc8259.txt"
  - "https://www.rfc-editor.org/rfc/rfc9457.txt"
  - "https://www.rfc-editor.org/rfc/rfc3986.txt"
  - "https://www.rfc-editor.org/rfc/rfc9113.txt"
  - "https://www.rfc-editor.org/rfc/rfc9114.txt"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://nvd.nist.gov/vuln/detail/CVE-2018-18074"
  - "https://nvd.nist.gov/vuln/detail/CVE-2023-32681"
  - "https://datatracker.ietf.org/doc/draft-kelly-json-hal/"
  - "https://www.ietf.org/archive/id/draft-kelly-json-hal-11.txt"
---

# Reading Fielding's 2000 Dissertation (Chapters 1-6): Network-Based Architectural Styles, Hypermedia as the Engine of Application State, and Why Most 'REST' APIs Are HTTP RPC

> [!summary] Claim
> The dissertation derives REST by adding constraints to the null style until the properties the Web needs fall out, and it names hypermedia as the engine of application state as one of four interface constraints; a JSON API that fixes its URL layout in documentation and has clients build URLs is a resource-and-verb RPC over HTTP by Fielding's own rule, and the gap is largely because `application/json` defines no links and the dissertation never says how to design a media type.

Part of [History and Primary Sources](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: Chapters 1 to 3 build a vocabulary (components, connectors, data, styles, induced properties), Chapter 4 states the Web's requirements, Chapter 5 derives REST as a chain of constraints, and Chapter 6 tests the style against the HTTP and URI standards Fielding co-wrote.
- Contract rule: after one entry URI, every request target must come from a link or form in a representation the client already received, and the contract is the media type plus its relation vocabulary, not a URL list (Fielding 2008, "REST APIs must be hypertext-driven").
- The trap: Section 5.1.5 says the four interface constraints "will be discussed in Section 5.2", but Section 5.2 never gives hypermedia its own subsection, `JSON` appears zero times in the text, and so "REST API" came to mean "JSON over HTTP with nouns in the path", which the 2008 post calls RPC.
- Portability fact: the lab auditor works on HTTP message semantics only, so it is independent of server and HTTP version, but it ran only on CPython `3.14.6` here (19 tests passed); the other legs of the matrix were not run (see Portability).
- When not to use it: do not impose full hypermedia on a closed system whose clients ship with the server (generated SDKs, one team); use Level 2 resources with RFC 8288 `Link` headers for pagination and state-dependent actions, and use gRPC or GraphQL when the consumer is a typed RPC client.

## Mental model

```mermaid
flowchart LR
    N["Null style<br/>(5.1.1)"] --> CS["Client-server<br/>(5.1.2)"]
    CS --> SL["Stateless<br/>(5.1.3)"]
    SL --> CA["Cache<br/>(5.1.4)"]
    CA --> UI["Uniform interface<br/>4 constraints (5.1.5)"]
    UI --> LA["Layered system<br/>(5.1.6)"]
    LA --> COD["Code-on-demand<br/>optional (5.1.7)"]
    UI --> H["hypermedia as the engine<br/>of application state"]
    H --> A["Client picks next request<br/>from links in the last response"]
    A --> UI
```

The chain across the top is Fielding's derivation: each arrow adds one constraint and, with it, an induced property (separation of concerns, then visibility and scalability, then network efficiency, then evolvability through generality, then bounded complexity, then extensibility).
The uniform interface box is where REST departs from every other style in Chapter 3, and it fans out into the four constraints of Section 5.1.5: identification of resources, manipulation through representations, self-descriptive messages, and hypermedia as the engine of application state.
The bottom loop is Section 5.3.3 in one picture: the application state lives in the client, each response carries the set of next transitions, and the client picks one, so the server needs no memory of the client between requests.
Remove the links from the loop and the client must carry the URL layout in its code, which is the coupling Fielding calls RPC.

## How it works

### What the dissertation is, and what chapters 1 to 6 contain

The text is "Architectural Styles and the Design of Network-based Software Architectures" by Roy Thomas Fielding, University of California, Irvine, 2000, Professor Richard N. Taylor chair (dissertation abstract page).
RFC 9110 lists it in its references as September 2000 (RFC 9110 Section 19.2, entry `[REST]`).
Read as a systems paper, Chapters 1 to 4 are setup, Chapter 5 is the contribution, and Chapter 6 is the evidence.

| Chapter | Sections worth knowing | What it gives you |
|---|---|---|
| 1 Software Architecture | 1.2 elements (components, connectors, data), 1.4 properties, 1.5 styles, 1.7 views | The vocabulary: an architecture is a configuration of components, connectors, and data, and a style is a named set of constraints on them |
| 2 Network-based Application Architectures | 2.3.1 performance (network performance, user-perceived performance, network efficiency), 2.3.2 scalability, 2.3.4 modifiability (evolvability, extensibility, customizability, configurability, reusability), 2.3.5 visibility, 2.3.6 portability, 2.3.7 reliability | The properties a style is graded on; "user-perceived performance" and "visibility" recur in every later trade-off |
| 3 Network-based Architectural Styles | 3.4.1 client-server, 3.4.3 client-stateless-server, 3.4.4 client-cache-stateless-server, 3.4.6 remote session, 3.4.7 remote data access, 3.5 mobile code, 3.6.3 and 3.6.4 distributed objects | The catalogue REST is assembled from, and the styles it is deliberately not |
| 4 Designing the Web Architecture | 4.1 requirements, 4.2 problem, 4.3 approach | Why: low entry-barrier, extensibility, distributed hypermedia, Internet-scale (anarchic scalability, independent deployment) |
| 5 REST | 5.1 deriving, 5.2 elements, 5.3 views, 5.4 related work | The style itself |
| 6 Experience and Evaluation | 6.2 URI, 6.3 HTTP, 6.4 technology transfer, 6.5 lessons | How REST shaped URI and HTTP/1.1, and three lessons that matter most for API work |

### Chapter 3: the styles REST is built from, and the one it rejects

Chapter 3 grades each style by the properties of Chapter 2, and REST is assembled from five of them.
Client-server (Section 3.4.1) contributes separation of concerns: user-interface concerns move to the client so the server simplifies and the two evolve independently "provided that the interface doesn't change".
Client-stateless-server (Section 3.4.3) contributes the rule that each request "must contain all of the information necessary to understand the request" and that session state is kept entirely on the client, which buys visibility, reliability, and scalability and costs repetitive per-request data.
Client-cache-stateless-server (Section 3.4.4) adds a cache mediator and cites NFS as an example; layered-client-cache-stateless-server (Section 3.4.5) cites DNS.
Code-on-demand (Section 3.5.3) becomes REST's one optional constraint.

The style Chapter 3 grades worst is the one most API programmers learned first.
Section 3.6.3 describes distributed objects: state is hidden inside objects, "the only way it can be examined or modified is by making a request or invocation on one of the object's publicly accessible operations", and a caller must know the identity of the callee.
Section 3.6.4 adds brokers and names CORBA, then says distributed objects "fare poorly when compared to most other network-based architectural styles" and are "best used for applications that involve the remote invocation of encapsulated services, such as hardware devices, where the efficiency and frequency of network interactions is less a concern".
Hold that sentence in mind when reading Section 6.5.2, because it is the dissertation's own placement of RPC-shaped designs.

### Chapter 4: why the constraints look the way they do

Chapter 4 is the requirements list that justifies Chapter 5.
Section 4.1.1 gives low entry-barrier, including that "all of the protocols were defined as text" so communication "could be viewed and interactively tested using existing network tools".
Section 4.1.3 defines hypermedia as "the presence of application control information embedded within, or as a layer above, the presentation of information", so the architecture must be built for large-grain data transfer and few round trips.
Section 4.1.4.1 defines anarchic scalability: elements must keep working under "unanticipated load, or when given malformed or maliciously constructed data", because they communicate with elements outside their organizational control, and "since authentication degrades scalability, the architecture's default operation should be limited to actions that do not need trusted data: a safe set of operations with well-defined semantics".
Section 4.1.4.2 defines independent deployment: old and new implementations coexist, which is the origin of every versioning rule that follows.
Section 4.2 dates the problem to late 1993, when growth and in-line images threatened the early protocols, and the IETF working groups on URI, HTTP, and HTML were formed to specify what was already commonly implemented.

### Chapter 5: the derivation, constraint by constraint

Section 5.1 walks the derivation in this order, each step citing the property it induces.

1. Null style (5.1.1): no constraints, no distinguished component boundaries.
2. Client-server (5.1.2): separation of concerns, portability of the user interface, independent evolution.
3. Stateless (5.1.3): visibility, reliability, scalability; trade-off is repeated data and less server control over consistent behavior across client versions.
4. Cache (5.1.4): responses labeled cacheable or not; trade-off is staleness reducing reliability.
5. Uniform interface (5.1.5): "The central feature that distinguishes the REST architectural style from other network-based styles"; trade-off "a uniform interface degrades efficiency, since information is transferred in a standardized form rather than one which is specific to an application's needs".
6. Layered system (5.1.6): bounded complexity, intermediaries, shared caches, firewalls; trade-off is latency.
7. Code-on-demand (5.1.7): optional, because it "reduces visibility".

The sentence the whole ecosystem quotes is in Section 5.1.5: "REST is defined by four interface constraints: identification of resources; manipulation of resources through representations; self-descriptive messages; and, hypermedia as the engine of application state. These constraints will be discussed in Section 5.2."
Measured on the HTML text fetched 2026-11-28, the exact phrase "hypermedia as the engine of application state" occurs once in the Introduction and Chapters 1 to 6, and that is it.
Section 5.2 as published has subsections 5.2.1 Data Elements (with 5.2.1.1 Resources and Resource Identifiers and 5.2.1.2 Representations), 5.2.2 Connectors, and 5.2.3 Components, so the four constraints are not given headings of their own.
The idea is present in Section 5.3.3, which says the model application "is therefore an engine that moves from one state to the next by examining and choosing from among the alternative state transitions in the current set of representations", that "REST concentrates all of the control state into the representations received in response to interactions", and that "this exactly matches the user interface of a hypermedia browser".
It adds that "the style does not assume that all applications are browsers", naming a robot for an indexing service and a spider checking for broken references as equally valid user agents.

Section 5.2.1 also gives the data elements as a table (Table 5-1): resource, resource identifier, representation, representation metadata, resource metadata, and control data, with Web examples.
Resource metadata is listed as "source link, alternates, vary", so a link that describes a resource is data the architecture names, not an add-on.
Section 5.3 then looks at the same style from three views.
The process view (5.3.1) is the flow of information between components, the connector view (5.3.2) "concentrates on the mechanics of the communication between components" and on "the constraints that define the generic resource interface", and the data view (5.3.3) is the application-state model quoted below.
In the connector view a client connector "examine[s] the resource identifier in order to select an appropriate communication mechanism for each request", which is why a URI scheme and not an endpoint list drives the choice of mechanism.

Three definitions in Section 5.2 carry most of the later arguments.

- A resource is "a temporally varying membership function M_R(t)" mapping time to a set of equivalent values, which "can map to the empty set"; only the semantics of the mapping must be stable (5.2.1.1).
  This is why an identifier can exist before any representation does, and why `/orders/latest` and `/orders/1042` are different resources even when they map to the same bytes.
- A representation is "a sequence of bytes, plus representation metadata to describe those bytes", and the data format is a media type (5.2.1.2).
- Control data "defines the purpose of a message between components, such as the action being requested or the meaning of a response" (5.2.1.2).
  RFC 9110 echoes the first two: a representation is information "intended to reflect a past, current, or desired state of a given resource" (RFC 9110 Section 3.2), and it adds that "when a representation is hypertext, it can provide both a representation of the resource state and processing instructions that help guide the recipient's future interactions".

Section 5.2.2 on connectors contains the stateless rule in its strongest form: "All REST interactions are stateless", for four listed functions, the fourth being that it "forces all of the information that might factor into the reusability of a cached response to be present in each request".
It also defines the cacheability default that HTTP kept: "By default, the response to a retrieval request is cacheable and the responses to other requests are non-cacheable", with authenticated requests cacheable only by non-shared caches.
Section 5.3.3 gives the performance logic behind choosing pull over push: the "most efficient network request is one that doesn't use the network", and "REST interaction is therefore improved by protocols that 'respond first and think later'".
Section 5.4 explains why event-based integration is not REST ("the scale of the Web makes an unregulated push model infeasible"), which is the argument to bring when someone proposes webhooks as the REST way.

### Chapter 6: three lessons that matter for API design

Section 6.2.1 redefines a URI as identifying a resource, "the semantics of what the author intends to identify, rather than the value corresponding to those semantics at the time the reference is created", with the goal that "identifiers should change as infrequently as possible".
Section 6.2.2 says clients manipulate representations, not the resource, so "the implementation can be constructed in whatever form is desired by the naming authority without impacting the clients".

Section 6.3 maps constraints to HTTP/1.1.
Section 6.3.1.1 on protocol versioning is easy to miss and is the root of every media-type-versus-URL-versioning argument: the HTTP version of a message "represents the protocol capabilities of the sender and the gross-compatibility (major version number) of the message being sent", a server "should always respond with the highest minor version of the protocol it understands within the same major version", and "the only features of HTTP that can depend on a minor version number change are those that are interpreted by immediate neighbors".
Section 6.3.2.7 contains two numbers: NCSA Mosaic sent "1KB of preference information in the header fields on every request, regardless of the negotiability of the resource", while "far less than 0.01% of all URI are negotiable in content"; content negotiation was left out of HTTP/1.0 "because there was no interoperable subset of implementations at the time", partly because of that Mosaic behavior, and HTTP/1.1 "introduced the Vary header field" so a response can list the request header fields it was selected on.
Section 6.3.4.2 argues that cookies violate REST because the cookie is attached to a set of identifiers across a site and not to the application state in the browser, so "when the browser's history functionality (the 'Back' button) is subsequently used to back-up to a view prior to that reflected by the cookie, the browser's application state no longer matches the stored state"; its proposed alternative is client-side state, such as a shopping basket whose items are defined in the hypermedia format, complete with a URI to use for check-out.

The three lessons for API engineers are in Section 6.5.

- Section 6.5.1 defines a network-based API as "an on-the-wire syntax, with defined semantics, for application interactions", in contrast to a library-based API; the shift came in 1993 when the CERN `libwww` source was forked at NCSA and independent developers wrote protocol libraries for other platforms.
  The contrast with CORBA is explicit: IIOP "assumes too much about what the parties are communicating", HTTP request messages "include standardized application semantics, whereas IIOP messages do not", and the distinction "differentiates a system where network intermediaries can be effective agents from a system where they can be, at most, routers".
- Section 6.5.2, titled "HTTP is not RPC", says what distinguishes HTTP "isn't the syntax" but that "requests are directed to resources using a generic interface with standard semantics that can be interpreted by intermediaries almost as well as by the machines that originate services", while "RPC mechanisms, in contrast, are defined in terms of language APIs, not network-based applications".
  RFC 9110 Section 9.1 repeats the idea: "Unlike distributed objects, the standardized request methods in HTTP are not resource-specific, since uniform interfaces provide for better visibility and reuse in network-based systems", and a method "ought to have the same semantics when applied to any resource".
- Section 6.5.3, "HTTP is not a Transport Protocol", says extensions that merely use HTTP "as a way to move other application protocols through a firewall" are "a fundamentally misguided idea", and that a true application of HTTP "maps the protocol user's actions to something that can be expressed using HTTP semantics, thus creating a network-based API to services which can be understood by agents and intermediaries without any knowledge of the application".

Section 6.5.4 is the dissertation's only section on media type design, the topic Fielding later said he ran out of time to cover: Section 6.5.4.2 argues that a media type's size, structure, and "capacity for incremental rendering" shape user-perceived performance, and Section 6.5.4.1 argues that the failures of cookies and HTML frames both come from "indirect application state that could not be managed or interpreted by the user agent".
A design that "placed this information within a primary representation, thereby informing the user agent on how to manage the hypermedia workspace for a specified realm of resources" would have avoided both.

### What the text does not say

The word counts below are whole-word, case-sensitive matches (Python `re`, pattern `\bTOKEN\b`) on the tag-stripped `<body>` text of the Introduction and Chapter 1 to 6 pages, section headings included (fetched 2026-11-28 and recounted independently by the verifier the same day; excluding headings drops `RPC` to 6 and `API` to 18, because the 6.5.1 and 6.5.2 headings contain them).

| Token | Count | Where |
|---|---|---|
| `JSON`, `XML`, `HATEOAS`, `CRUD` | 0 | nowhere |
| `POST`, `DELETE` | 0 | nowhere |
| `PUT` | 2 | Chapter 6 only |
| `GET` | 5 | one in Chapter 5, four in Chapter 6 |
| `RPC` | 7 | Chapter 6 only |
| `API` | 19 | one in Chapter 5 (the "Apache API" connector example), 18 in Chapter 6 |
| `hypermedia` | 43 | all chapters |

Three consequences follow, each of which is a common misreading.
First, the dissertation has no verb-to-operation table: "`POST` creates, `PUT` replaces, `DELETE` removes" is HTTP specification content (RFC 9110 Section 9.3), not REST dissertation content.
Second, it never discusses a data format for machine clients beyond HTML, so everything about how a JSON representation should carry links is outside the text; that is the gap in Fielding's own words, "I failed to include enough detail on media type design within my dissertation. That's because I ran out of time" (comment on the 2008 post).
Third, "resource-oriented design" in the sense of nouns in paths is not in the text either; the dissertation says a resource is a concept, and the 2008 post says a REST API "must not define fixed resource names or hierarchies".

### The 2008 post: the rules the dissertation leaves implicit

On 2008-10-20 Fielding wrote that he was "getting frustrated by the number of people calling any HTTP-based interface a REST API", called the SocialSite REST API "RPC", and wrote: "if the engine of application state (and hence the API) is not being driven by hypertext, then it cannot be RESTful and cannot be a REST API. Period."
The rules in the post, each with the failure it names:

1. Do not depend on a single protocol; any protocol element that identifies with a URI must allow any URI scheme (failure: identification not separated from interaction).
2. Do not change the protocol beyond filling in underspecified bits such as `PATCH` or the `Link` header field (failure: object-specific resource interfaces).
3. Spend almost all descriptive effort on media types and relation names; "any effort spent describing what methods to use on what URIs of interest should be entirely defined within the scope of the processing rules for a media type" (failure: out-of-band information driving interaction).
4. Do not define fixed resource names or hierarchies; instead "allow servers to instruct clients on how to construct appropriate URIs, such as is done in HTML forms and URI templates".
5. Do not have "typed" resources significant to the client; the only types that matter are the media type and standard relation names.
6. Enter with no prior knowledge beyond the initial URI and the standard media types; "all application state transitions must be driven by client selection of server-provided choices".

In the comments Fielding adds: query results should be "a list of links with summary information, not by arrays of object representations (query is not a substitute for identification of resources)", and "methods are not given meaning by the media type"; the media type "tells the client either what method to use (e.g., anchor implies GET) or how to determine the method to use (e.g., form element says to look in method attribute)".
His definition of the key word is "the simultaneous presentation of information and controls such that the information becomes the affordance through which the user (or automaton) obtains choices and selects actions".

### Where JSON APIs diverged

Four mechanisms, each checkable, explain most of the divergence.

1. The format has no links.
   RFC 8259 defines a text syntax; a search of the RFC text for "link", "hyperlink", "hypertext", and "hypermedia" finds nothing, and its media type registration is `application/json` (RFC 8259 Section 11, "The media type for JSON text is application/json").
   JSON was first registered as an Informational RFC in July 2006 (RFC 4627, D. Crockford), six years after the dissertation, so the Web's media types in 2000 were HTML-shaped and Chapter 6.5.4 reasons about HTML, Java, and JavaScript.
   A client of plain `application/json` has nothing in the format that says which string is a URL, so the convention has to be invented by each API, which is what HAL (`_links`, media type `application/hal+json`; the `draft-kelly-json-hal-11` Internet-Draft shows "Expired" on the IETF datatracker with an expiry date of 21 April 2024, as of 2026-11), JSON:API (`links`, media type `application/vnd.api+json`), and RFC 8288 `Link` headers each do differently.
2. The contract moved out of the representation and into a document.
   An OpenAPI description lists path templates and operations before any request is made.
   The OpenAPI 3.1.0 Link Object is explicitly "a possible design-time link for a response" that "does not guarantee the caller's ability to successfully invoke it", and "unlike dynamic links (i.e. links provided in the response payload), the OAS linking mechanism does not require link information in the runtime response" (OpenAPI 3.1.0 Section 4.8.20).
   That is the dissertation's out-of-band information, written as a standard.
3. Verbs and status codes were adopted, links were not.
   Fowler's 2010 summary of the Richardson model credits Level 2 with "a standard set of verbs so that we handle similar situations in the same way" and Level 3 with "discoverability", and states that "Roy Fielding has made it clear that level 3 RMM is a pre-condition of REST".
   Level 0 is "using HTTP as a tunneling mechanism for your own remote interaction mechanism, usually based on Remote Procedure Invocation".
   Most deployed JSON APIs sit at Level 2.
4. Standards bodies noticed the mismatch.
   RFC 9205 (BCP 56, June 2022) notes that applications "often use HTTP as a substrate, a practice sometimes referred to as creating 'HTTP-based APIs', 'REST APIs', or just 'HTTP APIs'" (RFC 9205 Section 1), says they MUST NOT "redefine, refine, or overlay the semantics of generic protocol elements such as methods, status codes, or existing header fields" (RFC 9205 Section 3.1), recommends that applications "define and use links" instead of fixed URI components (RFC 9205 Section 3.2), and tells specification authors to give clients an initial discovery document, a well-known URI, or a URI template rather than a fixed prefix (RFC 9205 Section 4.4.1).
   It lists "a distinct link relation type", "a distinct media type", and "a distinct HTTP header field" as ways to introduce incompatible changes (RFC 9205 Section 4.16), which is the dissertation's Section 6.3.1.2 extensibility argument restated for APIs.

### The transcript audit in the lab

Fielding's rule is checkable on recorded traffic as a necessary condition: for each request after the entry URI, was its target offered by an earlier response?
The lab's `audit` function computes that and also classifies the transcript at a Richardson level from traffic alone.
It extracts offered targets from four places: RFC 8288 `Link` header fields (with a parser that does not split on a comma inside `<...>` or a quoted string, RFC 8288 Section 3), `Location` on a `201` or `3xx` (RFC 9110 Section 10.2.2), HAL `_links`, and JSON:API `links`.
A target containing `{` is treated as a URI template that offers every request target beginning with the text before the first `{`, which over-approximates (a template at `/slots{?date}` also "offers" `/slots/anything`), and the lab states that limit.
It also counts RPC envelopes (a `POST` whose body has a key such as `method` or `action`) and `2xx` responses that carry an `error` member, which are the two telltales of Section 6.5.2 and Section 6.5.3 behavior.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Interface constraints in REST | 4 (identification, representations, self-descriptive messages, hypermedia as the engine of application state) | Dissertation Section 5.1.5 |
| Constraints in the derivation | 6 steps after the null style, 1 of them optional (code-on-demand) | Dissertation Sections 5.1.2 to 5.1.7 |
| Occurrences of "hypermedia as the engine of application state" in Introduction and Chapters 1-6 | 1, in Section 5.1.5 | Measured 2026-11-28 on the chapter pages' `<body>` text, case-insensitive phrase match; recounted by the verifier |
| Occurrences of `JSON`, `XML`, `HATEOAS`, `CRUD`, `POST`, `DELETE` | 0 each | Same measurement |
| Occurrences of `RPC` / `API` | 7 / 19 (all `RPC` in Chapter 6; 18 of 19 `API` in Chapter 6), counting section headings | Same measurement; 6 / 18 without headings |
| Mosaic content-negotiation overhead | "1KB of preference information" on every request | Dissertation Section 6.3.2.7 |
| Share of URIs that are content-negotiable | "far less than 0.01%" | Dissertation Section 6.3.2.7 |
| Key dates | HTTP/1.1 RFC 2616 June 1999 (R. Fielding first author); dissertation 2000; URI RFC 3986 January 2005 (Berners-Lee, Fielding, Masinter); RFC 4627 July 2006; Fielding's post 2008-10-20; RFC 8259 December 2017; RFC 9110 and RFC 9205 June 2022 | RFC headers and the post page |
| HAL specification status | Internet-Draft `draft-kelly-json-hal-11`, shown as expired (21 April 2024) | IETF datatracker, as of 2026-11 |
| `GET /slots` body, linked vs link-free, 2 open slots | 173 bytes vs 35 bytes (138 bytes of links, 4.94x larger) | Measured in the lab by `test_links_cost_bytes_and_the_table_is_reproducible` (command in Worked example), CPython 3.14.6, macOS 27.3 arm64, Darwin 27.3.0, `httpx 0.28.1` through `ASGITransport`, `starlette 1.10.0`; reproduced in two later runs on 2026-11-28 |
| Requests to book one slot | 3 for the link follower (`GET /`, `GET /slots`, `POST .../appointment`), 2 for the template driver | Follower: asserted by `test_link_following_driver_is_level_3_with_nothing_undiscovered`; template driver: 2 by construction in `drive_template` (one `GET`, one `POST`) |

The 138-byte number is a lab-service number, not a general claim: it counts the HAL `_links` objects this service emits for two slots plus a collection `self` link, and a real service's overhead scales with how many transitions it advertises per representation.
The 4.94x ratio is `173 / 35`, computed from those two measured values.
The honest reading of the extra request is Section 5.1.5's own trade-off, "a uniform interface degrades efficiency", and its mitigation is the cache constraint, since the `GET /` entry representation is cacheable and stable.

## Portability

| Dimension | Status | Evidence |
|---|---|---|
| CPython 3.14.6 on macOS arm64 (workspace interpreter) | Ran, 19 passed | Test run shown in Worked example |
| CPython 3.12.16, 3.13.18, 3.14.10, 3.15.2, 3.15.2t | Not run | The 2026-11-11 instruction pausing matrix runs for this draft; no claim is made for these |
| `httpx 0.28.1`, `starlette 1.10.0` | Pinned versions used for the one run only | `labs/pyproject.toml` pins and `uv run --frozen` |
| Uvicorn, Hypercorn, Granian | Not applicable to the run: the lab drives the ASGI app in process with `httpx.ASGITransport`, no socket | Test markers are all `unit` |
| HTTP/1.1, HTTP/2, HTTP/3 | By construction, not by a run: the lab's `Exchange.from_response` keeps only the method, the request target, the status, the response header fields, and parsed JSON bodies, and the test client uses `httpx.ASGITransport`, which calls the ASGI app in process with no socket and no framing, so no HTTP version is exercised | RFC 9110 Section 6: each major version "defines its own syntax for communicating messages" over one abstract message (control data, a headers table, content, a trailers table) "such that a message in one version can be relayed through other versions without changing its meaning"; RFC 9113 Section 8.3.1 carries `:method` and the target as pseudo-header fields, and RFC 9114 Section 4 defines the same semantics for HTTP/3 |
| Debian Trixie, Alpine musl | Not run | Container legs paused by the same instruction |
| `Link` header parsing vs other parsers | Not compared | The sibling note on RFC 8288 covers parser divergence |

## Worked example

Implementation: [implementation](../labs/src/api_labs/f23_history_and_primary_sources/rest_transcript_audit.py).
Test: [test](../labs/tests/f23_history_and_primary_sources/test_reading_fieldings_2000_dissertation_why_rest_was_written_for_the_web_and_where_json_apis_diverged.py).

The module has three parts: the audit (`extract_links`, `audit`), a corpus of six hand-built transcripts of the same task in six API shapes, and a small Starlette clinic service with two drivers recorded through `httpx.ASGITransport`.
The core of the audit, as a simplified excerpt (type annotations, the RPC and error counters, and the `return Audit(...)` are elided, the counter `typed` is renamed `typed_links`, and `frozenset` is shown as a set; the full file is linked above):

```python
def audit(transcript, entry, *, loose=False):
    known = {normalize(entry)}            # the one target allowed without provenance
    prefixes = set()                      # URI templates offer a prefix
    undiscovered = []
    typed_links = 0
    for ex in transcript:
        if ex.target not in known and not any(ex.target.startswith(p) for p in prefixes):
            undiscovered.append(f"{ex.method} {ex.target}")
        for link in extract_links(ex, loose=loose):
            typed_links += link.rel is not None
            if "{" in link.target:
                prefixes.add(link.target.split("{", 1)[0])
            else:
                known.add(link.target)
    paths = {urlsplit(ex.target).path for ex in transcript}
    methods = {ex.method for ex in transcript}
    if len(paths) <= 1:
        level = Maturity.LEVEL_0
    elif len(methods) <= 1:
        level = Maturity.LEVEL_1
    elif typed_links and not undiscovered:
        level = Maturity.LEVEL_3
    else:
        level = Maturity.LEVEL_2
```

The order matters: a link must arrive before the request that uses it, so the loop checks the request first and adds the response's links afterward.
The corpus uses one task, booking slot `s1`, in six shapes: one `POST /rpc` endpoint with a `method` envelope, a `GET /api?action=...` URI tunnel, fixed URL templates, HAL links, JSON:API links, and `Link: rel="next"` paging.
The link follower knows only the entry URI `/` and two relation names, `slots` and `book` (simplified excerpt of `drive_hypermedia`; the elided lines read the `slots` array and check for an empty list):

```python
await client.get("/")
await client.get(_follow(extract_links(sink[-1]), "slots"))
...
book = _follow(_json_links(slots[0], context=listing.target, loose=False), "book")
response = await client.post(book)
```

Command and environment for the capturing run on 2026-11-28 (after the one-line `Clinic.booked` typing fix, re-run for the closing pass) (`uv run --frozen python -VV` printed `Python 3.14.6 (main, Jun 23 2026, 15:46:31) [Clang 22.1.3 ]`; `uname -srm` printed `Darwin 27.3.0 arm64`; `sw_vers -productVersion` printed `27.3`; run from `labs/`):

```text
$ uv run --frozen pytest tests/f23_history_and_primary_sources/test_reading_fieldings_2000_dissertation_why_rest_was_written_for_the_web_and_where_json_apis_diverged.py -q -rP
...................                                                      [100%]
==================================== PASSES ====================================
_____________ test_links_cost_bytes_and_the_table_is_reproducible ______________
----------------------------- Captured stdout call -----------------------------
GET /slots body bytes: linked=173 plain=35 extra=138
transcript           reqs paths undisc typed rpc e200  level
rpc_single_endpoint     3     1      0     0   3    1  LEVEL_0
uri_tunnel              2     1      1     0   0    0  LEVEL_0
fixed_templates         3     3      1     1   0    0  LEVEL_2
hal_links               3     3      0     3   0    0  LEVEL_3
jsonapi_links           3     3      0     4   0    0  LEVEL_3
link_header_paging      2     2      0     1   0    0  LEVEL_1
19 passed in 0.14s
```

Reading the table: `rpc_single_endpoint` has one path, three `rpc` envelopes, and one `2xx` that carries an `error`, which is Section 6.5.2 and 6.5.3 behavior; `uri_tunnel` is also Level 0 by path count, and `undisc` is 1 because the second query string was never offered; `fixed_templates` has exactly one request nothing offered (`POST /slots/s1/appointment`), which is Fielding's rule 4; `link_header_paging` is Level 1 because it is a read-only, one-method transcript, so traffic alone cannot rate it higher.
The `typed` column counts offered links that have a relation type, including the `Location` header on a `201`.

The test that shows the namespace argument runs the same task against a server whose resources moved under `/v2`.
The template driver, written against `/slots`, fails with `list returned 404`; the link follower, which only knew `/`, books `/v2/appointments/a1` with nothing undiscovered.
This reproduces Fielding's rule 4 on a toy; it does not show that hypermedia is worth its costs in a given system.

One test records a limit rather than a feature: when the template driver runs against a service that does emit links, the audit still reports `undiscovered == ()` and Level 3.
The server happened to offer the URL the client built, and a transcript cannot show where the client got it.
That is why the audit is a necessary condition only; proving the rule needs the client's code or a server that varies its URLs, as the namespace-move test does.

## Pitfalls

> [!warning] Citing the dissertation for things it does not say
> Trigger: an API style guide or interview answer attributes "use `PUT` for update", "plural nouns in paths", or "`200` with a JSON body" to Fielding.
> Symptom: the claim cannot be found; the text contains zero `JSON`, `POST`, `DELETE`, or `CRUD` tokens and two `PUT` tokens (Chapter 6 only), measured above.
> Fix: cite the HTTP specification for method semantics (RFC 9110 Section 9.3) and the vendor guideline for naming; cite Fielding for the constraints and the hypertext rule.

> [!warning] Calling a fixed-URL JSON API "REST"
> Trigger: documentation lists endpoints and clients build URLs, and the API is labeled REST.
> Symptom: by the 2008 post's rule, "if the engine of application state ... is not being driven by hypertext, then it cannot be RESTful"; Fielding's own example was the SocialSite API, which he called "RPC", and of the OpenSocial RESTful protocol he said it "is just wrapping RPC results in common Web media types".
> Fix: either add typed links and publish the media type, or describe the API as an HTTP API and follow RFC 9205 Section 3 (do not redefine method or status semantics).

> [!warning] Tunnelling errors and procedures through HTTP
> Trigger: every call is `POST /rpc`, or failures return `200 OK` with `{"error": ...}`.
> Symptom: caches, retry logic, and monitoring that read status codes see success; the lab's `rpc_single_endpoint` transcript records 3 envelope `POST`s and 1 error in a `2xx`.
> Fix: use the method for the action and the status code for the outcome, and put error detail in `application/problem+json` (RFC 9457 Section 3), whose optional `status` member is "only advisory": generators "MUST use the same status code in the actual HTTP response" (RFC 9457 Section 3.1.2).

> [!warning] Side effects behind `GET`
> Trigger: `GET /api?action=bookSlot&slot=s1`, as in the lab's `uri_tunnel` transcript.
> Symptom: a crawler, prefetcher, or link checker books the slot; RFC 9110 Section 9.2.1 says the point of the safe/unsafe split is "to allow automated retrieval processes (spiders) and cache performance optimization (pre-fetching) to work without fear of causing harm".
> Fix: use `POST` (or another unsafe method) for state change, and never encode the operation name in a query parameter of a safe method.

> [!warning] Server-side session state treated as stateless
> Trigger: an API issues an opaque session cookie that scopes later requests, or a cursor that only the origin that issued it can resolve.
> Symptom: Section 6.3.4.2 describes the failure for browsers (the Back button leaves the cookie out of step with the visible state); for APIs it shows up as sticky sessions and cross-replica errors.
> Fix: put the state the next request needs into the request or into a link the server issued, per Section 5.1.3.

> [!warning] Sending credentials to wherever a server-supplied URL points
> Trigger: a hypermedia client or HTTP library follows a `Location` header or a link target and attaches the same `Authorization` or `Proxy-Authorization` header to the next request.
> Symptom: credentials reach an unintended host or an unencrypted hop; NVD records CVE-2018-18074 (published 2018-10-09, CWE-522, CVSS 3.1 base 7.5): the Python Requests package before 2.20.0 "sends an HTTP Authorization header to an http URI upon receiving a same-hostname https-to-http redirect", and CVE-2023-32681 (published 2023-05-26, CWE-200, patched in Requests 2.31.0), where `Proxy-Authorization` leaked to the destination server on a redirect to an HTTPS endpoint.
> Fix: strip credentials whenever the target's scheme, host, or port differs from the one that was authorized, and allow-list the origins a link-following client may visit (see Security and robustness); a server-offered URL is untrusted input.

> [!warning] Reading Section 5.2 as the full specification
> Trigger: someone derives link and media-type design rules from Chapter 5 alone.
> Symptom: Section 5.1.5 promises a discussion of the four interface constraints in Section 5.2 that is not there as such, and Fielding says the dissertation lacks media type design detail; readers fill the hole with blogs.
> Fix: read Sections 5.1.5, 5.3.3, and 6.5.4 together with the 2008 post and its comments, then the media type specification you actually use (RFC 8288 for links in headers, the HAL or JSON:API text for bodies).

## Security and robustness

The dissertation's own threat model is in Section 4.1.4.1: elements "may be communicating with elements outside their organizational control", must tolerate "malformed or maliciously constructed data", and assume received information is untrusted unless authenticated; authentication degrades scalability, so the default operations are the safe ones.
Three consequences for a hypermedia client follow, and each is an engineering inference, not a quotation.

- Follow links only within an allow-listed set of origins.
  A client that follows any URL a response offers can be steered to an internal address or made to send an `Authorization` header to a third party; the lab's `normalize` keeps same-origin targets as paths and other origins as full URLs precisely so a policy can distinguish them.
- Treat an offered link as a hint, not a grant.
  The server must still authorize the request that follows (a stale `book` link on a slot someone else took must return `404` or `409`, and the lab service returns `404` for a missing slot); object-level authorization checks apply to every endpoint no matter how the client found it.
- Keep secrets out of URLs.
  RFC 9110 Section 17.9 says "URIs are intended to be shared, not secured" and that placing sensitive information in a URI is unwise, which argues against the `GET /api?action=...&token=...` tunnel and against embedding capability tokens in `Link` targets without short lifetimes.

Mapped to the OWASP API Security Top 10 (2023 edition, fetched 2026-11-28), a link-following client touches three risks.
API7:2023 Server Side Request Forgery flaws "can occur when an API is fetching a remote resource without validating the user-supplied URI", so any component that dereferences a link from a response, such as a webhook verifier or a link previewer, needs the same origin allow-list as the client.
API10:2023 Unsafe Consumption of APIs starts from the observation "Developers tend to trust data received from third-party APIs more than user input", which is exactly the trust a client places in a link a server emitted.
API1:2023 Broken Object Level Authorization is the reason an offered `book` link is a hint: "Object level authorization checks should be considered in every function that accesses a data source using an ID from the user", whether or not the ID came from a link.
The CVE pair in Pitfalls shows the credential side of the same boundary.

Parsing a `Link` header is untrusted input handling: the lab regex consumes quoted strings so a comma inside a `title` does not create a phantom link, and the test `test_link_header_comma_inside_quoted_title_does_not_split_a_link` fails on a naive `split(",")`.
RFC 9457 Section 5 warns that the risks of problem details "include leaking information that can be exploited to compromise the system", and that the `status` member can disagree with the HTTP status (for example when an intermediary has changed it in transit), while generic HTTP software is "unlikely to know of or respect" the member.
RFC 9205 Section 4.10 adds that stateful cookies can act as ambient authority and suggests request-specific tokens as a mitigation.

## The principal's view

The decision is not "REST or not" but which of Fielding's constraints your organization actually needs, and which you are paying for without getting the benefit.
Statelessness, caching, and the uniform interface (methods with shared semantics, status codes, representations) pay off immediately because every intermediary in your path already understands them; keep them.
The hypertext constraint pays off only when clients and servers evolve on different schedules and the server must be free to move URLs, add transitions, and withdraw actions without a client release.
That is Section 4.1.4.2's independent deployment, and it describes a public API with many third-party clients, a standard with multiple implementations (which is RFC 9205's audience), or a long-lived workflow API.
It does not describe an internal service whose only client is a mobile app released in lockstep and built from an OpenAPI document, where fixed URLs plus a contract test are cheaper and honest.

The organizational trade-off is who owns the vocabulary.
Fielding's rule 3 puts almost all descriptive effort into media types and relation names, which means somebody must design, register, and version them, and consumers must write link-following code instead of calling generated methods.
Most organizations will not fund that, so the practical stance is a tiered one: Level 2 for everything, links for pagination (`rel="next"` in a `Link` header) and for state-dependent actions where the server alone knows which transitions are legal, a documented entry document or well-known URI (RFC 9205 Section 4.4.1), and no pretense in naming.
Call the rest an "HTTP API"; the term costs nothing and avoids a standing argument with the person who wrote the dissertation.

Choose a different paradigm when the dissertation's own trade-off applies: Section 5.1.5 says the REST interface is "not optimal for other forms of architectural interaction" than large-grain hypermedia transfer.
A chatty fine-grained internal call graph with typed clients fits gRPC; a client that needs to shape one response from many resources fits GraphQL; both are covered in sibling notes and are RPC by Section 6.5.2's definition, which is a classification, not an insult.

## Interview questions

> [!question] L5: What are the four interface constraints of REST, and in which chapter of the dissertation are they stated?
>
> > [!success]- Answer
> > They are identification of resources, manipulation of resources through representations, self-descriptive messages, and hypermedia as the engine of application state.
> > They are listed in Section 5.1.5, in Chapter 5, under the uniform interface step of the derivation.
> > The same section says they "will be discussed in Section 5.2", but Section 5.2 is organized as data elements, connectors, and components, so the constraints are spread across 5.2 and 5.3.3 rather than headed individually.
> >
> > Follow-up: Which Section 5.3.3 sentence is the best one-line statement of the hypermedia constraint?

> [!question] L5: Is HTTP an RPC mechanism according to the dissertation?
>
> > [!success]- Answer
> > No; Section 6.5.2 is titled "HTTP is not RPC".
> > RPC identifies a procedure and passes a fixed set of parameters, while HTTP directs requests at resources through a generic interface with standard semantics that intermediaries can interpret.
> > The syntax does not distinguish them; the visibility of semantics to intermediaries does.
> >
> > Follow-up: What does an intermediary lose when an API uses `POST /rpc` for every operation?

> [!question] L5: Predict the output. Given the lab's `hal_links` transcript (entry `/`, no violations), you append `Exchange("GET", "/admin/slots", 200)` and call `audit` again. What are `undiscovered` and `maturity`?
>
> > [!success]- Answer
> > `undiscovered` is `("GET /admin/slots",)` and `maturity` is `Maturity.LEVEL_2`.
> > The target was never offered by an earlier response, and a Level 3 rating requires typed links to have been seen and nothing undiscovered; the lab test `test_one_hard_coded_request_drops_a_hypermedia_transcript_to_level_2` asserts both and passed in the captured run.
> > Request `GET /slots` before the root and the function flags it instead, because a link must arrive before its use (`test_link_must_arrive_before_the_request_that_uses_it`).
> >
> > Follow-up: What would change if the root representation advertised `/admin/{path}` as a template?

> [!question] L6: Debug this API. The documentation says "Our REST API": every call is `POST https://api.example.com/v2/rpc` with `{"method": "getOrder", "id": 7}`, success and failure both return `200 OK`, and failures carry `{"error": {"code": "NOT_FOUND"}}`. List what is wrong by the dissertation and RFC 9205.
>
> > [!success]- Answer
> > The action is in the body, so the target is one resource and the method is always `POST`; intermediaries cannot cache `getOrder` or retry it safely, which is the Section 6.5.2 point.
> > Failures are tunnelled in `200`, so generic software sees success; RFC 9457 Section 3.1.2 requires generators to use the same status code in the response as in the `status` member, and RFC 9205 Section 3.1 forbids overlaying the semantics of status codes.
> > The fix is `GET /orders/7` returning `404` with `application/problem+json`, with the entry document advertising the orders URL.
> > If the team wants RPC, name it an RPC API and consider gRPC or JSON-RPC deliberately.
> >
> > Follow-up: Which part of that fix would you do first for a public API with 500 existing integrators?

> [!question] L6: Why did JSON APIs not adopt the hypertext constraint, given that the dissertation predates them?
>
> > [!success]- Answer
> > The format has no link concept: RFC 8259 defines syntax and registers `application/json`, with no relation to hypermedia, so each API must invent link conventions.
> > Four incompatible conventions exist (RFC 8288 headers, HAL, JSON:API, ad hoc `url` fields) and generic tooling cannot rely on any of them.
> > The dissertation lacks media type design guidance by its author's own admission, and the OpenAPI description style standardizes design-time contracts instead (OpenAPI 3.1.0 Section 4.8.20 describes links as design-time).
> > Verbs and status codes were cheap to adopt and visible in tooling; links required a vocabulary and client logic.
> >
> > Follow-up: Which of the four conventions say what method to use on a link target, and where does that rule live if the format does not?

> [!question] L6: The lab's audit reports Level 3 for a client that hard-codes URLs against a server that happens to emit links. Is that a bug?
>
> > [!success]- Answer
> > It is a documented limit, asserted by `test_audit_cannot_tell_template_driver_from_link_follower_on_linked_service`.
> > The audit proves a necessary condition, "every target was offered", but provenance lives in the client's code; a transcript cannot show whether the client read or guessed the URL.
> > To prove the stronger claim you vary the server (move the namespace, as the lab's namespace test does) and see which client survives.
> >
> > Follow-up: How would you build that experiment in CI for a real API?

> [!question] L6: Section 6.3.4.2 says cookie-based applications "will never be reliable". What is the argument, and where does it still bite API design?
>
> > [!success]- Answer
> > A cookie attaches state to a set of identifiers across a site, not to the application state the user agent is showing, so Back-button navigation leaves the cookie out of step with the visible state.
> > It also passes data "without sufficiently identifying its semantics", which the text calls a concern for both security and privacy, and combined with the `Referer` header field it lets a user be tracked across sites.
> > APIs hit the same shape as server-side sessions, sticky load balancing, and session-bound cursors; RFC 9205 Section 4.10 adds the ambient-authority risk.
> > The dissertation's alternative is state in the representation or the request, plus links the server issues.
> >
> > Follow-up: When is a cookie still the right choice for a browser-facing endpoint?

> [!question] L7: Your org has 40 internal services, generated SDKs from OpenAPI, and a public API with 2,000 integrators. Where do you require hypermedia?
>
> > [!success]- Answer
> > Not on the internal services: clients ship with servers and independent deployment (Section 4.1.4.2) is not the constraint, so contract tests and fixed paths are cheaper.
> > On the public API, require what protects you from client breakage: stable entry URI, RFC 9205 Section 4.4.1 discovery, typed `Link` headers for pagination, server-issued action links where state decides legality, and versioning through media type or relation (RFC 9205 Section 4.16).
> > Keep the OpenAPI document as the design-time contract and generate SDKs from it, but generate them to follow links where the contract provides them.
> > Do not call the result REST in marketing unless it passes Fielding's six rules; call it an HTTP API.
> >
> > Follow-up: Which of the six rules would you drop first, and what breakage does that accept?

> [!question] L7: Defend or attack: "Level 2 is REST enough."
>
> > [!success]- Answer
> > Attack: by Fielding's 2008 text hypertext is a constraint and without it the API "cannot be RESTful"; Fowler records that Fielding treats Level 3 as a precondition, and the Richardson levels are a learning tool, not a rating.
> > Defend: Level 2 captures the properties that intermediaries exploit (uniform methods, status codes, caching, statelessness), which cover most of the operational benefit; the missing property is evolvability of the URL space, which only some systems need.
> > The consistent position is to separate the label from the engineering: use the label that is true, and buy hypermedia only where independent evolution has a price you are paying.
> >
> > Follow-up: What measurable signal would tell you the URL space is the thing blocking evolution?

> [!question] L7: Section 6.3.1.1 lets an HTTP/1.1 sender use a reduced HTTP/1.0 subset. What does that teach about versioning a JSON API?
>
> > [!success]- Answer
> > The protocol version states the sender's capability and the gross compatibility of the message, and only features interpreted by immediate neighbors may depend on a minor version.
> > Compatible changes are announced in the stream and easy to deploy; incompatible changes require agreement before the stream starts, so they are expensive.
> > The API lesson is to make changes additive and discoverable (new link relations, new media type parameters, new fields clients ignore) and to reserve a new major version, whether in the URL or a media type, for the incompatible kind.
> > RFC 9205 Section 4.16 lists the same options for incompatible changes.
> >
> > Follow-up: Why does putting a version in the URL contradict Fielding's rule 4, and when is the contradiction acceptable?

## Related

Prerequisites: [[History-of-HTTP-From-HTTP-0-9-and-RFC-2616-to-RFC-9110-9114-and-RFC-10008]]

Next: [[The-Enterprise-RPC-Cycle-CORBA-XML-RPC-SOAP-WSDL-and-What-gRPC-Learned]]

See also: [[REST-APIs]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]], [[Fieldings-Dissertation-and-the-Six-Constraints-of-REST]], [[Richardson-Maturity-Model-HATEOAS-and-Web-Linking-RFC-8288]], [[HTTP-Method-Semantics-Safety-and-Idempotency-Invariants]], [[Annotated-Primary-Source-Reading-Canon-for-Distinguished-API-Engineers]], [[History-of-JSON-JSON-Schema-and-the-OpenAPI-Specification-Swagger-to-3-2]], [[API-Versioning-Strategies-URI-Header-Media-Type-and-Channel-AIP-185]], [[Problem-Details-for-HTTP-APIs-RFC-9457]], [[Architectural-Paradigm-Selection-REST-vs-gRPC-vs-GraphQL-vs-JSON-RPC-vs-Events]]

- Lab: `labs/tests/f23_history_and_primary_sources/test_reading_fieldings_2000_dissertation_why_rest_was_written_for_the_web_and_where_json_apis_diverged.py`

## Further reading

- [Fielding dissertation, Chapter 5 (REST)](https://ics.uci.edu/~fielding/pubs/dissertation/rest_arch_style.htm): the derivation, the four interface constraints in Section 5.1.5, and the application-state model in Section 5.3.3.
- [Fielding dissertation, Chapter 6 (Experience and Evaluation)](https://ics.uci.edu/~fielding/pubs/dissertation/evaluation.htm): Sections 6.3 and 6.5 are where REST meets HTTP and where "HTTP is not RPC" is argued.
- [Fielding dissertation, Chapter 3 (Network-based Architectural Styles)](https://ics.uci.edu/~fielding/pubs/dissertation/net_arch_styles.htm): the style catalogue and the placement of distributed objects.
- [Fielding dissertation, Chapter 4 (Designing the Web Architecture)](https://ics.uci.edu/~fielding/pubs/dissertation/web_arch_domain.htm): the requirements that justify the constraints.
- [REST APIs must be hypertext-driven](https://roy.gbiv.com/untangled/2008/rest-apis-must-be-hypertext-driven): the six rules and the comment thread where the missing media-type detail is acknowledged.
- [RFC 9110, HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.html): Sections 3, 9.1, 9.2, and 10.2.2 are the normative form of what Chapter 6 argued.
- [RFC 9205, Building Protocols with HTTP](https://www.rfc-editor.org/rfc/rfc9205.html): the IETF's guidance for HTTP-based APIs, including links, discovery, and versioning.
- [RFC 8288, Web Linking](https://www.rfc-editor.org/rfc/rfc8288.html): the format-independent link model and the `Link` header field.
- [RFC 8259, JSON](https://www.rfc-editor.org/rfc/rfc8259.html): shows what the format does and does not define, the root of the divergence.
- [RFC 9457, Problem Details for HTTP APIs](https://www.rfc-editor.org/rfc/rfc9457.html): the standard error representation that replaces `200`-with-`error` tunnelling.
- [Richardson Maturity Model (Fowler)](https://martinfowler.com/articles/richardsonMaturityModel.html): the popular ladder and its caveat about Fielding's view.
- [OpenAPI 3.1.0, Link Object](https://spec.openapis.org/oas/v3.1.0.html): the design-time counterpart to runtime links.
