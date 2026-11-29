"""Evidence probes behind the production API security review checklist.

Each control in `CONTROLS` names the OWASP API Security Top 10 (2023) risks it
mitigates and the specification section that states the requirement.
The probes below are small, deterministic, network-free implementations of the
controls whose evidence can be computed in-process: a JWT access-token verifier
(RFC 8725, RFC 9068), an OAuth authorization server request validator, PKCE
store and refresh-token rotation (RFC 9700, RFC 7636, OAuth 2.1 draft-17), TLS
context and early-data audits (RFC 9846, RFC 8470), HSTS parsing (RFC 6797),
response-header hardening, and an OpenAPI deny-by-default audit.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import re
import secrets
import ssl
from dataclasses import dataclass
from types import MappingProxyType
from typing import TYPE_CHECKING, Any, Final, Literal
from urllib.parse import urlsplit

import jwt
from starlette.datastructures import MutableHeaders

if TYPE_CHECKING:
    from collections.abc import Collection, Iterable, Mapping, Sequence

    from starlette.types import ASGIApp, Message, Receive, Scope, Send

# ---------------------------------------------------------------------------
# Catalog: OWASP API Security Top 10 (2023) and the controls that map onto it
# ---------------------------------------------------------------------------

OWASP_API_TOP10_2023: Final[Mapping[str, str]] = MappingProxyType(
    {
        "API1:2023": "Broken Object Level Authorization",
        "API2:2023": "Broken Authentication",
        "API3:2023": "Broken Object Property Level Authorization",
        "API4:2023": "Unrestricted Resource Consumption",
        "API5:2023": "Broken Function Level Authorization",
        "API6:2023": "Unrestricted Access to Sensitive Business Flows",
        "API7:2023": "Server Side Request Forgery",
        "API8:2023": "Security Misconfiguration",
        "API9:2023": "Improper Inventory Management",
        "API10:2023": "Unsafe Consumption of APIs",
    }
)


@dataclass(frozen=True, slots=True)
class Control:
    """One reviewable requirement, its OWASP risks, and the section that states it."""

    control_id: str
    risks: tuple[str, ...]
    requirement: str
    source: str
    probe: str | None = None


def _c(
    control_id: str, risks: str, requirement: str, source: str, probe: str | None = None
) -> Control:
    return Control(control_id, tuple(risks.split()), requirement, source, probe)


CONTROLS: Final[tuple[Control, ...]] = (
    _c(
        "JWT-01",
        "API2:2023",
        "Verifier fixes the alg allow-list; the token header never selects it",
        "RFC 8725 Section 3.1",
        "verify_access_token",
    ),
    _c("JWT-02", "API2:2023", "Reject alg none", "RFC 9068 Section 4", "verify_access_token"),
    _c(
        "JWT-03",
        "API2:2023",
        "iss exactly equals the configured issuer",
        "RFC 9068 Section 4",
        "verify_access_token",
    ),
    _c(
        "JWT-04",
        "API2:2023 API1:2023",
        "aud contains this resource server",
        "RFC 8725 Section 3.9",
        "verify_access_token",
    ),
    _c(
        "JWT-05",
        "API2:2023",
        "exp is required and enforced; leeway is small",
        "RFC 9068 Section 4",
        "verify_access_token",
    ),
    _c(
        "JWT-06",
        "API2:2023",
        "typ is at+jwt so ID tokens cannot be replayed as access tokens",
        "RFC 8725 Section 3.11",
        "verify_access_token",
    ),
    _c(
        "JWT-07",
        "API2:2023 API7:2023",
        "Never dereference jku, x5u, jwk, or x5c from the token",
        "RFC 8725 Section 3.10",
        "verify_access_token",
    ),
    _c(
        "JWT-08",
        "API2:2023",
        "kid is validated and selects only from a pinned key set",
        "RFC 8725 Section 3.10",
        "verify_access_token",
    ),
    _c(
        "OAUTH-01",
        "API2:2023",
        "Redirect URIs match by exact string (loopback port excepted)",
        "RFC 9700 Section 2.1",
        "redirect_uri_matches",
    ),
    _c(
        "OAUTH-02",
        "API2:2023",
        "Authorization code flow requires PKCE with S256",
        "RFC 9700 Section 2.1.1",
        "validate_authorization_request",
    ),
    _c(
        "OAUTH-03",
        "API2:2023",
        "A code_verifier without a stored code_challenge is rejected",
        "RFC 9700 Section 4.8.2",
        "AuthorizationCodeStore",
    ),
    _c(
        "OAUTH-04",
        "API2:2023",
        "No implicit grant and no resource owner password grant",
        "RFC 9700 Section 2.1.2 and Section 2.4",
        "validate_authorization_request",
    ),
    _c(
        "OAUTH-05",
        "API2:2023",
        "Public-client refresh tokens rotate or are sender-constrained",
        "RFC 9700 Section 4.14.2",
        "RefreshTokenStore",
    ),
    _c(
        "OAUTH-06",
        "API2:2023",
        "Access tokens never travel in the URI query",
        "OAuth 2.1 draft-17 Section 5.1",
        "bearer_token_from_request",
    ),
    _c(
        "OAUTH-07",
        "API1:2023 API5:2023",
        "Access tokens are audience- and scope-restricted",
        "RFC 9700 Section 2.3",
    ),
    _c(
        "OAUTH-08",
        "API2:2023",
        "No open redirectors; credentials are redirected with 303, not 307",
        "RFC 9700 Section 4.12",
    ),
    _c(
        "OAUTH-09",
        "API2:2023",
        "Multi-issuer clients validate the iss response parameter",
        "RFC 9207 Section 2.4",
    ),
    _c(
        "TLS-01",
        "API8:2023",
        "TLS 1.3 is negotiable and TLS 1.0 and 1.1 are refused",
        "RFC 9846 Section 1.2",
        "audit_ssl_context",
    ),
    _c(
        "TLS-02",
        "API8:2023",
        "Every hop uses TLS, including internal ones",
        "OWASP API8:2023 How To Prevent",
    ),
    _c(
        "TLS-03",
        "API8:2023",
        "0-RTT early data is refused or answered 425 unless replay-safe",
        "RFC 8470 Section 5.2",
        "early_data_verdict",
    ),
    _c(
        "TLS-04",
        "API10:2023",
        "Outbound clients verify certificates and host names",
        "RFC 9525 Section 6",
        "audit_ssl_context",
    ),
    _c(
        "TLS-05",
        "API8:2023",
        "HSTS on HTTPS responses only, max-age of at least one year",
        "RFC 6797 Section 7.2",
        "audit_hsts",
    ),
    _c(
        "HDR-01",
        "API8:2023",
        "Sensitive responses carry Cache-Control no-store",
        "RFC 9111 Section 5.2.2.5",
        "audit_response_headers",
    ),
    _c(
        "HDR-02",
        "API8:2023",
        "X-Content-Type-Options nosniff with a correct Content-Type",
        "OWASP REST Security Cheat Sheet",
        "audit_response_headers",
    ),
    _c(
        "HDR-03",
        "API8:2023",
        "CSP frame-ancestors none",
        "OWASP REST Security Cheat Sheet",
        "audit_response_headers",
    ),
    _c(
        "HDR-04",
        "API8:2023",
        "No Server version or X-Powered-By disclosure",
        "OWASP HTTP Headers Cheat Sheet",
        "audit_response_headers",
    ),
    _c(
        "HDR-05",
        "API8:2023",
        "CORS: no wildcard with credentials; Vary Origin when reflecting",
        "OWASP HTTP Headers Cheat Sheet",
        "audit_response_headers",
    ),
    _c(
        "HDR-06",
        "API8:2023",
        "Hardening headers also appear on 4xx and 5xx responses",
        "OWASP API8:2023 How To Prevent",
        "SecurityHeadersMiddleware",
    ),
    _c(
        "SURF-01",
        "API5:2023 API2:2023",
        "Every operation declares security or is allow-listed public",
        "OWASP API5:2023 How To Prevent",
        "audit_openapi_security",
    ),
    _c(
        "SURF-02",
        "API9:2023",
        "Interactive docs and the schema are not exposed in production",
        "OWASP API9:2023 How To Prevent",
        "audit_docs_exposure",
    ),
    _c(
        "SURF-03",
        "API4:2023",
        "A maximum request body size is enforced before parsing",
        "OWASP API4:2023 How To Prevent",
    ),
    _c(
        "SURF-04",
        "API1:2023",
        "Object-level authorization on every identifier use",
        "OWASP API1:2023 How To Prevent",
    ),
    _c(
        "SURF-05",
        "API3:2023",
        "Response and request schemas are enforced per property",
        "OWASP API3:2023 How To Prevent",
    ),
    _c(
        "SURF-06",
        "API6:2023",
        "Sensitive business flows are rate- and pattern-limited",
        "OWASP API6:2023 How To Prevent",
    ),
    _c(
        "SURF-07",
        "API7:2023",
        "Outbound fetches use allow-lists and no redirects",
        "OWASP API7:2023 How To Prevent",
    ),
    _c(
        "SURF-08",
        "API10:2023",
        "Third-party responses are validated; timeouts and redirects bounded",
        "OWASP API10:2023 How To Prevent",
    ),
)

_CONTROL_BY_ID: Final[Mapping[str, Control]] = MappingProxyType({c.control_id: c for c in CONTROLS})


def coverage_gaps(controls: Iterable[Control] = CONTROLS) -> tuple[str, ...]:
    """Return OWASP 2023 risk ids that no control maps onto."""
    covered = {risk for control in controls for risk in control.risks}
    return tuple(risk for risk in OWASP_API_TOP10_2023 if risk not in covered)


@dataclass(frozen=True, slots=True)
class Finding:
    """The outcome of evaluating one control against evidence."""

    control_id: str
    ok: bool
    detail: str

    def __post_init__(self) -> None:
        if self.control_id not in _CONTROL_BY_ID:
            raise ValueError(f"unknown control id: {self.control_id}")


@dataclass(frozen=True, slots=True)
class Report:
    """A set of findings, grouped by the OWASP risk the failing controls map to."""

    findings: tuple[Finding, ...]

    def failed(self) -> tuple[Finding, ...]:
        return tuple(f for f in self.findings if not f.ok)

    def by_risk(self) -> dict[str, tuple[str, ...]]:
        grouped: dict[str, list[str]] = {}
        for finding in self.failed():
            for risk in _CONTROL_BY_ID[finding.control_id].risks:
                grouped.setdefault(risk, []).append(finding.control_id)
        return {risk: tuple(ids) for risk, ids in sorted(grouped.items())}

    def exit_code(self) -> int:
        return 1 if self.failed() else 0


# ---------------------------------------------------------------------------
# JWT access-token verification (RFC 8725, RFC 9068)
# ---------------------------------------------------------------------------

REQUIRED_ACCESS_TOKEN_CLAIMS: Final[tuple[str, ...]] = (
    "iss",
    "exp",
    "aud",
    "sub",
    "client_id",
    "iat",
    "jti",
)
ACCESS_TOKEN_TYP_VALUES: Final[frozenset[str]] = frozenset({"at+jwt", "application/at+jwt"})
FORBIDDEN_KEY_HEADERS: Final[tuple[str, ...]] = ("jku", "jwk", "x5u", "x5c")
MAX_LEEWAY_SECONDS: Final[int] = 300
_KID_RE: Final = re.compile(r"[A-Za-z0-9._-]{1,64}")


class TokenRejected(Exception):
    """The access token failed validation; map to `invalid_token` (RFC 6750 Section 3.1)."""

    error: Final = "invalid_token"

    def __init__(self, reason: str) -> None:
        super().__init__(reason)
        self.reason = reason


@dataclass(frozen=True, slots=True)
class VerificationKey:
    """A public key bound to exactly one algorithm (RFC 8725 Section 3.1)."""

    algorithm: str
    key: Any


@dataclass(frozen=True, slots=True)
class AccessTokenPolicy:
    issuer: str
    audience: str
    algorithms: tuple[str, ...] = ("ES256",)
    leeway_seconds: int = 0

    def __post_init__(self) -> None:
        if not self.algorithms or "none" in {a.lower() for a in self.algorithms}:
            raise ValueError("algorithms must be a non-empty allow-list without none")
        if not 0 <= self.leeway_seconds <= MAX_LEEWAY_SECONDS:
            raise ValueError(f"leeway_seconds must be within 0..{MAX_LEEWAY_SECONDS}")


def verify_access_token(
    token: str, keys: Mapping[str, VerificationKey], policy: AccessTokenPolicy
) -> dict[str, Any]:
    """Validate a JWT access token the way a resource server must (RFC 9068 Section 4)."""
    try:
        header = jwt.get_unverified_header(token)
    except jwt.PyJWTError as exc:
        raise TokenRejected("malformed") from exc
    if header.get("typ") not in ACCESS_TOKEN_TYP_VALUES:
        raise TokenRejected("typ")
    alg = header.get("alg")
    if alg not in policy.algorithms:
        raise TokenRejected("alg")
    for name in FORBIDDEN_KEY_HEADERS:
        if name in header:
            raise TokenRejected(f"header:{name}")
    kid = header.get("kid")
    if not isinstance(kid, str) or _KID_RE.fullmatch(kid) is None:
        raise TokenRejected("kid")
    entry = keys.get(kid)
    if entry is None or entry.algorithm != alg:
        raise TokenRejected("kid")
    try:
        claims: dict[str, Any] = jwt.decode(
            token,
            entry.key,
            algorithms=[entry.algorithm],
            audience=policy.audience,
            issuer=policy.issuer,
            leeway=policy.leeway_seconds,
            options={"require": list(REQUIRED_ACCESS_TOKEN_CLAIMS)},
        )
    except jwt.PyJWTError as exc:
        raise TokenRejected(type(exc).__name__) from exc
    return claims


# ---------------------------------------------------------------------------
# OAuth authorization server checks (RFC 9700, RFC 7636, RFC 8252, OAuth 2.1)
# ---------------------------------------------------------------------------

_VERIFIER_RE: Final = re.compile(r"[A-Za-z0-9._~-]{43,128}")


class OAuthError(Exception):
    """A protocol error carrying the RFC 6749 `error` code."""

    def __init__(self, error: str, description: str) -> None:
        super().__init__(f"{error}: {description}")
        self.error = error
        self.description = description


@dataclass(frozen=True, slots=True)
class RegisteredClient:
    client_id: str
    redirect_uris: frozenset[str]
    public: bool = True


def _is_loopback(uri: str) -> bool:
    parts = urlsplit(uri)
    return parts.scheme == "http" and parts.hostname in {"127.0.0.1", "::1"}


def redirect_uri_matches(registered: Iterable[str], presented: str) -> bool:
    """Exact string match; only loopback IP literals may vary the port (RFC 8252 Section 7.3)."""
    if "#" in presented:
        return False
    registered = tuple(registered)
    if presented in registered:
        return True
    if not _is_loopback(presented):
        return False
    probe = urlsplit(presented)
    for candidate in registered:
        if not _is_loopback(candidate):
            continue
        known = urlsplit(candidate)
        if (known.hostname, known.path, known.query) == (probe.hostname, probe.path, probe.query):
            return True
    return False


def s256_challenge(code_verifier: str) -> str:
    """BASE64URL-ENCODE(SHA256(ASCII(code_verifier))) (RFC 7636 Section 4.2)."""
    digest = hashlib.sha256(code_verifier.encode("ascii")).digest()
    return base64.urlsafe_b64encode(digest).rstrip(b"=").decode("ascii")


def validate_authorization_request(client: RegisteredClient, params: Mapping[str, str]) -> str:
    """Return the validated redirect URI or raise `OAuthError`."""
    redirect_uri = params.get("redirect_uri", "")
    if not redirect_uri and len(client.redirect_uris) == 1:
        redirect_uri = next(iter(client.redirect_uris))
    if not redirect_uri_matches(client.redirect_uris, redirect_uri):
        raise OAuthError("invalid_request", "redirect_uri does not exactly match a registration")
    if params.get("response_type") != "code":
        raise OAuthError("unsupported_response_type", "only response_type=code is accepted")
    if params.get("code_challenge_method") != "S256" or not params.get("code_challenge"):
        raise OAuthError("invalid_request", "PKCE with code_challenge_method=S256 is required")
    return redirect_uri


def bearer_token_from_request(headers: Mapping[str, str], query: Mapping[str, str]) -> str | None:
    """Read a bearer token from `Authorization` only; ignore `access_token` in the query."""
    del query  # OAuth 2.1 draft-17 Section 5.1: resource servers MUST ignore it
    value = next((v for k, v in headers.items() if k.lower() == "authorization"), "")
    scheme, _, token = value.partition(" ")
    if scheme.lower() != "bearer" or not token.strip():
        return None
    return token.strip()


@dataclass(slots=True)
class _CodeRecord:
    client_id: str
    redirect_uri: str
    code_challenge: str | None


class AuthorizationCodeStore:
    """Single-use authorization codes bound to client, redirect URI, and PKCE challenge."""

    def __init__(self) -> None:
        self._codes: dict[str, _CodeRecord] = {}

    def issue(self, client_id: str, redirect_uri: str, code_challenge: str | None) -> str:
        code = secrets.token_urlsafe(32)
        self._codes[code] = _CodeRecord(client_id, redirect_uri, code_challenge)
        return code

    def redeem(
        self, code: str, client_id: str, redirect_uri: str, code_verifier: str | None
    ) -> None:
        record = self._codes.pop(code, None)  # burned on the first attempt, pass or fail
        if record is None:
            raise OAuthError("invalid_grant", "unknown or already used authorization code")
        if record.client_id != client_id or record.redirect_uri != redirect_uri:
            raise OAuthError("invalid_grant", "code is bound to another client or redirect_uri")
        if record.code_challenge is None:
            if code_verifier is not None:
                raise OAuthError("invalid_grant", "code_verifier sent but no code_challenge stored")
            return
        if code_verifier is None or _VERIFIER_RE.fullmatch(code_verifier) is None:
            raise OAuthError("invalid_grant", "missing or malformed code_verifier")
        if not hmac.compare_digest(s256_challenge(code_verifier), record.code_challenge):
            raise OAuthError("invalid_grant", "code_verifier does not match code_challenge")


@dataclass(slots=True)
class _RefreshRecord:
    family: str
    client_id: str
    used: bool = False


class RefreshTokenStore:
    """Refresh token rotation with reuse detection (RFC 9700 Section 4.14.2)."""

    def __init__(self) -> None:
        self._tokens: dict[str, _RefreshRecord] = {}
        self._revoked_families: set[str] = set()

    def issue(self, client_id: str) -> str:
        return self._mint(secrets.token_urlsafe(8), client_id)

    def _mint(self, family: str, client_id: str) -> str:
        token = secrets.token_urlsafe(32)
        self._tokens[token] = _RefreshRecord(family, client_id)
        return token

    def rotate(self, token: str, client_id: str) -> str:
        record = self._tokens.get(token)
        if record is None or record.client_id != client_id:
            raise OAuthError("invalid_grant", "unknown refresh token")
        if record.family in self._revoked_families:
            raise OAuthError("invalid_grant", "refresh token family revoked")
        if record.used:
            self._revoked_families.add(record.family)
            raise OAuthError("invalid_grant", "refresh token reuse detected; family revoked")
        record.used = True
        return self._mint(record.family, client_id)


# ---------------------------------------------------------------------------
# TLS (RFC 9846, RFC 8470, RFC 6797)
# ---------------------------------------------------------------------------

HSTS_MIN_MAX_AGE: Final[int] = 31_536_000  # hstspreload.org minimum (as of 2026-11)
HSTS_RECOMMENDED: Final[str] = "max-age=63072000; includeSubDomains"


def audit_ssl_context(ctx: ssl.SSLContext, *, role: Literal["server", "client"]) -> list[Finding]:
    """Check protocol floor, and for clients certificate and host name verification."""
    floor = ctx.minimum_version
    ceiling = ctx.maximum_version
    findings = [
        Finding(
            "TLS-01",
            floor >= ssl.TLSVersion.TLSv1_2
            and ceiling in (ssl.TLSVersion.MAXIMUM_SUPPORTED, ssl.TLSVersion.TLSv1_3),
            f"minimum_version={floor.name} maximum_version={ceiling.name}",
        )
    ]
    if role == "client":
        verified = ctx.verify_mode == ssl.CERT_REQUIRED and ctx.check_hostname
        findings.append(
            Finding(
                "TLS-04",
                verified,
                f"verify_mode={ctx.verify_mode.name} check_hostname={ctx.check_hostname}",
            )
        )
    return findings


SAFE_EARLY_DATA_METHODS: Final[frozenset[str]] = frozenset({"GET", "HEAD", "OPTIONS"})


def early_data_verdict(
    method: str,
    raw_headers: Sequence[tuple[str, str]],
    *,
    route_allows_early_data: bool = False,
) -> int | None:
    """Return 425 when a request relayed from 0-RTT must be retried, else None.

    Any `Early-Data` field line counts, whatever its value (RFC 8470 Section 5.1), and
    a route must opt in explicitly (RFC 8470 Section 3).
    """
    early = any(name.lower() == "early-data" for name, _ in raw_headers)
    if not early:
        return None
    if route_allows_early_data and method.upper() in SAFE_EARLY_DATA_METHODS:
        return None
    return 425


@dataclass(frozen=True, slots=True)
class HstsPolicy:
    max_age: int
    include_subdomains: bool
    preload: bool


def parse_hsts(value: str) -> HstsPolicy | None:
    """Parse `Strict-Transport-Security`; None means a user agent must ignore it.

    Follows RFC 6797 Section 6.1: names are case-insensitive, a repeated directive
    invalidates the field, `max-age` is required, unknown directives are skipped.
    """
    seen: dict[str, str | None] = {}
    for raw in value.split(";"):
        directive = raw.strip()
        if not directive:
            continue
        name, eq, arg = directive.partition("=")
        key = name.strip().lower()
        if key in seen:
            return None
        arg = arg.strip()
        if len(arg) >= 2 and arg[0] == arg[-1] == '"':
            arg = arg[1:-1]
        seen[key] = arg if eq else None
    max_age = seen.get("max-age")
    if max_age is None or not max_age.isascii() or not max_age.isdigit():
        return None
    return HstsPolicy(int(max_age), "includesubdomains" in seen, "preload" in seen)


def audit_hsts(value: str | None, *, https: bool) -> Finding:
    if not https:
        return Finding("TLS-05", value is None, "HSTS must not be sent over plain HTTP")
    if value is None:
        return Finding("TLS-05", False, "Strict-Transport-Security missing on HTTPS response")
    policy = parse_hsts(value)
    if policy is None:
        return Finding("TLS-05", False, "malformed header; user agents ignore it")
    ok = policy.max_age >= HSTS_MIN_MAX_AGE
    return Finding("TLS-05", ok, f"max-age={policy.max_age}")


# ---------------------------------------------------------------------------
# Response header hardening
# ---------------------------------------------------------------------------

BASELINE_API_HEADERS: Final[tuple[tuple[str, str], ...]] = (
    ("cache-control", "no-store"),
    ("x-content-type-options", "nosniff"),
    ("content-security-policy", "default-src 'none'; frame-ancestors 'none'"),
    ("x-frame-options", "DENY"),
    ("referrer-policy", "no-referrer"),
)
DISCLOSURE_HEADERS: Final[tuple[str, ...]] = ("server", "x-powered-by")


def _tokens(value: str) -> set[str]:
    return {t.strip().lower() for t in value.split(",") if t.strip()}


def audit_response_headers(
    headers: Mapping[str, str], *, https: bool, sensitive: bool = True
) -> list[Finding]:
    """Evaluate a response header map against the hardening controls."""
    h = {k.lower(): v for k, v in headers.items()}
    findings: list[Finding] = []
    if sensitive:
        ok = "no-store" in _tokens(h.get("cache-control", ""))
        findings.append(Finding("HDR-01", ok, f"cache-control={h.get('cache-control')!r}"))
    nosniff = h.get("x-content-type-options", "").strip().lower() == "nosniff"
    findings.append(Finding("HDR-02", nosniff and "content-type" in h, "nosniff and Content-Type"))
    csp = {d.strip().lower() for d in h.get("content-security-policy", "").split(";")}
    findings.append(Finding("HDR-03", "frame-ancestors 'none'" in csp, f"csp={sorted(csp)}"))
    server = h.get("server", "")
    leak = "x-powered-by" in h or any(ch.isdigit() for ch in server)
    findings.append(Finding("HDR-04", not leak, f"server={server!r}"))
    findings.append(_audit_cors(h))
    findings.append(audit_hsts(h.get("strict-transport-security"), https=https))
    return findings


def _audit_cors(h: Mapping[str, str]) -> Finding:
    origin = h.get("access-control-allow-origin")
    if origin is None:
        return Finding("HDR-05", True, "no CORS headers")
    creds = h.get("access-control-allow-credentials", "").lower() == "true"
    if origin == "*" and creds:
        return Finding("HDR-05", False, "wildcard origin with credentials")
    if origin != "*" and "origin" not in _tokens(h.get("vary", "")):
        return Finding("HDR-05", False, "specific origin without Vary: Origin")
    return Finding("HDR-05", True, f"origin={origin}")


class SecurityHeadersMiddleware:
    """Pure ASGI wrapper that stamps hardening headers on every HTTP response start.

    Wrap the outermost ASGI callable: Starlette's `ServerErrorMiddleware` and, when
    `max_body_size` is set, `RequestBodyLimitMiddleware` sit outside `user_middleware`
    and answer 500 and 413 without passing through it.
    """

    def __init__(
        self,
        app: ASGIApp,
        *,
        hsts: str | None = HSTS_RECOMMENDED,
        extra: Sequence[tuple[str, str]] = (),
    ) -> None:
        self.app = app
        self.hsts = hsts
        self.extra = tuple(extra)

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        https = scope.get("scheme") == "https"

        async def send_hardened(message: Message) -> None:
            if message["type"] == "http.response.start":
                headers = MutableHeaders(raw=message.setdefault("headers", []))
                for name in DISCLOSURE_HEADERS:
                    if name in headers:
                        del headers[name]
                for name, value in (*BASELINE_API_HEADERS, *self.extra):
                    headers.setdefault(name, value)
                if https and self.hsts is not None:
                    headers.setdefault("strict-transport-security", self.hsts)
            await send(message)

        await self.app(scope, receive, send_hardened)


# ---------------------------------------------------------------------------
# Surface audits: OpenAPI deny-by-default and docs exposure
# ---------------------------------------------------------------------------

_HTTP_METHODS: Final = ("get", "put", "post", "delete", "options", "head", "patch", "trace")


def _requires_auth(security: Any) -> bool:
    """True when every alternative demands a scheme; `{}` makes security optional."""
    if not isinstance(security, list) or not security:
        return False
    return all(isinstance(req, dict) and len(req) > 0 for req in security)  # pyright: ignore[reportUnknownArgumentType, reportUnknownVariableType]


def audit_openapi_security(
    spec: Mapping[str, Any], *, public: Collection[tuple[str, str]] = ()
) -> list[Finding]:
    """One SURF-01 finding per operation that is neither secured nor allow-listed public."""
    findings: list[Finding] = []
    global_security = spec.get("security")
    for path, item in sorted(spec.get("paths", {}).items()):
        for method in _HTTP_METHODS:
            operation = item.get(method)
            if operation is None:
                continue
            security = operation.get("security", global_security)
            label = f"{method.upper()} {path}"
            if _requires_auth(security):
                findings.append(Finding("SURF-01", True, label))
            elif (method.upper(), path) in public:
                findings.append(Finding("SURF-01", True, f"{label} (allow-listed public)"))
            else:
                findings.append(Finding("SURF-01", False, f"{label} declares no required security"))
    return findings


def audit_docs_exposure(
    *, docs_url: str | None, redoc_url: str | None, openapi_url: str | None
) -> Finding:
    exposed = [u for u in (docs_url, redoc_url, openapi_url) if u]
    return Finding("SURF-02", not exposed, f"exposed={exposed}")
