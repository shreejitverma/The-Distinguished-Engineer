"""Machine-checkable HTTP reference table: methods, status codes, and standard fields.

Every row cites the specification section it was read from (RFC 9110 to RFC 9114, RFC 5789,
RFC 6585, RFC 8297, RFC 8470, RFC 7725, RFC 4918, RFC 5842, RFC 3229, RFC 10008, RFC 9457,
RFC 9651, RFC 9745, RFC 6265, RFC 2295, RFC 2518, RFC 2774) and is cross-checked against
the IANA registries snapshot fetched 2026-11-28.
"""

from __future__ import annotations

from dataclasses import dataclass
from enum import Enum
from typing import Final, Literal

type FieldType = Literal["list", "dictionary", "item"]
type Direction = Literal["request", "response", "both"]
type RegistryStatus = Literal["permanent", "deprecated", "obsoleted"]
type RequestContent = Literal["none-defined", "expected", "forbidden"]


class Cacheable(Enum):
    """Whether a response to the method can be stored (RFC 9110 Section 9.2.3)."""

    NO = "no"
    YES = "yes"
    CONDITIONAL = "conditional"


@dataclass(frozen=True, slots=True)
class Method:
    """One row of the method table."""

    name: str
    safe: bool
    idempotent: bool
    cacheable: Cacheable
    request_content: RequestContent
    ref: str


METHODS: Final[tuple[Method, ...]] = (
    Method("GET", True, True, Cacheable.YES, "none-defined", "RFC 9110 Section 9.3.1"),
    Method("HEAD", True, True, Cacheable.YES, "none-defined", "RFC 9110 Section 9.3.2"),
    Method("POST", False, False, Cacheable.CONDITIONAL, "expected", "RFC 9110 Section 9.3.3"),
    Method("PUT", False, True, Cacheable.NO, "expected", "RFC 9110 Section 9.3.4"),
    Method("DELETE", False, True, Cacheable.NO, "none-defined", "RFC 9110 Section 9.3.5"),
    Method("CONNECT", False, False, Cacheable.NO, "forbidden", "RFC 9110 Section 9.3.6"),
    Method("OPTIONS", True, True, Cacheable.NO, "none-defined", "RFC 9110 Section 9.3.7"),
    Method("TRACE", True, True, Cacheable.NO, "forbidden", "RFC 9110 Section 9.3.8"),
    Method("PATCH", False, False, Cacheable.CONDITIONAL, "expected", "RFC 5789 Section 2"),
    Method("QUERY", True, True, Cacheable.YES, "expected", "RFC 10008 Section 2"),
)
METHOD_BY_NAME: Final[dict[str, Method]] = {m.name: m for m in METHODS}


@dataclass(frozen=True, slots=True)
class Status:
    """One row of the status code table.

    `required` lists fields the status code obliges the sender to include (MUST).
    `expected` lists fields the specification says SHOULD accompany the status code.
    """

    code: int
    phrase: str
    ref: str
    heuristic: bool = False
    no_content: bool = False
    content_length_forbidden: bool = False
    required: tuple[str, ...] = ()
    expected: tuple[str, ...] = ()
    registry: Literal["permanent", "temporary", "obsoleted", "unused"] = "permanent"

    @property
    def final(self) -> bool:
        """A final response is any non-1xx response (RFC 9110 Section 15)."""
        return self.code >= 200


_REDIRECT = "Location"

