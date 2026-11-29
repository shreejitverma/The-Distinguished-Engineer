"""Resource expansion (Stripe ``expand[]``) and compound documents (JSON:API ``include``).

One edge schema drives everything: it validates the request paths into a tree, bounds the
tree by depth, path count and worst-case row cost, turns the tree into SQLAlchemy loader
options (``selectinload`` by default, so the query count is the number of edges, never the
number of rows), and serializes the loaded graph in either shape.
Relationships are ``lazy="raise"``: a path the tree did not request cannot silently issue
a query, so a missing loader option is a test failure and never a hidden N+1.
"""

from __future__ import annotations

import re
from contextlib import contextmanager
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Any, Final, Literal

from sqlalchemy import (
    ColumnElement,
    ForeignKey,
    create_engine,
    event,
    func,
    select,
)
from sqlalchemy.orm import (
    DeclarativeBase,
    Mapped,
    QueryableAttribute,
    Session,
    joinedload,
    lazyload,
    mapped_column,
    relationship,
    selectinload,
    with_loader_criteria,
)
from starlette.applications import Starlette
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

if TYPE_CHECKING:
    from collections.abc import Generator, Mapping, Sequence

    from sqlalchemy.engine import Engine
    from sqlalchemy.engine.interfaces import DBAPICursor, ExecutionContext
    from starlette.requests import Request

# ---------------------------------------------------------------- storage model


class Base(DeclarativeBase):
    pass


class Customer(Base):
    __tablename__ = "customers"
    id: Mapped[int] = mapped_column(primary_key=True)
    tenant_id: Mapped[int]
    name: Mapped[str]
    referrer_id: Mapped[int | None] = mapped_column(ForeignKey("customers.id"))
    # Self-referential: the schema has a cycle, so only the depth budget bounds expansion.
    referrer: Mapped[Customer | None] = relationship(remote_side=[id], lazy="raise")


class Product(Base):
    __tablename__ = "products"
    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str]


class Invoice(Base):
    __tablename__ = "invoices"
    id: Mapped[int] = mapped_column(primary_key=True)
    tenant_id: Mapped[int]
    number: Mapped[str]
    customer_id: Mapped[int] = mapped_column(ForeignKey("customers.id"))
    customer: Mapped[Customer] = relationship(lazy="raise")
    lines: Mapped[list[InvoiceLine]] = relationship(lazy="raise", order_by="InvoiceLine.id")
    payments: Mapped[list[Payment]] = relationship(lazy="raise", order_by="Payment.id")


class InvoiceLine(Base):
    __tablename__ = "invoice_lines"
    id: Mapped[int] = mapped_column(primary_key=True)
    invoice_id: Mapped[int] = mapped_column(ForeignKey("invoices.id"), index=True)
    description: Mapped[str]
    product_id: Mapped[int] = mapped_column(ForeignKey("products.id"))
    product: Mapped[Product] = relationship(lazy="raise")


class Payment(Base):
    __tablename__ = "payments"
    id: Mapped[int] = mapped_column(primary_key=True)
    invoice_id: Mapped[int] = mapped_column(ForeignKey("invoices.id"), index=True)
    amount: Mapped[int]


# ---------------------------------------------------------------- public edge schema

Style = Literal["stripe", "jsonapi"]
Strategy = Literal["selectin", "joined", "lazy"]

# An expansion tree: each key is an edge name, each value the tree under that edge.
type ExpandTree = dict[str, ExpandTree]


@dataclass(frozen=True, slots=True)
class Edge:
    """One expandable relationship of a public resource type."""

    attr: QueryableAttribute[Any]
    target: str
    many: bool = False
    fk: str | None = None  # to-one: column holding the id, readable without loading
    child_fk: QueryableAttribute[Any] | None = None  # to-many: column pointing at the parent
    child_pk: QueryableAttribute[Any] | None = None  # to-many: ordering and identity column
    cap: int = 0  # to-many: children returned inline; the loader fetches cap + 1
    scope: str | None = None  # token scope needed to expand this edge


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
ATTRS: Final[Mapping[str, tuple[str, ...]]] = {
    "invoice": ("number",),
    "customer": ("name",),
    "line": ("description",),
    "product": ("name",),
    "payment": ("amount",),
}
PREFIX: Final[Mapping[str, str]] = {
    "invoice": "in",
    "customer": "cus",
    "line": "il",
    "product": "prod",
    "payment": "py",
}
SEGMENT: Final = re.compile(r"[a-z][a-z0-9_]{0,31}")
LIST_KEYWORD: Final = "data"  # Stripe: moves the expand cursor from a list into its items


