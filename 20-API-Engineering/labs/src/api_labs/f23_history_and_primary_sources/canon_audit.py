"""Executable audit of a primary-source reading canon for API engineers.

A reading list rots in three ways, and each one can be checked by a program:

1. It names an RFC that a later RFC has obsoleted.
   ``RFCS`` records the ``Obsoletes`` and ``Updates`` header fields read from the RFC Editor
   pages, and ``current_successors`` follows them to the RFCs that carry the topic today.
2. It cites a library symbol that moved or never existed.
   ``verify_library_citation`` resolves ``(<package> <version> <path>, <Symbol>)`` against the
   installed distribution with ``importlib.metadata`` and ``ast``, without importing the code.
3. It orders reading so that a document is read before the one it depends on.
   ``reading_waves`` runs ``graphlib`` over the ``after`` edges and ``canon_problems`` rejects
   unknown prerequisites and duplicate keys.

``slow_fraction`` and ``retry_amplification`` recompute two numbers the canon papers print,
so the reading list is also checked against the arithmetic it teaches.
"""

from __future__ import annotations

import ast
import graphlib
import math
import re
from dataclasses import dataclass
from importlib import metadata
from pathlib import PurePosixPath
from typing import Final, Literal

Kind = Literal["rfc", "aip", "paper", "pep", "spec", "source"]
CitationFailure = Literal["syntax", "not-installed", "version", "file", "symbol"]

# ---------------------------------------------------------------------------
# 1. RFC lineage: Obsoletes and Updates header fields (rfc-editor.org, read 2026-11)
# ---------------------------------------------------------------------------


@dataclass(frozen=True, slots=True)
class Rfc:
    number: int
    title: str
    obsoletes: tuple[int, ...] = ()
    updates: tuple[int, ...] = ()


RFCS: Final[tuple[Rfc, ...]] = (
    Rfc(2616, "Hypertext Transfer Protocol -- HTTP/1.1", obsoletes=(2068,)),
    Rfc(3205, "On the use of HTTP as a Substrate"),
    Rfc(3986, "Uniform Resource Identifier (URI): Generic Syntax", (2732, 2396, 1808), (1738,)),
    Rfc(5789, "PATCH Method for HTTP"),
    Rfc(6585, "Additional HTTP Status Codes", updates=(2616,)),
    Rfc(6902, "JavaScript Object Notation (JSON) Patch"),
    Rfc(7230, "HTTP/1.1: Message Syntax and Routing", (2145, 2616), (2817, 2818)),
    Rfc(7231, "HTTP/1.1: Semantics and Content", (2616,), (2817,)),
    Rfc(7232, "HTTP/1.1: Conditional Requests", (2616,)),
    Rfc(7233, "HTTP/1.1: Range Requests", (2616,)),
    Rfc(7234, "HTTP/1.1: Caching", (2616,)),
    Rfc(7235, "HTTP/1.1: Authentication", (2616,), (2617,)),
    Rfc(7396, "JSON Merge Patch", obsoletes=(7386,)),
    Rfc(7540, "Hypertext Transfer Protocol Version 2 (HTTP/2)"),
    Rfc(7807, "Problem Details for HTTP APIs"),
    Rfc(8259, "The JavaScript Object Notation (JSON) Data Interchange Format", (7159,)),
    Rfc(
        8446,
        "The Transport Layer Security (TLS) Protocol Version 1.3",
        (5077, 5246, 6961),
        (5705, 6066),
    ),
    Rfc(8594, "The Sunset HTTP Header Field"),
    Rfc(8725, "JSON Web Token Best Current Practices", updates=(7519,)),
    Rfc(8740, "Using TLS 1.3 with HTTP/2", updates=(7540,)),
    Rfc(8941, "Structured Field Values for HTTP"),
    Rfc(9000, "QUIC: A UDP-Based Multiplexed and Secure Transport"),
    Rfc(
        9110,
        "HTTP Semantics",
        (2818, 7230, 7231, 7232, 7233, 7235, 7538, 7615, 7694),
        (3864,),
    ),
    Rfc(9111, "HTTP Caching", (7234,)),
    Rfc(9112, "HTTP/1.1", (7230,)),
    Rfc(9113, "HTTP/2", (7540, 8740)),
    Rfc(9114, "HTTP/3"),
    Rfc(9205, "Building Protocols with HTTP", (3205,)),
    Rfc(9209, "The Proxy-Status HTTP Response Header Field"),
    Rfc(9413, "Maintaining Robust Protocols"),
    Rfc(9421, "HTTP Message Signatures"),
    Rfc(9449, "OAuth 2.0 Demonstrating Proof of Possession (DPoP)"),
    Rfc(9457, "Problem Details for HTTP APIs", (7807,)),
    Rfc(9530, "Digest Fields", (3230,)),
    Rfc(9651, "Structured Field Values for HTTP", (8941,)),
    Rfc(9700, "Best Current Practice for OAuth 2.0 Security", updates=(6749, 6750, 6819)),
    Rfc(9745, "The Deprecation HTTP Response Header Field"),
    Rfc(10008, "The HTTP QUERY Method"),
)

