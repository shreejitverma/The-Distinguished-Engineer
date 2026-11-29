"""Outbound Webhook Delivery Engine: Standard Webhooks, Retries, SSRF, Circuit Breaking.

Implements the Standard Webhooks specification (webhook-id, webhook-timestamp, webhook-signature),
Ed25519 asymmetric signatures (v2a), zero-downtime dual-secret rotation, challenge-response
endpoint verification (WEV), SSRF defense-in-depth, and dead-endpoint circuit breaking.
"""

from __future__ import annotations

import base64
import email.utils
import enum
import hashlib
import hmac
import ipaddress
import random
import secrets
import time
from typing import TYPE_CHECKING, Final
from urllib.parse import urlparse

from cryptography.hazmat.primitives.asymmetric import ed25519

if TYPE_CHECKING:
    from collections.abc import Mapping, Sequence

# Standard Webhooks header constants
HEADER_WEBHOOK_ID: Final[str] = "webhook-id"
HEADER_WEBHOOK_TIMESTAMP: Final[str] = "webhook-timestamp"
HEADER_WEBHOOK_SIGNATURE: Final[str] = "webhook-signature"
HEADER_WEBHOOK_CHALLENGE: Final[str] = "webhook-challenge"
HEADER_WEBHOOK_CHALLENGE_RESPONSE: Final[str] = "webhook-challenge-response"

# Secret prefixes
PREFIX_SYMMETRIC_SECRET: Final[str] = "whsec_"  # noqa: S105
PREFIX_ASYMMETRIC_SECRET: Final[str] = "whsk_"  # noqa: S105
PREFIX_ASYMMETRIC_PUBLIC: Final[str] = "whpk_"

# Signature version identifiers
SIG_VERSION_SYMMETRIC: Final[str] = "v1"
SIG_VERSION_ASYMMETRIC: Final[str] = "v2a"

# Webhook Endpoint Verification key domain separation constant
WEV_DOMAIN: Final[bytes] = b"wev-v1"

# Blocked IP ranges for SSRF defense (RFC 1918, RFC 3927, RFC 6890, RFC 4291)
BLOCKED_IP_NETWORKS: Final[tuple[ipaddress.IPv4Network | ipaddress.IPv6Network, ...]] = (
    ipaddress.ip_network("0.0.0.0/8"),  # This host on this network (RFC 1122 Section 3.2.1.3)
    ipaddress.ip_network("10.0.0.0/8"),  # Private-use (RFC 1918)
    ipaddress.ip_network("100.64.0.0/10"),  # Shared address space / CGNAT (RFC 6598)
    ipaddress.ip_network("127.0.0.0/8"),  # Loopback (RFC 1122)
    ipaddress.ip_network("169.254.0.0/16"),  # Link-local / Cloud metadata (RFC 3927)
    ipaddress.ip_network("172.16.0.0/12"),  # Private-use (RFC 1918)
    ipaddress.ip_network("192.0.0.0/24"),  # IETF protocol assignments (RFC 6890)
    ipaddress.ip_network("192.0.2.0/24"),  # Documentation TEST-NET-1 (RFC 5737)
    ipaddress.ip_network("192.168.0.0/16"),  # Private-use (RFC 1918)
    ipaddress.ip_network("198.18.0.0/15"),  # Benchmarking (RFC 2544)
    ipaddress.ip_network("198.51.100.0/24"),  # Documentation TEST-NET-2 (RFC 5737)
    ipaddress.ip_network("203.0.113.0/24"),  # Documentation TEST-NET-3 (RFC 5737)
    ipaddress.ip_network("224.0.0.0/4"),  # Multicast (RFC 5771)
    ipaddress.ip_network("240.0.0.0/4"),  # Reserved (RFC 1112)
    ipaddress.ip_network("255.255.255.255/32"),  # Limited broadcast (RFC 919)
    ipaddress.ip_network("::/128"),  # Unspecified (RFC 4291)
    ipaddress.ip_network("::1/128"),  # Loopback (RFC 4291)
    ipaddress.ip_network("::/96"),  # Deprecated IPv4-compatible IPv6 (RFC 4291 Section 2.5.5.1)
    ipaddress.ip_network("::ffff:0:0/96"),  # IPv4-mapped IPv6 (RFC 4291)
    ipaddress.ip_network("64:ff9b:1::/48"),  # Local-use NAT64 (RFC 8215)
    ipaddress.ip_network("100::/64"),  # Discard prefix (RFC 6666)
    ipaddress.ip_network("2001::/32"),  # Teredo (RFC 4380), embeds an obfuscated IPv4 address
    ipaddress.ip_network("2001:db8::/32"),  # Documentation (RFC 3849)
    ipaddress.ip_network("fc00::/7"),  # Unique local address ULA (RFC 4193)
    ipaddress.ip_network("fe80::/10"),  # Link-local unicast (RFC 4291)
    ipaddress.ip_network("ff00::/8"),  # Multicast (RFC 4291)
)

