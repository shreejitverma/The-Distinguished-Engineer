"""Project 4 capstone: an OAuth 2.1 (draft-17) authorization server and a DPoP resource server.

One in-memory module with three parts:

* `AuthorizationServer`: authorization-code issuance with mandatory S256 PKCE, one-time codes,
  refresh-token rotation with reuse detection (RFC 9700 Section 4.14.2), and DPoP-bound grants
  (RFC 9449 Sections 5 and 10).
* `ResourceServer` and `DPoPVerifier`: RFC 9068 / RFC 8725 access-token validation, the RFC 9449
  Section 4.3 proof checklist, jti replay protection, and server-provided nonces.
* `create_app`: a Starlette application exposing `POST /token` and tenant-scoped invoice routes,
  where the tenant comes from the token and never from the request.

Everything is deterministic given an injected clock; nothing opens a socket.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import re
import secrets
from collections.abc import Callable, Mapping
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Any, Literal, cast
from urllib.parse import parse_qs, urlencode, urlsplit

import jwt
from cryptography.hazmat.primitives.asymmetric import ec
from starlette.applications import Starlette
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

if TYPE_CHECKING:
    from starlette.requests import Request

Clock = Callable[[], float]

DPOP_ALGS: tuple[str, ...] = ("ES256",)
PRIVATE_JWK_MEMBERS: frozenset[str] = frozenset({"d", "p", "q", "dp", "dq", "qi", "k"})
_VERIFIER_RE = re.compile(r"[A-Za-z0-9\-._~]{43,128}")
_CHALLENGE_RE = re.compile(r"[A-Za-z0-9_-]{43}")
_COORD_RE = re.compile(r"[A-Za-z0-9_-]{43}")
_TOKEN68_RE = re.compile(r"[A-Za-z0-9\-._~+/]+=*")
_NO_STORE = {"Cache-Control": "no-store", "Pragma": "no-cache"}


# ---------------------------------------------------------------------------
# Encodings and hashes
# ---------------------------------------------------------------------------


def b64url(data: bytes) -> str:
    """Base64url without padding (RFC 7515 Section 2)."""
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def s256_challenge(verifier: str) -> str:
    """`BASE64URL-ENCODE(SHA256(ASCII(code_verifier)))` (RFC 7636 Section 4.2)."""
    return b64url(hashlib.sha256(verifier.encode("ascii")).digest())


def access_token_hash(token: str) -> str:
    """The `ath` claim: base64url of SHA-256 of the ASCII access token (RFC 9449 Section 4.2)."""
    return b64url(hashlib.sha256(token.encode("ascii")).digest())


def jwk_thumbprint(jwk: Mapping[str, Any]) -> str:
    """RFC 7638 Section 3 thumbprint of an EC P-256 public JWK (the only key type accepted here)."""
    if jwk.get("kty") != "EC" or jwk.get("crv") != "P-256":
        raise ValueError("only EC P-256 keys are accepted")
    x, y = jwk.get("x"), jwk.get("y")
    if not (isinstance(x, str) and isinstance(y, str)):
        raise ValueError("x and y must be strings")
    if not (_COORD_RE.fullmatch(x) and _COORD_RE.fullmatch(y)):
        raise ValueError("x and y must be 32-octet base64url values")
    canonical = {"crv": "P-256", "kty": "EC", "x": x, "y": y}
    digest = hashlib.sha256(json.dumps(canonical, sort_keys=True, separators=(",", ":")).encode())
    return b64url(digest.digest())


def normalize_htu(url: str) -> str:
    """Normalize a target URI for the `htu` comparison (RFC 9449 Section 4.3, after the list).

    Lowercases scheme and host, drops a default port, drops query and fragment, maps an empty
    path to "/", and uppercases percent-encoding hex digits. The path is otherwise verbatim.
    """
    parts = urlsplit(url)
    scheme = parts.scheme.lower()
    host = (parts.hostname or "").lower()
    port = parts.port
    default = {"http": 80, "https": 443}.get(scheme)
    netloc = host if port is None or port == default else f"{host}:{port}"
    path = re.sub(r"%[0-9a-fA-F]{2}", lambda m: m.group(0).upper(), parts.path or "/")
    return f"{scheme}://{netloc}{path}"


# ---------------------------------------------------------------------------
# Errors
# ---------------------------------------------------------------------------


class OAuthError(Exception):
    """A protocol error rendered as a JSON body plus `error` and optional challenge headers."""

    def __init__(
        self,
        error: str,
        description: str,
        status: int = 400,
        headers: Mapping[str, str] | None = None,
        *,
        redirectable: bool = False,
    ) -> None:
        super().__init__(f"{error}: {description}")
        self.error = error
        self.description = description
        self.status = status
        self.headers = dict(headers or {})
        self.redirectable = redirectable


def _redirectable(error: str, description: str) -> OAuthError:
    """An authorization-endpoint error that is safe to return via the registered redirect URI."""
    return OAuthError(error, description, redirectable=True)


class DPoPProofError(Exception):
    """A DPoP proof failed RFC 9449 Section 4.3; the caller maps it to a 400 or 401."""

    def __init__(self, error: str, description: str, nonce: str | None = None) -> None:
        super().__init__(f"{error}: {description}")
        self.error = error
        self.description = description
        self.nonce = nonce


# ---------------------------------------------------------------------------
# DPoP: nonces, replay cache, verifier, and a client-side key
# ---------------------------------------------------------------------------


class NonceIssuer:
    """Stateless server-provided nonces: 8-octet timestamp plus a truncated HMAC tag.

    Nonces must be unpredictable (RFC 9449 Section 8); the tag is, the timestamp is not.
    """

    def __init__(self, secret: bytes, clock: Clock, lifetime: float = 300.0) -> None:
        self._secret = secret
        self._clock = clock
        self._lifetime = lifetime

    def _tag(self, stamp: bytes) -> bytes:
        return hmac.new(self._secret, b"dpop-nonce\x00" + stamp, hashlib.sha256).digest()[:16]

    def issue(self) -> str:
        stamp = int(self._clock()).to_bytes(8, "big")
        return b64url(stamp + self._tag(stamp))

    def is_valid(self, nonce: str) -> bool:
        try:
            raw = base64.urlsafe_b64decode(nonce + "=" * (-len(nonce) % 4))
        except ValueError:
            return False
        if len(raw) != 24 or not hmac.compare_digest(raw[8:], self._tag(raw[:8])):
            return False
        return 0 <= self._clock() - int.from_bytes(raw[:8], "big") <= self._lifetime


class ReplayCache:
    """Single-use `jti` memory that fails closed when full (RFC 9449 Section 11.1)."""

    def __init__(self, clock: Clock, ttl: float, max_entries: int) -> None:
        self._clock = clock
        self._ttl = ttl
        self._max = max_entries
        self._seen: dict[str, float] = {}

    def check_and_add(self, key: str) -> Literal["fresh", "replay", "full"]:
        now = self._clock()
        while self._seen:
            oldest = next(iter(self._seen))
            if self._seen[oldest] >= now:  # keep through the inclusive end of the iat window
                break
            del self._seen[oldest]
        digest = hashlib.sha256(key.encode()).hexdigest()
        if digest in self._seen:
            return "replay"
        if len(self._seen) >= self._max:
            return "full"
        self._seen[digest] = now + self._ttl
        return "fresh"

    def __len__(self) -> int:
        return len(self._seen)


@dataclass(frozen=True)
class DPoPPolicy:
    """Local policy knobs; the RFC leaves windows and sizes to the deployment."""

    max_age: float = 60.0
    future_skew: float = 5.0
    max_jti_length: int = 128
    max_proof_length: int = 4096
    max_replay_entries: int = 100_000

    @property
    def replay_ttl(self) -> float:
        """A jti must outlive the longest time its proof could still pass the `iat` check."""
        return self.max_age + self.future_skew


@dataclass(frozen=True)
class VerifiedProof:
    jkt: str
    jti: str
    iat: float


class DPoPVerifier:
    """The RFC 9449 Section 4.3 checklist, in the order a cheap-to-expensive reject needs."""

    def __init__(
        self, clock: Clock, policy: DPoPPolicy | None = None, nonces: NonceIssuer | None = None
    ) -> None:
        self._clock = clock
        self._policy = policy or DPoPPolicy()
        self._nonces = nonces
        self._replay = ReplayCache(clock, self._policy.replay_ttl, self._policy.max_replay_entries)

    @property
    def replay_cache(self) -> ReplayCache:
        return self._replay

    def verify(
        self, proofs: list[str], *, method: str, htu: str, access_token: str | None
    ) -> VerifiedProof:
        bad = "invalid_dpop_proof"
        if len(proofs) != 1:
            raise DPoPProofError(bad, "exactly one DPoP header is required")
        proof = proofs[0]
        if len(proof) > self._policy.max_proof_length:
            raise DPoPProofError(bad, "proof too large")
        try:
            header = jwt.get_unverified_header(proof)
        except jwt.PyJWTError as exc:
            raise DPoPProofError(bad, "proof is not a well-formed JWT") from exc
        if header.get("typ") != "dpop+jwt":
            raise DPoPProofError(bad, "typ must be dpop+jwt")
        if header.get("alg") not in DPOP_ALGS:
            raise DPoPProofError(bad, "alg not acceptable")
        raw_jwk = header.get("jwk")
        if not isinstance(raw_jwk, dict):
            raise DPoPProofError(bad, "jwk header is required")
        jwk = cast("dict[str, Any]", raw_jwk)
        if PRIVATE_JWK_MEMBERS & jwk.keys():
            raise DPoPProofError(bad, "jwk must not contain private key material")
        try:
            jkt = jwk_thumbprint(jwk)
            claims = jwt.decode(
                proof,
                jwt.PyJWK.from_dict(jwk, algorithm="ES256"),
                algorithms=list(DPOP_ALGS),
                options={
                    "require": ["jti", "htm", "htu", "iat"],
                    "verify_exp": False,
                    "verify_nbf": False,
                    "verify_iat": False,
                    "verify_aud": False,
                    "verify_iss": False,
                },
            )
        except (jwt.PyJWTError, ValueError, TypeError) as exc:
            raise DPoPProofError(bad, "signature or claims invalid") from exc
        jti, htm, claimed_htu, iat = (claims[k] for k in ("jti", "htm", "htu", "iat"))
        if not (isinstance(jti, str) and isinstance(htm, str) and isinstance(claimed_htu, str)):
            raise DPoPProofError(bad, "jti, htm and htu must be strings")
        if isinstance(iat, bool) or not isinstance(iat, int | float):
            raise DPoPProofError(bad, "iat must be a number")
        if not 0 < len(jti) <= self._policy.max_jti_length:
            raise DPoPProofError(bad, "jti length out of range")
        if htm != method:
            raise DPoPProofError(bad, "htm does not match the request method")
        if normalize_htu(claimed_htu) != normalize_htu(htu):
            raise DPoPProofError(bad, "htu does not match the request target")
        if self._nonces is not None:
            nonce = claims.get("nonce")
            if not (isinstance(nonce, str) and self._nonces.is_valid(nonce)):
                raise DPoPProofError("use_dpop_nonce", "nonce required", self._nonces.issue())
        now = self._clock()
        if not now - self._policy.max_age <= iat <= now + self._policy.future_skew:
            raise DPoPProofError(bad, "iat outside the acceptance window")
        if access_token is not None and not (
            isinstance(claims.get("ath"), str)
            and hmac.compare_digest(claims["ath"], access_token_hash(access_token))
        ):
            raise DPoPProofError(bad, "ath does not match the access token")
        outcome = self._replay.check_and_add(f"{jkt}:{jti}")
        if outcome == "replay":
            raise DPoPProofError(bad, "jti already used")
        if outcome == "full":
            raise DPoPProofError("server_busy", "replay cache is full")
        return VerifiedProof(jkt=jkt, jti=jti, iat=float(iat))


class DPoPKey:
    """A client-side proof-of-possession key pair that mints RFC 9449 proofs."""

    def __init__(self) -> None:
        self._private = ec.generate_private_key(ec.SECP256R1())
        numbers = self._private.public_key().public_numbers()
        self.jwk: dict[str, str] = {
            "kty": "EC",
            "crv": "P-256",
            "x": b64url(numbers.x.to_bytes(32, "big")),
            "y": b64url(numbers.y.to_bytes(32, "big")),
        }
        self.jkt = jwk_thumbprint(self.jwk)

    def sign(self, claims: Mapping[str, Any], headers: Mapping[str, Any]) -> str:
        """Sign arbitrary claims and JOSE headers with this key (for negative tests)."""
        return jwt.encode(dict(claims), self._private, algorithm="ES256", headers=dict(headers))

    def proof(
        self,
        *,
        method: str,
        url: str,
        iat: float,
        access_token: str | None = None,
        nonce: str | None = None,
        jti: str | None = None,
        typ: str = "dpop+jwt",
    ) -> str:
        claims: dict[str, Any] = {
            "jti": jti or secrets.token_urlsafe(16),
            "htm": method,
            "htu": url,
            "iat": int(iat),
        }
        if access_token is not None:
            claims["ath"] = access_token_hash(access_token)
        if nonce is not None:
            claims["nonce"] = nonce
        return jwt.encode(
            claims, self._private, algorithm="ES256", headers={"typ": typ, "jwk": self.jwk}
        )


# ---------------------------------------------------------------------------
# Authorization server
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class Client:
    """A registered public client; `dpop_bound` is `dpop_bound_access_tokens` (RFC 9449 5.2)."""

    client_id: str
    redirect_uris: frozenset[str]
    scopes: frozenset[str]
    dpop_bound: bool


@dataclass
class _Code:
    client_id: str
    redirect_uri: str
    challenge: str
    grant_id: str
    expires_at: float
    dpop_jkt: str | None
    used: bool = False


@dataclass
class _Grant:
    grant_id: str
    client_id: str
    subject: str
    tenant_id: str
    scope: frozenset[str]
    jkt: str | None
    revoked: bool = False


@dataclass
class _Refresh:
    grant_id: str
    expires_at: float
    used: bool = False


@dataclass(frozen=True)
class ASConfig:
    issuer: str
    audience: str
    kid: str = "as-key-1"
    code_ttl: float = 60.0
    access_ttl: float = 300.0
    refresh_ttl: float = 30 * 86400.0

    @property
    def token_endpoint(self) -> str:
        return f"{self.issuer}/token"


def _h(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


class AuthorizationServer:
    """In-memory authorization server; every secret is stored only as its SHA-256."""

    def __init__(
        self,
        config: ASConfig,
        clock: Clock,
        signing_key: ec.EllipticCurvePrivateKey,
        clients: list[Client],
        verifier: DPoPVerifier,
        nonces: NonceIssuer | None = None,
    ) -> None:
        self.config = config
        self._clock = clock
        self._key = signing_key
        self._clients = {c.client_id: c for c in clients}
        self._verifier = verifier
        self._nonces = nonces
        self._codes: dict[str, _Code] = {}
        self._grants: dict[str, _Grant] = {}
        self._refresh: dict[str, _Refresh] = {}

    @property
    def signing_key(self) -> ec.EllipticCurvePrivateKey:
        """The access-token signing key; exposed so tests can mint tokens with a defect."""
        return self._key

    def stored_refresh_keys(self) -> frozenset[str]:
        """The lookup keys of stored refresh tokens (SHA-256 hex digests, never the tokens)."""
        return frozenset(self._refresh)

    def grant_active(self, grant_id: str) -> bool:
        grant = self._grants.get(grant_id)
        return grant is not None and not grant.revoked

    def authorize(
        self,
        *,
        client_id: str,
        redirect_uri: str,
        response_type: str,
        code_challenge: str | None,
        code_challenge_method: str | None,
        scope: str,
        state: str,
        subject: str,
        tenant_id: str,
        dpop_jkt: str | None = None,
    ) -> str:
        """Issue a code for an already-authenticated and consenting user; return the redirect."""
        client = self._clients.get(client_id)
        if client is None:
            raise OAuthError("invalid_request", "unknown client_id")
        if redirect_uri not in client.redirect_uris:  # exact string match (draft-17 2.3.1)
            raise OAuthError("invalid_request", "redirect_uri is not registered")
        if response_type != "code":
            raise _redirectable("unsupported_response_type", "only code is supported")
        if not code_challenge or code_challenge_method != "S256":
            raise _redirectable("invalid_request", "code_challenge with method S256 required")
        if not _CHALLENGE_RE.fullmatch(code_challenge):
            raise _redirectable("invalid_request", "code_challenge must be 43 base64url chars")
        wanted = frozenset(scope.split())
        if not wanted or not wanted <= client.scopes:
            raise _redirectable("invalid_scope", "scope not allowed for this client")
        grant_id, code = secrets.token_urlsafe(12), secrets.token_urlsafe(32)
        self._grants[grant_id] = _Grant(grant_id, client_id, subject, tenant_id, wanted, None)
        self._codes[_h(code)] = _Code(
            client_id,
            redirect_uri,
            code_challenge,
            grant_id,
            self._clock() + self.config.code_ttl,
            dpop_jkt,
        )
        query = urlencode({"code": code, "state": state, "iss": self.config.issuer})
        return f"{redirect_uri}?{query}"

    def token(self, body: Mapping[str, str], dpop_headers: list[str]) -> dict[str, Any]:
        """The token endpoint for `authorization_code` and `refresh_token` grants."""
        client = self._clients.get(body.get("client_id", ""))
        if client is None:
            raise OAuthError("invalid_client", "unknown client_id", 401)
        proof: VerifiedProof | None = None
        if client.dpop_bound:
            try:
                proof = self._verifier.verify(
                    dpop_headers, method="POST", htu=self.config.token_endpoint, access_token=None
                )
            except DPoPProofError as exc:
                headers = {"DPoP-Nonce": exc.nonce} if exc.nonce else {}
                raise OAuthError(exc.error, exc.description, 400, headers) from exc
        grant_type = body.get("grant_type")
        if grant_type == "authorization_code":
            grant, scope = self._redeem_code(body, client, proof), None
        elif grant_type == "refresh_token":
            grant, scope = self._redeem_refresh(body, client, proof)
        else:
            raise OAuthError("unsupported_grant_type", "unsupported grant_type")
        return self._issue(grant, scope or grant.scope)

    def _revoke(self, grant_id: str) -> None:
        self._grants[grant_id].revoked = True

    def _redeem_code(
        self, body: Mapping[str, str], client: Client, proof: VerifiedProof | None
    ) -> _Grant:
        code, verifier = body.get("code"), body.get("code_verifier")
        if not code or not verifier:
            raise OAuthError("invalid_request", "code and code_verifier are required")
        record = self._codes.get(_h(code))
        if record is None or record.client_id != client.client_id:
            raise OAuthError("invalid_grant", "unknown authorization code")
        if not _VERIFIER_RE.fullmatch(verifier) or not hmac.compare_digest(
            s256_challenge(verifier), record.challenge
        ):
            raise OAuthError("invalid_grant", "PKCE verification failed")  # code stays usable
        if body.get("redirect_uri", record.redirect_uri) != record.redirect_uri:
            raise OAuthError("invalid_grant", "redirect_uri mismatch")
        if record.dpop_jkt is not None and (proof is None or proof.jkt != record.dpop_jkt):
            raise OAuthError("invalid_grant", "code is bound to a different DPoP key")
        if record.used:  # a second VALID redemption: revoke everything (draft-17 4.1.3, 7.5.3)
            self._revoke(record.grant_id)
            raise OAuthError("invalid_grant", "authorization code already used")
        if self._clock() >= record.expires_at:
            raise OAuthError("invalid_grant", "authorization code expired")
        record.used = True
        grant = self._grants[record.grant_id]
        grant.jkt = proof.jkt if proof else None
        return grant

    def _redeem_refresh(
        self, body: Mapping[str, str], client: Client, proof: VerifiedProof | None
    ) -> tuple[_Grant, frozenset[str]]:
        token = body.get("refresh_token")
        record = self._refresh.get(_h(token)) if token else None
        if record is None:
            raise OAuthError("invalid_grant", "unknown refresh token")
        grant = self._grants[record.grant_id]
        if grant.client_id != client.client_id or grant.revoked:
            raise OAuthError("invalid_grant", "refresh token not usable")
        if grant.jkt is not None and (proof is None or proof.jkt != grant.jkt):
            raise OAuthError("invalid_dpop_proof", "refresh token is bound to another key")
        if record.used:  # rotation reuse: the legitimate client or a thief, we cannot tell
            self._revoke(grant.grant_id)
            raise OAuthError("invalid_grant", "refresh token reuse detected; grant revoked")
        if self._clock() >= record.expires_at:
            raise OAuthError("invalid_grant", "refresh token expired")
        requested = frozenset(body["scope"].split()) if "scope" in body else grant.scope
        if not requested <= grant.scope:
            raise OAuthError("invalid_scope", "scope exceeds the original grant")
        record.used = True
        return grant, requested

    def _issue(self, grant: _Grant, scope: frozenset[str]) -> dict[str, Any]:
        now = int(self._clock())
        claims: dict[str, Any] = {
            "iss": self.config.issuer,
            "sub": grant.subject,
            "aud": self.config.audience,
            "exp": now + int(self.config.access_ttl),
            "iat": now,
            "jti": secrets.token_urlsafe(16),
            "client_id": grant.client_id,
            "scope": " ".join(sorted(scope)),
            "tenant_id": grant.tenant_id,
            "gid": grant.grant_id,
        }
        if grant.jkt is not None:
            claims["cnf"] = {"jkt": grant.jkt}
        access = jwt.encode(
            claims, self._key, algorithm="ES256", headers={"typ": "at+jwt", "kid": self.config.kid}
        )
        refresh = secrets.token_urlsafe(32)
        expires = self._clock() + self.config.refresh_ttl
        self._refresh[_h(refresh)] = _Refresh(grant.grant_id, expires)
        return {
            "access_token": access,
            "token_type": "DPoP" if grant.jkt is not None else "Bearer",
            "expires_in": int(self.config.access_ttl),
            "refresh_token": refresh,
            "scope": claims["scope"],
        }


# ---------------------------------------------------------------------------
# Resource server and the tenant-scoped store
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class Principal:
    sub: str
    tenant_id: str
    scopes: frozenset[str]
    grant_id: str


@dataclass(frozen=True)
class Invoice:
    invoice_id: str
    tenant_id: str
    amount_cents: int


class InvoiceStore:
    """Rows are keyed by (tenant_id, invoice_id): an unscoped lookup is not expressible."""

    def __init__(self) -> None:
        self._rows: dict[tuple[str, str], Invoice] = {}
        self._counters: dict[str, int] = {}

    def create(self, tenant_id: str, amount_cents: int) -> Invoice:
        n = self._counters.get(tenant_id, 0) + 1
        self._counters[tenant_id] = n
        row = Invoice(f"inv_{n}", tenant_id, amount_cents)
        self._rows[(tenant_id, row.invoice_id)] = row
        return row

    def get(self, tenant_id: str, invoice_id: str) -> Invoice | None:
        return self._rows.get((tenant_id, invoice_id))

    def list(self, tenant_id: str) -> list[Invoice]:
        return [r for (t, _), r in self._rows.items() if t == tenant_id]


@dataclass(frozen=True)
class RSConfig:
    issuer: str
    audience: str
    kid: str
    public_base_url: str
    accept_bearer: bool = False


class ResourceServer:
    """Validates access tokens and DPoP proofs; holds no per-request trust in `Host`."""

    def __init__(
        self,
        config: RSConfig,
        clock: Clock,
        verification_key: ec.EllipticCurvePublicKey,
        verifier: DPoPVerifier,
        grant_active: Callable[[str], bool],
    ) -> None:
        self._config = config
        self._clock = clock
        self._key = verification_key
        self._verifier = verifier
        self._grant_active = grant_active

    def _challenge(self, error: str | None, description: str | None, scheme: str) -> str:
        algs = 'algs="ES256"'
        params = [f'error="{error}"', f'error_description="{description}"'] if error else []
        mine = f"{scheme} " + ", ".join([*params, *([algs] if scheme == "DPoP" else [])])
        mine = mine.strip()
        if scheme == "DPoP" and not self._config.accept_bearer:
            return mine
        other = 'DPoP algs="ES256"' if scheme == "Bearer" else "Bearer"
        return f"{mine}, {other}"

    def _fail(
        self,
        status: int,
        error: str | None,
        description: str,
        scheme: str,
        extra: Mapping[str, str] | None = None,
    ) -> OAuthError:
        headers = {
            "WWW-Authenticate": self._challenge(error, description if error else None, scheme)
        }
        headers.update(extra or {})
        return OAuthError(error or "unauthorized", description, status, headers)

    def _validate_jwt(self, token: str, scheme: str) -> dict[str, Any]:
        def invalid(why: str) -> OAuthError:
            return self._fail(401, "invalid_token", why, scheme)

        try:
            header = jwt.get_unverified_header(token)
            if header.get("typ") not in ("at+jwt", "application/at+jwt"):  # RFC 9068 Section 4
                raise invalid("typ must be at+jwt")
            if header.get("alg") != "ES256" or header.get("kid") != self._config.kid:
                raise invalid("alg or kid not accepted")
            claims = jwt.decode(
                token,
                self._key,
                algorithms=["ES256"],
                audience=self._config.audience,
                issuer=self._config.issuer,
                options={
                    "require": ["iss", "sub", "aud", "exp", "iat", "jti", "client_id"],
                    "verify_exp": False,
                    "verify_nbf": False,
                    "verify_iat": False,
                },
            )
        except jwt.PyJWTError as exc:
            raise invalid("token rejected") from exc
        now = self._clock()
        if not isinstance(claims["exp"], int | float) or now >= claims["exp"]:
            raise invalid("token expired")
        for name in ("tenant_id", "scope", "gid", "sub"):
            if not isinstance(claims.get(name), str) or not claims[name]:
                raise invalid(f"{name} claim missing")
        return claims

    def authenticate(
        self, *, authorization: list[str], dpop: list[str], method: str, path: str
    ) -> Principal:
        """Resolve the caller from `Authorization` plus `DPoP`; raise `OAuthError` otherwise."""
        scheme_hint = "Bearer" if self._config.accept_bearer else "DPoP"
        if not authorization:
            raise self._fail(401, None, "authentication required", scheme_hint)
        if len(authorization) > 1:
            raise self._fail(400, "invalid_request", "multiple Authorization headers", scheme_hint)
        name, _, token = authorization[0].partition(" ")
        scheme = {"bearer": "Bearer", "dpop": "DPoP"}.get(name.lower())  # RFC 9110 Section 11.1
        if scheme is None:
            raise self._fail(401, None, "unsupported scheme", scheme_hint)
        if not _TOKEN68_RE.fullmatch(token):
            raise self._fail(400, "invalid_request", "malformed credentials", scheme)
        claims = self._validate_jwt(token, scheme)
        if not self._grant_active(claims["gid"]):
            raise self._fail(401, "invalid_token", "grant revoked", scheme)
        cnf = claims.get("cnf")
        bound = cast("dict[str, Any]", cnf).get("jkt") if isinstance(cnf, dict) else None
        if scheme == "Bearer":
            if bound is not None or not self._config.accept_bearer:  # RFC 9449 Section 7.2
                raise self._fail(401, "invalid_token", "DPoP-bound token sent as Bearer", scheme)
        else:
            if bound is None:
                raise self._fail(401, "invalid_token", "token is not DPoP-bound", scheme)
            try:
                proof = self._verifier.verify(
                    dpop,
                    method=method,
                    htu=self._config.public_base_url + path,
                    access_token=token,
                )
            except DPoPProofError as exc:
                extra = {"DPoP-Nonce": exc.nonce} if exc.nonce else {}
                status = 503 if exc.error == "server_busy" else 401
                raise self._fail(status, exc.error, exc.description, scheme, extra) from exc
            if proof.jkt != bound:
                raise self._fail(401, "invalid_token", "Invalid DPoP key binding", scheme)
        return Principal(
            claims["sub"], claims["tenant_id"], frozenset(claims["scope"].split()), claims["gid"]
        )


# ---------------------------------------------------------------------------
# HTTP surface
# ---------------------------------------------------------------------------


def _error_response(_: Request, exc: Exception) -> Response:
    if not isinstance(exc, OAuthError):
        raise exc
    body = {"error": exc.error, "error_description": exc.description}
    return JSONResponse(body, status_code=exc.status, headers={**_NO_STORE, **exc.headers})


def _not_found() -> JSONResponse:
    return JSONResponse({"error": "not_found"}, status_code=404)


def create_app(as_: AuthorizationServer, rs: ResourceServer, store: InvoiceStore) -> Starlette:
    """Wire `POST /token` and the invoice routes; the tenant always comes from the token."""

    async def token(request: Request) -> Response:
        if not request.headers.get("content-type", "").startswith(
            "application/x-www-form-urlencoded"
        ):
            raise OAuthError("invalid_request", "form-encoded body required")
        raw = await request.body()
        if len(raw) > 8192:
            raise OAuthError("invalid_request", "request body too large", 413)
        try:
            pairs = parse_qs(raw.decode("ascii"), keep_blank_values=False)
        except UnicodeDecodeError as exc:
            raise OAuthError("invalid_request", "body must be ASCII") from exc
        if any(len(v) > 1 for v in pairs.values()):  # RFC 6749 Section 3.2
            raise OAuthError("invalid_request", "repeated parameter")
        form = {k: v[0] for k, v in pairs.items()}
        result = as_.token(form, request.headers.getlist("dpop"))
        return JSONResponse(result, headers=_NO_STORE)

    def principal(request: Request, scope: str) -> Principal:
        who = rs.authenticate(
            authorization=request.headers.getlist("authorization"),
            dpop=request.headers.getlist("dpop"),
            method=request.method,
            path=request.url.path,
        )
        if scope not in who.scopes:
            challenge = f'DPoP error="insufficient_scope", scope="{scope}", algs="ES256"'
            raise OAuthError(
                "insufficient_scope", "scope required", 403, {"WWW-Authenticate": challenge}
            )
        return who

    def view(row: Invoice) -> dict[str, Any]:
        return {"id": row.invoice_id, "amount_cents": row.amount_cents}

    async def list_invoices(request: Request) -> Response:
        who = principal(request, "invoices:read")
        return JSONResponse({"items": [view(r) for r in store.list(who.tenant_id)]})

    async def create_invoice(request: Request) -> Response:
        who = principal(request, "invoices:write")
        payload: Any = await request.json()
        if not isinstance(payload, dict) or set(cast("dict[str, Any]", payload)) != {
            "amount_cents"
        }:
            raise OAuthError("invalid_request", "body must be exactly {amount_cents}")
        amount = cast("dict[str, Any]", payload)["amount_cents"]
        if isinstance(amount, bool) or not isinstance(amount, int) or amount < 0:
            raise OAuthError("invalid_request", "amount_cents must be a non-negative integer")
        return JSONResponse(view(store.create(who.tenant_id, amount)), status_code=201)

    async def get_invoice(request: Request) -> Response:
        who = principal(request, "invoices:read")
        path_tenant = request.path_params.get("tenant_id", who.tenant_id)
        row = store.get(who.tenant_id, request.path_params["invoice_id"])
        if path_tenant != who.tenant_id or row is None:
            return _not_found()  # identical for "other tenant" and "does not exist"
        return JSONResponse(view(row))

    routes = [
        Route("/token", token, methods=["POST"]),
        Route("/invoices", list_invoices, methods=["GET"]),
        Route("/invoices", create_invoice, methods=["POST"]),
        Route("/invoices/{invoice_id}", get_invoice, methods=["GET"]),
        Route("/tenants/{tenant_id}/invoices/{invoice_id}", get_invoice, methods=["GET"]),
    ]
    return Starlette(routes=routes, exception_handlers={OAuthError: _error_response})


@dataclass
class World:
    """Wired-up servers for tests and the note's worked example."""

    clock: Callable[[], float]
    as_: AuthorizationServer
    rs: ResourceServer
    store: InvoiceStore
    app: Starlette
    as_nonces: NonceIssuer | None = None
    rs_nonces: NonceIssuer | None = None
    clients: dict[str, Client] = field(default_factory=lambda: {})


