"""An edge gateway limited to request-local concerns, plus a hook showing why it must stay so.

The gateway is a pure ASGI app. In order it: rate-limits by client address (before any
cryptography), normalizes and routes the path, authenticates a JWT access token, rate-limits by
verified subject, then forwards to an in-process upstream with a sanitized header set and a signed
identity assertion. Everything is deterministic and in-process: no sockets, an injectable clock.

What it deliberately does not do is decide anything that needs domain data. `Route.body_hook`
exists only to demonstrate the anti-pattern: a gateway that knows a service's request schema must
be released in lockstep with that service.
"""

from __future__ import annotations

import asyncio
import hashlib
import hmac
import ipaddress
import json
import math
import re
import secrets
import time
from collections import Counter, OrderedDict
from collections.abc import Awaitable, Callable, Iterable, Mapping, MutableMapping, Sequence
from dataclasses import dataclass
from typing import TYPE_CHECKING, cast

import jwt

if TYPE_CHECKING:
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

Scope = MutableMapping[str, object]
Message = MutableMapping[str, object]
Receive = Callable[[], Awaitable[Message]]
Send = Callable[[Message], Awaitable[None]]
Headers = tuple[tuple[str, str], ...]
IPNetwork = ipaddress.IPv4Network | ipaddress.IPv6Network

SAFE_METHODS = frozenset({"GET", "HEAD", "OPTIONS"})
# RFC 9110 Section 7.6.1: removable whether or not a Connection header names them.
HOP_BY_HOP = frozenset(
    {"connection", "proxy-connection", "keep-alive", "te", "transfer-encoding", "upgrade"}
)
# Namespaces only the gateway may write. Stripped from every inbound request, then re-injected.
RESERVED_PREFIXES = ("x-auth-", "x-internal-")
# Headers the gateway derives itself; a client-supplied copy is never forwarded.
GATEWAY_OWNED = frozenset(
    {
        "x-forwarded-for",
        "x-forwarded-proto",
        "x-forwarded-host",
        "x-forwarded-port",
        "x-forwarded-prefix",
        "x-real-ip",
        "forwarded",
        "x-request-id",
    }
)
RESPONSE_LEAKS = frozenset({"server", "x-powered-by", "content-length"})
ASSERTION_HEADER = "x-internal-assertion"
_HEADER_SAFE = re.compile(r"[\x21-\x7e]{1,128}")
_ESCAPED_SLASH = re.compile(r"%(?:2f|5c)", re.IGNORECASE)
_ESCAPED_DOT = re.compile(r"%2e", re.IGNORECASE)


class PathError(ValueError):
    """The request path cannot be safely routed."""


class AuthError(Exception):
    """A request failed authentication or scope checks.

    `reason` is for the gateway's own counters and logs; the client only sees `error`.
    """

    def __init__(
        self, status: int, error: str | None, reason: str, *, scope: str | None = None
    ) -> None:
        super().__init__(reason)
        self.status = status
        self.error = error
        self.reason = reason
        self.scope = scope


class HookRejected(Exception):
    """A route's body hook refused the request."""


def get_all(headers: Iterable[tuple[str, str]], name: str) -> list[str]:
    """Every value of a header; names in `headers` are already lower case."""
    return [value for key, value in headers if key == name]


def get_header(headers: Iterable[tuple[str, str]], name: str) -> str | None:
    values = get_all(headers, name)
    return values[0] if values else None


@dataclass(frozen=True, slots=True)
class UpstreamRequest:
    method: str
    path: str
    query: str
    headers: Headers
    body: bytes


@dataclass(frozen=True, slots=True)
class UpstreamResponse:
    status: int
    headers: Headers = ()
    body: bytes = b""


Upstream = Callable[[UpstreamRequest], Awaitable[UpstreamResponse]]
RequestHook = Callable[[bytes], bytes]


@dataclass(frozen=True, slots=True)
class Route:
    """One entry of the routing table. `prefix` matches whole path segments only."""

    prefix: str
    upstream: str
    methods: frozenset[str] = SAFE_METHODS
    public: bool = False
    scope: str | None = None
    rewrite_prefix: str | None = None
    timeout_s: float = 5.0
    body_hook: RequestHook | None = None

    def __post_init__(self) -> None:
        if not self.prefix.startswith("/") or self.prefix.endswith("/"):
            raise ValueError(f"prefix must start with / and not end with /: {self.prefix!r}")
        if self.public and self.scope is not None:
            raise ValueError("a public route cannot require a scope")