# IPv6 prefixes that embed a routable IPv4 address; the embedded address is checked as IPv4.
NAT64_WELL_KNOWN_PREFIX: Final[ipaddress.IPv6Network] = ipaddress.IPv6Network(
    "64:ff9b::/96"
)  # RFC 6052
SIX_TO_FOUR_PREFIX: Final[ipaddress.IPv6Network] = ipaddress.IPv6Network("2002::/16")  # RFC 3056

# Upper clamp for a parsed Retry-After delay (a design choice, not a standard value).
MAX_RETRY_AFTER_SECONDS: Final[float] = 86_400.0


class CircuitState(enum.StrEnum):
    """Operational states of an endpoint circuit breaker."""

    HEALTHY = "healthy"
    DEGRADED = "degraded"
    PAUSED = "paused"
    DISABLED = "disabled"


class DeliveryStatus(enum.StrEnum):
    """Terminal or pending status of a webhook delivery attempt."""

    SUCCESS = "success"
    RETRY_SCHEDULED = "retry_scheduled"
    CIRCUIT_BROKEN = "circuit_broken"
    TERMINAL_FAILURE = "terminal_failure"


class SymmetricSecret:
    """Standard Webhooks symmetric key representation."""

    __slots__ = ("raw_bytes",)

    def __init__(self, raw_bytes: bytes) -> None:
        self.raw_bytes = raw_bytes

    @classmethod
    def from_string(cls, secret_str: str) -> SymmetricSecret:
        """Parse a whsec_ prefixed base64 secret string."""
        if not secret_str.startswith(PREFIX_SYMMETRIC_SECRET):
            msg = f"Symmetric secret must start with '{PREFIX_SYMMETRIC_SECRET}'"
            raise ValueError(msg)
        b64_part = secret_str.removeprefix(PREFIX_SYMMETRIC_SECRET)
        raw = base64.b64decode(b64_part)
        if len(raw) < 24 or len(raw) > 64:
            msg = f"Secret length must be between 24 and 64 bytes, got {len(raw)}"
            raise ValueError(msg)
        return cls(raw_bytes=raw)

    def to_string(self) -> str:
        """Encode raw secret bytes to whsec_ formatted string."""
        return f"{PREFIX_SYMMETRIC_SECRET}{base64.b64encode(self.raw_bytes).decode('ascii')}"


class AsymmetricKeyPair:
    """Standard Webhooks Ed25519 key pair for v2a signatures."""

    __slots__ = ("private_key", "public_key")

    def __init__(
        self,
        private_key: ed25519.Ed25519PrivateKey,
        public_key: ed25519.Ed25519PublicKey,
    ) -> None:
        self.private_key = private_key
        self.public_key = public_key

    @classmethod
    def generate(cls) -> AsymmetricKeyPair:
        """Generate a fresh Ed25519 key pair."""
        priv = ed25519.Ed25519PrivateKey.generate()
        return cls(private_key=priv, public_key=priv.public_key())

    @classmethod
    def from_private_string(cls, priv_str: str) -> AsymmetricKeyPair:
        """Parse whsk_ prefixed base64 private key string."""
        if not priv_str.startswith(PREFIX_ASYMMETRIC_SECRET):
            msg = f"Private key must start with '{PREFIX_ASYMMETRIC_SECRET}'"
            raise ValueError(msg)
        raw = base64.b64decode(priv_str.removeprefix(PREFIX_ASYMMETRIC_SECRET))
        priv = ed25519.Ed25519PrivateKey.from_private_bytes(raw)
        return cls(private_key=priv, public_key=priv.public_key())

    def public_key_string(self) -> str:
        """Export public key as whpk_ prefixed base64 string."""
        raw = self.public_key.public_bytes_raw()
        return f"{PREFIX_ASYMMETRIC_PUBLIC}{base64.b64encode(raw).decode('ascii')}"

    def private_key_string(self) -> str:
        """Export private key as whsk_ prefixed base64 string."""
        raw = self.private_key.private_bytes_raw()
        return f"{PREFIX_ASYMMETRIC_SECRET}{base64.b64encode(raw).decode('ascii')}"


