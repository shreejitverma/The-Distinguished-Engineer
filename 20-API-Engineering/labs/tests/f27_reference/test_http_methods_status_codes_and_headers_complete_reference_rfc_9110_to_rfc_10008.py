"""Lab: the HTTP method, status code, and field reference table is checkable against the RFCs.

IANA fixtures below are rows copied from the registries fetched 2026-11-28:
https://www.iana.org/assignments/http-status-codes/http-status-codes-1.csv
https://www.iana.org/assignments/http-methods/methods.csv
https://www.iana.org/assignments/http-fields/field-names.csv
"""

from __future__ import annotations

import http
import re
import sys
from datetime import UTC, datetime

import h11
import httpx
import pytest
from fastapi import FastAPI
from starlette import status as starlette_status
from starlette.applications import Starlette
from starlette.exceptions import HTTPException, StarletteDeprecationWarning
from starlette.responses import PlainTextResponse, Response
from starlette.routing import Route
from uvicorn.protocols.http.h11_impl import STATUS_PHRASES

from api_labs.f01_http_semantics_and_wire_protocols.structured_fields import (
    Date,
    StructuredFieldError,
    parse,
    parse_item,
)
from api_labs.f27_reference.conformance import (
    FieldSyntaxError,
    accept_query_allows,
    check_lifecycle,
    lint_response,
    may_auto_retry,
    parse_http_date,
    parse_retry_after,
    query_cache_key,
)
from api_labs.f27_reference.reference_table import (
    FIELD_BY_NAME,
    FIELDS,
    HEURISTICALLY_CACHEABLE,
    METHODS,
    STATUS_BY_CODE,
    STATUSES,
    Cacheable,
    effective_status,
    status_class,
)

# (code, IANA Description) for every assigned code in the registry snapshot.
IANA_STATUS = """\
100 Continue|101 Switching Protocols|102 Processing|103 Early Hints|\
104 Upload Resumption Supported (TEMPORARY - registered 2024-11-13, extension registered \
2025-09-15, expires 2026-11-13)|200 OK|201 Created|202 Accepted|\
203 Non-Authoritative Information|204 No Content|205 Reset Content|206 Partial Content|\
207 Multi-Status|208 Already Reported|226 IM Used|300 Multiple Choices|301 Moved Permanently|\
302 Found|303 See Other|304 Not Modified|305 Use Proxy|306 (Unused)|307 Temporary Redirect|\
308 Permanent Redirect|400 Bad Request|401 Unauthorized|402 Payment Required|403 Forbidden|\
404 Not Found|405 Method Not Allowed|406 Not Acceptable|407 Proxy Authentication Required|\
408 Request Timeout|409 Conflict|410 Gone|411 Length Required|412 Precondition Failed|\
413 Content Too Large|414 URI Too Long|415 Unsupported Media Type|416 Range Not Satisfiable|\
417 Expectation Failed|418 (Unused)|421 Misdirected Request|422 Unprocessable Content|\
423 Locked|424 Failed Dependency|425 Too Early|426 Upgrade Required|428 Precondition Required|\
429 Too Many Requests|431 Request Header Fields Too Large|451 Unavailable For Legal Reasons|\
500 Internal Server Error|501 Not Implemented|502 Bad Gateway|503 Service Unavailable|\
504 Gateway Timeout|505 HTTP Version Not Supported|506 Variant Also Negotiates|\
507 Insufficient Storage|508 Loop Detected|510 Not Extended (OBSOLETED)|\
511 Network Authentication Required"""

# (Safe, Idempotent) from the HTTP Method Registry for the methods the table covers.
IANA_METHODS = {
    "GET": (True, True),
    "HEAD": (True, True),
    "POST": (False, False),
    "PUT": (False, True),
    "DELETE": (False, True),
    "CONNECT": (False, False),
    "OPTIONS": (True, True),
    "TRACE": (True, True),
    "PATCH": (False, False),
    "QUERY": (True, True),
}

# Status column of the HTTP Field Name Registry, and Structured Type where one is registered.
IANA_FIELD_STATUS = {"Accept-Charset": "deprecated", "Pragma": "deprecated", "Warning": "obsoleted"}
IANA_FIELD_SF = {
    "Accept-Query": "list",
    "Cache-Status": "list",
    "Content-Digest": "dictionary",
    "Deprecation": "item",
    "Priority": "dictionary",
    "Proxy-Status": "list",
    "Repr-Digest": "dictionary",
    "Signature": "dictionary",
    "Signature-Input": "dictionary",
}

