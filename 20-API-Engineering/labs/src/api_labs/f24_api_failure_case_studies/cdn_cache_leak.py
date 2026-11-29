"""Case study: a CDN edge serves user A's authenticated profile to user B.

`Edge` is a shared cache in front of a Starlette origin.
`EdgeConfig` has one switch for each misconfiguration seen in the wild:

- ignore the origin's `private` and `no-store` and force a TTL ("cache everything"),
- skip the `Authorization` rule of RFC 9111 Section 3.5,
- forward `Authorization` or `Cookie` to the origin without putting it in the cache key
  (the CloudFront "origin request policy" shape for cookies and custom headers; CloudFront
  forwards `Authorization` only via a cache policy or with caching off), which also blinds
  `Vary` matching,
- key on nothing but method, host, path, and query.

Three more switches are the fixes: key on the credential, bypass credentialed requests
(the Varnish `builtin.vcl` shape), and honor the origin.
Scope: `GET` and `200` only, explicit freshness only, no revalidation, buffered bodies.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import TYPE_CHECKING

from starlette.applications import Starlette
from starlette.responses import JSONResponse
from starlette.routing import Route

if TYPE_CHECKING:
    from collections.abc import Callable, Mapping

    from starlette.requests import Request
    from starlette.types import ASGIApp, Message, Receive, Scope, Send

Directives = dict[str, str | None]

# RFC 9111 Section 3.5: response directives that let a shared cache reuse a response to a
# request that carried `Authorization`.
AUTHORIZATION_OVERRIDES = frozenset({"public", "s-maxage", "must-revalidate"})


@dataclass(slots=True)
class Clock:
    """Deterministic time source; `advance` moves it forward."""

    now: float = 0.0

    def __call__(self) -> float:
        return self.now

    def advance(self, seconds: float) -> None:
        self.now += seconds


def parse_cache_control(value: str) -> Directives:
    """Directive name -> argument, lowercase names, first occurrence wins."""
    directives: Directives = {}
    for member in value.split(","):
        name, sep, raw = member.strip().partition("=")
        if name:
            directives.setdefault(name.lower(), raw.strip().strip('"') if sep else None)
    return directives


def shared_lifetime(directives: Mapping[str, str | None]) -> int:
    """`s-maxage` overrides `max-age` for a shared cache (RFC 9111 Section 5.2.2.10)."""
    for name in ("s-maxage", "max-age"):
        argument = directives.get(name)
        if argument is not None and argument.isascii() and argument.isdigit():
            return min(int(argument), 2**31)
    return 0


def combined_headers(raw: list[tuple[bytes, bytes]]) -> dict[str, str]:
    """Lowercase names; repeated field lines combined with ", " (RFC 9110 Section 5.3)."""
    combined: dict[str, str] = {}
    for name, value in raw:
        key = name.decode("latin-1").lower()
        text = value.decode("latin-1").strip()
        combined[key] = f"{combined[key]}, {text}" if key in combined else text
    return combined


@dataclass(frozen=True, slots=True)
class EdgeConfig:
    """Edge cache rules; the defaults are an RFC 9111 compliant shared cache."""

    respect_origin: bool = True
    override_ttl: int = 0
    enforce_authorization_rule: bool = True
    hidden_headers: frozenset[str] = frozenset()
    key_headers: tuple[str, ...] = ()
    bypass_headers: frozenset[str] = frozenset()


# The incident shape: a rule deployed under attack that caches everything for 120 s.
CACHE_EVERYTHING = EdgeConfig(
    respect_origin=False, override_ttl=120, enforce_authorization_rule=False
)


@dataclass(frozen=True, slots=True)
class Stored:
    body: bytes
    status: int
    headers: tuple[tuple[bytes, bytes], ...]
    stored_at: float
    lifetime: int
    vary: tuple[str, ...]
    selecting: tuple[str | None, ...]

    def usable(self, now: float, view: Mapping[str, str]) -> bool:
        """Fresh, and every `Vary` field matches (RFC 9111 Section 4.1); `*` never matches."""
        if now - self.stored_at >= self.lifetime or "*" in self.vary:
            return False
        return all(view.get(n) == v for n, v in zip(self.vary, self.selecting, strict=True))


@dataclass(slots=True)
class Edge:
    """A shared cache keyed on host, path, and query, plus `EdgeConfig.key_headers`."""

    app: ASGIApp
    clock: Callable[[], float]
    config: EdgeConfig = field(default_factory=EdgeConfig)
    entries: dict[tuple[object, ...], list[Stored]] = field(default_factory=lambda: {})

    def purge_all(self) -> int:
        """Drop every stored response, as Valve did before reopening the store."""
        count = sum(len(stored) for stored in self.entries.values())
        self.entries.clear()
        return count

    def _refusal(self, status: int, view: Mapping[str, str], directives: Directives) -> str | None:
        cfg = self.config
        if status != 200:
            return "status"
        if directives.get("vary-star"):
            return "vary-star"
        if not cfg.respect_origin:
            return None if cfg.override_ttl > 0 else "no-freshness"
        for name in ("no-store", "private", "no-cache"):
            if name in directives:
                return name
        if (
            cfg.enforce_authorization_rule
            and "authorization" in view
            and not AUTHORIZATION_OVERRIDES & directives.keys()
        ):
            return "authorization"
        return None if shared_lifetime(directives) > 0 else "no-freshness"

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        cfg = self.config
        raw = combined_headers(scope["headers"])
        if scope["method"] != "GET" or cfg.bypass_headers & raw.keys():
            await self._forward_uncached(scope, receive, send, "bypass")
            return
        view = {n: v for n, v in raw.items() if n not in cfg.hidden_headers}
        key = (
            view.get("host", ""),
            scope["path"],
            scope["query_string"],
            tuple(view.get(n) for n in cfg.key_headers),
        )
        now = self.clock()
        candidates = self.entries.get(key, [])
        for entry in reversed(candidates):
            if entry.usable(now, view):
                headers = [*entry.headers, (b"cache-status", b"edge; hit")]
                await send(
                    {"type": "http.response.start", "status": entry.status, "headers": headers}
                )
                await send({"type": "http.response.body", "body": entry.body})
                return
        fwd = "vary-miss" if candidates else "uri-miss"
        start, body = await self._fetch(scope, receive)
        headers = list(start.get("headers", []))
        response = combined_headers(headers)
        directives = parse_cache_control(response.get("cache-control", ""))
        vary = tuple(f.strip().lower() for f in response.get("vary", "").split(",") if f.strip())
        if "*" in vary:
            directives["vary-star"] = None
        reason = self._refusal(start["status"], view, directives)
        if reason is None:
            lifetime = cfg.override_ttl if not cfg.respect_origin else shared_lifetime(directives)
            entry = Stored(
                body, start["status"], tuple(headers), now, lifetime, vary,
                tuple(view.get(n) for n in vary),
            )  # fmt: skip
            kept = [e for e in candidates if e.selecting != entry.selecting or e.vary != vary]
            self.entries[key] = [*kept, entry]
            status_line = f"edge; fwd={fwd}; stored"
        else:
            status_line = f"edge; fwd={fwd}; detail={reason}"
        headers.append((b"cache-status", status_line.encode()))
        await send({"type": "http.response.start", "status": start["status"], "headers": headers})
        await send({"type": "http.response.body", "body": body})

    async def _fetch(self, scope: Scope, receive: Receive) -> tuple[Message, bytes]:
        start: Message = {}
        chunks: list[bytes] = []

        async def capture(message: Message) -> None:
            nonlocal start
            if message["type"] == "http.response.start":
                start = message
            elif message["type"] == "http.response.body":
                chunks.append(message.get("body", b""))

        await self.app(scope, receive, capture)
        return start, b"".join(chunks)

    async def _forward_uncached(
        self, scope: Scope, receive: Receive, send: Send, reason: str
    ) -> None:
        start, body = await self._fetch(scope, receive)
        headers = [*start.get("headers", []), (b"cache-status", f"edge; fwd={reason}".encode())]
        await send({"type": "http.response.start", "status": start["status"], "headers": headers})
        await send({"type": "http.response.body", "body": body})


@dataclass(frozen=True, slots=True)
class Account:
    user: str
    email: str
    card_last4: str


# Synthetic data; the bearer values are obviously not real credentials.
TOKENS: dict[str, Account] = {
    "tok-alice-EXAMPLE": Account("alice", "alice@example.test", "1111"),
    "tok-bob-EXAMPLE": Account("bob", "bob@example.test", "2222"),
}
SESSIONS: dict[str, Account] = {
    "sid-alice": TOKENS["tok-alice-EXAMPLE"],
    "sid-bob": TOKENS["tok-bob-EXAMPLE"],
}


@dataclass(frozen=True, slots=True)
class OriginPolicy:
    cache_control: str
    vary: str | None = None


@dataclass(slots=True)
class Origin:
    """The API: `/v1/profile` is per-user PII, `/v1/catalog` is public."""

    policy: OriginPolicy
    calls: list[tuple[str, str]] = field(default_factory=lambda: [])

    def _account(self, request: Request) -> Account | None:
        scheme, _, token = request.headers.get("authorization", "").partition(" ")
        if scheme.lower() == "bearer" and token in TOKENS:
            return TOKENS[token]
        return SESSIONS.get(request.cookies.get("sid", ""))

    async def profile(self, request: Request) -> JSONResponse:
        account = self._account(request)
        if account is None:
            return JSONResponse({"error": "unauthorized"}, status_code=401)
        self.calls.append(("/v1/profile", account.user))
        headers = {"Cache-Control": self.policy.cache_control}
        if self.policy.vary is not None:
            headers["Vary"] = self.policy.vary
        body = {"user": account.user, "email": account.email, "card_last4": account.card_last4}
        return JSONResponse(body, headers=headers)

    async def catalog(self, request: Request) -> JSONResponse:
        self.calls.append(("/v1/catalog", "anonymous"))
        return JSONResponse({"items": ["a", "b"]}, headers={"Cache-Control": "public, max-age=300"})

    def app(self) -> Starlette:
        return Starlette(
            routes=[Route("/v1/profile", self.profile), Route("/v1/catalog", self.catalog)]
        )
