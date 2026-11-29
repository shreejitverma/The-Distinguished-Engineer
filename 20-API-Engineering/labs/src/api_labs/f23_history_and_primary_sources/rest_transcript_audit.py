"""Audit a recorded HTTP transcript against the hypertext constraint of Fielding's REST (2000).

The dissertation defines hypermedia as the engine of application state in Section 5.1.5 and
describes the model application in Section 5.3.3 as "an engine that moves from one state to the
next by examining and choosing from among the alternative state transitions in the current set of
representations".
Fielding's 2008 post turns that into a checkable rule: after the entry URI, every request target
must come from a server-provided choice in a representation received earlier.
This module checks that necessary condition on a transcript: which request targets were offered by
an earlier response (a `Link` header, a `Location` header, HAL `_links`, JSON:API `links`) and which
were built by the client from out-of-band knowledge.
It also ships a tiny clinic service in two shapes (links on or off) and two drivers (follow links,
or build URLs from a template), so the audit runs on traffic recorded in process through ASGI.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass, field
from enum import IntEnum
from typing import TYPE_CHECKING, Final, cast
from urllib.parse import urljoin, urlsplit

from starlette.applications import Starlette
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

if TYPE_CHECKING:
    from collections.abc import Awaitable, Callable, Iterable, Sequence

    import httpx
    from starlette.requests import Request

type ResponseHook = Callable[[httpx.Response], Awaitable[None]]

BASE: Final = "http://api.test"
ENVELOPE_KEYS: Final = frozenset({"method", "action", "operation", "procedure", "rpc", "jsonrpc"})

# RFC 8288 Section 3: link-value = "<" URI-Reference ">" *( OWS ";" OWS link-param ).
# The regex consumes quoted strings, so a comma inside `<...>` or `"..."` never splits a link.
_PARAM_NAME: Final = r"[A-Za-z0-9*!#$%&'+.^_`|~-]+"
_PARAM_VALUE: Final = r'(?:"(?:[^"\\]|\\.)*"|[^\s;,]+)'
_LINK_VALUE: Final = re.compile(rf"<([^>]*)>((?:\s*;\s*{_PARAM_NAME}(?:\s*=\s*{_PARAM_VALUE})?)*)")
_REL_PARAM: Final = re.compile(r"""[;\s]rel\s*=\s*(?:"([^"]*)"|([^\s;,]+))""", re.IGNORECASE)


class Maturity(IntEnum):
    """Richardson levels, read off traffic only (so a lower bound on what the server offers)."""

    LEVEL_0 = 0
    LEVEL_1 = 1
    LEVEL_2 = 2
    LEVEL_3 = 3


@dataclass(frozen=True)
class Link:
    """A link target after resolution, with its relation type if the serialisation has one."""

    target: str
    rel: str | None


@dataclass(frozen=True)
class Exchange:
    """One request/response pair as a recorder saw it."""

    method: str
    target: str
    status: int
    request_json: object = None
    response_json: object = None
    response_headers: tuple[tuple[str, str], ...] = ()
    response_bytes: int = 0

    def header_values(self, name: str) -> list[str]:
        """Return every value of one response header field, matching the name case-insensitively."""
        return [v for k, v in self.response_headers if k.lower() == name.lower()]

    @classmethod
    def from_response(cls, response: httpx.Response) -> Exchange:
        """Build an `Exchange` from a fully read `httpx.Response`."""
        content = response.request.content
        media_type = response.headers.get("content-type", "")
        return cls(
            method=response.request.method,
            target=response.request.url.raw_path.decode("ascii"),
            status=response.status_code,
            request_json=json.loads(content) if content else None,
            response_json=json.loads(response.content) if "json" in media_type else None,
            response_headers=tuple(response.headers.multi_items()),
            response_bytes=len(response.content),
        )


def _obj(value: object) -> dict[str, object] | None:
    return cast("dict[str, object]", value) if isinstance(value, dict) else None


