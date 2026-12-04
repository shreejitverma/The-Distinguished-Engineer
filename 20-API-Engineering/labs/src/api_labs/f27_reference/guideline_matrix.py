"""Cross-reference matrix of four API design guides, with executable dialect adapters.

Lab for "API Design Guidelines Cross-Reference Matrix". ``MATRIX`` is plain data: one ``Stance``
per (dimension, guide) cell, each with a short ``choice`` token, a one-line ``position``, and the
``ref`` that names the rule the lab read (an AIP number, a Zalando rule id, an Azure anchor, a
Stripe documentation page, or a Google protocol file).
The functions below are the same decisions made executable, so a test can check the table against
running code: field case, timestamps, list pagination, error envelopes, idempotency material and
replay, version carriers, custom-action URLs, partial update, and retry hints.

The four guides are modeled as the lab read them, not as the vendors' servers behave.
Where a guide does not say, the cell says so; lab-defined values (error codes, reasons, default
page sizes other than the ones cited) are marked in their docstrings.
Volatile facts are dated (as of 2026-11).
"""

from __future__ import annotations

import base64
import re
from dataclasses import dataclass
from datetime import UTC, date, datetime, timedelta
from email.utils import format_datetime, parsedate_to_datetime
from enum import StrEnum
from typing import TYPE_CHECKING, Any, Final, cast
from urllib.parse import parse_qsl, urlencode

if TYPE_CHECKING:
    from collections.abc import Callable, Mapping, Sequence

JsonObject = dict[str, Any]


class Guide(StrEnum):
    """The four guides compared by the matrix."""

    AIP = "aip"
    AZURE = "azure"
    ZALANDO = "zalando"
    STRIPE = "stripe"


class Dimension(StrEnum):
    """One axis on which the guides take a position."""

    JSON_FIELD_CASE = "json_field_case"
    QUERY_PARAM_CASE = "query_param_case"
    PATH_SEGMENT_CASE = "path_segment_case"
    ENUM_VALUE_CASE = "enum_value_case"
    TIMESTAMP_FORMAT = "timestamp_format"
    MONEY = "money"
    NULL_HANDLING = "null_handling"
    REQUEST_ENCODING = "request_encoding"
    PAGINATION = "pagination"
    ERROR_ENVELOPE = "error_envelope"
    IDEMPOTENCY = "idempotency"
    VERSIONING = "versioning"
    LONG_RUNNING = "long_running"
    CONCURRENCY = "concurrency"
    CUSTOM_ACTION = "custom_action"
    PARTIAL_UPDATE = "partial_update"
    DELETE_MISSING = "delete_missing"
    RATE_LIMIT = "rate_limit"
    DEPRECATION = "deprecation"
    TRACE_ID = "trace_id"


@dataclass(frozen=True)
class Stance:
    """One guide's position on one dimension."""

    guide: Guide
    dimension: Dimension
    choice: str
    position: str
    ref: str


_Cell = tuple[str, str, str]


def _rows(
    dimension: Dimension, aip: _Cell, azure: _Cell, zalando: _Cell, stripe: _Cell
) -> dict[Guide, Stance]:
    cells = {Guide.AIP: aip, Guide.AZURE: azure, Guide.ZALANDO: zalando, Guide.STRIPE: stripe}
    return {g: Stance(g, dimension, c[0], c[1], c[2]) for g, c in cells.items()}


