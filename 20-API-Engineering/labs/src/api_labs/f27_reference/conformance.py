"""Executable rules derived from the reference table: a response linter and field parsers.

Nothing here touches the network.
The linter reports only requirements that an RFC states for a (method, status, fields) triple.
"""

from __future__ import annotations

import hashlib
import json
import re
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import TYPE_CHECKING, Final, Literal

from api_labs.f01_http_semantics_and_wire_protocols.structured_fields import (
    Date,
    Item,
    StructuredFieldError,
    Token,
    parse_item,
    parse_list,
)
from api_labs.f27_reference.reference_table import (
    METHOD_BY_NAME,
    STATUS_BY_CODE,
    Cacheable,
    status_class,
)

if TYPE_CHECKING:
    from collections.abc import Sequence

_DAYS: Final = ("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")
_DAYS_LONG: Final = ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
_MONTHS: Final = (
    "Jan",
    "Feb",
    "Mar",
    "Apr",
    "May",
    "Jun",
    "Jul",
    "Aug",
    "Sep",
    "Oct",
    "Nov",
    "Dec",
)
_TIME = r"(\d{2}):(\d{2}):(\d{2})"
_IMF = re.compile(rf"({'|'.join(_DAYS)}), (\d{{2}}) ({'|'.join(_MONTHS)}) (\d{{4}}) {_TIME} GMT")
_RFC850 = re.compile(
    rf"({'|'.join(_DAYS_LONG)}), (\d{{2}})-({'|'.join(_MONTHS)})-(\d{{2}}) {_TIME} GMT"
)
_ASCTIME = re.compile(rf"({'|'.join(_DAYS)}) ({'|'.join(_MONTHS)}) ( \d|\d{{2}}) {_TIME} (\d{{4}})")


class FieldSyntaxError(ValueError):
    """A field value does not match the ABNF of its definition."""


def _build(year: int, month: str, day: str, h: str, m: str, s: str) -> datetime:
    try:
        base = datetime(year, _MONTHS.index(month) + 1, int(day), int(h), int(m), 0, tzinfo=UTC)
    except ValueError as exc:
        raise FieldSyntaxError(str(exc)) from exc
    if int(s) > 60:
        raise FieldSyntaxError("second out of range")
    # "23:59:60" (leap second) is legal in the grammar; datetime cannot hold it.
    return base + timedelta(seconds=int(s))