def normalize_path(raw: str) -> str:
    """Resolve the path the way the upstream will, or refuse it.

    Rejects escaped slashes and NUL, decodes escaped dots, drops `.` segments, applies `..`
    (never above the root, as in RFC 3986 Section 5.2.4), and merges empty segments.
    """
    if not raw.startswith("/") or not raw.isascii():
        raise PathError("path must be ASCII origin-form")
    if _ESCAPED_SLASH.search(raw) or "\\" in raw or "\x00" in raw or "%00" in raw:
        raise PathError("escaped slash, backslash, or NUL in path")
    segments: list[str] = []
    for segment in _ESCAPED_DOT.sub(".", raw).split("/")[1:]:
        if segment in ("", "."):
            continue
        if segment == "..":
            if segments:
                segments.pop()
            continue
        segments.append(segment)
    trailing = "/" if raw.endswith("/") and segments else ""
    return "/" + "/".join(segments) + trailing


def match_route(routes: Sequence[Route], path: str) -> Route | None:
    """Longest prefix that ends on a segment boundary: `/v1/orders` does not match `/v1/ordersx`."""
    best: Route | None = None
    for route in routes:
        on_boundary = path == route.prefix or path.startswith(route.prefix + "/")
        if on_boundary and (best is None or len(route.prefix) > len(best.prefix)):
            best = route
    return best


class TokenBucket:
    """Classic token bucket with an explicit clock argument, so tests control time."""

    __slots__ = ("_stamp", "_tokens", "burst", "rate")

    def __init__(self, rate: float, burst: float, now: float) -> None:
        self.rate = rate
        self.burst = burst
        self._tokens = burst
        self._stamp = now

    def take(self, now: float, cost: float = 1.0) -> float:
        """Return 0.0 when `cost` tokens were taken, else the seconds until they exist."""
        elapsed = max(0.0, now - self._stamp)
        self._tokens = min(self.burst, self._tokens + elapsed * self.rate)
        self._stamp = now
        if self._tokens >= cost:
            self._tokens -= cost
            return 0.0
        return (cost - self._tokens) / self.rate


class KeyedLimiter:
    """One token bucket per key, with LRU eviction so the key table cannot grow without bound."""

    def __init__(
        self, rate: float, burst: float, clock: Callable[[], float], max_keys: int
    ) -> None:
        self._rate = rate
        self._burst = burst
        self._clock = clock
        self._max_keys = max_keys
        self._buckets: OrderedDict[str, TokenBucket] = OrderedDict()

    def __len__(self) -> int:
        return len(self._buckets)

    def check(self, key: str) -> float:
        now = self._clock()
        bucket = self._buckets.get(key)
        if bucket is None:
            bucket = TokenBucket(self._rate, self._burst, now)
            self._buckets[key] = bucket
            if len(self._buckets) > self._max_keys:
                self._buckets.popitem(last=False)
        else:
            self._buckets.move_to_end(key)
        return bucket.take(now)


@dataclass(frozen=True, slots=True)
class Claims:
    subject: str
    scopes: frozenset[str]
    tenant: str | None


class JwtVerifier:
    """Verifies RFC 9068 access tokens: pinned `alg`, `typ`, key by `kid`, `iss`, `aud`, `exp`."""

    def __init__(
        self,
        *,
        issuer: str,
        audience: str,
        keys: Mapping[str, Ed25519PublicKey],
        leeway_s: int = 0,
        algorithms: Sequence[str] = ("EdDSA",),
    ) -> None:
        self._issuer = issuer
        self._audience = audience
        self._keys = dict(keys)
        self._leeway_s = leeway_s
        self._algorithms = list(algorithms)
        self.verifications = 0

    def verify(self, token: str) -> Claims:
        self.verifications += 1
        try:
            header = jwt.get_unverified_header(token)
            typ = header.get("typ")
            if not isinstance(typ, str) or typ.lower() not in {"at+jwt", "application/at+jwt"}:
                raise AuthError(401, "invalid_token", "TypeMismatch")
            kid = header.get("kid")
            key = self._keys.get(kid) if isinstance(kid, str) else None
            if key is None:
                raise AuthError(401, "invalid_token", "UnknownKid")
            payload = jwt.decode(
                token,
                key,
                algorithms=self._algorithms,
                audience=self._audience,
                issuer=self._issuer,
                leeway=self._leeway_s,
                options={"require": ["exp", "iss", "aud", "sub"]},
            )
        except jwt.PyJWTError as exc:
            raise AuthError(401, "invalid_token", type(exc).__name__) from exc
        scope_claim = payload.get("scope", "")
        tenant = payload.get("tenant")
        if not isinstance(scope_claim, str) or not (tenant is None or isinstance(tenant, str)):
            raise AuthError(401, "invalid_token", "BadClaimType")
        scopes = frozenset(scope_claim.split())
        subject = cast("str", payload["sub"])
        if not all(_HEADER_SAFE.fullmatch(part) for part in (subject, *scopes, tenant or "x")):
            raise AuthError(401, "invalid_token", "UnsafeClaim")
        return Claims(subject=subject, scopes=scopes, tenant=tenant)


