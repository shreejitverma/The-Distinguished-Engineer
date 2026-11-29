"""Lab: expand[] and include= parsing, bounded loading, and the two response shapes."""

from __future__ import annotations

import math
from typing import TYPE_CHECKING, Any, cast

import httpx
import pytest
from sqlalchemy import update
from sqlalchemy.exc import InvalidRequestError
from sqlalchemy.orm import Session

from api_labs.f05_pagination_filtering_and_query_patterns.subresource_expansion import (
    DEFAULT_BUDGET,
    Customer,
    ExpandBudget,
    ExpandError,
    check_cost,
    count_queries,
    create_app,
    edge_count,
    load_invoices,
    make_engine,
    parse_expand,
    rows_returned,
    seed,
    serialize_compound,
    serialize_inline,
    worst_case_rows,
)

if TYPE_CHECKING:
    from pathlib import Path

    from sqlalchemy.engine import Engine

    from api_labs.f05_pagination_filtering_and_query_patterns.subresource_expansion import (
        ExpandTree,
        Strategy,
    )

ALL_SCOPES = frozenset({"customers:read", "payments:read"})
HEADERS = {"x-scopes": "customers:read payments:read"}


def _engine(tmp_path: Path, **kwargs: int) -> Engine:
    engine = make_engine(f"sqlite:///{tmp_path / 'lab.db'}")
    seed(engine, **kwargs)
    return engine


def _stripe(*paths: str, is_list: bool = False, **kwargs: Any) -> ExpandTree:
    kwargs.setdefault("scopes", ALL_SCOPES)
    return parse_expand(list(paths), style="stripe", is_list=is_list, **kwargs)


def _jsonapi(*values: str, **kwargs: Any) -> ExpandTree:
    kwargs.setdefault("scopes", ALL_SCOPES)
    return parse_expand(list(values), style="jsonapi", **kwargs)


def _error(call: Any) -> ExpandError:
    with pytest.raises(ExpandError) as info:
        call()
    return info.value


# ---------------------------------------------------------------- parsing


@pytest.mark.unit
def test_stripe_list_endpoint_requires_the_data_keyword() -> None:
    assert _stripe("data.customer", is_list=True) == {"customer": {}}
    err = _error(lambda: _stripe("customer", is_list=True))
    assert (err.status, err.code) == (400, "unknown_expand")


@pytest.mark.unit
def test_stripe_data_keyword_enters_a_nested_list_and_is_not_counted_as_depth() -> None:
    assert _stripe("lines.data.product") == {"lines": {"product": {}}}
    assert _error(lambda: _stripe("lines.product")).code == "unknown_expand"
    assert _error(lambda: _stripe("lines.data.data.product")).code == "unknown_expand"
    # depth 2 by edge count, although the string has three segments
    assert _stripe("lines.data.product", budget=ExpandBudget(max_depth=2)) == {
        "lines": {"product": {}}
    }


@pytest.mark.unit
def test_jsonapi_include_is_one_comma_separated_list_of_dotted_paths() -> None:
    assert _jsonapi("customer,lines.product") == {"customer": {}, "lines": {"product": {}}}
    assert _jsonapi("") == {}
    assert _jsonapi() == {}


@pytest.mark.unit
@pytest.mark.parametrize(
    "values",
    [
        ("customer,,lines",),
        ("customer,",),
        ("lines.",),
        ("customer", "lines"),
        ("lines.data.product",),
    ],
    ids=["empty-item", "trailing-comma", "trailing-dot", "repeated-param", "data-keyword"],
)
def test_jsonapi_rejects_malformed_include_with_400(values: tuple[str, ...]) -> None:
    assert _error(lambda: _jsonapi(*values)).status == 400


@pytest.mark.unit
def test_paths_that_share_prefixes_merge_and_duplicates_are_idempotent() -> None:
    merged = _stripe("lines", "lines.data.product", "lines.data.product", "customer")
    assert merged == {"lines": {"product": {}}, "customer": {}}
    assert edge_count(merged) == 3


