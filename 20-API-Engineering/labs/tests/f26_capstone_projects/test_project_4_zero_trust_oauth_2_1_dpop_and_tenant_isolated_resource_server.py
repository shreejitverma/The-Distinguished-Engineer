"""Acceptance suite for Project 4: S256 PKCE, refresh rotation, DPoP, JWT hardening, tenant BOLA."""

from __future__ import annotations

import hashlib
import hmac
import json
import secrets
from dataclasses import dataclass
from typing import Any
from urllib.parse import parse_qs, urlencode, urlsplit

import httpx
import jwt
import pytest
from cryptography.hazmat.primitives import serialization

from api_labs.f26_capstone_projects.zero_trust_oauth import (
    DPoPKey,
    DPoPPolicy,
    OAuthError,
    World,
    access_token_hash,
    b64url,
    build_world,
    jwk_thumbprint,
    normalize_htu,
    s256_challenge,
)

pytestmark = [pytest.mark.unit]

T0 = 1_700_000_000.0
AS_ENDPOINT = "https://as.example.com/token"
API = "https://api.example.com"
REDIRECT = "https://app.example.com/cb"
FORM = {"content-type": "application/x-www-form-urlencoded"}


class FakeClock:
    def __init__(self) -> None:
        self.now = T0

    def __call__(self) -> float:
        return self.now

    def advance(self, seconds: float) -> None:
        self.now += seconds


@dataclass
class Env:
    clock: FakeClock
    world: World
    client: httpx.AsyncClient


def make_env(**kwargs: Any) -> Env:
    clock = FakeClock()
    world = build_world(clock, **kwargs)
    transport = httpx.ASGITransport(app=world.app)
    return Env(clock, world, httpx.AsyncClient(transport=transport, base_url="http://test"))


def new_verifier() -> str:
    return b64url(secrets.token_bytes(32))


def start(
    env: Env,
    verifier: str,
    *,
    client_id: str = "spa",
    scope: str = "invoices:read invoices:write",
    tenant: str = "acme",
    dpop_jkt: str | None = None,
    challenge_of: str | None = None,
) -> str:
    """Run the authorization endpoint and return the code from the redirect."""
    url = env.world.as_.authorize(
        client_id=client_id,
        redirect_uri=REDIRECT if client_id == "spa" else "https://old.example.com/cb",
        response_type="code",
        code_challenge=s256_challenge(challenge_of or verifier),
        code_challenge_method="S256",
        scope=scope,
        state="xyz",
        subject=f"user-of-{tenant}",
        tenant_id=tenant,
        dpop_jkt=dpop_jkt,
    )
    return parse_qs(urlsplit(url).query)["code"][0]


async def token_call(
    env: Env, form: dict[str, str], key: DPoPKey | None, nonce: str | None = None
) -> httpx.Response:
    headers = dict(FORM)
    if key is not None:
        headers["dpop"] = key.proof(method="POST", url=AS_ENDPOINT, iat=env.clock(), nonce=nonce)
    return await env.client.post("/token", content=urlencode(form), headers=headers)


async def redeem(
    env: Env, code: str, verifier: str, key: DPoPKey | None, client_id: str = "spa"
) -> httpx.Response:
    form = {
        "grant_type": "authorization_code",
        "client_id": client_id,
        "code": code,
        "code_verifier": verifier,
    }
    return await token_call(env, form, key)


async def refresh(
    env: Env,
    refresh_token: str,
    key: DPoPKey | None,
    client_id: str = "spa",
    scope: str | None = None,
) -> httpx.Response:
    form = {"grant_type": "refresh_token", "client_id": client_id, "refresh_token": refresh_token}
    if scope is not None:
        form["scope"] = scope
    return await token_call(env, form, key)


async def login(env: Env, key: DPoPKey, **kwargs: Any) -> dict[str, Any]:
    verifier = new_verifier()
    resp = await redeem(env, start(env, verifier, **kwargs), verifier, key)
    assert resp.status_code == 200, resp.text
    return dict(resp.json())


async def call(
    env: Env,
    tokens: dict[str, Any],
    key: DPoPKey,
    path: str,
    *,
    method: str = "GET",
    json_body: Any = None,
    proof_url: str | None = None,
    proof_method: str | None = None,
    iat: float | None = None,
    nonce: str | None = None,
    proof_for: str | None = None,
) -> httpx.Response:
    access = tokens["access_token"]
    proof = key.proof(
        method=proof_method or method,
        url=proof_url or API + path.split("?")[0],
        iat=env.clock() if iat is None else iat,
        access_token=proof_for or access,
        nonce=nonce,
    )
    headers = {"authorization": f"DPoP {access}", "dpop": proof}
    return await env.client.request(method, path, headers=headers, json=json_body)


def www(resp: httpx.Response) -> str:
    return resp.headers["www-authenticate"]


def claims_of(token: str) -> dict[str, Any]:
    return dict(jwt.decode(token, options={"verify_signature": False}))


