"""Executable glossary: probes that turn checkable glossary entries into observed facts.

Each probe is deterministic, in-process, and uses no network.
A probe returns the facts the glossary states about one term, so a test can fail
if the pinned library or the reference algorithm stops behaving as written.
"""

from __future__ import annotations

import base64
import inspect
import json
from collections.abc import Awaitable, Callable, Mapping
from dataclasses import dataclass
from datetime import UTC, datetime
from email.utils import format_datetime
from typing import TYPE_CHECKING

import anyio
import h11
import httpx
import jwt
from fastapi import FastAPI
from pydantic import BaseModel, ConfigDict, ValidationError
from sqlalchemy import ForeignKey, select
from sqlalchemy.exc import MissingGreenlet, StatementError
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, relationship, selectinload
from sqlalchemy.pool import QueuePool
from starlette.applications import Starlette
from starlette.middleware import Middleware
from starlette.middleware.cors import CORSMiddleware
from starlette.responses import PlainTextResponse
from starlette.routing import Route

if TYPE_CHECKING:
    from starlette.requests import Request
    from starlette.types import ASGIApp, Message, Receive, Scope, Send

Facts = Mapping[str, object]

# --- RFC 9110 Section 8.8.3.2: entity-tag comparison -------------------------------------------


def etag_match(left: str, right: str, *, strong: bool) -> bool:
    """Compare two entity-tags with the strong or weak comparison function.

    Strong: both must be non-weak and the opaque-tags equal.
    Weak: the opaque-tags equal, whether or not either is weak.
    """

    def split(tag: str) -> tuple[bool, str]:
        weak = tag.startswith("W/")
        return weak, tag[2:] if weak else tag

    left_weak, left_opaque = split(left)
    right_weak, right_opaque = split(right)
    if strong and (left_weak or right_weak):
        return False
    return left_opaque == right_opaque


# --- RFC 9110 Section 5.6.7: IMF-fixdate -------------------------------------------------------


def http_date(moment: datetime) -> str:
    """Format an aware datetime as the preferred HTTP-date (IMF-fixdate)."""
    if moment.tzinfo is None:
        raise ValueError("HTTP-date needs an aware datetime")
    return format_datetime(moment.astimezone(UTC), usegmt=True)


# --- Rate limiting: token bucket and GCRA are the same limiter ----------------------------------


@dataclass
class TokenBucket:
    """Integer-nanosecond token bucket that starts full; one request costs `interval_ns`."""

    interval_ns: int
    burst: int
    credit_ns: int = -1
    last_ns: int = 0

    def __post_init__(self) -> None:
        if self.credit_ns < 0:
            self.credit_ns = self.interval_ns * self.burst

    def allow(self, now_ns: int) -> bool:
        cap = self.interval_ns * self.burst
        self.credit_ns = min(cap, self.credit_ns + (now_ns - self.last_ns))
        self.last_ns = now_ns
        if self.credit_ns >= self.interval_ns:
            self.credit_ns -= self.interval_ns
            return True
        return False


@dataclass
class Gcra:
    """Generic cell rate algorithm in virtual-scheduling form: one stored value, the TAT."""

    interval_ns: int
    burst: int
    tat_ns: int = 0

    def allow(self, now_ns: int) -> bool:
        tolerance = (self.burst - 1) * self.interval_ns
        if self.tat_ns - now_ns > tolerance:
            return False
        self.tat_ns = max(self.tat_ns, now_ns) + self.interval_ns
        return True

    def retry_after_ns(self, now_ns: int) -> int:
        """Nanoseconds until the next request would be admitted (0 if admitted now)."""
        tolerance = (self.burst - 1) * self.interval_ns
        return max(0, self.tat_ns - now_ns - tolerance)


# --- Probes -------------------------------------------------------------------------------------


def probe_framing_precedence() -> Facts:
    """Request smuggling term: h11 lets `Transfer-Encoding: chunked` beat `Content-Length`."""
    smuggled = b"GET /smuggled HTTP/1.1\r\nHost: x\r\n\r\n"
    raw = (
        b"POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 5\r\nTransfer-Encoding: chunked\r\n\r\n"
        b"3\r\nabc\r\n0\r\n\r\n" + smuggled
    )
    conn = h11.Connection(h11.SERVER)
    conn.receive_data(raw)
    request = conn.next_event()
    body = b""
    event = conn.next_event()
    while isinstance(event, h11.Data):
        body += bytes(event.data)
        event = conn.next_event()
    leftover, _ = conn.trailing_data
    if not isinstance(request, h11.Request):
        raise TypeError(f"expected a Request event, got {type(request).__name__}")
    return {
        "headers_kept": sorted(name for name, _ in request.headers),
        "body": body,
        "ended_by": type(event).__name__,
        "leftover_is_next_request": leftover == smuggled,
    }


