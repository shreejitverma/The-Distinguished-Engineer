"""Decoupled edge enforcement: Envoy ext_authz and RateLimit service protocol semantics.

An in-process model of the two decisions an Envoy HTTP filter chain delegates to external gRPC
services: ``envoy.service.auth.v3.Authorization/Check`` and
``envoy.service.ratelimit.v3.RateLimitService/ShouldRateLimit``.
It models the filter-side mapping (what Envoy does with each answer) and a reference-style
fixed-window rate limit service.
It is deterministic and opens no sockets; the clock and the "RPC" are injected.
"""

from __future__ import annotations

import asyncio
import json
import re
from collections.abc import Awaitable, Callable, Mapping, MutableMapping, Sequence
from dataclasses import dataclass, field
from typing import Any, Literal

# ---------------------------------------------------------------------------
# protobuf wire encoding of RateLimitRequest (envoy.service.ratelimit.v3.rls.proto)
# ---------------------------------------------------------------------------


def varint(value: int) -> bytes:
    """Encode a non-negative int as a protobuf base-128 varint."""
    out = bytearray()
    while True:
        low = value & 0x7F
        value >>= 7
        if value:
            out.append(low | 0x80)
        else:
            out.append(low)
            return bytes(out)


def _len_delimited(field_number: int, payload: bytes) -> bytes:
    return varint(field_number << 3 | 2) + varint(len(payload)) + payload


Descriptor = Sequence[tuple[str, str]]


def encode_rate_limit_request(
    domain: str, descriptors: Sequence[Descriptor], hits_addend: int = 0
) -> bytes:
    """Encode ``RateLimitRequest``.

    Fields: domain=1, descriptors=2 (entries=1 with key=1, value=2), hits_addend=3.

    proto3 omits fields holding their default value, so an empty domain and a zero addend
    produce no bytes.
    """
    out = b""
    if domain:
        out += _len_delimited(1, domain.encode())
    for descriptor in descriptors:
        entries = b""
        for key, value in descriptor:
            entry = _len_delimited(1, key.encode()) if key else b""
            entry += _len_delimited(2, value.encode()) if value else b""
            entries += _len_delimited(1, entry)
        out += _len_delimited(2, entries)
    if hits_addend:
        out += varint(3 << 3 | 0) + varint(hits_addend)
    return out


# ---------------------------------------------------------------------------
# ext_authz: messages, a decision service, and the filter-side mapping
# ---------------------------------------------------------------------------

GRPC_OK = 0
GRPC_PERMISSION_DENIED = 7
_TOKEN = re.compile(r"^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$")


@dataclass(frozen=True)
class HeaderMutation:
    """``HeaderValueOption``: ``append=False`` overwrites, ``append=True`` appends."""

    key: str
    value: str
    append: bool = False


@dataclass(frozen=True)
class CheckRequest:
    """The subset of ``AttributeContext`` the lab needs: method, path, host, and headers."""

    method: str
    path: str
    host: str
    headers: Mapping[str, str]


@dataclass(frozen=True)
class CheckResponse:
    """``CheckResponse``: gRPC ``status.code`` plus one of the ok, denied, or error payloads."""

    grpc_code: int
    headers: tuple[HeaderMutation, ...] = ()
    headers_to_remove: tuple[str, ...] = ()
    denied_status: int = 0
    denied_body: str = ""
    is_error_response: bool = False


def problem_body(status: int, title: str, detail: str, instance: str) -> str:
    """An RFC 9457 problem details object (``application/problem+json``)."""
    return json.dumps(
        {"type": "about:blank", "title": title, "status": status, "detail": detail,
         "instance": instance},
        separators=(",", ":"),
    )  # fmt: skip


@dataclass(frozen=True)
class Principal:
    subject: str
    scopes: frozenset[str]