def sign_symmetric(
    secret: bytes,
    msg_id: str,
    timestamp: int,
    payload: bytes | str,
) -> str:
    """Compute Standard Webhooks v1 symmetric signature (HMAC-SHA256).

    Signs msg_id.timestamp.payload.
    """
    if "." in msg_id:
        msg = "Webhook ID must not contain '.' characters"
        raise ValueError(msg)
    payload_bytes = payload.encode() if isinstance(payload, str) else payload
    to_sign = f"{msg_id}.{timestamp}.".encode() + payload_bytes
    digest = hmac.new(secret, to_sign, hashlib.sha256).digest()
    sig_b64 = base64.b64encode(digest).decode("ascii")
    return f"{SIG_VERSION_SYMMETRIC},{sig_b64}"


def sign_asymmetric(
    private_key: ed25519.Ed25519PrivateKey,
    endpoint_id: str,
    msg_id: str,
    timestamp: int,
    payload: bytes | str,
) -> str:
    """Compute Standard Webhooks v2a asymmetric signature (Ed25519 over SHA-256).

    Signs SHA-256(endpoint_id.msg_id.timestamp.payload).
    """
    if "." in endpoint_id or "." in msg_id:
        msg = "Endpoint ID and Webhook ID must not contain '.' characters"
        raise ValueError(msg)
    payload_bytes = payload.encode() if isinstance(payload, str) else payload
    to_sign = f"{endpoint_id}.{msg_id}.{timestamp}.".encode() + payload_bytes
    sha_digest = hashlib.sha256(to_sign).digest()
    sig_bytes = private_key.sign(sha_digest)
    sig_b64 = base64.b64encode(sig_bytes).decode("ascii")
    return f"{SIG_VERSION_ASYMMETRIC},{sig_b64}"


def build_webhook_headers(
    msg_id: str,
    timestamp: int,
    payload: bytes | str,
    symmetric_secrets: Sequence[bytes],
    asymmetric_signer: tuple[ed25519.Ed25519PrivateKey, str] | None = None,
) -> dict[str, str]:
    """Build all outbound Standard Webhooks headers supporting dual secret rotation.

    Emits webhook-id, webhook-timestamp, and space-delimited webhook-signature.
    """
    signatures: list[str] = [
        sign_symmetric(secret, msg_id, timestamp, payload) for secret in symmetric_secrets
    ]
    if asymmetric_signer is not None:
        priv_key, ep_id = asymmetric_signer
        signatures.append(sign_asymmetric(priv_key, ep_id, msg_id, timestamp, payload))

    return {
        HEADER_WEBHOOK_ID: msg_id,
        HEADER_WEBHOOK_TIMESTAMP: str(timestamp),
        HEADER_WEBHOOK_SIGNATURE: " ".join(signatures),
        "content-type": "application/json",
    }


def verify_symmetric_signature(
    headers: Mapping[str, str],
    payload: bytes | str,
    secret: bytes,
    tolerance_seconds: int = 300,
    current_timestamp: int | None = None,
) -> bool:
    """Verify inbound Standard Webhooks headers against a symmetric secret."""
    norm_headers = {k.lower(): v for k, v in headers.items()}
    msg_id = norm_headers.get(HEADER_WEBHOOK_ID)
    raw_ts = norm_headers.get(HEADER_WEBHOOK_TIMESTAMP)
    raw_sig = norm_headers.get(HEADER_WEBHOOK_SIGNATURE)

    if not msg_id or not raw_ts or not raw_sig:
        return False

    try:
        ts = int(raw_ts)
    except ValueError:
        return False

    now = int(time.time()) if current_timestamp is None else current_timestamp
    if abs(now - ts) > tolerance_seconds:
        return False

    expected_sig = sign_symmetric(secret, msg_id, ts, payload)
    candidate_sigs = raw_sig.split(" ")
    return any(hmac.compare_digest(candidate, expected_sig) for candidate in candidate_sigs)