NOW = datetime(2026, 11, 28, tzinfo=UTC)
PRE_313 = sys.version_info < (3, 13)
# http.HTTPStatus phrases that CPython 3.13 changed to the RFC 9110 names.
OLD_STDLIB_PHRASES = {
    413: "Request Entity Too Large",
    414: "Request-URI Too Long",
    416: "Requested Range Not Satisfiable",
    422: "Unprocessable Entity",
}


def _iana_rows() -> dict[int, str]:
    rows: dict[int, str] = {}
    for item in IANA_STATUS.split("|"):
        code, _, desc = item.partition(" ")
        rows[int(code)] = re.sub(r" \((TEMPORARY|OBSOLETED).*\)$", "", desc)
    return rows


# --- table versus registries -------------------------------------------------------------


@pytest.mark.unit
def test_status_table_matches_iana_registry_snapshot() -> None:
    iana = _iana_rows()
    assert set(STATUS_BY_CODE) == set(iana)
    assert {c: s.phrase for c, s in STATUS_BY_CODE.items()} == iana
    assert len(STATUSES) == len(STATUS_BY_CODE) == len(iana)


@pytest.mark.unit
def test_status_phrases_versus_stdlib_depend_on_the_cpython_release() -> None:
    mismatches = {
        s.value: s.phrase for s in http.HTTPStatus if STATUS_BY_CODE[s.value].phrase != s.phrase
    }
    expected = {418: "I'm a Teapot"}
    if PRE_313:
        expected |= OLD_STDLIB_PHRASES
    assert mismatches == expected
    assert {c for c in STATUS_BY_CODE if c not in {s.value for s in http.HTTPStatus}} == {104, 306}


@pytest.mark.unit
def test_method_properties_match_iana_registry_and_rfc_9110_invariants() -> None:
    assert {m.name: (m.safe, m.idempotent) for m in METHODS} == IANA_METHODS
    for m in METHODS:
        assert m.idempotent or not m.safe  # RFC 9110 Section 9.2.2: safe methods are idempotent
    assert {m.name for m in METHODS if m.cacheable is Cacheable.YES} == {"GET", "HEAD", "QUERY"}
    assert {m.name for m in METHODS if m.cacheable is Cacheable.CONDITIONAL} == {"POST", "PATCH"}
    assert [m.name for m in METHODS if m.request_content == "forbidden"] == ["CONNECT", "TRACE"]


@pytest.mark.unit
def test_heuristically_cacheable_codes_are_exactly_the_rfc_9110_section_15_1_list() -> None:
    listed = [200, 203, 204, 206, 300, 301, 308, 404, 405, 410, 414, 501]
    assert sorted(HEURISTICALLY_CACHEABLE) == listed


@pytest.mark.unit
def test_field_registry_status_and_structured_types_match_iana() -> None:
    for f in FIELDS:
        assert f.registry == IANA_FIELD_STATUS.get(f.name, "permanent"), f.name
    assert {f.name: f.sf_type for f in FIELDS if f.sf_type} == IANA_FIELD_SF
    assert len({f.name.lower() for f in FIELDS}) == len(FIELDS)
    assert FIELD_BY_NAME["allow"].list_based
    assert FIELD_BY_NAME["if-match"].list_based  # "*" / #entity-tag is still a list
    assert FIELD_BY_NAME["if-none-match"].list_based
    assert FIELD_BY_NAME["pragma"].list_based  # 1#pragma-directive
    assert FIELD_BY_NAME["accept-patch"].list_based  # 1#media-type (RFC 5789 Section 3.1)
    assert not FIELD_BY_NAME["content-length"].list_based
    # Set-Cookie cannot be combined into one line (RFC 9110 Section 5.3, RFC 6265 Section 3).
    assert not FIELD_BY_NAME["set-cookie"].list_based
    assert FIELD_BY_NAME["cookie"].direction == "request"


# --- status classes -----------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.parametrize(
    ("code", "cls", "treated_as"),
    [(471, 4, 400), (299, 2, 200), (599, 5, 500), (600, None, 500), (99, None, 500), (418, 4, 418)],
)
def test_unrecognized_status_is_treated_as_its_class_x00(
    code: int, cls: int | None, treated_as: int
) -> None:
    assert status_class(code) == cls
    assert effective_status(code) == treated_as


# --- field syntax -------------------------------------------------------------------------


@pytest.mark.unit
def test_structured_field_examples_parse_as_their_declared_type() -> None:
    for f in FIELDS:
        if f.sf_type and f.example:
            parse(f.example, f.sf_type)
    item = parse_item(FIELD_BY_NAME["deprecation"].example or "")
    assert item.value == Date(1688169599)


