"""Tests for Evolution of API Identity: Basic, Digest, OAuth 1.0a, OAuth 2.0, OIDC, DPoP."""

from __future__ import annotations

import base64
import time

import jwt
import pytest

from api_labs.f23_history_and_primary_sources.evolution_of_api_identity import (
    BasicAuth,
    BearerToken,
    BearerTokenValidator,
    DigestAuth,
    DPoPManager,
    OAuth1Signer,
    OIDCValidator,
    PKCEEngine,
    base64url_decode,
    base64url_encode,
)


@pytest.mark.unit
def test_base64url_roundtrip() -> None:
    data = b"Hello, API Identity RFC evolution 2026!"
    encoded = base64url_encode(data)
    assert "=" not in encoded
    decoded = base64url_decode(encoded)
    assert decoded == data


# =====================================================================
# 1. HTTP Basic Authentication (RFC 7617)
# =====================================================================


@pytest.mark.unit
def test_basic_auth_encode_decode_and_verify() -> None:
    header = BasicAuth.encode("aladdin", "open_sesame")
    assert header.startswith("Basic ")

    user, secret_pass = BasicAuth.decode(header)
    assert user == "aladdin"
    assert secret_pass == "open_sesame"  # noqa: S105

    assert BasicAuth.verify(header, "aladdin", "open_sesame") is True
    assert BasicAuth.verify(header, "aladdin", "wrong_password") is False
    assert BasicAuth.verify(header, "jasmine", "open_sesame") is False


@pytest.mark.unit
def test_basic_auth_malformed_inputs() -> None:
    with pytest.raises(ValueError, match="Invalid authorization scheme"):
        BasicAuth.decode("Bearer abcdef12345")

    with pytest.raises(ValueError, match="Malformed base64 credentials"):
        BasicAuth.decode("Basic @@@not_valid_base64@@@")

    no_colon = base64.b64encode(b"no_colon_here").decode("ascii")
    with pytest.raises(ValueError, match="missing ':' delimiter"):
        BasicAuth.decode(f"Basic {no_colon}")

    assert BasicAuth.verify("InvalidHeader", "user", "pass") is False


# =====================================================================
# 2. HTTP Digest Access Authentication (RFC 7616)
# =====================================================================


@pytest.mark.unit
def test_digest_auth_sha256_calculation_and_verify() -> None:
    username = "mufasa"
    realm = "pride-rock@savannah.net"
    raw_secret = "CircleOfLife#2026"  # noqa: S105
    nonce = "dcd98b7102dd2f0e8b11d0f600bfb0c093"
    nc = "00000001"
    cnonce = "0a4f113b"
    qop = "auth"
    method = "GET"
    uri = "/api/v1/kingdom"

    ha1 = DigestAuth.compute_ha1(username, realm, raw_secret)
    assert len(ha1) == 64  # SHA-256 hex string

    response = DigestAuth.compute_response(
        ha1=ha1,
        nonce=nonce,
        nc=nc,
        cnonce=cnonce,
        qop=qop,
        method=method,
        uri=uri,
    )

    # Valid verification against stored HA1
    assert (
        DigestAuth.verify(
            presented_response=response,
            stored_ha1=ha1,
            nonce=nonce,
            nc=nc,
            cnonce=cnonce,
            qop=qop,
            method=method,
            uri=uri,
        )
        is True
    )

    # Tampered URI causes verification failure
    assert (
        DigestAuth.verify(
            presented_response=response,
            stored_ha1=ha1,
            nonce=nonce,
            nc=nc,
            cnonce=cnonce,
            qop=qop,
            method="POST",
            uri=uri,
        )
        is False
    )


# =====================================================================
# 3. OAuth 1.0a HMAC-SHA1 Request Signing (RFC 5849)
# =====================================================================


@pytest.mark.unit
def test_oauth1_signature_base_string_and_signing() -> None:
    client_sec = "kd94hf93k423kf44"
    token_sec = "pfkkdhi9sl3r4s00"  # noqa: S105
    method = "POST"
    uri = "HTTP://EXAMPLE.COM:80/photos?file=vacation.jpg&size=original"
    params = {
        "file": "vacation.jpg",
        "size": "original",
        "oauth_consumer_key": "dpf43f3p2l4k3l03",
        "oauth_token": "nnch734d00sl2jdk",
        "oauth_signature_method": "HMAC-SHA1",
        "oauth_timestamp": "137131201",
        "oauth_nonce": "kllo9940pd9333jh",
        "oauth_version": "1.0",
    }

    base_string = OAuth1Signer.construct_base_string(method, uri, params)
    # Method uppercase, scheme/host lowercase, port 80 stripped
    assert base_string.startswith("POST&http%3A%2F%2Fexample.com%2Fphotos&")

    signature = OAuth1Signer.sign(method, uri, params, client_sec, token_sec)
    assert isinstance(signature, str)
    assert len(signature) > 0

    # Verification passes
    assert OAuth1Signer.verify(signature, method, uri, params, client_sec, token_sec) is True

    # Tampered parameter causes signature failure
    tampered_params = dict(params)
    tampered_params["size"] = "thumbnail"
    assert (
        OAuth1Signer.verify(signature, method, uri, tampered_params, client_sec, token_sec) is False
    )