RFC_BY_NUMBER: Final[dict[int, Rfc]] = {rfc.number: rfc for rfc in RFCS}


def _invert_obsoletes() -> dict[int, tuple[int, ...]]:
    inverse: dict[int, list[int]] = {}
    for rfc in RFCS:
        for old in rfc.obsoletes:
            inverse.setdefault(old, []).append(rfc.number)
    return {old: tuple(sorted(new)) for old, new in inverse.items()}


_OBSOLETED_BY: Final[dict[int, tuple[int, ...]]] = _invert_obsoletes()


def obsoleted_by(number: int) -> tuple[int, ...]:
    """RFCs whose ``Obsoletes`` header names ``number`` (empty when it is still current)."""
    return _OBSOLETED_BY.get(number, ())


def current_successors(number: int) -> frozenset[int]:
    """Follow ``Obsoletes`` edges forward to the RFCs that no later RFC obsoletes.

    A current RFC is its own successor.
    RFC 2616 resolves to RFC 9110, 9111, and 9112 because RFC 7230 to 7235 obsoleted it and
    RFC 9110, 9111, and 9112 obsoleted those in turn.
    """
    leaves: set[int] = set()
    seen: set[int] = set()
    stack = [number]
    while stack:
        current = stack.pop()
        if current in seen:
            continue
        seen.add(current)
        newer = obsoleted_by(current)
        if newer:
            stack.extend(newer)
        else:
            leaves.add(current)
    return frozenset(leaves)


_RFC_REF: Final = re.compile(r"\brfc[\s-]?(\d{3,5})\b", re.IGNORECASE)


def find_rfc_references(text: str) -> tuple[int, ...]:
    """RFC numbers mentioned in ``text``, in first-seen order, without duplicates."""
    found: dict[int, None] = {}
    for match in _RFC_REF.finditer(text):
        found.setdefault(int(match.group(1)), None)
    return tuple(found)


def stale_rfc_references(text: str) -> dict[int, frozenset[int]]:
    """Map each obsoleted RFC cited in ``text`` to the RFCs a reader should open instead."""
    return {
        number: current_successors(number)
        for number in find_rfc_references(text)
        if obsoleted_by(number)
    }


# ---------------------------------------------------------------------------
# 2. Library citations: (<package> <version> <path>, <Symbol>)
# ---------------------------------------------------------------------------


class CitationError(Exception):
    """A citation could not be proven; ``kind`` says which link of the chain broke."""

    def __init__(self, kind: CitationFailure, message: str) -> None:
        super().__init__(message)
        self.kind: CitationFailure = kind


@dataclass(frozen=True, slots=True)
class LibraryCitation:
    package: str
    version: str
    path: str
    symbol: str