@pytest.mark.unit
def test_depth_budget_bounds_a_cyclic_schema() -> None:
    assert _stripe("customer.referrer.referrer") == {"customer": {"referrer": {"referrer": {}}}}
    err = _error(lambda: _stripe("customer.referrer.referrer.referrer"))
    assert (err.status, err.code) == (400, "expand_too_deep")
    shallow = ExpandBudget(max_depth=1)
    assert _error(lambda: _stripe("lines.data.product", budget=shallow)).code == "expand_too_deep"


@pytest.mark.unit
def test_scopes_gate_each_edge_with_403_and_unknown_edges_with_400() -> None:
    err = _error(lambda: _stripe("customer", scopes=frozenset()))
    assert (err.status, err.code) == (403, "expand_forbidden")
    # the gate applies to an edge in the middle of a path, not only at its end
    deep = _error(lambda: _stripe("customer.referrer", scopes=frozenset({"payments:read"})))
    assert deep.status == 403
    assert _stripe("lines", scopes=frozenset()) == {"lines": {}}
    assert _error(lambda: _stripe("secret")).status == 400


@pytest.mark.unit
def test_path_count_length_and_alphabet_are_enforced_before_any_traversal() -> None:
    many = [f"lines{i}" for i in range(DEFAULT_BUDGET.max_paths + 1)]
    assert _error(lambda: parse_expand(many, style="stripe")).code == "too_many_expansions"
    long_path = ".".join(["customer"] * 40)
    assert _error(lambda: _stripe(long_path)).code == "invalid_expand"
    for bad in ("", "Customer", "customer;drop", "customer..referrer", "1customer", "a b"):
        assert _error(lambda bad=bad: _stripe(bad)).code == "invalid_expand", bad


@pytest.mark.unit
def test_worst_case_rows_multiplies_fanout_and_check_cost_enforces_the_budget() -> None:
    tree = _stripe("customer", "lines.data.product")
    # 100 invoices + 100 customers + 100*10 lines + 100*10 products
    assert worst_case_rows(tree, "invoice", 100) == 2_200
    assert worst_case_rows({}, "invoice", 7) == 7
    err = _error(lambda: check_cost(tree, "invoice", 100, DEFAULT_BUDGET))
    assert (err.status, err.code) == (400, "expansion_too_expensive")
    check_cost(tree, "invoice", 90, DEFAULT_BUDGET)  # 90 * 22 = 1980 <= 2000
    err = _error(lambda: check_cost(tree, "invoice", 91, DEFAULT_BUDGET))  # 2002 > 2000
    assert err.code == "expansion_too_expensive"


# ---------------------------------------------------------------- loading


def _measure(
    engine: Engine, ids: list[int], tree: ExpandTree, strategy: Strategy
) -> tuple[int, int, list[dict[str, Any]]]:
    with Session(engine) as session, count_queries(engine) as log:
        rows = load_invoices(session, ids, tree, tenant_id=1, strategy=strategy)
        out = [serialize_inline(r, "invoice", tree) for r in rows]
    return log.count, rows_returned(engine, log), out


@pytest.mark.unit
def test_selectin_query_count_is_the_edge_count_and_does_not_grow_with_rows(
    tmp_path: Path,
) -> None:
    tree = _stripe("customer", "lines.data.product", "payments")
    counts: list[int] = []
    for invoices in (5, 50):
        folder = tmp_path / f"n{invoices}"
        folder.mkdir()
        engine = _engine(folder, invoices=invoices)
        counts.append(_measure(engine, list(range(1, invoices + 1)), tree, "selectin")[0])
    assert counts == [1 + edge_count(tree)] * 2 == [5, 5]


@pytest.mark.unit
def test_lazy_baseline_is_n_plus_one_while_selectin_is_constant(tmp_path: Path) -> None:
    tree = _stripe("lines.data.product")
    n = 30
    engine = _engine(tmp_path, invoices=n, lines=2, products=4)
    lazy_queries, _, lazy_out = _measure(engine, list(range(1, n + 1)), tree, "lazy")
    selectin_queries, _, selectin_out = _measure(engine, list(range(1, n + 1)), tree, "selectin")
    # root + one lines query per invoice + one get per distinct product (identity map reuse)
    assert lazy_queries == 1 + n + 4
    assert selectin_queries == 3
    assert lazy_out == selectin_out