D = Dimension
MATRIX: Final[dict[Dimension, dict[Guide, Stance]]] = {
    D.JSON_FIELD_CASE: _rows(
        D.JSON_FIELD_CASE,
        (
            "camelCase",
            "lower_snake_case in .proto, lowerCamelCase in JSON",
            "AIP-140; protobuf JSON",
        ),
        ("camelCase", "DO use camel case for all JSON field names", "azure json-field-name-casing"),
        ("snake_case", "MUST property names snake_case", "Zalando 118"),
        ("snake_case", "snake_case members (observed, no stated rule)", "stripe /api/pagination"),
    ),
    D.QUERY_PARAM_CASE: _rows(
        D.QUERY_PARAM_CASE,
        ("unstated", "remaining request fields map to query parameters", "AIP-133"),
        (
            "camelCase",
            "DO use camel case for query parameter names",
            "azure http-query-names-casing",
        ),
        ("snake_case", "MUST use snake_case for query parameters", "Zalando 130"),
        ("snake_case", "starting_after, ending_before, limit (observed)", "stripe /api/pagination"),
    ),
    D.PATH_SEGMENT_CASE: _rows(
        D.PATH_SEGMENT_CASE,
        ("camelCase", "plural collection ids matching [a-z][a-zA-Z0-9]*", "AIP-122"),
        ("kebab-case", "kebab-case preferred, camelCase allowed", "azure http-url-casing"),
        ("kebab-case", "MUST kebab-case, regex ^[a-z][a-z\\-0-9]*$", "Zalando 129"),
        ("snake_case", "/v1/payment_intents (observed)", "stripe /api/payment_intents/capture"),
    ),
    D.ENUM_VALUE_CASE: _rows(
        D.ENUM_VALUE_CASE,
        ("UPPER_SNAKE_CASE", "All enum values must use UPPER_SNAKE_CASE", "AIP-126"),
        (
            "extensible",
            "SHOULD extensible enums (x-ms-enum modelAsString)",
            "azure versioning-use-extensible-enums",
        ),
        ("UPPER_SNAKE_CASE", "SHOULD UPPER_SNAKE_CASE strings", "Zalando 240"),
        (
            "lower_snake_case",
            "error type values such as card_error (observed)",
            "stripe /api/errors",
        ),
    ),
    D.TIMESTAMP_FORMAT: _rows(
        D.TIMESTAMP_FORMAT,
        ("rfc3339", "google.protobuf.Timestamp, field suffix _time", "AIP-142; protobuf JSON"),
        ("rfc3339", "DO RFC 3339; header dates are IMF-fixdate", "azure json-date-time-is-rfc3339"),
        ("rfc3339", "date-time with upper-case T and Z, suffix _at", "Zalando 169, 235"),
        ("unix_seconds", "integer seconds, such as created 1405641735", "stripe /api/pagination"),
    ),
    D.MONEY: _rows(
        D.MONEY,
        ("google.type.Money", "specialized message for quantities of money", "AIP-141"),
        ("unstated", "no money or currency rule in the document", "azure Guidelines.md"),
        ("decimal_object", "common money object, decimal amount plus currency", "Zalando 173"),
        ("minor_units", "integer smallest currency unit, 1099 is 10.99 USD", "stripe /currencies"),
    ),
    D.NULL_HANDLING: _rows(
        D.NULL_HANDLING,
        ("unstated", "no null rule in the sections read", "AIP-140"),
        (
            "omit_null",
            "DO NOT send null; null equals absent; null deletes only in merge patch",
            "azure json-null-response-values, json-null-request-values",
        ),
        (
            "null_equals_absent",
            "MUST same semantics for null and absent; merge patch null deletes",
            "Zalando 123",
        ),
        (
            "nullable_fields",
            "nullable attributes are common, such as address null",
            "stripe /api/pagination",
        ),
    ),
    D.REQUEST_ENCODING: _rows(
        D.REQUEST_ENCODING,
        ("json", 'HTTP transcoding with body: "*" or a resource field', "AIP-133, AIP-136"),
        ("json", "JSON bodies, merge patch for PATCH", "azure rest-patch-use-merge-patch"),
        ("json", "MUST use JSON as payload interchange format", "Zalando 167"),
        (
            "form_v1_json_v2",
            "v1 form-encoded requests, v2 JSON requests",
            "stripe /api-v2-overview",
        ),
    ),
    D.PAGINATION: _rows(
        D.PAGINATION,
        ("page_token", "page_size, page_token in; next_page_token out", "AIP-158"),
        (
            "next_link",
            "value array plus absolute nextLink, absent on last page",
            "azure collections-include-nextlink-for-more-results",
        ),
        ("cursor_links", "cursor and limit; self, first, prev, next, items", "Zalando 160, 248"),
        (
            "starting_after",
            "limit, starting_after, ending_before; has_more",
            "stripe /api/pagination",
        ),
    ),
    D.ERROR_ENVELOPE: _rows(
        D.ERROR_ENVELOPE,
        ("google_status", "error.code, message, status, details with ErrorInfo", "AIP-193"),
        (
            "error_detail",
            "error.code, message, target, details, innererror",
            "azure rest-error-response-body-structure",
        ),
        ("problem_json", "RFC 9457 application/problem+json", "Zalando 176"),
        ("typed_error", "error.type, code, message, param, doc_url", "stripe /api/errors"),
    ),
    D.IDEMPOTENCY: _rows(
        D.IDEMPOTENCY,
        ("request_id_field", "optional request_id body field, UUID4, 36 ASCII chars", "AIP-155"),
        (
            "repeatability_headers",
            "Repeatability-Request-ID and -First-Sent, window >= 5 min",
            "azure repeatability-headers",
        ),
        ("idempotency_key", "MAY Idempotency-Key header, key cache e.g. 24 hours", "Zalando 230"),
        (
            "idempotency_key",
            "Idempotency-Key header, up to 255 chars, pruned after 24h",
            "stripe /api/idempotent_requests",
        ),
    ),
    D.VERSIONING: _rows(
        D.VERSIONING,
        ("path_major", "major version first in the path: v1, v1beta, v1alpha", "AIP-185"),
        (
            "query_date",
            "required api-version=YYYY-MM-DD[-preview]",
            "azure versioning-api-version-query-param",
        ),
        ("media_type", "avoid versioning; if needed, media type version", "Zalando 113, 114, 115"),
        (
            "header_date",
            "Stripe-Version date.name header, monthly releases",
            "stripe /api/versioning",
        ),
    ),
    D.LONG_RUNNING: _rows(
        D.LONG_RUNNING,
        ("operation_resource", "google.longrunning.Operation, rule of thumb 10 s", "AIP-151"),
        (
            "status_monitor",
            "202 plus operation-location, retry-after, keep >= 24 h",
            "azure lro-returns-operation-location",
        ),
        (
            "job_resource",
            "MAY async; job resource created with 201, or 202 plus Location",
            "Zalando 253",
        ),
        ("none_documented", "no generic operation resource in the pages read", "stripe /api"),
    ),
    D.CONCURRENCY: _rows(
        D.CONCURRENCY,
        ("etag_field", "etag field; mismatch must be ABORTED", "AIP-154"),
        ("if_match", "honor preconditions; 412 on mismatch; hash ETag", "azure condreq-behavior"),
        ("if_match", "MAY ETag with If-Match and If-None-Match", "Zalando 182"),
        ("none_documented", "no ETag or If-Match in the pages read", "stripe /api"),
    ),
    D.CUSTOM_ACTION: _rows(
        D.CUSTOM_ACTION,
        ("colon_verb", "POST /v1/{name}:archive; GET or POST only", "AIP-136"),
        (
            "colon_verb",
            "SHOULD <resource-id>:<action>, POST",
            "azure actions-url-pattern-for-resource-action",
        ),
        (
            "subresource_noun",
            "MUST avoid actions; use a letter-box sub-resource",
            "Zalando 138, 141",
        ),
        (
            "subpath_verb",
            "POST /v1/payment_intents/{id}/capture",
            "stripe /api/payment_intents/capture",
        ),
    ),
    D.PARTIAL_UPDATE: _rows(
        D.PARTIAL_UPDATE,
        ("update_mask", "PATCH plus update_mask; * means replace; empty means no-op", "AIP-134"),
        (
            "merge_patch",
            "PATCH with JSON Merge Patch RFC 7396; null deletes",
            "azure rest-patch-use-merge-patch",
        ),
        ("merge_patch", "PATCH preferring application/merge-patch+json", "Zalando 148"),
        (
            "post_params",
            "POST changed params; metadata key unset with empty string",
            "stripe /api/metadata, /api-v2-overview",
        ),
    ),
    D.DELETE_MISSING: _rows(
        D.DELETE_MISSING,
        ("not_found", "succeed iff present; absent resource is NOT_FOUND", "AIP-135"),
        (
            "no_content",
            "DO 204 even when the resource does not exist",
            "azure http-delete-returns-204",
        ),
        ("not_found", "failed DELETE usually 404, or 410 if traceably deleted", "Zalando 148"),
        (
            "error_unspecified",
            "nonexistent id raises an error; status not stated",
            "stripe /api/customers/delete",
        ),
    ),
    D.RATE_LIMIT: _rows(
        D.RATE_LIMIT,
        (
            "resource_exhausted",
            "RESOURCE_EXHAUSTED maps to 429; not auto-retried",
            "AIP-194; google/rpc/code.proto",
        ),
        ("retry_after", "retry-after response header", "azure Guidelines.md header table"),
        ("retry_after_or_trio", "429 with Retry-After or X-RateLimit trio", "Zalando 153"),
        (
            "should_retry_header",
            "429, Stripe-Should-Retry, Stripe-Rate-Limited-Reason",
            "stripe /rate-limits, /error-low-level",
        ),
    ),
    D.DEPRECATION: _rows(
        D.DEPRECATION,
        ("annotation", "deprecated annotation; beta removal after about 180 days", "AIP-185"),
        (
            "azure_deprecating",
            "azure-deprecating header, informational semicolon-delimited string",
            "azure deprecation-header",
        ),
        ("deprecation_sunset", "SHOULD Deprecation and Sunset headers", "Zalando 189"),
        (
            "pinned_version",
            "monthly releases without breaking changes, majors twice a year",
            "stripe /api/versioning",
        ),
    ),
    D.TRACE_ID: _rows(
        D.TRACE_ID,
        ("unstated", "no request-id header in the AIPs read", "AIP-155"),
        (
            "x_ms_request_id",
            "DO return x-ms-request-id; traceparent supported",
            "azure http-header-request-id",
        ),
        ("x_flow_id", "MUST support X-Flow-ID", "Zalando 233"),
        (
            "request_id_header",
            "Request-Id response header on every request",
            "stripe /api/request_ids",
        ),
    ),
}