@pytest.mark.unit
def test_sunset_is_not_a_structured_field_while_deprecation_is() -> None:
    with pytest.raises(StructuredFieldError):
        parse_item("Sun, 30 Jun 2024 23:59:59 GMT")
    assert FIELD_BY_NAME["sunset"].sf_type is None
    assert FIELD_BY_NAME["deprecation"].sf_type == "item"


@pytest.mark.unit
def test_http_date_accepts_the_three_rfc_formats_and_rejects_utc_suffix() -> None:
    forms = [
        "Sun, 06 Nov 1994 08:49:37 GMT",
        "Sunday, 06-Nov-94 08:49:37 GMT",
        "Sun Nov  6 08:49:37 1994",
    ]
    parsed = {parse_http_date(t, now=NOW) for t in forms}
    assert parsed == {datetime(1994, 11, 6, 8, 49, 37, tzinfo=UTC)}
    bad_forms = (
        "Sun, 30 Jun 2024 23:59:59 UTC",
        "sun, 06 Nov 1994 08:49:37 GMT",
        " Sun, 06 Nov 1994 08:49:37 GMT",
    )
    for bad in bad_forms:
        with pytest.raises(FieldSyntaxError):
            parse_http_date(bad, now=NOW)


@pytest.mark.unit
def test_rfc850_two_digit_year_more_than_50_years_ahead_means_the_past_century() -> None:
    assert parse_http_date("Sunday, 06-Nov-94 08:49:37 GMT", now=NOW).year == 1994
    assert parse_http_date("Friday, 06-Nov-76 08:49:37 GMT", now=NOW).year == 2076
    assert parse_http_date("Saturday, 06-Nov-77 08:49:37 GMT", now=NOW).year == 1977


@pytest.mark.unit
def test_retry_after_is_delay_seconds_or_http_date() -> None:
    assert parse_retry_after("120", now=NOW).total_seconds() == 120
    delay = parse_retry_after("Sat, 28 Nov 2026 00:02:00 GMT", now=NOW)
    assert delay.total_seconds() == 120
    with pytest.raises(FieldSyntaxError):
        parse_retry_after("2 minutes", now=NOW)


@pytest.mark.unit
def test_sunset_before_deprecation_is_flagged() -> None:
    dep = "@1688169599"  # 2023-06-30T23:59:59Z
    assert check_lifecycle(dep, "Sun, 30 Jun 2024 23:59:59 GMT", now=NOW) == []
    assert check_lifecycle(dep, "Thu, 29 Jun 2023 23:59:59 GMT", now=NOW) != []
    not_sf = check_lifecycle(
        "Fri, 30 Jun 2023 23:59:59 GMT", "Sun, 30 Jun 2024 23:59:59 GMT", now=NOW
    )
    assert not_sf


# --- QUERY (RFC 10008) --------------------------------------------------------------------


@pytest.mark.unit
def test_accept_query_matches_media_ranges_with_wildcards_and_either_sf_type() -> None:
    value = '"application/jsonpath", application/sql;charset="UTF-8"'
    assert accept_query_allows(value, "application/jsonpath")
    assert accept_query_allows(value, "application/sql; charset=UTF-8")
    assert not accept_query_allows(value, "application/json")
    assert accept_query_allows("application/*", "application/x-www-form-urlencoded")
    assert not accept_query_allows("application/*", "text/plain")
    assert accept_query_allows("*/*", "text/plain")
    assert not accept_query_allows("*/json", "application/json")


@pytest.mark.unit
def test_query_is_retryable_and_post_is_not() -> None:
    assert may_auto_retry("QUERY")
    assert may_auto_retry("PUT")
    assert not may_auto_retry("POST")
    assert not may_auto_retry("PATCH")


@pytest.mark.unit
def test_query_cache_key_includes_content_and_media_type_but_get_key_does_not() -> None:
    a = query_cache_key("QUERY", "/feed", "application/json", b'{"q":"foo"}')
    b = query_cache_key("QUERY", "/feed", "application/json", b'{"q":"bar"}')
    c = query_cache_key("QUERY", "/feed", "application/sql", b'{"q":"foo"}')
    assert len({a, b, c}) == 3
    assert query_cache_key("GET", "/feed", "x", b"1") == query_cache_key("GET", "/feed", "y", b"2")
    with pytest.raises(ValueError, match="not keyed"):
        query_cache_key("POST", "/feed", "x", b"")


