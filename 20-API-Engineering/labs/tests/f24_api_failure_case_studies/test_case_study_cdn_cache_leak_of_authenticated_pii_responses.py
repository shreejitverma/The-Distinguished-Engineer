"""Lab: an edge cache serves user A's profile to user B, and the layers that stop it."""

from __future__ import annotations

from dataclasses import dataclass

import httpx
import pytest

from api_labs.f24_api_failure_case_studies.cdn_cache_leak import (
    CACHE_EVERYTHING,
    TOKENS,
    Clock,
    Edge,
    EdgeConfig,
    Origin,
    OriginPolicy,
    parse_cache_control,
    shared_lifetime,
)

ALICE = {"Authorization": "Bearer tok-alice-EXAMPLE"}
BOB = {"Authorization": "Bearer tok-bob-EXAMPLE"}
ALICE_COOKIE = {"Cookie": "sid=sid-alice"}
BOB_COOKIE = {"Cookie": "sid=sid-bob"}
PRIVATE_NO_STORE = OriginPolicy("private, no-store")


@dataclass(slots=True)
class Rig:
    origin: Origin
    edge: Edge
    clock: Clock

    def client(self) -> httpx.AsyncClient:
        transport = httpx.ASGITransport(app=self.edge)
        return httpx.AsyncClient(transport=transport, base_url="http://test")

    async def get(self, path: str, headers: dict[str, str] | None = None) -> httpx.Response:
        async with self.client() as client:
            return await client.get(path, headers=headers)


def rig(policy: OriginPolicy, config: EdgeConfig | None = None) -> Rig:
    clock = Clock()
    origin = Origin(policy)
    edge = Edge(origin.app(), clock, config or EdgeConfig())
    return Rig(origin, edge, clock)


async def leaks_alice_to_bob(r: Rig, first: dict[str, str], second: dict[str, str]) -> bool:
    """Alice asks first, then Bob; True if Bob's response body is Alice's profile."""
    await r.get("/v1/profile", first)
    reply = await r.get("/v1/profile", second)
    return bool(reply.json().get("user") == "alice")


# (id, origin policy, edge config, first request, second request, expected leak)
MATRIX: list[tuple[str, OriginPolicy, EdgeConfig, dict[str, str], dict[str, str], bool]] = [
    ("compliant-private-no-store", PRIVATE_NO_STORE, EdgeConfig(), ALICE, BOB, False),
    ("cache-everything-ignores-origin", PRIVATE_NO_STORE, CACHE_EVERYTHING, ALICE, BOB, True),
    (
        "authorization-rule-skipped",
        OriginPolicy("max-age=60"),
        EdgeConfig(enforce_authorization_rule=False),
        ALICE,
        BOB,
        True,
    ),
    (
        "authorization-hidden-from-gate",
        OriginPolicy("max-age=60"),
        EdgeConfig(hidden_headers=frozenset({"authorization"})),
        ALICE,
        BOB,
        True,
    ),
    (
        "vary-authorization-blinded-by-hidden-header",
        OriginPolicy("s-maxage=60", vary="Authorization"),
        EdgeConfig(hidden_headers=frozenset({"authorization"})),
        ALICE,
        BOB,
        True,
    ),
    (
        "vary-authorization-honest-edge",
        OriginPolicy("s-maxage=60", vary="Authorization"),
        EdgeConfig(),
        ALICE,
        BOB,
        False,
    ),
    (
        "cookie-auth-max-age-only",
        OriginPolicy("max-age=60"),
        EdgeConfig(),
        ALICE_COOKIE,
        BOB_COOKIE,
        True,
    ),
    (
        "cookie-auth-vary-cookie",
        OriginPolicy("max-age=60", vary="Cookie"),
        EdgeConfig(),
        ALICE_COOKIE,
        BOB_COOKIE,
        False,
    ),
    (
        "cache-everything-keyed-on-credential",
        PRIVATE_NO_STORE,
        EdgeConfig(
            respect_origin=False,
            override_ttl=120,
            enforce_authorization_rule=False,
            key_headers=("authorization",),
        ),
        ALICE,
        BOB,
        False,
    ),
    (
        "cache-everything-bypasses-credentialed",
        PRIVATE_NO_STORE,
        EdgeConfig(
            respect_origin=False,
            override_ttl=120,
            enforce_authorization_rule=False,
            bypass_headers=frozenset({"authorization", "cookie"}),
        ),
        ALICE,
        BOB,
        False,
    ),
]


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("policy", "config", "first", "second", "expected"),
    [case[1:] for case in MATRIX],
    ids=[case[0] for case in MATRIX],
)
async def test_leak_matrix(
    policy: OriginPolicy,
    config: EdgeConfig,
    first: dict[str, str],
    second: dict[str, str],
    expected: bool,
) -> None:
    r = rig(policy, config)
    assert await leaks_alice_to_bob(r, first, second) is expected
    assert (len(r.origin.calls) == 1) is expected