def mint(
    env: Env,
    key: DPoPKey,
    *,
    gid: str,
    header: dict[str, Any] | None = None,
    claims: dict[str, Any] | None = None,
    drop: tuple[str, ...] = (),
    signer: Any = None,
) -> str:
    """Sign an access token with the AS key (or `signer`), overriding header and claims."""
    now = int(env.clock())
    body: dict[str, Any] = {
        "iss": env.world.as_.config.issuer,
        "sub": "alice",
        "aud": env.world.as_.config.audience,
        "exp": now + 300,
        "iat": now,
        "jti": "j-1",
        "client_id": "spa",
        "scope": "invoices:read",
        "tenant_id": "acme",
        "gid": gid,
        "cnf": {"jkt": key.jkt},
    }
    body.update(claims or {})
    for name in drop:
        body.pop(name)
    hdr = {"typ": "at+jwt", "kid": env.world.as_.config.kid, **(header or {})}
    private = signer if signer is not None else env.world.as_.signing_key
    return jwt.encode(body, private, algorithm="ES256", headers=hdr)


async def live_gid(env: Env, key: DPoPKey) -> str:
    """Grant id of a real, active grant, so a minted token is judged on its own defects."""
    return str(claims_of((await login(env, key))["access_token"])["gid"])


def forge(header: dict[str, Any], payload: dict[str, Any], sig: bytes = b"") -> str:
    def enc(obj: dict[str, Any]) -> str:
        return b64url(json.dumps(obj, separators=(",", ":")).encode())

    return f"{enc(header)}.{enc(payload)}.{b64url(sig)}"


# ---------------------------------------------------------------------------
# PKCE
# ---------------------------------------------------------------------------


def test_s256_matches_rfc_7636_appendix_b_vector() -> None:
    verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    assert s256_challenge(verifier) == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"


def test_authorize_redirect_carries_code_state_and_issuer() -> None:
    env = make_env()
    url = env.world.as_.authorize(
        client_id="spa",
        redirect_uri=REDIRECT,
        response_type="code",
        code_challenge=s256_challenge(new_verifier()),
        code_challenge_method="S256",
        scope="invoices:read",
        state="s-1",
        subject="alice",
        tenant_id="acme",
    )
    parts = urlsplit(url)
    query = parse_qs(parts.query)
    assert f"{parts.scheme}://{parts.netloc}{parts.path}" == REDIRECT
    assert query["state"] == ["s-1"]
    assert query["iss"] == ["https://as.example.com"]
    assert len(query["code"][0]) >= 43