def generate_wev_challenge() -> str:
    """Generate a 32-byte cryptographically secure random base64 challenge."""
    return base64.b64encode(secrets.token_bytes(32)).decode("ascii")


def compute_wev_response(
    challenge: str,
    secret_or_pubkey: bytes,
    is_asymmetric: bool = False,
    endpoint_id: str = "",
) -> str:
    """Compute Webhook Endpoint Verification (WEV) challenge-response header."""
    if is_asymmetric:
        endpoint_key = secret_or_pubkey + b"." + endpoint_id.encode()
        prefix = SIG_VERSION_ASYMMETRIC
    else:
        endpoint_key = secret_or_pubkey
        prefix = SIG_VERSION_SYMMETRIC

    verification_key = hmac.new(endpoint_key, WEV_DOMAIN, hashlib.sha256).digest()
    resp_sig = hmac.new(verification_key, challenge.encode(), hashlib.sha256).digest()
    return f"{prefix},{base64.b64encode(resp_sig).decode('ascii')}"


def verify_wev_response(
    challenge: str,
    response_header: str,
    active_keys: Sequence[bytes],
    is_asymmetric: bool = False,
    endpoint_id: str = "",
) -> bool:
    """Verify Webhook Endpoint Verification (WEV) response against active keys."""
    for key in active_keys:
        expected = compute_wev_response(
            challenge,
            key,
            is_asymmetric=is_asymmetric,
            endpoint_id=endpoint_id,
        )
        if hmac.compare_digest(response_header.strip(), expected):
            return True
    return False


class SSRFGuard:
    """Validates destination URLs and resolved IPs against non-routable CIDR blocks."""

    def __init__(self, allow_insecure_http: bool = False) -> None:
        self.allow_insecure_http = allow_insecure_http

    def validate_url(self, target_url: str) -> tuple[str, str, int]:
        """Validate URL scheme and format, returning (scheme, hostname, port)."""
        parsed = urlparse(target_url)
        if not self.allow_insecure_http and parsed.scheme != "https":
            msg = f"URL scheme must be 'https', got '{parsed.scheme}'"
            raise ValueError(msg)
        if self.allow_insecure_http and parsed.scheme not in ("http", "https"):
            msg = f"Invalid URL scheme '{parsed.scheme}'"
            raise ValueError(msg)
        if not parsed.hostname:
            msg = "URL missing valid hostname"
            raise ValueError(msg)

        hostname = parsed.hostname.lower()
        if hostname in ("localhost", "metadata.google.internal") or hostname.endswith(
            (".local", ".internal"),
        ):
            msg = f"Forbidden internal hostname: {hostname}"
            raise ValueError(msg)

        port = parsed.port or (443 if parsed.scheme == "https" else 80)
        return parsed.scheme, hostname, port

    def validate_ip(self, ip_str: str) -> ipaddress.IPv4Address | ipaddress.IPv6Address:
        """Validate an IP address against RFC 1918/3927/6890/4291 denylists.

        IPv4-mapped, NAT64 well-known-prefix, and 6to4 IPv6 addresses are unwrapped and the
        embedded IPv4 address is checked as well.
        """
        addr = ipaddress.ip_address(ip_str)
        embedded = self._embedded_ipv4(addr)
        for candidate in (addr, embedded):
            if candidate is None:
                continue
            for net in BLOCKED_IP_NETWORKS:
                if candidate in net:
                    msg = f"SSRF blocked: address {candidate} belongs to restricted network {net}"
                    raise ValueError(msg)
        return embedded if embedded is not None else addr

    @staticmethod
    def _embedded_ipv4(
        addr: ipaddress.IPv4Address | ipaddress.IPv6Address,
    ) -> ipaddress.IPv4Address | None:
        """Return the IPv4 address embedded in a mapped, NAT64, or 6to4 IPv6 address."""
        if not isinstance(addr, ipaddress.IPv6Address):
            return None
        if addr.ipv4_mapped is not None:
            return addr.ipv4_mapped
        if addr in NAT64_WELL_KNOWN_PREFIX:
            return ipaddress.IPv4Address(addr.packed[12:])
        if addr in SIX_TO_FOUR_PREFIX:
            return ipaddress.IPv4Address(addr.packed[2:6])
        return None