@pytest.mark.unit
@pytest.mark.asyncio
async def test_leaked_body_contains_pii_of_the_first_user() -> None:
    r = rig(PRIVATE_NO_STORE, CACHE_EVERYTHING)
    await r.get("/v1/profile", ALICE)
    reply = await r.get("/v1/profile", BOB)
    assert reply.json() == {
        "user": "alice",
        "email": TOKENS["tok-alice-EXAMPLE"].email,
        "card_last4": TOKENS["tok-alice-EXAMPLE"].card_last4,
    }
    assert reply.headers["cache-status"] == "edge; hit"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_one_origin_call_serves_every_user_inside_the_ttl() -> None:
    r = rig(PRIVATE_NO_STORE, CACHE_EVERYTHING)
    await r.get("/v1/profile", ALICE)
    served = [(await r.get("/v1/profile", BOB)).json()["user"] for _ in range(49)]
    assert served == ["alice"] * 49
    assert len(r.origin.calls) == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_leak_window_ends_at_the_forced_ttl() -> None:
    r = rig(PRIVATE_NO_STORE, CACHE_EVERYTHING)
    await r.get("/v1/profile", ALICE)
    r.clock.advance(119)
    assert (await r.get("/v1/profile", BOB)).json()["user"] == "alice"
    r.clock.advance(1)
    assert (await r.get("/v1/profile", BOB)).json()["user"] == "bob"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_origin_fix_alone_does_not_evict_the_poisoned_entry() -> None:
    r = rig(PRIVATE_NO_STORE, CACHE_EVERYTHING)
    await r.get("/v1/profile", ALICE)
    r.edge.config = EdgeConfig()  # edge now honors the origin
    assert (await r.get("/v1/profile", BOB)).json()["user"] == "alice"
    assert r.edge.purge_all() == 1
    assert (await r.get("/v1/profile", BOB)).json()["user"] == "bob"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_new_key_rule_strands_the_old_entry_without_a_purge() -> None:
    r = rig(PRIVATE_NO_STORE, CACHE_EVERYTHING)
    await r.get("/v1/profile", ALICE)
    r.edge.config = EdgeConfig(
        respect_origin=False,
        override_ttl=120,
        enforce_authorization_rule=False,
        key_headers=("authorization",),
    )
    assert (await r.get("/v1/profile", BOB)).json()["user"] == "bob"
    assert len(r.edge.entries) == 2


@pytest.mark.unit
@pytest.mark.asyncio
async def test_keyed_edge_still_hits_for_the_same_credential() -> None:
    config = EdgeConfig(
        respect_origin=False,
        override_ttl=120,
        enforce_authorization_rule=False,
        key_headers=("authorization",),
    )
    r = rig(PRIVATE_NO_STORE, config)
    await r.get("/v1/profile", ALICE)
    again = await r.get("/v1/profile", ALICE)
    assert again.headers["cache-status"] == "edge; hit"
    assert len(r.origin.calls) == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_bypass_edge_still_caches_the_anonymous_catalog() -> None:
    config = EdgeConfig(bypass_headers=frozenset({"authorization", "cookie"}))
    r = rig(PRIVATE_NO_STORE, config)
    await r.get("/v1/catalog")
    second = await r.get("/v1/catalog")
    assert second.headers["cache-status"] == "edge; hit"
    credentialed = await r.get("/v1/catalog", ALICE)
    assert credentialed.headers["cache-status"] == "edge; fwd=bypass"
    assert [c for c in r.origin.calls if c[0] == "/v1/catalog"] == [
        ("/v1/catalog", "anonymous"),
        ("/v1/catalog", "anonymous"),
    ]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_cache_status_names_why_each_edge_refused_to_store() -> None:
    expected = {
        "private, no-store": "no-store",
        "private, max-age=60": "private",
        "no-cache, max-age=60": "no-cache",
        "max-age=60": "authorization",
    }
    for cache_control, reason in expected.items():
        r = rig(OriginPolicy(cache_control))
        reply = await r.get("/v1/profile", ALICE)
        assert reply.headers["cache-status"] == f"edge; fwd=uri-miss; detail={reason}", (
            cache_control
        )


@pytest.mark.unit
@pytest.mark.asyncio
async def test_response_without_freshness_is_not_stored_even_for_a_cookie_request() -> None:
    r = rig(OriginPolicy(""))
    reply = await r.get("/v1/profile", ALICE_COOKIE)
    assert reply.headers["cache-status"] == "edge; fwd=uri-miss; detail=no-freshness"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_compliant_edge_stores_authorized_response_only_with_an_override_directive() -> None:
    for cache_control, stored in {
        "s-maxage=60": True,
        "public, max-age=60": True,
        "must-revalidate, max-age=60": True,
        "max-age=60": False,
    }.items():
        r = rig(OriginPolicy(cache_control))
        reply = await r.get("/v1/profile", ALICE)
        assert reply.headers["cache-status"].endswith("stored") is stored, cache_control


@pytest.mark.unit
@pytest.mark.asyncio
async def test_vary_star_is_never_reused_even_when_overriding() -> None:
    r = rig(OriginPolicy("private", vary="*"), CACHE_EVERYTHING)
    await r.get("/v1/profile", ALICE)
    assert (await r.get("/v1/profile", BOB)).json()["user"] == "bob"
    assert len(r.origin.calls) == 2


@pytest.mark.unit
@pytest.mark.asyncio
async def test_absent_vary_field_matches_only_another_absent_field() -> None:
    r = rig(OriginPolicy("s-maxage=60", vary="Authorization"))
    await r.get("/v1/profile", ALICE)
    anonymous = await r.get("/v1/profile")
    assert anonymous.status_code == 401
    assert len(r.origin.calls) == 1


@pytest.mark.unit
@pytest.mark.parametrize(
    ("value", "expected"),
    [
        ("s-maxage=10, max-age=60", 10),
        ("max-age=60", 60),
        ("max-age=-1", 0),
        ("max-age=99999999999", 2**31),
        ("private", 0),
    ],
)
def test_shared_lifetime(value: str, expected: int) -> None:
    assert shared_lifetime(parse_cache_control(value)) == expected