@dataclass(frozen=True, slots=True)
class ExpandBudget:
    max_depth: int = 3  # Stripe documents 4; this lab uses 3 so tests stay small
    max_paths: int = 8
    max_path_length: int = 100
    max_rows: int = 2_000  # worst-case child rows one request may load, GitHub-style


DEFAULT_BUDGET: Final = ExpandBudget()
MAX_LIMIT: Final = 100


class ExpandError(ValueError):
    """A request the server refuses; ``status`` and ``code`` feed the problem document."""

    def __init__(self, status: int, code: str, detail: str) -> None:
        super().__init__(detail)
        self.status = status
        self.code = code
        self.detail = detail


# ---------------------------------------------------------------- parsing


def parse_expand(
    values: Sequence[str],
    *,
    style: Style,
    root: str = "invoice",
    is_list: bool = False,
    scopes: frozenset[str] = frozenset(),
    budget: ExpandBudget = DEFAULT_BUDGET,
) -> ExpandTree:
    """Turn raw parameter values into a validated tree.

    ``stripe``: ``values`` are the repeated ``expand[]`` values, one dotted path each; on a
    list endpoint the cursor starts on the list, so paths begin with ``data``.
    ``jsonapi``: ``values`` are the ``include`` values; exactly one comma-separated list.
    """
    if style == "jsonapi":
        if len(values) > 1:
            raise ExpandError(400, "invalid_include", "include must be given once")
        paths = values[0].split(",") if values and values[0] else []
    else:
        paths = list(values)
    if len(paths) > budget.max_paths:
        raise ExpandError(400, "too_many_expansions", f"at most {budget.max_paths} paths")
    tree: ExpandTree = {}
    for path in paths:
        _add_path(tree, path, style, root, is_list, scopes, budget)
    return tree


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


def edge_count(tree: ExpandTree) -> int:
    """Number of edges in the tree: the number of SELECTs ``selectinload`` issues (one chunk)."""
    return sum(1 + edge_count(sub) for sub in tree.values())


def worst_case_rows(tree: ExpandTree, rtype: str, parents: int) -> int:
    """Upper bound on rows loaded for ``parents`` primary rows, primary rows included."""
    return parents + _child_rows(tree, rtype, parents)


def _child_rows(tree: ExpandTree, rtype: str, parents: int) -> int:
    total = 0
    for name, sub in tree.items():
        edge = EDGES[rtype][name]
        n = parents * edge.cap if edge.many else parents
        total += n + _child_rows(sub, edge.target, n)
    return total


def check_cost(tree: ExpandTree, rtype: str, parents: int, budget: ExpandBudget) -> None:
    rows = worst_case_rows(tree, rtype, parents)
    if rows > budget.max_rows:
        raise ExpandError(
            400, "expansion_too_expensive", f"worst case {rows} rows exceeds {budget.max_rows}"
        )


# ---------------------------------------------------------------- loading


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


def load_invoices(
    session: Session,
    ids: Sequence[int],
    tree: ExpandTree,
    *,
    tenant_id: int,
    strategy: Strategy = "selectin",
) -> list[Invoice]:
    stmt = (
        select(Invoice)
        .where(Invoice.id.in_(ids), Invoice.tenant_id == tenant_id)
        .order_by(Invoice.id)
        .options(
            *loader_options(tree, strategy),
            # Edges that cross an ownership boundary need their own tenant filter.
            with_loader_criteria(Customer, Customer.tenant_id == tenant_id),
        )
    )
    return list(session.scalars(stmt).unique())


# ---------------------------------------------------------------- serialization


def ref(rtype: str, obj: Any) -> str:
    return f"{PREFIX[rtype]}_{obj.id}"


def _id_of(rtype: str, raw: int | None) -> str | None:
    return None if raw is None else f"{PREFIX[rtype]}_{raw}"