def stance(dimension: Dimension, guide: Guide) -> Stance:
    """Return the cell for one (dimension, guide) pair."""
    return MATRIX[dimension][guide]


def camps(dimension: Dimension) -> dict[str, list[Guide]]:
    """Group the guides by the ``choice`` token they take on one dimension."""
    grouped: dict[str, list[Guide]] = {}
    for guide, cell in MATRIX[dimension].items():
        grouped.setdefault(cell.choice, []).append(guide)
    return grouped


def is_split(dimension: Dimension) -> bool:
    """True when at least two guides take different positions on the dimension."""
    return len(camps(dimension)) > 1


class ApiError(Exception):
    """A dialect-level failure; ``code`` is the lab's code in that dialect."""

    def __init__(self, code: str, message: str) -> None:
        super().__init__(f"{code}: {message}")
        self.code = code
        self.message = message


# --- member and path naming -------------------------------------------------------------------

_SNAKE = re.compile(r"^[a-z][a-z0-9]*(_[a-z0-9]+)+$")
_KEBAB = re.compile(r"^[a-z][a-z0-9]*(-[a-z0-9]+)+$")
_CAMEL = re.compile(r"^[a-z]+[a-z0-9]*([A-Z][a-z0-9]*)+$")
ZALANDO_PATH_SEGMENT: Final = re.compile(r"^[a-z][a-z\-0-9]*$")
ZALANDO_PROPERTY: Final = re.compile(r"^[a-z_][a-z_0-9]*$")
AIP_COLLECTION_ID: Final = re.compile(r"^[a-z][a-zA-Z0-9]*$")

_FIELD_CASE: Final[dict[Guide, str]] = {
    Guide.AIP: "camelCase",
    Guide.AZURE: "camelCase",
    Guide.ZALANDO: "snake_case",
    Guide.STRIPE: "snake_case",
}


def to_camel(snake: str) -> str:
    """lower_snake_case to lowerCamelCase, the proto3 JSON mapping of a field name."""
    head, *tail = snake.split("_")
    return head + "".join(part[:1].upper() + part[1:] for part in tail)


def detect_case(name: str) -> str:
    """Classify a multi-word identifier; single words are ``single_word``."""
    if _SNAKE.match(name):
        return "snake_case"
    if _KEBAB.match(name):
        return "kebab-case"
    if _CAMEL.match(name):
        return "camelCase"
    return "single_word" if re.fullmatch(r"[a-z][a-z0-9]*", name) else "other"


def json_field_name(logical_snake: str, guide: Guide) -> str:
    """The JSON member name a guide gives to a logical snake_case field."""
    if _FIELD_CASE[guide] == "camelCase":
        return to_camel(logical_snake)
    return logical_snake


# --- timestamps ------------------------------------------------------------------------------

_ZALANDO_DATE_TIME: Final = re.compile(
    r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$"
)


