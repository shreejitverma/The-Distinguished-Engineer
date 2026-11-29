"""Lab: bracket and colon filter grammars, comma lists, strict Pydantic types, bound SQL."""

import json
from collections.abc import Callable
from datetime import UTC, datetime, timedelta, timezone
from typing import Annotated
from urllib.parse import parse_qsl

import httpx
import pytest
import sqlalchemy as sa
from fastapi import FastAPI, Query
from pydantic import BaseModel, ConfigDict, Field, TypeAdapter
from starlette.datastructures import QueryParams

from api_labs.f05_pagination_filtering_and_query_patterns.query_filters import (
    MAX_LIST_ITEMS,
    MAX_PAIRS,
    MAX_QUERY_BYTES,
    RESERVED,
    FilterError,
    ProductFilters,
    build_tree,
    canonical,
    create_app,
    make_products,
    parse_filters,
    select_ids,
)

type Row = dict[str, object]


def problems(query: str, reserved: frozenset[str] = RESERVED) -> list[tuple[str, str]]:
    """(code, parameter) pairs of the FilterError that parse_filters must raise."""
    with pytest.raises(FilterError) as caught:
        parse_filters(query.encode(), reserved)
    return [(p.code, p.parameter) for p in caught.value.problems]


@pytest.mark.unit
def test_bracket_and_colon_spellings_parse_to_the_same_filters() -> None:
    bracket = parse_filters(b"price_cents[gte]=100&price_cents[lt]=200&status[in]=open,closed")
    colon = parse_filters(b"price_cents=gte:100&price_cents=lt:200&status=in:open,closed")
    assert bracket == colon
    assert bracket.price_cents is not None
    assert (bracket.price_cents.gte, bracket.price_cents.lt) == (100, 200)
    assert bracket.status is not None
    assert [s.value for s in bracket.status.in_ or []] == ["open", "closed"]


@pytest.mark.unit
def test_colon_applies_only_to_bare_keys_so_bracketed_values_stay_literal() -> None:
    tree, _ = build_tree([("name[eq]", "gte:5")])
    assert tree == {"name": {"eq": "gte:5"}}
    tree, _ = build_tree([("name", "gte:5")])
    assert tree == {"name": {"gte": "5"}}
    tree, _ = build_tree([("name", "eq:gte:5")])
    assert tree == {"name": {"eq": "gte:5"}}
    tree, _ = build_tree([("name", "a:b")])
    assert tree == {"name": {"eq": "a:b"}}
    # name has no gte, so the ambiguous spelling fails loudly instead of matching the literal.
    assert problems("name=gte:5") == [("unknown_operator", "name")]


@pytest.mark.unit
def test_error_parameter_is_the_spelling_the_client_used() -> None:
    assert problems("price_cents[gte]=x") == [("invalid_value", "price_cents[gte]")]
    assert problems("price_cents=gte:x") == [("invalid_value", "price_cents")]


@pytest.mark.unit
def test_raw_and_percent_encoded_brackets_are_one_key() -> None:
    raw = parse_filters(b"status[in]=open")
    encoded = parse_filters(b"status%5Bin%5D=open")
    assert raw == encoded
    # httpx encodes brackets when they come from params=, and leaves them when they are in the URL.
    from_params = httpx.Request("GET", "http://test/p", params={"price[gte]": "10"})
    from_url = httpx.Request("GET", "http://test/p?price[gte]=10")
    assert from_params.url.query == b"price%5Bgte%5D=10"
    assert from_url.url.query == b"price[gte]=10"
    assert (
        QueryParams(from_params.url.query).multi_items()
        == QueryParams(from_url.url.query).multi_items()
    )


@pytest.mark.unit
def test_raw_plus_in_an_offset_arrives_as_a_space_and_percent_2b_survives() -> None:
    assert QueryParams(b"t=2026-01-01T00:00:00+02:00")["t"] == "2026-01-01T00:00:00 02:00"
    assert QueryParams(b"t=2026-01-01T00:00:00%2B02:00")["t"] == "2026-01-01T00:00:00+02:00"
    assert problems("created_at[gte]=2026-01-01T00:00:00+02:00") == [
        ("invalid_value", "created_at[gte]")
    ]
    ok = parse_filters(b"created_at[gte]=2026-01-01T00:00:00%2B02:00")
    assert ok.created_at is not None
    assert ok.created_at.gte == datetime(2025, 12, 31, 22, 0, tzinfo=UTC)


