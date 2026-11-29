---
type: pattern
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://jsonapi.org/format/"
  - "https://docs.stripe.com/expand"
  - "https://www.rfc-editor.org/rfc/rfc3986.html"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9457.html"
  - "https://docs.oasis-open.org/odata/odata/v4.01/odata-v4.01-part2-url-conventions.html"
  - "https://docs.sqlalchemy.org/en/21/orm/queryguide/relationships.html"
  - "https://docs.github.com/en/graphql/overview/rate-limits-and-query-limits-for-the-graphql-api"
  - "https://www.sqlite.org/limits.html"
  - "https://docs.djangoproject.com/en/5.2/ref/models/querysets/"
  - "https://raw.githubusercontent.com/graphql/dataloader/main/README.md"
  - "https://api-security.owasp.org/editions/2023/en/0xa4-unrestricted-resource-consumption"
  - "https://www.rfc-editor.org/rfc/rfc3986.txt"
  - "https://www.rfc-editor.org/rfc/rfc9110.txt"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa3-broken-object-property-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa1-broken-object-level-authorization/"
  - "https://www.postgresql.org/docs/18/queries-table-expressions.html"
  - "https://github.com/advisories/GHSA-rjg2-95x7-8qmx"
  - "https://github.com/advisories/GHSA-9xg4-3qfm-9w8f"
---

# Compound Documents and Resource Expansion (?include= / expand[]) Without N+1 Query Explosions

> [!summary] Claim
> An expansion parameter is a request to run a query plan, so parse it into a validated tree, bound the tree by depth, path count, and worst-case rows before touching the database, and compile it to one batched query per edge so the query count is the number of edges and never the number of rows.