@pytest.mark.parametrize(
    ("challenge", "method"),
    [
        (None, None),
        (None, "S256"),
        ("E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", None),
        ("E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "plain"),
        ("E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-c", "S256"),
        ("E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cMx", "S256"),
        ("E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw+cM", "S256"),
    ],
)
def test_authorize_rejects_missing_plain_and_malformed_pkce(
    challenge: str | None, method: str | None
) -> None:
    env = make_env()
    with pytest.raises(OAuthError) as caught:
        env.world.as_.authorize(
            client_id="spa",
            redirect_uri=REDIRECT,
            response_type="code",
            code_challenge=challenge,
            code_challenge_method=method,
            scope="invoices:read",
            state="s",
            subject="alice",
            tenant_id="acme",
        )
    assert caught.value.error == "invalid_request"
    assert caught.value.redirectable


@pytest.mark.parametrize(
    "bad_uri",
    [
        REDIRECT + "/",
        REDIRECT.upper(),
        REDIRECT + "?x=1",
        "https://app.example.com",
        "http://app.example.com/cb",
        "https://evil.example.com/cb",
    ],
)
def test_authorize_redirect_uri_is_exact_match_and_never_redirects_on_mismatch(
    bad_uri: str,
) -> None:
    env = make_env()
    with pytest.raises(OAuthError) as caught:
        env.world.as_.authorize(
            client_id="spa",
            redirect_uri=bad_uri,
            response_type="code",
            code_challenge=s256_challenge(new_verifier()),
            code_challenge_method="S256",
            scope="invoices:read",
            state="s",
            subject="alice",
            tenant_id="acme",
        )
    assert caught.value.error == "invalid_request"
    assert not caught.value.redirectable


def test_authorize_rejects_implicit_response_type_and_unregistered_scope() -> None:
    env = make_env()
    base: dict[str, Any] = {
        "client_id": "legacy",
        "redirect_uri": "https://old.example.com/cb",
        "code_challenge": s256_challenge(new_verifier()),
        "code_challenge_method": "S256",
        "state": "s",
        "subject": "alice",
        "tenant_id": "acme",
    }
    with pytest.raises(OAuthError) as implicit:
        env.world.as_.authorize(response_type="token", scope="invoices:read", **base)
    assert implicit.value.error == "unsupported_response_type"
    with pytest.raises(OAuthError) as scope:
        env.world.as_.authorize(response_type="code", scope="invoices:write", **base)
    assert scope.value.error == "invalid_scope"


@pytest.mark.asyncio
@pytest.mark.parametrize("verifier", ["a" * 42, "a" * 129, "!" * 43, "a" * 42 + " "])
async def test_token_rejects_verifier_outside_rfc_7636_abnf_even_if_its_hash_matches(
    verifier: str,
) -> None:
    env = make_env()
    key = DPoPKey()
    code = start(env, verifier, challenge_of=verifier)  # the stored challenge matches this verifier
    bad = await redeem(env, code, verifier, key)
    assert bad.status_code == 400
    assert bad.json()["error"] == "invalid_grant"


@pytest.mark.asyncio
async def test_wrong_verifier_fails_without_burning_the_code() -> None:
    env = make_env()
    key, verifier = DPoPKey(), new_verifier()
    code = start(env, verifier)
    bad = await redeem(env, code, new_verifier(), key)
    assert bad.json() == {
        "error": "invalid_grant",
        "error_description": "PKCE verification failed",
    }
    good = await redeem(env, code, verifier, key)
    assert good.status_code == 200


@pytest.mark.asyncio
async def test_second_valid_redemption_revokes_every_token_from_the_code() -> None:
    env = make_env()
    key, verifier = DPoPKey(), new_verifier()
    code = start(env, verifier)
    first = (await redeem(env, code, verifier, key)).json()
    assert (await call(env, first, key, "/invoices")).status_code == 200
    again = await redeem(env, code, verifier, DPoPKey())
    assert again.json()["error"] == "invalid_grant"
    after = await call(env, first, key, "/invoices")
    assert after.status_code == 401
    assert 'error="invalid_token"' in www(after)
    reused = await refresh(env, first["refresh_token"], key)
    assert reused.json()["error"] == "invalid_grant"


@pytest.mark.asyncio
async def test_replay_with_wrong_verifier_must_not_revoke_the_legitimate_grant() -> None:
    env = make_env()
    key, verifier = DPoPKey(), new_verifier()
    code = start(env, verifier)
    first = (await redeem(env, code, verifier, key)).json()
    attack = await redeem(env, code, new_verifier(), DPoPKey())
    assert attack.json()["error"] == "invalid_grant"
    assert (await call(env, first, key, "/invoices")).status_code == 200


@pytest.mark.asyncio
async def test_code_expires_after_its_ttl() -> None:
    env = make_env()
    key, verifier = DPoPKey(), new_verifier()
    code = start(env, verifier)
    env.clock.advance(60)
    resp = await redeem(env, code, verifier, key)
    assert resp.json()["error_description"] == "authorization code expired"


@pytest.mark.asyncio
async def test_code_is_bound_to_the_client_that_requested_it() -> None:
    env = make_env()
    verifier = new_verifier()
    code = start(env, verifier, client_id="legacy", scope="invoices:read")
    resp = await redeem(env, code, verifier, DPoPKey(), client_id="spa")
    assert resp.json()["error"] == "invalid_grant"
    assert (await redeem(env, code, verifier, None, client_id="legacy")).status_code == 200


@pytest.mark.asyncio
async def test_dpop_jkt_binds_the_code_to_one_key() -> None:
    env = make_env()
    owner, thief, verifier = DPoPKey(), DPoPKey(), new_verifier()
    code = start(env, verifier, dpop_jkt=owner.jkt)
    stolen = await redeem(env, code, verifier, thief)
    assert stolen.json()["error"] == "invalid_grant"
    ok = await redeem(env, code, verifier, owner)
    assert ok.status_code == 200
    assert claims_of(ok.json()["access_token"])["cnf"] == {"jkt": owner.jkt}


# ---------------------------------------------------------------------------
# Token endpoint wire contract
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_token_response_is_a_dpop_bound_at_jwt_with_no_store() -> None:
    env = make_env()
    key = DPoPKey()
    verifier = new_verifier()
    resp = await redeem(env, start(env, verifier), verifier, key)
    body = resp.json()
    assert resp.headers["cache-control"] == "no-store"
    assert resp.headers["pragma"] == "no-cache"
    assert body["token_type"] == "DPoP"  # noqa: S105
    header = jwt.get_unverified_header(body["access_token"])
    assert (header["typ"], header["alg"]) == ("at+jwt", "ES256")
    claims = claims_of(body["access_token"])
    assert claims["cnf"] == {"jkt": key.jkt}
    assert claims["tenant_id"] == "acme"
    assert claims["exp"] - claims["iat"] == body["expires_in"] == 300
    assert claims["aud"] == "https://api.example.com"


@pytest.mark.asyncio
async def test_token_endpoint_requires_a_proof_from_a_dpop_bound_client() -> None:
    env = make_env()
    verifier = new_verifier()
    resp = await redeem(env, start(env, verifier), verifier, None)
    assert resp.status_code == 400
    assert resp.json()["error"] == "invalid_dpop_proof"


@pytest.mark.asyncio
async def test_token_endpoint_rejects_repeated_parameters_and_wrong_content_type() -> None:
    env = make_env()
    key, verifier = DPoPKey(), new_verifier()
    code = start(env, verifier)
    proof = key.proof(method="POST", url=AS_ENDPOINT, iat=env.clock())
    body = urlencode(
        {
            "grant_type": "authorization_code",
            "client_id": "spa",
            "code": code,
            "code_verifier": verifier,
        }
    )
    repeated = await env.client.post(
        "/token", content=body + "&code=other", headers={**FORM, "dpop": proof}
    )
    assert repeated.json()["error_description"] == "repeated parameter"
    wrong = await env.client.post(
        "/token", content=body, headers={"content-type": "application/json", "dpop": proof}
    )
    assert wrong.json()["error"] == "invalid_request"
    unknown = await token_call(env, {"grant_type": "password", "client_id": "spa"}, key)
    assert unknown.json()["error"] == "unsupported_grant_type"


# ---------------------------------------------------------------------------
# Refresh-token rotation (RFC 9700 Section 4.14.2)
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_refresh_rotates_and_reuse_revokes_the_whole_family() -> None:
    env = make_env()
    key = DPoPKey()
    first = await login(env, key)
    second = (await refresh(env, first["refresh_token"], key)).json()
    assert second["refresh_token"] != first["refresh_token"]
    assert (await call(env, second, key, "/invoices")).status_code == 200
    replay = await refresh(env, first["refresh_token"], key)
    assert replay.json()["error_description"].startswith("refresh token reuse detected")
    newest = await refresh(env, second["refresh_token"], key)
    assert newest.json()["error"] == "invalid_grant"
    dead = await call(env, second, key, "/invoices")
    assert dead.status_code == 401
    assert "grant revoked" in www(dead)


@pytest.mark.asyncio
async def test_unknown_refresh_token_revokes_nothing() -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key)
    bogus = await refresh(env, "not-a-real-token", key)
    assert bogus.json()["error"] == "invalid_grant"
    assert (await refresh(env, tokens["refresh_token"], key)).status_code == 200


