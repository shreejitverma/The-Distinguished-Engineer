"""Lab for API-Security-and-OWASP-Top-10-2023-Verification-Checklist."""

from __future__ import annotations

import base64
import datetime as dt
import hashlib
import hmac
import json
import socket
import ssl
import threading
import time
import warnings
from dataclasses import replace
from typing import TYPE_CHECKING, Any

import httpx
import jwt
import pytest
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID
from fastapi import Depends, FastAPI
from fastapi.security import HTTPBearer
from starlette.applications import Starlette
from starlette.responses import PlainTextResponse
from starlette.routing import Route

from api_labs.f27_reference import api_security_checklist as sec
from api_labs.f27_reference.api_security_checklist import (
    CONTROLS,
    OWASP_API_TOP10_2023,
    AccessTokenPolicy,
    AuthorizationCodeStore,
    Finding,
    OAuthError,
    RefreshTokenStore,
    RegisteredClient,
    Report,
    SecurityHeadersMiddleware,
    TokenRejected,
    VerificationKey,
    audit_docs_exposure,
    audit_hsts,
    audit_openapi_security,
    audit_response_headers,
    audit_ssl_context,
    bearer_token_from_request,
    coverage_gaps,
    early_data_verdict,
    parse_hsts,
    redirect_uri_matches,
    s256_challenge,
    validate_authorization_request,
    verify_access_token,
)

if TYPE_CHECKING:
    from pathlib import Path

    from starlette.requests import Request
    from starlette.types import ASGIApp, Message, Receive, Scope, Send

ISS = "https://as.example.test"
AUD = "https://api.example.test/orders"
KID = "key-2026-11"


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------


def _b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


@pytest.fixture(scope="module")
def ec_key() -> ec.EllipticCurvePrivateKey:
    return ec.generate_private_key(ec.SECP256R1())


@pytest.fixture(scope="module")
def keys(ec_key: ec.EllipticCurvePrivateKey) -> dict[str, VerificationKey]:
    return {KID: VerificationKey("ES256", ec_key.public_key())}


@pytest.fixture
def policy() -> AccessTokenPolicy:
    return AccessTokenPolicy(issuer=ISS, audience=AUD)


def _claims(**overrides: Any) -> dict[str, Any]:
    now = int(time.time())
    base: dict[str, Any] = {
        "iss": ISS,
        "aud": AUD,
        "sub": "user-42",
        "client_id": "client-7",
        "iat": now,
        "exp": now + 300,
        "jti": "jti-1",
    }
    base.update(overrides)
    return {k: v for k, v in base.items() if v is not None}


def _mint(
    key: ec.EllipticCurvePrivateKey,
    claims: dict[str, Any] | None = None,
    headers: dict[str, Any] | None = None,
) -> str:
    hdr: dict[str, Any] = {"typ": "at+jwt", "kid": KID}
    hdr.update(headers or {})
    return jwt.encode(claims or _claims(), key, algorithm="ES256", headers=hdr)


def _reason(token: str, keys: dict[str, VerificationKey], policy: AccessTokenPolicy) -> str:
    with pytest.raises(TokenRejected) as info:
        verify_access_token(token, keys, policy)
    assert info.value.error == "invalid_token"
    return info.value.reason


# ---------------------------------------------------------------------------
# catalog and report
# ---------------------------------------------------------------------------


@pytest.mark.unit
def test_owasp_2023_catalog_has_the_ten_published_ids_in_order() -> None:
    assert list(OWASP_API_TOP10_2023) == [f"API{n}:2023" for n in range(1, 11)]
    assert OWASP_API_TOP10_2023["API7:2023"] == "Server Side Request Forgery"
    assert OWASP_API_TOP10_2023["API10:2023"] == "Unsafe Consumption of APIs"


@pytest.mark.unit
def test_every_owasp_risk_is_mapped_by_at_least_one_control() -> None:
    assert coverage_gaps() == ()


@pytest.mark.unit
def test_coverage_gaps_names_the_risk_when_its_controls_are_removed() -> None:
    remaining = [c for c in CONTROLS if "API6:2023" not in c.risks]
    assert coverage_gaps(remaining) == ("API6:2023",)


@pytest.mark.unit
def test_control_ids_are_unique_and_every_source_names_a_document() -> None:
    ids = [c.control_id for c in CONTROLS]
    assert len(ids) == len(set(ids))
    prefixes = ("RFC ", "OAuth 2.1 draft-17", "OWASP ")
    assert all(c.source.startswith(prefixes) for c in CONTROLS)
    assert all(c.risks and set(c.risks) <= set(OWASP_API_TOP10_2023) for c in CONTROLS)


@pytest.mark.unit
def test_every_named_probe_exists_in_the_module() -> None:
    probes = {c.probe for c in CONTROLS if c.probe}
    assert probes
    assert all(hasattr(sec, name) for name in probes)


@pytest.mark.unit
def test_finding_rejects_a_control_id_that_is_not_in_the_catalog() -> None:
    with pytest.raises(ValueError, match="unknown control id"):
        Finding("NOPE-99", ok=True, detail="x")