@dataclass(frozen=True, slots=True)
class Identity:
    subject: str
    scopes: frozenset[str]
    tenant: str | None


def _assertion_mac(
    key: bytes, service: str, subject: str, scopes: str, tenant: str, issued_at: int
) -> str:
    # JSON gives an unambiguous encoding: no delimiter can be smuggled inside a claim value.
    message = json.dumps(["v1", service, subject, scopes, tenant, issued_at], separators=(",", ":"))
    return hmac.new(key, message.encode(), hashlib.sha256).hexdigest()


def make_assertion(key: bytes, service: str, identity: Identity, now: float) -> str:
    issued_at = int(now)
    scopes = " ".join(sorted(identity.scopes))
    mac = _assertion_mac(key, service, identity.subject, scopes, identity.tenant or "", issued_at)
    return f"v1.{issued_at}.{mac}"


def verify_assertion(
    headers: Headers, *, key: bytes, service: str, now: float, ttl_s: int = 30, skew_s: int = 2
) -> Identity | None:
    """Check the gateway's signed identity headers; None means "not from the gateway"."""
    values = get_all(headers, ASSERTION_HEADER)
    subjects = get_all(headers, "x-auth-subject")
    scope_values = get_all(headers, "x-auth-scopes")
    tenants = get_all(headers, "x-auth-tenant")
    if len(values) != 1 or len(subjects) != 1 or len(scope_values) != 1 or len(tenants) > 1:
        return None
    parts = values[0].split(".")
    if len(parts) != 3 or parts[0] != "v1" or not parts[1].isascii() or not parts[1].isdigit():
        return None
    issued_at = int(parts[1])
    if not -skew_s <= now - issued_at <= ttl_s:
        return None
    tenant = tenants[0] if tenants else ""
    expected = _assertion_mac(key, service, subjects[0], scope_values[0], tenant, issued_at)
    if not hmac.compare_digest(expected, parts[2]):
        return None
    return Identity(subjects[0], frozenset(scope_values[0].split()), tenant or None)


IdentityUpstream = Callable[[UpstreamRequest, Identity], Awaitable[UpstreamResponse]]


def authenticate_gateway_calls(
    inner: IdentityUpstream,
    *,
    key: bytes,
    service: str,
    clock: Callable[[], float] = time.time,
    ttl_s: int = 30,
) -> Upstream:
    """Service-side guard: network position is not authentication, so require the assertion."""

    async def guarded(request: UpstreamRequest) -> UpstreamResponse:
        identity = verify_assertion(
            request.headers, key=key, service=service, now=clock(), ttl_s=ttl_s
        )
        if identity is None:
            return UpstreamResponse(401, body=b"missing or invalid gateway assertion")
        return await inner(request, identity)

    return guarded


def reject_early_data_writes(inner: Upstream) -> Upstream:
    """RFC 8470 Section 5.1: any `Early-Data` header marks a replayable request; refuse writes."""

    async def guarded(request: UpstreamRequest) -> UpstreamResponse:
        if get_all(request.headers, "early-data") and request.method not in SAFE_METHODS:
            return UpstreamResponse(425, body=b"too early")
        return await inner(request)

    return guarded


def resolve_client_ip(
    peer: str | None, xff_values: Sequence[str], trusted: Sequence[IPNetwork]
) -> str:
    """The client address, trusting X-Forwarded-For only when the TCP peer is a trusted proxy.

    Walks the list from the right and returns the first entry that is not a trusted proxy, so a
    spoofed left-most entry is never chosen. Anything unparsable falls back to the peer.
    """
    if peer is None:
        return "unknown"
    try:
        peer_ip = ipaddress.ip_address(peer)
    except ValueError:
        return "unknown"
    if not any(peer_ip in net for net in trusted):
        return str(peer_ip)
    hops = [hop.strip() for value in xff_values for hop in value.split(",") if hop.strip()]
    try:
        addresses = [ipaddress.ip_address(hop) for hop in hops]
    except ValueError:
        return str(peer_ip)
    for address in reversed(addresses):
        if not any(address in net for net in trusted):
            return str(address)
    return str(addresses[0]) if addresses else str(peer_ip)