_LIB_CITATION: Final = re.compile(
    r"^(?P<package>[A-Za-z0-9_.-]+) (?P<version>\d[\w.]*) "
    r"(?P<path>[\w./-]+\.py), (?P<symbol>[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)$"
)


def parse_library_citation(text: str) -> LibraryCitation:
    match = _LIB_CITATION.match(text.strip())
    if match is None:
        raise CitationError("syntax", f"not '<package> <version> <path>.py, <Symbol>': {text!r}")
    return LibraryCitation(match["package"], match["version"], match["path"], match["symbol"])


def _find_symbol(body: list[ast.stmt], dotted: str) -> int | None:
    """Line of the first def or class named by ``dotted`` (``Class.method``), else ``None``."""
    scope = body
    line: int | None = None
    for part in dotted.split("."):
        for node in scope:
            if isinstance(node, ast.FunctionDef | ast.AsyncFunctionDef | ast.ClassDef) and (
                node.name == part
            ):
                line = node.lineno
                scope = node.body
                break
        else:
            return None
    return line


def _read_installed_source(citation: LibraryCitation) -> str:
    try:
        dist = metadata.distribution(citation.package)
    except metadata.PackageNotFoundError as exc:
        raise CitationError("not-installed", f"{citation.package} is not installed") from exc
    if dist.version != citation.version:
        raise CitationError(
            "version", f"{citation.package} installed {dist.version}, cited {citation.version}"
        )
    relative = PurePosixPath(citation.path)
    if relative.is_absolute() or ".." in relative.parts:
        raise CitationError("file", f"path must stay inside the distribution: {citation.path}")
    located = dist.locate_file(relative)
    try:
        return located.read_text(encoding="utf-8")
    except OSError as exc:
        raise CitationError("file", f"{citation.path} not found in {citation.package}") from exc


def verify_library_citation(citation: LibraryCitation | str) -> int:
    """Return the line where the cited symbol is defined in the installed release.

    Nothing from the target package is imported, so verifying a citation cannot run its code.
    For overloaded names the first definition wins.
    """
    parsed = parse_library_citation(citation) if isinstance(citation, str) else citation
    tree = ast.parse(_read_installed_source(parsed), filename=parsed.path)
    line = _find_symbol(tree.body, parsed.symbol)
    if line is None:
        raise CitationError("symbol", f"{parsed.symbol} not defined in {parsed.path}")
    return line


def source_line_count(citation: LibraryCitation | str) -> int:
    """Physical lines in the cited file of the installed release: what 'read it' costs."""
    parsed = parse_library_citation(citation) if isinstance(citation, str) else citation
    return len(_read_installed_source(parsed).splitlines())


# ---------------------------------------------------------------------------
# 3. The canon: entries, prerequisites, and a deterministic reading order
# ---------------------------------------------------------------------------


@dataclass(frozen=True, slots=True)
class CanonEntry:
    key: str
    kind: Kind
    title: str
    read: str
    after: tuple[str, ...] = ()
    citation: str | None = None


def _rfc(number: int, read: str, *after: int) -> CanonEntry:
    return CanonEntry(
        f"rfc{number}",
        "rfc",
        RFC_BY_NUMBER[number].title,
        read,
        tuple(f"rfc{n}" for n in after),
    )


def _src(key: str, citation: str, read: str, *after: str) -> CanonEntry:
    return CanonEntry(key, "source", citation, read, after, citation)