@pytest.mark.unit
def test_percent_2c_is_indistinguishable_from_a_comma() -> None:
    assert parse_qsl("s=a%2Cb") == parse_qsl("s=a,b") == [("s", "a,b")]
    literal, _ = build_tree([("status[in]", "open,closed")])
    encoded, _ = build_tree(parse_qsl("status[in]=open%2Cclosed"))
    assert literal == encoded == {"status": {"in": ["open", "closed"]}}
    # So an item containing a comma cannot be sent in a comma list; it becomes two items.
    assert [p[0] for p in problems("status[in]=a%2Cb")] == ["invalid_value", "invalid_value"]


@pytest.mark.unit
def test_repeated_list_keys_merge_and_repeated_scalars_are_rejected() -> None:
    tree, _ = build_tree([("status[in]", "open"), ("status[in]", "closed,paused")])
    assert tree == {"status": {"in": ["open", "closed", "paused"]}}
    assert problems("status=open&status=closed") == [("duplicate_parameter", "status")]
    assert problems("price_cents=gte:1&price_cents[gte]=2") == [
        ("duplicate_parameter", "price_cents[gte]")
    ]
    # The framework default silently keeps the last repeat; the lab refuses to pick one.
    qp = QueryParams(b"a=1&a=2")
    assert qp["a"] == "2"
    assert qp.getlist("a") == ["1", "2"]


@pytest.mark.unit
@pytest.mark.parametrize(
    ("query", "expected"),
    [
        ("statu=open", [("unknown_field", "statu")]),
        ("status[gt]=open", [("unknown_operator", "status[gt]")]),
        ("status[regex]=o", [("unknown_operator", "status[regex]")]),
        ("in_stock[ne]=true", [("unknown_operator", "in_stock[ne]")]),
        ("PRICE=1", [("malformed_name", "PRICE")]),
        ("price_cents[GTE]=1", [("malformed_name", "price_cents[GTE]")]),
        ("price_cents[gte][x]=1", [("malformed_name", "price_cents[gte][x]")]),
        ("price_cents[]=1", [("malformed_name", "price_cents[]")]),
        ("price_cents[gte=1", [("malformed_name", "price_cents[gte")]),
        ("__proto__[x]=1", [("malformed_name", "__proto__[x]")]),
        ("a=1;b=2", [("unknown_field", "a")]),
    ],
)
def test_unknown_names_and_hostile_brackets_are_named_400s(
    query: str, expected: list[tuple[str, str]]
) -> None:
    assert problems(query) == expected


@pytest.mark.unit
def test_extra_forbid_is_what_turns_a_typo_into_an_error() -> None:
    class Lax(ProductFilters):
        model_config = ConfigDict(extra="ignore", frozen=True)

    typo = {"statu": {"eq": "open"}}
    assert Lax.model_validate(typo) == Lax()  # every row would match: the silent failure
    with pytest.raises(FilterError):
        parse_filters(b"statu=open")


@pytest.mark.unit
@pytest.mark.parametrize(
    ("text", "lax_value"), [("1_000", 1000), (" 5 ", 5), ("+5", 5), ("5.0", 5), ("5%0A", 5)]
)
def test_lax_int_accepts_what_the_wire_guard_rejects(text: str, lax_value: int) -> None:
    decoded = text.replace("%0A", "\n")
    assert TypeAdapter(int).validate_python(decoded) == lax_value  # the control
    assert problems(f"price_cents[gte]={text}") == [("invalid_value", "price_cents[gte]")]


@pytest.mark.unit
@pytest.mark.parametrize("text", ["yes", "on", "y", "1", "T"])
def test_lax_bool_accepts_what_the_flag_type_rejects(text: str) -> None:
    assert TypeAdapter(bool).validate_python(text) is True  # the control
    assert problems(f"in_stock={text}") == [("invalid_value", "in_stock")]
    for literal, expected in (("true", True), ("false", False)):
        parsed = parse_filters(f"in_stock={literal}".encode())
        assert parsed.in_stock is not None
        assert parsed.in_stock.eq is expected


@pytest.mark.unit
def test_integer_bounds_keep_values_inside_what_the_driver_can_bind() -> None:
    conn = sa.create_engine("sqlite://").connect()
    with pytest.raises(OverflowError):  # unbounded pydantic int would reach this
        conn.execute(sa.text("select :v"), {"v": 99999999999999999999999})
    assert problems("price_cents[gte]=99999999999999999999999") == [
        ("invalid_value", "price_cents[gte]")
    ]
    assert problems("price_cents[gte]=-1") == [("invalid_value", "price_cents[gte]")]
    assert parse_filters(b"price_cents[lte]=1000000000000").price_cents is not None
    assert problems("price_cents[lte]=1000000000001") == [("invalid_value", "price_cents[lte]")]


