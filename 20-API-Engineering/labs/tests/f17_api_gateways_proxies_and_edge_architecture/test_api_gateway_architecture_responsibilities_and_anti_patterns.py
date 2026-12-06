"""Tests for the edge gateway: routing, token verification, header trust, limits, and coupling."""

from __future__ import annotations

import asyncio
import base64
import json
import time
from dataclasses import dataclass, field
from typing import TYPE_CHECKING
from urllib.parse import unquote

import httpx
import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from api_labs.f17_api_gateways_proxies_and_edge_architecture.edge_gateway import (
    ASSERTION_HEADER,
    AuthError,
    EdgeGateway,
    GatewayConfig,
    Identity,
    JwtVerifier,
    KeyedLimiter,
    PathError,
    Route,
    TokenBucket,
    Upstream,
    UpstreamRequest,
    UpstreamResponse,
    authenticate_gateway_calls,
    get_all,
    hooked_upstreams,
    make_assertion,
    match_route,
    normalize_path,
    orders_v1_hook,
    reject_early_data_writes,
    resolve_client_ip,
    verify_assertion,
)

if TYPE_CHECKING:
    from collections.abc import AsyncIterator, Mapping, MutableMapping, Sequence

pytestmark = pytest.mark.unit

ISSUER = "https://issuer.example"
AUDIENCE = "api://edge"
INTERNAL_KEY = b"internal-key-EXAMPLE-NOT-A-REAL-KEY"
SIGNING_KEY = Ed25519PrivateKey.generate()
ATTACKER_KEY = Ed25519PrivateKey.generate()
GET_POST = frozenset({"GET", "POST"})
NBF_IN_AN_HOUR = object()  # stands for "now + 3600 s" until the test runs


def b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def mint(
    *,
    key: Ed25519PrivateKey | bytes = SIGNING_KEY,
    kid: str = "k1",
    typ: str = "at+jwt",
    alg: str = "EdDSA",
    **claims: object,
) -> str:
    return encode_token(claims, key=key, kid=kid, typ=typ, alg=alg)


def encode_token(
    claims: Mapping[str, object],
    *,
    key: Ed25519PrivateKey | bytes = SIGNING_KEY,
    kid: str = "k1",
    typ: str = "at+jwt",
    alg: str = "EdDSA",
) -> str:
    """Mint a token; pass a claim as None to omit it."""
    now = int(time.time())
    payload: dict[str, object] = {
        "iss": ISSUER,
        "aud": AUDIENCE,
        "sub": "alice",
        "scope": "orders:read orders:write",
        "iat": now,
        "exp": now + 300,
        **claims,
    }
    payload = {name: value for name, value in payload.items() if value is not None}
    return jwt.encode(payload, key, algorithm=alg, headers={"kid": kid, "typ": typ})


def none_token() -> str:
    header = b64(json.dumps({"alg": "none", "typ": "at+jwt", "kid": "k1"}).encode())
    body = b64(
        json.dumps({"iss": ISSUER, "aud": AUDIENCE, "sub": "root", "exp": 4_000_000_000}).encode()
    )
    return f"{header}.{body}."


def bearer(token: str) -> dict[str, str]:
    return {"authorization": f"Bearer {token}"}


class FakeClock:
    def __init__(self) -> None:
        self.now = 1_000.0

    def __call__(self) -> float:
        return self.now

    def advance(self, seconds: float) -> None:
        self.now += seconds


class Recorder:
    """An upstream that records every request and answers with a fixed response."""

    def __init__(
        self,
        status: int = 200,
        body: bytes = b"ok",
        headers: tuple[tuple[str, str], ...] = (),
    ) -> None:
        self.calls: list[UpstreamRequest] = []
        self._response = UpstreamResponse(status, headers, body)

    async def __call__(self, request: UpstreamRequest) -> UpstreamResponse:
        self.calls.append(request)
        return self._response


class Ids:
    def __init__(self) -> None:
        self.count = 0

    def __call__(self) -> str:
        self.count += 1
        return f"req-{self.count}"


def default_routes() -> list[Route]:
    return [
        Route("/v1/orders", "orders-v1", GET_POST, scope="orders:read", rewrite_prefix="/orders"),
        Route("/v2/orders", "orders-v2", GET_POST, scope="orders:read"),
        Route("/v1/orders/export", "export", scope="orders:export"),
        Route("/public/status", "status", public=True),
    ]


@dataclass
class Rig:
    gateway: EdgeGateway
    verifier: JwtVerifier
    clock: FakeClock
    rec: dict[str, Recorder] = field(default_factory=dict[str, Recorder])


def make_verifier(leeway_s: int = 0) -> JwtVerifier:
    return JwtVerifier(
        issuer=ISSUER,
        audience=AUDIENCE,
        keys={"k1": SIGNING_KEY.public_key()},
        leeway_s=leeway_s,
    )