@pytest.mark.asyncio
async def test_refresh_token_is_bound_to_the_key_and_a_foreign_key_does_not_revoke() -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key)
    thief = await refresh(env, tokens["refresh_token"], DPoPKey())
    assert thief.json()["error"] == "invalid_dpop_proof"
    keyless = await refresh(env, tokens["refresh_token"], None)
    assert keyless.json()["error"] == "invalid_dpop_proof"
    assert (await refresh(env, tokens["refresh_token"], key)).status_code == 200


@pytest.mark.asyncio
async def test_refresh_can_narrow_scope_but_never_widen_it() -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key, scope="invoices:read")
    widen = await refresh(env, tokens["refresh_token"], key, scope="invoices:read invoices:write")
    assert widen.json()["error"] == "invalid_scope"
    full = await login(env, key)
    narrow = (await refresh(env, full["refresh_token"], key, scope="invoices:read")).json()
    assert narrow["scope"] == "invoices:read"
    denied = await call(env, narrow, key, "/invoices", method="POST", json_body={"amount_cents": 1})
    assert denied.status_code == 403


@pytest.mark.asyncio
async def test_refresh_token_expires_and_is_stored_only_as_a_hash() -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key)
    stored = env.world.as_.stored_refresh_keys()
    assert tokens["refresh_token"] not in stored
    assert hashlib.sha256(tokens["refresh_token"].encode()).hexdigest() in stored
    env.clock.advance(30 * 86400)
    late = await refresh(env, tokens["refresh_token"], key)
    assert late.json()["error_description"] == "refresh token expired"


@pytest.mark.asyncio
async def test_non_dpop_public_client_gets_bearer_tokens_and_rotation_still_protects_it() -> None:
    env = make_env(accept_bearer=True)
    verifier = new_verifier()
    code = start(env, verifier, client_id="legacy", scope="invoices:read")
    first = (await redeem(env, code, verifier, None, client_id="legacy")).json()
    assert first["token_type"] == "Bearer"  # noqa: S105
    assert "cnf" not in claims_of(first["access_token"])
    ok = await env.client.get(
        "/invoices", headers={"authorization": f"Bearer {first['access_token']}"}
    )
    assert ok.status_code == 200
    second = (await refresh(env, first["refresh_token"], None, client_id="legacy")).json()
    reuse = await refresh(env, first["refresh_token"], None, client_id="legacy")
    assert reuse.json()["error"] == "invalid_grant"
    gone = await env.client.get(
        "/invoices", headers={"authorization": f"Bearer {second['access_token']}"}
    )
    assert gone.status_code == 401


# ---------------------------------------------------------------------------
# DPoP proof checklist at the resource server (RFC 9449 Section 4.3)
# ---------------------------------------------------------------------------


@pytest.mark.parametrize(
    ("raw", "expected"),
    [
        ("HTTPS://API.Example.COM:443/invoices?x=1#frag", "https://api.example.com/invoices"),
        ("http://api.example.com:80/a", "http://api.example.com/a"),
        ("https://api.example.com", "https://api.example.com/"),
        ("https://api.example.com:8443/a", "https://api.example.com:8443/a"),
        ("https://api.example.com/a%2fb", "https://api.example.com/a%2Fb"),
    ],
)
def test_normalize_htu(raw: str, expected: str) -> None:
    assert normalize_htu(raw) == expected


def test_normalize_htu_keeps_path_case_and_trailing_slash_significant() -> None:
    assert normalize_htu("https://a.example/Inv") != normalize_htu("https://a.example/inv")
    assert normalize_htu("https://a.example/inv/") != normalize_htu("https://a.example/inv")