CANON: Final[tuple[CanonEntry, ...]] = (
    _rfc(3986, "Section 3 syntax, Section 5 reference resolution"),
    _rfc(8259, "Sections 4 to 9: objects, numbers, strings, parsers"),
    _rfc(9110, "Sections 3, 5, 6, 9, 13, 15, 16", 3986),
    _rfc(9111, "Sections 3, 4.2, 4.3, 5.2", 9110),
    _rfc(9112, "Sections 6.3, 7.1, 9.3, 11.2", 9110),
    _rfc(9113, "Sections 5.1, 5.2, 6.5, 10.5", 9110),
    _rfc(9000, "Overview of streams, flow control, connection migration"),
    _rfc(9114, "Sections 4, 6, 7", 9110, 9000),
    _rfc(8446, "Sections 2, 4, 4.2.10 early data and its replay caveat"),
    _rfc(9205, "Sections 3, 4.4, 4.6, 4.16", 9110),
    _rfc(9413, "Sections 2, 4, 5", 9110),
    _rfc(9457, "Sections 3, 4, 5", 9110, 8259),
    _rfc(6585, "429 Too Many Requests and 428 Precondition Required", 9110),
    _rfc(5789, "PATCH and its idempotency caveat", 9110),
    _rfc(7396, "JSON Merge Patch and the null caveat", 8259, 9110),
    _rfc(6902, "JSON Patch operations", 8259, 9110),
    _rfc(9651, "Structured Field types", 9110),
    _rfc(8594, "Sunset header", 9110),
    _rfc(9745, "Deprecation header, Section 4 Sunset ordering", 8594, 9651),
    _rfc(10008, "Section 2 QUERY semantics", 9110),
    _rfc(8725, "Sections 3.1 to 3.12", 9110),
    _rfc(9700, "Sections 2 and 4", 9110),
    _rfc(9449, "DPoP proofs", 9700),
    _rfc(9421, "HTTP message signatures", 9651),
    _rfc(9530, "Content-Digest", 9651),
    _rfc(9209, "Proxy-Status", 9651),
    CanonEntry("aip-121", "aip", "Resource-oriented design", "Guidance", ("rfc9110",)),
    CanonEntry("aip-155", "aip", "Request identification", "Guidance", ("aip-121",)),
    CanonEntry("aip-158", "aip", "Pagination", "Guidance", ("aip-121",)),
    CanonEntry("aip-180", "aip", "Backwards compatibility", "Guidance", ("aip-121",)),
    CanonEntry("aip-185", "aip", "API Versioning", "Guidance", ("aip-180",)),
    CanonEntry("aip-193", "aip", "Errors", "ErrorInfo", ("aip-121", "rfc9457")),
    CanonEntry("aip-194", "aip", "Automatic retry configuration", "Guidance", ("aip-155",)),
    CanonEntry("tail-at-scale", "paper", "The Tail at Scale", "Hedged requests", ()),
    CanonEntry("sre-overload", "paper", "Handling Overload", "Retry budgets", ("tail-at-scale",)),
    CanonEntry("zanzibar", "paper", "Zanzibar", "The new enemy problem", ()),
    CanonEntry("pep-3333", "pep", "WSGI v1.0.1", "Whole PEP", ()),
    CanonEntry("pep-3156", "pep", "asyncio", "Whole PEP", ("pep-3333",)),
    CanonEntry("asgi-3.0", "spec", "ASGI 3.0", "Main and HTTP specs", ("pep-3333", "pep-3156")),
    _src(
        "h11-framing",
        "h11 0.16.0 h11/_connection.py, _body_framing",
        "Section 6.3 as code",
        "rfc9112",
    ),
    _src(
        "h11-headers",
        "h11 0.16.0 h11/_headers.py, normalize_and_validate",
        "Content-Length and Transfer-Encoding checks",
        "h11-framing",
    ),
    _src(
        "h11-events",
        "h11 0.16.0 h11/_connection.py, Connection.next_event",
        "Event loop of the state machine",
        "h11-framing",
    ),
    _src(
        "starlette-router",
        "starlette 1.10.0 starlette/routing.py, Router.app",
        "Route matching",
        "asgi-3.0",
    ),
    _src(
        "starlette-stack",
        "starlette 1.10.0 starlette/applications.py, Starlette.build_middleware_stack",
        "Middleware order",
        "starlette-router",
    ),
    _src(
        "starlette-errors",
        "starlette 1.10.0 starlette/_exception_handler.py, wrap_app_handling_exceptions",
        "Exception handlers",
        "starlette-stack",
    ),
    _src(
        "uvicorn-h11",
        "uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, H11Protocol.handle_events",
        "Server side of ASGI over h11",
        "h11-events",
        "asgi-3.0",
    ),
    _src(
        "fastapi-handler",
        "fastapi 0.162.0 fastapi/routing.py, get_request_handler",
        "Request to response",
        "starlette-router",
    ),
    _src(
        "fastapi-deps",
        "fastapi 0.162.0 fastapi/dependencies/utils.py, solve_dependencies",
        "Dependency resolution",
        "fastapi-handler",
    ),
    _src(
        "httpx-asgi",
        "httpx 0.28.1 httpx/_transports/asgi.py, ASGITransport.handle_async_request",
        "In-process client",
        "asgi-3.0",
    ),
)