class EndpointCircuitBreaker:
    """Circuit breaker and health tracking for a single subscriber webhook endpoint."""

    __slots__ = (
        "consecutive_failures",
        "endpoint_id",
        "last_failure_reason",
        "paused_at",
        "rate_limited_until",
        "state",
        "trip_threshold",
    )

    def __init__(self, endpoint_id: str, trip_threshold: int = 5) -> None:
        self.endpoint_id = endpoint_id
        self.trip_threshold = trip_threshold
        self.consecutive_failures = 0
        self.state = CircuitState.HEALTHY
        self.rate_limited_until = 0.0
        self.paused_at: float | None = None
        self.last_failure_reason = ""

    def record_success(self) -> None:
        """Record successful delivery, resetting failure counters."""
        self.consecutive_failures = 0
        if self.state in (CircuitState.DEGRADED, CircuitState.HEALTHY):
            self.state = CircuitState.HEALTHY
        self.last_failure_reason = ""

    def record_failure(self, status_code: int | None, reason: str, now: float) -> None:
        """Record failure event and evaluate circuit transition."""
        if self.state == CircuitState.DISABLED:
            return

        if status_code == 410:
            # 410 Gone triggers immediate terminal deactivation
            self.state = CircuitState.DISABLED
            self.last_failure_reason = f"HTTP 410 Gone: {reason}"
            return

        self.consecutive_failures += 1
        self.last_failure_reason = reason

        if self.consecutive_failures >= self.trip_threshold:
            self.state = CircuitState.PAUSED
            self.paused_at = now
        else:
            self.state = CircuitState.DEGRADED

    def record_rate_limit(self, retry_after_seconds: float, now: float) -> None:
        """Handle 429 Too Many Requests with Retry-After backoff."""
        self.rate_limited_until = max(self.rate_limited_until, now + retry_after_seconds)

    def is_dispatch_allowed(self, now: float) -> tuple[bool, str]:
        """Check whether delivery dispatch is allowed given current circuit state."""
        if self.state == CircuitState.DISABLED:
            return False, "Endpoint permanently disabled (410 Gone)"
        if self.state == CircuitState.PAUSED:
            return False, f"Endpoint circuit paused after {self.consecutive_failures} failures"
        if now < self.rate_limited_until:
            rem = self.rate_limited_until - now
            return False, f"Endpoint rate limited (Retry-After active for {rem:.1f}s)"
        return True, "OK"

    def reset_after_verification(self) -> None:
        """Reset breaker to healthy upon passing health probe or WEV challenge."""
        if self.state == CircuitState.DISABLED:
            msg = "Cannot reset permanently disabled endpoint"
            raise ValueError(msg)
        self.state = CircuitState.HEALTHY
        self.consecutive_failures = 0
        self.paused_at = None
        self.last_failure_reason = ""


def parse_retry_after(
    header_value: str | None,
    now: float,
    max_seconds: float = MAX_RETRY_AFTER_SECONDS,
) -> float:
    """Parse HTTP Retry-After (RFC 9110 Section 10.2.3) into a delay in seconds.

    Accepts delay-seconds (1*DIGIT, ASCII digits only) or an HTTP-date, clamps the result to
    max_seconds, and returns 0.0 for a missing, malformed, or past value.
    """
    if not header_value:
        return 0.0
    val = header_value.strip(" \t")
    if val.isascii() and val.isdigit():
        # Longer than 18 digits is already beyond any sane clamp; avoids huge int conversions.
        return max_seconds if len(val) > 18 else min(float(int(val)), max_seconds)

    # HTTP-date format (RFC 9110 Section 5.6.7)
    try:
        parsed = email.utils.parsedate_to_datetime(val)
    except (TypeError, ValueError):
        return 0.0
    if parsed.tzinfo is None:
        return 0.0
    return min(max(0.0, parsed.timestamp() - now), max_seconds)