def _arr(value: object) -> list[object] | None:
    return cast("list[object]", value) if isinstance(value, list) else None


def normalize(url: str) -> str:
    """Return path plus query for same-origin URLs, and the full URL for other origins."""
    parts = urlsplit(url)
    if parts.netloc in ("", urlsplit(BASE).netloc):
        return parts.path + (f"?{parts.query}" if parts.query else "")
    return url


def parse_link_header(field_value: str, *, context: str) -> list[Link]:
    """Parse the subset of RFC 8288 Section 3 that carries a target and a `rel` parameter."""
    links: list[Link] = []
    for match in _LINK_VALUE.finditer(field_value):
        rel_match = _REL_PARAM.search(match.group(2))
        rel = (rel_match.group(1) or rel_match.group(2)) if rel_match else None
        links.append(Link(normalize(urljoin(BASE + context, match.group(1))), rel))
    return links


def _json_links(node: object, *, context: str, loose: bool) -> list[Link]:
    """Walk a JSON tree for HAL `_links`, JSON:API `links`, and (if `loose`) bare URL fields."""
    found: list[Link] = []
    as_obj, as_arr = _obj(node), _arr(node)
    if as_arr is not None:
        for item in as_arr:
            found.extend(_json_links(item, context=context, loose=loose))
    elif as_obj is not None:
        for key, value in as_obj.items():
            container = _obj(value)
            if key in {"_links", "links"} and container is not None:
                for rel, spec in container.items():
                    for entry in _arr(spec) or [spec]:
                        href = entry if isinstance(entry, str) else (_obj(entry) or {}).get("href")
                        if isinstance(href, str):
                            found.append(Link(normalize(urljoin(BASE + context, href)), rel))
            elif loose and isinstance(value, str) and re.fullmatch(r"href|url|.+_url", key):
                found.append(Link(normalize(urljoin(BASE + context, value)), None))
            else:
                found.extend(_json_links(value, context=context, loose=loose))
    return found


def extract_links(exchange: Exchange, *, loose: bool = False) -> tuple[Link, ...]:
    """Return every link a response offers; `loose` also counts untyped `url`/`href` strings."""
    found: list[Link] = []
    for value in exchange.header_values("Link"):
        found.extend(parse_link_header(value, context=exchange.target))
    if exchange.status == 201 or 300 <= exchange.status < 400:  # RFC 9110 Section 10.2.2
        for value in exchange.header_values("Location"):
            found.append(Link(normalize(urljoin(BASE + exchange.target, value)), "location"))
    found.extend(_json_links(exchange.response_json, context=exchange.target, loose=loose))
    return tuple(found)


@dataclass(frozen=True)
class Audit:
    """The measurable facts about one transcript."""

    requests: int
    distinct_paths: int
    methods: frozenset[str]
    undiscovered: tuple[str, ...]
    typed_links_seen: int
    rpc_envelope_requests: int
    errors_in_2xx: int
    maturity: Maturity


def audit(transcript: Sequence[Exchange], entry: str, *, loose: bool = False) -> Audit:
    """Classify a transcript and list the requests no earlier response offered.

    The entry URI is the only target allowed without provenance.
    A link whose target contains `{` is treated as a URI template (RFC 6570) and offers every
    request target that starts with the text before the first `{`.
    """
    known: set[str] = {normalize(entry)}
    prefixes: set[str] = set()
    undiscovered: list[str] = []
    typed = 0
    for ex in transcript:
        if ex.target not in known and not any(ex.target.startswith(p) for p in prefixes):
            undiscovered.append(f"{ex.method} {ex.target}")
        for link in extract_links(ex, loose=loose):
            typed += link.rel is not None
            if "{" in link.target:
                prefixes.add(link.target.split("{", 1)[0])
            else:
                known.add(link.target)
    paths = {urlsplit(ex.target).path for ex in transcript}
    methods = frozenset(ex.method for ex in transcript)
    envelopes = sum(
        ex.method == "POST" and bool(ENVELOPE_KEYS & set(_obj(ex.request_json) or {}))
        for ex in transcript
    )
    errors = sum(
        200 <= ex.status < 300 and (_obj(ex.response_json) or {}).get("error") is not None
        for ex in transcript
    )
    if len(paths) <= 1:
        level = Maturity.LEVEL_0
    elif len(methods) <= 1:
        level = Maturity.LEVEL_1
    elif typed and not undiscovered:
        level = Maturity.LEVEL_3
    else:
        level = Maturity.LEVEL_2
    return Audit(
        requests=len(transcript),
        distinct_paths=len(paths),
        methods=methods,
        undiscovered=tuple(undiscovered),
        typed_links_seen=typed,
        rpc_envelope_requests=envelopes,
        errors_in_2xx=errors,
        maturity=level,
    )