Part of [Pagination Filtering and Query Patterns](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: `expand[]=customer` (Stripe) and `include=customer` (JSON:API) name edges of a resource graph; the server parses them into a tree and loads each edge with one batched `SELECT ... WHERE fk IN (...)` (`selectinload`), so queries = 1 + edges.
- Contract: the expandable edges, the depth limit, and the unknown-path behavior (`400`) are part of the API; JSON:API additionally requires full linkage and exactly one resource object per `type` and `id` in `included`.
- Trap: the cost is hidden in the parameter - lazy loading gives N+1 queries, `joinedload` on two collections gives a cartesian product (200 rows instead of 100 in the lab), and an unbounded to-many edge gives page size x fan-out rows.
- Portability: the 37 lab tests pass on the workspace CPython 3.14.6 with SQLAlchemy 2.1.8 (re-run in verification), and the drafter reports the same on CPython 3.12.13, 3.13.18, 3.14.10, 3.15.2 and SQLAlchemy 2.0.57; 3.15t (free-threaded) could not be installed (see Portability).
- Do not use it when clients need arbitrary graph shapes or per-edge filtering and paging; that is the point where a separate endpoint, a BFF, or GraphQL is the better tool.

## Mental model

```mermaid
flowchart LR
    Q["Query string<br/>expand[]=data.lines.data.product<br/>or include=lines.product"] --> P["parse_expand<br/>alphabet, length, count"]
    P --> V["walk edge schema<br/>unknown: 400<br/>scope: 403<br/>depth: 400"]
    V --> T["ExpandTree<br/>lines -> product"]
    T --> C["check_cost<br/>worst-case rows"]
    C --> L["loader_options<br/>selectinload per edge<br/>cap + 1 per to-many"]
    L --> D[("SELECT ... IN<br/>one per edge, 500 ids per chunk")]
    D --> S{"serialize"}
    S --> I["inline: id or object<br/>(Stripe)"]
    S --> J["compound: data + included<br/>deduped by type and id<br/>(JSON:API)"]
```

The query string is untrusted text, so the first two boxes turn it into a tree whose every node is an edge the schema allows for this caller.
The tree, not the string, is what the rest of the system sees: `check_cost` multiplies fan-out over it before any query runs, and `loader_options` turns each root-to-leaf path into one option chain.
The database is then hit once per edge (more only when an `IN` list exceeds 500 ids), and the loaded object graph is rendered in one of two shapes: the Stripe shape replaces an id with the object in place, the JSON:API shape keeps resources flat in `included` and links them by `type` and `id`.

## How it works

### 1. The parameter on the wire

A query component is `*( pchar / "/" / "?" )` and `pchar` does not contain `[` or `]`, which are `gen-delims` (RFC 3986 Section 3.4, Section 3.3, Section 2.2).
So `expand[]=customer` is not strictly valid; the strict form is `expand%5B%5D=customer`.
JSON:API says the same about its examples: the unencoded brackets are shown "simply for readability" and "should be percent-encoded" in practice (JSON:API 1.1 "Sparse Fieldsets", note).
Starlette parses the raw query with `urllib.parse.parse_qsl(value, keep_blank_values=True)` (starlette 1.10.0 starlette/datastructures.py, `QueryParams.__init__`), which percent-decodes names, so both spellings reach the handler as the key `expand[]`.
Two consequences are tested in the lab: `?expand=data.customer` (no brackets) is a different key and is silently ignored, and `keep_blank_values=True` means `?include=` arrives as the empty string rather than vanishing, which is how JSON:API's "an empty value indicates that no related resources should be returned" can be honored (JSON:API 1.1 "Inclusion of Related Resources").

Four real grammars solve the same problem:

| System | Syntax | Path separator | Cycle handling | Unsupported path |
|---|---|---|---|---|
| Stripe v1 | repeated `expand[]=a.b`, `data` keyword to enter a list | `.` | depth cap of four properties | not stated on the expand page |
| JSON:API 1.1 | one `include=a.b,c` | `.` | server-defined | MUST be `400 Bad Request` |
| OData 4.01 | `$expand=A/B,C($filter=...)` | `/` | `$levels=n` or `max` | no status code given in Section 5.1.3 |
| GraphQL | selection set | nesting | query depth and node limits | validation error |

Stripe: "Expansions have a maximum depth of four levels", and "You can use the data keyword in any position in an expand string to move the expand cursor into the list" (docs.stripe.com/expand, as of 2026-11).
JSON:API: "If a server is unable to identify a relationship path or does not support inclusion of resources from a path, it MUST respond with 400 Bad Request", and an endpoint that does not support `include` MUST `400` any request that carries it (JSON:API 1.1 "Inclusion of Related Resources").
OData: the value of `$expand` is a comma-separated list of expand items, a path uses `/`, and cyclic navigation properties "can be recursively expanded using the special `$levels` option", and "A `$levels` option with a value of 1 specifies a single expand with no recursion" (OData 4.01 URL Conventions Section 5.1.3).
GitHub's GraphQL API bounds the same thing differently: `first` or `last` must be within 1-100 on every connection and a call "cannot request more than 500,000 total nodes" (GitHub Docs, "Rate limits and query limits for the GraphQL API", Node limit, as of 2026-11).

### 2. Parse and validate into a tree

The lab does not trust the string at any point.
Every path is checked before it is walked (the excerpt is lines 222-254 of the implementation, verbatim):

```python
def _add_path(
    tree: ExpandTree,
    path: str,
    style: Style,
    root: str,
    is_list: bool,
    scopes: frozenset[str],
    budget: ExpandBudget,
) -> None:
    segments = path.split(".")
    if len(path) > budget.max_path_length or not all(SEGMENT.fullmatch(s) for s in segments):
        raise ExpandError(400, "invalid_expand", f"malformed path {path[:40]!r}")
    node = tree
    rtype = root
    on_list = is_list and style == "stripe"
    depth = 0
    for seg in segments:
        if on_list:
            if seg != LIST_KEYWORD:
                raise ExpandError(400, "unknown_expand", f"{path!r}: expected {LIST_KEYWORD!r}")
            on_list = False
            continue
        edge = EDGES[rtype].get(seg)
        if edge is None:
            raise ExpandError(400, "unknown_expand", f"{path!r}: {seg!r} is not expandable")
        if edge.scope is not None and edge.scope not in scopes:
            raise ExpandError(403, "expand_forbidden", f"{path!r} needs scope {edge.scope}")
        depth += 1
        if depth > budget.max_depth:
            raise ExpandError(400, "expand_too_deep", f"{path!r} exceeds depth {budget.max_depth}")
        node = node.setdefault(seg, {})
        rtype = edge.target
        on_list = edge.many and style == "stripe"
```

Order matters and is deliberate:

1. Count: more than `max_paths` (8) paths is `400 too_many_expansions` before any per-path work, so a request with 50,000 repeated `expand[]` values is refused after one list copy and one `len` in the lab code; Starlette has already parsed all 50,000 pairs by then, so a cap on query string size belongs in front of the framework too.
2. Shape: the path must be at most 100 characters and every segment must match `[a-z][a-z0-9_]{0,31}`, so there is no way to smuggle an operator, a quote, or an attribute name outside the schema into later code.
3. Walk: each segment must be an edge of the current resource type in the schema, else `400 unknown_expand`.
   The edge name is looked up in a dict; it is never used with `getattr` on a model, so `__class__` or a column name is simply unknown.
4. Authorization: an edge with a `scope` that the token lacks is `403 expand_forbidden` (RFC 9110 Section 15.5.4: "understood the request but refuses to fulfill it").
   The check is per edge, including a middle edge of a long path, because `customer.referrer` must not leak through a caller who only holds `payments:read`.
5. Depth: the (depth + 1)-th edge is `400 expand_too_deep`.
   The `data` keyword in the Stripe style moves the cursor into a list and is not an edge, so `lines.data.product` has depth 2.
   Whether Stripe counts `data` toward its limit is not stated: the page says an `expand` string "can contain no more than four properties" and introduces `data` as a keyword, so not counting it is the reading closest to the text, and it is a lab decision, not a documented Stripe rule.
The schema has a cycle (`customer.referrer` is a `customer`), so the depth cap is what bounds the tree; the 100-character length limit alone would still admit `customer` followed by ten `referrer` hops.

Duplicate and prefix paths merge into one tree (`lines` plus `lines.data.product` is one `lines` node with a `product` child), which is why `edge_count` is the number of queries and not the number of paths.
`400` is RFC 9110 Section 15.5.1.
Errors are `application/problem+json` with `type` `about:blank` and a `title` equal to the status phrase, as RFC 9457 Section 4.2.1 asks ("the title SHOULD be the same as the recommended HTTP status phrase for that code"), plus an extension member `code`, which Section 3.2 permits.

### 3. Bound the cost before running anything

A tree is a query plan, so it has a price.
`worst_case_rows` multiplies fan-out down each path: a to-one edge keeps the parent count, a to-many edge multiplies it by the edge `cap`.
For 100 invoices with `customer` and `lines.data.product` the bound is 100 + 100 + 100 x 10 + 100 x 10 = 2,200 rows, which is over the lab's `max_rows` of 2,000, so the request is `400 expansion_too_expensive` and the lab test asserts that zero queries were issued.
At `limit=90` the bound is 1,980 and the request runs.
This is the same arithmetic GitHub documents for its node limit: 50 repositories, each with 10 issues, is `50 + 50 x 10 = 550` nodes against a 500,000 cap (GitHub Docs, Node limit, "Simple query").
OWASP lists "Number of records per page to return in a single request-response" and "Number of operations to perform in a single API client request" among the limits whose absence makes an API vulnerable to unrestricted resource consumption (OWASP API4:2023).
Expansion multiplies both, so the budget has to be on the product, not on `limit` alone.

### 4. Compile the tree to loader options

Each root-to-leaf path becomes one SQLAlchemy option chain and SQLAlchemy merges shared prefixes (excerpt, lines 299-324):

```python
def loader_options(tree: ExpandTree, strategy: Strategy = "selectin") -> list[Any]:
    """One option chain per root-to-leaf path; SQLAlchemy merges shared prefixes.

    ``lazy`` is the N+1 baseline: each edge becomes a lazy load, one query per parent.
    Measured on SQLAlchemy 2.1.8: loader options are sticky per instance, so a customer the
    identity map already holds from another path keeps that path's ``lazy='raise'`` referrer.
    """
    options: list[Any] = []

    def walk(sub: ExpandTree, rtype: str, chain: Any) -> None:
        for name, children in sub.items():
            edge = EDGES[rtype][name]
            if strategy == "selectin":
                attr = edge.attr.and_(_capped(edge)) if edge.many else edge.attr
                step = selectinload(attr) if chain is None else chain.selectinload(attr)
            elif strategy == "joined":
                step = joinedload(edge.attr) if chain is None else chain.joinedload(edge.attr)
            else:
                step = lazyload(edge.attr) if chain is None else chain.lazyload(edge.attr)
            if children:
                walk(children, edge.target, step)
            else:
                options.append(step)

    walk(tree, "invoice", None)
    return options
```

Three strategies are in the lab so the numbers can be compared:

- `selectin` (default).
  It emits one `SELECT` per edge: `WHERE child.parent_id IN (...)` for a collection, and for a simple many-to-one `WHERE target.id IN (...)` built from the parents' foreign key values, with no join (SQLAlchemy "Select IN loading").
  It emits "a SELECT for up to 500 parent primary key values at a time" (same page), which in the installed source is the class attribute `_SelectInLoader._chunksize = 500` (sqlalchemy 2.1.8 sqlalchemy/orm/strategies.py, `_SelectInLoader`, consumed by `_load_via_parent` and `_load_via_child`).
  Since 2.1.0b3 a per-option `selectinload(attr, chunksize=n)` overrides it (sqlalchemy 2.1.8 sqlalchemy/orm/strategy_options.py, `selectinload`; read by `_SelectInLoader._set_chunksize`).
  The lab proves it: 1,200 invoices with `payments` expanded issue 1 + ceil(1200 / 500) = 4 queries.
- `joined`.
  One statement, but a collection edge multiplies rows by its cardinality and two sibling collections multiply each other (measured below).
  When the statement has `LIMIT`, SQLAlchemy first wraps it in a subquery so the limit applies to parents (SQLAlchemy "Joined Eager Loading": "the completed statement is first wrapped inside a subquery").
- `lazy`.
  The N+1 baseline: one query per parent per edge.
  The one exception is a simple many-to-one whose target is already in the `Session` identity map, which is resolved locally (SQLAlchemy "Lazy Loading": "lazy loading may be able to refer to these objects locally without emitting as many SELECT statements as there are parent objects").
  The lab's lazy test counts exactly this: 30 invoices, 2 lines each, 4 distinct products is 1 + 30 + 4 = 35 queries, not 1 + 30 + 60.

The safety net is on the mapping, not in the option list: every relationship is `lazy="raise"`.
A path that the tree did not name cannot silently turn into a query; touching it raises `InvalidRequestError: ... is not available due to lazy='raise'` (sqlalchemy 2.1.8 sqlalchemy/orm/strategies.py, `_LazyLoader._invoke_raise_load`).
SQLAlchemy documents the same idea as `raiseload()`: "this loader strategy replaces the behavior of lazy loading with an informative error being raised" (SQLAlchemy "Preventing unwanted lazy loads using raiseload").
The lab test `test_relationship_outside_the_tree_raises_instead_of_issuing_a_query` asserts both the exception and that the query counter did not move.

Observed limitation, and documented upstream: loader options are "sticky" to specific object instances (SQLAlchemy "Relationship Loading Techniques", note on lazy-loaded collections), and a lazy many-to-one whose target is already in the identity map returns that instance without loading it.
Re-run on 2.1.8 with `customer.referrer` over invoices 1 to 6 and 3 customers: invoices whose customer was loaded by the lazy load work, but invoices 3 and 6 point at customer 1, which the identity map already holds as the leaf `referrer` of customer 2, so its own `referrer` keeps the mapping's `lazy='raise'` and raises.
The lazy baseline is therefore only measured on paths where no object reappears at a different position of the tree.

### 5. Bound each to-many edge: fetch `cap + 1`, report `has_more`

An unbounded collection under a page is the real explosion: 100 invoices x 10,000 lines is a million rows.
Stripe's answer is a list envelope with a bounded inline page: `{"object": "list", "data": [...], "has_more": false}`.
The lab reproduces it and makes the loader enforce the bound, not just the serializer (excerpt, lines 287-296):

```python
def _capped(edge: Edge) -> ColumnElement[bool]:
    """Rows whose rank within their parent is at most ``cap + 1`` (one extra proves has_more)."""
    if edge.child_fk is None or edge.child_pk is None:
        raise ValueError("a to-many edge needs child_fk and child_pk")
    rank = func.row_number().over(partition_by=edge.child_fk, order_by=edge.child_pk)
    ranked = select(edge.child_pk.label("pk"), rank.label("rn")).subquery()
    keep: ColumnElement[bool] = edge.child_pk.in_(
        select(ranked.c.pk).where(ranked.c.rn <= edge.cap + 1)
    )
    return keep
```

`selectinload(Invoice.lines.and_(criterion))` adds the ranking criterion to the per-edge `SELECT`, so each parent contributes at most `cap + 1` rows and the extra row is the proof that more exist.
Measured: 6 invoices with 25 lines each load `6 + 6 x 11 = 72` rows with the cap and `6 x 25 = 150` with `joinedload` (the test asserts `rows == n + n * 11` and `n * 25`).
The boundary is tested at 9, 10, and 11 children: `has_more` is false, false, true.

Caveat, measured: the ranking subquery is uncorrelated and carries no predicate on the parent ids.
The lab's own statement for `lines` on SQLAlchemy 2.1.8 is `WHERE invoice_lines.invoice_id IN (?) AND invoice_lines.id IN (SELECT anon_1.pk FROM (SELECT invoice_lines.id AS pk, row_number() OVER (PARTITION BY invoice_lines.invoice_id ORDER BY invoice_lines.id) AS rn FROM invoice_lines) AS anon_1 WHERE anon_1.rn <= ?)`, with parameters `(1, 11)`, so the outer `IN` list cannot narrow the ranked set.
I ran that statement on a throwaway PostgreSQL 18.7 cluster (Homebrew, macOS arm64, 10,000 invoices, 200,000 lines, `ANALYZE`d, `EXPLAIN (ANALYZE, TIMING OFF)`, one run for 5 parent ids): the plan's `WindowAgg` reads all 200,000 rows through an `Incremental Sort` and keeps 110,000 under its run condition `row_number() <= 11`, then a `Hash Right Semi Join` returns the 55 wanted rows, in 50.2 ms.
The same 5 ids without the cap are one bitmap index scan returning 100 rows (0.03 ms), and the per-parent alternative `FROM (VALUES ...) p(id) CROSS JOIN LATERAL (SELECT id FROM invoice_lines WHERE invoice_id = p.id ORDER BY id LIMIT 11)` is a nested loop over 5 index lookups returning 55 rows (0.04 ms).
`LATERAL` evaluates its subquery once per row of the preceding FROM item (PostgreSQL 18 documentation, "LATERAL Subqueries"), which is why it can use the per-parent index.
So the lab's cap is correct but its cost grows with the table, not with the page; a production schema on PostgreSQL should use the `LATERAL` form (or a per-parent `LIMIT` loader).
Single run on one dataset: read the ratio (about three orders of magnitude here), not the milliseconds; I did not run SQLite or MySQL plans.
The remainder of a capped collection is reached through its own paginated endpoint; in JSON:API a to-many relationship object "MAY also contain pagination links under the links member", and those links "MUST paginate the relationship data, not the related resources" (JSON:API 1.1 "Relationships" and "Pagination").

### 6. Two response shapes

Inline (Stripe): an unexpanded to-one edge is the id string read from the foreign key column without loading anything; an expanded edge is the object; a to-many edge is absent unless requested ("includable").
Stripe states why the id is the default: "effectively replacing the object ID with all its properties and values", and in its TypeScript SDK the field type is `string | Foo` (docs.stripe.com/expand).
The cost of that union is on every consumer; the lab keeps it because it is the contract of the thing it models.

Compound (JSON:API): `data` holds the primary resource objects and `included` holds everything else, flat.
Four rules from the specification drive `serialize_compound` (excerpt, lines 393-434):

```python
def serialize_compound(primary: Sequence[Any], rtype: str, tree: ExpandTree) -> dict[str, Any]:
    """JSON:API shape: ``data`` plus a flat ``included`` array, one object per (type, id)."""
    included: dict[tuple[str, str], dict[str, Any]] = {}
    seen = {(rtype, ref(rtype, p)) for p in primary}

    def resource(obj: Any, kind: str, sub: ExpandTree) -> dict[str, Any]:
        rels: dict[str, Any] = {}
        for name, edge in EDGES[kind].items():
            if name not in sub:
                continue
            if edge.many:
                kids, more = _children(obj, name, edge)
                rel: dict[str, Any] = {"data": [_identifier(edge.target, k) for k in kids]}
                if more:
                    rel["meta"] = {"truncated": True}
                rels[name] = rel
                for kid in kids:
                    add(kid, edge.target, sub[name])
            else:
                target = getattr(obj, name)
                rels[name] = {"data": None if target is None else _identifier(edge.target, target)}
                if target is not None:
                    add(target, edge.target, sub[name])
        out: dict[str, Any] = {
            **_identifier(kind, obj),
            "attributes": {a: getattr(obj, a) for a in ATTRS[kind]},
        }
        if rels:
            out["relationships"] = rels
        return out

    def add(obj: Any, kind: str, sub: ExpandTree) -> None:
        key = (kind, ref(kind, obj))
        if key in seen:
            return  # a document holds one resource object per type and id
        seen.add(key)  # registered before the walk below, so a cycle terminates
        slot: dict[str, Any] = {}
        included[key] = slot  # reserve the position: parents precede their children
        slot.update(resource(obj, kind, sub))

    data = [resource(p, rtype, tree) for p in primary]
    return {"data": data, "included": list(included.values())}
```

- Full linkage: "Every included resource object MUST be identified via a chain of relationships originating in a document's primary data", and the note under "Inclusion of Related Resources" says a request for `comments.author` "should include comments as well", so asking for `lines.product` returns the lines too (JSON:API 1.1 "Compound Documents").
- Uniqueness: "A compound document MUST NOT include more than one resource object for each type and id pair".
  The `seen` set starts with the primary resources, so a primary resource never reappears in `included`, and it is filled before the walk, so a cycle terminates (`test_compound_document_terminates_and_dedupes_on_a_reference_cycle` makes customers 1 and 2 refer to each other).
- Linkage everywhere: each expanded relationship carries `data` as `null`, an identifier object, or an array of them (JSON:API 1.1 "Resource Linkage"); a cycle keeps its linkage even when the object is not repeated.
- Presence: if the client supplied `include`, the response MUST carry `included` even when it is empty, so `?include=` returns `"included": []`.

- Sparse fieldsets compose with `include` on the same resources: "If a client requests a restricted set of fields for a given resource type, an endpoint MUST NOT include additional fields in resource objects of that type in its response", and the section "applies to any endpoint that responds with resources as primary or included data" (JSON:API 1.1 "Sparse Fieldsets"; its example is `GET /articles?include=author&fields[articles]=title,body&fields[people]=name`).
  The lab does not implement `fields[TYPE]`; included resources are full attribute sets, which is why the principal's view pairs expansion with a read mask.

Truncating a to-many linkage array silently would be wrong for a client that trusts linkage, so the lab marks it with `meta: {"truncated": true}`.
That member is a lab convention, not a specification member.

### 7. Authorization is per edge and per row

An expanded edge is a read of another resource through your endpoint.
The lab applies two independent checks: the token scope on the edge (`customers:read` for `customer`) and a tenant criterion on the target entity, `with_loader_criteria(Customer, Customer.tenant_id == tenant_id)`, added to the root statement.
Test `test_expanded_edge_that_crosses_a_tenant_boundary_is_not_loaded` corrupts one row so that an invoice of tenant 1 points at a customer of tenant 2: with `customer` expanded the field is `null` under both `selectin` and `joined`, while the unexpanded response still shows the id `cus_3`.
The second half is the point: a foreign key that crosses an ownership boundary is already a data bug, and expansion is where it turns into a disclosure (OWASP API1:2023 and API3:2023 describe the object-level and property-level versions of the same failure).

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Stripe maximum expansion depth | 4 levels | docs.stripe.com/expand (as of 2026-11) |
| GitHub GraphQL `first` / `last` range | 1-100 | GitHub Docs, Node limit (as of 2026-11) |
| GitHub GraphQL total nodes per call | 500,000 | GitHub Docs, Node limit (as of 2026-11) |
| `selectinload` ids per `IN` chunk | 500 (default; `chunksize=` since 2.1.0b3) | SQLAlchemy docs "Select IN loading"; `_SelectInLoader._chunksize` in 2.1.8 |
| SQLite host parameters | 999 before 3.32.0, 32766 after | sqlite.org/limits.html, `SQLITE_MAX_VARIABLE_NUMBER` |
| Lab depth, paths, path length, rows | 3, 8, 100 chars, 2,000 | `ExpandBudget` defaults in the lab |
| Lab inline cap per to-many edge | 10 (loads 11) | `Edge.cap` in the lab |
| Worst-case rows, 100 invoices, `customer` + `lines.product` | 2,200 | `worst_case_rows`, asserted in the test |
| Cap subquery vs `LATERAL`, 5 of 10,000 invoices, 200,000 lines | 50.2 ms (ranks all rows) vs 0.04 ms | PostgreSQL 18.7, macOS 27.3 arm64, `EXPLAIN (ANALYZE, TIMING OFF)`, one run, measured 2026-11-29 |

Measured in the lab with `uv run --frozen python` (CPython 3.14.6, SQLAlchemy 2.1.8, SQLite 3.53.1, macOS 27.3 arm64, file database, tree `lines.product` + `payments`, 5 lines and 4 payments per invoice, 8 products, median of 5 runs, serialization included; re-run in verification on 2026-11-29, query and row counts identical to the draft, times replaced):

| Invoices | Strategy | Queries | Rows returned | Median ms |
|---|---|---|---|---|
| 10 | selectin | 4 | 108 | 1.6 |
| 10 | joined | 1 | 200 | 1.1 |
| 10 | lazy | 29 | 108 | 3.0 |
| 100 | selectin | 4 | 1,008 | 5.9 |
| 100 | joined | 1 | 2,000 | 10.1 |
| 100 | lazy | 209 | 1,008 | 23.3 |
| 1,000 | selectin | 6 | 10,008 | 65.8 |
| 1,000 | joined | 1 | 20,000 | 104.6 |
| 1,000 | lazy | 2,009 | 10,008 | 230.9 |

Reading the table:

- `selectin` queries are 1 + 3 edges = 4 until 1,000 invoices, where `lines` and `payments` each need two 500-id chunks: 1 + 2 + 2 + 1 = 6.
- `joined` is 1 query but returns N x 5 x 4 rows because `lines` and `payments` are sibling collections; `selectin` returns N + 5N + 4N + products.
- `lazy` is 1 + N + N + 8 = 2,009 at N = 1,000.
- The millisecond column is an in-process SQLite file with no network hop, so it understates the cost of every extra round trip; the query and row counts are the portable numbers, the times are not.
  I did not measure a client-server database.

## Portability

| Axis | Result | Proof |
|---|---|---|
| CPython 3.12.16 (matrix pin) | not run | not installed on this machine; the closest build is 3.12.13 in the next row |
| CPython 3.12.13 | 37 passed | drafter: `uv run --frozen --python <3.12.13>` with its own environment; not re-run in verification (lab matrix paused) |
| CPython 3.13.18 | 37 passed | drafter, same, Homebrew build; not re-run in verification |
| CPython 3.14.10 | 37 passed | drafter, same, Homebrew build; not re-run in verification |
| CPython 3.14.6 (workspace `.venv`) | 37 passed | default `uv run --frozen pytest`, re-run in verification |
| CPython 3.15.2 | 37 passed | drafter, same, Homebrew build; not re-run in verification |
| CPython 3.15.2t (matrix pin, free-threaded) | not run | the installed free-threaded build is 3.15.0b3; `uv run --frozen` failed with "`psycopg-binary==3.3.8` can't be installed because it doesn't have a source distribution or wheel for the current platform" |
| SQLAlchemy 2.1.8 and 2.0.57 | 37 passed on each | 2.1.8 re-run in verification; 2.0.57 drafter only, `--no-group sqlalchemy21 --group sqlalchemy20` on 3.14.6 |
| Uvicorn, Hypercorn, Granian | not applicable, not run | all logic sits above ASGI; tests use `httpx.ASGITransport` in-process |
| HTTP/1.1, HTTP/2, HTTP/3 | not run | the query component is defined by RFC 3986 Section 3.4 independently of the HTTP version |
| PostgreSQL 18.7 (plan check of the cap subquery only) | measured once | see "Bound each to-many edge"; the 37 tests run on SQLite and not on PostgreSQL |
| Debian Trixie, Alpine musl containers | not run | containers are paused for this draft |

Behavior that differs by implementation rather than by this lab:

- Percent-encoding of `[` and `]` varies between HTTP clients and proxies, and Starlette decodes both forms to the same key; a server on a framework that does not decode names would see `expand%5B%5D` as a different parameter.
  That is why the Stripe-style parser must be fed from a decoded multi-map and not from the raw string.
- Other ORMs expose the same two strategies under other names: Django's `select_related` is limited to single-valued relationships, while `prefetch_related` "does a separate lookup for each relationship, and does the 'joining' in Python" (Django 5.2 QuerySet reference).
- `DataLoader` solves the same N+1 for GraphQL resolvers by coalescing keys into a batch function (graphql/dataloader README, "Batching"); it does not bound depth or fan-out, so it needs the same budget.

## Worked example

The implementation is [implementation](../labs/src/api_labs/f05_pagination_filtering_and_query_patterns/subresource_expansion.py) (649 lines: models, edge schema, parser, budget, loader compiler, two serializers, query counter, Starlette app) and the test is [test](../labs/tests/f05_pagination_filtering_and_query_patterns/test_subresource_expansion_and_include_directives.py) (37 tests, every one `@pytest.mark.unit`).
The excerpts above are verbatim line ranges of the implementation.
The edge schema is the single source of truth; this excerpt of it is verbatim (lines 122-149):

```python
EDGES: Final[Mapping[str, Mapping[str, Edge]]] = {
    "invoice": {
        "customer": Edge(Invoice.customer, "customer", fk="customer_id", scope="customers:read"),
        "lines": Edge(
            Invoice.lines,
            "line",
            many=True,
            child_fk=InvoiceLine.invoice_id,
            child_pk=InvoiceLine.id,
            cap=10,
        ),
        "payments": Edge(
            Invoice.payments,
            "payment",
            many=True,
            child_fk=Payment.invoice_id,
            child_pk=Payment.id,
            cap=10,
            scope="payments:read",
        ),
    },
    "customer": {
        "referrer": Edge(Customer.referrer, "customer", fk="referrer_id", scope="customers:read"),
    },
    "line": {"product": Edge(InvoiceLine.product, "product", fk="product_id")},
    "product": {},
    "payment": {},
}
```

The two endpoints that share it (simplified excerpt of `create_app`; the full handlers also build the problem responses):

```python
def stripe_list(request):
    tenant, scopes = _caller(request)
    limit = _limit(request.query_params.get("limit"))
    tree = parse_expand(request.query_params.getlist("expand[]"),
                        style="stripe", is_list=True, scopes=scopes, budget=budget)
    check_cost(tree, "invoice", limit, budget)          # no query has run yet
    with Session(engine) as session:
        ids = page_ids(session, tenant, limit)           # page first, expand second
        rows = load_invoices(session, ids, tree, tenant_id=tenant)
        return JSONResponse({"object": "list",
                             "data": [serialize_inline(r, "invoice", tree) for r in rows],
                             "has_more": len(ids) == limit})
```

The page is selected on its own and the expansion is loaded for exactly those ids, so `LIMIT` applies to invoices and never to joined rows (see the keyset notes linked below for how the page itself is chosen).

Captured run (workspace `.venv`, CPython 3.14.6, macOS 27.3 arm64, from `labs/`):

```text
$ uv run --frozen pytest tests/f05_pagination_filtering_and_query_patterns/test_subresource_expansion_and_include_directives.py -q
.....................................                                    [100%]
37 passed in 0.51s
```

Other legs of the same test file, each run once by the drafter in its own environment and not re-run in verification: CPython 3.12.13, 3.13.18, 3.14.10, and 3.15.2 each reported `37 passed` (1.20s, 1.31s, 1.32s, 1.38s), and the SQLAlchemy 2.0.57 leg reported `37 passed in 0.83s`.
`uv run --frozen ruff format --check`, `ruff check`, `mypy`, and `pyright` are clean on the two files of this lab (re-run once in verification); the drafter reports that the repository-wide `ruff` runs find issues only in other labs' files.

## Pitfalls

> [!warning] The parameter name is the contract and a typo is silent
> Trigger: the client sends `expand=data.customer` or `expand[0]=customer` while the server reads `expand[]`.
> Symptom: `200 OK` with `"customer": "cus_2"` as a bare id; nothing fails, the client then makes N follow-up requests.
> Fix: document the exact spelling, read it from a decoded multi-map, and decide deliberately whether unknown parameters are a `400` (JSON:API requires it for a parameter that "does not follow the naming conventions above, or the server does not know how to process it as a query parameter from this specification": "it MUST return 400 Bad Request", JSON:API 1.1 "Implementation-Specific Query Parameters"; an all-lowercase name such as `limit` breaks those conventions).
> The lab's `/jsonapi/invoices` does this (`unknown_parameter`) and `/v1/invoices` does not, and `test_bracket_and_percent_encoded_bracket_are_the_same_parameter` pins the silent behavior.

> [!warning] `joinedload` on two collections
> Trigger: `lines` and `payments` expanded together with `joinedload`.
> Symptom: one fast-looking query that returns 5 x 4 = 20 rows per invoice (200 rows for 10 invoices instead of 100); at 1,000 invoices 20,000 rows against 10,008.
> Fix: use `selectinload` for every to-many edge and keep `joinedload` for a single to-one edge under a bounded parent set.

> [!warning] Lazy loading in the serializer
> Trigger: a serializer walks `invoice.customer.name` and the relationship is lazy.
> Symptom: 1 + N queries that pass every unit test with 3 rows and fall over at 100 (SQLAlchemy documents this as the "N plus one problem", "for any N objects loaded, accessing their lazy-loaded attributes means there will be N+1 SELECT statements emitted").
> Fix: `lazy="raise"` on the mapping so the unit test fails on the first unexpanded access, and a query-count assertion on every expanding endpoint (`test_list_endpoint_expansion_costs_one_query_per_edge_at_any_page_size` asserts 4 queries at `limit` 5 and at 100).

> [!warning] Compounding an unbounded collection
> Trigger: `expand[]=data.lines` where one invoice has 40,000 lines.
> Symptom: one response of hundreds of megabytes and a worker out of memory; the `limit` of the page said 10.
> Fix: cap inline children per edge, load `cap + 1`, return `has_more` or a truncation marker, and price the cap into the budget (`worst_case_rows`).

> [!warning] Cycles in the schema
> Trigger: `customer.referrer.referrer.referrer...` on a self-referential edge.
> Symptom: a request that is valid at every step and unbounded as a whole; one query per level.
> Fix: a hard depth limit (Stripe 4, the lab 3), or an explicit `$levels` style recursion count as OData has (OData 4.01 Section 5.1.3); a visited-set in the serializer (JSON:API uniqueness) makes the output finite but does nothing for the query count.

> [!warning] Inline duplication versus compound overhead
> Trigger: choosing the compound shape on the belief that it is always smaller.
> Symptom: measured the other way for small resources.
> Fix: measure.
> In the lab, 50 invoices sharing 2 customers with 10-byte names (`customer 1`) produce a larger compound document than inline, 7,050 bytes against 6,908 (the `type`, `id`, `attributes`, and linkage envelope costs more than the repetition saves); with 400-byte names the compound document is 7,830 bytes against 26,408, under a third of the inline size (`test_compound_dedup_pays_off_only_when_the_shared_resource_outweighs_its_linkage`; byte counts measured once in verification, CPython 3.14.6).

> [!warning] A relation path in the query string is a trust boundary
> Trigger: a query parameter that lets the caller walk a relation (`populate`, `include`, `expand`, or a filter such as `where[updatedBy][...]`) is validated against the root resource only.
> Symptom: private columns of the related table become readable or testable through a public endpoint.
> Real incidents, all in filtering rather than expansion but the same failure: Strapi `@strapi/strapi` before 5.37.0, CVE-2026-27886 (GHSA-rjg2-95x7-8qmx, critical), where `where[updatedBy][resetPasswordToken][$startsWith]=a` on a public content type joined `admin_users` and acted as a boolean oracle for an admin reset token; and CVE-2023-34235 (GHSA-9xg4-3qfm-9w8f, `@strapi/database` and `@strapi/utils` up to 4.10.7), where the table-alias prefix `t1.password` bypassed the private-field filter protection.
> Fix: resolve each path segment through a schema whitelist, authorize every segment against the caller (the lab's per-edge `scope` and tenant criterion), and never forward a client string to a column or alias (the lab's `SEGMENT` alphabet and `EDGES` dict lookup).
> The lab covers the expansion half of this (`test_expanded_edge_that_crosses_a_tenant_boundary_is_not_loaded` and the scope tests); it has no filter parameter.

> [!warning] Expanded objects are not event payloads
> Trigger: reusing the expanded representation in webhooks or caches.
> Symptom: consumers depend on fields that never arrive.
> Fix: treat the unexpanded form as the canonical resource and expansion as a per-request view.
> Stripe documents the same split: webhook events cannot have properties auto-expanded, and "Objects sent in events are always in their minimal form" (docs.stripe.com/expand).

## Security and robustness

- Threat model: the caller controls a graph traversal.
  The attacks are resource exhaustion (OWASP API4:2023: depth, fan-out, and page size multiply), object and property disclosure through an edge the caller could not fetch directly (API1:2023, API3:2023), and parser abuse (huge, repeated, or malformed parameters).
- Validate before traversal: bounded count, bounded length, a strict segment alphabet, and an edge-name lookup in a schema dict.
  Never map a client string to an attribute, a column, or a relationship by `getattr` or string concatenation.
- Authorize per edge and per row.
  Scope on the edge decides whether the caller may use the shortcut; a row filter on the target (`with_loader_criteria`) decides what they may see through it.
  Test with deliberately inconsistent data, as the lab does.
- Enforce the budget before the first query and on the product (`worst_case_rows`), not on `limit` alone; return the same `400` for "too deep", "too many", and "too expensive" so the limits are discoverable but the error does not reveal data.
- Use `403` (RFC 9110 Section 15.5.4) for a known edge the caller may not expand and `400` for an unknown edge, and be aware that this distinguishes the two; if edge existence is itself sensitive, return one answer for both, as the read-mask lab in this folder does for hidden fields.
- Keep error bodies free of unvalidated input: `invalid_expand` echoes at most 40 characters of the offending path, `unknown_parameter` at most 40 characters of the parameter name (asserted with a 5,000-character name), and every other message echoes only paths that already passed the alphabet and length checks.
- Defense in depth: statement timeouts and a row cap at the database, because every limit above is application code.
- Caching: an expanded representation depends on more than one resource, so its `ETag` and invalidation must cover every included resource; the safe default is to treat expanded responses as uncacheable or key them on the full query string.
  This follows from the representation, not from a tested lab claim.

## The principal's view

The decision is whether the API exposes graph traversal at all, and if so who pays for it.
Choose expansion when the graph is small, mostly to-one, and the same few joins account for most client round trips: it removes latency from clients without introducing a query language, and the allowed edges stay a reviewed whitelist.
Choose a dedicated endpoint (or a read model) when a join is hot and fixed; a flat `GET /v1/invoices/{id}/summary` is cheaper to cache, authorize, and index than every client's variant of an expand string.
Choose GraphQL or a BFF when clients genuinely need arbitrary shapes; then the same budget (depth, node count, per-connection page bounds) is the product, as in GitHub's 500,000-node rule.
The organizational trade-off is contract surface: every expandable edge is a public promise with its own authorization, its own cost, and its own deprecation path.
Adding an edge is backward compatible; removing one, or lowering the depth cap, breaks clients that built on it, and the "id or object" union forces typed clients to branch on every expandable field forever.
Own the cost model centrally: each edge declares its cap and scope in one schema, and the budget is checked in one place, so a new edge cannot be added without a price.
Pair the feature with [[Sparse-Fieldsets-Partial-Responses-and-Read-Masks-AIP-157]] so the included resources are not full rows, and with a streaming or export path from [[Streaming-Exports-and-NDJSON-for-Unbounded-Collections]] for consumers who really need everything.

## Interview questions

> [!question] L5: What is the N+1 problem in an API that returns invoices with their customers, and how does `expand[]=data.customer` avoid it?
>
> > [!success]- Answer
> > Loading N invoices and then reading each invoice's `customer` lazily issues 1 query for the list and up to N more for the customers.
> > An expansion tree lets the server load the whole edge at once with `SELECT ... FROM customers WHERE id IN (...)`.
> > In the lab the list endpoint costs 4 queries at `limit=5` and at `limit=100`: the page ids, the invoices, the customers, and the payments.
> >
> > Follow-up: Why does a lazy many-to-one sometimes cost far less than N queries?

> [!question] L5: What must a JSON:API server do with `include=nope` where `nope` is not a relationship?
>
> > [!success]- Answer
> > It MUST respond `400 Bad Request` (JSON:API 1.1 "Inclusion of Related Resources").
> > The same holds for a path the server simply does not support, and for any `include` on an endpoint that does not support the parameter.
> > An empty value is valid and means no related resources, and the response still carries an `included` member.
> >
> > Follow-up: Which status would you return for a path that exists but that the caller may not expand, and what does that reveal?

> [!question] L5: Predict the output: a lab invoice has exactly 10 lines and `expand[]=lines` is requested with the default cap of 10.
> What are `len(data)` and `has_more`, and how many line rows does the database return for that invoice?
>
> > [!success]- Answer
> > `len(data)` is 10 and `has_more` is `false`, because the loader fetches `cap + 1` = 11 rows but only 10 exist, so the extra row that would prove more children is absent.
> > With 11 lines the same request returns 10 items and `has_more: true`; with 9 lines, 9 items and `false`.
> > The test `test_has_more_flips_exactly_when_children_exceed_the_cap` asserts all three cases.
> >
> > Follow-up: Why is fetching exactly `cap` rows not enough?

> [!question] L6: Predict the output: 1,200 invoices are loaded with only `payments` expanded using `selectinload`.
> How many SQL statements run, and why that number?
>
> > [!success]- Answer
> > Four: one for the invoices and ceil(1200 / 500) = 3 for the payments, because SQLAlchemy sends at most 500 parent keys per `IN` list by default (`_SelectInLoader._chunksize = 500`).
> > The lab asserts `queries == 1 + math.ceil(n / 500)`.
> > So "queries = 1 + edges" holds per chunk: it is 1 + edges x ceil(parents / 500) when every edge has about that many parents.
> >
> > Follow-up: Why is 500 a sensible chunk size, and what database limit does it stay far from?

> [!question] L6: Debug this API: `GET /v1/invoices?limit=3&expand=data.customer` returns `200 OK` with `"customer": "cus_2"` although the client asked for the customer.
> What is wrong, and what should the server do?
>
> > [!success]- Answer
> > The server reads the array parameter `expand[]`; `expand` without brackets is a different key and is ignored, so every edge stays an id.
> > The lab test `test_bracket_and_percent_encoded_bracket_are_the_same_parameter` shows `expand[]` and `expand%5B%5D` produce identical bodies and `expand` produces ids.
> > Fix the client, and fix the server to fail loudly: reject unknown query parameters with `400` as JSON:API requires, or at least log them, so a typo is not a silent `200`.
> >
> > Follow-up: What does RFC 3986 say about literal brackets in a query, and why do most servers accept them anyway?

> [!question] L6: Why is `joinedload` of two sibling collections worse than `selectinload`, and what is the exact row arithmetic in the lab?
>
> > [!success]- Answer
> > A join returns one row per combination of children, so `lines` (5) and `payments` (4) give 5 x 4 = 20 rows per invoice, 200 rows for 10 invoices.
> > `selectinload` runs one statement per edge and returns the sum: 10 + 50 + 40 = 100 rows.
> > Both produce identical serialized output (asserted), so only the cost differs, which is the SQLAlchemy loader-strategy contract: "the results don't change - only the number of SQL statements required".
> >
> > Follow-up: When is `joinedload` the right choice?

> [!question] L6: A compound document lists the same customer 20 times in `included`; which rule is broken and how do you prevent it, including with cycles?
>
> > [!success]- Answer
> > JSON:API requires that a compound document MUST NOT include more than one resource object for each `type` and `id` pair.
> > Key a dict by `(type, id)`, seed the seen-set with the primary resources, and register a resource before walking its children so a reference cycle terminates.
> > The lab test makes customers 1 and 2 refer to each other and checks that `included` lists each once while the linkage `data` still points back.
> >
> > Follow-up: Does deduplication help when the shared resources are small, and what does the lab measure?

> [!question] L7+: You must add `expand` to a public API next quarter; what do you decide and what do you refuse to ship?
>
> > [!success]- Answer
> > Ship a whitelist of edges with a declared cap, scope, and cost each, a depth cap (Stripe uses 4), a path-count cap, and a worst-case row budget checked before any query.
> > Refuse unbounded to-many expansion, `joinedload` for collections, lazy relationships in serializers, and any edge without its own authorization and tenant filter.
> > Commit to the compatibility rules: adding an edge is compatible, removing one or lowering depth is breaking, and the unexpanded id form stays canonical for events and caches.
> > Add a query-count assertion to every expanding endpoint so a regression is a test failure.
> >
> > Follow-up: How would you decide between this and GraphQL for the same clients?

> [!question] L7+: Two sibling collections and a cycle in one schema: how do you prove the cost of a request without running it?
>
> > [!success]- Answer
> > Treat the tree as a query plan: multiply fan-out down each path (`parents x cap` for to-many, `parents` for to-one) and sum over nodes, as `worst_case_rows` does and as GitHub documents for its node limit (50 repositories x 10 issues = 550 nodes).
> > Reject requests over the budget with `400` before querying; the lab asserts that zero queries ran.
> > The bound is an upper bound on loaded rows, not on database work: a window-function cap or a missing index can cost more than rows suggest, so also keep a statement timeout.
> >
> > Follow-up: Which part of the cost model is least trustworthy, and how would you measure it in production?

> [!question] L7+: A security review asks whether `expand[]=data.customer` can leak another tenant's customer; how do you answer with evidence?
>
> > [!success]- Answer
> > Not by reviewing the parser: by inconsistent data.
> > The lab corrupts a row so an invoice of tenant 1 points at a customer of tenant 2 and shows the expanded field is `null` under both `selectin` and `joined` because the target entity carries its own tenant criterion, while the unexpanded id still appears.
> > Also test the scope gate on a middle edge (`customer.referrer` with only `payments:read`) and decide what the id-only form should reveal.
> >
> > Follow-up: Which OWASP API risks does this map to, and which control is "defense in depth" rather than the primary one?

## Related

Prerequisites: [[Sparse-Fieldsets-Partial-Responses-and-Read-Masks-AIP-157]]

Next: [[Search-Endpoints-vs-List-Endpoints-and-Full-Text-Ranking]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/05-REST-API-Design]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/06-SQL-and-SQLAlchemy]], [[Keyset-Seek-Pagination-and-Composite-Tie-Breaker-Cursors]], [[Streaming-Exports-and-NDJSON-for-Unbounded-Collections]], [[Total-Count-Antipattern-and-Estimated-Counts]], [[Query-Parameter-Filtering-Brackets-RHS-Colon-and-Validation]]

