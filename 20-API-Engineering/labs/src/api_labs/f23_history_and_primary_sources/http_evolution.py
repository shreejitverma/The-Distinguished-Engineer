"""Thirty-five years of HTTP protocol evolution: wire parsers, semantics, and RFC 10008.

Implements core protocol abstractions spanning HTTP/0.9 (1991), HTTP/1.0 (RFC 1945),
HTTP/1.1 (RFC 2616, RFC 7230, RFC 9112), HTTP Semantics (RFC 9110), and the
HTTP QUERY method (RFC 10008, June 2026).
"""

from __future__ import annotations

import hashlib
import re
from dataclasses import dataclass, field
from enum import StrEnum
from typing import TYPE_CHECKING, Any

from starlette.applications import Starlette
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

if TYPE_CHECKING:
    from starlette.requests import Request


class HTTPProtocolVersion(StrEnum):
    """HTTP protocol specifications across 35 years."""

    HTTP_0_9 = "HTTP/0.9"
    HTTP_1_0 = "HTTP/1.0"
    HTTP_1_1 = "HTTP/1.1"
    HTTP_2_0 = "HTTP/2"
    HTTP_3_0 = "HTTP/3"


class HTTPProtocolError(Exception):
    """Raised when an HTTP wire framing or semantic invariant is violated."""

    def __init__(self, message: str, status_code: int = 400) -> None:
        super().__init__(message)
        self.message = message
        self.status_code = status_code


@dataclass(frozen=True)
class MethodSemantics:
    """Core method semantics defined in RFC 9110 Section 9 and RFC 10008."""

    method: str
    is_safe: bool
    is_idempotent: bool
    is_cacheable: bool
    request_body_allowed: bool
    response_body_allowed: bool


# Canonical registry of method semantics from RFC 9110 Section 9 and RFC 10008 Section 2
METHOD_REGISTRY: dict[str, MethodSemantics] = {
    "GET": MethodSemantics("GET", True, True, True, False, True),
    "HEAD": MethodSemantics("HEAD", True, True, True, False, False),
    "POST": MethodSemantics("POST", False, False, True, True, True),
    "PUT": MethodSemantics("PUT", False, True, False, True, True),
    "DELETE": MethodSemantics("DELETE", False, True, False, True, True),
    "CONNECT": MethodSemantics("CONNECT", False, False, False, False, True),
    "OPTIONS": MethodSemantics("OPTIONS", True, True, False, False, True),
    "TRACE": MethodSemantics("TRACE", True, True, False, False, True),
    "PATCH": MethodSemantics("PATCH", False, False, False, True, True),  # RFC 5789
    "QUERY": MethodSemantics("QUERY", True, True, True, True, True),  # RFC 10008
}


def get_method_semantics(method: str) -> MethodSemantics:
    """Retrieve RFC 9110 / RFC 10008 semantics for a method."""
    upper = method.upper()
    if upper not in METHOD_REGISTRY:
        raise HTTPProtocolError(f"Unknown HTTP method: {method}", status_code=501)
    return METHOD_REGISTRY[upper]


# ---------------------------------------------------------------------------
# HTTP/0.9 (1991): Single-line request, no headers, raw HTML response
# ---------------------------------------------------------------------------


def parse_http_0_9_request(raw_wire: bytes) -> str:
    """Parse an HTTP/0.9 single-line request (Tim Berners-Lee, 1991).

    HTTP/0.9 accepts only 'GET <target>\\r\\n' or 'GET <target>\\n'.
    Any headers or protocol version identifier marks it as not HTTP/0.9.
    """
    line = raw_wire.decode("ascii", errors="replace").strip("\r\n")
    tokens = line.split(" ")
    if len(tokens) != 2 or tokens[0] != "GET":
        raise HTTPProtocolError("HTTP/0.9 requires 'GET <target>' without headers or version")
    return tokens[1]


def format_http_0_9_response(document: bytes) -> bytes:
    """Format an HTTP/0.9 response: raw payload, closed by connection termination."""
    return document


# ---------------------------------------------------------------------------
# HTTP/1.1 (RFC 9112 / RFC 7230 / RFC 2616): Framing, Host, and Chunked Codings
# ---------------------------------------------------------------------------


