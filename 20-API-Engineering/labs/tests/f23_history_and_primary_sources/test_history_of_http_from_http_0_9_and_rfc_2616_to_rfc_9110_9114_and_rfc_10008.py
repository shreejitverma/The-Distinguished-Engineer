"""Tests for thirty-five years of HTTP protocol evolution and RFC 10008.

Verifies HTTP/0.9 (1991), HTTP/1.1 (RFC 2616, RFC 7230, RFC 9112), HTTP Semantics (RFC 9110),
and RFC 10008 (QUERY method and Accept-Query header) against specification requirements.
"""

from __future__ import annotations

import httpx
import pytest

from api_labs.f23_history_and_primary_sources.http_evolution import (
    AcceptQueryHeader,
    HTTPProtocolError,
    compute_rfc10008_cache_key,
    create_rfc10008_asgi_app,
    format_http_0_9_response,
    get_method_semantics,
    parse_http_0_9_request,
    parse_http_1_1_request,
    validate_rfc10008_query_request,
)


@pytest.mark.unit
def test_http_0_9_wire_parsing_and_response() -> None:
    """HTTP/0.9 (1991) allows only 'GET <target>' without headers or status line."""
    raw = b"GET /hypertext/WWW/TheProject.html\r\n"
    target = parse_http_0_9_request(raw)
    assert target == "/hypertext/WWW/TheProject.html"

    doc = b"<html><title>WorldWideWeb</title><body>Welcome</body></html>"
    resp = format_http_0_9_response(doc)
    assert resp == doc

    # HTTP/0.9 rejects POST or protocol version
    with pytest.raises(HTTPProtocolError):
        parse_http_0_9_request(b"POST /hypertext\r\n")

    with pytest.raises(HTTPProtocolError):
        parse_http_0_9_request(b"GET /index.html HTTP/1.0\r\n")


@pytest.mark.unit
def test_http_1_1_mandatory_host_header() -> None:
    """RFC 9112 Section 3.2 and RFC 2616 Section 14.23 require a Host header."""
    valid_wire = (
        b"GET /v1/status HTTP/1.1\r\nHost: api.example.com\r\nUser-Agent: curl/8.5.0\r\n\r\n"
    )
    req = parse_http_1_1_request(valid_wire)
    assert req.method == "GET"
    assert req.headers["host"] == "api.example.com"

    # Missing Host header must be rejected with 400
    missing_host_wire = b"GET /v1/status HTTP/1.1\r\nUser-Agent: curl/8.5.0\r\n\r\n"
    with pytest.raises(HTTPProtocolError) as exc_info:
        parse_http_1_1_request(missing_host_wire)
    assert exc_info.value.status_code == 400
    assert "Host" in exc_info.value.message

    # An empty Host value is valid when the target URI has no authority (RFC 9112 Section 3.2)
    empty_host_wire = b"GET /v1/status HTTP/1.1\r\nHost:\r\n\r\n"
    assert parse_http_1_1_request(empty_host_wire).headers["host"] == ""

    # Duplicate Host header must be rejected with 400
    dup_host_wire = (
        b"GET /v1/status HTTP/1.1\r\nHost: alpha.example.com\r\nHost: beta.example.com\r\n\r\n"
    )
    with pytest.raises(HTTPProtocolError) as exc_info:
        parse_http_1_1_request(dup_host_wire)
    assert exc_info.value.status_code == 400
    assert "Duplicate Host" in exc_info.value.message


@pytest.mark.unit
def test_http_1_1_obs_fold_rejection() -> None:
    """RFC 9112 Section 5.2 and RFC 7230 Section 3.2.4 mandate obs-fold rejection."""
    wire_with_obs_fold = (
        b"GET /api HTTP/1.1\r\nHost: example.com\r\nX-Folded: line1\r\n line2\r\n\r\n"
    )
    with pytest.raises(HTTPProtocolError) as exc_info:
        parse_http_1_1_request(wire_with_obs_fold)
    assert exc_info.value.status_code == 400
    assert "obs-fold" in exc_info.value.message


@pytest.mark.unit
def test_http_1_1_chunked_transfer_encoding_and_trailers() -> None:
    """RFC 9112 Section 7.1 chunked decoding with extensions and trailing headers."""
    chunked_wire = (
        b"POST /upload HTTP/1.1\r\n"
        b"Host: upload.example.com\r\n"
        b"Transfer-Encoding: chunked\r\n"
        b"Trailer: X-Checksum-Sha256\r\n"
        b"\r\n"
        b"5;name=first\r\n"
        b"hello\r\n"
        b"6\r\n"
        b" world\r\n"
        b"0\r\n"
        b"x-checksum-sha256: e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855\r\n"
        b"\r\n"
    )
    req = parse_http_1_1_request(chunked_wire)
    assert req.body == b"hello world"
    assert "x-checksum-sha256" in req.trailers
    assert req.trailers["x-checksum-sha256"].startswith("e3b0c442")