def _children(obj: Any, name: str, edge: Edge) -> tuple[list[Any], bool]:
    items = list(getattr(obj, name))
    return items[: edge.cap], len(items) > edge.cap


def serialize_inline(obj: Any, rtype: str, tree: ExpandTree) -> dict[str, Any]:
    """Stripe shape: an unexpanded edge is an id string, an expanded one is the object."""
    out: dict[str, Any] = {"id": ref(rtype, obj), "object": rtype}
    out.update({a: getattr(obj, a) for a in ATTRS[rtype]})
    for name, edge in EDGES[rtype].items():
        sub = tree.get(name)
        if sub is None:
            if not edge.many:
                if edge.fk is None:
                    raise ValueError("a to-one edge needs fk")
                out[name] = _id_of(edge.target, getattr(obj, edge.fk))
            continue  # a to-many edge is includable: absent unless requested
        if edge.many:
            kids, more = _children(obj, name, edge)
            out[name] = {
                "object": "list",
                "data": [serialize_inline(k, edge.target, sub) for k in kids],
                "has_more": more,
            }
        else:
            target = getattr(obj, name)
            out[name] = None if target is None else serialize_inline(target, edge.target, sub)
    return out


def _identifier(rtype: str, obj: Any) -> dict[str, str]:
    return {"type": rtype, "id": ref(rtype, obj)}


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


# ---------------------------------------------------------------- measurement


@dataclass(slots=True)
class QueryLog:
    """SELECT statements seen by an engine while the context is open."""

    statements: list[tuple[str, Any]] = field(default_factory=lambda: [])

    @property
    def count(self) -> int:
        return len(self.statements)


@contextmanager
def count_queries(engine: Engine) -> Generator[QueryLog]:
    log = QueryLog()

    def record(
        conn: Any,
        cursor: DBAPICursor,
        statement: str,
        parameters: Any,
        context: ExecutionContext | None,
        executemany: bool,
    ) -> None:
        log.statements.append((statement, parameters))

    event.listen(engine, "before_cursor_execute", record)
    try:
        yield log
    finally:
        event.remove(engine, "before_cursor_execute", record)


def rows_returned(engine: Engine, log: QueryLog) -> int:
    """Replay the captured statements and count the rows the database sent back."""
    total = 0
    with engine.connect() as conn:
        for statement, parameters in log.statements:
            total += len(conn.exec_driver_sql(statement, parameters).fetchall())
    return total


# ---------------------------------------------------------------- seed data


def make_engine(url: str = "sqlite://") -> Engine:
    return create_engine(url)


def seed(
    engine: Engine,
    *,
    invoices: int = 20,
    lines: int = 3,
    payments: int = 2,
    customers: int = 5,
    products: int = 4,
) -> None:
    """Deterministic data: tenant 1 owns everything; customer ``i`` refers customer ``i-1``."""
    Base.metadata.create_all(engine)
    with Session(engine) as s:
        s.add_all(Product(id=p, name=f"product {p}") for p in range(1, products + 1))
        s.add_all(
            Customer(
                id=c,
                tenant_id=1,
                name=f"customer {c}",
                referrer_id=c - 1 if c > 1 else None,
            )
            for c in range(1, customers + 1)
        )
        s.flush()
        s.add_all(
            Invoice(
                id=i,
                tenant_id=1,
                number=f"INV-{i:04d}",
                customer_id=1 + i % customers,
            )
            for i in range(1, invoices + 1)
        )
        s.flush()
        s.add_all(
            InvoiceLine(
                id=(i - 1) * lines + k,
                invoice_id=i,
                description=f"line {k} of {i}",
                product_id=1 + (i + k) % products,
            )
            for i in range(1, invoices + 1)
            for k in range(1, lines + 1)
        )
        s.add_all(
            Payment(id=(i - 1) * payments + k, invoice_id=i, amount=100 * k)
            for i in range(1, invoices + 1)
            for k in range(1, payments + 1)
        )
        s.commit()


# ---------------------------------------------------------------- HTTP layer

PROBLEM: Final = "application/problem+json"
JSONAPI: Final = "application/vnd.api+json"
JSONAPI_PARAMS: Final = frozenset({"include", "page[size]"})