class _Strict(BaseModel):
    n: int


class _Forbid(BaseModel):
    model_config = ConfigDict(extra="forbid")
    n: int


def probe_pydantic_modes() -> Facts:
    """Lax versus strict mode, and the `extra` policy."""
    lax = _Strict.model_validate({"n": "1"})
    try:
        _Strict.model_validate({"n": "1"}, strict=True)
        strict_error = None
    except ValidationError as exc:
        strict_error = exc.errors()[0]["type"]
    ignored = _Strict.model_validate({"n": 1, "x": 2})
    try:
        _Forbid.model_validate({"n": 1, "x": 2})
        forbid_error = None
    except ValidationError as exc:
        forbid_error = (exc.errors()[0]["type"], exc.errors()[0]["loc"])
    return {
        "lax_coerces_str_to_int": lax.n == 1,
        "strict_error": strict_error,
        "default_extra_ignores": not hasattr(ignored, "x"),
        "forbid_error": forbid_error,
    }


async def _plain_ok(request: Request) -> PlainTextResponse:
    return PlainTextResponse("ok")


def _client(app: ASGIApp) -> httpx.AsyncClient:
    return httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test")


async def probe_starlette_routing() -> Facts:
    """`GET` implies `HEAD`, 405 carries `Allow`, and a missing slash is a 307 redirect."""
    app = Starlette(routes=[Route("/a", _plain_ok, methods=["GET"])])
    async with _client(app) as client:
        head = await client.head("/a")
        post = await client.post("/a")
        slash = await client.get("/a/")
    return {
        "head_status": head.status_code,
        "post_status": post.status_code,
        "allow": sorted(x.strip() for x in post.headers["allow"].split(",")),
        "slash_status": slash.status_code,
        "slash_location": slash.headers["location"],
    }


async def probe_fastapi_validation() -> Facts:
    """A failed parameter validation is a 422 whose `detail` items carry `type` and `loc`."""
    app = FastAPI()

    @app.get("/i/{n}")
    def read(n: int) -> dict[str, int]:
        return {"n": n}

    async with _client(app) as client:
        bad = await client.get("/i/x")
        good = await client.get("/i/7")
    detail = bad.json()["detail"][0]
    return {
        "bad_status": bad.status_code,
        "type": detail["type"],
        "loc": detail["loc"],
        "good": good.json(),
    }


async def probe_cors_preflight() -> Facts:
    """A preflight is an `OPTIONS` with `Origin` and `Access-Control-Request-Method`."""
    app = Starlette(
        routes=[Route("/a", _plain_ok)],
        middleware=[
            Middleware(
                CORSMiddleware,
                allow_origins=["https://app.example"],
                allow_methods=["GET", "PUT"],
                allow_headers=["x-token"],
                max_age=600,
            )
        ],
    )
    async with _client(app) as client:
        allowed = await client.options(
            "/a",
            headers={
                "Origin": "https://app.example",
                "Access-Control-Request-Method": "PUT",
                "Access-Control-Request-Headers": "x-token",
            },
        )
        denied = await client.options(
            "/a",
            headers={"Origin": "https://evil.example", "Access-Control-Request-Method": "PUT"},
        )
        plain = await client.options("/a")
    return {
        "allowed_status": allowed.status_code,
        "allowed_origin": allowed.headers["access-control-allow-origin"],
        "max_age": allowed.headers["access-control-max-age"],
        "denied_status": denied.status_code,
        "denied_has_allow_origin": "access-control-allow-origin" in denied.headers,
        "denied_text": denied.text,
        "plain_options_is_not_preflight": plain.status_code == 405,
    }


def _b64url(data: Mapping[str, object]) -> str:
    raw = json.dumps(data, separators=(",", ":")).encode()
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def probe_jwt_alg_none() -> Facts:
    """`alg: none` is refused when the verifier pins an allow-list of algorithms."""
    token = _b64url({"alg": "none", "typ": "JWT"}) + "." + _b64url({"sub": "1"}) + "."
    key = "k" * 32
    try:
        jwt.decode(token, key, algorithms=["HS256"])
        pinned = "accepted"
    except jwt.InvalidAlgorithmError:
        pinned = "InvalidAlgorithmError"
    unverified = jwt.decode(token, options={"verify_signature": False})
    return {"pinned": pinned, "unverified_claims": unverified}


class _Base(DeclarativeBase):
    pass