@pytest.mark.unit
def test_json_normalization_makes_whitespace_equal_but_also_merges_duplicate_keys() -> None:
    spaced = b'{ "q" : "foo" }'
    tight = b'{"q":"foo"}'
    args = ("QUERY", "/feed", "application/json")
    assert query_cache_key(*args, spaced) != query_cache_key(*args, tight)
    assert query_cache_key(*args, spaced, normalize_json=True) == query_cache_key(
        *args, tight, normalize_json=True
    )
    # RFC 10008 Section 4: normalization that differs from the resource's parser is a false
    # positive; a resource that treats duplicate keys as an error would answer these differently.
    dup, single = b'{"a":1,"a":2}', b'{"a":2}'
    assert query_cache_key(*args, dup, normalize_json=True) == query_cache_key(
        *args, single, normalize_json=True
    )


# --- the response linter ------------------------------------------------------------------


def _rules(method: str, status: int, headers: list[tuple[str, str]], body: bytes = b"") -> set[str]:
    return {v.rule for v in lint_response(method, status, headers, body)}


@pytest.mark.unit
@pytest.mark.parametrize(
    ("method", "status", "headers", "body", "rule"),
    [
        ("GET", 204, [], b"x", "content in a contentless response"),
        ("GET", 304, [], b"x", "content in a contentless response"),
        ("GET", 205, [], b"x", "content in a contentless response"),
        ("HEAD", 200, [("Content-Length", "1")], b"x", "content in a contentless response"),
        ("GET", 204, [("Content-Length", "0")], b"", "Content-Length forbidden"),
        ("CONNECT", 200, [("Content-Length", "0")], b"", "Content-Length forbidden"),
        ("CONNECT", 200, [("Transfer-Encoding", "x")], b"", "Transfer-Encoding on CONNECT 2xx"),
        ("GET", 401, [], b"", "missing WWW-Authenticate"),
        ("GET", 405, [], b"", "missing Allow"),
        ("GET", 407, [], b"", "missing Proxy-Authenticate"),
        ("GET", 426, [], b"", "missing Upgrade"),
        ("GET", 206, [], b"x", "206 without Content-Range"),
        ("GET", 650, [], b"", "status outside 100..599"),
    ],
)
def test_linter_flags_each_rfc_9110_requirement(
    method: str, status: int, headers: list[tuple[str, str]], body: bytes, rule: str
) -> None:
    assert rule in _rules(method, status, headers, body)


@pytest.mark.unit
def test_linter_accepts_conforming_responses() -> None:
    assert _rules("GET", 204, []) == set()
    assert _rules("GET", 401, [("www-authenticate", 'Bearer realm="x"')], b"{}") == set()
    assert _rules("GET", 405, [("Allow", "GET, HEAD")], b"no") == set()
    assert _rules("GET", 206, [("Content-Range", "bytes 0-1/9")], b"ab") == set()
    mp = [("Content-Type", "multipart/byteranges; boundary=x")]
    assert _rules("GET", 206, mp, b"--x") == set()
    assert _rules("HEAD", 200, [("Content-Length", "9")]) == set()
    assert _rules("CONNECT", 200, []) == set()


@pytest.mark.unit
def test_linter_levels_distinguish_must_from_should() -> None:
    must = lint_response("GET", 401, [], b"")
    assert [(v.level, v.ref) for v in must] == [("MUST", "RFC 9110 Section 15.5.2")]
    should = lint_response("POST", 201, [], b"{}")
    assert [(v.level, v.rule) for v in should] == [("SHOULD", "missing Location")]
    assert [v.level for v in lint_response("GET", 302, [], b"")] == ["SHOULD"]
    assert lint_response("GET", 416, [], b"")[0].level == "SHOULD"
    assert lint_response("GET", 416, [("Content-Range", "bytes */9")], b"") == []


# --- real implementations ---------------------------------------------------------------


async def _ok(_: object) -> Response:
    return PlainTextResponse("ok")


async def _no_content(_: object) -> Response:
    return Response(status_code=204)


async def _bad_no_content(_: object) -> Response:
    return Response("x", status_code=204)


def _client(app: Starlette | FastAPI) -> httpx.AsyncClient:
    return httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")


def _starlette() -> Starlette:
    return Starlette(
        routes=[
            Route("/items", _ok, methods=["GET"]),
            Route("/nc", _no_content, methods=["DELETE"]),
            Route("/bad", _bad_no_content, methods=["DELETE"]),
        ]
    )


@pytest.mark.unit
@pytest.mark.asyncio
async def test_starlette_405_sends_allow_with_head_added() -> None:
    async with _client(_starlette()) as client:
        resp = await client.post("/items")
    assert resp.status_code == 405
    allow = {m.strip() for m in resp.headers["allow"].split(",")}
    assert allow == {"GET", "HEAD"}  # Route adds HEAD whenever GET is listed
    assert lint_response("POST", 405, list(resp.headers.items()), resp.content) == []