@pytest.mark.unit
def test_joinedload_of_two_collections_multiplies_rows_but_selectin_adds_them(
    tmp_path: Path,
) -> None:
    tree = _stripe("lines", "payments")
    n, lines, payments = 10, 5, 4
    engine = _engine(tmp_path, invoices=n, lines=lines, payments=payments)
    ids = list(range(1, n + 1))
    j_queries, j_rows, j_out = _measure(engine, ids, tree, "joined")
    s_queries, s_rows, s_out = _measure(engine, ids, tree, "selectin")
    assert j_queries == 1
    assert j_rows == n * lines * payments  # 200: the cartesian product
    assert s_queries == 3
    assert s_rows == n + n * lines + n * payments  # 100: the sum
    assert j_out == s_out


@pytest.mark.unit
def test_selectin_splits_its_in_list_into_chunks_of_500(tmp_path: Path) -> None:
    n = 1_200
    engine = _engine(tmp_path, invoices=n, lines=0, payments=1)
    queries, _, out = _measure(engine, list(range(1, n + 1)), _stripe("payments"), "selectin")
    assert queries == 1 + math.ceil(n / 500) == 4
    assert all(len(row["payments"]["data"]) == 1 for row in out)


@pytest.mark.unit
def test_collection_expansion_fetches_cap_plus_one_rows_and_reports_has_more(
    tmp_path: Path,
) -> None:
    n = 6
    engine = _engine(tmp_path, invoices=n, lines=25, payments=0)
    tree = _stripe("lines")
    _, rows, out = _measure(engine, list(range(1, n + 1)), tree, "selectin")
    assert rows == n + n * 11  # root rows + (cap + 1) per parent, not 25 per parent
    assert all(len(r["lines"]["data"]) == 10 and r["lines"]["has_more"] for r in out)
    _, joined_rows, _ = _measure(engine, list(range(1, n + 1)), tree, "joined")
    assert joined_rows == n * 25  # the uncapped strategy reads every child row


@pytest.mark.unit
@pytest.mark.parametrize(("lines", "has_more"), [(9, False), (10, False), (11, True)])
def test_has_more_flips_exactly_when_children_exceed_the_cap(
    tmp_path: Path, lines: int, has_more: bool
) -> None:
    engine = _engine(tmp_path, invoices=2, lines=lines, payments=0)
    _, _, out = _measure(engine, [1, 2], _stripe("lines"), "selectin")
    assert [r["lines"]["has_more"] for r in out] == [has_more, has_more]
    assert [len(r["lines"]["data"]) for r in out] == [min(lines, 10)] * 2


@pytest.mark.unit
def test_relationship_outside_the_tree_raises_instead_of_issuing_a_query(
    tmp_path: Path,
) -> None:
    engine = _engine(tmp_path, invoices=3)
    with Session(engine) as session, count_queries(engine) as log:
        rows = load_invoices(session, [1, 2, 3], {}, tenant_id=1)
        before = log.count
        with pytest.raises(InvalidRequestError, match="lazy='raise'"):
            _ = rows[0].lines
        assert log.count == before


@pytest.mark.unit
@pytest.mark.parametrize("strategy", ["selectin", "joined"])
def test_expanded_edge_that_crosses_a_tenant_boundary_is_not_loaded(
    tmp_path: Path, strategy: Strategy
) -> None:
    engine = _engine(tmp_path, invoices=6, customers=3)
    with Session(engine) as session:
        session.execute(update(Customer).where(Customer.id == 3).values(tenant_id=2))
        session.commit()
    tree = _stripe("customer")
    _, _, out = _measure(engine, list(range(1, 7)), tree, strategy)
    by_customer = {r["number"]: r["customer"] for r in out}
    # invoice i belongs to customer 1 + i % 3, so invoices 2 and 5 point at customer 3
    assert by_customer["INV-0002"] is None
    assert by_customer["INV-0005"] is None
    assert by_customer["INV-0001"]["id"] == "cus_2"
    # without expansion the foreign key still shows the id: only expansion is filtered
    _, _, plain = _measure(engine, list(range(1, 7)), {}, strategy)
    assert plain[1]["customer"] == "cus_3"