class TokenAuthorizer:
    """The decision service: bearer token -> principal, with path-based scope rules."""

    def __init__(self, tokens: Mapping[str, Principal]) -> None:
        self._tokens = dict(tokens)

    async def check(self, request: CheckRequest) -> CheckResponse:
        if request.path.startswith("/public/"):
            return CheckResponse(GRPC_OK, (HeaderMutation("x-auth-context", "anonymous"),))
        scheme, _, token = request.headers.get("authorization", "").partition(" ")
        principal = self._tokens.get(token) if scheme.lower() == "bearer" else None
        if principal is None:
            return self._deny(401, "Unauthorized", "missing or invalid bearer token", request.path)
        if request.path.startswith("/admin/") and "admin" not in principal.scopes:
            return self._deny(403, "Forbidden", "scope admin required", request.path)
        context = f"sub={principal.subject};scopes={','.join(sorted(principal.scopes))}"
        return CheckResponse(
            GRPC_OK,
            (HeaderMutation("x-auth-context", context),),
            headers_to_remove=("authorization",),
        )

    @staticmethod
    def _deny(status: int, title: str, detail: str, instance: str) -> CheckResponse:
        return CheckResponse(
            GRPC_PERMISSION_DENIED,
            denied_status=status,
            denied_body=problem_body(status, title, detail, instance),
        )


@dataclass(frozen=True)
class ExtAuthzConfig:
    """The ``ExtAuthz`` filter fields the lab models."""

    transport: Literal["grpc", "http"] = "grpc"
    failure_mode_allow: bool = False
    failure_mode_allow_header_add: bool = False
    status_on_error: int = 403
    timeout_s: float = 0.2
    clear_route_cache: bool = False
    clear_route_cache_headers: frozenset[str] = frozenset()
    validate_mutations: bool = False
    shadow_mode: bool = False
    allowed_headers: frozenset[str] = frozenset()


@dataclass
class FilterOutcome:
    """What the filter did: continue to the next filter, or answer locally."""

    action: Literal["continue", "local_reply"]
    status: int = 0
    reply_headers: dict[str, str] = field(default_factory=lambda: dict[str, str]())
    body: str = ""
    request_headers: dict[str, str] = field(default_factory=lambda: dict[str, str]())
    route_cache_cleared: bool = False
    shadow_decision: str = ""


# Headers the HTTP authorization service always receives, beside allowed_headers
# (envoy 1.40.2 check_request_utils.cc, toRequestMatchers; Host is ":authority").
_HTTP_SERVICE_ALWAYS_SENT = frozenset({":authority", ":method", ":path", "authorization"})


def merge_headers(raw: Sequence[tuple[str, str]]) -> dict[str, str]:
    """Lower-case names and join repeated headers with ","; see check_request_utils.cc."""
    merged: dict[str, str] = {}
    for name, value in raw:
        key = name.lower()
        merged[key] = f"{merged[key]},{value}" if key in merged else value
    return merged


def build_check_request(
    config: ExtAuthzConfig, method: str, path: str, host: str, raw: Sequence[tuple[str, str]]
) -> CheckRequest:
    """gRPC sends every header; HTTP sends only allowed_headers plus a fixed set.

    Envoy iterates the pseudo-headers too, so ``:method``, ``:path`` and ``:authority`` are part
    of the map.
    The HTTP client also pins ``content-length`` to the size of the (unbuffered) check body: 0.
    """
    headers = merge_headers(raw)
    headers.update({":method": method, ":path": path, ":authority": host})
    if config.transport == "http":
        keep = config.allowed_headers | _HTTP_SERVICE_ALWAYS_SENT
        headers = {k: v for k, v in headers.items() if k in keep}
        headers["content-length"] = "0"
    return CheckRequest(method=method, path=path, host=host, headers=headers)


def classify_http_authz_status(status: int) -> Literal["ok", "denied", "error"]:
    """HTTP authorization service: 200 allows, 5xx is an error, anything else denies."""
    if status == 200:
        return "ok"
    return "error" if 500 <= status <= 599 else "denied"


def _valid_mutation(name: str, value: str) -> bool:
    return bool(_TOKEN.match(name)) and "\r" not in value and "\n" not in value


CheckFn = Callable[[CheckRequest], Awaitable[CheckResponse]]