def format_timestamp(moment: datetime, guide: Guide) -> str | int:
    """Render an instant the way a guide's JSON carries it.

    Stripe emits whole Unix seconds, truncating sub-second precision.
    Azure query parameters allow at most three fractional digits, so Azure is cut to
    milliseconds. AIP and Zalando emit RFC 3339 in UTC with an upper-case ``Z``; fractional digits
    appear only when nonzero, in groups of three or six (a lab convention, not a quoted rule).
    """
    if moment.tzinfo is None:
        raise ValueError("naive datetime has no instant")
    utc = moment.astimezone(UTC)
    if guide is Guide.STRIPE:
        return int(utc.timestamp())
    base = utc.strftime("%Y-%m-%dT%H:%M:%S")
    micro = utc.microsecond
    if micro == 0:
        return f"{base}Z"
    if guide is Guide.AZURE or micro % 1000 == 0:
        return f"{base}.{micro // 1000:03d}Z"
    return f"{base}.{micro:06d}Z"


def is_zalando_date_time(text: str) -> bool:
    """RFC 3339 date-time with the upper-case ``T`` and ``Z`` that Zalando 169 requires."""
    return _ZALANDO_DATE_TIME.match(text) is not None


def http_date(moment: datetime) -> str:
    """IMF-fixdate for header values (Azure http-header-date-values; Zalando cites RFC 5322)."""
    return format_datetime(moment.astimezone(UTC), usegmt=True)


# --- list pagination ---------------------------------------------------------------------------

AIP_DEFAULT_PAGE_SIZE: Final = 50
AIP_MAX_PAGE_SIZE: Final = 1000
STRIPE_DEFAULT_LIMIT: Final = 10
STRIPE_MAX_LIMIT: Final = 100
LAB_DEFAULT_PAGE_SIZE: Final = 20
AZURE_LAB_API_VERSION: Final = "2024-01-01"
AZURE_LIST_PATH: Final = "/items"


def encode_cursor(offset: int) -> str:
    """Opaque-looking cursor; base64url of an offset is obfuscation, not integrity."""
    return base64.urlsafe_b64encode(f"o:{offset}".encode()).decode().rstrip("=")


def decode_cursor(token: str) -> int:
    """Inverse of ``encode_cursor``; raises ``ApiError`` for anything else."""
    try:
        raw = base64.urlsafe_b64decode(token + "=" * (-len(token) % 4)).decode()
        prefix, _, number = raw.partition(":")
        offset = int(number)
    except (ValueError, UnicodeDecodeError) as exc:
        raise ApiError("INVALID_ARGUMENT", "malformed page token") from exc
    if prefix != "o" or offset < 0:
        raise ApiError("INVALID_ARGUMENT", "malformed page token")
    return offset


def _int_param(params: Mapping[str, str], name: str) -> int | None:
    raw = params.get(name)
    if raw is None:
        return None
    try:
        return int(raw)
    except ValueError as exc:
        raise ApiError("INVALID_ARGUMENT", f"{name} is not an integer") from exc


def _aip_page(items: Sequence[str], params: Mapping[str, str], collection: str) -> JsonObject:
    requested = _int_param(params, "page_size")
    if requested is not None and requested < 0:
        raise ApiError("INVALID_ARGUMENT", "page_size must not be negative")
    size = requested or AIP_DEFAULT_PAGE_SIZE
    size = min(size, AIP_MAX_PAGE_SIZE)
    start = decode_cursor(params["page_token"]) if params.get("page_token") else 0
    page = items[start : start + size]
    body: JsonObject = {collection: [{"name": f"{collection}/{item}"} for item in page]}
    if start + size < len(items):
        body["nextPageToken"] = encode_cursor(start + size)
    return body


def _azure_page(items: Sequence[str], params: Mapping[str, str]) -> JsonObject:
    check = check_api_version(params.get("api-version"), (AZURE_LAB_API_VERSION,))
    if check is not None:
        raise ApiError(check.code, check.message)
    requested = _int_param(params, "maxpagesize")
    size = requested if requested and requested > 0 else LAB_DEFAULT_PAGE_SIZE
    start = decode_cursor(params["continuation"]) if params.get("continuation") else 0
    page = items[start : start + size]
    body: JsonObject = {"value": [{"id": item} for item in page]}
    if start + size < len(items):
        query = urlencode(
            {
                "api-version": params["api-version"],
                "maxpagesize": str(size),
                "continuation": encode_cursor(start + size),
            }
        )
        body["nextLink"] = f"https://api.example.com{AZURE_LIST_PATH}?{query}"
    return body


def _zalando_page(items: Sequence[str], params: Mapping[str, str]) -> JsonObject:
    requested = _int_param(params, "limit")
    size = requested if requested and requested > 0 else LAB_DEFAULT_PAGE_SIZE
    start = decode_cursor(params["cursor"]) if params.get("cursor") else 0
    page = items[start : start + size]
    body: JsonObject = {
        "self": encode_cursor(start),
        "first": encode_cursor(0),
        "items": [{"id": item} for item in page],
    }
    if start > 0:
        body["prev"] = encode_cursor(max(0, start - size))
    if start + size < len(items):
        body["next"] = encode_cursor(start + size)
    return body