# =====================================================================
# 4. OAuth 2.0 Bearer Token (RFC 6749 / RFC 6750)
# =====================================================================


@pytest.mark.unit
def test_oauth2_bearer_token_mechanics_and_bearer_property() -> None:
    valid_tok = "mF_9.B5f-4.1JqM_EXAMPLE_TOKEN"
    bearer = BearerToken(access_token=valid_tok)
    header = bearer.as_header()
    assert header == f"Bearer {valid_tok}"

    validator = BearerTokenValidator(valid_tokens={valid_tok})
    assert validator.validate_request(header) is True
    assert validator.validate_request("Bearer WRONG_TOKEN") is False

    # Bearer instrument demonstration: an attacker presenting the stolen token succeeds
    # because the token is not sender-constrained
    stolen_header = header
    assert validator.validate_request(stolen_header) is True


# =====================================================================
# 5. OpenID Connect ID Token Validation (OIDC Core 1.0)
# =====================================================================


@pytest.mark.unit
def test_oidc_id_token_audience_and_nonce_validation() -> None:
    sym_secret = "super-secret-key-32-bytes-long-now!"  # noqa: S105
    issuer = "https://auth.enterprise.com"
    client_id = "client-app-alpha"

    validator = OIDCValidator(expected_issuer=issuer, client_id=client_id, secret_or_key=sym_secret)

    now = time.time()
    payload = {
        "iss": issuer,
        "sub": "user-4815162342",
        "aud": client_id,
        "exp": int(now + 3600),
        "iat": int(now),
        "nonce": "secure-session-nonce-12345",
    }
    valid_token = jwt.encode(payload, sym_secret, algorithm="HS256")

    # Valid token validation
    validated = validator.validate_id_token(
        valid_token, expected_nonce="secure-session-nonce-12345", now=now
    )
    assert validated["sub"] == "user-4815162342"

    # Token substitution attack prevention: token issued for App Beta presented to App Alpha
    malicious_payload = dict(payload)
    malicious_payload["aud"] = "client-app-beta"
    malicious_token = jwt.encode(malicious_payload, sym_secret, algorithm="HS256")
    with pytest.raises(ValueError, match=r"Audience doesn't match|ID token validation failed"):
        validator.validate_id_token(malicious_token, now=now)

    # Nonce mismatch prevention
    with pytest.raises(ValueError, match="ID token nonce mismatch"):
        validator.validate_id_token(valid_token, expected_nonce="different-session-nonce", now=now)


# =====================================================================
# 6. OAuth 2.1 / RFC 9700 PKCE Verification (RFC 7636, RFC 9700)
# =====================================================================


@pytest.mark.unit
def test_pkce_generation_and_rfc9700_verification() -> None:
    verifier = PKCEEngine.generate_code_verifier()
    assert 43 <= len(verifier) <= 128

    challenge = PKCEEngine.compute_s256_challenge(verifier)

    # Valid verification with S256
    assert PKCEEngine.verify(verifier, challenge, registered_method="S256") is True

    # Tampered verifier fails
    assert PKCEEngine.verify("tampered_" + verifier, challenge, registered_method="S256") is False

    # OAuth 2.1 forbids 'plain' (draft-ietf-oauth-v2-1 Section 7.5.2)
    assert PKCEEngine.verify(verifier, verifier, registered_method="plain") is False

    # RFC 9700 Section 4.8.2 downgrade defense: verifier sent when no challenge was registered
    assert PKCEEngine.verify(verifier, registered_challenge=None) is False


# =====================================================================
# 7. Demonstrating Proof-of-Possession (DPoP, RFC 9449, RFC 7638)
# =====================================================================