@pytest.mark.unit
def test_instant_bounds_run_before_utc_conversion_and_naive_values_are_refused() -> None:
    with pytest.raises(OverflowError):  # the control: this is the 500 the bounds prevent
        datetime(1, 1, 1, tzinfo=timezone(timedelta(hours=5))).astimezone(UTC)
    assert problems("created_at[gte]=0001-01-01T00:00:00%2B05:00") == [
        ("invalid_value", "created_at[gte]")
    ]
    assert problems("created_at[gte]=2026-01-01T00:00:00") == [("invalid_value", "created_at[gte]")]
    assert problems("created_at[gte]=2026-01-01") == [("invalid_value", "created_at[gte]")]
    z = parse_filters(b"created_at[lt]=2026-01-01T00:00:00Z")
    offset = parse_filters(b"created_at[lt]=2026-01-01T02:00:00%2B02:00")
    assert z == offset
    assert z.created_at is not None
    assert z.created_at.lt == datetime(2026, 1, 1, tzinfo=UTC)


@pytest.mark.unit
def test_blank_values_are_kept_by_the_parser_and_rejected_by_the_type() -> None:
    assert parse_qsl("name=") == []  # urllib default drops it
    assert parse_qsl("name=", keep_blank_values=True) == [("name", "")]
    assert QueryParams(b"name=").multi_items() == [("name", "")]
    assert problems("name=") == [("invalid_value", "name")]
    assert problems("status[in]=") == [("invalid_value", "status[in]")]
    assert problems("status[in]=open,,closed") == [("invalid_value", "status[in]")]


@pytest.mark.unit
def test_semicolon_is_not_a_separator() -> None:
    assert parse_qsl("a=1;b=2") == [("a", "1;b=2")]  # CVE-2021-23336 changed this in CPython
    assert QueryParams(b"a=1;b=2").multi_items() == [("a", "1;b=2")]


@pytest.mark.unit
def test_caps_apply_before_model_validation() -> None:
    wide = "&".join(f"k{i}=1" for i in range(10_000))
    assert len(QueryParams(wide).multi_items()) == 10_000  # the framework parses all of it
    assert problems(wide) == [("query_too_long", "")]  # 10000 pairs is also over the byte cap
    few_bytes = "&".join(f"k{i}=1" for i in range(MAX_PAIRS + 1))
    assert len(few_bytes) < MAX_QUERY_BYTES  # so only the field cap can fire
    assert problems(few_bytes) == [("too_many_parameters", "")]
    assert problems("x=" + "a" * MAX_QUERY_BYTES) == [("query_too_long", "")]
    at_cap = ",".join(["open"] * MAX_LIST_ITEMS)
    assert parse_filters(f"status[in]={at_cap}".encode()).status is not None
    over = ",".join(["open"] * (MAX_LIST_ITEMS + 1))
    assert problems(f"status[in]={over}") == [("too_many_values", "status[in]")]


@pytest.mark.unit
def test_reserved_pagination_keys_are_not_filters() -> None:
    assert parse_filters(b"limit=5&cursor=abc&order_by=-id&status=open").status is not None
    assert problems("limit=5", frozenset()) == [("unknown_field", "limit")]


@pytest.mark.unit
def test_canonical_key_ignores_spelling_order_and_list_order() -> None:
    a = canonical(parse_filters(b"price_cents[gte]=1&status[in]=open,closed&in_stock=true"))
    b = canonical(
        parse_filters(b"in_stock[eq]=true&status=in:closed&status=in:open&price_cents=gte:1")
    )
    assert a == b == "price_cents[gte]=1&status[in]=closed,open&in_stock[eq]=true"
    other = canonical(parse_filters(b"price_cents[gte]=2&status[in]=open,closed&in_stock=true"))
    assert other != a
    utc = canonical(parse_filters(b"created_at[lt]=2026-01-01T02:00:00%2B02:00"))
    assert utc == "created_at[lt]=2026-01-01T00:00:00Z"


@pytest.mark.unit
def test_sql_binds_every_value_including_hostile_ones() -> None:
    hostile = "x' OR '1'='1"
    filters = parse_filters(
        f"name[eq]={hostile}&status[in]=open,closed&price_cents[gte]=7".encode()
    )
    compiled = select_ids(filters).compile()
    sql = str(compiled)
    assert "OR '1'" not in sql
    assert "open" not in sql
    assert "closed" not in sql
    assert "7" not in sql.replace("products", "")
    assert compiled.params["name_1"] == hostile
    assert compiled.params["status_1"] == ["open", "closed"]
    assert "POSTCOMPILE" in sql  # one expanding bind for the whole IN list


def reference(rows: list[Row], keep: Callable[[Row], bool]) -> list[int]:
    return [int(str(r["id"])) for r in rows if keep(r)]


def price(r: Row) -> int:
    return int(str(r["price_cents"]))