STATUSES: Final[tuple[Status, ...]] = (
    Status(
        100, "Continue", "RFC 9110 Section 15.2.1", no_content=True, content_length_forbidden=True
    ),
    Status(
        101,
        "Switching Protocols",
        "RFC 9110 Section 15.2.2",
        no_content=True,
        content_length_forbidden=True,
        required=("Upgrade",),
    ),
    Status(
        102, "Processing", "RFC 2518 Section 10.1", no_content=True, content_length_forbidden=True
    ),
    Status(
        103, "Early Hints", "RFC 8297 Section 2", no_content=True, content_length_forbidden=True
    ),
    Status(
        104,
        "Upload Resumption Supported",
        "draft-ietf-httpbis-resumable-upload-05",
        no_content=True,
        content_length_forbidden=True,
        registry="temporary",
    ),
    Status(200, "OK", "RFC 9110 Section 15.3.1", heuristic=True),
    Status(201, "Created", "RFC 9110 Section 15.3.2"),
    Status(202, "Accepted", "RFC 9110 Section 15.3.3"),
    Status(203, "Non-Authoritative Information", "RFC 9110 Section 15.3.4", heuristic=True),
    Status(
        204,
        "No Content",
        "RFC 9110 Section 15.3.5",
        heuristic=True,
        no_content=True,
        content_length_forbidden=True,
    ),
    Status(205, "Reset Content", "RFC 9110 Section 15.3.6", no_content=True),
    Status(206, "Partial Content", "RFC 9110 Section 15.3.7", heuristic=True),
    Status(207, "Multi-Status", "RFC 4918 Section 11.1"),
    Status(208, "Already Reported", "RFC 5842 Section 7.1"),
    Status(226, "IM Used", "RFC 3229 Section 10.4.1"),
    Status(300, "Multiple Choices", "RFC 9110 Section 15.4.1", heuristic=True),
    Status(
        301, "Moved Permanently", "RFC 9110 Section 15.4.2", heuristic=True, expected=(_REDIRECT,)
    ),
    Status(302, "Found", "RFC 9110 Section 15.4.3", expected=(_REDIRECT,)),
    Status(303, "See Other", "RFC 9110 Section 15.4.4", expected=(_REDIRECT,)),
    Status(304, "Not Modified", "RFC 9110 Section 15.4.5", no_content=True),
    Status(305, "Use Proxy", "RFC 9110 Section 15.4.6"),
    Status(306, "(Unused)", "RFC 9110 Section 15.4.7", registry="unused"),
    Status(307, "Temporary Redirect", "RFC 9110 Section 15.4.8", expected=(_REDIRECT,)),
    Status(
        308, "Permanent Redirect", "RFC 9110 Section 15.4.9", heuristic=True, expected=(_REDIRECT,)
    ),
    Status(400, "Bad Request", "RFC 9110 Section 15.5.1"),
    Status(401, "Unauthorized", "RFC 9110 Section 15.5.2", required=("WWW-Authenticate",)),
    Status(402, "Payment Required", "RFC 9110 Section 15.5.3"),
    Status(403, "Forbidden", "RFC 9110 Section 15.5.4"),
    Status(404, "Not Found", "RFC 9110 Section 15.5.5", heuristic=True),
    Status(
        405, "Method Not Allowed", "RFC 9110 Section 15.5.6", heuristic=True, required=("Allow",)
    ),
    Status(406, "Not Acceptable", "RFC 9110 Section 15.5.7"),
    Status(
        407,
        "Proxy Authentication Required",
        "RFC 9110 Section 15.5.8",
        required=("Proxy-Authenticate",),
    ),
    Status(408, "Request Timeout", "RFC 9110 Section 15.5.9"),
    Status(409, "Conflict", "RFC 9110 Section 15.5.10"),
    Status(410, "Gone", "RFC 9110 Section 15.5.11", heuristic=True),
    Status(411, "Length Required", "RFC 9110 Section 15.5.12"),
    Status(412, "Precondition Failed", "RFC 9110 Section 15.5.13"),
    Status(413, "Content Too Large", "RFC 9110 Section 15.5.14"),
    Status(414, "URI Too Long", "RFC 9110 Section 15.5.15", heuristic=True),
    Status(415, "Unsupported Media Type", "RFC 9110 Section 15.5.16"),
    Status(416, "Range Not Satisfiable", "RFC 9110 Section 15.5.17", expected=("Content-Range",)),
    Status(417, "Expectation Failed", "RFC 9110 Section 15.5.18"),
    Status(418, "(Unused)", "RFC 9110 Section 15.5.19", registry="unused"),
    Status(421, "Misdirected Request", "RFC 9110 Section 15.5.20"),
    Status(422, "Unprocessable Content", "RFC 9110 Section 15.5.21"),
    Status(423, "Locked", "RFC 4918 Section 11.3"),
    Status(424, "Failed Dependency", "RFC 4918 Section 11.4"),
    Status(425, "Too Early", "RFC 8470 Section 5.2"),
    Status(426, "Upgrade Required", "RFC 9110 Section 15.5.22", required=("Upgrade",)),
    Status(428, "Precondition Required", "RFC 6585 Section 3"),
    Status(429, "Too Many Requests", "RFC 6585 Section 4"),
    Status(431, "Request Header Fields Too Large", "RFC 6585 Section 5"),
    Status(451, "Unavailable For Legal Reasons", "RFC 7725 Section 3"),
    Status(500, "Internal Server Error", "RFC 9110 Section 15.6.1"),
    Status(501, "Not Implemented", "RFC 9110 Section 15.6.2", heuristic=True),
    Status(502, "Bad Gateway", "RFC 9110 Section 15.6.3"),
    Status(503, "Service Unavailable", "RFC 9110 Section 15.6.4"),
    Status(504, "Gateway Timeout", "RFC 9110 Section 15.6.5"),
    Status(505, "HTTP Version Not Supported", "RFC 9110 Section 15.6.6"),
    Status(506, "Variant Also Negotiates", "RFC 2295 Section 8.1"),
    Status(507, "Insufficient Storage", "RFC 4918 Section 11.5"),
    Status(508, "Loop Detected", "RFC 5842 Section 7.2"),
    Status(510, "Not Extended", "RFC 2774 Section 7", registry="obsoleted"),
    Status(511, "Network Authentication Required", "RFC 6585 Section 6"),
)
STATUS_BY_CODE: Final[dict[int, Status]] = {s.code: s for s in STATUSES}