@pytest.mark.unit
def test_dpop_proof_generation_and_verification() -> None:
    private_key, public_jwk = DPoPManager.generate_key_pair()
    jkt = DPoPManager.compute_jwk_thumbprint(public_jwk)
    assert len(jkt) > 20

    raw_token = "access-token-xyz-98765"  # noqa: S105
    method = "POST"
    uri = "https://api.bank.com/v1/payments?sort=desc#confirmation"

    proof = DPoPManager.create_proof(
        private_key=private_key,
        public_jwk=public_jwk,
        method=method,
        uri=uri,
        access_token=raw_token,
    )

    replay_cache: set[str] = set()

    # Step 1: Successful verification
    result = DPoPManager.verify_proof(
        dpop_header=proof,
        method="POST",
        uri="https://api.bank.com/v1/payments",
        expected_access_token=raw_token,
        replay_cache=replay_cache,
    )
    assert result["jkt"] == jkt
    assert result["claims"]["htm"] == "POST"
    assert result["claims"]["htu"] == "https://api.bank.com/v1/payments"

    # Step 2: Replay attack fails because jti is already in replay_cache
    with pytest.raises(ValueError, match="DPoP replay detected"):
        DPoPManager.verify_proof(
            dpop_header=proof,
            method="POST",
            uri="https://api.bank.com/v1/payments",
            expected_access_token=raw_token,
            replay_cache=replay_cache,
        )

    # Step 3: Method mismatch fails
    fresh_proof_1 = DPoPManager.create_proof(
        private_key,
        public_jwk,
        method="POST",
        uri="https://api.bank.com/v1/payments",
        access_token=raw_token,
    )
    with pytest.raises(ValueError, match="DPoP 'htm' mismatch"):
        DPoPManager.verify_proof(
            dpop_header=fresh_proof_1,
            method="GET",
            uri="https://api.bank.com/v1/payments",
            expected_access_token=raw_token,
        )

    # Step 4: URI mismatch fails
    fresh_proof_2 = DPoPManager.create_proof(
        private_key,
        public_jwk,
        method="POST",
        uri="https://api.bank.com/v1/payments",
        access_token=raw_token,
    )
    with pytest.raises(ValueError, match="DPoP 'htu' mismatch"):
        DPoPManager.verify_proof(
            dpop_header=fresh_proof_2,
            method="POST",
            uri="https://api.bank.com/v1/transfers",
            expected_access_token=raw_token,
        )

    # Step 5: Access token mismatch (ath) fails
    fresh_proof_3 = DPoPManager.create_proof(
        private_key,
        public_jwk,
        method="POST",
        uri="https://api.bank.com/v1/payments",
        access_token=raw_token,
    )
    with pytest.raises(ValueError, match="DPoP 'ath' does not match"):
        DPoPManager.verify_proof(
            dpop_header=fresh_proof_3,
            method="POST",
            uri="https://api.bank.com/v1/payments",
            expected_access_token="different-stolen-token",  # noqa: S106
        )

    # Step 6: Sender-Constrained Token Protection:
    # If an attacker steals access token and generates their OWN DPoP proof with their key,
    # the server detects that the thumbprint (jkt) does NOT match the token's cnf.jkt!
    attacker_key, attacker_jwk = DPoPManager.generate_key_pair()
    attacker_proof = DPoPManager.create_proof(
        attacker_key,
        attacker_jwk,
        method="POST",
        uri="https://api.bank.com/v1/payments",
        access_token=raw_token,
    )
    attacker_result = DPoPManager.verify_proof(
        dpop_header=attacker_proof,
        method="POST",
        uri="https://api.bank.com/v1/payments",
        expected_access_token=raw_token,
    )
    assert attacker_result["jkt"] != jkt


# =====================================================================
# 8. Known-answer vectors from the specifications
# =====================================================================

RFC9449_JWK = {
    "kty": "EC",
    "crv": "P-256",
    "x": "l8tFrhx-34tV3hRICRDY9zCkDlpBhF42UQUfWVAWBFs",
    "y": "9VE4jf_Ok_o64zbTTlcuNJajHmt6v9TDVrU0CdvGRDA",
}