# ---------------------------------------------------------------- serialization


@pytest.mark.unit
def test_inline_shape_keeps_ids_until_an_edge_is_expanded(tmp_path: Path) -> None:
    engine = _engine(tmp_path, invoices=2, lines=1, payments=1, customers=2)
    _, _, bare = _measure(engine, [1], {}, "selectin")
    assert bare[0] == {
        "id": "in_1",
        "object": "invoice",
        "number": "INV-0001",
        "customer": "cus_2",
    }
    tree = _stripe("customer.referrer", "lines.data.product")
    _, _, full = _measure(engine, [1], tree, "selectin")
    invoice = full[0]
    assert invoice["customer"] == {
        "id": "cus_2",
        "object": "customer",
        "name": "customer 2",
        "referrer": {"id": "cus_1", "object": "customer", "name": "customer 1", "referrer": None},
    }
    assert invoice["lines"]["object"] == "list"
    assert invoice["lines"]["data"][0]["product"]["object"] == "product"
    assert "payments" not in invoice


@pytest.mark.unit
def test_compound_document_has_one_resource_object_per_type_and_id(tmp_path: Path) -> None:
    n = 20
    engine = _engine(tmp_path, invoices=n, lines=3, customers=5, products=4)
    tree = _jsonapi("customer,lines.product")
    with Session(engine) as session:
        rows = load_invoices(session, list(range(1, n + 1)), tree, tenant_id=1)
        doc = serialize_compound(rows, "invoice", tree)
        inline = [serialize_inline(r, "invoice", tree) for r in rows]
    keys = [(o["type"], o["id"]) for o in doc["included"]]
    assert len(keys) == len(set(keys))
    kinds = sorted({k[0] for k in keys})
    assert kinds == ["customer", "line", "product"]
    assert sum(k[0] == "customer" for k in keys) == 5
    assert sum(k[0] == "line" for k in keys) == n * 3
    assert sum(k[0] == "product" for k in keys) == 4
    # the inline shape repeats each customer per invoice; the compound shape does not
    assert sum(1 for r in inline if isinstance(r["customer"], dict)) == n


@pytest.mark.unit
def test_compound_document_is_fully_linked_through_intermediate_resources(
    tmp_path: Path,
) -> None:
    engine = _engine(tmp_path, invoices=4, lines=2, customers=2)
    tree = _jsonapi("lines.product")
    with Session(engine) as session:
        rows = load_invoices(session, [1, 2, 3, 4], tree, tenant_id=1)
        doc = serialize_compound(rows, "invoice", tree)
    reachable: set[tuple[str, str]] = set()
    by_key: dict[tuple[str, str], dict[str, Any]] = {
        (o["type"], o["id"]): o for o in doc["included"]
    }
    frontier: list[dict[str, Any]] = list(doc["data"])
    while frontier:
        obj = frontier.pop()
        for rel in obj.get("relationships", {}).values():
            data: Any = rel["data"]
            idents = cast("list[dict[str, str]]", data if isinstance(data, list) else [data])
            for ident in idents:
                key = (ident["type"], ident["id"])
                if key not in reachable:
                    reachable.add(key)
                    frontier.append(by_key[key])
    assert reachable == set(by_key)
    assert {k[0] for k in by_key} == {"line", "product"}  # lines come with products


