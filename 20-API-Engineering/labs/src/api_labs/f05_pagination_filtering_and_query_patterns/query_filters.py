"""Query-string filters: LHS brackets, RHS colon, comma lists, strict Pydantic types, bound SQL."""

import operator
import re
from collections.abc import Callable, Iterable, Mapping
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from enum import StrEnum
from typing import Annotated, Any, Final, cast
from urllib.parse import parse_qsl, urlencode

import sqlalchemy as sa
from pydantic import (
    AfterValidator,
    AwareDatetime,
    BaseModel,
    BeforeValidator,
    ConfigDict,
    Field,
    ValidationError,
)
from sqlalchemy.pool import StaticPool
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

MAX_QUERY_BYTES: Final = 2048
MAX_PAIRS: Final = 24
MAX_LIST_ITEMS: Final = 20
MAX_CENTS: Final = 10**12
MIN_TIME: Final = datetime(2000, 1, 1, tzinfo=UTC)
MAX_TIME: Final = datetime(2100, 1, 1, tzinfo=UTC)
LIST_OPS: Final = frozenset({"in", "nin"})
KNOWN_OPS: Final = frozenset({"eq", "ne", "gt", "gte", "lt", "lte", "in", "nin"})
RESERVED: Final = frozenset({"limit", "cursor", "order_by"})
PROBLEM_JSON: Final = "application/problem+json"

_KEY: Final = re.compile(r"(?P<field>[a-z][a-z0-9_]{0,31})(?:\[(?P<op>[a-z]{1,8})\])?", re.ASCII)
_INT: Final = re.compile(r"-?[0-9]{1,18}", re.ASCII)


class Status(StrEnum):
    OPEN = "open"
    PAUSED = "paused"
    CLOSED = "closed"
    ARCHIVED = "archived"


def _ascii_int(value: object) -> object:
    """Pydantic lax int accepts '1_000', ' 5 ', '+5' and '5.0'; the wire accepts only digits."""
    if isinstance(value, str):
        if _INT.fullmatch(value) is None:
            raise ValueError("expected an optional minus sign and 1 to 18 ASCII digits")
        return int(value)
    return value


def _true_false(value: object) -> object:
    """Only the literals true and false (AIP-160); pydantic lax bool also takes yes, on, 1, t, y."""
    if isinstance(value, str):
        if value not in {"true", "false"}:
            raise ValueError("expected the literal true or false")
        return value == "true"
    return value


def _to_utc(value: datetime) -> datetime:
    return value.astimezone(UTC)


type Cents = Annotated[int, BeforeValidator(_ascii_int), Field(ge=0, le=MAX_CENTS)]
type Instant = Annotated[
    AwareDatetime, Field(ge=MIN_TIME, le=MAX_TIME), AfterValidator(_to_utc)
]  # bounds first: astimezone near year 1 or 9999 raises OverflowError
type Flag = Annotated[bool, BeforeValidator(_true_false)]
type Name = Annotated[str, Field(min_length=1, max_length=64)]


class Ordered[T](BaseModel):
    """Operators for a field with a total order; `in` is aliased because it is a keyword."""

    model_config = ConfigDict(extra="forbid", frozen=True)
    eq: T | None = None
    ne: T | None = None
    gt: T | None = None
    gte: T | None = None
    lt: T | None = None
    lte: T | None = None
    in_: list[T] | None = Field(default=None, alias="in", min_length=1, max_length=MAX_LIST_ITEMS)
    nin: list[T] | None = Field(default=None, min_length=1, max_length=MAX_LIST_ITEMS)


class Equality[T](BaseModel):
    """Operators for a field with equality only; `gt` on it is a structural error."""

    model_config = ConfigDict(extra="forbid", frozen=True)
    eq: T | None = None
    ne: T | None = None
    in_: list[T] | None = Field(default=None, alias="in", min_length=1, max_length=MAX_LIST_ITEMS)
    nin: list[T] | None = Field(default=None, min_length=1, max_length=MAX_LIST_ITEMS)


class Only[T](BaseModel):
    """A field that supports `eq` and nothing else."""

    model_config = ConfigDict(extra="forbid", frozen=True)
    eq: T | None = None