def canon_problems(entries: tuple[CanonEntry, ...] = CANON) -> tuple[str, ...]:
    """Everything wrong with a canon, as sorted strings; empty means it is internally sound."""
    problems: list[str] = []
    keys = [entry.key for entry in entries]
    for key in sorted({k for k in keys if keys.count(k) > 1}):
        problems.append(f"{key}: duplicate key")
    known = set(keys)
    for entry in entries:
        for dependency in entry.after:
            if dependency not in known:
                problems.append(f"{entry.key}: unknown prerequisite {dependency}")
        if entry.kind == "rfc":
            number = int(entry.key.removeprefix("rfc"))
            if number not in RFC_BY_NUMBER:
                problems.append(f"{entry.key}: RFC missing from the lineage table")
            elif newer := obsoleted_by(number):
                problems.append(f"{entry.key}: obsoleted by {', '.join(map(str, newer))}")
        if entry.kind == "source":
            try:
                verify_library_citation(entry.citation or "")
            except CitationError as exc:
                problems.append(f"{entry.key}: {exc.kind}: {exc}")
    return tuple(sorted(problems))


def reading_waves(entries: tuple[CanonEntry, ...] = CANON) -> tuple[tuple[str, ...], ...]:
    """Group entries into waves: every entry's prerequisites sit in an earlier wave.

    Keys inside a wave are sorted, so the plan is identical on every run.
    Raises ``graphlib.CycleError`` when the prerequisites loop.
    """
    sorter = graphlib.TopologicalSorter({e.key: set(e.after) for e in entries})
    sorter.prepare()
    waves: list[tuple[str, ...]] = []
    while sorter.is_active():
        ready = tuple(sorted(sorter.get_ready()))
        waves.append(ready)
        sorter.done(*ready)
    return tuple(waves)


# ---------------------------------------------------------------------------
# 4. Arithmetic the canon papers print
# ---------------------------------------------------------------------------


def slow_fraction(fanout: int, p_slow: float) -> float:
    """P(at least one of ``fanout`` independent calls is slow) = 1 - (1 - p)^n (Tail at Scale)."""
    if fanout < 1 or not 0.0 <= p_slow <= 1.0:
        raise ValueError("fanout must be >= 1 and p_slow within [0, 1]")
    if p_slow == 1.0:
        return 1.0
    return -math.expm1(fanout * math.log1p(-p_slow))


def retry_amplification(max_attempts: int, retry_ratio: float | None = None) -> float:
    """Worst-case load multiplier from retries.

    Without a client budget every request may be tried ``max_attempts`` times.
    With a per-client budget that allows retries to be at most ``retry_ratio`` of requests,
    the multiplier is bounded by ``1 + retry_ratio`` (SRE book, Handling Overload).
    """
    if max_attempts < 1:
        raise ValueError("max_attempts must be >= 1")
    if retry_ratio is None:
        return float(max_attempts)
    if retry_ratio < 0.0:
        raise ValueError("retry_ratio must be >= 0")
    return min(float(max_attempts), 1.0 + retry_ratio)