@pytest.mark.unit
def test_compound_document_terminates_and_dedupes_on_a_reference_cycle(tmp_path: Path) -> None:
    engine = _engine(tmp_path, invoices=2, customers=2)
    with Session(engine) as session:
        session.execute(update(Customer).where(Customer.id == 1).values(referrer_id=2))
        session.commit()
    tree = _jsonapi("customer.referrer.referrer")
    with Session(engine) as session:
        rows = load_invoices(session, [1], tree, tenant_id=1)  # invoice 1 -> customer 2
        doc = serialize_compound(rows, "invoice", tree)
    assert [(o["type"], o["id"]) for o in doc["included"]] == [
        ("customer", "cus_2"),
        ("customer", "cus_1"),
    ]
    second = doc["included"][1]["relationships"]["referrer"]["data"]
    assert second == {"type": "customer", "id": "cus_2"}  # linkage kept, object not repeated


@pytest.mark.unit
def test_compound_to_many_linkage_is_truncated_at_the_cap_and_marked(tmp_path: Path) -> None:
    engine = _engine(tmp_path, invoices=1, lines=12, payments=0)
    tree = _jsonapi("lines")
    with Session(engine) as session:
        rows = load_invoices(session, [1], tree, tenant_id=1)
        doc = serialize_compound(rows, "invoice", tree)
    rel = doc["data"][0]["relationships"]["lines"]
    assert len(rel["data"]) == 10
    assert rel["meta"] == {"truncated": True}
    assert len(doc["included"]) == 10


# ---------------------------------------------------------------- HTTP


def _client(engine: Engine) -> httpx.AsyncClient:
    return httpx.AsyncClient(
        transport=httpx.ASGITransport(app=create_app(engine)), base_url="http://test"
    )


@pytest.mark.unit
@pytest.mark.asyncio
async def test_list_endpoint_expansion_costs_one_query_per_edge_at_any_page_size(
    tmp_path: Path,
) -> None:
    engine = _engine(tmp_path, invoices=100, customers=7)
    counts: dict[int, int] = {}
    async with _client(engine) as client:
        for limit in (5, 100):
            with count_queries(engine) as log:
                resp = await client.get(
                    "/v1/invoices",
                    params={"limit": limit, "expand[]": ["data.customer", "data.payments"]},
                    headers=HEADERS,
                )
            assert resp.status_code == 200
            body = resp.json()
            assert len(body["data"]) == limit
            assert body["data"][0]["customer"]["object"] == "customer"
            counts[limit] = log.count
    # page ids + root + customer + payments
    assert counts == {5: 4, 100: 4}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_bracket_and_percent_encoded_bracket_are_the_same_parameter(
    tmp_path: Path,
) -> None:
    engine = _engine(tmp_path, invoices=3)
    async with _client(engine) as client:
        raw = await client.get("/v1/invoices?limit=3&expand[]=data.customer", headers=HEADERS)
        enc = await client.get("/v1/invoices?limit=3&expand%5B%5D=data.customer", headers=HEADERS)
        plain = await client.get("/v1/invoices?limit=3&expand=data.customer", headers=HEADERS)
    assert raw.status_code == enc.status_code == 200
    assert raw.json() == enc.json()
    assert isinstance(raw.json()["data"][0]["customer"], dict)
    # the unbracketed name is a different parameter, which is silently ignored
    assert isinstance(plain.json()["data"][0]["customer"], str)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_errors_are_problem_json_with_403_for_scope_and_400_for_the_rest(
    tmp_path: Path,
) -> None:
    engine = _engine(tmp_path, invoices=3)
    async with _client(engine) as client:
        forbidden = await client.get("/v1/invoices?expand[]=data.customer")
        unknown = await client.get("/v1/invoices?expand[]=data.nope", headers=HEADERS)
        bare = await client.get("/v1/invoices?expand[]=customer", headers=HEADERS)
        deep = await client.get(
            "/v1/invoices?expand[]=data.customer.referrer.referrer.referrer", headers=HEADERS
        )
    assert forbidden.status_code == 403
    assert forbidden.headers["content-type"] == "application/problem+json"
    assert forbidden.json() == {
        "type": "about:blank",
        "title": "Forbidden",
        "status": 403,
        "detail": "'data.customer' needs scope customers:read",
        "code": "expand_forbidden",
    }
    assert [r.status_code for r in (unknown, bare, deep)] == [400, 400, 400]
    assert deep.json()["code"] == "expand_too_deep"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_expensive_expansion_is_refused_before_any_query_runs(tmp_path: Path) -> None:
    engine = _engine(tmp_path, invoices=100)
    async with _client(engine) as client:
        with count_queries(engine) as log:
            resp = await client.get(
                "/v1/invoices",
                params={"limit": 100, "expand[]": ["data.customer", "data.lines.data.product"]},
                headers=HEADERS,
            )
    assert resp.status_code == 400
    assert resp.json()["code"] == "expansion_too_expensive"
    assert log.count == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_retrieve_one_invoice_expands_and_hides_other_tenants(tmp_path: Path) -> None:
    engine = _engine(tmp_path, invoices=3, lines=2)
    async with _client(engine) as client:
        ok = await client.get("/v1/invoices/2?expand[]=lines.data.product", headers=HEADERS)
        other = await client.get("/v1/invoices/2", headers={**HEADERS, "x-tenant": "2"})
    assert ok.status_code == 200
    assert [ln["product"]["object"] for ln in ok.json()["lines"]["data"]] == ["product"] * 2
    assert other.status_code == 404