def build_world(
    clock: Clock,
    *,
    accept_bearer: bool = False,
    rs_nonce: bool = False,
    as_nonce: bool = False,
    policy: DPoPPolicy | None = None,
) -> World:
    """Assemble one authorization server, one resource server, and one invoice store."""
    issuer, audience, base = (
        "https://as.example.com",
        "https://api.example.com",
        "https://api.example.com",
    )
    key = ec.generate_private_key(ec.SECP256R1())
    clients = [
        Client(
            "spa",
            frozenset({"https://app.example.com/cb"}),
            frozenset({"invoices:read", "invoices:write"}),
            True,
        ),
        Client(
            "legacy", frozenset({"https://old.example.com/cb"}), frozenset({"invoices:read"}), False
        ),
    ]
    as_nonces = NonceIssuer(secrets.token_bytes(32), clock) if as_nonce else None
    rs_nonces = NonceIssuer(secrets.token_bytes(32), clock) if rs_nonce else None
    config = ASConfig(issuer=issuer, audience=audience)
    server = AuthorizationServer(
        config, clock, key, clients, DPoPVerifier(clock, policy, as_nonces), as_nonces
    )
    rs_config = RSConfig(issuer, audience, config.kid, base, accept_bearer)
    resource = ResourceServer(
        rs_config,
        clock,
        key.public_key(),
        DPoPVerifier(clock, policy, rs_nonces),
        server.grant_active,
    )
    store = InvoiceStore()
    return World(
        clock,
        server,
        resource,
        store,
        create_app(server, resource, store),
        as_nonces,
        rs_nonces,
        {c.client_id: c for c in clients},
    )