- Lab: `labs/tests/f05_pagination_filtering_and_query_patterns/test_subresource_expansion_and_include_directives.py`

## Further reading

- [JSON:API 1.1, "Compound Documents" and "Inclusion of Related Resources"](https://jsonapi.org/format/): the normative `include`, full linkage, and uniqueness rules.
- [Stripe, Expanding responses](https://docs.stripe.com/expand): `expand[]`, the `data` keyword, the four-level depth limit, and webhook behavior.
- [OData 4.01 URL Conventions, Section 5.1.3 `$expand`](https://docs.oasis-open.org/odata/odata/v4.01/odata-v4.01-part2-url-conventions.html): path syntax, nested options, `$levels` for cyclic navigation.
- [RFC 3986 Section 3.4](https://www.rfc-editor.org/rfc/rfc3986.html): why `[` and `]` do not belong raw in a query.
- [RFC 9110 Sections 15.5.1 and 15.5.4](https://www.rfc-editor.org/rfc/rfc9110.html): `400` and `403` semantics.
- [RFC 9457 Section 4.2.1](https://www.rfc-editor.org/rfc/rfc9457.html): the `about:blank` problem type and its `title` rule.
- [SQLAlchemy, Relationship Loading Techniques](https://docs.sqlalchemy.org/en/21/orm/queryguide/relationships.html): `selectinload`, `joinedload`, `raiseload`, and the 500-key chunk.
- [GitHub GraphQL node limits](https://docs.github.com/en/graphql/overview/rate-limits-and-query-limits-for-the-graphql-api): a published cost model built on multiplied fan-out.
- [OWASP API Security Top 10 2023: API1, API3, API4](https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/): the threat classes expansion touches.
- [SQLite limits](https://www.sqlite.org/limits.html): the host-parameter ceiling that bounds an `IN` list.
- [graphql/dataloader README](https://raw.githubusercontent.com/graphql/dataloader/main/README.md): batching as the resolver-level answer to the same problem.