class WebhookEndpoint:
    """Registered webhook destination endpoint."""

    __slots__ = ("asymmetric_key", "endpoint_id", "event_types", "symmetric_secrets", "target_url")

    def __init__(
        self,
        endpoint_id: str,
        target_url: str,
        symmetric_secrets: tuple[bytes, ...],
        asymmetric_key: AsymmetricKeyPair | None = None,
        event_types: tuple[str, ...] = ("*",),
    ) -> None:
        self.endpoint_id = endpoint_id
        self.target_url = target_url
        self.symmetric_secrets = symmetric_secrets
        self.asymmetric_key = asymmetric_key
        self.event_types = event_types


class WebhookMessage:
    """Outbound webhook event to deliver."""

    __slots__ = ("created_at", "event_type", "msg_id", "payload")

    def __init__(self, msg_id: str, event_type: str, payload: str, created_at: int) -> None:
        self.msg_id = msg_id
        self.event_type = event_type
        self.payload = payload
        self.created_at = created_at


class DeliveryRecord:
    """Status record of a message delivery lifecycle to an endpoint."""

    __slots__ = (
        "attempts",
        "endpoint_id",
        "last_error",
        "last_status_code",
        "msg_id",
        "next_attempt_at",
        "status",
    )

    def __init__(
        self,
        msg_id: str,
        endpoint_id: str,
        attempts: int = 0,
        status: DeliveryStatus = DeliveryStatus.RETRY_SCHEDULED,
        next_attempt_at: float = 0.0,
        last_status_code: int | None = None,
        last_error: str = "",
    ) -> None:
        self.msg_id = msg_id
        self.endpoint_id = endpoint_id
        self.attempts = attempts
        self.status = status
        self.next_attempt_at = next_attempt_at
        self.last_status_code = last_status_code
        self.last_error = last_error


class DeadLetterEntry:
    """Dead Letter Queue (DLQ) entry for unrecoverable deliveries."""

    __slots__ = (
        "endpoint_id",
        "error_reason",
        "failed_at",
        "last_status_code",
        "msg_id",
        "total_attempts",
    )

    def __init__(
        self,
        msg_id: str,
        endpoint_id: str,
        total_attempts: int,
        last_status_code: int | None,
        error_reason: str,
        failed_at: float,
    ) -> None:
        self.msg_id = msg_id
        self.endpoint_id = endpoint_id
        self.total_attempts = total_attempts
        self.last_status_code = last_status_code
        self.error_reason = error_reason
        self.failed_at = failed_at