def _problem(err: ExpandError) -> Response:
    # RFC 9457 Section 4.2.1: with type about:blank, title is the status phrase.
    phrase = {400: "Bad Request", 403: "Forbidden"}[err.status]
    body = {
        "type": "about:blank",
        "title": phrase,
        "status": err.status,
        "detail": err.detail,
        "code": err.code,
    }
    return JSONResponse(body, status_code=err.status, media_type=PROBLEM)


def _limit(raw: str | None) -> int:
    try:
        limit = 10 if raw is None else int(raw)
    except ValueError:
        raise ExpandError(400, "invalid_limit", "limit must be an integer") from None
    if not 1 <= limit <= MAX_LIMIT:
        raise ExpandError(400, "invalid_limit", f"limit must be 1..{MAX_LIMIT}")
    return limit


def _caller(request: Request) -> tuple[int, frozenset[str]]:
    # Lab stand-ins for validated token claims; a real service reads them from the token.
    tenant = int(request.headers.get("x-tenant", "1"))
    return tenant, frozenset(request.headers.get("x-scopes", "").split())


def create_app(engine: Engine, budget: ExpandBudget = DEFAULT_BUDGET) -> Starlette:
    def page_ids(session: Session, tenant: int, limit: int) -> list[int]:
        stmt = select(Invoice.id).where(Invoice.tenant_id == tenant).order_by(Invoice.id)
        return list(session.scalars(stmt.limit(limit)))

    def stripe_list(request: Request) -> Response:
        try:
            tenant, scopes = _caller(request)
            limit = _limit(request.query_params.get("limit"))
            tree = parse_expand(
                request.query_params.getlist("expand[]"),
                style="stripe",
                is_list=True,
                scopes=scopes,
                budget=budget,
            )
            check_cost(tree, "invoice", limit, budget)
        except ExpandError as err:
            return _problem(err)
        with Session(engine) as session:
            ids = page_ids(session, tenant, limit)
            rows = load_invoices(session, ids, tree, tenant_id=tenant)
            data = [serialize_inline(r, "invoice", tree) for r in rows]
        return JSONResponse({"object": "list", "data": data, "has_more": len(ids) == limit})

    def stripe_get(request: Request) -> Response:
        try:
            tenant, scopes = _caller(request)
            tree = parse_expand(
                request.query_params.getlist("expand[]"),
                style="stripe",
                scopes=scopes,
                budget=budget,
            )
            check_cost(tree, "invoice", 1, budget)
        except ExpandError as err:
            return _problem(err)
        with Session(engine) as session:
            rows = load_invoices(session, [int(request.path_params["id"])], tree, tenant_id=tenant)
            if not rows:
                return JSONResponse({"error": "not found"}, status_code=404)
            return JSONResponse(serialize_inline(rows[0], "invoice", tree))

    def jsonapi_list(request: Request) -> Response:
        try:
            tenant, scopes = _caller(request)
            extra = sorted(set(request.query_params.keys()) - JSONAPI_PARAMS)
            if extra:
                # JSON:API 1.1 "Implementation-Specific Query Parameters": 400 for a parameter
                # the server cannot process; the name is untrusted, so echo at most 40 chars.
                name = extra[0][:40]
                raise ExpandError(400, "unknown_parameter", f"unsupported parameter {name!r}")
            limit = _limit(request.query_params.get("page[size]"))
            tree = parse_expand(
                request.query_params.getlist("include"),
                style="jsonapi",
                scopes=scopes,
                budget=budget,
            )
            check_cost(tree, "invoice", limit, budget)
        except ExpandError as err:
            return _problem(err)
        with Session(engine) as session:
            ids = page_ids(session, tenant, limit)
            rows = load_invoices(session, ids, tree, tenant_id=tenant)
            doc = serialize_compound(rows, "invoice", tree)
        return JSONResponse(doc, media_type=JSONAPI)

    return Starlette(
        routes=[
            Route("/v1/invoices", stripe_list),
            Route("/v1/invoices/{id:int}", stripe_get),
            Route("/jsonapi/invoices", jsonapi_list),
        ]
    )
