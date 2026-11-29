"""Lab for "Reading Fielding's 2000 Dissertation": the hypertext constraint, audited."""

from __future__ import annotations

from typing import TYPE_CHECKING

import httpx
import pytest

from api_labs.f23_history_and_primary_sources.rest_transcript_audit import (
    BASE,
    DriverError,
    Exchange,
    Maturity,
    audit,
    build_clinic_app,
    corpus,
    drive_hypermedia,
    drive_template,
    extract_links,
    parse_link_header,
    record_hook,
    representation_overhead,
)

if TYPE_CHECKING:
    from starlette.applications import Starlette


def _client(app: Starlette, sink: list[Exchange]) -> httpx.AsyncClient:
    return httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app),
        base_url=BASE,
        event_hooks=record_hook(sink),
    )


@pytest.mark.unit
def test_link_header_comma_inside_quoted_title_does_not_split_a_link() -> None:
    value = '</a>; rel="next"; title="one, two", </b?x=1,2>; rel="prev"'
    links = parse_link_header(value, context="/")
    assert [(link.target, link.rel) for link in links] == [("/a", "next"), ("/b?x=1,2", "prev")]


@pytest.mark.unit
def test_location_is_an_offered_link_only_on_201_or_3xx() -> None:
    created = Exchange("POST", "/slots/s1/appointment", 201, response_headers=(("location", "a1"),))
    ok = Exchange("GET", "/slots", 200, response_headers=(("Location", "/elsewhere"),))
    assert [link.target for link in extract_links(created)] == ["/slots/s1/a1"]
    assert extract_links(ok) == ()


@pytest.mark.unit
@pytest.mark.parametrize(
    ("name", "level"),
    [
        ("rpc_single_endpoint", Maturity.LEVEL_0),
        ("uri_tunnel", Maturity.LEVEL_0),
        ("fixed_templates", Maturity.LEVEL_2),
        ("hal_links", Maturity.LEVEL_3),
        ("jsonapi_links", Maturity.LEVEL_3),
        ("link_header_paging", Maturity.LEVEL_1),
    ],
)
def test_corpus_transcripts_get_the_expected_level(name: str, level: Maturity) -> None:
    entry, exchanges = corpus()[name]
    assert audit(exchanges, entry).maturity is level


@pytest.mark.unit
def test_rpc_envelope_and_errors_tunnelled_in_200_are_counted() -> None:
    entry, exchanges = corpus()["rpc_single_endpoint"]
    result = audit(exchanges, entry)
    assert (result.distinct_paths, result.rpc_envelope_requests, result.errors_in_2xx) == (1, 3, 1)
    clean = audit(corpus()["hal_links"][1], "/")
    assert (clean.rpc_envelope_requests, clean.errors_in_2xx) == (0, 0)


@pytest.mark.unit
def test_template_transcript_flags_exactly_the_request_no_response_offered() -> None:
    entry, exchanges = corpus()["fixed_templates"]
    assert audit(exchanges, entry).undiscovered == ("POST /slots/s1/appointment",)


@pytest.mark.unit
def test_one_hard_coded_request_drops_a_hypermedia_transcript_to_level_2() -> None:
    entry, exchanges = corpus()["hal_links"]
    assert audit(exchanges, entry).maturity is Maturity.LEVEL_3
    tampered = (*exchanges, Exchange("GET", "/admin/slots", 200))
    result = audit(tampered, entry)
    assert result.undiscovered == ("GET /admin/slots",)
    assert result.maturity is Maturity.LEVEL_2


@pytest.mark.unit
def test_link_must_arrive_before_the_request_that_uses_it() -> None:
    entry, exchanges = corpus()["hal_links"]
    swapped = (exchanges[1], exchanges[0], exchanges[2])  # list requested before the root
    assert audit(swapped, entry).undiscovered == ("GET /slots",)


@pytest.mark.unit
def test_uri_template_link_offers_its_prefix_and_nothing_else() -> None:
    root = Exchange("GET", "/", 200, response_json={"_links": {"slots": {"href": "/slots{?date}"}}})
    good = Exchange("GET", "/slots?date=2026-01-04", 200)
    bad = Exchange("GET", "/other?date=2026-01-04", 200)
    assert audit((root, good), "/").undiscovered == ()
    assert audit((root, bad), "/").undiscovered == ("GET /other?date=2026-01-04",)