@dataclass
class HTTP11ParsedRequest:
    """Parsed HTTP/1.1 request line, headers, and body."""

    method: str
    target: str
    version: str
    headers: dict[str, str]
    body: bytes
    trailers: dict[str, str] = field(default_factory=dict[str, str])


def decode_chunked_body(raw_stream: bytes) -> tuple[bytes, dict[str, str], int]:
    """Decode an HTTP/1.1 chunked transfer-encoded stream per RFC 9112 Section 7.1.

    Returns (decoded_body, trailers, total_bytes_consumed).
    """
    body_parts: list[bytes] = []
    trailers: dict[str, str] = {}
    pos = 0
    stream_len = len(raw_stream)

    while pos < stream_len:
        # Find CRLF terminating chunk size line
        crlf_idx = raw_stream.find(b"\r\n", pos)
        if crlf_idx == -1:
            raise HTTPProtocolError("Incomplete chunk header: missing CRLF", status_code=400)
        size_line = raw_stream[pos:crlf_idx]
        pos = crlf_idx + 2

        # Strip chunk extensions (RFC 9112 Section 7.1.1: chunk-ext = *( ";" chunk-ext-name ... ))
        chunk_size_str = size_line.split(b";")[0].strip()
        try:
            chunk_size = int(chunk_size_str, 16)
        except ValueError as err:
            raise HTTPProtocolError(
                f"Malformed chunk size hex: {chunk_size_str!r}", status_code=400
            ) from err

        if chunk_size == 0:
            # Last-chunk (RFC 9112 Section 7.1); trailer section (Section 7.1.2) ends at empty line
            while pos < stream_len:
                line_end = raw_stream.find(b"\r\n", pos)
                if line_end == -1:
                    break
                line = raw_stream[pos:line_end]
                pos = line_end + 2
                if not line:
                    # Final CRLF ending trailer section
                    return b"".join(body_parts), trailers, pos
                if b":" in line:
                    name, val = line.split(b":", 1)
                    trailers[name.decode("ascii").strip().lower()] = val.decode("ascii").strip()
            return b"".join(body_parts), trailers, pos

        # Read chunk data
        chunk_end = pos + chunk_size
        if chunk_end > stream_len:
            raise HTTPProtocolError("Chunk data truncated before advertised size", status_code=400)
        chunk_data = raw_stream[pos:chunk_end]
        body_parts.append(chunk_data)
        pos = chunk_end

        # Verify chunk terminating CRLF
        if raw_stream[pos : pos + 2] != b"\r\n":
            raise HTTPProtocolError("Missing CRLF after chunk data", status_code=400)
        pos += 2

    raise HTTPProtocolError("Unterminated chunked stream: missing 0-size terminal chunk")