@pytest.mark.unit
@pytest.mark.asyncio
async def test_jsonapi_endpoint_returns_a_compound_document_with_included(
    tmp_path: Path,
) -> None:
    engine = _engine(tmp_path, invoices=10, lines=2, customers=3)
    async with _client(engine) as client:
        resp = await client.get(
            "/jsonapi/invoices?include=customer,lines.product&page[size]=10", headers=HEADERS
        )
        empty = await client.get("/jsonapi/invoices?include=&page[size]=2", headers=HEADERS)
    assert resp.status_code == 200
    assert resp.headers["content-type"] == "application/vnd.api+json"
    doc = resp.json()
    types = [o["type"] for o in doc["included"]]
    assert types.count("customer") == 3
    assert types.count("line") == 20
    # an include parameter that selects nothing still yields an included member
    assert empty.json()["included"] == []
    assert len(empty.json()["data"]) == 2


@pytest.mark.unit
@pytest.mark.asyncio
async def test_jsonapi_endpoint_rejects_unknown_parameters_and_bad_includes_with_400(
    tmp_path: Path,
) -> None:
    engine = _engine(tmp_path, invoices=3)
    async with _client(engine) as client:
        unknown = await client.get("/jsonapi/invoices?limit=2", headers=HEADERS)
        bad = await client.get("/jsonapi/invoices?include=nope", headers=HEADERS)
        twice = await client.get(
            "/jsonapi/invoices?include=lines&include=customer", headers=HEADERS
        )
        huge = await client.get(f"/jsonapi/invoices?{'z' * 5_000}=1", headers=HEADERS)
    assert [r.status_code for r in (unknown, bad, twice, huge)] == [400, 400, 400, 400]
    assert unknown.json()["code"] == "unknown_parameter"
    # the untrusted parameter name is echoed truncated, never in full
    assert huge.json()["detail"] == f"unsupported parameter {'z' * 40!r}"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_compound_dedup_pays_off_only_when_the_shared_resource_outweighs_its_linkage(
    tmp_path: Path,
) -> None:
    engine = _engine(tmp_path, invoices=50, lines=0, payments=0, customers=2)

    async def sizes() -> tuple[int, int]:
        async with _client(engine) as client:
            inline = await client.get(
                "/v1/invoices", params={"limit": 50, "expand[]": "data.customer"}, headers=HEADERS
            )
            compound = await client.get(
                "/jsonapi/invoices",
                params={"page[size]": 50, "include": "customer"},
                headers=HEADERS,
            )
        assert len(compound.json()["included"]) == 2
        return len(inline.content), len(compound.content)

    small_inline, small_compound = await sizes()
    assert small_compound > small_inline  # tiny customers: the envelope costs more than dedup saves
    with Session(engine) as session:
        session.execute(update(Customer).values(name="x" * 400))
        session.commit()
    big_inline, big_compound = await sizes()
    assert big_compound * 3 < big_inline  # 400-byte customers repeated 50 times inline