def _stripe_page(items: Sequence[str], params: Mapping[str, str]) -> JsonObject:
    requested = _int_param(params, "limit")
    limit = STRIPE_DEFAULT_LIMIT if requested is None else requested
    if not 1 <= limit <= STRIPE_MAX_LIMIT:
        raise ApiError("invalid_request_error", "limit must be between 1 and 100")
    after, before = params.get("starting_after"), params.get("ending_before")
    if after is not None and before is not None:
        raise ApiError("invalid_request_error", "starting_after and ending_before are exclusive")
    if after is not None:
        if after not in items:
            raise ApiError("resource_missing", f"no such object: {after}")
        start = items.index(after) + 1
        page = items[start : start + limit]
        more = start + limit < len(items)
    elif before is not None:
        if before not in items:
            raise ApiError("resource_missing", f"no such object: {before}")
        end = items.index(before)
        start = max(0, end - limit)
        page = items[start:end]
        more = start > 0
    else:
        page = items[:limit]
        more = limit < len(items)
    return {
        "object": "list",
        "url": "/v1/customers",
        "has_more": more,
        "data": [{"id": item, "object": "customer"} for item in page],
    }


def list_page(
    items: Sequence[str], guide: Guide, params: Mapping[str, str], collection: str = "books"
) -> JsonObject:
    """One list response in a guide's dialect over an ordered sequence of ids.

    ``params`` uses the guide's own parameter names. Page size rules: AIP coerces above 1000 and
    rejects negatives (AIP-158); Stripe accepts 1 to 100, default 10; the Azure and Zalando
    defaults of 20 are lab choices because the guides leave them to the service.
    Stripe's ``has_more`` under ``ending_before`` means "more items before this set": the docs
    page defines it only as "more elements after this set", so that case is a lab convention.
    """
    if guide is Guide.AIP:
        return _aip_page(items, params, collection)
    if guide is Guide.AZURE:
        return _azure_page(items, params)
    if guide is Guide.ZALANDO:
        return _zalando_page(items, params)
    return _stripe_page(items, params)


def page_ids(body: Mapping[str, Any], guide: Guide, collection: str = "books") -> list[str]:
    """Extract the ids from a page body, whatever the dialect called the array."""
    if guide is Guide.AIP:
        return [str(row["name"]).removeprefix(f"{collection}/") for row in body[collection]]
    key = {Guide.AZURE: "value", Guide.ZALANDO: "items", Guide.STRIPE: "data"}[guide]
    return [str(row["id"]) for row in body[key]]


def initial_params(guide: Guide, size: int) -> dict[str, str]:
    """First-request parameters in a guide's own names."""
    if guide is Guide.AIP:
        return {"page_size": str(size)}
    if guide is Guide.AZURE:
        return {"api-version": AZURE_LAB_API_VERSION, "maxpagesize": str(size)}
    return {"limit": str(size)}


def next_params(guide: Guide, body: Mapping[str, Any]) -> dict[str, str] | None:
    """Continuation parameters from a response, or ``None`` at the end of the collection."""
    if guide is Guide.AIP:
        token = body.get("nextPageToken")
        return None if not token else {"page_token": str(token)}
    if guide is Guide.AZURE:
        link = body.get("nextLink")
        if link is None:
            return None
        return dict(parse_qsl(str(link).partition("?")[2]))
    if guide is Guide.ZALANDO:
        cursor = body.get("next")
        return None if cursor is None else {"cursor": str(cursor)}
    if not body["has_more"]:
        return None
    return {"starting_after": str(body["data"][-1]["id"])}


_SIZE_PARAM: Final[dict[Guide, str]] = {
    Guide.AIP: "page_size",
    Guide.AZURE: "maxpagesize",
    Guide.ZALANDO: "limit",
    Guide.STRIPE: "limit",
}


def walk_pages(items: Sequence[str], guide: Guide, size: int) -> list[list[str]]:
    """Follow continuations until the guide's end-of-collection signal."""
    params = initial_params(guide, size)
    pages: list[list[str]] = []
    for _ in range(len(items) + 2):
        body = list_page(items, guide, params)
        pages.append(page_ids(body, guide))
        following = next_params(guide, body)
        if following is None:
            return pages
        params = {**following, _SIZE_PARAM[guide]: str(size)}
    raise RuntimeError("pagination did not terminate")


# --- error envelopes ---------------------------------------------------------------------------


class ProblemKind(StrEnum):
    """Logical failures rendered four ways."""

    NOT_FOUND = "not_found"
    INVALID_FIELD = "invalid_field"
    RATE_LIMITED = "rate_limited"
    PRECONDITION_FAILED = "precondition_failed"


@dataclass(frozen=True)
class Problem:
    """A logical failure: what went wrong, on which target, and an optional retry delay."""

    kind: ProblemKind
    target: str
    detail: str
    retry_after_seconds: int = 0


@dataclass(frozen=True)
class RenderedError:
    """Status, headers, and JSON body of an error response."""

    status: int
    headers: dict[str, str]
    body: JsonObject


class UnsupportedProblem(ValueError):
    """The guide has no documented way to express this failure."""


GOOGLE_RPC_HTTP: Final[dict[str, int]] = {
    "INVALID_ARGUMENT": 400,
    "NOT_FOUND": 404,
    "ABORTED": 409,
    "RESOURCE_EXHAUSTED": 429,
    "UNAVAILABLE": 503,
}
AIP_REASON: Final = re.compile(r"^[A-Z][A-Z0-9_]+[A-Z0-9]$")
AIP_ERROR_DOMAIN: Final = "api.example.com"
_AIP_RPC: Final[dict[ProblemKind, tuple[str, str]]] = {
    ProblemKind.NOT_FOUND: ("NOT_FOUND", "RESOURCE_NOT_FOUND"),
    ProblemKind.INVALID_FIELD: ("INVALID_ARGUMENT", "FIELD_INVALID"),
    ProblemKind.RATE_LIMITED: ("RESOURCE_EXHAUSTED", "RATE_LIMIT_EXCEEDED"),
    ProblemKind.PRECONDITION_FAILED: ("ABORTED", "ETAG_MISMATCH"),
}
_AZURE: Final[dict[ProblemKind, tuple[int, str]]] = {
    ProblemKind.NOT_FOUND: (404, "ResourceNotFound"),
    ProblemKind.INVALID_FIELD: (400, "InvalidFieldValue"),
    ProblemKind.RATE_LIMITED: (429, "TooManyRequests"),
    ProblemKind.PRECONDITION_FAILED: (412, "PreconditionFailed"),
}
_ZALANDO: Final[dict[ProblemKind, tuple[int, str]]] = {
    ProblemKind.NOT_FOUND: (404, "Not Found"),
    ProblemKind.INVALID_FIELD: (400, "Bad Request"),
    ProblemKind.RATE_LIMITED: (429, "Too Many Requests"),
    ProblemKind.PRECONDITION_FAILED: (412, "Precondition Failed"),
}
_STRIPE: Final[dict[ProblemKind, tuple[int, str | None]]] = {
    ProblemKind.NOT_FOUND: (404, "resource_missing"),
    ProblemKind.INVALID_FIELD: (400, None),
    ProblemKind.RATE_LIMITED: (429, "rate_limit"),
}