def test_jwk_thumbprint_ignores_optional_members_and_rejects_other_key_types() -> None:
    key = DPoPKey()
    assert jwk_thumbprint({**key.jwk, "kid": "x", "use": "sig"}) == key.jkt
    with pytest.raises(ValueError, match="EC P-256"):
        jwk_thumbprint({"kty": "RSA", "n": "x", "e": "AQAB"})


@pytest.mark.asyncio
async def test_valid_proof_is_accepted_and_query_string_is_ignored_for_htu() -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key)
    plain = await call(env, tokens, key, "/invoices")
    assert plain.status_code == 200
    with_query = await call(env, tokens, key, "/invoices?limit=1")
    assert with_query.status_code == 200


@pytest.mark.asyncio
async def test_same_proof_twice_is_a_replay() -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key)
    proof = key.proof(
        method="GET", url=API + "/invoices", iat=env.clock(), access_token=tokens["access_token"]
    )
    headers = {"authorization": f"DPoP {tokens['access_token']}", "dpop": proof}
    assert (await env.client.get("/invoices", headers=headers)).status_code == 200
    second = await env.client.get("/invoices", headers=headers)
    assert second.status_code == 401
    assert 'error="invalid_dpop_proof"' in www(second)


@pytest.mark.asyncio
async def test_replay_cache_outlives_the_whole_iat_acceptance_window() -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key)
    proof = key.proof(
        method="GET", url=API + "/invoices", iat=env.clock(), access_token=tokens["access_token"]
    )
    headers = {"authorization": f"DPoP {tokens['access_token']}", "dpop": proof}
    env.clock.advance(-5)  # first use at the earliest accepted moment (iat is 5 s in the future)
    assert (await env.client.get("/invoices", headers=headers)).status_code == 200
    env.clock.advance(5 + 60)  # exactly iat + max_age: the iat check still passes here
    at_edge = await env.client.get("/invoices", headers=headers)
    assert at_edge.status_code == 401
    assert at_edge.json()["error_description"] == "jti already used"
    env.clock.advance(1)
    stale = await env.client.get("/invoices", headers=headers)
    assert stale.status_code == 401


@pytest.mark.asyncio
async def test_same_jti_from_two_keys_is_not_a_replay() -> None:
    env = make_env()
    one, two = DPoPKey(), DPoPKey()
    a, b = await login(env, one), await login(env, two, tenant="globex")
    for tokens, key in ((a, one), (b, two)):
        proof = key.proof(
            method="GET",
            url=API + "/invoices",
            iat=env.clock(),
            access_token=tokens["access_token"],
            jti="shared-jti",
        )
        resp = await env.client.get(
            "/invoices", headers={"authorization": f"DPoP {tokens['access_token']}", "dpop": proof}
        )
        assert resp.status_code == 200


@pytest.mark.asyncio
async def test_proof_bound_to_another_method_or_target_is_rejected() -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key)
    wrong_method = await call(env, tokens, key, "/invoices", proof_method="POST")
    assert wrong_method.status_code == 401
    wrong_path = await call(env, tokens, key, "/invoices", proof_url=API + "/invoices/inv_1")
    assert wrong_path.status_code == 401
    wrong_host = await call(
        env, tokens, key, "/invoices", proof_url="https://evil.example.com/invoices"
    )
    assert wrong_host.status_code == 401
    lowercase = await call(env, tokens, key, "/invoices", proof_method="get")
    assert lowercase.status_code == 401
    assert (await call(env, tokens, key, "/invoices")).status_code == 200


@pytest.mark.asyncio
async def test_proof_for_another_access_token_is_rejected_by_ath() -> None:
    env = make_env()
    key = DPoPKey()
    one, two = await login(env, key), await login(env, key)
    swapped = await call(env, one, key, "/invoices", proof_for=two["access_token"])
    assert swapped.status_code == 401
    assert "ath" in swapped.json()["error_description"]


@pytest.mark.asyncio
async def test_token_bound_to_one_key_rejects_a_valid_proof_from_another_key() -> None:
    env = make_env()
    owner, thief = DPoPKey(), DPoPKey()
    tokens = await login(env, owner)
    resp = await call(env, tokens, thief, "/invoices")
    assert resp.status_code == 401
    assert 'error="invalid_token"' in www(resp)
    assert resp.json()["error_description"] == "Invalid DPoP key binding"


@pytest.mark.asyncio
async def test_missing_duplicate_and_untyped_proofs_are_rejected() -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key)
    auth = {"authorization": f"DPoP {tokens['access_token']}"}
    assert (await env.client.get("/invoices", headers=auth)).status_code == 401
    good = key.proof(
        method="GET", url=API + "/invoices", iat=env.clock(), access_token=tokens["access_token"]
    )
    other = key.proof(
        method="GET", url=API + "/invoices", iat=env.clock(), access_token=tokens["access_token"]
    )
    two = httpx.Headers([("authorization", auth["authorization"]), ("dpop", good), ("dpop", other)])
    assert (await env.client.get("/invoices", headers=two)).status_code == 401
    untyped = key.proof(
        method="GET",
        url=API + "/invoices",
        iat=env.clock(),
        access_token=tokens["access_token"],
        typ="JWT",
    )
    resp = await env.client.get("/invoices", headers={**auth, "dpop": untyped})
    assert resp.json()["error_description"] == "typ must be dpop+jwt"