async def run_ext_authz(
    config: ExtAuthzConfig,
    check: CheckFn,
    method: str,
    path: str,
    host: str,
    raw_headers: Sequence[tuple[str, str]],
) -> FilterOutcome:
    """Apply one ``Check`` answer the way the ext_authz HTTP filter does."""
    request_headers = merge_headers(raw_headers)
    request = build_check_request(config, method, path, host, raw_headers)
    try:
        response = await asyncio.wait_for(check(request), timeout=config.timeout_s)
    except Exception:  # any transport failure or timeout is the Error status
        return _on_error(config, request_headers, None)
    if response.grpc_code == GRPC_OK:
        return _on_ok(config, request_headers, response)
    if response.is_error_response:
        return _on_error(config, request_headers, response)
    status = response.denied_status or 403
    if config.shadow_mode:
        return FilterOutcome("continue", request_headers=request_headers, shadow_decision="denied")
    return FilterOutcome(
        "local_reply",
        status=status,
        reply_headers={"content-type": "application/problem+json"} if response.denied_body else {},
        body=response.denied_body,
        request_headers=request_headers,
    )


def _should_clear_route_cache(config: ExtAuthzConfig, response: CheckResponse) -> bool:
    """Mirror envoy 1.40.2 shouldClearRouteCache: decided from the response alone."""
    if not config.clear_route_cache:
        return False
    named = {m.key.lower() for m in response.headers} | {
        n.lower() for n in response.headers_to_remove
    }
    if not named:
        return False
    if not config.clear_route_cache_headers:
        return True
    return bool(named & {h.lower() for h in config.clear_route_cache_headers})


def _on_ok(
    config: ExtAuthzConfig, request_headers: dict[str, str], response: CheckResponse
) -> FilterOutcome:
    if config.validate_mutations and not all(
        _valid_mutation(m.key, m.value) for m in response.headers
    ):
        return FilterOutcome("local_reply", status=500, request_headers=request_headers)
    cleared = _should_clear_route_cache(config, response)
    # Sets (overwrite) are applied before appends; an append to an absent header is a no-op.
    for mutation in (m for m in response.headers if not m.append):
        request_headers[mutation.key.lower()] = mutation.value
    for mutation in (m for m in response.headers if m.append):
        key = mutation.key.lower()
        if key in request_headers:
            request_headers[key] = f"{request_headers[key]},{mutation.value}"
    for name in response.headers_to_remove:
        key = name.lower()
        if key.startswith(":") or key == "host":
            continue  # pseudo headers and Host may not be removed
        request_headers.pop(key, None)
    return FilterOutcome(
        "continue",
        request_headers=request_headers,
        route_cache_cleared=cleared,
        shadow_decision="ok" if config.shadow_mode else "",
    )


def _on_error(
    config: ExtAuthzConfig, request_headers: dict[str, str], response: CheckResponse | None
) -> FilterOutcome:
    if config.shadow_mode:
        return FilterOutcome("continue", request_headers=request_headers, shadow_decision="error")
    if config.failure_mode_allow:
        if config.failure_mode_allow_header_add:
            request_headers["x-envoy-auth-failure-mode-allowed"] = "true"
        return FilterOutcome("continue", request_headers=request_headers)
    custom = response.denied_status if response else 0
    status = custom or config.status_on_error
    return FilterOutcome(
        "local_reply",
        status=status,
        body=response.denied_body if response else "",
        request_headers=request_headers,
    )


# ---------------------------------------------------------------------------
# RateLimitService: fixed-window counters, descriptor tree, near-limit, shadow mode
# ---------------------------------------------------------------------------

Unit = Literal["second", "minute", "hour", "day"]
_DIVIDER: dict[Unit, int] = {"second": 1, "minute": 60, "hour": 3600, "day": 86400}


@dataclass(frozen=True)
class DescriptorRule:
    """One node of the YAML ``descriptors`` tree; ``unit`` is None for a pure grouping node."""

    key: str
    value: str = ""
    unit: Unit | None = None
    requests_per_unit: int = 0
    shadow_mode: bool = False
    children: tuple[DescriptorRule, ...] = ()


