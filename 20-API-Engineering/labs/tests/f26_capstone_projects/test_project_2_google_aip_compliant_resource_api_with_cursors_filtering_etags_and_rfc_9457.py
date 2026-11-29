"""Acceptance tests for Project 2: the reference resource-oriented API."""

import asyncio
import datetime as dt
import itertools
from collections.abc import AsyncIterator, Callable
from pathlib import Path
from typing import Any

import httpx
import pytest
import pytest_asyncio
from sqlalchemy import event, select
from sqlalchemy.exc import InvalidRequestError
from sqlalchemy.ext.asyncio import AsyncEngine, create_async_engine

from api_labs.f05_pagination_filtering_and_query_patterns.opaque_page_token import Keyring
from api_labs.f26_capstone_projects.resource_api import (
    DOMAIN,
    INVALID_ARGUMENT,
    PROBLEM_BASE,
    Book,
    ExportWorker,
    Hooks,
    LibraryApi,
    Repository,
    aip_problem,
    build_app,
    etag_of,
)

KEYRING = Keyring({1: bytes(range(32))}, current=1)
BASE = "/v1/publishers/acme/books"
START = dt.datetime(2026, 1, 1)


def ticking_clock() -> Callable[[], dt.datetime]:
    ticks = itertools.count()
    return lambda: START + dt.timedelta(seconds=next(ticks))


def frozen_clock() -> Callable[[], dt.datetime]:
    return lambda: START


def counting_uids() -> Callable[[], str]:
    counter = itertools.count(1)
    return lambda: f"{next(counter):032x}"


class Harness:
    def __init__(self, api: LibraryApi, client: httpx.AsyncClient, engine: AsyncEngine) -> None:
        self.api = api
        self.client = client
        self.engine = engine

    async def create(self, book_id: str, **overrides: Any) -> httpx.Response:
        body = {"title": f"Title {book_id}", "author": "Ada", "page_count": 100} | overrides
        return await self.client.post(BASE, params={"book_id": book_id}, json=body)

    async def seed(self, count: int, publisher: str = "acme") -> None:
        for n in range(count):
            await self.api.repo.create(publisher, f"book-{n:03d}", f"Title {n}", "Ada", 100 + n)


@pytest_asyncio.fixture
async def make(tmp_path: Path) -> AsyncIterator[Callable[..., Any]]:
    """Factory fixture: build an app over a fresh SQLite file; dispose every engine at the end."""
    opened: list[tuple[AsyncEngine, httpx.AsyncClient]] = []

    async def factory(
        *,
        require_if_match: bool = True,
        clock: Callable[[], dt.datetime] | None = None,
        hooks: Hooks | None = None,
        raise_app_exceptions: bool = True,
        chunk: int = 2,
    ) -> Harness:
        engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / f'lib{len(opened)}.db'}")
        api = build_app(
            engine,
            KEYRING,
            require_if_match=require_if_match,
            clock=clock or ticking_clock(),
            new_uid=counting_uids(),
            hooks=hooks,
            export_chunk_size=chunk,
        )
        await api.repo.create_schema()
        transport = httpx.ASGITransport(app=api.app, raise_app_exceptions=raise_app_exceptions)
        client = httpx.AsyncClient(transport=transport, base_url="http://test")
        opened.append((engine, client))
        return Harness(api, client, engine)

    yield factory
    for engine, client in opened:
        await client.aclose()
        await engine.dispose()


def assert_problem(
    response: httpx.Response, status: int, slug: str, reason: str | None = None
) -> dict[str, Any]:
    """RFC 9457 conformance of one error response, plus the AIP-193 extension members."""
    assert response.status_code == status
    assert response.headers["content-type"] == "application/problem+json"
    assert response.headers["cache-control"] == "no-store"
    body: dict[str, Any] = response.json()
    assert body["type"] == f"{PROBLEM_BASE}/{slug}"
    assert body["status"] == status  # RFC 9457 Section 3.1.2: same code as the HTTP status
    assert body["domain"] == DOMAIN
    if reason is not None:
        assert body["reason"] == reason
    return body


# ----------------------------------------------------------------------------- AIP-154 / ETags


