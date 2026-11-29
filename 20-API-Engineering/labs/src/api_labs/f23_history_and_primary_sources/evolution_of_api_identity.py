"""Evolution of API Identity: From HTTP Basic and OAuth 1.0a to OAuth 2.1 and DPoP.

Provides reference implementations and protocol verification for:
1. HTTP Basic Authentication (RFC 7617)
2. HTTP Digest Access Authentication (RFC 7616)
3. OAuth 1.0a HMAC-SHA1 Request Signing (RFC 5849)
4. OAuth 2.0 Bearer Token Mechanics (RFC 6749, RFC 6750)
5. OpenID Connect Core ID Token Audience Validation (OIDC Core 1.0)
6. OAuth 2.1 / RFC 9700 PKCE Code Challenge Verification (RFC 7636, RFC 9700)
7. Demonstrating Proof-of-Possession (DPoP, RFC 9449, RFC 7638)
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import secrets
import time
from dataclasses import dataclass
from typing import Any
from urllib.parse import quote, urlparse

import jwt
from cryptography.hazmat.primitives.asymmetric import ec


def base64url_encode(data: bytes) -> str:
    """Encode bytes using base64url without padding (RFC 7515 / RFC 7638)."""
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def base64url_decode(data: str) -> bytes:
    """Decode base64url string with optional missing padding."""
    pad = len(data) % 4
    if pad > 0:
        data += "=" * (4 - pad)
    return base64.urlsafe_b64decode(data.encode("ascii"))


# =====================================================================
# 1. HTTP Basic Authentication (RFC 7617)
# =====================================================================


class BasicAuth:
    """HTTP Basic Authentication encoder and validator (RFC 7617)."""

    @staticmethod
    def encode(username: str, password: str) -> str:
        """Encode username and password into Authorization: Basic value."""
        raw = f"{username}:{password}".encode()
        encoded = base64.b64encode(raw).decode("ascii")
        return f"Basic {encoded}"

    @staticmethod
    def decode(header_value: str) -> tuple[str, str]:
        """Decode and parse Authorization: Basic header.

        Raises ValueError if scheme is invalid or credentials malformed.
        """
        parts = header_value.strip().split(" ", 1)
        if len(parts) != 2 or parts[0].lower() != "basic":
            raise ValueError("Invalid authorization scheme; expected 'Basic <base64>'")
        try:
            decoded_bytes = base64.b64decode(parts[1])
            decoded = decoded_bytes.decode()
        except Exception as err:
            raise ValueError("Malformed base64 credentials") from err

        if ":" not in decoded:
            raise ValueError("Malformed Basic credentials: missing ':' delimiter")
        user, password = decoded.split(":", 1)
        return user, password

    @classmethod
    def verify(cls, header_value: str, expected_user: str, expected_pass: str) -> bool:
        """Constant-time verification of Basic credentials."""
        try:
            user, password = cls.decode(header_value)
        except ValueError:
            return False
        return secrets.compare_digest(user, expected_user) and secrets.compare_digest(
            password, expected_pass
        )


# =====================================================================
# 2. HTTP Digest Access Authentication (RFC 7616)
# =====================================================================


class DigestAuth:
    """HTTP Digest Access Authentication with SHA-256 (RFC 7616)."""

    @staticmethod
    def compute_ha1(username: str, realm: str, password: str) -> str:
        """Calculate HA1 = SHA-256(username:realm:password)."""
        data = f"{username}:{realm}:{password}".encode()
        return hashlib.sha256(data).hexdigest()

    @staticmethod
    def compute_ha2(method: str, uri: str) -> str:
        """Calculate HA2 = SHA-256(method:digestURI)."""
        data = f"{method}:{uri}".encode()
        return hashlib.sha256(data).hexdigest()

    @classmethod
    def compute_response(
        cls,
        ha1: str,
        nonce: str,
        nc: str,
        cnonce: str,
        qop: str,
        method: str,
        uri: str,
    ) -> str:
        """Calculate response = SHA-256(HA1:nonce:nc:cnonce:qop:HA2)."""
        ha2 = cls.compute_ha2(method, uri)
        data = f"{ha1}:{nonce}:{nc}:{cnonce}:{qop}:{ha2}".encode()
        return hashlib.sha256(data).hexdigest()

    @classmethod
    def verify(
        cls,
        presented_response: str,
        stored_ha1: str,
        nonce: str,
        nc: str,
        cnonce: str,
        qop: str,
        method: str,
        uri: str,
    ) -> bool:
        """Verify client response against stored HA1 hash in constant time."""
        expected = cls.compute_response(
            ha1=stored_ha1,
            nonce=nonce,
            nc=nc,
            cnonce=cnonce,
            qop=qop,
            method=method,
            uri=uri,
        )
        return secrets.compare_digest(presented_response, expected)


# =====================================================================
# 3. OAuth 1.0a HMAC-SHA1 Request Signing (RFC 5849)
# =====================================================================


class OAuth1Signer:
    """OAuth 1.0a Signature Base String and HMAC-SHA1 signer (RFC 5849)."""

    @staticmethod
    def rfc3986_quote(value: str) -> str:
        """Percent-encode string according to RFC 5849 Section 3.6."""
        return quote(value, safe="~-._")

    @classmethod
    def normalize_uri(cls, uri: str) -> str:
        """Normalize Request URI according to RFC 5849 Section 3.4.1.2."""
        parsed = urlparse(uri)
        scheme = parsed.scheme.lower()
        netloc = parsed.netloc.lower()
        if (scheme == "http" and netloc.endswith(":80")) or (
            scheme == "https" and netloc.endswith(":443")
        ):
            netloc = netloc.rsplit(":", 1)[0]
        path = parsed.path or "/"
        return f"{scheme}://{netloc}{path}"

    @classmethod
    def normalize_parameters(cls, params: dict[str, str]) -> str:
        """Normalize parameters according to RFC 5849 Section 3.4.1.3."""
        encoded_pairs: list[tuple[str, str]] = [
            (cls.rfc3986_quote(k), cls.rfc3986_quote(v)) for k, v in params.items()
        ]
        # Sort lexicographically by name, then by value
        encoded_pairs.sort(key=lambda pair: (pair[0], pair[1]))
        return "&".join(f"{k}={v}" for k, v in encoded_pairs)

    @classmethod
    def construct_base_string(cls, method: str, uri: str, params: dict[str, str]) -> str:
        """Construct the Signature Base String per RFC 5849 Section 3.4.1.1."""
        norm_method = method.upper()
        norm_uri = cls.normalize_uri(uri)
        norm_params = cls.normalize_parameters(params)
        return (
            f"{cls.rfc3986_quote(norm_method)}&"
            f"{cls.rfc3986_quote(norm_uri)}&"
            f"{cls.rfc3986_quote(norm_params)}"
        )

    @classmethod
    def sign(
        cls,
        method: str,
        uri: str,
        params: dict[str, str],
        client_secret: str,
        token_secret: str,
    ) -> str:
        """Generate HMAC-SHA1 signature per RFC 5849 Section 3.4.2."""
        base_string = cls.construct_base_string(method, uri, params)
        key = f"{cls.rfc3986_quote(client_secret)}&{cls.rfc3986_quote(token_secret)}"
        mac = hmac.new(key.encode(), base_string.encode(), hashlib.sha1)
        return base64.b64encode(mac.digest()).decode("ascii")

    @classmethod
    def verify(
        cls,
        presented_signature: str,
        method: str,
        uri: str,
        params: dict[str, str],
        client_secret: str,
        token_secret: str,
    ) -> bool:
        """Verify HMAC-SHA1 signature in constant time."""
        expected = cls.sign(method, uri, params, client_secret, token_secret)
        return secrets.compare_digest(presented_signature, expected)


# =====================================================================
# 4. OAuth 2.0 Bearer Token (RFC 6749 / RFC 6750)
# =====================================================================


@dataclass(frozen=True)
class BearerToken:
    """OAuth 2.0 Bearer Token model (RFC 6750)."""

    access_token: str
    token_type: str = "Bearer"  # noqa: S105
    expires_in: int = 3600
    scope: str = "read write"

    def as_header(self) -> str:
        """Format as Authorization header (RFC 6750 Section 2.1)."""
        return f"Bearer {self.access_token}"


class BearerTokenValidator:
    """Validates Bearer token possession without cryptographic sender-constraint."""

    def __init__(self, valid_tokens: set[str]) -> None:
        self._valid_tokens = valid_tokens

    def validate_request(self, auth_header: str) -> bool:
        """Validate Bearer token.

        Demonstrates the core property of RFC 6750 Section 1.2:
        Any bearer in possession of the token can use it.
        """
        parts = auth_header.strip().split(" ", 1)
        if len(parts) != 2 or parts[0].lower() != "bearer":
            return False
        return parts[1] in self._valid_tokens


# =====================================================================
# 5. OpenID Connect ID Token Validation (OIDC Core 1.0)
# =====================================================================


class OIDCValidator:
    """Validates OIDC ID Tokens per OpenID Connect Core 1.0 Section 3.1.3.7."""

    def __init__(self, expected_issuer: str, client_id: str, secret_or_key: str) -> None:
        self.expected_issuer = expected_issuer
        self.client_id = client_id
        self.secret_or_key = secret_or_key

    def validate_id_token(
        self,
        id_token_jwt: str,
        expected_nonce: str | None = None,
        now: float | None = None,
    ) -> dict[str, Any]:
        """Validate ID token signature, issuer, audience, expiration, and nonce."""
        current_time = time.time() if now is None else now
        try:
            payload: dict[str, Any] = jwt.decode(
                id_token_jwt,
                self.secret_or_key,
                algorithms=["HS256", "RS256", "ES256"],
                audience=self.client_id,
                issuer=self.expected_issuer,
                options={
                    "verify_signature": True,
                    "verify_aud": True,
                    "verify_iss": True,
                    "verify_exp": True,
                },
            )
        except jwt.PyJWTError as err:
            raise ValueError(f"ID token validation failed: {err}") from err

        if payload.get("exp", 0) < current_time:
            raise ValueError("ID token is expired")

        if expected_nonce is not None:
            token_nonce = payload.get("nonce")
            if not token_nonce or not secrets.compare_digest(token_nonce, expected_nonce):
                raise ValueError("ID token nonce mismatch")

        return payload


# =====================================================================
# 6. OAuth 2.1 / RFC 9700 PKCE Verification (RFC 7636, RFC 9700)
# =====================================================================


class PKCEEngine:
    """Implements PKCE with the S256 method only (RFC 7636, RFC 9700 Section 2.1.1)."""

    @staticmethod
    def generate_code_verifier() -> str:
        """Generate high-entropy cryptographic code_verifier (43-128 chars)."""
        token = secrets.token_urlsafe(64)
        return token[:64]

    @classmethod
    def compute_s256_challenge(cls, code_verifier: str) -> str:
        """Calculate code_challenge = BASE64URL(SHA256(code_verifier))."""
        digest = hashlib.sha256(code_verifier.encode("ascii")).digest()
        return base64url_encode(digest)

    @classmethod
    def verify(
        cls,
        code_verifier: str,
        registered_challenge: str | None,
        registered_method: str = "S256",
    ) -> bool:
        """Verify code_verifier against registered challenge.

        Enforces RFC 9700 downgrade defenses:
        1. If no challenge was registered, code_verifier MUST be rejected (RFC 9700 Section 4.8.2).
        2. 'plain' challenge method is rejected (forbidden by OAuth 2.1; RFC 9700 Section 2.1.1
           only says clients SHOULD use S256).
        """
        if registered_challenge is None:
            # Downgrade attack attempt: authorization was initiated without PKCE
            return False

        if registered_method != "S256":
            # OAuth 2.1 (draft-ietf-oauth-v2-1 Section 7.5.2) forbids plain
            return False

        if not (43 <= len(code_verifier) <= 128):
            return False

        computed = cls.compute_s256_challenge(code_verifier)
        return secrets.compare_digest(computed, registered_challenge)


# =====================================================================
# 7. Demonstrating Proof-of-Possession (DPoP, RFC 9449, RFC 7638)
# =====================================================================


class DPoPManager:
    """RFC 9449 DPoP key management, proof generation, and verification engine."""

    @staticmethod
    def generate_key_pair() -> tuple[ec.EllipticCurvePrivateKey, dict[str, str]]:
        """Generate EC P-256 key pair and public JWK representation."""
        private_key = ec.generate_private_key(ec.SECP256R1())
        pub_numbers = private_key.public_key().public_numbers()
        x_bytes = pub_numbers.x.to_bytes(32, byteorder="big")
        y_bytes = pub_numbers.y.to_bytes(32, byteorder="big")

        public_jwk = {
            "kty": "EC",
            "crv": "P-256",
            "x": base64url_encode(x_bytes),
            "y": base64url_encode(y_bytes),
        }
        return private_key, public_jwk

    @staticmethod
    def compute_jwk_thumbprint(jwk: dict[str, Any]) -> str:
        """Compute RFC 7638 JWK SHA-256 thumbprint (jkt).

        Canonical JSON dictionary sorted strictly by member names: crv, kty, x, y.
        """
        canonical_dict = {
            "crv": str(jwk["crv"]),
            "kty": str(jwk["kty"]),
            "x": str(jwk["x"]),
            "y": str(jwk["y"]),
        }
        canonical_json = json.dumps(canonical_dict, separators=(",", ":"), sort_keys=True)
        digest = hashlib.sha256(canonical_json.encode()).digest()
        return base64url_encode(digest)

    @staticmethod
    def compute_ath(access_token: str) -> str:
        """Compute access token hash (ath) = BASE64URL(SHA256(access_token))."""
        digest = hashlib.sha256(access_token.encode("ascii")).digest()
        return base64url_encode(digest)

    @classmethod
    def create_proof(
        cls,
        private_key: ec.EllipticCurvePrivateKey,
        public_jwk: dict[str, str],
        method: str,
        uri: str,
        access_token: str | None = None,
        nonce: str | None = None,
        jti: str | None = None,
        iat: int | None = None,
    ) -> str:
        """Create signed DPoP proof JWT per RFC 9449 Section 4.1-4.2."""
        headers = {
            "typ": "dpop+jwt",
            "alg": "ES256",
            "jwk": public_jwk,
        }
        # Normalize URI: strip query and fragment per Section 4.2
        parsed = urlparse(uri)
        normalized_uri = f"{parsed.scheme}://{parsed.netloc}{parsed.path}"

        payload: dict[str, Any] = {
            "jti": jti or secrets.token_urlsafe(16),
            "htm": method.upper(),
            "htu": normalized_uri,
            "iat": int(time.time()) if iat is None else iat,
        }
        if access_token is not None:
            payload["ath"] = cls.compute_ath(access_token)
        if nonce is not None:
            payload["nonce"] = nonce

        return jwt.encode(payload, private_key, algorithm="ES256", headers=headers)

    @classmethod
    def verify_proof(
        cls,
        dpop_header: str,
        method: str,
        uri: str,
        expected_access_token: str | None = None,
        expected_nonce: str | None = None,
        replay_cache: set[str] | None = None,
        max_age_seconds: int = 300,
        now: float | None = None,
    ) -> dict[str, Any]:
        """Validate DPoP proof JWT against incoming HTTP request (RFC 9449 Section 4.3).

        Returns dict containing the verified JWK thumbprint ('jkt') and payload claims.
        """
        current_time = time.time() if now is None else now

        # 1. Parse unverified header to extract jwk and alg
        try:
            unverified_header = jwt.get_unverified_header(dpop_header)
        except Exception as err:
            raise ValueError("Malformed DPoP proof JWT") from err

        if unverified_header.get("typ") != "dpop+jwt":
            raise ValueError("Invalid DPoP header typ; MUST be 'dpop+jwt'")

        alg = unverified_header.get("alg")
        if alg != "ES256":
            raise ValueError(f"Unsupported or insecure algorithm: {alg}")

        raw_jwk = unverified_header.get("jwk")
        if not isinstance(raw_jwk, dict):
            raise ValueError("Missing or invalid 'jwk' in DPoP header")

        jwk: dict[str, Any] = raw_jwk  # pyright: ignore[reportUnknownVariableType]

        # Ensure no private key elements present
        if any(k in jwk for k in ("d", "p", "q", "dp", "dq", "qi")):
            raise ValueError("DPoP jwk header MUST NOT contain private key components")

        if jwk.get("kty") != "EC" or jwk.get("crv") != "P-256":
            raise ValueError("Only EC P-256 keys supported in this reference validator")

        x_val = jwk.get("x")
        y_val = jwk.get("y")
        if not isinstance(x_val, str) or not isinstance(y_val, str):
            raise ValueError("Invalid public key coordinates in jwk")

        # 2. Reconstruct EC public key from JWK
        try:
            x_bytes = base64url_decode(x_val)
            y_bytes = base64url_decode(y_val)
            x_int = int.from_bytes(x_bytes, byteorder="big")
            y_int = int.from_bytes(y_bytes, byteorder="big")
            public_numbers = ec.EllipticCurvePublicNumbers(x_int, y_int, ec.SECP256R1())
            public_key = public_numbers.public_key()
        except Exception as err:
            raise ValueError("Invalid public key coordinates in jwk") from err

        # 3. Verify signature and decode claims
        try:
            claims: dict[str, Any] = jwt.decode(
                dpop_header,
                public_key,
                algorithms=["ES256"],
                options={"verify_signature": True, "verify_exp": False},
            )
        except Exception as err:
            raise ValueError(f"DPoP signature verification failed: {err}") from err

        # 4. Mandatory claims presence
        for req in ("jti", "htm", "htu", "iat"):
            if req not in claims:
                raise ValueError(f"Missing mandatory DPoP claim: '{req}'")

        # 5. Method verification (RFC 9449 Section 4.3 step 8; HTTP methods are case-sensitive)
        if claims["htm"] != method:
            raise ValueError(f"DPoP 'htm' mismatch: expected {method}, got {claims['htm']}")

        # 6. URI verification (without query and fragment)
        parsed = urlparse(uri)
        expected_htu = f"{parsed.scheme}://{parsed.netloc}{parsed.path}"
        if claims["htu"] != expected_htu:
            raise ValueError(f"DPoP 'htu' mismatch: expected {expected_htu}, got {claims['htu']}")

        # 7. Timestamp / freshness verification
        iat = claims["iat"]
        if abs(current_time - iat) > max_age_seconds:
            raise ValueError(f"DPoP proof expired or clock skew exceeded: iat={iat}")

        # 8. Replay cache check
        jti = claims["jti"]
        if replay_cache is not None:
            if jti in replay_cache:
                raise ValueError(f"DPoP replay detected: jti {jti} already used")
            replay_cache.add(jti)

        # 9. Server nonce verification
        if expected_nonce is not None:
            presented_nonce = claims.get("nonce")
            if not presented_nonce or not secrets.compare_digest(presented_nonce, expected_nonce):
                raise ValueError("DPoP nonce mismatch")

        # 10. Access token hash (ath) verification
        if expected_access_token is not None:
            ath = claims.get("ath")
            if not ath:
                raise ValueError("Missing 'ath' claim in resource access DPoP proof")
            expected_ath = cls.compute_ath(expected_access_token)
            if not secrets.compare_digest(ath, expected_ath):
                raise ValueError("DPoP 'ath' does not match presented access token")

        # Compute and return JWK thumbprint
        jkt = cls.compute_jwk_thumbprint(jwk)
        return {"jkt": jkt, "claims": claims}