def _x(
    method: str,
    target: str,
    status: int,
    *,
    req: object = None,
    body: object = None,
    headers: tuple[tuple[str, str], ...] = (),
) -> Exchange:
    return Exchange(method, target, status, req, body, headers)


def corpus() -> dict[str, tuple[str, tuple[Exchange, ...]]]:
    """Hand-built transcripts of the same task ("book slot s1") in six API shapes.

    Each value is `(entry_uri, exchanges)`.
    """
    rpc = (
        _x("POST", "/rpc", 200, req={"method": "openSlots", "doctor": "mjones"},
           body={"result": [{"id": "s1"}]}),
        _x("POST", "/rpc", 200, req={"method": "bookSlot", "slot": "s1"},
           body={"result": {"appointment": "a9"}}),
        _x("POST", "/rpc", 200, req={"method": "bookSlot", "slot": "s1"},
           body={"error": {"code": "SlotTaken"}}),
    )  # fmt: skip
    tunnel = (
        _x("GET", "/api?action=openSlots&doctor=mjones", 200, body={"slots": ["s1"]}),
        _x("GET", "/api?action=bookSlot&slot=s1", 200, body={"appointment": "a9"}),
    )
    templates = (
        _x("GET", "/doctors/mjones/slots", 200, body={"slots": [{"id": "s1"}]}),
        _x("POST", "/slots/s1/appointment", 201, headers=(("Location", "/appointments/a9"),)),
        _x("GET", "/appointments/a9", 200, body={"id": "a9"}),
    )
    hal = (
        _x("GET", "/", 200, body={"_links": {"slots": {"href": "/slots"}}}),
        _x("GET", "/slots", 200, body={"_embedded": {"slots": [
            {"id": "s1", "_links": {"book": {"href": "/slots/s1/appointment"}}}]}}),
        _x("POST", "/slots/s1/appointment", 201, headers=(("Location", "/appointments/a9"),)),
    )  # fmt: skip
    jsonapi = (
        _x("GET", "/", 200, body={"links": {"slots": "/slots", "appointments": "/appointments"}}),
        _x("GET", "/slots", 200, body={"data": [
            {"type": "slots", "id": "s1", "links": {"self": "/slots/s1"}}]}),
        _x("POST", "/appointments", 201, req={"data": {"type": "appointments"}},
           headers=(("Location", "/appointments/a9"),)),
    )  # fmt: skip
    paging = (
        _x("GET", "/slots", 200, headers=(("Link", '</slots/page/2>; rel="next"'),)),
        _x("GET", "/slots/page/2", 200),
    )
    return {
        "rpc_single_endpoint": ("/rpc", rpc),
        "uri_tunnel": ("/api?action=openSlots&doctor=mjones", tunnel),
        "fixed_templates": ("/doctors/mjones/slots", templates),
        "hal_links": ("/", hal),
        "jsonapi_links": ("/", jsonapi),
        "link_header_paging": ("/slots", paging),
    }


# --- a live service and two drivers, recorded in process -------------------------------------


@dataclass
class Clinic:
    """Server state for the lab service."""

    open_slots: list[str] = field(default_factory=lambda: ["s1", "s2"])
    booked: dict[str, str] = field(default_factory=dict[str, str])