def build(
    *,
    routes: Sequence[Route] | None = None,
    extra: dict[str, Upstream] | None = None,
    config: GatewayConfig | None = None,
    verifier: JwtVerifier | None = None,
) -> Rig:
    clock = FakeClock()
    rec = {name: Recorder() for name in ("orders-v1", "orders-v2", "export", "status")}
    upstreams: dict[str, Upstream] = dict(rec)
    upstreams.update(extra or {})
    cfg = config or GatewayConfig(
        internal_key=INTERNAL_KEY,
        ip_rate=1000.0,
        ip_burst=1000.0,
        subject_rate=1000.0,
        subject_burst=1000.0,
    )
    ver = verifier or make_verifier()
    gateway = EdgeGateway(
        routes if routes is not None else default_routes(),
        upstreams,
        ver,
        cfg,
        clock=clock,
        request_ids=Ids(),
    )
    return Rig(gateway, ver, clock, rec)


def client(
    app: EdgeGateway, *, peer: str = "203.0.113.9", scheme: str = "https"
) -> httpx.AsyncClient:
    transport = httpx.ASGITransport(app=app, client=(peer, 4000))
    return httpx.AsyncClient(transport=transport, base_url=f"{scheme}://test")


def seen(call: UpstreamRequest, name: str) -> list[str]:
    return get_all(call.headers, name)


async def call_asgi(
    app: EdgeGateway,
    *,
    raw_path: bytes,
    headers: Sequence[tuple[str, str]] = (),
    method: str = "GET",
    peer: str = "203.0.113.9",
) -> int:
    """Send one request with an exact raw target, which httpx would otherwise normalize."""
    scope: dict[str, object] = {
        "type": "http",
        "asgi": {"version": "3.0"},
        "http_version": "1.1",
        "method": method,
        "scheme": "https",
        "path": unquote(raw_path.decode("latin-1")),
        "raw_path": raw_path,
        "query_string": b"",
        "root_path": "",
        "headers": [(b"host", b"test"), *[(k.encode(), v.encode()) for k, v in headers]],
        "client": (peer, 4000),
    }
    sent: list[MutableMapping[str, object]] = []
    pending: list[MutableMapping[str, object]] = [
        {"type": "http.request", "body": b"", "more_body": False}
    ]

    async def receive() -> MutableMapping[str, object]:
        return pending.pop() if pending else {"type": "http.disconnect"}

    async def send(message: MutableMapping[str, object]) -> None:
        sent.append(message)

    await app(scope, receive, send)
    start = sent[0]
    assert isinstance(start["status"], int)
    return start["status"]


# --- routing -----------------------------------------------------------------------------


def test_match_route_requires_a_segment_boundary() -> None:
    routes = [Route("/v1/orders", "a")]
    assert match_route(routes, "/v1/orders") is routes[0]
    assert match_route(routes, "/v1/orders/9") is routes[0]
    assert match_route(routes, "/v1/ordersx") is None
    assert match_route(routes, "/v1/order") is None


def test_match_route_prefers_the_longest_prefix_regardless_of_order() -> None:
    short, long = Route("/v1/orders", "a"), Route("/v1/orders/export", "b")
    assert match_route([short, long], "/v1/orders/export/1") is long
    assert match_route([long, short], "/v1/orders/export/1") is long
    assert match_route([long, short], "/v1/orders/exports") is short


def test_misconfigured_routing_table_fails_at_startup() -> None:
    rec: dict[str, Upstream] = {"a": Recorder()}
    cfg = GatewayConfig(internal_key=INTERNAL_KEY)
    with pytest.raises(ValueError, match="duplicate route prefix"):
        EdgeGateway([Route("/x", "a"), Route("/x", "a")], rec, make_verifier(), cfg)
    with pytest.raises(ValueError, match="unknown upstreams"):
        EdgeGateway([Route("/x", "missing")], rec, make_verifier(), cfg)
    with pytest.raises(ValueError, match="internal_key"):
        EdgeGateway([Route("/x", "a")], rec, make_verifier(), GatewayConfig(internal_key=b""))
    with pytest.raises(ValueError, match="not end with"):
        Route("/x/", "a")
    with pytest.raises(ValueError, match="public route"):
        Route("/x", "a", public=True, scope="s")


def test_normalize_path_resolves_dots_merges_slashes_and_refuses_escaped_slashes() -> None:
    assert normalize_path("//v1///orders") == "/v1/orders"
    assert normalize_path("/v1/orders/%2e%2E/admin") == "/v1/admin"
    assert normalize_path("/v1/orders/./9/") == "/v1/orders/9/"
    assert normalize_path("/../../etc") == "/etc"
    for bad in ("/v1/orders/..%2fadmin", "/a%5Cb", "/a\\b", "/a%00b", "v1/orders", "/caf\u00e9"):
        with pytest.raises(PathError):
            normalize_path(bad)