class ProductFilters(BaseModel):
    """The whole filter contract; extra="forbid" turns a misspelled parameter into a 400."""

    model_config = ConfigDict(extra="forbid", frozen=True)
    price_cents: Ordered[Cents] | None = None
    created_at: Ordered[Instant] | None = None
    status: Equality[Status] | None = None
    name: Equality[Name] | None = None
    in_stock: Only[Flag] | None = None


@dataclass(frozen=True, slots=True)
class Problem:
    code: str
    parameter: str
    detail: str


class FilterError(Exception):
    def __init__(self, problems: list[Problem]) -> None:
        super().__init__(f"{len(problems)} invalid filter parameter(s)")
        self.problems = problems


type Tree = dict[str, dict[str, str | list[str]]]
type Wire = dict[tuple[str, str], str]


def build_tree(
    pairs: Iterable[tuple[str, str]], reserved: frozenset[str] = RESERVED
) -> tuple[Tree, Wire]:
    """Turn wire pairs into {field: {op: value}} and remember each (field, op)'s wire key.

    Depth is fixed at two, so there is no recursion to bound and no prototype to pollute.
    """
    tree: Tree = {}
    wire: Wire = {}
    problems: list[Problem] = []
    for key, value in pairs:
        if key in reserved:
            continue
        match = _KEY.fullmatch(key)
        if match is None:
            problems.append(Problem("malformed_name", key, "expected field or field[op]"))
            continue
        field, op = match["field"], match["op"]
        if op is None:  # RHS colon applies to bare keys only; a bracketed value is never re-parsed
            head, sep, rest = value.partition(":")
            if sep and head in KNOWN_OPS:
                op, value = head, rest
            else:
                op = "eq"
        slot = tree.setdefault(field, {})
        existing = slot.get(op)
        if op in LIST_OPS:
            items = existing if isinstance(existing, list) else []
            items.extend(value.split(","))
            slot[op] = items
            if len(items) > MAX_LIST_ITEMS:
                problems.append(Problem("too_many_values", key, f"at most {MAX_LIST_ITEMS} items"))
        elif existing is not None:
            problems.append(Problem("duplicate_parameter", key, f"{field}[{op}] given twice"))
        else:
            slot[op] = value
        wire.setdefault((field, op), key)
    if problems:
        raise FilterError(problems)
    return tree, wire


def _problems(error: ValidationError, wire: Wire) -> list[Problem]:
    out: list[Problem] = []
    for item in error.errors(include_input=False, include_url=False, include_context=False):
        loc = [str(part) for part in item["loc"]]
        field, op = loc[0], (loc[1] if len(loc) > 1 else "")
        key = wire.get((field, op)) or next((k for (f, _), k in wire.items() if f == field), field)
        if item["type"] == "extra_forbidden":
            code = "unknown_operator" if op else "unknown_field"
        else:
            code = "invalid_value"
        out.append(Problem(code, key, item["msg"]))
    return out


def parse_filters(raw_query: bytes, reserved: frozenset[str] = RESERVED) -> ProductFilters:
    """Raw ASGI query bytes -> validated filters, or FilterError with one Problem per fault."""
    if len(raw_query) > MAX_QUERY_BYTES:
        raise FilterError([Problem("query_too_long", "", f"at most {MAX_QUERY_BYTES} bytes")])
    try:  # same decoding as starlette 1.10.0 QueryParams, plus a field cap and blanks kept
        pairs = parse_qsl(
            raw_query.decode("latin-1"), keep_blank_values=True, max_num_fields=MAX_PAIRS
        )
    except ValueError:
        raise FilterError([Problem("too_many_parameters", "", f"at most {MAX_PAIRS}")]) from None
    tree, wire = build_tree(pairs, reserved)
    try:
        return ProductFilters.model_validate(tree)
    except ValidationError as error:
        raise FilterError(_problems(error, wire)) from None