@pytest.mark.asyncio
@pytest.mark.parametrize("alg", ["none", "HS256"])
async def test_proof_with_none_or_symmetric_alg_is_rejected(alg: str) -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key)
    header = {"typ": "dpop+jwt", "alg": alg, "jwk": key.jwk}
    payload = {
        "jti": "f-1",
        "htm": "GET",
        "htu": API + "/invoices",
        "iat": int(env.clock()),
        "ath": access_token_hash(tokens["access_token"]),
    }
    signature = hmac.new(b"anything", b"x", hashlib.sha256).digest() if alg == "HS256" else b""
    resp = await env.client.get(
        "/invoices",
        headers={
            "authorization": f"DPoP {tokens['access_token']}",
            "dpop": forge(header, payload, signature),
        },
    )
    assert resp.status_code == 401
    assert resp.json()["error_description"] == "alg not acceptable"


@pytest.mark.asyncio
async def test_proof_whose_jwk_carries_private_material_is_rejected() -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key)
    leaky = key.sign(
        {
            "jti": "p-1",
            "htm": "GET",
            "htu": API + "/invoices",
            "iat": int(env.clock()),
            "ath": access_token_hash(tokens["access_token"]),
        },
        headers={"typ": "dpop+jwt", "jwk": {**key.jwk, "d": "AAAA"}},
    )
    resp = await env.client.get(
        "/invoices", headers={"authorization": f"DPoP {tokens['access_token']}", "dpop": leaky}
    )
    assert resp.json()["error_description"] == "jwk must not contain private key material"


@pytest.mark.asyncio
async def test_proof_signed_by_a_different_key_than_its_jwk_is_rejected() -> None:
    env = make_env()
    key, other = DPoPKey(), DPoPKey()
    tokens = await login(env, key)
    forged = other.sign(
        {
            "jti": "s-1",
            "htm": "GET",
            "htu": API + "/invoices",
            "iat": int(env.clock()),
            "ath": access_token_hash(tokens["access_token"]),
        },
        headers={"typ": "dpop+jwt", "jwk": key.jwk},
    )
    resp = await env.client.get(
        "/invoices", headers={"authorization": f"DPoP {tokens['access_token']}", "dpop": forged}
    )
    assert resp.status_code == 401
    assert resp.json()["error_description"] == "signature or claims invalid"


@pytest.mark.asyncio
@pytest.mark.parametrize(("offset", "status"), [(-60, 200), (-61, 401), (5, 200), (6, 401)])
async def test_proof_iat_window_is_60s_back_and_5s_forward(offset: int, status: int) -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key)
    resp = await call(env, tokens, key, "/invoices", iat=env.clock() + offset)
    assert resp.status_code == status


@pytest.mark.asyncio
async def test_bound_token_sent_as_bearer_is_a_downgrade_and_is_refused() -> None:
    env = make_env(accept_bearer=True)
    key = DPoPKey()
    tokens = await login(env, key)
    resp = await env.client.get(
        "/invoices", headers={"authorization": f"Bearer {tokens['access_token']}"}
    )
    assert resp.status_code == 401
    assert resp.json()["error_description"] == "DPoP-bound token sent as Bearer"
    assert (await call(env, tokens, key, "/invoices")).status_code == 200


@pytest.mark.asyncio
async def test_token_in_query_string_is_ignored_and_challenges_are_rfc_shaped() -> None:
    env = make_env(accept_bearer=True)
    key = DPoPKey()
    tokens = await login(env, key)
    via_query = await env.client.get("/invoices", params={"access_token": tokens["access_token"]})
    assert via_query.status_code == 401
    assert www(via_query) == 'Bearer, DPoP algs="ES256"'
    strict = make_env()
    none = await strict.client.get("/invoices")
    assert www(none) == 'DPoP algs="ES256"'
    basic = await strict.client.get("/invoices", headers={"authorization": "Basic YTpi"})
    assert basic.status_code == 401
    assert "error" not in www(basic)


@pytest.mark.asyncio
async def test_scheme_is_case_insensitive_and_duplicate_authorization_is_a_400() -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key)
    proof = key.proof(
        method="GET", url=API + "/invoices", iat=env.clock(), access_token=tokens["access_token"]
    )
    lower = await env.client.get(
        "/invoices", headers={"authorization": f"dpop {tokens['access_token']}", "dpop": proof}
    )
    assert lower.status_code == 200
    doubled = httpx.Headers(
        [
            ("authorization", f"DPoP {tokens['access_token']}"),
            ("authorization", f"Bearer {tokens['access_token']}"),
        ]
    )
    resp = await env.client.get("/invoices", headers=doubled)
    assert resp.status_code == 400
    assert 'error="invalid_request"' in www(resp)