@pytest.mark.unit
def test_bare_url_fields_count_only_in_loose_mode() -> None:
    repo = Exchange("GET", "/repos/x", 200, response_json={"issues_url": "/repos/x/issues"})
    issues = Exchange("GET", "/repos/x/issues", 200)
    assert audit((repo, issues), "/repos/x").undiscovered == ("GET /repos/x/issues",)
    assert audit((repo, issues), "/repos/x", loose=True).undiscovered == ()
    assert audit((repo, issues), "/repos/x", loose=True).typed_links_seen == 0


@pytest.mark.unit
@pytest.mark.asyncio
async def test_link_following_driver_is_level_3_with_nothing_undiscovered() -> None:
    sink: list[Exchange] = []
    async with _client(build_clinic_app(), sink) as client:
        location = await drive_hypermedia(client, sink)
    result = audit(sink, "/")
    assert location == "/appointments/a1"
    assert [(e.method, e.target) for e in sink] == [
        ("GET", "/"),
        ("GET", "/slots"),
        ("POST", "/slots/s1/appointment"),
    ]
    assert (result.undiscovered, result.maturity) == ((), Maturity.LEVEL_3)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_namespace_move_breaks_the_template_driver_but_not_the_link_follower() -> None:
    moved = build_clinic_app(prefix="/v2")
    async with _client(moved, []) as client:
        with pytest.raises(DriverError, match="list returned 404"):
            await drive_template(client, [], prefix="")
    sink: list[Exchange] = []
    async with _client(build_clinic_app(prefix="/v2"), sink) as client:
        assert await drive_hypermedia(client, sink) == "/v2/appointments/a1"
    assert audit(sink, "/").undiscovered == ()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_template_driver_on_a_linkless_service_is_level_2_with_one_undiscovered() -> None:
    sink: list[Exchange] = []
    async with _client(build_clinic_app(hypermedia=False), sink) as client:
        await drive_template(client, sink, prefix="")
    result = audit(sink, "/slots")
    assert result.typed_links_seen == 1  # only the 201 Location header
    assert result.undiscovered == ("POST /slots/s1/appointment",)
    assert result.maturity is Maturity.LEVEL_2


@pytest.mark.unit
@pytest.mark.asyncio
async def test_audit_cannot_tell_template_driver_from_link_follower_on_linked_service() -> None:
    sink: list[Exchange] = []
    async with _client(build_clinic_app(hypermedia=True), sink) as client:
        await drive_template(client, sink, prefix="")
    result = audit(sink, "/slots")
    assert result.undiscovered == ()
    assert result.maturity is Maturity.LEVEL_3  # necessary condition met by coincidence


@pytest.mark.unit
@pytest.mark.asyncio
async def test_links_cost_bytes_and_the_table_is_reproducible() -> None:
    linked: list[Exchange] = []
    plain: list[Exchange] = []
    async with _client(build_clinic_app(hypermedia=True), linked) as client:
        await client.get("/slots")
    async with _client(build_clinic_app(hypermedia=False), plain) as client:
        await client.get("/slots")
    with_links = representation_overhead(linked, "/slots")
    without = representation_overhead(plain, "/slots")
    assert with_links > without > 0
    extra = with_links - without
    print(f"GET /slots body bytes: linked={with_links} plain={without} extra={extra}")
    head = (
        f"{'transcript':<20}{'reqs':>5}{'paths':>6}{'undisc':>7}{'typed':>6}{'rpc':>4}{'e200':>5}"
    )
    print(f"{head}  level")
    for name, (entry, exchanges) in corpus().items():
        r = audit(exchanges, entry)
        print(
            f"{name:<20}{r.requests:>5}{r.distinct_paths:>6}{len(r.undiscovered):>7}"
            f"{r.typed_links_seen:>6}{r.rpc_envelope_requests:>4}{r.errors_in_2xx:>5}  "
            f"{r.maturity.name}"
        )