def canonical(filters: ProductFilters) -> str:
    """Spelling-independent key: field order, then op, sorted de-duplicated lists, UTC instants."""
    dumped: dict[str, dict[str, Any]] = filters.model_dump(
        mode="json", by_alias=True, exclude_none=True
    )
    pairs: list[tuple[str, str]] = []
    for field in ProductFilters.model_fields:
        for op, value in sorted(dumped.get(field, {}).items()):
            text = (
                ",".join(sorted({str(v) for v in cast("list[object]", value)}))
                if isinstance(value, list)
                else str(value)
            )
            pairs.append((f"{field}[{op}]", text.lower() if isinstance(value, bool) else text))
    return urlencode(pairs, safe="[],:")


products = sa.Table(
    "products",
    sa.MetaData(),
    sa.Column("id", sa.Integer, primary_key=True),
    sa.Column("name", sa.String, nullable=False),
    sa.Column("status", sa.String, nullable=False),
    sa.Column("price_cents", sa.Integer, nullable=False),
    sa.Column("created_at", sa.DateTime, nullable=False),  # naive UTC
    sa.Column("in_stock", sa.Boolean, nullable=False),
)

_OPS: Mapping[str, Callable[[Any, Any], sa.ColumnElement[bool]]] = {
    "eq": operator.eq,
    "ne": operator.ne,
    "gt": operator.gt,
    "gte": operator.ge,
    "lt": operator.lt,
    "lte": operator.le,
    "in": lambda col, v: col.in_(v),
    "nin": lambda col, v: col.not_in(v),
}


def _bind(value: object) -> object:
    if isinstance(value, StrEnum):
        return value.value
    if isinstance(value, datetime):
        return value.astimezone(UTC).replace(tzinfo=None)
    return value


def predicates(filters: ProductFilters) -> list[sa.ColumnElement[bool]]:
    """One bound-parameter predicate per supplied operator; column names come from model fields."""
    out: list[sa.ColumnElement[bool]] = []
    for field in ProductFilters.model_fields:
        group: BaseModel | None = getattr(filters, field)
        if group is None:
            continue
        column = products.c[field]
        for op_field in type(group).model_fields:
            value: object = getattr(group, op_field)
            if value is None:
                continue
            op = "in" if op_field == "in_" else op_field
            bound = (
                [_bind(v) for v in cast("list[object]", value)]
                if isinstance(value, list)
                else _bind(value)
            )
            out.append(_OPS[op](column, bound))
    return out


def select_ids(filters: ProductFilters) -> sa.Select[tuple[int]]:
    return sa.select(products.c.id).where(*predicates(filters)).order_by(products.c.id)


type ProductRow = dict[str, object]
_BASE: Final = datetime(2026, 1, 1)


def make_products(n: int) -> list[ProductRow]:
    """Deterministic rows: every column cycles with a different period."""
    statuses = list(Status)
    return [
        {
            "id": i,
            "name": f"item-{i:04d}",
            "status": statuses[i % 4].value,
            "price_cents": (i * 37) % 5000,
            "created_at": _BASE + timedelta(hours=3 * i),
            "in_stock": i % 3 != 0,
        }
        for i in range(1, n + 1)
    ]


def problem_response(problems: list[Problem]) -> Response:
    body = {
        "type": "about:blank",
        "title": "Bad Request",
        "status": 400,
        "errors": [
            {"code": p.code, "parameter": p.parameter, "detail": p.detail} for p in problems
        ],
    }
    return JSONResponse(body, status_code=400, media_type=PROBLEM_JSON)


def create_app(rows: list[ProductRow] | None = None) -> Starlette:
    engine = sa.create_engine(
        "sqlite://", poolclass=StaticPool, connect_args={"check_same_thread": False}
    )
    products.metadata.create_all(engine)
    with engine.begin() as conn:
        conn.execute(sa.insert(products), make_products(500) if rows is None else rows)

    async def list_products(request: Request) -> Response:
        try:
            filters = parse_filters(request.scope["query_string"])
        except FilterError as error:
            return problem_response(error.problems)
        with engine.connect() as conn:  # sync driver on the loop: acceptable for an in-memory lab
            ids = list(conn.execute(select_ids(filters)).scalars())
        return JSONResponse({"count": len(ids), "ids": ids, "filter": canonical(filters)})

    return Starlette(routes=[Route("/products", list_products)])