@pytest.mark.unit
def test_report_groups_failures_by_owasp_risk_and_sets_exit_code() -> None:
    clean = Report((Finding("JWT-01", ok=True, detail=""),))
    assert clean.exit_code() == 0
    assert clean.by_risk() == {}
    dirty = Report((Finding("JWT-04", ok=False, detail=""), Finding("TLS-05", ok=False, detail="")))
    assert dirty.exit_code() == 1
    assert dirty.by_risk() == {
        "API1:2023": ("JWT-04",),
        "API2:2023": ("JWT-04",),
        "API8:2023": ("TLS-05",),
    }


# ---------------------------------------------------------------------------
# JWT access-token verification
# ---------------------------------------------------------------------------


@pytest.mark.unit
def test_a_well_formed_access_token_is_accepted(
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    claims = verify_access_token(_mint(ec_key), keys, policy)
    assert claims["sub"] == "user-42"
    assert claims["aud"] == AUD


@pytest.mark.unit
def test_alg_none_is_rejected_before_any_key_is_consulted(
    keys: dict[str, VerificationKey], policy: AccessTokenPolicy
) -> None:
    token = jwt.encode(_claims(), "", algorithm="none", headers={"typ": "at+jwt", "kid": KID})
    assert _reason(token, keys, policy) == "alg"


@pytest.mark.unit
def test_hs256_token_signed_with_the_public_key_is_rejected_as_algorithm_confusion(
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    pem = ec_key.public_key().public_bytes(
        serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo
    )
    header = _b64(json.dumps({"alg": "HS256", "typ": "at+jwt", "kid": KID}).encode())
    payload = _b64(json.dumps(_claims()).encode())
    signing_input = f"{header}.{payload}".encode("ascii")
    sig = _b64(hmac.new(pem, signing_input, hashlib.sha256).digest())
    forged = f"{header}.{payload}.{sig}"
    assert _reason(forged, keys, policy) == "alg"


@pytest.mark.unit
def test_pyjwt_refuses_a_pem_public_key_as_hmac_secret_even_when_hs256_is_allowed(
    ec_key: ec.EllipticCurvePrivateKey,
) -> None:
    pem = ec_key.public_key().public_bytes(
        serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo
    )
    header = _b64(json.dumps({"alg": "HS256", "typ": "JWT"}).encode())
    payload = _b64(json.dumps(_claims()).encode())
    sig = _b64(hmac.new(pem, f"{header}.{payload}".encode("ascii"), hashlib.sha256).digest())
    with pytest.raises(jwt.InvalidKeyError):
        jwt.decode(
            f"{header}.{payload}.{sig}",
            pem,
            algorithms=["ES256", "HS256"],
            audience=AUD,
        )


@pytest.mark.unit
def test_a_key_is_bound_to_exactly_one_algorithm(
    ec_key: ec.EllipticCurvePrivateKey, policy: AccessTokenPolicy
) -> None:
    mismatched = {KID: VerificationKey("RS256", ec_key.public_key())}
    wide = replace(policy, algorithms=("ES256", "RS256"))
    assert _reason(_mint(ec_key), mismatched, wide) == "kid"


@pytest.mark.unit
def test_wrong_or_missing_issuer_is_rejected(
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    assert _reason(_mint(ec_key, _claims(iss="https://evil.test")), keys, policy) == (
        "InvalidIssuerError"
    )
    assert _reason(_mint(ec_key, _claims(iss=None)), keys, policy) == "MissingRequiredClaimError"


@pytest.mark.unit
def test_pyjwt_decode_skips_the_issuer_check_when_issuer_is_not_passed(
    ec_key: ec.EllipticCurvePrivateKey,
) -> None:
    token = _mint(ec_key, _claims(iss="https://evil.test"))
    decoded = jwt.decode(token, ec_key.public_key(), algorithms=["ES256"], audience=AUD)
    assert decoded["iss"] == "https://evil.test"


@pytest.mark.unit
def test_issuer_must_equal_not_contain_the_configured_value(
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    token = _mint(ec_key, _claims(iss=f"x{ISS}x"))
    assert _reason(token, keys, policy) == "InvalidIssuerError"


@pytest.mark.unit
def test_wrong_or_missing_audience_is_rejected(
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    assert _reason(_mint(ec_key, _claims(aud="https://other.test")), keys, policy) == (
        "InvalidAudienceError"
    )
    assert _reason(_mint(ec_key, _claims(aud=None)), keys, policy) == "MissingRequiredClaimError"


@pytest.mark.unit
def test_audience_list_containing_this_resource_server_is_accepted(
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    token = _mint(ec_key, _claims(aud=["https://other.test", AUD]))
    assert verify_access_token(token, keys, policy)["sub"] == "user-42"


@pytest.mark.unit
def test_expired_token_is_rejected_and_leeway_forgives_only_small_skew(
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    now = int(time.time())
    token = _mint(ec_key, _claims(exp=now - 30))
    assert _reason(token, keys, policy) == "ExpiredSignatureError"
    assert verify_access_token(token, keys, replace(policy, leeway_seconds=60))
    stale = _mint(ec_key, _claims(exp=now - 600))
    assert _reason(stale, keys, replace(policy, leeway_seconds=60)) == "ExpiredSignatureError"


@pytest.mark.unit
def test_exp_is_required_not_merely_checked_when_present(
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    token = _mint(ec_key, _claims(exp=None))
    assert _reason(token, keys, policy) == "MissingRequiredClaimError"


@pytest.mark.unit
@pytest.mark.parametrize("claim", ["sub", "client_id", "iat", "jti"])
def test_every_rfc_9068_required_claim_is_enforced(
    claim: str,
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    token = _mint(ec_key, _claims(**{claim: None}))
    assert _reason(token, keys, policy) == "MissingRequiredClaimError"


@pytest.mark.unit
@pytest.mark.parametrize("typ", [None, "JWT", "id_token+jwt", "AT+JWT"])
def test_tokens_without_the_access_token_typ_are_rejected(
    typ: str | None,
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    token = jwt.encode(_claims(), ec_key, algorithm="ES256", headers={"kid": KID, "typ": typ})
    assert _reason(token, keys, policy) == "typ"


@pytest.mark.unit
def test_application_at_jwt_media_type_form_is_accepted(
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    token = _mint(ec_key, headers={"typ": "application/at+jwt"})
    assert verify_access_token(token, keys, policy)["jti"] == "jti-1"


@pytest.mark.unit
@pytest.mark.parametrize("name", ["jku", "x5u", "jwk", "x5c"])
def test_key_location_headers_are_never_followed(
    name: str,
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    token = _mint(ec_key, headers={name: "https://attacker.test/jwks.json"})
    assert _reason(token, keys, policy) == f"header:{name}"


@pytest.mark.unit
@pytest.mark.parametrize("kid", ["unknown-kid", "' OR 1=1--", "../../etc/passwd", "k" * 65])
def test_unknown_or_suspicious_kid_values_are_rejected(
    kid: str,
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    assert _reason(_mint(ec_key, headers={"kid": kid}), keys, policy) == "kid"


@pytest.mark.unit
def test_a_missing_kid_is_rejected(
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    token = jwt.encode(_claims(), ec_key, algorithm="ES256", headers={"typ": "at+jwt"})
    assert _reason(token, keys, policy) == "kid"


@pytest.mark.unit
def test_a_signature_from_another_key_is_rejected(
    keys: dict[str, VerificationKey], policy: AccessTokenPolicy
) -> None:
    other = ec.generate_private_key(ec.SECP256R1())
    assert _reason(_mint(other), keys, policy) == "InvalidSignatureError"


@pytest.mark.unit
def test_a_tampered_payload_is_rejected(
    ec_key: ec.EllipticCurvePrivateKey,
    keys: dict[str, VerificationKey],
    policy: AccessTokenPolicy,
) -> None:
    head, _, sig = _mint(ec_key).split(".")
    evil = _b64(json.dumps(_claims(sub="admin")).encode())
    assert _reason(f"{head}.{evil}.{sig}", keys, policy) == "InvalidSignatureError"


@pytest.mark.unit
def test_garbage_is_rejected_as_malformed(
    keys: dict[str, VerificationKey], policy: AccessTokenPolicy
) -> None:
    assert _reason("not-a-jwt", keys, policy) == "malformed"


@pytest.mark.unit
def test_policy_refuses_none_in_the_allow_list_and_oversized_leeway() -> None:
    with pytest.raises(ValueError, match="without none"):
        AccessTokenPolicy(issuer=ISS, audience=AUD, algorithms=("ES256", "none"))
    with pytest.raises(ValueError, match="leeway_seconds"):
        AccessTokenPolicy(issuer=ISS, audience=AUD, leeway_seconds=301)
    assert AccessTokenPolicy(issuer=ISS, audience=AUD, leeway_seconds=300).leeway_seconds == 300


# ---------------------------------------------------------------------------
# OAuth: redirect URIs, PKCE, code store, refresh rotation, bearer transport
# ---------------------------------------------------------------------------

CLIENT = RegisteredClient(
    "client-7",
    frozenset({"https://app.example.test/cb", "http://127.0.0.1/cb"}),
)
VERIFIER = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
CHALLENGE = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"


@pytest.mark.unit
@pytest.mark.parametrize(
    "presented",
    [
        "https://app.example.test/cb/",
        "https://app.example.test/cb/extra",
        "https://app.example.test/cb?x=1",
        "https://APP.example.test/cb",
        "https://app.example.test:8443/cb",
        "https://app.example.test/cb#frag",
        "https://app.example.test.evil.test/cb",
        "http://app.example.test/cb",
        "",
    ],
)
def test_redirect_uri_must_match_a_registration_exactly(presented: str) -> None:
    assert not redirect_uri_matches(CLIENT.redirect_uris, presented)


@pytest.mark.unit
def test_exact_registered_redirect_uri_matches() -> None:
    assert redirect_uri_matches(CLIENT.redirect_uris, "https://app.example.test/cb")


@pytest.mark.unit
def test_loopback_ip_literal_may_vary_its_port_but_nothing_else() -> None:
    uris = CLIENT.redirect_uris
    assert redirect_uri_matches(uris, "http://127.0.0.1:51004/cb")
    assert not redirect_uri_matches(uris, "http://127.0.0.1:51004/other")
    assert not redirect_uri_matches(uris, "http://localhost:51004/cb")
    assert not redirect_uri_matches(uris, "https://127.0.0.1:51004/cb")
    assert not redirect_uri_matches(uris, "http://[::1]:51004/cb")
    assert not redirect_uri_matches(uris, "http://evil.test:51004/cb")


@pytest.mark.unit
def test_non_loopback_port_variation_is_not_tolerated() -> None:
    uris = frozenset({"https://app.example.test/cb"})
    assert not redirect_uri_matches(uris, "https://app.example.test:444/cb")


def _auth_params(**overrides: str) -> dict[str, str]:
    params = {
        "response_type": "code",
        "client_id": "client-7",
        "redirect_uri": "https://app.example.test/cb",
        "code_challenge": CHALLENGE,
        "code_challenge_method": "S256",
        "state": "xyz",
    }
    params.update(overrides)
    return {k: v for k, v in params.items() if v}


@pytest.mark.unit
def test_a_valid_authorization_request_returns_the_redirect_uri() -> None:
    assert validate_authorization_request(CLIENT, _auth_params()) == "https://app.example.test/cb"


@pytest.mark.unit
def test_implicit_response_type_is_refused() -> None:
    with pytest.raises(OAuthError) as info:
        validate_authorization_request(CLIENT, _auth_params(response_type="token"))
    assert info.value.error == "unsupported_response_type"


@pytest.mark.unit
@pytest.mark.parametrize(
    "overrides",
    [
        {"code_challenge": ""},
        {"code_challenge_method": ""},
        {"code_challenge_method": "plain"},
    ],
)
def test_pkce_s256_is_mandatory_for_every_authorization_request(
    overrides: dict[str, str],
) -> None:
    with pytest.raises(OAuthError) as info:
        validate_authorization_request(CLIENT, _auth_params(**overrides))
    assert info.value.error == "invalid_request"


@pytest.mark.unit
def test_a_mismatched_redirect_uri_is_refused_before_anything_else() -> None:
    with pytest.raises(OAuthError, match="redirect_uri"):
        validate_authorization_request(CLIENT, _auth_params(redirect_uri="https://evil.test/cb"))


@pytest.mark.unit
def test_the_sole_registered_uri_is_used_when_redirect_uri_is_omitted() -> None:
    single = RegisteredClient("c", frozenset({"https://app.example.test/cb"}))
    params = _auth_params()
    del params["redirect_uri"]
    assert validate_authorization_request(single, params) == "https://app.example.test/cb"
    with pytest.raises(OAuthError):
        validate_authorization_request(CLIENT, params)


@pytest.mark.unit
def test_s256_challenge_matches_the_rfc_7636_appendix_b_vector() -> None:
    assert s256_challenge(VERIFIER) == CHALLENGE


def _store_with_code() -> tuple[AuthorizationCodeStore, str]:
    store = AuthorizationCodeStore()
    code = store.issue("client-7", "https://app.example.test/cb", CHALLENGE)
    return store, code


@pytest.mark.unit
def test_code_redeems_once_with_the_matching_verifier() -> None:
    store, code = _store_with_code()
    store.redeem(code, "client-7", "https://app.example.test/cb", VERIFIER)
    with pytest.raises(OAuthError, match="already used"):
        store.redeem(code, "client-7", "https://app.example.test/cb", VERIFIER)


@pytest.mark.unit
def test_a_wrong_verifier_fails_and_burns_the_code() -> None:
    store, code = _store_with_code()
    wrong = "A" * 43
    with pytest.raises(OAuthError, match="does not match"):
        store.redeem(code, "client-7", "https://app.example.test/cb", wrong)
    with pytest.raises(OAuthError, match="already used"):
        store.redeem(code, "client-7", "https://app.example.test/cb", VERIFIER)


@pytest.mark.unit
def test_a_code_issued_without_a_challenge_rejects_any_verifier_downgrade() -> None:
    store = AuthorizationCodeStore()
    code = store.issue("client-7", "https://app.example.test/cb", None)
    with pytest.raises(OAuthError, match="no code_challenge stored"):
        store.redeem(code, "client-7", "https://app.example.test/cb", VERIFIER)


@pytest.mark.unit
def test_a_code_issued_with_a_challenge_requires_a_verifier() -> None:
    store, code = _store_with_code()
    with pytest.raises(OAuthError, match="missing or malformed"):
        store.redeem(code, "client-7", "https://app.example.test/cb", None)


@pytest.mark.unit
@pytest.mark.parametrize("verifier", ["short", "a" * 42, "a" * 129, "a" * 42 + "!"])
def test_verifier_length_and_alphabet_follow_rfc_7636(verifier: str) -> None:
    store, code = _store_with_code()
    with pytest.raises(OAuthError, match="malformed"):
        store.redeem(code, "client-7", "https://app.example.test/cb", verifier)


@pytest.mark.unit
def test_a_code_is_bound_to_its_client_and_redirect_uri() -> None:
    store, code = _store_with_code()
    with pytest.raises(OAuthError, match="another client"):
        store.redeem(code, "client-7", "https://app.example.test/other", VERIFIER)
    store, code = _store_with_code()
    with pytest.raises(OAuthError, match="another client"):
        store.redeem(code, "client-8", "https://app.example.test/cb", VERIFIER)


@pytest.mark.unit
def test_refresh_rotation_issues_a_new_token_and_reuse_revokes_the_family() -> None:
    store = RefreshTokenStore()
    first = store.issue("client-7")
    second = store.rotate(first, "client-7")
    assert second != first
    with pytest.raises(OAuthError, match="reuse detected"):
        store.rotate(first, "client-7")
    with pytest.raises(OAuthError, match="revoked"):
        store.rotate(second, "client-7")


@pytest.mark.unit
def test_refresh_reuse_does_not_touch_other_families_or_clients() -> None:
    store = RefreshTokenStore()
    a = store.issue("client-7")
    b = store.issue("client-7")
    a2 = store.rotate(a, "client-7")
    with pytest.raises(OAuthError):
        store.rotate(a, "client-7")
    assert store.rotate(b, "client-7")
    with pytest.raises(OAuthError, match="unknown"):
        store.rotate(a2, "client-9")


@pytest.mark.unit
def test_unknown_refresh_token_is_invalid_grant() -> None:
    with pytest.raises(OAuthError) as info:
        RefreshTokenStore().rotate("nope", "client-7")
    assert info.value.error == "invalid_grant"


@pytest.mark.unit
def test_bearer_token_is_read_from_the_header_and_never_from_the_query() -> None:
    assert bearer_token_from_request({"Authorization": "Bearer abc.def"}, {}) == "abc.def"
    assert bearer_token_from_request({"authorization": "bEaReR t0k"}, {}) == "t0k"
    assert bearer_token_from_request({}, {"access_token": "leaky"}) is None
    assert bearer_token_from_request({"Authorization": "Basic Zm9v"}, {}) is None
    assert bearer_token_from_request({"Authorization": "Bearer "}, {}) is None


# ---------------------------------------------------------------------------
# TLS, early data, HSTS
# ---------------------------------------------------------------------------


@pytest.mark.unit
def test_default_server_and_client_contexts_meet_the_protocol_floor() -> None:
    server = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    client = ssl.create_default_context()
    assert all(f.ok for f in audit_ssl_context(server, role="server"))
    assert all(f.ok for f in audit_ssl_context(client, role="client"))


@pytest.mark.unit
def test_a_tls_1_1_floor_and_a_tls_1_2_ceiling_both_fail_tls_01() -> None:
    low = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    with warnings.catch_warnings():
        warnings.simplefilter("ignore", DeprecationWarning)
        low.minimum_version = ssl.TLSVersion.TLSv1_1
    capped = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    capped.maximum_version = ssl.TLSVersion.TLSv1_2
    for ctx in (low, capped):
        [finding] = audit_ssl_context(ctx, role="server")
        assert finding.control_id == "TLS-01"
        assert not finding.ok


@pytest.mark.unit
def test_a_client_that_skips_verification_fails_tls_04() -> None:
    client = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    client.check_hostname = False
    client.verify_mode = ssl.CERT_NONE
    findings = {f.control_id: f.ok for f in audit_ssl_context(client, role="client")}
    assert findings == {"TLS-01": True, "TLS-04": False}


@pytest.mark.unit
def test_early_data_is_refused_with_425_unless_the_route_opts_in_for_a_safe_method() -> None:
    marked = [("Early-Data", "1")]
    assert early_data_verdict("GET", [("accept", "*/*")]) is None
    assert early_data_verdict("GET", marked) == 425
    assert early_data_verdict("GET", marked, route_allows_early_data=True) is None
    assert early_data_verdict("POST", marked, route_allows_early_data=True) == 425
    assert early_data_verdict("DELETE", marked, route_allows_early_data=True) == 425


@pytest.mark.unit
def test_an_early_data_field_with_any_value_still_counts_as_early() -> None:
    assert early_data_verdict("GET", [("early-data", "0")]) == 425
    assert early_data_verdict("GET", [("EARLY-DATA", "1"), ("early-data", "garbage")]) == 425


@pytest.mark.unit
def test_parse_hsts_accepts_the_rfc_6797_grammar() -> None:
    assert parse_hsts("max-age=63072000; includeSubDomains; preload") == sec.HstsPolicy(
        63072000, True, True
    )
    assert parse_hsts('Max-Age="31536000"') == sec.HstsPolicy(31536000, False, False)
    assert parse_hsts("max-age=10;;includesubdomains;future-dir=1") == sec.HstsPolicy(
        10, True, False
    )
    assert parse_hsts("max-age=0") == sec.HstsPolicy(0, False, False)


@pytest.mark.unit
@pytest.mark.parametrize(
    "value",
    ["", "includeSubDomains", "max-age=abc", "max-age=-1", "max-age=1; max-age=2", "max-age="],
)
def test_parse_hsts_returns_none_for_fields_a_user_agent_must_ignore(value: str) -> None:
    assert parse_hsts(value) is None


@pytest.mark.unit
def test_hsts_audit_requires_https_only_emission_and_a_one_year_floor() -> None:
    assert audit_hsts(None, https=False).ok
    assert not audit_hsts("max-age=63072000", https=False).ok
    assert not audit_hsts(None, https=True).ok
    assert not audit_hsts("max-age=300", https=True).ok
    assert not audit_hsts("max-age=oops", https=True).ok
    assert audit_hsts("max-age=31536000", https=True).ok
    assert audit_hsts(sec.HSTS_RECOMMENDED, https=True).ok


def _self_signed(tmp_path: Path) -> tuple[Path, Path]:
    key = ec.generate_private_key(ec.SECP256R1())
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "localhost")])
    now = dt.datetime.now(dt.UTC)
    cert = (
        x509.CertificateBuilder()
        .subject_name(name)
        .issuer_name(name)
        .public_key(key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - dt.timedelta(minutes=1))
        .not_valid_after(now + dt.timedelta(hours=1))
        .add_extension(x509.SubjectAlternativeName([x509.DNSName("localhost")]), critical=False)
        .sign(key, hashes.SHA256())
    )
    cert_path = tmp_path / "cert.pem"
    key_path = tmp_path / "key.pem"
    cert_path.write_bytes(cert.public_bytes(serialization.Encoding.PEM))
    key_path.write_bytes(
        key.private_bytes(
            serialization.Encoding.PEM,
            serialization.PrivateFormat.PKCS8,
            serialization.NoEncryption(),
        )
    )
    return cert_path, key_path


def _handshake(
    tmp_path: Path, *, client_max: ssl.TLSVersion
) -> tuple[str | None, str | None, ssl.SSLError | None]:
    cert_path, key_path = _self_signed(tmp_path)
    server_ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    server_ctx.minimum_version = ssl.TLSVersion.TLSv1_3
    server_ctx.load_cert_chain(cert_path, key_path)
    assert all(f.ok for f in audit_ssl_context(server_ctx, role="server"))
    client_ctx = ssl.create_default_context(cafile=str(cert_path))
    client_ctx.maximum_version = client_max
    seen: list[str] = []

    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        listener.listen(1)
        listener.settimeout(5)
        port = listener.getsockname()[1]

        def serve() -> None:
            try:
                conn, _ = listener.accept()
                conn.settimeout(5)
                with server_ctx.wrap_socket(conn, server_side=True) as tls:
                    seen.append(tls.version() or "")
                    tls.sendall(b"ok")
            except (ssl.SSLError, OSError):
                seen.append("server-refused")

        thread = threading.Thread(target=serve)
        thread.start()
        version: str | None = None
        cipher: str | None = None
        error: ssl.SSLError | None = None
        try:
            with (
                socket.create_connection(("127.0.0.1", port), timeout=5) as raw,
                client_ctx.wrap_socket(raw, server_hostname="localhost") as tls,
            ):
                version = tls.version()
                suite: tuple[str, str, int] | None = tls.cipher()
                cipher = suite[0] if suite else None
                tls.recv(2)
        except ssl.SSLError as exc:
            error = exc
        thread.join(timeout=10)
    assert not thread.is_alive()
    return version, cipher, error


@pytest.mark.socket
def test_a_tls_1_3_only_server_negotiates_1_3_with_an_aead_suite(tmp_path: Path) -> None:
    version, cipher, error = _handshake(tmp_path, client_max=ssl.TLSVersion.MAXIMUM_SUPPORTED)
    assert error is None
    assert version == "TLSv1.3"
    assert cipher is not None
    assert cipher.startswith("TLS_")


@pytest.mark.socket
def test_a_tls_1_3_only_server_refuses_a_client_capped_at_tls_1_2(tmp_path: Path) -> None:
    version, _, error = _handshake(tmp_path, client_max=ssl.TLSVersion.TLSv1_2)
    assert version is None
    assert isinstance(error, ssl.SSLError)


# ---------------------------------------------------------------------------
# response header hardening
# ---------------------------------------------------------------------------

GOOD_HEADERS = {
    "content-type": "application/json",
    "cache-control": "no-store",
    "x-content-type-options": "nosniff",
    "content-security-policy": "default-src 'none'; frame-ancestors 'none'",
    "strict-transport-security": sec.HSTS_RECOMMENDED,
}


def _failed(findings: list[Finding]) -> set[str]:
    return {f.control_id for f in findings if not f.ok}


@pytest.mark.unit
def test_a_fully_hardened_response_passes_every_header_control() -> None:
    assert _failed(audit_response_headers(GOOD_HEADERS, https=True)) == set()


@pytest.mark.unit
@pytest.mark.parametrize(
    ("removed", "control"),
    [
        ("cache-control", "HDR-01"),
        ("x-content-type-options", "HDR-02"),
        ("content-type", "HDR-02"),
        ("content-security-policy", "HDR-03"),
        ("strict-transport-security", "TLS-05"),
    ],
)
def test_removing_one_header_fails_exactly_its_control(removed: str, control: str) -> None:
    headers = {k: v for k, v in GOOD_HEADERS.items() if k != removed}
    assert _failed(audit_response_headers(headers, https=True)) == {control}


@pytest.mark.unit
def test_cache_control_no_cache_or_private_is_not_no_store() -> None:
    for value in ("no-cache", "private, max-age=0", "public, max-age=60"):
        headers = {**GOOD_HEADERS, "cache-control": value}
        assert _failed(audit_response_headers(headers, https=True)) == {"HDR-01"}
    mixed = {**GOOD_HEADERS, "Cache-Control": "private, No-Store"}
    mixed.pop("cache-control")
    assert _failed(audit_response_headers(mixed, https=True)) == set()


@pytest.mark.unit
def test_non_sensitive_responses_skip_the_no_store_requirement() -> None:
    headers = {k: v for k, v in GOOD_HEADERS.items() if k != "cache-control"}
    assert _failed(audit_response_headers(headers, https=True, sensitive=False)) == set()


@pytest.mark.unit
def test_technology_disclosure_headers_fail_hdr_04() -> None:
    for extra in ({"server": "uvicorn/0.54.0"}, {"x-powered-by": "Express"}):
        assert _failed(audit_response_headers({**GOOD_HEADERS, **extra}, https=True)) == {"HDR-04"}
    assert _failed(audit_response_headers({**GOOD_HEADERS, "server": "api"}, https=True)) == set()


@pytest.mark.unit
def test_hsts_over_plain_http_is_a_finding_and_absence_is_correct() -> None:
    plain = {k: v for k, v in GOOD_HEADERS.items() if k != "strict-transport-security"}
    assert _failed(audit_response_headers(plain, https=False)) == set()
    assert _failed(audit_response_headers(GOOD_HEADERS, https=False)) == {"TLS-05"}


@pytest.mark.unit
def test_cors_wildcard_with_credentials_and_unvaried_reflection_fail_hdr_05() -> None:
    wildcard = {
        **GOOD_HEADERS,
        "access-control-allow-origin": "*",
        "access-control-allow-credentials": "true",
    }
    assert _failed(audit_response_headers(wildcard, https=True)) == {"HDR-05"}
    reflected = {**GOOD_HEADERS, "access-control-allow-origin": "https://app.example.test"}
    assert _failed(audit_response_headers(reflected, https=True)) == {"HDR-05"}
    varied = {**reflected, "vary": "Accept-Encoding, Origin"}
    assert _failed(audit_response_headers(varied, https=True)) == set()
    public = {**GOOD_HEADERS, "access-control-allow-origin": "*"}
    assert _failed(audit_response_headers(public, https=True)) == set()


async def _ok(request: Request) -> PlainTextResponse:
    return PlainTextResponse("ok")


async def _boom(request: Request) -> PlainTextResponse:
    raise RuntimeError("unhandled")


async def _echo(request: Request) -> PlainTextResponse:
    return PlainTextResponse(str(len(await request.body())))


async def _leaky(request: Request) -> PlainTextResponse:
    leaky = {"server": "uvicorn/0.54.0", "x-powered-by": "Starlette", "cache-control": "max-age=60"}
    return PlainTextResponse("x", headers=leaky)


def _starlette_app() -> Starlette:
    return Starlette(
        routes=[
            Route("/ok", _ok),
            Route("/boom", _boom),
            Route("/echo", _echo, methods=["POST"]),
            Route("/leaky", _leaky),
        ],
        max_body_size=10,
    )


async def _call(app: ASGIApp, method: str, path: str, *, scheme: str = "https") -> httpx.Response:
    transport = httpx.ASGITransport(app=app, raise_app_exceptions=False)
    async with httpx.AsyncClient(transport=transport, base_url=f"{scheme}://test") as client:
        return await client.request(method, path, content=b"x" * 50 if method == "POST" else None)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_middleware_stamps_every_baseline_header_on_success_and_404() -> None:
    app = SecurityHeadersMiddleware(_starlette_app())
    for path, status in (("/ok", 200), ("/missing", 404)):
        response = await _call(app, "GET", path)
        assert response.status_code == status
        assert _failed(audit_response_headers(dict(response.headers), https=True)) == set()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_middleware_emits_hsts_only_when_the_scope_scheme_is_https() -> None:
    app = SecurityHeadersMiddleware(_starlette_app())
    secure = await _call(app, "GET", "/ok", scheme="https")
    plain = await _call(app, "GET", "/ok", scheme="http")
    assert secure.headers["strict-transport-security"] == sec.HSTS_RECOMMENDED
    assert "strict-transport-security" not in plain.headers
    assert _failed(audit_response_headers(dict(plain.headers), https=False)) == set()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_middleware_strips_disclosure_headers_and_keeps_an_endpoint_cache_override() -> None:
    response = await _call(SecurityHeadersMiddleware(_starlette_app()), "GET", "/leaky")
    assert "server" not in response.headers
    assert "x-powered-by" not in response.headers
    assert response.headers["cache-control"] == "max-age=60"
    assert response.headers["x-content-type-options"] == "nosniff"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_user_middleware_misses_500_and_413_but_an_outer_wrapper_covers_them() -> None:
    inner = _starlette_app()
    inner.add_middleware(SecurityHeadersMiddleware)
    ok = await _call(inner, "GET", "/ok")
    assert "x-content-type-options" in ok.headers
    for method, path, status in (("GET", "/boom", 500), ("POST", "/echo", 413)):
        bare = await _call(inner, method, path)
        assert bare.status_code == status
        assert "x-content-type-options" not in bare.headers
        wrapped = await _call(SecurityHeadersMiddleware(_starlette_app()), method, path)
        assert wrapped.status_code == status
        assert wrapped.headers["x-content-type-options"] == "nosniff"
        assert _failed(audit_response_headers(dict(wrapped.headers), https=True)) == set()


@pytest.mark.unit
@pytest.mark.asyncio
async def test_non_http_scopes_pass_through_untouched() -> None:
    seen: list[str] = []

    async def inner(scope: Scope, receive: Receive, send: Send) -> None:
        seen.append(scope["type"])

    async def receive() -> Message:
        return {"type": "lifespan.startup"}

    async def send(message: Message) -> None:
        raise AssertionError(message)

    await SecurityHeadersMiddleware(inner)({"type": "lifespan"}, receive, send)
    assert seen == ["lifespan"]


# ---------------------------------------------------------------------------
# surface audits
# ---------------------------------------------------------------------------

bearer = HTTPBearer()


def _fastapi_app(**kwargs: Any) -> FastAPI:
    app = FastAPI(**kwargs)

    @app.get("/health")
    async def health() -> dict[str, str]:
        return {"status": "ok"}

    @app.get("/orders/{order_id}", dependencies=[Depends(bearer)])
    async def get_order(order_id: int) -> dict[str, int]:
        return {"id": order_id}

    @app.delete("/orders/{order_id}")
    async def delete_order(order_id: int) -> dict[str, int]:
        return {"id": order_id}

    return app


@pytest.mark.unit
def test_openapi_audit_flags_only_the_unsecured_non_public_operation() -> None:
    spec = _fastapi_app().openapi()
    findings = audit_openapi_security(spec, public={("GET", "/health")})
    status = {f.detail.split(" (")[0].split(" declares")[0]: f.ok for f in findings}
    assert status == {
        "GET /health": True,
        "GET /orders/{order_id}": True,
        "DELETE /orders/{order_id}": False,
    }
    assert {f.control_id for f in findings} == {"SURF-01"}


@pytest.mark.unit
def test_openapi_audit_without_an_allow_list_flags_the_health_route_too() -> None:
    findings = audit_openapi_security(_fastapi_app().openapi())
    assert [f.ok for f in findings if "/health" in f.detail] == [False]


@pytest.mark.unit
def test_an_empty_security_requirement_makes_auth_optional_and_is_flagged() -> None:
    spec: dict[str, Any] = {
        "security": [{"bearer": []}],
        "paths": {
            "/a": {"get": {"security": [{}]}},
            "/b": {"get": {"security": [{"bearer": []}, {}]}},
            "/c": {"get": {"security": []}},
            "/d": {"get": {}},
        },
    }
    ok = {f.detail.split(" ")[1]: f.ok for f in audit_openapi_security(spec)}
    assert ok == {"/a": False, "/b": False, "/c": False, "/d": True}


@pytest.mark.unit
def test_a_global_security_requirement_covers_operations_that_do_not_override_it() -> None:
    spec: dict[str, Any] = {"security": [{"bearer": []}], "paths": {"/x": {"post": {}}}}
    [finding] = audit_openapi_security(spec)
    assert finding.ok


@pytest.mark.unit
def test_docs_exposure_audit_reads_fastapi_url_settings() -> None:
    default = _fastapi_app()
    exposed = audit_docs_exposure(
        docs_url=default.docs_url, redoc_url=default.redoc_url, openapi_url=default.openapi_url
    )
    assert not exposed.ok
    assert "/docs" in exposed.detail
    quiet = _fastapi_app(docs_url=None, redoc_url=None, openapi_url=None)
    assert audit_docs_exposure(
        docs_url=quiet.docs_url, redoc_url=quiet.redoc_url, openapi_url=quiet.openapi_url
    ).ok