@dataclass(frozen=True)
class DescriptorStatus:
    code: Literal["OK", "OVER_LIMIT"]
    requests_per_unit: int = 0
    unit: Unit | None = None
    limit_remaining: int = 0
    duration_until_reset_s: int = 0


@dataclass(frozen=True)
class RateLimitResponse:
    overall_code: Literal["OK", "OVER_LIMIT"]
    statuses: tuple[DescriptorStatus, ...]


def find_limit(rules: Sequence[DescriptorRule], descriptor: Descriptor) -> DescriptorRule | None:
    """Walk the tree: try ``key_value`` then bare ``key``; the limit must sit at the last entry."""
    level = tuple(rules)
    found: DescriptorRule | None = None
    for index, (key, value) in enumerate(descriptor):
        node = next((r for r in level if r.key == key and r.value == value and value), None)
        node = node or next((r for r in level if r.key == key and not r.value), None)
        if node is None:
            return None
        if node.unit is not None and index == len(descriptor) - 1:
            found = node
        if not node.children:
            break
        level = node.children
    return found


class RateLimitService:
    """``ShouldRateLimit`` over an INCRBY-style counter map keyed by domain, entries, window."""

    def __init__(
        self,
        domain_rules: Mapping[str, Sequence[DescriptorRule]],
        now: Callable[[], int],
        *,
        near_limit_ratio: float = 0.8,
        local_cache: bool = False,
        global_shadow_mode: bool = False,
    ) -> None:
        self._rules = domain_rules
        self._now = now
        self._near_ratio = near_limit_ratio
        self._local_cache = local_cache
        self._global_shadow = global_shadow_mode
        self.counters: dict[str, int] = {}
        self._poisoned: set[str] = set()
        self.stats: dict[str, int] = {"total_hits": 0, "near_limit": 0, "over_limit": 0}
        self.calls = 0

    def _cache_key(self, domain: str, descriptor: Descriptor, unit: Unit) -> str:
        divider = _DIVIDER[unit]
        entries = "".join(f"{k}_{v}_" for k, v in descriptor)
        return f"{domain}_{entries}{self._now() // divider * divider}"

    def should_rate_limit(
        self, domain: str, descriptors: Sequence[Descriptor], hits_addend: int = 0
    ) -> RateLimitResponse:
        self.calls += 1
        if not domain or not descriptors:
            raise ValueError("domain and descriptors must not be empty")
        addend = max(1, hits_addend)
        statuses = tuple(self._one(domain, d, addend) for d in descriptors)
        over = any(s.code == "OVER_LIMIT" for s in statuses)
        overall: Literal["OK", "OVER_LIMIT"] = (
            "OVER_LIMIT" if over and not self._global_shadow else "OK"
        )
        return RateLimitResponse(overall, statuses)

    def _one(self, domain: str, descriptor: Descriptor, addend: int) -> DescriptorStatus:
        rule = find_limit(self._rules.get(domain, ()), descriptor)
        if rule is None or rule.unit is None:
            return DescriptorStatus("OK")
        key = self._cache_key(domain, descriptor, rule.unit)
        divider = _DIVIDER[rule.unit]
        reset = divider - self._now() % divider
        code: Literal["OK", "OVER_LIMIT"]
        limit = rule.requests_per_unit
        self.stats["total_hits"] += addend
        if key in self._poisoned:
            code, remaining = "OVER_LIMIT", 0
            self.stats["over_limit"] += addend
        else:
            after = self.counters.get(key, 0) + addend
            self.counters[key] = after
            if after > limit:
                code, remaining = "OVER_LIMIT", 0
                self.stats["over_limit"] += addend
                if self._local_cache:
                    self._poisoned.add(key)
            else:
                code, remaining = "OK", limit - after
                if after > int(limit * self._near_ratio):
                    self.stats["near_limit"] += addend
        if code == "OVER_LIMIT" and rule.shadow_mode:
            code = "OK"
        return DescriptorStatus(code, limit, rule.unit, remaining, reset)


# ---------------------------------------------------------------------------
# RateLimit HTTP filter: how Envoy turns a ShouldRateLimit answer into a response
# ---------------------------------------------------------------------------