@pytest.mark.unit
def test_http_1_1_transfer_encoding_overrides_content_length() -> None:
    """RFC 9112 Section 6.3 item 3: Transfer-Encoding overrides Content-Length."""
    dual_framing_wire = (
        b"POST /smuggle HTTP/1.1\r\n"
        b"Host: proxy.internal\r\n"
        b"Content-Length: 99\r\n"
        b"Transfer-Encoding: chunked\r\n"
        b"\r\n"
        b"4\r\n"
        b"wiki\r\n"
        b"0\r\n"
        b"\r\n"
    )
    req = parse_http_1_1_request(dual_framing_wire)
    # Body must be 4 bytes decoded from chunked stream, ignoring Content-Length: 99
    assert req.body == b"wiki"


@pytest.mark.unit
def test_rfc_9110_method_semantics_matrix() -> None:
    """RFC 9110 Section 9 and RFC 10008 Section 2 safety, idempotency, and cacheability."""
    get_sem = get_method_semantics("GET")
    assert get_sem.is_safe
    assert get_sem.is_idempotent
    assert get_sem.is_cacheable

    post_sem = get_method_semantics("POST")
    assert not post_sem.is_safe
    assert not post_sem.is_idempotent
    assert post_sem.is_cacheable

    put_sem = get_method_semantics("PUT")
    assert not put_sem.is_safe
    assert put_sem.is_idempotent
    assert not put_sem.is_cacheable

    delete_sem = get_method_semantics("DELETE")
    assert not delete_sem.is_safe
    assert delete_sem.is_idempotent
    assert not delete_sem.is_cacheable

    query_sem = get_method_semantics("QUERY")
    assert query_sem.is_safe
    assert query_sem.is_idempotent
    assert query_sem.is_cacheable
    assert query_sem.request_body_allowed
    assert query_sem.response_body_allowed


@pytest.mark.unit
def test_rfc_10008_query_validation() -> None:
    """RFC 10008 Section 2 and 2.1 validation rules for QUERY requests."""
    accept_query = AcceptQueryHeader(["application/json", "application/jsonpath"])

    # 1. Missing Content-Type fails with 400
    with pytest.raises(HTTPProtocolError) as exc_400:
        validate_rfc10008_query_request({}, b'{"query": "status"}', accept_query)
    assert exc_400.value.status_code == 400
    assert "Content-Type" in exc_400.value.message

    # 2. Unsupported Content-Type fails with 415
    headers_xml = {"content-type": "application/xml"}
    with pytest.raises(HTTPProtocolError) as exc_415:
        validate_rfc10008_query_request(headers_xml, b"<query/>", accept_query)
    assert exc_415.value.status_code == 415

    # 3. Empty content is inconsistent with its media type: 400 (RFC 10008 Section 2.1)
    headers_json = {"content-type": "application/json"}
    with pytest.raises(HTTPProtocolError) as exc_empty:
        validate_rfc10008_query_request(headers_json, b"", accept_query)
    assert exc_empty.value.status_code == 400
    assert "inconsistent" in exc_empty.value.message

    # 4. Valid JSON query passes
    norm_type = validate_rfc10008_query_request(headers_json, b'{"filter": "active"}', accept_query)
    assert norm_type == "application/json"


@pytest.mark.unit
def test_rfc_10008_cache_key_determinism() -> None:
    """RFC 10008 Section 2.7 cache key incorporates target, metadata, and body hash."""
    uri = "https://api.example.com/api/v1/search"
    content_type = "application/json; charset=utf-8"
    body_a = b'{"status": "active"}'
    body_b = b'{"status": "degraded"}'

    key_a1 = compute_rfc10008_cache_key(uri, content_type, body_a)
    key_a2 = compute_rfc10008_cache_key(uri, content_type, body_a)
    key_b = compute_rfc10008_cache_key(uri, content_type, body_b)

    assert key_a1 == key_a2
    assert key_a1 != key_b


@pytest.mark.unit
@pytest.mark.asyncio
async def test_rfc_10008_asgi_endpoint_execution() -> None:
    """End-to-end ASGI execution of RFC 10008 QUERY method with Starlette."""
    app = create_rfc10008_asgi_app()

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:
        # 1. Discover support via OPTIONS
        opts_resp = await client.request("OPTIONS", "/api/v1/search")
        assert opts_resp.status_code == 204
        assert "QUERY" in opts_resp.headers.get("Allow", "")
        assert "application/json" in opts_resp.headers.get("Accept-Query", "")

        # 2. Send successful QUERY
        query_payload = {"status": "active"}
        resp = await client.request(
            "QUERY",
            "/api/v1/search",
            json=query_payload,
            headers={"Content-Type": "application/json"},
        )
        assert resp.status_code == 200
        data = resp.json()
        assert data["count"] == 2
        assert all(item["status"] == "active" for item in data["data"])
        assert "Content-Location" in resp.headers
        assert "Accept-Query" in resp.headers
        assert resp.headers["Cache-Control"] == "public, max-age=60"

        # 3. Unsupported media type returns 415 with Accept-Query
        resp_415 = await client.request(
            "QUERY",
            "/api/v1/search",
            content=b"<query/>",
            headers={"Content-Type": "application/xml"},
        )
        assert resp_415.status_code == 415
        assert "Accept-Query" in resp_415.headers