def parse_http_1_1_request(wire: bytes) -> HTTP11ParsedRequest:
    """Parse HTTP/1.1 wire framing strictly enforcing RFC 9112 / RFC 7230 rules.

    Enforces:
    1. Obsolete line folding (obs-fold) rejected (RFC 9112 Section 5.2 / RFC 7230 Section 3.2.4).
    2. Exactly one Host header (RFC 9112 Section 3.2 / RFC 2616 Section 14.23).
    3. Transfer-Encoding overrides Content-Length (RFC 9112 Section 6.3 item 3); a real
       server MUST also close the connection after responding (RFC 9112 Section 6.1).
    """
    header_end = wire.find(b"\r\n\r\n")
    if header_end == -1:
        raise HTTPProtocolError("Incomplete HTTP/1.1 message: no header termination CRLF CRLF")

    header_block = wire[:header_end]
    body_stream = wire[header_end + 4 :]

    # Reject obs-fold (CRLF followed by SP or HTAB) in header fields
    if re.search(rb"\r\n[ \t]", header_block):
        raise HTTPProtocolError(
            "Obsolete line folding (obs-fold) rejected under RFC 9112 Section 5.2",
            status_code=400,
        )

    lines = header_block.split(b"\r\n")
    if not lines or not lines[0]:
        raise HTTPProtocolError("Empty request line")

    # Parse request-line: method SP request-target SP HTTP-version
    start_line_parts = lines[0].split(b" ")
    if len(start_line_parts) != 3:
        raise HTTPProtocolError(f"Malformed request line: {lines[0]!r}", status_code=400)

    method = start_line_parts[0].decode("ascii", errors="replace")
    target = start_line_parts[1].decode("ascii", errors="replace")
    version = start_line_parts[2].decode("ascii", errors="replace")

    if version != "HTTP/1.1":
        raise HTTPProtocolError(f"Expected HTTP/1.1, got {version}", status_code=505)

    headers: dict[str, str] = {}
    host_count = 0

    for raw_line in lines[1:]:
        if not raw_line:
            continue
        if b":" not in raw_line:
            raise HTTPProtocolError(f"Malformed header field: {raw_line!r}", status_code=400)
        field_name, field_val = raw_line.split(b":", 1)
        name_str = field_name.decode("ascii", errors="replace").strip().lower()
        val_str = field_val.decode("ascii", errors="replace").strip()

        if name_str == "host":
            host_count += 1
            if host_count > 1:
                raise HTTPProtocolError(
                    "Duplicate Host headers rejected under RFC 9112 Section 3.2",
                    status_code=400,
                )
        headers[name_str] = val_str

    # RFC 9112 Section 3.2 / RFC 2616 Section 14.23: Mandatory Host header.
    # An empty value is valid when the target URI has no authority component.
    if "host" not in headers:
        raise HTTPProtocolError(
            "Missing mandatory Host header per RFC 9112 Section 3.2",
            status_code=400,
        )

    # RFC 9112 Section 6.3 item 3: Message Body Length and Smuggling Prevention
    # If Transfer-Encoding and Content-Length are both present, Transfer-Encoding overrides.
    trailers: dict[str, str] = {}
    if "transfer-encoding" in headers:
        te = headers["transfer-encoding"].lower()
        if te == "chunked":
            # Body is chunked
            body, trailers, _ = decode_chunked_body(body_stream)
        else:
            raise HTTPProtocolError(
                f"Unsupported Transfer-Encoding {te!r} under RFC 9112 Section 7",
                status_code=501,
            )
    elif "content-length" in headers:
        try:
            cl = int(headers["content-length"])
        except ValueError as err:
            raise HTTPProtocolError("Invalid Content-Length value", status_code=400) from err
        if cl < 0:
            raise HTTPProtocolError("Negative Content-Length rejected", status_code=400)
        if len(body_stream) < cl:
            raise HTTPProtocolError(
                f"Body truncated: expected {cl} bytes, got {len(body_stream)}",
                status_code=400,
            )
        body = body_stream[:cl]
    else:
        # No body framing headers
        body = b""

    return HTTP11ParsedRequest(
        method=method,
        target=target,
        version=version,
        headers=headers,
        body=body,
        trailers=trailers,
    )


# ---------------------------------------------------------------------------
# RFC 10008 (June 2026): The HTTP QUERY Method & Accept-Query Header Field
# ---------------------------------------------------------------------------


class AcceptQueryHeader:
    """Parser and validator for Accept-Query response header per RFC 10008 Section 3."""

    def __init__(self, supported_media_types: list[str]) -> None:
        self.supported_media_types = [t.strip().lower() for t in supported_media_types]

    def format_header_value(self) -> str:
        """Serialize Accept-Query structured field value per RFC 10008 Section 3."""
        # Media ranges in structured syntax, e.g. "application/jsonpath", application/sql
        return ", ".join(
            f'"{t}"' if "/" in t and not t.replace("/", "").isalnum() else t
            for t in self.supported_media_types
        )

    def is_acceptable(self, content_type: str) -> bool:
        """Check if request Content-Type matches supported media ranges."""
        normalized = content_type.split(";")[0].strip().lower()
        for supported in self.supported_media_types:
            clean_supported = supported.strip('"').lower()
            if clean_supported == "*/*":
                return True
            if clean_supported.endswith("/*"):
                prefix = clean_supported[:-2]
                if normalized.startswith(prefix + "/"):
                    return True
            if clean_supported == normalized:
                return True
        return False