RateLimitCall = Callable[[str, Sequence[Descriptor], int], Awaitable[RateLimitResponse]]


@dataclass(frozen=True)
class RateLimitFilterConfig:
    """The ``RateLimit`` filter fields the lab models; defaults follow the v1.40.2 proto."""

    domain: str
    timeout_s: float = 0.02
    failure_mode_deny: bool = False
    status_on_error: int = 500
    rate_limited_status: int = 429
    enable_retry_after_header: bool = False
    disable_x_envoy_ratelimited_header: bool = False
    enforced: bool = True


async def run_rate_limit(
    config: RateLimitFilterConfig, call: RateLimitCall, descriptors: Sequence[Descriptor]
) -> FilterOutcome:
    """Skip when there are no descriptors; map OK, OVER_LIMIT, and RPC errors to an outcome."""
    if not descriptors:
        return FilterOutcome("continue")
    try:
        response = await asyncio.wait_for(
            call(config.domain, descriptors, 0), timeout=config.timeout_s
        )
    except Exception:  # timeout or transport error: the Error status
        if config.failure_mode_deny:
            return FilterOutcome("local_reply", status=config.status_on_error)
        return FilterOutcome("continue")
    if response.overall_code != "OVER_LIMIT" or not config.enforced:
        return FilterOutcome("continue")
    status = config.rate_limited_status if config.rate_limited_status >= 400 else 429
    headers: dict[str, str] = {}
    if not config.disable_x_envoy_ratelimited_header:
        headers["x-envoy-ratelimited"] = "true"
    over = [s for s in response.statuses if s.code == "OVER_LIMIT"]
    if config.enable_retry_after_header and status == 429 and over:
        headers["retry-after"] = str(max(1, max(s.duration_until_reset_s for s in over)))
    return FilterOutcome("local_reply", status=status, reply_headers=headers)


# ---------------------------------------------------------------------------
# A pure-ASGI edge proxy that chains the two filters in front of an upstream app
# ---------------------------------------------------------------------------

Scope = MutableMapping[str, Any]
Message = MutableMapping[str, Any]
Receive = Callable[[], Awaitable[Message]]
Send = Callable[[Message], Awaitable[None]]
ASGIApp = Callable[[Scope, Receive, Send], Awaitable[None]]


def make_edge_app(
    upstream: ASGIApp,
    *,
    authz: ExtAuthzConfig,
    check: CheckFn,
    rl_config: RateLimitFilterConfig,
    rl_call: RateLimitCall,
) -> ASGIApp:
    """Chain: per-client-address limit, ext_authz, per-principal limit, then the upstream."""

    async def reply(send: Send, outcome: FilterOutcome) -> None:
        headers = [(k.encode(), v.encode()) for k, v in outcome.reply_headers.items()]
        await send({"type": "http.response.start", "status": outcome.status, "headers": headers})
        await send({"type": "http.response.body", "body": outcome.body.encode()})

    async def app(scope: Scope, receive: Receive, send: Send) -> None:
        pairs: Sequence[tuple[bytes, bytes]] = scope["headers"]
        raw = [(k.decode("latin-1"), v.decode("latin-1")) for k, v in pairs]
        client = str(scope.get("client", ("unknown", 0))[0])
        first = await run_rate_limit(rl_config, rl_call, [[("remote_address", client)]])
        if first.action == "local_reply":
            return await reply(send, first)
        path = str(scope["path"])
        host = dict(raw).get("host", "")
        outcome = await run_ext_authz(authz, check, str(scope["method"]), path, host, raw)
        if outcome.action == "local_reply":
            return await reply(send, outcome)
        who = outcome.request_headers.get("x-auth-context", "none")
        second = await run_rate_limit(rl_config, rl_call, [[("auth_context", who)]])
        if second.action == "local_reply":
            return await reply(send, second)
        forwarded = dict(scope)
        items = outcome.request_headers.items()
        forwarded["headers"] = [(k.encode(), v.encode()) for k, v in items]
        return await upstream(forwarded, receive, send)

    return app