@dataclass(frozen=True, slots=True)
class GatewayConfig:
    internal_key: bytes
    gateway_name: str = "edge-gw"
    trusted_proxies: tuple[str, ...] = ()
    forward_token: bool = False
    normalize_paths: bool = True
    trust_inbound_request_id: bool = False
    max_body_bytes: int = 1_048_576
    ip_rate: float = 50.0
    ip_burst: float = 100.0
    subject_rate: float = 10.0
    subject_burst: float = 20.0
    max_limiter_keys: int = 10_000


def hooked_upstreams(routes: Iterable[Route]) -> frozenset[str]:
    """Upstreams whose releases are coupled to the gateway because it runs their logic."""
    return frozenset(route.upstream for route in routes if route.body_hook is not None)


class EdgeGateway:
    """Pure ASGI gateway. `stats` counts each decision so tests can prove which branch ran."""

    def __init__(
        self,
        routes: Sequence[Route],
        upstreams: Mapping[str, Upstream],
        verifier: JwtVerifier,
        config: GatewayConfig,
        *,
        clock: Callable[[], float] = time.time,
        request_ids: Callable[[], str] | None = None,
    ) -> None:
        prefixes = [route.prefix for route in routes]
        if len(set(prefixes)) != len(prefixes):
            raise ValueError("duplicate route prefix")
        missing = {route.upstream for route in routes} - set(upstreams)
        if missing:
            raise ValueError(f"routes reference unknown upstreams: {sorted(missing)}")
        if not config.internal_key:
            raise ValueError("internal_key must not be empty")
        self._routes = tuple(routes)
        self._upstreams = dict(upstreams)
        self._verifier = verifier
        self._config = config
        self._clock = clock
        self._request_ids = request_ids or (lambda: secrets.token_hex(8))
        self._trusted = [ipaddress.ip_network(cidr) for cidr in config.trusted_proxies]
        self._ip_limiter = KeyedLimiter(
            config.ip_rate, config.ip_burst, clock, config.max_limiter_keys
        )
        self._subject_limiter = KeyedLimiter(
            config.subject_rate, config.subject_burst, clock, config.max_limiter_keys
        )
        self.stats: Counter[str] = Counter()

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            raise RuntimeError(f"unsupported scope type {scope['type']!r}")
        headers = tuple(
            (bytes(name).decode("latin-1").lower(), bytes(value).decode("latin-1"))
            for name, value in cast("Iterable[tuple[bytes, bytes]]", scope["headers"])
        )
        inbound_id = get_header(headers, "x-request-id")
        request_id = (
            inbound_id
            if self._config.trust_inbound_request_id
            and inbound_id
            and _HEADER_SAFE.fullmatch(inbound_id)
            else self._request_ids()
        )
        reply = await self._handle(scope, receive, headers, request_id)
        if reply is None:
            return
        version = str(scope.get("http_version", "1.1"))
        await send(
            {
                "type": "http.response.start",
                "status": reply.status,
                "headers": self._response_headers(reply, request_id, version),
            }
        )
        await send({"type": "http.response.body", "body": reply.body})

    def _problem(
        self, status: int, title: str, detail: str, extra: Headers = ()
    ) -> UpstreamResponse:
        body = json.dumps(
            {"type": "about:blank", "title": title, "status": status, "detail": detail}
        ).encode()
        return UpstreamResponse(
            status, (("content-type", "application/problem+json"), *extra), body
        )

    def _auth_problem(self, exc: AuthError) -> UpstreamResponse:
        challenge = 'Bearer realm="edge"'
        if exc.error:
            challenge += f', error="{exc.error}"'
        if exc.scope:
            challenge += f', scope="{exc.scope}"'
        titles = {400: "Bad Request", 401: "Unauthorized", 403: "Forbidden"}
        return self._problem(
            exc.status,
            titles[exc.status],
            exc.error or "authentication required",
            (("www-authenticate", challenge),),
        )

    def _limited(self, which: str, wait: float) -> UpstreamResponse:
        self.stats[f"rate_limited_{which}"] += 1
        retry_after = str(max(1, math.ceil(wait)))
        return self._problem(
            429, "Too Many Requests", f"limit exceeded for {which}", (("retry-after", retry_after),)
        )

    def _authenticate(self, headers: Headers, route: Route) -> Claims:
        values = get_all(headers, "authorization")
        if not values:
            raise AuthError(401, None, "MissingCredentials")
        if len(values) > 1:
            raise AuthError(400, "invalid_request", "MultipleAuthorization")
        scheme, _, token = values[0].partition(" ")
        if scheme.lower() != "bearer" or not token.strip():
            raise AuthError(401, None, "UnsupportedScheme")
        claims = self._verifier.verify(token.strip())
        if route.scope is not None and route.scope not in claims.scopes:
            raise AuthError(403, "insufficient_scope", "MissingScope", scope=route.scope)
        return claims

    async def _read_body(self, receive: Receive) -> bytes | None:
        """The whole body, or None if the client left. Raises `_TooLarge` over the cap."""
        chunks: list[bytes] = []
        size = 0
        while True:
            message = await receive()
            if message["type"] == "http.disconnect":
                return None
            chunk = cast("bytes", message.get("body", b""))
            size += len(chunk)
            if size > self._config.max_body_bytes:
                raise _TooLarge
            chunks.append(chunk)
            if not message.get("more_body", False):
                return b"".join(chunks)

    async def _handle(
        self, scope: Scope, receive: Receive, headers: Headers, request_id: str
    ) -> UpstreamResponse | None:
        cfg = self._config
        client = cast("tuple[str, int] | None", scope.get("client"))
        peer = client[0] if client else None
        client_ip = resolve_client_ip(peer, get_all(headers, "x-forwarded-for"), self._trusted)
        wait = self._ip_limiter.check(client_ip)
        if wait > 0:
            return self._limited("ip", wait)

        raw = cast("bytes | None", scope.get("raw_path"))
        raw_path = raw.decode("latin-1") if raw is not None else cast("str", scope["path"])
        try:
            path = normalize_path(raw_path) if cfg.normalize_paths else raw_path
        except PathError:
            self.stats["path_rejected"] += 1
            return self._problem(400, "Bad Request", "path rejected")
        route = match_route(self._routes, path)
        if route is None:
            self.stats["route_miss"] += 1
            return self._problem(404, "Not Found", "no route")
        method = cast("str", scope["method"])
        if method not in route.methods:
            self.stats["method_not_allowed"] += 1
            allow = ", ".join(sorted(route.methods))
            return self._problem(405, "Method Not Allowed", method, (("allow", allow),))

        claims: Claims | None = None
        if not route.public:
            try:
                claims = self._authenticate(headers, route)
            except AuthError as exc:
                self.stats[f"auth:{exc.reason}"] += 1
                return self._auth_problem(exc)
            wait = self._subject_limiter.check(claims.subject)
            if wait > 0:
                return self._limited("subject", wait)

        declared = get_header(headers, "content-length")
        if (
            declared
            and declared.isascii()
            and declared.isdigit()
            and int(declared) > cfg.max_body_bytes
        ):
            self.stats["body_too_large"] += 1
            return self._problem(413, "Content Too Large", "declared length over limit")
        try:
            body = await self._read_body(receive)
        except _TooLarge:
            self.stats["body_too_large"] += 1
            return self._problem(413, "Content Too Large", "body over limit")
        if body is None:
            self.stats["client_disconnected"] += 1
            return None
        if route.body_hook is not None:
            try:
                body = route.body_hook(body)
            except HookRejected as exc:
                self.stats["hook_rejected"] += 1
                return self._problem(422, "Unprocessable Content", str(exc))

        upstream_path = path
        if route.rewrite_prefix is not None:
            upstream_path = route.rewrite_prefix + path[len(route.prefix) :]
        request = UpstreamRequest(
            method=method,
            path=upstream_path,
            query=bytes(cast("bytes", scope.get("query_string", b""))).decode("latin-1"),
            headers=self._upstream_headers(
                scope, headers, route, claims, peer, client_ip, request_id
            ),
            body=body,
        )
        try:
            async with asyncio.timeout(route.timeout_s):
                response = await self._upstreams[route.upstream](request)
        except TimeoutError:
            self.stats["upstream_timeout"] += 1
            return self._problem(504, "Gateway Timeout", "upstream timed out")
        except Exception:
            self.stats["upstream_error"] += 1
            return self._problem(502, "Bad Gateway", "upstream failed")
        if not 200 <= response.status <= 599:
            self.stats["upstream_invalid"] += 1
            return self._problem(502, "Bad Gateway", "upstream sent an invalid status")
        self.stats["forwarded"] += 1
        return response

    def _upstream_headers(
        self,
        scope: Scope,
        headers: Headers,
        route: Route,
        claims: Claims | None,
        peer: str | None,
        client_ip: str,
        request_id: str,
    ) -> Headers:
        cfg = self._config
        drop = set(HOP_BY_HOP)
        for value in get_all(headers, "connection"):
            drop.update(token.strip().lower() for token in value.split(",") if token.strip())
        keep_token = cfg.forward_token and claims is not None
        out: list[tuple[str, str]] = []
        for name, value in headers:
            if name in drop or name in GATEWAY_OWNED or name.startswith(RESERVED_PREFIXES):
                continue
            if name == "authorization" and not keep_token:
                continue
            if name == "via":
                continue
            out.append((name, value))

        if peer is not None and self._peer_is_trusted(peer):
            chain = [
                hop.strip() for v in get_all(headers, "x-forwarded-for") for hop in v.split(",")
            ]
            chain = [hop for hop in chain if hop]
            out.append(("x-forwarded-for", ", ".join([*chain, peer])))
        else:
            out.append(("x-forwarded-for", client_ip))
        out.append(("x-forwarded-proto", str(scope.get("scheme", "http"))))
        host = get_header(headers, "host")
        if host:
            out.append(("x-forwarded-host", host))
        version = str(scope.get("http_version", "1.1"))
        via = [*get_all(headers, "via"), f"{version} {cfg.gateway_name}"]
        out.append(("via", ", ".join(via)))
        out.append(("x-request-id", request_id))
        if claims is not None:
            identity = Identity(claims.subject, claims.scopes, claims.tenant)
            out.append(("x-auth-subject", claims.subject))
            out.append(("x-auth-scopes", " ".join(sorted(claims.scopes))))
            if claims.tenant is not None:
                out.append(("x-auth-tenant", claims.tenant))
            assertion = make_assertion(cfg.internal_key, route.upstream, identity, self._clock())
            out.append((ASSERTION_HEADER, assertion))
        return tuple(out)

    def _peer_is_trusted(self, peer: str) -> bool:
        try:
            address = ipaddress.ip_address(peer)
        except ValueError:
            return False
        return any(address in net for net in self._trusted)

    def _response_headers(
        self, reply: UpstreamResponse, request_id: str, version: str
    ) -> list[tuple[bytes, bytes]]:
        drop = set(HOP_BY_HOP) | RESPONSE_LEAKS
        for name, value in reply.headers:
            if name.lower() == "connection":
                drop.update(token.strip().lower() for token in value.split(",") if token.strip())
        out: list[tuple[bytes, bytes]] = []
        for name, value in reply.headers:
            lowered = name.lower()
            if (
                lowered in drop
                or lowered.startswith(RESERVED_PREFIXES)
                or lowered in {"via", "x-request-id"}
            ):
                continue
            out.append((lowered.encode("latin-1"), value.encode("latin-1")))
        via = [value for name, value in reply.headers if name.lower() == "via"]
        via.append(f"{version} {self._config.gateway_name}")
        out.append((b"via", ", ".join(via).encode("latin-1")))
        out.append((b"x-request-id", request_id.encode("latin-1")))
        out.append((b"content-length", str(len(reply.body)).encode("ascii")))
        return out


class _TooLarge(Exception):
    """Internal: the streamed body crossed the cap."""


def orders_v1_hook(body: bytes) -> bytes:
    """Domain logic that does not belong in a gateway: it knows the orders service's schema.

    The hook validates the v1 client shape and rewrites it into the shape the service expects, so
    the gateway must change whenever either shape changes.
    """
    try:
        document = json.loads(body)
    except ValueError as exc:
        raise HookRejected("body is not JSON") from exc
    if not isinstance(document, dict):
        raise HookRejected("order must be an object")
    order = cast("dict[str, object]", document)
    if set(order) != {"sku", "qty", "shipping_zip"}:
        raise HookRejected("unknown or missing order fields")
    if not isinstance(order["sku"], str) or not isinstance(order["shipping_zip"], str):
        raise HookRejected("sku and shipping_zip must be strings")
    if not isinstance(order["qty"], int) or order["qty"] < 1:
        raise HookRejected("qty must be a positive integer")
    rewritten = {
        "sku": order["sku"],
        "quantity": order["qty"],
        "ship_to": {"zip": order["shipping_zip"]},
    }
    return json.dumps(rewritten).encode()