def render_error(problem: Problem, guide: Guide) -> RenderedError:
    """Render one logical failure in a guide's error dialect.

    Error code strings, reasons, domains, and problem type URIs are lab-defined, except Stripe's
    ``resource_missing`` and ``rate_limit``, which are documented codes. Azure's ``x-ms-error-code``
    header always equals the body's top-level ``code``.
    """
    if guide is Guide.AIP:
        rpc, reason = _AIP_RPC[problem.kind]
        info: JsonObject = {
            "@type": "type.googleapis.com/google.rpc.ErrorInfo",
            "reason": reason,
            "domain": AIP_ERROR_DOMAIN,
            "metadata": {"target": problem.target},
        }
        status = GOOGLE_RPC_HTTP[rpc]
        body: JsonObject = {
            "error": {"code": status, "message": problem.detail, "status": rpc, "details": [info]}
        }
        return RenderedError(status, {}, body)
    if guide is Guide.AZURE:
        status, code = _AZURE[problem.kind]
        headers = {"x-ms-error-code": code}
        if problem.kind is ProblemKind.RATE_LIMITED:
            headers["retry-after"] = str(problem.retry_after_seconds)
        error: JsonObject = {"code": code, "message": problem.detail, "target": problem.target}
        return RenderedError(status, headers, {"error": error})
    if guide is Guide.ZALANDO:
        status, title = _ZALANDO[problem.kind]
        headers = {"content-type": "application/problem+json"}
        if problem.kind is ProblemKind.RATE_LIMITED:
            headers["retry-after"] = str(problem.retry_after_seconds)
        slug = title.lower().replace(" ", "-")
        pj: JsonObject = {
            "type": f"https://api.example.com/problems/{slug}",
            "title": title,
            "status": status,
            "detail": problem.detail,
            "instance": problem.target,
        }
        return RenderedError(status, headers, pj)
    if problem.kind not in _STRIPE:
        raise UnsupportedProblem("no precondition failure is documented in the Stripe pages read")
    status, stripe_code = _STRIPE[problem.kind]
    stripe_error: JsonObject = {
        "type": "invalid_request_error",
        "code": stripe_code,
        "message": problem.detail,
        "param": problem.target if problem.kind is ProblemKind.INVALID_FIELD else None,
    }
    return RenderedError(status, {}, {"error": stripe_error})


# --- idempotency -------------------------------------------------------------------------------

AIP_REQUEST_ID_LENGTH: Final = 36
STRIPE_KEY_MAX_LENGTH: Final = 255
AZURE_MIN_REPEATABILITY_WINDOW: Final = timedelta(minutes=5)


def idempotency_material(guide: Guide, key: str, first_sent: datetime) -> dict[str, JsonObject]:
    """Where a guide puts the retry token: ``{"body": ...}`` or ``{"headers": ...}``.

    AIP-155 puts ``request_id`` in the request message (36 ASCII characters, UUID4 recommended).
    Azure sends ``Repeatability-Request-ID`` with ``Repeatability-First-Sent`` as an HTTP date.
    Zalando and Stripe send ``Idempotency-Key``; Stripe keys are at most 255 characters.
    """
    if guide is Guide.AIP:
        if len(key) != AIP_REQUEST_ID_LENGTH or not key.isascii():
            raise ValueError("request_id must be 36 ASCII characters")
        return {"body": {"request_id": key}}
    if guide is Guide.AZURE:
        return {
            "headers": {
                "Repeatability-Request-ID": key,
                "Repeatability-First-Sent": http_date(first_sent),
            }
        }
    if not key or (guide is Guide.STRIPE and len(key) > STRIPE_KEY_MAX_LENGTH):
        raise ValueError("idempotency key empty or longer than 255 characters")
    return {"headers": {"Idempotency-Key": key}}


class Outcome(StrEnum):
    """What a replay cache did with a submission."""

    EXECUTED = "executed"
    REPLAYED = "replayed"
    REJECTED_MISMATCH = "rejected_mismatch"


@dataclass(frozen=True)
class Reply:
    """A saved response."""

    status: int
    body: str


class NotStarted(Exception):
    """Raised by an executor that failed before any side effect began (input validation)."""


@dataclass(frozen=True)
class ReplayPolicy:
    """How a guide's idempotency store treats retries."""

    retention: timedelta
    replay_errors: bool
    reject_mismatch: bool
    ref: str


POLICIES: Final[dict[Guide, ReplayPolicy]] = {
    Guide.STRIPE: ReplayPolicy(
        timedelta(hours=24), True, True, "stripe /api/idempotent_requests (API v1)"
    ),
    Guide.ZALANDO: ReplayPolicy(
        timedelta(hours=24), True, True, "Zalando 230 (24 hours is the guide's example)"
    ),
    Guide.AIP: ReplayPolicy(
        timedelta(hours=1), False, False, "AIP-155 (any reasonable timeframe; 1 hour is a lab pick)"
    ),
}