# ---------------------------------------------------------------------------
# Server-provided nonces and the replay cache bound
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_resource_server_nonce_challenge_retry_and_expiry() -> None:
    env = make_env(rs_nonce=True)
    key = DPoPKey()
    tokens = await login(env, key)
    first = await call(env, tokens, key, "/invoices")
    assert first.status_code == 401
    assert 'error="use_dpop_nonce"' in www(first)
    nonce = first.headers["dpop-nonce"]
    assert (await call(env, tokens, key, "/invoices", nonce=nonce)).status_code == 200
    assert (
        await call(env, tokens, key, "/invoices", nonce=nonce)
    ).status_code == 200  # nonce reuse is fine
    garbage = await call(env, tokens, key, "/invoices", nonce="AAAA")
    assert garbage.headers["dpop-nonce"]
    env.clock.advance(301)
    tokens = await login(env, key)  # the 300 s access token has expired; the nonce is the subject
    stale = await call(env, tokens, key, "/invoices", nonce=nonce)
    assert stale.status_code == 401
    assert 'error="use_dpop_nonce"' in www(stale)
    assert stale.headers["dpop-nonce"] != nonce


@pytest.mark.asyncio
async def test_authorization_server_nonce_is_a_400_with_a_dpop_nonce_header() -> None:
    env = make_env(as_nonce=True)
    key, verifier = DPoPKey(), new_verifier()
    code = start(env, verifier)
    first = await redeem(env, code, verifier, key)
    assert first.status_code == 400
    assert first.json()["error"] == "use_dpop_nonce"
    form = {
        "grant_type": "authorization_code",
        "client_id": "spa",
        "code": code,
        "code_verifier": verifier,
    }
    retry = await token_call(env, form, key, nonce=first.headers["dpop-nonce"])
    assert retry.status_code == 200


@pytest.mark.asyncio
async def test_replay_cache_fails_closed_when_full_and_recovers_after_ttl() -> None:
    env = make_env(policy=DPoPPolicy(max_replay_entries=2))
    key = DPoPKey()
    tokens = await login(env, key)  # the token-endpoint verifier is separate from the RS verifier
    assert (await call(env, tokens, key, "/invoices")).status_code == 200
    assert (await call(env, tokens, key, "/invoices")).status_code == 200
    full = await call(env, tokens, key, "/invoices")
    assert full.status_code == 503
    env.clock.advance(66)
    fresh = await login(env, key)
    assert (await call(env, fresh, key, "/invoices")).status_code == 200


# ---------------------------------------------------------------------------
# RFC 8725 / RFC 9068 access-token hardening
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_a_correctly_minted_control_token_is_accepted() -> None:
    env = make_env()
    key = DPoPKey()
    gid = await live_gid(env, key)
    token = mint(env, key, gid=gid)
    resp = await call(env, {"access_token": token}, key, "/invoices")
    assert resp.status_code == 200


@pytest.mark.asyncio
async def test_application_at_jwt_long_form_is_accepted_per_rfc_9068() -> None:
    env = make_env()
    key = DPoPKey()
    gid = await live_gid(env, key)
    token = mint(env, key, gid=gid, header={"typ": "application/at+jwt"})
    assert (await call(env, {"access_token": token}, key, "/invoices")).status_code == 200


@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("label", "header", "claims", "drop"),
    [
        ("id-token style typ", {"typ": "JWT"}, {}, ()),
        ("wrong kid", {"kid": "other"}, {}, ()),
        ("wrong audience", {}, {"aud": "https://other-api.example.com"}, ()),
        ("audience list without us", {}, {"aud": ["https://a.example", "https://b.example"]}, ()),
        ("wrong issuer", {}, {"iss": "https://evil.example.com"}, ()),
        ("expired", {}, {"exp": int(T0)}, ()),
        ("missing tenant", {}, {}, ("tenant_id",)),
        ("missing jti", {}, {}, ("jti",)),
        ("missing aud", {}, {}, ("aud",)),
        ("empty tenant", {}, {"tenant_id": ""}, ()),
        ("non-string exp", {}, {"exp": "9999999999"}, ()),
    ],
)
async def test_access_token_validation_rejects_each_defect(
    label: str, header: dict[str, Any], claims: dict[str, Any], drop: tuple[str, ...]
) -> None:
    env = make_env()
    key = DPoPKey()
    gid = await live_gid(env, key)
    token = mint(env, key, gid=gid, header=header, claims=claims, drop=drop)
    resp = await call(env, {"access_token": token}, key, "/invoices")
    assert resp.status_code == 401, label
    assert 'error="invalid_token"' in www(resp), label


@pytest.mark.asyncio
async def test_token_signed_by_an_attacker_key_with_a_valid_looking_header_is_rejected() -> None:
    from cryptography.hazmat.primitives.asymmetric import ec

    env = make_env()
    key = DPoPKey()
    gid = await live_gid(env, key)
    token = mint(env, key, gid=gid, signer=ec.generate_private_key(ec.SECP256R1()))
    resp = await call(env, {"access_token": token}, key, "/invoices")
    assert resp.status_code == 401


@pytest.mark.asyncio
async def test_alg_none_and_hs256_public_key_confusion_are_rejected() -> None:
    env = make_env()
    key = DPoPKey()
    gid = await live_gid(env, key)
    good = jwt.decode(mint(env, key, gid=gid), options={"verify_signature": False})
    pem = env.world.as_.signing_key.public_key().public_bytes(
        serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo
    )
    for alg in ("none", "HS256"):
        header = {"alg": alg, "typ": "at+jwt", "kid": env.world.as_.config.kid}
        signing_input = forge(header, good).rsplit(".", 1)[0]
        mac = (
            hmac.new(pem, signing_input.encode(), hashlib.sha256).digest()
            if alg == "HS256"
            else b""
        )
        token = f"{signing_input}.{b64url(mac)}"
        resp = await call(env, {"access_token": token}, key, "/invoices")
        assert resp.status_code == 401, alg