def build_clinic_app(*, prefix: str = "", hypermedia: bool = True) -> Starlette:
    """Serve `/` at a fixed address and everything else under `prefix`.

    With `hypermedia=False` the same resources exist but no representation carries a link, so
    a client can reach them only by building the URLs itself.
    """
    clinic = Clinic()

    def links(**hrefs: str) -> dict[str, object]:
        return {"_links": {rel: {"href": h} for rel, h in hrefs.items()}} if hypermedia else {}

    async def root(request: Request) -> Response:
        return JSONResponse({"name": "clinic", **links(slots=f"{prefix}/slots")})

    async def slots(request: Request) -> Response:
        items = [
            {"id": s, **links(book=f"{prefix}/slots/{s}/appointment")} for s in clinic.open_slots
        ]
        return JSONResponse({"slots": items, **links(self=f"{prefix}/slots")})

    async def book(request: Request) -> Response:
        slot = str(request.path_params["slot"])
        if slot not in clinic.open_slots:
            return JSONResponse({"error": "no such open slot"}, status_code=404)
        clinic.open_slots.remove(slot)
        appt = f"a{len(clinic.booked) + 1}"
        clinic.booked[appt] = slot
        return JSONResponse(
            {"id": appt, **links(self=f"{prefix}/appointments/{appt}")},
            status_code=201,
            headers={"Location": f"{prefix}/appointments/{appt}"},
        )

    async def appointment(request: Request) -> Response:
        appt = str(request.path_params["appt"])
        if appt not in clinic.booked:
            return JSONResponse({"error": "no such appointment"}, status_code=404)
        return JSONResponse({"id": appt, "slot": clinic.booked[appt]})

    return Starlette(
        routes=[
            Route("/", root),
            Route(f"{prefix}/slots", slots),
            Route(f"{prefix}/slots/{{slot}}/appointment", book, methods=["POST"]),
            Route(f"{prefix}/appointments/{{appt}}", appointment),
        ]
    )


class DriverError(RuntimeError):
    """A driver could not finish the task."""


def record_hook(sink: list[Exchange]) -> dict[str, list[ResponseHook]]:
    """Return httpx `event_hooks` that append every fully read response to `sink`."""

    async def on_response(response: httpx.Response) -> None:
        await response.aread()
        sink.append(Exchange.from_response(response))

    return {"response": [on_response]}


def _follow(links: Iterable[Link], rel: str) -> str:
    for link in links:
        if link.rel == rel:
            return link.target
    raise DriverError(f"no link with rel {rel!r}")


async def drive_hypermedia(client: httpx.AsyncClient, sink: list[Exchange]) -> str:
    """Book the first open slot knowing only the entry URI `/` and the rels `slots`, `book`."""
    await client.get("/")
    await client.get(_follow(extract_links(sink[-1]), "slots"))
    listing = sink[-1]
    slots = _arr((_obj(listing.response_json) or {}).get("slots")) or []
    if not slots:
        raise DriverError("no open slot")
    book = _follow(_json_links(slots[0], context=listing.target, loose=False), "book")
    response = await client.post(book)
    if response.status_code != 201:
        raise DriverError(f"book returned {response.status_code}")
    return response.headers["Location"]


async def drive_template(client: httpx.AsyncClient, sink: list[Exchange], *, prefix: str) -> str:
    """Book slot `s1` from a URL template written down in documentation (no link following)."""
    listing = await client.get(f"{prefix}/slots")
    if listing.status_code != 200:
        raise DriverError(f"list returned {listing.status_code}")
    response = await client.post(f"{prefix}/slots/s1/appointment")
    if response.status_code != 201:
        raise DriverError(f"book returned {response.status_code}")
    return response.headers["Location"]


def representation_overhead(sink: Sequence[Exchange], path: str) -> int:
    """Return the body bytes of the first recorded response for `path`."""
    for ex in sink:
        if ex.target == path:
            return ex.response_bytes
    raise DriverError(f"no recorded response for {path}")