def created(r: Row) -> datetime:
    value = r["created_at"]
    assert isinstance(value, datetime)
    return value


def price_band(r: Row) -> bool:
    return 1000 <= price(r) < 2000


def open_or_closed_in_stock(r: Row) -> bool:
    return r["status"] in {"open", "closed"} and r["in_stock"] is True


def open_or_paused_cheap(r: Row) -> bool:
    return r["status"] in {"open", "paused"} and price(r) <= 500


def january_decade(r: Row) -> bool:
    return datetime(2026, 1, 10) <= created(r) < datetime(2026, 1, 20)


def before_january_10(r: Row) -> bool:
    return created(r) < datetime(2026, 1, 10)


def named_out_of_stock_not_open(r: Row) -> bool:
    names = {"item-0003", "item-0006", "item-0009"}
    return r["status"] != "open" and r["name"] in names and r["in_stock"] is False


def not_first_and_not_listed_prices(r: Row) -> bool:
    return r["name"] != "item-0001" and price(r) not in {37, 74}


CASES: list[tuple[str, Callable[[Row], bool]]] = [
    ("price_cents[gte]=1000&price_cents[lt]=2000", price_band),
    ("status[in]=open,closed&in_stock=true", open_or_closed_in_stock),
    ("status=in:open,paused&price_cents=lte:500", open_or_paused_cheap),
    ("created_at[gte]=2026-01-10T00:00:00Z&created_at[lt]=2026-01-20T00:00:00Z", january_decade),
    ("created_at[lt]=2026-01-10T02:00:00%2B02:00", before_january_10),
    (
        "status[nin]=open&name[in]=item-0003,item-0006,item-0009&in_stock[eq]=false",
        named_out_of_stock_not_open,
    ),
    ("name[ne]=item-0001&price_cents[nin]=37,74", not_first_and_not_listed_prices),
]


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize(("query", "keep"), CASES)
async def test_endpoint_matches_a_python_reference_filter(
    query: str, keep: Callable[[Row], bool]
) -> None:
    rows = make_products(500)
    expected = reference(rows, keep)
    assert 0 < len(expected) < len(rows)  # a vacuous or total match would prove nothing
    app = create_app(rows)
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as c:
        response = await c.get(f"/products?{query}")
    assert response.status_code == 200
    assert response.json()["ids"] == expected
    assert response.json()["count"] == len(expected)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_endpoint_reports_problem_json_without_echoing_input() -> None:
    app = create_app()
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as c:
        response = await c.get("/products?statu=open&price_cents[gte]=zzz-marker&status[gt]=open")
    assert response.status_code == 400
    assert response.headers["content-type"].startswith("application/problem+json")
    body = response.json()
    assert (body["type"], body["status"], body["title"]) == ("about:blank", 400, "Bad Request")
    assert sorted((e["code"], e["parameter"]) for e in body["errors"]) == [
        ("invalid_value", "price_cents[gte]"),
        ("unknown_field", "statu"),
        ("unknown_operator", "status[gt]"),
    ]
    assert "zzz-marker" not in response.text
    # FastAPI's own 422 echoes the offending input; the lab's problem body must not.
    details = {e["parameter"]: e["detail"] for e in json.loads(response.text)["errors"]}
    assert details["price_cents[gte]"].startswith("Value error")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_fastapi_query_model_can_carry_bracket_aliases_but_not_comma_lists() -> None:
    class Flat(BaseModel):
        model_config = ConfigDict(extra="forbid")
        price_gte: Annotated[int | None, Field(alias="price[gte]")] = None
        status: list[str] = Field(default_factory=list)

    app = FastAPI()

    @app.get("/p")
    async def route(f: Annotated[Flat, Query()]) -> dict[str, object]:
        return f.model_dump()

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as c:
        both = await c.get("/p?price[gte]=10&status=a&status=b")
        encoded = await c.get("/p?price%5Bgte%5D=10")
        comma = await c.get("/p?status=a,b")
        by_field_name = await c.get("/p?price_gte=3")
        typo = await c.get("/p?statu=a")
        bad = await c.get("/p?price[gte]=x")
    assert both.json() == {"price_gte": 10, "status": ["a", "b"]}
    assert encoded.json() == {"price_gte": 10, "status": []}
    assert comma.json() == {"price_gte": None, "status": ["a,b"]}
    assert by_field_name.status_code == 422
    assert typo.json()["detail"][0]["type"] == "extra_forbidden"
    assert bad.json()["detail"][0]["input"] == "x"  # echoed back, unlike the lab's problem body
    assert [p["name"] for p in app.openapi()["paths"]["/p"]["get"]["parameters"]] == [
        "price[gte]",
        "status",
    ]