class WebhookDeliveryEngine:
    """Deterministic orchestrator for outbound webhook signing, retries, and circuit breaking."""

    DEFAULT_RETRY_SCHEDULE: Final[tuple[int, ...]] = (
        0,  # immediate
        5,  # 5 seconds
        300,  # 5 minutes
        1800,  # 30 minutes
        7200,  # 2 hours
        18000,  # 5 hours
        36000,  # 10 hours
        50400,  # 14 hours
        72000,  # 20 hours
        86400,  # 24 hours
    )

    def __init__(
        self,
        retry_schedule: Sequence[int] | None = None,
        ssrf_guard: SSRFGuard | None = None,
        circuit_trip_threshold: int = 5,
        jitter_fraction: float = 0.0,
        rng: random.Random | None = None,
    ) -> None:
        if not 0.0 <= jitter_fraction < 1.0:
            msg = f"jitter_fraction must be in [0, 1), got {jitter_fraction}"
            raise ValueError(msg)
        self.jitter_fraction = jitter_fraction
        self.rng = rng or random.Random()  # noqa: S311  # scheduling jitter, not a secret
        self.retry_schedule = tuple(
            retry_schedule if retry_schedule is not None else self.DEFAULT_RETRY_SCHEDULE,
        )
        self.ssrf_guard = ssrf_guard or SSRFGuard(allow_insecure_http=False)
        self.circuit_trip_threshold = circuit_trip_threshold
        self.endpoints: dict[str, WebhookEndpoint] = {}
        self.circuits: dict[str, EndpointCircuitBreaker] = {}
        self.dlq: list[DeadLetterEntry] = []

    def register_endpoint(self, endpoint: WebhookEndpoint) -> None:
        """Register or update a webhook destination endpoint."""
        self.ssrf_guard.validate_url(endpoint.target_url)
        self.endpoints[endpoint.endpoint_id] = endpoint
        if endpoint.endpoint_id not in self.circuits:
            self.circuits[endpoint.endpoint_id] = EndpointCircuitBreaker(
                endpoint_id=endpoint.endpoint_id,
                trip_threshold=self.circuit_trip_threshold,
            )

    def prepare_attempt(
        self,
        endpoint_id: str,
        message: WebhookMessage,
        attempt_number: int,
        attempt_timestamp: int,
    ) -> tuple[dict[str, str], str]:
        """Prepare HTTP headers and body for a delivery attempt.

        Ensures message ID remains invariant across retries while timestamp and signatures update.
        """
        endpoint = self.endpoints.get(endpoint_id)
        if not endpoint:
            msg = f"Endpoint {endpoint_id} not registered"
            raise KeyError(msg)

        asym = (
            (endpoint.asymmetric_key.private_key, endpoint_id) if endpoint.asymmetric_key else None
        )
        headers = build_webhook_headers(
            msg_id=message.msg_id,
            timestamp=attempt_timestamp,
            payload=message.payload,
            symmetric_secrets=endpoint.symmetric_secrets,
            asymmetric_signer=asym,
        )
        return headers, message.payload

    def process_delivery_result(
        self,
        endpoint_id: str,
        record: DeliveryRecord,
        status_code: int | None,
        retry_after_header: str | None,
        error_msg: str,
        now: float,
    ) -> DeliveryStatus:
        """Process HTTP response outcome, updating breaker and scheduling retry or DLQ."""
        circuit = self.circuits[endpoint_id]
        record.attempts += 1
        record.last_status_code = status_code
        record.last_error = error_msg

        # 2xx Success
        if status_code is not None and 200 <= status_code <= 299:
            circuit.record_success()
            record.status = DeliveryStatus.SUCCESS
            return DeliveryStatus.SUCCESS

        # 410 Gone: terminal deactivation
        if status_code == 410:
            circuit.record_failure(status_code, "Endpoint returned 410 Gone", now)
            record.status = DeliveryStatus.TERMINAL_FAILURE
            self.dlq.append(
                DeadLetterEntry(
                    msg_id=record.msg_id,
                    endpoint_id=endpoint_id,
                    total_attempts=record.attempts,
                    last_status_code=410,
                    error_reason="HTTP 410 Gone - endpoint permanently disabled",
                    failed_at=now,
                ),
            )
            return DeliveryStatus.TERMINAL_FAILURE

        # 429 Rate Limiting
        if status_code == 429:
            retry_after_s = parse_retry_after(retry_after_header, now)
            effective_delay = max(5.0, retry_after_s)
            circuit.record_rate_limit(effective_delay, now)

        # Record failure on circuit
        circuit.record_failure(status_code, error_msg or f"HTTP {status_code}", now)

        # Check if circuit tripped
        if circuit.state == CircuitState.PAUSED:
            record.status = DeliveryStatus.CIRCUIT_BROKEN
            self.dlq.append(
                DeadLetterEntry(
                    msg_id=record.msg_id,
                    endpoint_id=endpoint_id,
                    total_attempts=record.attempts,
                    last_status_code=status_code,
                    error_reason=f"Circuit tripped: {circuit.last_failure_reason}",
                    failed_at=now,
                ),
            )
            return DeliveryStatus.CIRCUIT_BROKEN

        # Evaluate retry schedule
        if record.attempts < len(self.retry_schedule):
            delay = self.retry_schedule[record.attempts] * (
                1.0 + self.rng.uniform(-self.jitter_fraction, self.jitter_fraction)
            )
            record.next_attempt_at = now + delay
            record.status = DeliveryStatus.RETRY_SCHEDULED
            return DeliveryStatus.RETRY_SCHEDULED

        # Retries exhausted -> DLQ
        record.status = DeliveryStatus.TERMINAL_FAILURE
        self.dlq.append(
            DeadLetterEntry(
                msg_id=record.msg_id,
                endpoint_id=endpoint_id,
                total_attempts=record.attempts,
                last_status_code=status_code,
                error_reason=f"Exhausted {record.attempts} attempts: {error_msg}",
                failed_at=now,
            ),
        )
        return DeliveryStatus.TERMINAL_FAILURE