# RFC 9110 Section 15.1: the complete list of heuristically cacheable status codes.
HEURISTICALLY_CACHEABLE: Final[frozenset[int]] = frozenset(s.code for s in STATUSES if s.heuristic)


def status_class(code: int) -> int | None:
    """First digit of a valid status code, or None outside 100..599 (RFC 9110 Section 15)."""
    return code // 100 if 100 <= code <= 599 else None


def effective_status(code: int) -> int:
    """How a client must treat a code it does not recognize (RFC 9110 Section 15).

    An unregistered code is equivalent to the x00 code of its class, and a value outside
    100..599 is processed as 5xx; 500 is the canonical 5xx.
    """
    if code in STATUS_BY_CODE:
        return code
    cls = status_class(code)
    return 500 if cls is None else cls * 100


@dataclass(frozen=True, slots=True)
class Field:
    """One row of the standard field table."""

    name: str
    direction: Direction
    syntax: str
    ref: str
    registry: RegistryStatus = "permanent"
    sf_type: FieldType | None = None
    example: str | None = None

    @property
    def list_based(self) -> bool:
        """True when the ABNF uses a #rule, so repeated lines recombine (RFC 9110 Section 5.3).

        The rule can follow an alternative, as in `"*" / #entity-tag` for `If-Match`.
        """
        return "#" in self.syntax or self.syntax.startswith(("*(", "!list"))


_DIGEST = (
    "sha-512=:YMAam51Jz/jOATT6/zvHrLVgOYTGFy1d6GJiOHTohq4yP+pgk4vf2aCs"
    "yRZOtw8MjkM7iw7yZ/WkppmM44T3qg==:"
)