@pytest.mark.unit
@pytest.mark.asyncio
async def test_create_returns_201_location_and_matching_strong_etag(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    response = await h.create("dune")
    assert response.status_code == 201
    assert response.headers["location"] == "/v1/publishers/acme/books/dune"
    etag = response.headers["etag"]
    assert etag.startswith('"')
    assert not etag.startswith("W/")
    assert response.json()["etag"] == etag  # AIP-154: the body field equals the header
    assert response.json()["name"] == "publishers/acme/books/dune"
    assert (await h.client.get(f"{BASE}/dune")).headers["etag"] == etag


@pytest.mark.unit
@pytest.mark.asyncio
async def test_duplicate_create_is_409_already_exists(make: Callable[..., Any]) -> None:
    h: Harness = await make()
    await h.create("dune")
    assert_problem(await h.create("dune"), 409, "already-exists", "RESOURCE_ALREADY_EXISTS")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_if_none_match_uses_weak_comparison_and_returns_304_with_etag(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    etag = (await h.create("dune")).headers["etag"]
    hit = await h.client.get(f"{BASE}/dune", headers={"If-None-Match": f"W/{etag}"})
    assert hit.status_code == 304
    assert hit.headers["etag"] == etag
    assert hit.headers["cache-control"] == "private, no-cache"  # RFC 9110 Section 15.4.5
    assert hit.content == b""
    miss = await h.client.get(f"{BASE}/dune", headers={"If-None-Match": '"other"'})
    assert miss.status_code == 200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_patch_without_if_match_is_428_when_required(make: Callable[..., Any]) -> None:
    h: Harness = await make()
    await h.create("dune")
    response = await h.client.patch(f"{BASE}/dune", json={"title": "New"})
    assert_problem(response, 428, "precondition-required", "IF_MATCH_REQUIRED")
    assert (await h.client.get(f"{BASE}/dune")).json()["title"] == "Title dune"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_patch_with_current_etag_updates_and_rotates_the_etag(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    first = (await h.create("dune")).headers["etag"]
    ok = await h.client.patch(f"{BASE}/dune", json={"title": "New"}, headers={"If-Match": first})
    assert ok.status_code == 200
    assert ok.json()["title"] == "New"
    second = ok.headers["etag"]
    assert second != first
    stale = await h.client.patch(
        f"{BASE}/dune", json={"title": "Newer"}, headers={"If-Match": first}
    )
    assert_problem(stale, 412, "precondition-failed", "ETAG_MISMATCH")
    assert (await h.client.get(f"{BASE}/dune")).json()["title"] == "New"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_weak_validator_never_satisfies_if_match(make: Callable[..., Any]) -> None:
    h: Harness = await make()
    etag = (await h.create("dune")).headers["etag"]
    response = await h.client.patch(
        f"{BASE}/dune", json={"title": "New"}, headers={"If-Match": f"W/{etag}"}
    )
    assert_problem(response, 412, "precondition-failed")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_if_match_star_and_list_forms(make: Callable[..., Any]) -> None:
    h: Harness = await make()
    etag = (await h.create("dune")).headers["etag"]
    listed = await h.client.patch(
        f"{BASE}/dune", json={"title": "A"}, headers={"If-Match": f'"zzz", {etag}'}
    )
    assert listed.status_code == 200
    star = await h.client.patch(f"{BASE}/dune", json={"title": "B"}, headers={"If-Match": "*"})
    assert star.status_code == 200
    bad = await h.client.patch(f"{BASE}/dune", json={"title": "C"}, headers={"If-Match": "nope"})
    assert_problem(bad, 400, "invalid-argument", "MALFORMED_PRECONDITION")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_missing_resource_is_404_before_the_428_precondition(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    response = await h.client.patch(f"{BASE}/ghost", json={"title": "New"})
    assert_problem(response, 404, "not-found", "RESOURCE_NOT_FOUND")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_body_etag_mismatch_is_409_aborted_per_aip_154(make: Callable[..., Any]) -> None:
    h: Harness = await make(require_if_match=False)
    etag = (await h.create("dune")).headers["etag"]
    bad = await h.client.patch(f"{BASE}/dune", json={"title": "New", "etag": '"stale"'})
    body = assert_problem(bad, 409, "etag-mismatch", "ETAG_MISMATCH")
    assert body["rpc_code"] == "ABORTED"
    good = await h.client.patch(f"{BASE}/dune", json={"title": "New", "etag": etag})
    assert good.status_code == 200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unconditional_patch_is_allowed_when_if_match_is_optional(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make(require_if_match=False)
    await h.create("dune")
    assert (await h.client.patch(f"{BASE}/dune", json={"title": "New"})).status_code == 200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_concurrent_conditional_patches_exactly_one_wins(make: Callable[..., Any]) -> None:
    barrier = asyncio.Barrier(2)

    async def meet() -> None:
        await barrier.wait()  # both requests have read the row and passed the tag check

    h: Harness = await make(hooks=Hooks(after_read=meet))
    etag = (await h.create("dune")).headers["etag"]
    headers = {"If-Match": etag}
    first, second = await asyncio.gather(
        h.client.patch(f"{BASE}/dune", json={"title": "from-A"}, headers=headers),
        h.client.patch(f"{BASE}/dune", json={"title": "from-B"}, headers=headers),
    )
    assert sorted([first.status_code, second.status_code]) == [200, 412]
    loser = first if first.status_code == 412 else second
    winner = second if loser is first else first
    assert_problem(loser, 412, "precondition-failed")
    assert (await h.client.get(f"{BASE}/dune")).json()["title"] == winner.json()["title"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_concurrent_unconditional_patches_lose_with_409_not_a_silent_overwrite(
    make: Callable[..., Any],
) -> None:
    barrier = asyncio.Barrier(2)

    async def meet() -> None:
        await barrier.wait()

    h: Harness = await make(require_if_match=False, hooks=Hooks(after_read=meet))
    await h.create("dune")
    first, second = await asyncio.gather(
        h.client.patch(f"{BASE}/dune", json={"title": "from-A"}),
        h.client.patch(f"{BASE}/dune", json={"title": "from-B"}),
    )
    assert sorted([first.status_code, second.status_code]) == [200, 409]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_recreated_resource_gets_a_new_etag_even_at_version_one(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    old = (await h.create("dune")).headers["etag"]
    assert (await h.client.delete(f"{BASE}/dune", headers={"If-Match": old})).status_code == 204
    new = (await h.create("dune")).headers["etag"]
    assert new != old  # the ABA case: same name, same version, different generation
    stale = await h.client.patch(f"{BASE}/dune", json={"title": "X"}, headers={"If-Match": old})
    assert stale.status_code == 412


@pytest.mark.unit
def test_etag_depends_on_generation_and_version() -> None:
    assert etag_of("a", 1) != etag_of("b", 1)
    assert etag_of("a", 1) != etag_of("a", 2)
    assert etag_of("a", 1) == etag_of("a", 1)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_delete_requires_a_current_etag(make: Callable[..., Any]) -> None:
    h: Harness = await make()
    etag = (await h.create("dune")).headers["etag"]
    assert_problem(await h.client.delete(f"{BASE}/dune"), 428, "precondition-required")
    stale = await h.client.delete(f"{BASE}/dune", headers={"If-Match": '"stale"'})
    assert_problem(stale, 412, "precondition-failed")
    assert (await h.client.delete(f"{BASE}/dune", headers={"If-Match": etag})).status_code == 204
    assert_problem(await h.client.get(f"{BASE}/dune"), 404, "not-found")


# ------------------------------------------------------------------- AIP-158 / encrypted cursors


async def walk(h: Harness, query: dict[str, str]) -> list[str]:
    """Follow `next_page_token` to the end and return the book ids in order."""
    names: list[str] = []
    params = dict(query)
    for _ in range(100):
        body = (await h.client.get(BASE, params=params)).json()
        names.extend(book["name"].rsplit("/", 1)[1] for book in body["books"])
        if not body["next_page_token"]:
            return names
        params["page_token"] = body["next_page_token"]
    raise AssertionError("pagination did not terminate")


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize("clock_kind", ["ticking", "frozen"])
@pytest.mark.parametrize("order", ["create_time desc", "create_time asc"])
async def test_keyset_walk_has_no_duplicates_or_gaps_even_with_equal_timestamps(
    make: Callable[..., Any], clock_kind: str, order: str
) -> None:
    clock = ticking_clock() if clock_kind == "ticking" else frozen_clock()
    h: Harness = await make(clock=clock)
    await h.seed(11)
    expected = [f"book-{n:03d}" for n in range(11)]
    if order.endswith("desc"):
        expected.reverse()
    assert await walk(h, {"page_size": "3", "order_by": order}) == expected


@pytest.mark.unit
@pytest.mark.asyncio
async def test_page_size_may_change_between_pages_and_negative_is_invalid_argument(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    await h.seed(7)
    first = (await h.client.get(BASE, params={"page_size": "2"})).json()
    second = await h.client.get(
        BASE, params={"page_size": "4", "page_token": first["next_page_token"]}
    )
    assert len(second.json()["books"]) == 4
    negative = await h.client.get(BASE, params={"page_size": "-1"})
    assert_problem(negative, 400, "invalid-argument", "NEGATIVE_PAGE_SIZE")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_page_size_above_the_maximum_is_coerced_not_rejected(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    await h.seed(105)
    body = (await h.client.get(BASE, params={"page_size": "1000"})).json()
    assert len(body["books"]) == 100
    assert body["next_page_token"] != ""
    default = (await h.client.get(BASE)).json()
    assert len(default["books"]) == 50


@pytest.mark.unit
@pytest.mark.asyncio
async def test_last_page_has_an_empty_next_page_token(make: Callable[..., Any]) -> None:
    h: Harness = await make()
    await h.seed(3)
    body = (await h.client.get(BASE, params={"page_size": "3"})).json()
    assert len(body["books"]) == 3
    assert body["next_page_token"] == ""


@pytest.mark.unit
@pytest.mark.asyncio
async def test_cursor_is_opaque_fixed_length_and_leaks_no_position(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    await h.seed(6)
    token = (await h.client.get(BASE, params={"page_size": "2"})).json()["next_page_token"]
    other = (await h.client.get(BASE, params={"page_size": "3"})).json()["next_page_token"]
    assert len(token) == len(other) == 72  # 54 bytes of AES-256-GCM-SIV token, base64url
    assert token != other
    assert "book-" not in token
    assert all(c.isalnum() or c in "-_" for c in token)  # URL-safe, no padding


@pytest.mark.unit
@pytest.mark.asyncio
async def test_tampered_cursor_is_rejected_with_one_generic_problem(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    await h.seed(6)
    token = (await h.client.get(BASE, params={"page_size": "2"})).json()["next_page_token"]
    flipped = token[:-1] + ("A" if token[-1] != "A" else "B")
    for bad in (flipped, token[:-4], "!!!", token + "AAAA"):
        response = await h.client.get(BASE, params={"page_token": bad})
        assert_problem(response, 400, "invalid-page-token", "INVALID_PAGE_TOKEN")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_cursor_is_bound_to_parent_filter_order_and_principal(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    await h.seed(6)
    await h.seed(6, publisher="other")
    token = (await h.client.get(BASE, params={"page_size": "2"})).json()["next_page_token"]

    def replay(url: str, **params: str) -> Any:
        return h.client.get(url, params={"page_token": token, **params})

    assert (await replay(BASE)).status_code == 200
    assert (await replay("/v1/publishers/other/books")).status_code == 400
    assert (await replay(BASE, filter='status = "draft"')).status_code == 400
    assert (await replay(BASE, order_by="create_time asc")).status_code == 400
    other_user = await h.client.get(
        BASE, params={"page_token": token}, headers={"X-Principal": "eve"}
    )
    assert other_user.status_code == 400


@pytest.mark.unit
@pytest.mark.asyncio
async def test_equivalent_filter_spellings_share_a_cursor(make: Callable[..., Any]) -> None:
    h: Harness = await make()
    await h.seed(6)
    first = await h.client.get(BASE, params={"page_size": "2", "filter": 'status="draft"'})
    token = first.json()["next_page_token"]
    again = await h.client.get(BASE, params={"page_token": token, "filter": 'status   =   "draft"'})
    assert again.status_code == 200  # the token binds the canonical AST, not the raw text


# ------------------------------------------------------------------------- AIP-160 / filters


async def titles(h: Harness, flt: str) -> list[str]:
    response = await h.client.get(BASE, params={"filter": flt, "order_by": "create_time asc"})
    assert response.status_code == 200, response.text
    return [b["title"] for b in response.json()["books"]]


async def seed_catalog(h: Harness) -> None:
    rows = [
        ("a", "Alpha Guide", "Ann", 100, "published"),
        ("b", "Beta Guide", "Bob", 300, "draft"),
        ("c", "Gamma", "Ann", 500, "published"),
        ("d", "Delta", "Bob", 700, "draft"),
    ]
    for book_id, title, author, pages, status in rows:
        etag = (
            await h.client.post(
                BASE,
                params={"book_id": book_id},
                json={"title": title, "author": author, "page_count": pages},
            )
        ).headers["etag"]
        if status == "published":
            patched = await h.client.patch(
                f"{BASE}/{book_id}", json={"status": "published"}, headers={"If-Match": etag}
            )
            assert patched.status_code == 200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_filter_compiles_comparisons_negation_wildcards_and_joined_fields(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    await seed_catalog(h)
    assert await titles(h, 'status = "published"') == ["Alpha Guide", "Gamma"]
    assert await titles(h, "page_count >= 300 AND page_count < 700") == ["Beta Guide", "Gamma"]
    assert await titles(h, 'NOT status = "published"') == ["Beta Guide", "Delta"]
    assert await titles(h, '-status = "published"') == ["Beta Guide", "Delta"]
    assert await titles(h, 'title = "*Guide"') == ["Alpha Guide", "Beta Guide"]
    assert await titles(h, 'author.display_name = "Bob"') == ["Beta Guide", "Delta"]
    assert await titles(h, 'create_time >= "2026-01-01T00:00:03Z"') == ["Gamma", "Delta"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_or_binds_tighter_than_and_as_aip_160_specifies(make: Callable[..., Any]) -> None:
    h: Harness = await make()
    await seed_catalog(h)
    # AIP-160: `a AND b OR c` is `a AND (b OR c)`. A left-to-right reading would give a
    # different answer: (status=published AND pages=100) OR pages=700 -> Alpha Guide, Delta.
    flt = 'status = "published" AND page_count = 100 OR page_count = 500'
    assert await titles(h, flt) == ["Alpha Guide", "Gamma"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_filter_values_are_bound_parameters_never_sql(make: Callable[..., Any]) -> None:
    h: Harness = await make()
    await seed_catalog(h)
    assert await titles(h, "title = \"x' OR '1'='1\"") == []
    assert await titles(h, 'title = "a\\" OR title != \\"zzz"') == []
    still = await h.client.get(BASE)
    assert len(still.json()["books"]) == 4


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize(
    "bad",
    [
        'secret = "x"',  # not allowlisted
        "page_count = hello",  # wrong type
        'status = "archived"',  # outside the enum
        'status < "draft"',  # ordering on an enum
        "(" * 40 + 'title = "x"' + ")" * 40,  # depth budget
        'title = "x',  # unterminated string
        "contains(title, 'x')",  # functions are not supported
    ],
)
async def test_invalid_filter_is_400_invalid_filter_with_the_offset(
    make: Callable[..., Any], bad: str
) -> None:
    h: Harness = await make()
    body = assert_problem(
        await h.client.get(BASE, params={"filter": bad}), 400, "invalid-filter", "INVALID_FILTER"
    )
    assert body["rpc_code"] == "INVALID_ARGUMENT"
    assert body["metadata"]["offset"].isdigit()


# --------------------------------------------------------------------------------- N+1 guard


@pytest.mark.unit
@pytest.mark.asyncio
async def test_list_issues_one_select_whatever_the_page_size(make: Callable[..., Any]) -> None:
    h: Harness = await make()
    await h.seed(40)
    statements: list[str] = []

    @event.listens_for(h.engine.sync_engine, "before_cursor_execute")
    def record(*args: Any) -> None:
        statements.append(str(args[2]))

    counts: dict[int, int] = {}
    for size in (1, 5, 40):
        statements.clear()
        response = await h.client.get(BASE, params={"page_size": str(size)})
        assert len(response.json()["books"]) == size
        counts[size] = len([s for s in statements if s.lstrip().upper().startswith("SELECT")])
    assert counts == {1: 1, 5: 1, 40: 1}


@pytest.mark.unit
@pytest.mark.asyncio
async def test_an_unloaded_relationship_raises_instead_of_lazy_loading(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    await h.seed(2)
    async with h.api.repo.factory() as session:
        book = (await session.execute(select(Book).order_by(Book.id))).scalars().first()
        assert book is not None
        with pytest.raises(InvalidRequestError, match="lazy='raise'"):
            _ = book.author


# ----------------------------------------------------------------------- RFC 9457 error shape


@pytest.mark.unit
@pytest.mark.asyncio
async def test_validation_errors_carry_json_pointers_and_never_echo_input(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    response = await h.client.post(
        BASE,
        params={"book_id": "dune"},
        json={"title": "ok", "author": "Ada", "page_count": 0, "sneaky": "hunter2-secret"},
    )
    body = assert_problem(response, 400, "invalid-argument", "REQUEST_VALIDATION_FAILED")
    pointers = {e["pointer"] for e in body["errors"] if "pointer" in e}
    assert pointers == {"#/page_count", "#/sneaky"}
    assert "hunter2-secret" not in response.text


@pytest.mark.unit
@pytest.mark.asyncio
async def test_malformed_json_and_bad_ids_are_problems_too(make: Callable[..., Any]) -> None:
    h: Harness = await make()
    broken = await h.client.post(
        BASE,
        params={"book_id": "dune"},
        content=b"{nope",
        headers={"Content-Type": "application/json"},
    )
    assert_problem(broken, 400, "invalid-argument")
    bad_id = await h.create("Not_Valid")
    assert_problem(bad_id, 400, "invalid-argument", "INVALID_RESOURCE_ID")
    missing = await h.client.post(BASE, json={"title": "t", "author": "a", "page_count": 1})
    assert_problem(missing, 400, "invalid-argument")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_router_errors_use_about_blank_and_keep_the_allow_header(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    unknown = await h.client.get("/v2/nothing")
    assert unknown.headers["content-type"] == "application/problem+json"
    assert unknown.json()["type"] == "about:blank"
    assert unknown.json()["title"] == "Not Found"
    wrong_method = await h.client.put(f"{BASE}/dune")
    assert wrong_method.status_code == 405
    assert wrong_method.headers["content-type"] == "application/problem+json"
    assert "GET" in wrong_method.headers["allow"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unhandled_exception_becomes_a_generic_500_without_leaking(
    make: Callable[..., Any],
) -> None:
    async def explode() -> None:
        raise RuntimeError("connect failed: postgres://app:hunter2@db.internal:5432")

    h: Harness = await make(hooks=Hooks(after_read=explode), raise_app_exceptions=False)
    etag = (await h.create("dune")).headers["etag"]
    response = await h.client.patch(f"{BASE}/dune", json={"title": "x"}, headers={"If-Match": etag})
    assert response.status_code == 500
    assert response.headers["content-type"] == "application/problem+json"
    assert response.json()["type"] == "about:blank"
    assert "hunter2" not in response.text
    assert "postgres" not in response.text


@pytest.mark.unit
@pytest.mark.asyncio
async def test_each_occurrence_has_its_own_instance_uri(make: Callable[..., Any]) -> None:
    h: Harness = await make()
    first = (await h.client.get(f"{BASE}/ghost")).json()["instance"]
    second = (await h.client.get(f"{BASE}/ghost")).json()["instance"]
    assert first.startswith("urn:uuid:")
    assert first != second


@pytest.mark.unit
def test_aip_193_reason_syntax_is_enforced_at_construction() -> None:
    aip_problem(INVALID_ARGUMENT, rpc_code="INVALID_ARGUMENT", reason="OK_REASON", detail="d")
    for bad in ("lower_case", "TRAILING_", "_LEADING", "X", "A" * 64, "HAS-DASH"):
        with pytest.raises(ValueError, match="reason"):
            aip_problem(INVALID_ARGUMENT, rpc_code="INVALID_ARGUMENT", reason=bad, detail="d")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_openapi_declares_problem_json_for_error_responses(make: Callable[..., Any]) -> None:
    h: Harness = await make()
    spec: dict[str, Any] = (await h.client.get("/openapi.json")).json()
    patch = spec["paths"]["/v1/publishers/{publisher}/books/{book_id}"]["patch"]
    for status in ("404", "409", "412", "428"):
        assert "application/problem+json" in patch["responses"][status]["content"]
    assert "ProblemOut" in spec["components"]["schemas"]


# --------------------------------------------------------------------------- AIP-151 / LROs


async def start_export(h: Harness, flt: str = "") -> httpx.Response:
    return await h.client.post("/v1/publishers/acme/books:export", json={"filter": flt})


@pytest.mark.unit
@pytest.mark.asyncio
async def test_export_returns_202_operation_and_polling_reaches_done(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make(chunk=2)
    await h.seed(5)
    started = await start_export(h)
    assert started.status_code == 202
    location = started.headers["location"]
    assert started.headers["retry-after"] == "1"
    first = started.json()
    assert first["done"] is False
    assert first["metadata"]["totalCount"] == 5
    progress: list[int] = []
    op_id = first["name"].removeprefix("operations/")
    for _ in range(5):
        poll = (await h.client.get(location)).json()
        progress.append(poll["metadata"]["processedCount"])
        if poll["done"]:
            break
        await h.api.worker.step(op_id)
    assert progress == [0, 2, 4, 5]
    final = (await h.client.get(location)).json()
    assert final["done"] is True
    assert final["response"]["exportedCount"] == 5
    assert final["response"]["pageCountSum"] == sum(100 + n for n in range(5))
    assert "error" not in final


@pytest.mark.unit
@pytest.mark.asyncio
async def test_export_honors_its_filter(make: Callable[..., Any]) -> None:
    h: Harness = await make()
    await h.seed(6)
    started = await start_export(h, "page_count >= 103")
    await h.api.worker.drain()
    final = (await h.client.get(started.headers["location"])).json()
    assert final["response"]["exportedCount"] == 3


@pytest.mark.unit
@pytest.mark.asyncio
async def test_second_export_while_one_runs_is_409_aborted_pointing_at_the_first(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    await h.seed(3)
    first = await start_export(h)
    second = await start_export(h)
    body = assert_problem(second, 409, "operation-in-progress", "OPERATION_IN_PROGRESS")
    assert body["rpc_code"] == "ABORTED"
    assert body["metadata"]["operation"] == first.json()["name"]
    assert second.headers["location"] == first.headers["location"]
    await h.api.worker.drain()
    assert (await start_export(h)).status_code == 202  # the parent is free again


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_new_worker_resumes_from_the_committed_checkpoint(make: Callable[..., Any]) -> None:
    h: Harness = await make(chunk=2)
    await h.seed(5)
    started = await start_export(h)
    op_id = started.json()["name"].removeprefix("operations/")
    await h.api.worker.step(op_id)  # one chunk committed, then the "process" dies
    successor = ExportWorker(Repository(h.engine), chunk_size=2)
    await successor.drain()
    final = (await h.client.get(started.headers["location"])).json()
    assert final["response"]["exportedCount"] == 5  # no row counted twice, none skipped


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_failing_worker_ends_the_operation_with_a_status_not_a_leak(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    await h.seed(5)

    def fault(processed: int) -> None:
        if processed >= 2:
            raise RuntimeError("disk full at /var/secret/path")

    h.api.worker.fault = fault
    started = await start_export(h)
    await h.api.worker.drain()
    final = (await h.client.get(started.headers["location"])).json()
    assert final["done"] is True
    assert final["error"]["code"] == 13
    assert "secret" not in str(final)
    assert "response" not in final


@pytest.mark.unit
@pytest.mark.asyncio
async def test_start_errors_are_ordinary_errors_and_create_no_operation(
    make: Callable[..., Any],
) -> None:
    h: Harness = await make()
    bad = await start_export(h, 'nope = "x"')
    assert_problem(bad, 400, "invalid-filter")
    assert (await start_export(h)).status_code == 202  # nothing was left running
    assert_problem(await h.client.get("/v1/operations/unknown"), 404, "not-found")