@pytest.mark.asyncio
async def test_version_prefix_selects_the_upstream_and_query_survives() -> None:
    rig = build()
    async with client(rig.gateway) as http:
        v1 = await http.get("/v1/orders/1?limit=5", headers=bearer(mint()))
        v2 = await http.get("/v2/orders/1", headers=bearer(mint()))
    assert (v1.status_code, v2.status_code) == (200, 200)
    assert [len(rig.rec["orders-v1"].calls), len(rig.rec["orders-v2"].calls)] == [1, 1]
    assert rig.rec["orders-v1"].calls[0].query == "limit=5"
    assert rig.rec["orders-v2"].calls[0].path == "/v2/orders/1"


@pytest.mark.asyncio
async def test_rewrite_prefix_replaces_only_the_matched_prefix() -> None:
    rig = build()
    async with client(rig.gateway) as http:
        await http.get("/v1/orders/v1/orders", headers=bearer(mint()))
    assert rig.rec["orders-v1"].calls[0].path == "/orders/v1/orders"


@pytest.mark.asyncio
async def test_unknown_path_is_404_and_wrong_method_is_405_with_allow() -> None:
    rig = build()
    async with client(rig.gateway) as http:
        missing = await http.get("/v3/orders", headers=bearer(mint()))
        wrong = await http.delete("/v1/orders/1", headers=bearer(mint()))
    assert missing.status_code == 404
    assert wrong.status_code == 405
    assert wrong.headers["allow"] == "GET, POST"
    assert rig.gateway.stats["route_miss"] == 1
    assert rig.gateway.stats["method_not_allowed"] == 1


@pytest.mark.asyncio
async def test_gateway_errors_are_rfc9457_problem_documents() -> None:
    rig = build()
    async with client(rig.gateway) as http:
        response = await http.get("/nope")
    assert response.headers["content-type"] == "application/problem+json"
    assert response.json() == {
        "type": "about:blank",
        "title": "Not Found",
        "status": 404,
        "detail": "no route",
    }


@pytest.mark.asyncio
async def test_dot_segments_cannot_smuggle_a_request_past_the_route_that_authorized_it() -> None:
    rig = build()
    headers = list(bearer(mint()).items())
    target = b"/v1/orders/../admin/users"
    assert await call_asgi(rig.gateway, raw_path=target, headers=headers) == 404
    assert rig.rec["orders-v1"].calls == []

    unsafe = build(config=GatewayConfig(internal_key=INTERNAL_KEY, normalize_paths=False))
    assert await call_asgi(unsafe.gateway, raw_path=target, headers=headers) == 200
    assert unsafe.rec["orders-v1"].calls[0].path == "/orders/../admin/users"

    escaped = b"/v1/orders/..%2fadmin"
    assert await call_asgi(rig.gateway, raw_path=escaped, headers=headers) == 400
    assert rig.gateway.stats["path_rejected"] == 1


# --- authentication ----------------------------------------------------------------------


@pytest.mark.asyncio
async def test_missing_credentials_get_a_bare_challenge_without_an_error_code() -> None:
    rig = build()
    async with client(rig.gateway) as http:
        response = await http.get("/v1/orders/1")
    assert response.status_code == 401
    assert response.headers["www-authenticate"] == 'Bearer realm="edge"'
    assert rig.rec["orders-v1"].calls == []


@pytest.mark.asyncio
async def test_non_bearer_scheme_is_401_and_the_scheme_name_is_case_insensitive() -> None:
    rig = build()
    async with client(rig.gateway) as http:
        basic = await http.get("/v1/orders/1", headers={"authorization": "Basic YTpi"})
        lower = await http.get("/v1/orders/1", headers={"authorization": f"bearer {mint()}"})
    assert basic.status_code == 401
    assert basic.headers["www-authenticate"] == 'Bearer realm="edge"'
    assert lower.status_code == 200


@pytest.mark.asyncio
async def test_two_authorization_headers_are_a_400_invalid_request() -> None:
    rig = build()
    token = mint()
    async with client(rig.gateway) as http:
        response = await http.get(
            "/v1/orders/1",
            headers=[("authorization", f"Bearer {token}"), ("authorization", f"Bearer {token}")],
        )
    assert response.status_code == 400
    assert 'error="invalid_request"' in response.headers["www-authenticate"]
    assert rig.rec["orders-v1"].calls == []


@pytest.mark.asyncio
async def test_valid_token_forwards_identity_and_drops_the_bearer() -> None:
    rig = build()
    token = mint(scope="orders:write orders:read", tenant="acme")
    async with client(rig.gateway) as http:
        response = await http.get("/v1/orders/1", headers=bearer(token))
    assert response.status_code == 200
    call = rig.rec["orders-v1"].calls[0]
    assert seen(call, "x-auth-subject") == ["alice"]
    assert seen(call, "x-auth-scopes") == ["orders:read orders:write"]
    assert seen(call, "x-auth-tenant") == ["acme"]
    assert seen(call, "authorization") == []