@pytest.mark.unit
def test_rfc_known_answer_vectors() -> None:
    # RFC 7617 Section 2: user-id "Aladdin", password "open sesame"
    assert BasicAuth.encode("Aladdin", "open sesame") == "Basic QWxhZGRpbjpvcGVuIHNlc2FtZQ=="

    # RFC 7616 Section 3.9.1: SHA-256 response for Mufasa / "Circle of Life"
    ha1 = DigestAuth.compute_ha1("Mufasa", "http-auth@example.org", "Circle of Life")
    response = DigestAuth.compute_response(
        ha1=ha1,
        nonce="7ypf/xlj9XXwfDPEoM4URrv/xwf94BcCAzFZH4GiTo0v",
        nc="00000001",
        cnonce="f2/wE4q74E6zIJEtWaHKaf5wv/H5QzzpXusqGemxURZJ",
        qop="auth",
        method="GET",
        uri="/dir/index.html",
    )
    assert response == "753927fa0e85d155564e2e272a28d1802ca10daf4496794697cf8db5856cb6c1"

    # RFC 5849 Section 1.2: signed request for the private photo
    signature = OAuth1Signer.sign(
        "GET",
        "http://photos.example.net/photos?file=vacation.jpg&size=original",
        {
            "file": "vacation.jpg",
            "size": "original",
            "oauth_consumer_key": "dpf43f3p2l4k3l03",
            "oauth_token": "nnch734d00sl2jdk",
            "oauth_signature_method": "HMAC-SHA1",
            "oauth_timestamp": "137131202",
            "oauth_nonce": "chapoH",
        },
        "kd94hf93k423kf44",
        "pfkkdhi9sl3r4s00",
    )
    assert signature == "MdpQcU8iPSUjWoN/UDMsK2sui9I="

    # RFC 7636 Appendix B: S256 challenge for the sample verifier
    verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    challenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
    assert PKCEEngine.compute_s256_challenge(verifier) == challenge
    assert PKCEEngine.verify(verifier, challenge) is True

    # RFC 9449 Section 4.3 / 6.1: thumbprint of the sample key and ath of the sample token
    assert (
        DPoPManager.compute_jwk_thumbprint(RFC9449_JWK)
        == "0ZcOCORZNYy-DWpqq30jZyJGHTN0d2HglBV3uiguA4I"
    )
    assert (
        DPoPManager.compute_ath("Kz~8mXK1EalYznwH-LC-1fBAo.4Ljp~zsPE_NeO.gxU")
        == "fUHyO2r2Z3DZ53EsNrWBb0xWXoaNy59IiKCAqksmQEo"
    )


@pytest.mark.unit
def test_dpop_rejects_malformed_stale_and_unbound_proofs() -> None:
    private_key, public_jwk = DPoPManager.generate_key_pair()
    uri = "https://api.bank.com/v1/payments"
    now = 1_732_620_000

    def proof(**kwargs: object) -> str:
        return DPoPManager.create_proof(
            private_key,
            public_jwk,
            "POST",
            uri,
            iat=now,
            **kwargs,  # type: ignore[arg-type]
        )

    # Baseline: the same proof verifies at its own time.
    assert DPoPManager.verify_proof(proof(), "POST", uri, now=now)["jkt"]

    # htm is compared exactly: a lower-case method does not match (RFC 9449 Section 4.3 step 8).
    with pytest.raises(ValueError, match="DPoP 'htm' mismatch"):
        DPoPManager.verify_proof(proof(), "post", uri, now=now)

    # A proof older than the acceptance window is rejected.
    with pytest.raises(ValueError, match="expired or clock skew"):
        DPoPManager.verify_proof(proof(), "POST", uri, now=now + 301)

    # A server-issued nonce must be echoed (RFC 9449 Section 8).
    with pytest.raises(ValueError, match="DPoP nonce mismatch"):
        DPoPManager.verify_proof(proof(nonce="old"), "POST", uri, expected_nonce="new", now=now)
    assert (
        DPoPManager.verify_proof(proof(nonce="new"), "POST", uri, expected_nonce="new", now=now)[
            "claims"
        ]["nonce"]
        == "new"
    )

    # A resource request that carries a token needs the ath claim.
    with pytest.raises(ValueError, match="Missing 'ath'"):
        DPoPManager.verify_proof(proof(), "POST", uri, expected_access_token="tok", now=now)  # noqa: S106

    # Wrong typ and a private member in jwk are rejected before any signature work.
    claims = {"jti": "j1", "htm": "POST", "htu": uri, "iat": now}
    wrong_typ = jwt.encode(
        claims, private_key, algorithm="ES256", headers={"typ": "JWT", "jwk": public_jwk}
    )
    with pytest.raises(ValueError, match="typ"):
        DPoPManager.verify_proof(wrong_typ, "POST", uri, now=now)
    with_d = jwt.encode(
        claims,
        private_key,
        algorithm="ES256",
        headers={"typ": "dpop+jwt", "jwk": {**public_jwk, "d": "AAAA"}},
    )
    with pytest.raises(ValueError, match="private key components"):
        DPoPManager.verify_proof(with_d, "POST", uri, now=now)

    # alg none and symmetric algorithms are never acceptable (RFC 9449 Section 4.2).
    unsigned = jwt.encode(
        claims, "", algorithm="none", headers={"typ": "dpop+jwt", "jwk": public_jwk}
    )
    with pytest.raises(ValueError, match="insecure algorithm"):
        DPoPManager.verify_proof(unsigned, "POST", uri, now=now)
    hmac_signed = jwt.encode(
        claims,
        "k" * 32,
        algorithm="HS256",
        headers={"typ": "dpop+jwt", "jwk": public_jwk},
    )
    with pytest.raises(ValueError, match="insecure algorithm"):
        DPoPManager.verify_proof(hmac_signed, "POST", uri, now=now)