FIELDS: Final[tuple[Field, ...]] = (
    Field("Accept", "request", "#( media-range [ weight ] )", "RFC 9110 Section 12.5.1"),
    Field(
        "Accept-Charset",
        "request",
        '#( ( token / "*" ) [ weight ] )',
        "RFC 9110 Section 12.5.2",
        registry="deprecated",
    ),
    Field("Accept-Encoding", "request", "#( codings [ weight ] )", "RFC 9110 Section 12.5.3"),
    Field(
        "Accept-Language", "request", "#( language-range [ weight ] )", "RFC 9110 Section 12.5.4"
    ),
    Field("Accept-Patch", "response", "1#media-type", "RFC 5789 Section 3.1"),
    Field("Accept-Ranges", "response", "acceptable-ranges", "RFC 9110 Section 14.3"),
    Field("Age", "response", "delta-seconds", "RFC 9111 Section 5.1"),
    Field("Allow", "response", "#method", "RFC 9110 Section 10.2.1"),
    Field("Authorization", "request", "credentials", "RFC 9110 Section 11.6.2"),
    Field("Cache-Control", "both", "#cache-directive", "RFC 9111 Section 5.2"),
    Field("Connection", "both", "#connection-option", "RFC 9110 Section 7.6.1"),
    Field("Content-Encoding", "both", "#content-coding", "RFC 9110 Section 8.4"),
    Field("Content-Language", "both", "#language-tag", "RFC 9110 Section 8.5"),
    Field("Content-Length", "both", "1*DIGIT", "RFC 9110 Section 8.6"),
    Field("Content-Location", "both", "absolute-URI / partial-URI", "RFC 9110 Section 8.7"),
    Field(
        "Content-Range",
        "response",
        "range-unit SP ( range-resp / unsatisfied-range )",
        "RFC 9110 Section 14.4",
    ),
    Field("Content-Type", "both", "media-type", "RFC 9110 Section 8.3"),
    Field("Cookie", "request", "cookie-string", "RFC 6265 Section 4.2"),
    Field("Date", "both", "HTTP-date", "RFC 9110 Section 6.6.1"),
    Field("ETag", "response", "entity-tag", "RFC 9110 Section 8.8.3"),
    Field("Expect", "request", "#expectation", "RFC 9110 Section 10.1.1"),
    Field("Expires", "response", "HTTP-date", "RFC 9111 Section 5.3"),
    Field("From", "request", "mailbox", "RFC 9110 Section 10.1.2"),
    Field("Host", "request", 'uri-host [ ":" port ]', "RFC 9110 Section 7.2"),
    Field("If-Match", "request", '"*" / #entity-tag', "RFC 9110 Section 13.1.1"),
    Field("If-Modified-Since", "request", "HTTP-date", "RFC 9110 Section 13.1.3"),
    Field("If-None-Match", "request", '"*" / #entity-tag', "RFC 9110 Section 13.1.2"),
    Field("If-Range", "request", "entity-tag / HTTP-date", "RFC 9110 Section 13.1.5"),
    Field("If-Unmodified-Since", "request", "HTTP-date", "RFC 9110 Section 13.1.4"),
    Field("Last-Modified", "response", "HTTP-date", "RFC 9110 Section 8.8.2"),
    Field("Link", "both", "#link-value", "RFC 8288 Section 3"),
    Field("Location", "response", "URI-reference", "RFC 9110 Section 10.2.2"),
    Field("Max-Forwards", "request", "1*DIGIT", "RFC 9110 Section 7.6.2"),
    Field("Pragma", "request", "1#pragma-directive", "RFC 9111 Section 5.4", registry="deprecated"),
    Field("Proxy-Authenticate", "response", "#challenge", "RFC 9110 Section 11.7.1"),
    Field("Proxy-Authorization", "request", "credentials", "RFC 9110 Section 11.7.2"),
    Field("Range", "request", "ranges-specifier", "RFC 9110 Section 14.2"),
    Field("Referer", "request", "absolute-URI / partial-URI", "RFC 9110 Section 10.1.3"),
    Field("Retry-After", "response", "HTTP-date / delay-seconds", "RFC 9110 Section 10.2.3"),
    Field(
        "Server", "response", "product *( RWS ( product / comment ) )", "RFC 9110 Section 10.2.4"
    ),
    Field("Set-Cookie", "response", "set-cookie-string", "RFC 6265 Section 4.1"),
    Field("Sunset", "response", "HTTP-date", "RFC 8594 Section 3"),
    Field("TE", "request", "#t-codings", "RFC 9110 Section 10.1.4"),
    Field("Trailer", "both", "#field-name", "RFC 9110 Section 6.6.2"),
    Field("Transfer-Encoding", "both", "#transfer-coding", "RFC 9112 Section 6.1"),
    Field("Upgrade", "both", "#protocol", "RFC 9110 Section 7.8"),
    Field(
        "User-Agent", "request", "product *( RWS ( product / comment ) )", "RFC 9110 Section 10.1.5"
    ),
    Field("Vary", "response", '#( "*" / field-name )', "RFC 9110 Section 12.5.5"),
    Field(
        "Via",
        "both",
        "#( received-protocol RWS received-by [ RWS comment ] )",
        "RFC 9110 Section 7.6.3",
    ),
    Field("Warning", "response", "1#warning-value", "RFC 9111 Section 5.5", registry="obsoleted"),
    Field("WWW-Authenticate", "response", "#challenge", "RFC 9110 Section 11.6.1"),
    Field(
        "Accept-Query",
        "response",
        "sf-list",
        "RFC 10008 Section 3",
        sf_type="list",
        example='"application/jsonpath", application/sql;charset="UTF-8"',
    ),
    Field(
        "Cache-Status",
        "response",
        "sf-list",
        "RFC 9211",
        sf_type="list",
        example="ExampleCache; hit; ttl=376",
    ),
    Field(
        "Content-Digest",
        "both",
        "sf-dictionary",
        "RFC 9530 Section 2",
        sf_type="dictionary",
        example=_DIGEST,
    ),
    Field(
        "Deprecation",
        "response",
        "sf-item (Date)",
        "RFC 9745 Section 2",
        sf_type="item",
        example="@1688169599",
    ),
    Field(
        "Priority",
        "both",
        "sf-dictionary",
        "RFC 9218 Section 5",
        sf_type="dictionary",
        example="u=5, i",
    ),
    Field(
        "Proxy-Status",
        "response",
        "sf-list",
        "RFC 9209",
        sf_type="list",
        example="ThisProxy; error=read_timeout",
    ),
    Field(
        "Repr-Digest",
        "both",
        "sf-dictionary",
        "RFC 9530 Section 3",
        sf_type="dictionary",
        example=_DIGEST,
    ),
    Field("Signature", "both", "sf-dictionary", "RFC 9421 Section 4.2", sf_type="dictionary"),
    Field("Signature-Input", "both", "sf-dictionary", "RFC 9421 Section 4.1", sf_type="dictionary"),
)
FIELD_BY_NAME: Final[dict[str, Field]] = {f.name.lower(): f for f in FIELDS}