def compute_rfc10008_cache_key(
    target_uri: str,
    content_type: str,
    query_body: bytes,
) -> str:
    """Compute an RFC 10008 Section 2.7 deterministic cache key for a QUERY request.

    The cache key MUST incorporate:
    1. Request target URI
    2. Normalized representation metadata (Content-Type)
    3. Request query content (SHA-256 digest)
    """
    normalized_media_type = content_type.split(";")[0].strip().lower()
    body_digest = hashlib.sha256(query_body).hexdigest()
    canonical_descriptor = f"QUERY|{target_uri}|{normalized_media_type}|{body_digest}"
    return hashlib.sha256(canonical_descriptor.encode("utf-8")).hexdigest()


def validate_rfc10008_query_request(
    headers: dict[str, str],
    body: bytes,
    accept_query: AcceptQueryHeader,
) -> str:
    """Validate incoming QUERY request per RFC 10008 Sections 2 and 2.1.

    Returns the normalized content type.
    """
    if "content-type" not in headers or not headers["content-type"].strip():
        # RFC 10008 Section 2: Servers MUST fail the request if Content-Type is missing
        raise HTTPProtocolError(
            "Missing mandatory Content-Type header on QUERY request per RFC 10008 Section 2",
            status_code=400,
        )

    content_type = headers["content-type"].strip()
    if not accept_query.is_acceptable(content_type):
        # RFC 10008 Section 2.1: 415 Unsupported Media Type if type not supported
        raise HTTPProtocolError(
            f"Unsupported QUERY media type {content_type!r} per RFC 10008 Section 2.1",
            status_code=415,
        )

    if not body:
        # RFC 10008 Section 2.1: content inconsistent with its media type -> 400
        raise HTTPProtocolError(
            "Empty QUERY content is inconsistent with its media type (RFC 10008 Section 2.1)",
            status_code=400,
        )

    return content_type.split(";")[0].strip().lower()


def create_rfc10008_asgi_app() -> Starlette:
    """Build a reference Starlette ASGI application implementing RFC 10008 QUERY."""
    supported = ["application/json", "application/jsonpath"]
    accept_query = AcceptQueryHeader(supported)

    dataset: list[dict[str, Any]] = [
        {"id": 1, "service": "auth-gateway", "status": "active", "latency_ms": 12},
        {"id": 2, "service": "payment-broker", "status": "degraded", "latency_ms": 140},
        {"id": 3, "service": "audit-stream", "status": "active", "latency_ms": 5},
    ]

    async def search_endpoint(request: Request) -> Response:
        if request.method == "OPTIONS":
            return Response(
                status_code=204,
                headers={
                    "Allow": "OPTIONS, GET, QUERY",
                    "Accept-Query": accept_query.format_header_value(),
                },
            )

        if request.method != "QUERY":
            return JSONResponse({"error": "Method Not Allowed"}, status_code=405)

        raw_body = await request.body()
        raw_headers = dict(request.headers)

        try:
            norm_type = validate_rfc10008_query_request(raw_headers, raw_body, accept_query)
        except HTTPProtocolError as exc:
            return JSONResponse(
                {"error": exc.message},
                status_code=exc.status_code,
                headers={"Accept-Query": accept_query.format_header_value()},
            )

        # Parse query criteria
        try:
            query_doc = await request.json()
        except Exception:
            return JSONResponse({"error": "Malformed JSON query payload"}, status_code=400)

        # Filter dataset safely
        filter_status = query_doc.get("status")
        matched = [
            item for item in dataset if filter_status is None or item["status"] == filter_status
        ]

        cache_key = compute_rfc10008_cache_key(str(request.url), norm_type, raw_body)

        return JSONResponse(
            {"data": matched, "count": len(matched), "cache_key": cache_key},
            status_code=200,
            headers={
                "Content-Type": "application/json",
                "Accept-Query": accept_query.format_header_value(),
                "Content-Location": f"/api/v1/search/results/{cache_key[:12]}",
                "Cache-Control": "public, max-age=60",
            },
        )

    return Starlette(
        routes=[
            Route("/api/v1/search", search_endpoint, methods=["OPTIONS", "QUERY"]),
        ]
    )