@pytest.mark.asyncio
async def test_forward_token_flag_controls_whether_the_bearer_reaches_the_upstream() -> None:
    token = mint()
    on = build(config=GatewayConfig(internal_key=INTERNAL_KEY, forward_token=True))
    async with client(on.gateway) as http:
        await http.get("/v1/orders/1", headers=bearer(token))
    assert seen(on.rec["orders-v1"].calls[0], "authorization") == [f"Bearer {token}"]


@pytest.mark.asyncio
async def test_expiry_honours_leeway_exactly() -> None:
    token = mint(exp=int(time.time()) - 10)
    tolerant = build(verifier=make_verifier(leeway_s=30))
    strict = build(verifier=make_verifier(leeway_s=0))
    async with client(tolerant.gateway) as http:
        assert (await http.get("/v1/orders/1", headers=bearer(token))).status_code == 200
    async with client(strict.gateway) as http:
        response = await http.get("/v1/orders/1", headers=bearer(token))
    assert response.status_code == 401
    assert 'error="invalid_token"' in response.headers["www-authenticate"]
    assert strict.gateway.stats["auth:ExpiredSignatureError"] == 1


@pytest.mark.parametrize(
    ("claims", "reason"),
    [
        ({"aud": "api://other"}, "InvalidAudienceError"),
        ({"aud": None}, "MissingRequiredClaimError"),
        ({"iss": "https://evil.example"}, "InvalidIssuerError"),
        ({"iss": None}, "MissingRequiredClaimError"),
        ({"sub": None}, "MissingRequiredClaimError"),
        ({"exp": None}, "MissingRequiredClaimError"),
        ({"nbf": NBF_IN_AN_HOUR}, "ImmatureSignatureError"),
    ],
)
def test_claim_failures_are_rejected_for_the_specific_reason(
    claims: dict[str, object], reason: str
) -> None:
    if claims.get("nbf") is NBF_IN_AN_HOUR:
        # Resolved from the clock when the test runs, not when it is collected: a `nbf`
        # taken at collection time is in the past once a long suite gets here an hour later.
        claims = {**claims, "nbf": int(time.time()) + 3600}
    with pytest.raises(AuthError) as info:
        make_verifier().verify(encode_token(claims))
    assert info.value.status == 401
    assert info.value.reason == reason


def test_forged_algorithms_are_rejected_before_any_key_is_used() -> None:
    forged_hmac = mint(key=b"k" * 32, alg="HS256")
    for token in (forged_hmac, none_token()):
        with pytest.raises(AuthError) as info:
            make_verifier().verify(token)
        assert info.value.reason == "InvalidAlgorithmError"


def test_unknown_kid_wrong_typ_and_attacker_signature_are_distinct_rejections() -> None:
    verifier = make_verifier()
    cases = [
        (mint(kid="k1' OR '1'='1"), "UnknownKid"),
        (mint(typ="JWT"), "TypeMismatch"),
        (mint(key=ATTACKER_KEY), "InvalidSignatureError"),
    ]
    for token, reason in cases:
        with pytest.raises(AuthError) as info:
            verifier.verify(token)
        assert info.value.reason == reason


def test_application_jwt_media_type_is_accepted_for_typ() -> None:
    claims = make_verifier().verify(mint(typ="application/at+jwt"))
    assert claims.subject == "alice"


def test_claims_that_are_unsafe_in_a_header_are_rejected() -> None:
    for claims in ({"sub": "alice\nadmin"}, {"sub": "a b"}, {"scope": "orders:read \x7f"}):
        with pytest.raises(AuthError) as info:
            make_verifier().verify(encode_token(claims))
        assert info.value.reason == "UnsafeClaim"
    with pytest.raises(AuthError) as info:
        make_verifier().verify(mint(scope=["orders:read"]))
    assert info.value.reason == "BadClaimType"


@pytest.mark.asyncio
async def test_missing_scope_is_403_insufficient_scope_naming_the_scope() -> None:
    rig = build()
    async with client(rig.gateway) as http:
        response = await http.get("/v1/orders/export", headers=bearer(mint()))
    assert response.status_code == 403
    challenge = response.headers["www-authenticate"]
    assert 'error="insufficient_scope"' in challenge
    assert 'scope="orders:export"' in challenge
    assert rig.rec["export"].calls == []


@pytest.mark.asyncio
async def test_public_route_skips_verification_and_forwards_no_credentials_or_identity() -> None:
    rig = build()
    headers = {**bearer(mint()), "x-auth-subject": "root", "x-internal-assertion": "forged"}
    async with client(rig.gateway) as http:
        response = await http.get("/public/status", headers=headers)
    assert response.status_code == 200
    assert rig.verifier.verifications == 0
    call = rig.rec["status"].calls[0]
    assert [seen(call, name) for name in ("authorization", "x-auth-subject", ASSERTION_HEADER)] == [
        [],
        [],
        [],
    ]