@pytest.mark.unit
@pytest.mark.asyncio
async def test_starlette_does_not_answer_options_by_itself() -> None:
    async with _client(_starlette()) as client:
        resp = await client.options("/items")
    assert resp.status_code == 405


@pytest.mark.unit
@pytest.mark.asyncio
async def test_head_content_length_equals_the_get_content_length() -> None:
    async with _client(_starlette()) as client:
        get = await client.get("/items")
        head = await client.head("/items")
    assert head.content == b""
    assert head.headers["content-length"] == get.headers["content-length"] == "2"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_starlette_204_without_content_is_clean_and_with_content_is_flagged() -> None:
    async with _client(_starlette()) as client:
        clean = await client.delete("/nc")
        dirty = await client.delete("/bad")
    assert "content-length" not in clean.headers
    assert lint_response("DELETE", 204, list(clean.headers.items()), clean.content) == []
    assert dirty.content == b"x"
    assert "content in a contentless response" in _rules(
        "DELETE", 204, list(dirty.headers.items()), dirty.content
    )


@pytest.mark.unit
@pytest.mark.asyncio
async def test_fastapi_validation_failure_is_422_json_not_problem_json() -> None:
    app = FastAPI()

    @app.get("/n/{i}")
    async def read(i: int) -> dict[str, int]:
        return {"i": i}

    async with _client(app) as client:
        resp = await client.get("/n/abc")
    assert resp.status_code == 422
    assert resp.headers["content-type"] == "application/json"
    body = resp.json()
    assert set(body) == {"detail"}
    assert "type" not in body  # RFC 9457 would default `type` to about:blank


@pytest.mark.unit
def test_starlette_http_exception_default_detail_is_the_stdlib_phrase() -> None:
    expected = "Request Entity Too Large" if PRE_313 else "Content Too Large"
    assert HTTPException(413).detail == expected
    assert HTTPException(499).detail == ""


@pytest.mark.unit
def test_starlette_status_constants_are_registered_codes_and_old_names_warn() -> None:
    codes = {
        v for k, v in vars(starlette_status).items() if k.startswith("HTTP_") and isinstance(v, int)
    }
    assert codes <= set(STATUS_BY_CODE), sorted(codes - set(STATUS_BY_CODE))
    assert starlette_status.HTTP_413_CONTENT_TOO_LARGE == 413
    with pytest.warns(StarletteDeprecationWarning, match="HTTP_413_CONTENT_TOO_LARGE"):
        old = getattr(starlette_status, "HTTP_413_REQUEST_ENTITY_TOO_LARGE")  # noqa: B009
    assert old == 413


@pytest.mark.unit
def test_uvicorn_wire_reason_phrase_comes_from_the_running_cpython() -> None:
    assert STATUS_PHRASES[413] == http.HTTPStatus(413).phrase.encode()
    assert STATUS_PHRASES[413] == (b"Request Entity Too Large" if PRE_313 else b"Content Too Large")
    assert STATUS_PHRASES[306] == b""  # stdlib has no member for 306, so no phrase is sent
    assert STATUS_PHRASES[418] == b"I'm a Teapot"  # the registry says (Unused)


def _h11_server_after_get() -> h11.Connection:
    conn = h11.Connection(h11.SERVER)
    conn.receive_data(b"GET / HTTP/1.1\r\nHost: x\r\n\r\n")
    assert isinstance(conn.next_event(), h11.Request)
    assert isinstance(conn.next_event(), h11.EndOfMessage)
    return conn


@pytest.mark.unit
def test_h11_refuses_content_on_204_but_emits_a_forbidden_content_length() -> None:
    conn = _h11_server_after_get()
    wire = conn.send(h11.Response(status_code=204, headers=[("Content-Length", "1")]))
    assert wire == b"HTTP/1.1 204 \r\nContent-Length: 1\r\n\r\n"
    assert _rules("GET", 204, [("Content-Length", "1")]) == {"Content-Length forbidden"}
    with pytest.raises(h11.LocalProtocolError, match="Too much data"):
        conn.send(h11.Data(data=b"x"))


@pytest.mark.unit
def test_h11_sends_1xx_only_as_informational_response() -> None:
    conn = _h11_server_after_get()
    with pytest.raises(h11.LocalProtocolError, match=r"\[200, 1000\)"):
        conn.send(h11.Response(status_code=101, headers=[("Upgrade", "x")]))
    wire = conn.send(h11.InformationalResponse(status_code=103, headers=[("Link", "</a>")]))
    assert wire == b"HTTP/1.1 103 \r\nLink: </a>\r\n\r\n"