@pytest.mark.asyncio
async def test_token_expires_exactly_at_exp() -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key)
    env.clock.advance(299)
    assert (await call(env, tokens, key, "/invoices")).status_code == 200
    env.clock.advance(1)
    expired = await call(env, tokens, key, "/invoices")
    assert expired.status_code == 401
    assert expired.json()["error_description"] == "token expired"


# ---------------------------------------------------------------------------
# Tenant isolation and BOLA (OWASP API1:2023)
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_same_invoice_id_in_two_tenants_resolves_by_the_token_tenant() -> None:
    env = make_env()
    ka, kb = DPoPKey(), DPoPKey()
    acme, globex = await login(env, ka, tenant="acme"), await login(env, kb, tenant="globex")
    a = await call(env, acme, ka, "/invoices", method="POST", json_body={"amount_cents": 100})
    b = await call(env, globex, kb, "/invoices", method="POST", json_body={"amount_cents": 999})
    assert a.json()["id"] == b.json()["id"] == "inv_1"
    assert (await call(env, acme, ka, "/invoices/inv_1")).json()["amount_cents"] == 100
    assert (await call(env, globex, kb, "/invoices/inv_1")).json()["amount_cents"] == 999


@pytest.mark.asyncio
async def test_cross_tenant_read_is_a_404_identical_to_a_missing_object() -> None:
    env = make_env()
    ka, kb = DPoPKey(), DPoPKey()
    acme, globex = await login(env, ka, tenant="acme"), await login(env, kb, tenant="globex")
    await call(env, globex, kb, "/invoices", method="POST", json_body={"amount_cents": 999})
    own = await call(env, globex, kb, "/tenants/globex/invoices/inv_1")
    assert own.status_code == 200
    cross = await call(env, acme, ka, "/tenants/globex/invoices/inv_1")
    missing = await call(env, acme, ka, "/tenants/acme/invoices/inv_1")
    unscoped_cross = await call(env, acme, ka, "/invoices/inv_1")
    assert cross.status_code == missing.status_code == unscoped_cross.status_code == 404
    assert cross.content == missing.content == unscoped_cross.content
    assert b"999" not in cross.content


@pytest.mark.asyncio
async def test_list_and_create_never_leave_the_token_tenant() -> None:
    env = make_env()
    ka, kb = DPoPKey(), DPoPKey()
    acme, globex = await login(env, ka, tenant="acme"), await login(env, kb, tenant="globex")
    for amount in (1, 2):
        await call(env, acme, ka, "/invoices", method="POST", json_body={"amount_cents": amount})
    await call(env, globex, kb, "/invoices", method="POST", json_body={"amount_cents": 3})
    assert [
        i["amount_cents"] for i in (await call(env, acme, ka, "/invoices")).json()["items"]
    ] == [1, 2]
    assert [
        i["amount_cents"] for i in (await call(env, globex, kb, "/invoices")).json()["items"]
    ] == [3]
    smuggle = await call(
        env,
        acme,
        ka,
        "/invoices",
        method="POST",
        json_body={"amount_cents": 5, "tenant_id": "globex"},
    )
    assert smuggle.status_code == 400
    assert len(env.world.store.list("globex")) == 1


@pytest.mark.asyncio
async def test_missing_scope_is_403_insufficient_scope_with_a_scope_hint() -> None:
    env = make_env()
    key = DPoPKey()
    tokens = await login(env, key, scope="invoices:read")
    resp = await call(env, tokens, key, "/invoices", method="POST", json_body={"amount_cents": 1})
    assert resp.status_code == 403
    assert 'error="insufficient_scope"' in www(resp)
    assert 'scope="invoices:write"' in www(resp)


def test_store_has_no_unscoped_lookup() -> None:
    env = make_env()
    env.world.store.create("acme", 1)
    env.world.store.create("globex", 2)
    assert env.world.store.get("acme", "inv_1") is not None
    assert env.world.store.get("globex", "inv_1") is not None
    assert env.world.store.get("initech", "inv_1") is None
    assert {i.amount_cents for i in env.world.store.list("acme")} == {1}


@pytest.mark.asyncio
async def test_end_to_end_authorize_redeem_call_refresh_call() -> None:
    env = make_env()
    key = DPoPKey()
    first = await login(env, key, tenant="acme")
    created = await call(
        env, first, key, "/invoices", method="POST", json_body={"amount_cents": 4200}
    )
    assert created.status_code == 201
    second = (await refresh(env, first["refresh_token"], key)).json()
    fetched = await call(env, second, key, "/invoices/inv_1")
    assert fetched.json() == {"id": "inv_1", "amount_cents": 4200}
    assert claims_of(second["access_token"])["gid"] == claims_of(first["access_token"])["gid"]
    assert claims_of(second["access_token"])["jti"] != claims_of(first["access_token"])["jti"]