# --- header trust ------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_client_supplied_identity_headers_are_replaced_by_verified_ones() -> None:
    rig = build()
    headers = {
        **bearer(mint()),
        "x-auth-subject": "admin",
        "x-auth-scopes": "admin",
        "x-internal-debug": "1",
        "x-internal-assertion": "forged",
    }
    async with client(rig.gateway) as http:
        await http.get("/v1/orders/1", headers=headers)
    call = rig.rec["orders-v1"].calls[0]
    assert seen(call, "x-auth-subject") == ["alice"]
    assert seen(call, "x-auth-scopes") == ["orders:read orders:write"]
    assert seen(call, "x-internal-debug") == []
    identity = verify_assertion(
        call.headers, key=INTERNAL_KEY, service="orders-v1", now=rig.clock()
    )
    assert identity == Identity("alice", frozenset({"orders:read", "orders:write"}), None)


@pytest.mark.asyncio
async def test_hop_by_hop_headers_and_connection_named_headers_are_removed() -> None:
    rig = build()
    headers = {
        **bearer(mint()),
        "connection": "keep-alive, x-trace-hop",
        "keep-alive": "timeout=5",
        "te": "trailers",
        "upgrade": "websocket",
        "x-trace-hop": "1",
        "x-end-to-end": "kept",
    }
    async with client(rig.gateway) as http:
        await http.get("/v1/orders/1", headers=headers)
    call = rig.rec["orders-v1"].calls[0]
    for name in ("connection", "keep-alive", "te", "upgrade", "x-trace-hop"):
        assert seen(call, name) == [], name
    assert seen(call, "x-end-to-end") == ["kept"]


@pytest.mark.asyncio
async def test_untrusted_peer_cannot_inject_forwarding_headers() -> None:
    rig = build()
    headers = {
        **bearer(mint()),
        "x-forwarded-for": "10.0.0.1",
        "x-real-ip": "10.0.0.1",
        "forwarded": "for=10.0.0.1",
        "x-forwarded-proto": "http",
        "x-forwarded-host": "evil.example",
    }
    async with client(rig.gateway, peer="203.0.113.9") as http:
        await http.get("/v1/orders/1", headers=headers)
    call = rig.rec["orders-v1"].calls[0]
    assert seen(call, "x-forwarded-for") == ["203.0.113.9"]
    assert seen(call, "x-forwarded-proto") == ["https"]
    assert seen(call, "x-forwarded-host") == ["test"]
    assert seen(call, "x-real-ip") == []
    assert seen(call, "forwarded") == []


@pytest.mark.asyncio
async def test_trusted_proxy_chain_is_extended_not_replaced() -> None:
    cfg = GatewayConfig(internal_key=INTERNAL_KEY, trusted_proxies=("10.0.0.0/8",))
    rig = build(config=cfg)
    async with client(rig.gateway, peer="10.0.0.5") as http:
        await http.get("/public/status", headers={"x-forwarded-for": "198.51.100.7, 10.0.0.9"})
    assert seen(rig.rec["status"].calls[0], "x-forwarded-for") == [
        "198.51.100.7, 10.0.0.9, 10.0.0.5"
    ]


def test_resolve_client_ip_walks_from_the_right_and_trusts_only_trusted_peers() -> None:
    import ipaddress

    trusted = [ipaddress.ip_network("10.0.0.0/8")]
    assert (
        resolve_client_ip("10.0.0.5", ["6.6.6.6, 198.51.100.7, 10.0.0.9"], trusted)
        == "198.51.100.7"
    )
    assert resolve_client_ip("203.0.113.9", ["198.51.100.7"], trusted) == "203.0.113.9"
    assert resolve_client_ip("10.0.0.5", ["10.0.0.7, 10.0.0.9"], trusted) == "10.0.0.7"
    assert resolve_client_ip("10.0.0.5", ["not-an-ip, 10.0.0.9"], trusted) == "10.0.0.5"
    assert resolve_client_ip("10.0.0.5", [], trusted) == "10.0.0.5"
    assert resolve_client_ip(None, [], trusted) == "unknown"
    assert resolve_client_ip("0:0:0:0:0:0:0:1", [], []) == "::1"


@pytest.mark.asyncio
async def test_via_is_appended_and_a_client_request_id_is_replaced() -> None:
    rig = build()
    headers = {**bearer(mint()), "via": "1.0 cdn", "x-request-id": "client-chosen"}
    async with client(rig.gateway) as http:
        response = await http.get("/v1/orders/1", headers=headers)
    call = rig.rec["orders-v1"].calls[0]
    assert seen(call, "via") == ["1.0 cdn, 1.1 edge-gw"]
    assert seen(call, "x-request-id") == ["req-1"]
    assert response.headers["x-request-id"] == "req-1"

    trusting = build(config=GatewayConfig(internal_key=INTERNAL_KEY, trust_inbound_request_id=True))
    async with client(trusting.gateway) as http:
        kept = await http.get("/v1/orders/1", headers=headers)
    assert kept.headers["x-request-id"] == "client-chosen"