class ReplayCache:
    """A deterministic idempotency store parameterized by a guide's ``ReplayPolicy``."""

    def __init__(self, policy: ReplayPolicy) -> None:
        self._policy = policy
        self._entries: dict[str, tuple[datetime, str, Reply]] = {}

    def submit(
        self, key: str, fingerprint: str, now: datetime, execute: Callable[[], Reply]
    ) -> tuple[Outcome, Reply | None]:
        """Run ``execute`` once per live key, replaying the saved reply on retries."""
        entry = self._entries.get(key)
        if entry is not None and now - entry[0] >= self._policy.retention:
            del self._entries[key]
            entry = None
        if entry is not None:
            _, saved_fingerprint, saved = entry
            if saved_fingerprint != fingerprint and self._policy.reject_mismatch:
                return Outcome.REJECTED_MISMATCH, None
            return Outcome.REPLAYED, saved
        reply = execute()
        if reply.status < 400 or self._policy.replay_errors:
            self._entries[key] = (now, fingerprint, reply)
        return Outcome.EXECUTED, reply


# --- versioning --------------------------------------------------------------------------------

_AIP_VERSION: Final = re.compile(r"^v[1-9][0-9]*(alpha|beta)?$")
_AZURE_VERSION: Final = re.compile(r"^(\d{4}-\d{2}-\d{2})(-preview)?$")
_STRIPE_VERSION: Final = re.compile(r"^(\d{4}-\d{2}-\d{2})(?:\.([a-z]+))?$")
_ZALANDO_MEDIA: Final = re.compile(r"^application/x\.[a-z0-9.\-]+\+json;version=[1-9][0-9]*$")


@dataclass(frozen=True)
class VersionCheck:
    """A failed ``api-version`` check, with the status, code, and message Azure prescribes."""

    status: int
    code: str
    message: str


def check_api_version(value: str | None, supported: Sequence[str]) -> VersionCheck | None:
    """Azure ``api-version`` gate; ``None`` means the value is acceptable.

    The two error codes and messages are the ones quoted in the Azure guidelines.
    """
    if value is None:
        return VersionCheck(
            400,
            "MissingApiVersionParameter",
            "The api-version query parameter (?api-version=) is required for all requests",
        )
    if value not in supported or not _azure_version_is_real_date(value):
        listed = ", ".join(supported)
        return VersionCheck(
            400,
            "UnsupportedApiVersionValue",
            f"Unsupported api-version '{value}'. The supported api-versions are '{listed}'.",
        )
    return None


def _azure_version_is_real_date(value: str) -> bool:
    match = _AZURE_VERSION.match(value)
    if match is None:
        return False
    try:
        date.fromisoformat(match.group(1))
    except ValueError:
        return False
    return True


def azure_ga_may_follow_preview(preview: str, ga: str) -> bool:
    """The GA date must be later than the preview date it graduates from."""
    p, g = _AZURE_VERSION.match(preview), _AZURE_VERSION.match(ga)
    if p is None or g is None or p.group(2) is None or g.group(2) is not None:
        raise ValueError("expected a -preview version and a GA version")
    return date.fromisoformat(g.group(1)) > date.fromisoformat(p.group(1))


@dataclass(frozen=True)
class StripeVersion:
    """A parsed Stripe version: a date, plus the release name since 2024-09-30.acacia."""

    day: date
    release: str | None


def parse_stripe_version(text: str) -> StripeVersion:
    """Parse ``YYYY-MM-DD`` or ``YYYY-MM-DD.name``."""
    match = _STRIPE_VERSION.match(text)
    if match is None:
        raise ValueError(f"not a Stripe version: {text!r}")
    return StripeVersion(date.fromisoformat(match.group(1)), match.group(2))


@dataclass(frozen=True)
class VersionCarrier:
    """Where one request carries its version."""

    path: str
    query: dict[str, str]
    headers: dict[str, str]


def version_carrier(
    guide: Guide, version: str, path: str, media_name: str = "x.example.cart"
) -> VersionCarrier:
    """Place a version where the guide puts it.

    AIP puts it first in the path; Azure in the required ``api-version`` query parameter and never
    in the path; Zalando in an ``Accept`` media type parameter; Stripe in ``Stripe-Version``.
    For Zalando ``version`` is the sequence number, as in ``version=2``.
    """
    if guide is Guide.AIP:
        if _AIP_VERSION.match(version) is None:
            raise ValueError(f"not an AIP-185 channel version: {version!r}")
        return VersionCarrier(f"/{version}{path}", {}, {})
    if guide is Guide.AZURE:
        if _AZURE_VERSION.match(version) is None:
            raise ValueError(f"not an Azure api-version: {version!r}")
        return VersionCarrier(path, {"api-version": version}, {})
    if guide is Guide.ZALANDO:
        media = f"application/{media_name}+json;version={version}"
        if _ZALANDO_MEDIA.match(media) is None:
            raise ValueError(f"not a Zalando media type version: {media!r}")
        return VersionCarrier(path, {}, {"Accept": media})
    parse_stripe_version(version)
    return VersionCarrier(f"/v1{path}", {}, {"Stripe-Version": version})


# --- custom actions ----------------------------------------------------------------------------