class _Parent(_Base):
    __tablename__ = "parent"
    id: Mapped[int] = mapped_column(primary_key=True)
    kids: Mapped[list[_Kid]] = relationship(back_populates="parent")


class _Kid(_Base):
    __tablename__ = "kid"
    id: Mapped[int] = mapped_column(primary_key=True)
    parent_id: Mapped[int] = mapped_column(ForeignKey("parent.id"))
    parent: Mapped[_Parent] = relationship(back_populates="kids")


async def probe_async_lazy_load() -> Facts:
    """Implicit lazy loading in async code fails with `MissingGreenlet`; `selectinload` fixes it."""
    engine = create_async_engine("sqlite+aiosqlite://")
    try:
        async with engine.begin() as conn:
            await conn.run_sync(_Base.metadata.create_all)
        maker = async_sessionmaker(engine, expire_on_commit=False)
        async with maker() as session:
            session.add(_Parent(id=1, kids=[_Kid(id=1), _Kid(id=2)]))
            await session.commit()
        lazy_error: str | None = None
        async with maker() as session:
            parent = (await session.execute(select(_Parent))).scalar_one()
            try:
                _ = parent.kids
            except StatementError as exc:
                if isinstance(exc.orig, MissingGreenlet):
                    lazy_error = type(exc.orig).__name__
        async with maker() as session:
            eager = (
                await session.execute(select(_Parent).options(selectinload(_Parent.kids)))
            ).scalar_one()
            eager_count = len(eager.kids)
    finally:
        await engine.dispose()
    return {"lazy_error": lazy_error, "selectinload_count": eager_count}


async def probe_asgi_scope() -> Facts:
    """`ASGITransport` delivers an `http` scope with ASGI 3.0 and never runs lifespan."""
    scope_types: list[str] = []
    captured: dict[str, object] = {}

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        scope_types.append(scope["type"])
        if scope["type"] != "http":
            return
        captured.update(
            asgi=dict(scope["asgi"]),
            method=scope["method"],
            path=scope["path"],
            raw_path=scope["raw_path"],
            query_string=scope["query_string"],
            root_path=scope["root_path"],
        )
        start: Message = {"type": "http.response.start", "status": 204, "headers": []}
        await send(start)
        await send({"type": "http.response.body"})

    async with _client(app) as client:
        response = await client.get("/x?a=1")
    return {
        "status": response.status_code,
        "scope_types": scope_types,
        "lifespan_ran": "lifespan" in scope_types,
        **captured,
    }


async def probe_default_limits() -> Facts:
    """Numbers the glossary quotes: AnyIO's default thread limiter and SQLAlchemy pool defaults."""
    params = inspect.signature(QueuePool.__init__).parameters
    return {
        "anyio_default_threads": anyio.to_thread.current_default_thread_limiter().total_tokens,
        "pool_size": params["pool_size"].default,
        "max_overflow": params["max_overflow"].default,
        "pool_timeout": params["timeout"].default,
    }


@dataclass(frozen=True)
class Probe:
    """One glossary term, the source that defines it, and the code that checks it."""

    term: str
    source: str
    run: Callable[[], Awaitable[Facts]]


def _sync(fn: Callable[[], Facts]) -> Callable[[], Awaitable[Facts]]:
    async def run() -> Facts:
        return fn()

    return run


PROBES: tuple[Probe, ...] = (
    Probe("request smuggling", "RFC 9112 Section 6.3", _sync(probe_framing_precedence)),
    Probe("strict mode", "pydantic 2.14.3 ConfigDict", _sync(probe_pydantic_modes)),
    Probe("safe method", "starlette 1.10.0 routing.py, Route", probe_starlette_routing),
    Probe("unprocessable content", "RFC 9110 Section 15.5.21", probe_fastapi_validation),
    Probe("preflight", "starlette 1.10.0 cors.py, preflight_response", probe_cors_preflight),
    Probe("alg none", "RFC 8725 Section 3.1", _sync(probe_jwt_alg_none)),
    Probe("MissingGreenlet", "sqlalchemy 2.1.8 exc.py, MissingGreenlet", probe_async_lazy_load),
    Probe("scope", "ASGI 3.0 specification, HTTP connection scope", probe_asgi_scope),
    Probe("default limits", "anyio 4.16.0 and sqlalchemy 2.1.8 QueuePool", probe_default_limits),
)


async def run_probe(term: str) -> Facts:
    """Run the probe registered for `term`; raise `KeyError` for an unknown term."""
    for probe in PROBES:
        if probe.term == term:
            return await probe.run()
    raise KeyError(term)