@pytest.mark.asyncio
async def test_response_headers_are_sanitized_and_length_recomputed() -> None:
    leaky = Recorder(
        body=b"hello",
        headers=(
            ("Server", "uvicorn"),
            ("X-Powered-By", "framework"),
            ("X-Internal-Debug", "stack"),
            ("Connection", "close, x-hop"),
            ("X-Hop", "1"),
            ("Keep-Alive", "timeout=5"),
            ("Content-Length", "999"),
            ("Via", "1.1 origin"),
            ("X-Request-Id", "upstream-id"),
            ("X-Keep", "yes"),
        ),
    )
    rig = build(extra={"orders-v1": leaky})
    async with client(rig.gateway) as http:
        response = await http.get("/v1/orders/1", headers=bearer(mint()))
    for name in ("server", "x-powered-by", "x-internal-debug", "x-hop", "keep-alive", "connection"):
        assert name not in response.headers, name
    assert response.headers["content-length"] == "5"
    assert response.headers["via"] == "1.1 origin, 1.1 edge-gw"
    assert response.headers["x-request-id"] == "req-1"
    assert response.headers["x-keep"] == "yes"


# --- rate limiting -----------------------------------------------------------------------


def test_token_bucket_allows_a_burst_then_reports_the_wait_and_refills() -> None:
    bucket = TokenBucket(rate=2.0, burst=3.0, now=0.0)
    assert [bucket.take(0.0) for _ in range(3)] == [0.0, 0.0, 0.0]
    assert bucket.take(0.0) == pytest.approx(0.5)
    assert bucket.take(0.5) == 0.0
    assert bucket.take(100.0) == 0.0
    assert [bucket.take(100.0) for _ in range(2)] == [0.0, 0.0]
    assert bucket.take(100.0) > 0.0


def test_keyed_limiter_bounds_memory_by_evicting_the_least_recently_used_key() -> None:
    limiter = KeyedLimiter(rate=1.0, burst=1.0, clock=lambda: 0.0, max_keys=2)
    assert limiter.check("a") == 0.0
    assert limiter.check("a") > 0.0
    limiter.check("b")
    limiter.check("c")
    assert len(limiter) == 2
    assert limiter.check("a") == 0.0
    assert len(limiter) == 2


@pytest.mark.asyncio
async def test_address_limit_rejects_garbage_tokens_before_any_signature_check() -> None:
    cfg = GatewayConfig(internal_key=INTERNAL_KEY, ip_rate=1.0, ip_burst=3.0)
    rig = build(config=cfg)
    async with client(rig.gateway) as http:
        responses = [await http.get("/v1/orders/1", headers=bearer("not-a-jwt")) for _ in range(10)]
    assert [r.status_code for r in responses] == [401] * 3 + [429] * 7
    assert rig.verifier.verifications == 3
    assert responses[-1].headers["retry-after"] == "1"
    assert rig.gateway.stats["rate_limited_ip"] == 7


@pytest.mark.asyncio
async def test_subject_limit_is_per_identity() -> None:
    cfg = GatewayConfig(
        internal_key=INTERNAL_KEY,
        ip_rate=1000.0,
        ip_burst=1000.0,
        subject_rate=0.001,
        subject_burst=2.0,
    )
    rig = build(config=cfg)
    async with client(rig.gateway) as http:
        alice = [await http.get("/v1/orders/1", headers=bearer(mint())) for _ in range(3)]
        bob = await http.get("/v1/orders/1", headers=bearer(mint(sub="bob")))
    assert [r.status_code for r in alice] == [200, 200, 429]
    assert alice[-1].headers["retry-after"] == "1000"
    assert bob.status_code == 200
    assert rig.gateway.stats["rate_limited_subject"] == 1


@pytest.mark.asyncio
async def test_untrusted_peer_rotating_forwarded_for_cannot_evade_the_address_limit() -> None:
    cfg = GatewayConfig(internal_key=INTERNAL_KEY, ip_rate=0.001, ip_burst=2.0)
    rig = build(config=cfg)
    async with client(rig.gateway) as http:
        statuses = [
            (
                await http.get("/public/status", headers={"x-forwarded-for": f"198.51.100.{n}"})
            ).status_code
            for n in range(5)
        ]
    assert statuses == [200, 200, 429, 429, 429]


@pytest.mark.asyncio
async def test_behind_a_trusted_proxy_each_real_client_has_its_own_bucket() -> None:
    cfg = GatewayConfig(
        internal_key=INTERNAL_KEY, trusted_proxies=("10.0.0.0/8",), ip_rate=0.001, ip_burst=2.0
    )
    rig = build(config=cfg)
    async with client(rig.gateway, peer="10.0.0.5") as http:
        first = [
            (
                await http.get("/public/status", headers={"x-forwarded-for": "198.51.100.1"})
            ).status_code
            for _ in range(3)
        ]
        other = await http.get("/public/status", headers={"x-forwarded-for": "198.51.100.2"})
    assert first == [200, 200, 429]
    assert other.status_code == 200