def action_request(guide: Guide, collection: str, ident: str, action: str) -> tuple[str, str]:
    """Method and path for "do ``action`` to one resource" in each dialect.

    For Zalando ``action`` is the noun of a letter-box sub-resource such as ``cancellations``,
    because Zalando 141 keeps verbs out of URLs.
    """
    if guide is Guide.AIP:
        if (
            AIP_COLLECTION_ID.match(collection) is None
            or re.fullmatch(r"[a-z][a-zA-Z0-9]*", action) is None
        ):
            raise ValueError("AIP-122 collection ids and AIP-136 verbs are camelCase")
        return "POST", f"/v1/{collection}/{ident}:{action}"
    if guide is Guide.AZURE:
        if ":" in ident:
            raise ValueError("Azure disallows ':' in resource ids so actions cannot collide")
        return "POST", f"/{collection}/{ident}:{action}"
    if guide is Guide.ZALANDO:
        for segment in (collection, action):
            if ZALANDO_PATH_SEGMENT.match(segment) is None:
                raise ValueError(f"not a kebab-case path segment: {segment!r}")
        return "POST", f"/{collection}/{ident}/{action}"
    return "POST", f"/v1/{collection}/{ident}/{action}"


# --- partial update ----------------------------------------------------------------------------


def _is_populated(value: Any) -> bool:
    return (
        value is not None
        and value != ""
        and value is not False
        and value != 0
        and value != []
        and value != {}
    )


def apply_aip_update(
    resource: Mapping[str, Any], body: Mapping[str, Any], mask: Sequence[str] | None
) -> JsonObject:
    """AIP-134 update semantics.

    ``mask=None`` implies every populated (non-default) field in ``body``; an empty mask is a
    no-op; ``["*"]`` is full replacement, keeping the resource ``name``; otherwise each listed
    path is copied from ``body`` and a listed path absent from ``body`` is cleared.
    """
    result: JsonObject = dict(resource)
    if mask is None:
        for key, value in body.items():
            if _is_populated(value):
                result[key] = value
        return result
    if not mask:
        return result
    if list(mask) == ["*"]:
        replaced = dict(body)
        replaced["name"] = resource["name"]
        return replaced
    for path in mask:
        if path == "*":
            raise ValueError("'*' must be the only path")
        if path in body:
            result[path] = body[path]
        else:
            result.pop(path, None)
    return result


def merge_patch(target: Any, patch: Any) -> Any:
    """RFC 7396 Section 2 MergePatch: objects merge, ``null`` deletes, everything else replaces."""
    if not isinstance(patch, dict):
        return patch
    result = cast("JsonObject", target).copy() if isinstance(target, dict) else {}
    for name, value in cast("JsonObject", patch).items():
        if value is None:
            result.pop(name, None)
        else:
            result[name] = merge_patch(result.get(name), value)
    return result


STRIPE_METADATA_MAX_KEYS: Final = 50
STRIPE_METADATA_MAX_KEY_LENGTH: Final = 40
STRIPE_METADATA_MAX_VALUE_LENGTH: Final = 500


def validate_stripe_metadata(metadata: Mapping[str, str]) -> None:
    """Enforce the documented metadata limits; raises ``ValueError`` on a violation."""
    if len(metadata) > STRIPE_METADATA_MAX_KEYS:
        raise ValueError("more than 50 metadata keys")
    for key, value in metadata.items():
        if len(key) > STRIPE_METADATA_MAX_KEY_LENGTH or "[" in key or "]" in key:
            raise ValueError(f"bad metadata key: {key!r}")
        if len(value) > STRIPE_METADATA_MAX_VALUE_LENGTH:
            raise ValueError(f"metadata value too long for {key!r}")


def apply_stripe_metadata_update(
    metadata: Mapping[str, str], updates: Mapping[str, str | None], *, v2: bool = False
) -> dict[str, str]:
    """Stripe metadata update: v1 unsets a key with ``""``, v2 unsets it with ``null``."""
    result = dict(metadata)
    for key, value in updates.items():
        removed = value is None if v2 else value == ""
        if removed:
            result.pop(key, None)
        elif value is None:
            raise ValueError("API v1 has no null; unset a key with an empty string")
        else:
            result[key] = value
    validate_stripe_metadata(result)
    return result


# --- retry hints -------------------------------------------------------------------------------


def retry_wait_seconds(guide: Guide, headers: Mapping[str, str], now: datetime) -> float | None:
    """How long the response says to wait, or ``None`` when the guide names no such header.

    Azure uses an integer ``retry-after``. Zalando accepts ``Retry-After`` as seconds or an HTTP
    date and otherwise the relative-seconds ``X-RateLimit-Reset``. AIP and Stripe pages read for
    this lab name no wait header.
    """
    lowered = {k.lower(): v for k, v in headers.items()}
    if guide is Guide.AZURE:
        raw = lowered.get("retry-after")
        return float(int(raw)) if raw is not None and raw.isdigit() else None
    if guide is not Guide.ZALANDO:
        return None
    raw = lowered.get("retry-after")
    if raw is not None:
        if raw.isdigit():
            return float(int(raw))
        return max(0.0, (parsedate_to_datetime(raw) - now).total_seconds())
    reset = lowered.get("x-ratelimit-reset")
    return float(int(reset)) if reset is not None and reset.isdigit() else None


def should_retry(guide: Guide, status: int, headers: Mapping[str, str]) -> bool | None:
    """Automatic-retry verdict for an idempotent request; ``None`` means the guide is silent.

    Stripe defers to ``Stripe-Should-Retry``. AIP-194 retries only UNAVAILABLE (HTTP 503) and
    treats RESOURCE_EXHAUSTED, ABORTED, and the rest as not automatically retryable.
    """
    lowered = {k.lower(): v for k, v in headers.items()}
    if guide is Guide.STRIPE:
        flag = lowered.get("stripe-should-retry")
        return None if flag is None else flag == "true"
    if guide is Guide.AIP:
        return status == GOOGLE_RPC_HTTP["UNAVAILABLE"]
    return None