def parse_http_date(text: str, *, now: datetime) -> datetime:
    """Parse an HTTP-date, accepting all three formats (RFC 9110 Section 5.6.7).

    The match is case sensitive and the zone must be the literal `GMT`, so the `UTC` suffix
    printed in the RFC 9745 Section 4 example is rejected.
    `now` resolves the two-digit year of the obsolete RFC 850 format.
    """
    if m := _IMF.fullmatch(text):
        day, mon, year, h, mi, s = m.group(2, 3, 4, 5, 6, 7)
        return _build(int(year), mon, day, h, mi, s)
    if m := _ASCTIME.fullmatch(text):
        mon, day, h, mi, s, year = m.group(2, 3, 4, 5, 6, 7)
        return _build(int(year), mon, day.strip(), h, mi, s)
    if m := _RFC850.fullmatch(text):
        day, mon, yy, h, mi, s = m.group(2, 3, 4, 5, 6, 7)
        year = (now.year // 100) * 100 + int(yy)
        candidate = _build(year, mon, day, h, mi, s)
        limit = (now.year + 50, now.month, now.day, now.hour, now.minute, now.second)
        stamp = (candidate.year, candidate.month, candidate.day)
        if (*stamp, candidate.hour, candidate.minute, candidate.second) > limit:
            candidate = _build(year - 100, mon, day, h, mi, s)
        return candidate
    raise FieldSyntaxError(f"not an HTTP-date: {text!r}")


def parse_retry_after(text: str, *, now: datetime) -> timedelta:
    """Retry-After = HTTP-date / delay-seconds (RFC 9110 Section 10.2.3); returns the delay."""
    if re.fullmatch(r"\d+", text):
        return timedelta(seconds=int(text))
    return max(parse_http_date(text, now=now) - now, timedelta(0))


def check_lifecycle(deprecation: str, sunset: str, *, now: datetime) -> list[str]:
    """RFC 9745 Section 4: the Sunset time MUST NOT be earlier than the Deprecation time."""
    try:
        dep = parse_item(deprecation).value
    except StructuredFieldError:
        return ["Deprecation is not a Structured Field Item"]
    if not isinstance(dep, Date):
        return ["Deprecation is not an sf-date (RFC 9745 Section 2.1)"]
    try:
        sun_at = parse_http_date(sunset, now=now)
    except FieldSyntaxError:
        return ["Sunset is not an HTTP-date (RFC 8594 Section 3)"]
    if sun_at < datetime.fromtimestamp(dep.seconds, tz=UTC):
        return ["Sunset is earlier than Deprecation (RFC 9745 Section 4)"]
    return []


@dataclass(frozen=True, slots=True)
class Violation:
    """One broken requirement."""

    rule: str
    level: Literal["MUST", "SHOULD"]
    ref: str


def _names(headers: Sequence[tuple[str, str]]) -> dict[str, str]:
    return {k.lower(): v for k, v in headers}


def lint_response(
    method: str,
    status: int,
    headers: Sequence[tuple[str, str]],
    body: bytes,
) -> list[Violation]:
    """Report the requirements a response breaks, from the table rows for its status code."""
    out: list[Violation] = []
    fields = _names(headers)
    if status_class(status) is None:
        return [Violation("status outside 100..599", "MUST", "RFC 9110 Section 15")]
    row = STATUS_BY_CODE.get(status)
    tunnel = method == "CONNECT" and 200 <= status < 300
    if body and (
        (row is not None and row.no_content) or method == "HEAD" or tunnel or status < 200
    ):
        out.append(Violation("content in a contentless response", "MUST", _ref(status)))
    if "content-length" in fields and (
        (row is not None and row.content_length_forbidden) or tunnel or status < 200
    ):
        out.append(Violation("Content-Length forbidden", "MUST", "RFC 9110 Section 8.6"))
    if "transfer-encoding" in fields and tunnel:
        out.append(Violation("Transfer-Encoding on CONNECT 2xx", "MUST", "RFC 9110 Section 9.3.6"))
    if row is not None:
        out.extend(
            Violation(f"missing {name}", "MUST", row.ref)
            for name in row.required
            if name.lower() not in fields
        )
        out.extend(
            Violation(f"missing {name}", "SHOULD", row.ref)
            for name in row.expected
            if name.lower() not in fields and not (status == 416 and method != "GET")
        )
    multipart = "multipart/byteranges" in fields.get("content-type", "")
    if status == 206 and "content-range" not in fields and not multipart:
        out.append(Violation("206 without Content-Range", "MUST", "RFC 9110 Section 15.3.7.1"))
    if status == 201 and method == "POST" and "location" not in fields:
        out.append(Violation("missing Location", "SHOULD", "RFC 9110 Section 9.3.3"))
    return out


def _ref(status: int) -> str:
    return "RFC 9110 Section 6.4.1" if status != 205 else "RFC 9110 Section 15.3.6"


def may_auto_retry(method: str) -> bool:
    """A client may repeat a request after a connection failure only if idempotent (9.2.2)."""
    return METHOD_BY_NAME[method].idempotent


def accept_query_allows(value: str, media_type: str) -> bool:
    """Does an `Accept-Query` list admit `media_type` (RFC 10008 Section 3)?

    Parameters on the listed ranges are parsed but ignored when matching: the RFC does not
    define parameter matching, so this is a simplified interpretation.
    """
    want_type, _, want_sub = media_type.split(";", 1)[0].strip().lower().partition("/")
    for member in parse_list(value):
        if not isinstance(member, Item) or not isinstance(member.value, str | Token):
            continue
        raw = member.value.value if isinstance(member.value, Token) else member.value
        got_type, _, got_sub = raw.lower().partition("/")
        if (
            raw == "*/*"
            or (got_sub == "*" and got_type == want_type)
            or raw.lower() == f"{want_type}/{want_sub}"
        ):
            return True
    return False


def query_cache_key(
    method: str,
    target: str,
    content_type: str,
    body: bytes,
    *,
    normalize_json: bool = False,
) -> tuple[str, ...]:
    """Cache key for a request (RFC 9111 Section 2); QUERY keys include the content.

    RFC 10008 Section 2.7: the key MUST incorporate content and related metadata, and a cache
    MAY normalize `+json` content first.
    """
    if METHOD_BY_NAME[method].cacheable is not Cacheable.YES:
        raise ValueError(f"{method} responses are not keyed by this helper")
    if method != "QUERY":
        return (method, target)
    payload = body
    if normalize_json and (content_type.endswith("json") or "+json" in content_type):
        payload = json.dumps(json.loads(body), sort_keys=True, separators=(",", ":")).encode()
    return (method, target, content_type, hashlib.sha256(payload).hexdigest())