# --- zero trust behind the gateway --------------------------------------------------------


def signed_headers(
    clock: FakeClock, *, service: str = "orders-v1", key: bytes = INTERNAL_KEY
) -> tuple[tuple[str, str], ...]:
    identity = Identity("alice", frozenset({"orders:read"}), None)
    return (
        ("x-auth-subject", "alice"),
        ("x-auth-scopes", "orders:read"),
        (ASSERTION_HEADER, make_assertion(key, service, identity, clock())),
    )


async def echo_subject(request: UpstreamRequest, identity: Identity) -> UpstreamResponse:
    del request
    return UpstreamResponse(200, body=identity.subject.encode())


@pytest.mark.asyncio
async def test_service_rejects_calls_that_bypass_the_gateway() -> None:
    clock = FakeClock()
    guarded = authenticate_gateway_calls(
        echo_subject, key=INTERNAL_KEY, service="orders-v1", clock=clock
    )
    forged = UpstreamRequest(
        "GET", "/orders", "", (("x-auth-subject", "admin"), ("x-auth-scopes", "admin")), b""
    )
    assert (await guarded(forged)).status == 401
    genuine = UpstreamRequest("GET", "/orders", "", signed_headers(clock), b"")
    reply = await guarded(genuine)
    assert (reply.status, reply.body) == (200, b"alice")


@pytest.mark.asyncio
async def test_assertion_is_bound_to_identity_service_key_and_time() -> None:
    clock = FakeClock()
    guarded = authenticate_gateway_calls(
        echo_subject, key=INTERNAL_KEY, service="orders-v1", clock=clock
    )

    async def status(headers: tuple[tuple[str, str], ...]) -> int:
        return (await guarded(UpstreamRequest("GET", "/o", "", headers, b""))).status

    good = signed_headers(clock)
    swapped = (("x-auth-subject", "admin"), *good[1:])
    assert await status(swapped) == 401
    assert await status(signed_headers(clock, service="billing")) == 401
    assert await status(signed_headers(clock, key=b"another-EXAMPLE-NOT-A-REAL-KEY")) == 401
    assert await status((*good, ("x-auth-subject", "admin"))) == 401
    clock.advance(30)
    assert await status(good) == 200
    clock.advance(1)
    assert await status(good) == 401
    clock.advance(-100)
    assert await status(good) == 401


@pytest.mark.asyncio
async def test_gateway_assertion_is_accepted_by_a_guarded_service() -> None:
    clock_probe = FakeClock()
    guarded = authenticate_gateway_calls(
        echo_subject, key=INTERNAL_KEY, service="orders-v1", clock=clock_probe
    )
    rig = build(extra={"orders-v1": guarded})
    async with client(rig.gateway) as http:
        response = await http.get("/v1/orders/1", headers=bearer(mint()))
    assert (response.status_code, response.content) == (200, b"alice")


OWNERS = {"o1": "alice", "o2": "bob"}


async def naive_orders(request: UpstreamRequest, identity: Identity) -> UpstreamResponse:
    del identity
    order_id = request.path.rsplit("/", 1)[-1]
    return UpstreamResponse(
        200, body=json.dumps({"id": order_id, "owner": OWNERS[order_id]}).encode()
    )


async def owner_checked_orders(request: UpstreamRequest, identity: Identity) -> UpstreamResponse:
    order_id = request.path.rsplit("/", 1)[-1]
    if OWNERS.get(order_id) != identity.subject:
        return UpstreamResponse(404)
    return UpstreamResponse(
        200, body=json.dumps({"id": order_id, "owner": OWNERS[order_id]}).encode()
    )


@pytest.mark.asyncio
async def test_a_valid_token_and_scope_do_not_imply_access_to_the_object() -> None:
    clock = FakeClock()
    leaky = authenticate_gateway_calls(
        naive_orders, key=INTERNAL_KEY, service="orders-v1", clock=clock
    )
    safe = authenticate_gateway_calls(
        owner_checked_orders, key=INTERNAL_KEY, service="orders-v1", clock=clock
    )
    results: list[tuple[int, int]] = []
    for service in (leaky, safe):
        rig = build(extra={"orders-v1": service})
        rig.clock.now = clock.now
        async with client(rig.gateway) as http:
            own = await http.get("/v1/orders/o1", headers=bearer(mint()))
            other = await http.get("/v1/orders/o2", headers=bearer(mint()))
        results.append((own.status_code, other.status_code))
        if service is leaky:
            assert other.json()["owner"] == "bob"
    assert results == [(200, 200), (200, 404)]


@pytest.mark.asyncio
async def test_early_data_header_survives_and_unsafe_replayable_requests_get_425() -> None:
    inner = Recorder()
    rig = build(extra={"orders-v1": reject_early_data_writes(inner)})
    async with client(rig.gateway) as http:
        write = await http.post("/v1/orders", headers={**bearer(mint()), "early-data": "1"})
        read = await http.get("/v1/orders/1", headers={**bearer(mint()), "early-data": "1"})
        plain = await http.post("/v1/orders", headers=bearer(mint()))
    assert (write.status_code, read.status_code, plain.status_code) == (425, 200, 200)
    assert [seen(call, "early-data") for call in inner.calls] == [["1"], []]


# --- failures ------------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_upstream_timeout_is_504_and_upstream_exception_is_502_without_leaking_detail() -> (
    None
):
    async def slow(request: UpstreamRequest) -> UpstreamResponse:
        del request
        await asyncio.sleep(5)
        return UpstreamResponse(200)

    async def broken(request: UpstreamRequest) -> UpstreamResponse:
        del request
        raise RuntimeError("secret-internal-detail")

    async def invalid(request: UpstreamRequest) -> UpstreamResponse:
        del request
        return UpstreamResponse(99)

    routes = [
        Route("/slow", "slow", public=True, timeout_s=0.05),
        Route("/broken", "broken", public=True),
        Route("/invalid", "invalid", public=True),
    ]
    rig = build(routes=routes, extra={"slow": slow, "broken": broken, "invalid": invalid})
    async with client(rig.gateway) as http:
        slow_r = await http.get("/slow")
        broken_r = await http.get("/broken")
        invalid_r = await http.get("/invalid")
    assert (slow_r.status_code, broken_r.status_code, invalid_r.status_code) == (504, 502, 502)
    assert b"secret-internal-detail" not in broken_r.content
    assert rig.gateway.stats["upstream_timeout"] == 1
    assert rig.gateway.stats["upstream_error"] == 1
    assert rig.gateway.stats["upstream_invalid"] == 1


async def chunks(count: int, size: int) -> AsyncIterator[bytes]:
    for _ in range(count):
        yield b"x" * size


@pytest.mark.asyncio
async def test_body_cap_applies_to_declared_and_streamed_lengths_and_is_inclusive() -> None:
    cfg = GatewayConfig(internal_key=INTERNAL_KEY, max_body_bytes=10)
    rig = build(config=cfg)
    async with client(rig.gateway) as http:
        declared = await http.post("/v1/orders", headers=bearer(mint()), content=b"x" * 11)
        streamed = await http.post("/v1/orders", headers=bearer(mint()), content=chunks(3, 4))
        assert rig.rec["orders-v1"].calls == []
        exact = await http.post("/v1/orders", headers=bearer(mint()), content=b"x" * 10)
    assert (declared.status_code, streamed.status_code, exact.status_code) == (413, 413, 200)
    assert rig.gateway.stats["body_too_large"] == 2


# --- the anti-pattern ----------------------------------------------------------------------


@pytest.mark.asyncio
async def test_a_schema_aware_gateway_blocks_a_valid_new_service_contract_until_redeployed() -> (
    None
):
    old_client = json.dumps({"sku": "A", "qty": 2, "shipping_zip": "10001"}).encode()
    new_client = json.dumps(
        {"sku": "A", "qty": 2, "ship_to": {"postcode": "10001"}, "gift_note": "hi"}
    ).encode()
    fat_routes = [
        Route(
            "/v1/orders",
            "orders",
            frozenset({"POST"}),
            scope="orders:read",
            body_hook=orders_v1_hook,
        )
    ]
    thin_routes = [Route("/v1/orders", "orders", frozenset({"POST"}), scope="orders:read")]

    fat_orders = Recorder(status=201)
    fat = build(routes=fat_routes, extra={"orders": fat_orders})
    async with client(fat.gateway) as http:
        old = await http.post("/v1/orders", headers=bearer(mint()), content=old_client)
        new = await http.post("/v1/orders", headers=bearer(mint()), content=new_client)
    assert (old.status_code, new.status_code) == (201, 422)
    assert fat.gateway.stats["hook_rejected"] == 1
    assert [json.loads(call.body) for call in fat_orders.calls] == [
        {"sku": "A", "quantity": 2, "ship_to": {"zip": "10001"}}
    ]
    assert hooked_upstreams(fat_routes) == frozenset({"orders"})

    orders = Recorder(status=201)
    thin = build(routes=thin_routes, extra={"orders": orders})
    async with client(thin.gateway) as http:
        new_ok = await http.post("/v1/orders", headers=bearer(mint()), content=new_client)
    assert new_ok.status_code == 201
    assert orders.calls[0].body == new_client
    assert hooked_upstreams(thin_routes) == frozenset()


def test_orders_hook_rewrites_the_client_shape_into_the_service_shape() -> None:
    body = json.dumps({"sku": "A", "qty": 2, "shipping_zip": "10001"}).encode()
    assert json.loads(orders_v1_hook(body)) == {
        "sku": "A",
        "quantity": 2,
        "ship_to": {"zip": "10001"},
    }
