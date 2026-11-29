"""Verification tests for Outbound Webhook Delivery Engine (Standard Webhooks v1/v2a)."""

from __future__ import annotations

import base64
import hashlib
import random
import time
from typing import TYPE_CHECKING

import httpx
import pytest
from cryptography.exceptions import InvalidSignature
from starlette.applications import Starlette
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from api_labs.f16_resilience_rate_limiting_and_idempotency.webhook_sender import (
    HEADER_WEBHOOK_CHALLENGE,
    HEADER_WEBHOOK_CHALLENGE_RESPONSE,
    HEADER_WEBHOOK_ID,
    HEADER_WEBHOOK_SIGNATURE,
    HEADER_WEBHOOK_TIMESTAMP,
    MAX_RETRY_AFTER_SECONDS,
    PREFIX_ASYMMETRIC_PUBLIC,
    AsymmetricKeyPair,
    CircuitState,
    DeliveryRecord,
    DeliveryStatus,
    SSRFGuard,
    SymmetricSecret,
    WebhookDeliveryEngine,
    WebhookEndpoint,
    WebhookMessage,
    compute_wev_response,
    generate_wev_challenge,
    parse_retry_after,
    sign_asymmetric,
    sign_symmetric,
    verify_symmetric_signature,
    verify_wev_response,
)

if TYPE_CHECKING:
    from starlette.requests import Request

# Test vectors from Standard Webhooks specification
SPEC_MSG_ID = "msg_2KWPBgLlAfxdpx2AI54pPJ85f4W"
SPEC_TIMESTAMP = 1674087231
SPEC_PAYLOAD = (
    '{"type":"contact.created","timestamp":"2022-11-03T20:26:10.344522Z",'
    '"data":{"id":"1f81eb52-5198-4599-803e-771906343485"}}'
)
SPEC_SECRET_STR = "whsec_MfKQ9r8GKYqrTwjUPD8ILPZIo2LaLaSw"  # noqa: S105
SPEC_CHALLENGE = "0njH7N3kV5eXPB+/eh+eoA2Ahvz2JgNp0iC/BLOl6yM="

SPEC_ASYM_PRIV = "whsk_4uKPjji/dhB8w6GW3YYDnIMYvXcdHrvH6lidTr4Z+EY="
SPEC_ASYM_PUB = "whpk_uWKK13PfwqyOgrqT0OrWKcS2uVD7e89+oUKnkoPjx7w="
SPEC_ENDPOINT_ID = "ep_2fVZdC8Kx9TR4ZoCqHWt3NnLgRb"


@pytest.mark.unit
def test_symmetric_secret_parsing_and_validation() -> None:
    """Verifies symmetric secret parsing, whsec_ prefix enforcement, and byte length limits."""
    secret = SymmetricSecret.from_string(SPEC_SECRET_STR)
    assert len(secret.raw_bytes) == 24
    assert secret.to_string() == SPEC_SECRET_STR

    # Invalid prefix
    with pytest.raises(ValueError, match="must start with 'whsec_'"):
        SymmetricSecret.from_string("invalid_secret_prefix")

    # Too short (< 24 bytes)
    short_b64 = base64.b64encode(b"too_short_secret").decode("ascii")
    with pytest.raises(ValueError, match="between 24 and 64 bytes"):
        SymmetricSecret.from_string(f"whsec_{short_b64}")


@pytest.mark.unit
def test_standard_webhooks_symmetric_v1_signature_matches_spec() -> None:
    """Verifies HMAC-SHA256 signature against the official Standard Webhooks test vectors."""
    secret = SymmetricSecret.from_string(SPEC_SECRET_STR)
    sig = sign_symmetric(secret.raw_bytes, SPEC_MSG_ID, SPEC_TIMESTAMP, SPEC_PAYLOAD)

    assert sig == "v1,ARw42xaAApl/nxRo+iPGYwSaMQaOwMo2eyH5JBRA+bQ="


@pytest.mark.unit
def test_symmetric_signature_rejects_dot_in_msg_id() -> None:
    """Delimited message IDs with full stops are rejected to stop canonicalization attacks."""
    secret = SymmetricSecret.from_string(SPEC_SECRET_STR)
    with pytest.raises(ValueError, match=r"must not contain '\.'"):
        sign_symmetric(secret.raw_bytes, "msg.with.dots", SPEC_TIMESTAMP, SPEC_PAYLOAD)


@pytest.mark.unit
def test_standard_webhooks_asymmetric_v2a_signature_matches_spec() -> None:
    """Verifies Ed25519 over SHA-256 v2a signature against official specification vectors."""
    keypair = AsymmetricKeyPair.from_private_string(SPEC_ASYM_PRIV)
    assert keypair.public_key_string() == SPEC_ASYM_PUB

    sig = sign_asymmetric(
        keypair.private_key,
        SPEC_ENDPOINT_ID,
        SPEC_MSG_ID,
        SPEC_TIMESTAMP,
        SPEC_PAYLOAD,
    )
    expected_prefix = "v2a,kG9XaxZjAEpKB8KeQQb5G1Xp73YH5Rf5gxoWe7cg1kYMiyspdtZXe9w+dAwKeOur"
    assert sig.startswith(expected_prefix)
    assert sig.endswith("AwxfqmlOG/QR4m9s37DzAg==")


@pytest.mark.unit
def test_zero_downtime_dual_secret_rotation() -> None:
    """Verifies that multiple signatures in webhook-signature allow seamless key rotation."""
    old_secret = SymmetricSecret.from_string(SPEC_SECRET_STR)
    new_raw = b"new_rotation_key_32bytes_len!"
    new_secret = SymmetricSecret.from_string(
        "whsec_" + base64.b64encode(new_raw).decode("ascii"),
    )

    engine = WebhookDeliveryEngine()
    endpoint = WebhookEndpoint(
        endpoint_id="ep_test_rot",
        target_url="https://api.example.com/webhooks",
        symmetric_secrets=(old_secret.raw_bytes, new_secret.raw_bytes),
    )
    engine.register_endpoint(endpoint)

    msg = WebhookMessage(
        msg_id=SPEC_MSG_ID,
        event_type="invoice.paid",
        payload=SPEC_PAYLOAD,
        created_at=SPEC_TIMESTAMP,
    )

    headers, _ = engine.prepare_attempt(
        endpoint.endpoint_id,
        msg,
        attempt_number=0,
        attempt_timestamp=SPEC_TIMESTAMP,
    )
    sig_header = headers[HEADER_WEBHOOK_SIGNATURE]

    # Must contain both signatures separated by a space
    assert len(sig_header.split(" ")) == 2

    # Verification passes with the old secret
    assert verify_symmetric_signature(
        headers,
        SPEC_PAYLOAD,
        old_secret.raw_bytes,
        tolerance_seconds=300,
        current_timestamp=SPEC_TIMESTAMP,
    )
    # Verification also passes with the new secret
    assert verify_symmetric_signature(
        headers,
        SPEC_PAYLOAD,
        new_secret.raw_bytes,
        tolerance_seconds=300,
        current_timestamp=SPEC_TIMESTAMP,
    )

    # Verification fails if timestamp is outside tolerance window
    assert not verify_symmetric_signature(
        headers,
        SPEC_PAYLOAD,
        old_secret.raw_bytes,
        tolerance_seconds=300,
        current_timestamp=SPEC_TIMESTAMP + 600,
    )


@pytest.mark.unit
def test_webhook_endpoint_verification_wev_symmetric() -> None:
    """Verifies WEV challenge-response protocol for symmetric secrets against spec test vectors."""
    secret = SymmetricSecret.from_string(SPEC_SECRET_STR)
    response_header = compute_wev_response(SPEC_CHALLENGE, secret.raw_bytes, is_asymmetric=False)

    expected_response = "v1,2WoO4Z1kjgoudcvk4PX/8LDD6FNJDEUHMtYqZpNx/FA="
    assert response_header == expected_response
    assert verify_wev_response(
        SPEC_CHALLENGE,
        response_header,
        [secret.raw_bytes],
        is_asymmetric=False,
    )

    # Tampered challenge fails
    assert not verify_wev_response("tampered_challenge", response_header, [secret.raw_bytes])


@pytest.mark.unit
def test_webhook_endpoint_verification_wev_asymmetric() -> None:
    """Verifies WEV challenge-response protocol for asymmetric keys against spec test vectors."""
    pub_raw = base64.b64decode(SPEC_ASYM_PUB.removeprefix(PREFIX_ASYMMETRIC_PUBLIC))
    response_header = compute_wev_response(
        SPEC_CHALLENGE,
        pub_raw,
        is_asymmetric=True,
        endpoint_id=SPEC_ENDPOINT_ID,
    )

    expected_response = "v2a,t0RDFhzk7OtVzgvMsjuXnodSWuby2BVX+zPqw2/ksUk="
    assert response_header == expected_response
    assert verify_wev_response(
        SPEC_CHALLENGE,
        response_header,
        [pub_raw],
        is_asymmetric=True,
        endpoint_id=SPEC_ENDPOINT_ID,
    )


@pytest.mark.unit
def test_ssrf_guard_blocks_internal_and_non_routable_ips() -> None:
    """Verifies that SSRFGuard blocks loopback, metadata, RFC 1918, and mapped IPs."""
    guard = SSRFGuard(allow_insecure_http=False)

    # Valid external HTTPS URL
    scheme, host, port = guard.validate_url("https://api.customer.com:8443/webhook")
    assert scheme == "https"
    assert host == "api.customer.com"
    assert port == 8443

    # Forbidden internal hostnames
    with pytest.raises(ValueError, match="Forbidden internal hostname"):
        guard.validate_url("https://localhost/webhook")
    with pytest.raises(ValueError, match="Forbidden internal hostname"):
        guard.validate_url("https://metadata.google.internal/computeMetadata/v1")
    with pytest.raises(ValueError, match="Forbidden internal hostname"):
        guard.validate_url("https://service.internal/webhook")

    # Blocked IPs
    blocked_ips = [
        "127.0.0.1",
        "127.8.9.10",
        "::1",
        "169.254.169.254",  # AWS/GCP metadata
        "10.0.1.5",
        "172.16.50.1",
        "192.168.1.1",
        "100.64.0.1",
        "224.0.0.1",
        "::ffff:127.0.0.1",  # IPv4-mapped loopback
        "::ffff:169.254.169.254",  # IPv4-mapped metadata
        "fe80::1",  # Link-local
    ]
    for ip in blocked_ips:
        with pytest.raises(ValueError, match="SSRF blocked"):
            guard.validate_ip(ip)

    # IPv6 forms that embed an IPv4 address: IPv4-compatible, NAT64 (RFC 6052), 6to4 (RFC 3056),
    # local-use NAT64 (RFC 8215), and Teredo (RFC 4380).
    embedded_ips = [
        "::127.0.0.1",
        "::a9fe:a9fe",
        "64:ff9b::a9fe:a9fe",
        "64:ff9b::7f00:1",
        "64:ff9b:1::1",
        "2002:a9fe:a9fe::1",
        "2002:0a00:0001::1",
        "2001:0:4136:e378:8000:63bf:3fff:fdd2",
    ]
    for ip in embedded_ips:
        with pytest.raises(ValueError, match="SSRF blocked"):
            guard.validate_ip(ip)

    # Public IP permitted
    public_ip = guard.validate_ip("93.184.216.34")
    assert str(public_ip) == "93.184.216.34"
    # Public destinations reached through NAT64 or 6to4 stay allowed (embedded 8.8.8.8)
    assert str(guard.validate_ip("64:ff9b::808:808")) == "8.8.8.8"
    assert str(guard.validate_ip("2002:808:808::1")) == "8.8.8.8"
    assert str(guard.validate_ip("2606:4700:4700::1111")) == "2606:4700:4700::1111"


@pytest.mark.unit
def test_ssrf_guard_url_scheme_rules() -> None:
    """HTTPS is required by default; http needs an explicit opt-in; other schemes never pass."""
    strict = SSRFGuard()
    with pytest.raises(ValueError, match="must be 'https'"):
        strict.validate_url("http://api.customer.com/webhook")

    relaxed = SSRFGuard(allow_insecure_http=True)
    assert relaxed.validate_url("http://api.customer.com/webhook")[0] == "http"
    assert relaxed.validate_url("http://api.customer.com/webhook")[2] == 80
    with pytest.raises(ValueError, match="Invalid URL scheme"):
        relaxed.validate_url("ftp://api.customer.com/webhook")


@pytest.mark.unit
def test_retry_invariant_preservation_and_backoff_progression() -> None:
    """Verifies webhook-id invariance across retries with updating timestamp and signatures."""
    engine = WebhookDeliveryEngine(retry_schedule=[0, 5, 30])
    secret = SymmetricSecret.from_string(SPEC_SECRET_STR)
    endpoint = WebhookEndpoint(
        endpoint_id="ep_invariant",
        target_url="https://api.test.com/webhooks",
        symmetric_secrets=(secret.raw_bytes,),
    )
    engine.register_endpoint(endpoint)

    msg = WebhookMessage(
        msg_id=SPEC_MSG_ID,
        event_type="test.event",
        payload=SPEC_PAYLOAD,
        created_at=SPEC_TIMESTAMP,
    )

    t0 = 1000
    headers_0, _ = engine.prepare_attempt(
        endpoint.endpoint_id,
        msg,
        attempt_number=0,
        attempt_timestamp=t0,
    )
    assert headers_0[HEADER_WEBHOOK_ID] == SPEC_MSG_ID
    assert headers_0[HEADER_WEBHOOK_TIMESTAMP] == "1000"

    t1 = 1005
    headers_1, _ = engine.prepare_attempt(
        endpoint.endpoint_id,
        msg,
        attempt_number=1,
        attempt_timestamp=t1,
    )
    # ID must be byte-identical for receiver idempotency
    assert headers_1[HEADER_WEBHOOK_ID] == headers_0[HEADER_WEBHOOK_ID]
    # Timestamp and signature must update for replay defense
    assert headers_1[HEADER_WEBHOOK_TIMESTAMP] == "1005"
    assert headers_1[HEADER_WEBHOOK_SIGNATURE] != headers_0[HEADER_WEBHOOK_SIGNATURE]

    # Verify retry schedule state progression
    record = DeliveryRecord(msg_id=SPEC_MSG_ID, endpoint_id=endpoint.endpoint_id)
    status = engine.process_delivery_result(
        endpoint.endpoint_id,
        record,
        status_code=500,
        retry_after_header=None,
        error_msg="Internal Server Error",
        now=float(t0),
    )
    assert status == DeliveryStatus.RETRY_SCHEDULED
    assert record.attempts == 1
    assert record.next_attempt_at == t0 + 5


@pytest.mark.unit
def test_dead_endpoint_circuit_breaking_and_terminal_410() -> None:
    """Verifies consecutive failure tripping, 410 terminal deactivation, and recovery via WEV."""
    engine = WebhookDeliveryEngine(retry_schedule=[0, 10], circuit_trip_threshold=3)
    secret = SymmetricSecret.from_string(SPEC_SECRET_STR)
    endpoint = WebhookEndpoint(
        endpoint_id="ep_circuit",
        target_url="https://api.test.com/webhooks",
        symmetric_secrets=(secret.raw_bytes,),
    )
    engine.register_endpoint(endpoint)
    breaker = engine.circuits[endpoint.endpoint_id]

    now = 1000.0
    record = DeliveryRecord(msg_id="msg_fail_1", endpoint_id=endpoint.endpoint_id)

    # Failure 1 and 2: DEGRADED
    engine.process_delivery_result(endpoint.endpoint_id, record, 502, None, "Bad Gateway", now)
    assert breaker.state == CircuitState.DEGRADED
    assert breaker.consecutive_failures == 1

    engine.process_delivery_result(endpoint.endpoint_id, record, 503, None, "Unavailable", now)
    assert breaker.state == CircuitState.DEGRADED
    assert breaker.consecutive_failures == 2

    # Failure 3: Reaches threshold -> PAUSED
    engine.process_delivery_result(endpoint.endpoint_id, record, 504, None, "Gateway Timeout", now)
    breaker = engine.circuits[endpoint.endpoint_id]
    assert breaker.state == CircuitState.PAUSED
    assert breaker.consecutive_failures == 3

    # Dispatch is now blocked
    allowed, reason = breaker.is_dispatch_allowed(now)
    assert not allowed
    assert "paused" in reason

    # Verification resets the circuit to HEALTHY
    breaker.reset_after_verification()
    breaker = engine.circuits[endpoint.endpoint_id]
    assert breaker.state == CircuitState.HEALTHY
    assert breaker.consecutive_failures == 0

    # 410 Gone triggers immediate DISABLED state without retries
    record_410 = DeliveryRecord(msg_id="msg_410", endpoint_id=endpoint.endpoint_id)
    engine.process_delivery_result(endpoint.endpoint_id, record_410, 410, None, "Gone", now)
    breaker = engine.circuits[endpoint.endpoint_id]
    assert breaker.state == CircuitState.DISABLED
    allowed, reason = breaker.is_dispatch_allowed(now)
    assert not allowed
    assert "permanently disabled" in reason


@pytest.mark.unit
def test_parse_retry_after_header() -> None:
    """Verifies parsing of delay-seconds and RFC 9110 HTTP-date Retry-After values."""
    now = 1000.0
    # delay-seconds = 1*DIGIT
    assert parse_retry_after("120", now) == 120.0
    assert parse_retry_after(" 120\t", now) == 120.0
    assert parse_retry_after("0", now) == 0.0

    # None or empty
    assert parse_retry_after(None, now) == 0.0
    assert parse_retry_after("", now) == 0.0

    # Valid HTTP-date (RFC 9110 Section 5.6.7): 2033-11-06 is a Sunday
    delta = parse_retry_after("Sun, 06 Nov 2033 08:49:37 GMT", now)
    assert delta > 0.0
    # A date in the past yields no delay
    assert parse_retry_after("Fri, 06 Nov 2026 08:49:37 GMT", 2_000_000_000.0) == 0.0


@pytest.mark.unit
@pytest.mark.parametrize(
    "value",
    [
        "1.5",
        "inf",
        "-inf",
        "nan",
        "+5",
        "-10",
        "1e3",
        "0x10",
        "12 34",
        "\u0661\u0662\u0663",
        "soon",
    ],
)
def test_parse_retry_after_rejects_values_outside_the_grammar(value: str) -> None:
    """Anything that is not 1*DIGIT or an HTTP-date is ignored (0.0), never parsed by float()."""
    assert parse_retry_after(value, 1000.0) == 0.0


@pytest.mark.unit
def test_parse_retry_after_clamps_to_maximum() -> None:
    """A hostile or buggy huge delay cannot block an endpoint for longer than the clamp."""
    assert MAX_RETRY_AFTER_SECONDS == 86_400.0
    assert parse_retry_after("86400", 0.0) == 86_400.0
    assert parse_retry_after("86401", 0.0) == 86_400.0
    assert parse_retry_after("9" * 5000, 0.0) == 86_400.0
    assert parse_retry_after("Sun, 06 Nov 2033 08:49:37 GMT", 0.0) == 86_400.0
    assert parse_retry_after("7200", 0.0, max_seconds=60.0) == 60.0


def _single_endpoint_engine(**kwargs: object) -> tuple[WebhookDeliveryEngine, WebhookEndpoint]:
    secret = SymmetricSecret.from_string(SPEC_SECRET_STR)
    engine = WebhookDeliveryEngine(**kwargs)  # type: ignore[arg-type]
    endpoint = WebhookEndpoint(
        endpoint_id="ep_single",
        target_url="https://api.test.com/webhooks",
        symmetric_secrets=(secret.raw_bytes,),
    )
    engine.register_endpoint(endpoint)
    return engine, endpoint


@pytest.mark.unit
def test_429_retry_after_blocks_dispatch_until_deadline() -> None:
    """A 429 with Retry-After blocks the endpoint for that long, with a 5 s floor and the clamp."""
    engine, endpoint = _single_endpoint_engine()
    breaker = engine.circuits[endpoint.endpoint_id]
    now = 1000.0

    record = DeliveryRecord(msg_id="msg_429", endpoint_id=endpoint.endpoint_id)
    engine.process_delivery_result(endpoint.endpoint_id, record, 429, "120", "slow down", now)
    assert breaker.is_dispatch_allowed(now + 119.0)[0] is False
    assert "rate limited" in breaker.is_dispatch_allowed(now + 119.0)[1]
    assert breaker.is_dispatch_allowed(now + 120.0)[0] is True
    # A 429 also counts toward the consecutive-failure threshold
    assert breaker.consecutive_failures == 1

    # Floor: Retry-After: 1 still blocks for 5 seconds
    engine2, ep2 = _single_endpoint_engine()
    rec2 = DeliveryRecord(msg_id="msg_429b", endpoint_id=ep2.endpoint_id)
    engine2.process_delivery_result(ep2.endpoint_id, rec2, 429, "1", "slow down", now)
    assert engine2.circuits[ep2.endpoint_id].is_dispatch_allowed(now + 4.0)[0] is False
    assert engine2.circuits[ep2.endpoint_id].is_dispatch_allowed(now + 5.0)[0] is True

    # Clamp: an absurd value blocks for at most 24 hours
    engine3, ep3 = _single_endpoint_engine()
    rec3 = DeliveryRecord(msg_id="msg_429c", endpoint_id=ep3.endpoint_id)
    engine3.process_delivery_result(ep3.endpoint_id, rec3, 429, "999999999", "slow down", now)
    assert engine3.circuits[ep3.endpoint_id].is_dispatch_allowed(now + 86_399.0)[0] is False
    assert engine3.circuits[ep3.endpoint_id].is_dispatch_allowed(now + 86_400.0)[0] is True


@pytest.mark.unit
def test_retries_exhausted_moves_message_to_dlq() -> None:
    """After the last scheduled attempt fails the message goes to the DLQ; a 410 does too."""
    engine, endpoint = _single_endpoint_engine(retry_schedule=[0, 5], circuit_trip_threshold=99)
    record = DeliveryRecord(msg_id="msg_exhaust", endpoint_id=endpoint.endpoint_id)

    first = engine.process_delivery_result(endpoint.endpoint_id, record, 500, None, "boom", 0.0)
    assert first == DeliveryStatus.RETRY_SCHEDULED
    assert engine.dlq == []
    second = engine.process_delivery_result(endpoint.endpoint_id, record, 500, None, "boom", 5.0)
    assert second == DeliveryStatus.TERMINAL_FAILURE
    assert [e.msg_id for e in engine.dlq] == ["msg_exhaust"]
    assert engine.dlq[0].total_attempts == 2
    assert "Exhausted 2 attempts" in engine.dlq[0].error_reason

    engine410, ep410 = _single_endpoint_engine()
    rec410 = DeliveryRecord(msg_id="msg_gone", endpoint_id=ep410.endpoint_id)
    engine410.process_delivery_result(ep410.endpoint_id, rec410, 410, None, "Gone", 0.0)
    assert [e.msg_id for e in engine410.dlq] == ["msg_gone"]
    assert engine410.dlq[0].last_status_code == 410


@pytest.mark.unit
def test_retry_schedule_jitter_is_bounded_and_off_by_default() -> None:
    """Jitter spreads retry times within +/- jitter_fraction of the scheduled delay."""
    now = 1000.0

    exact, ep = _single_endpoint_engine(retry_schedule=[0, 300], circuit_trip_threshold=99)
    rec = DeliveryRecord(msg_id="msg_j0", endpoint_id=ep.endpoint_id)
    exact.process_delivery_result(ep.endpoint_id, rec, 500, None, "boom", now)
    assert rec.next_attempt_at == now + 300

    seen: set[float] = set()
    for seed in range(20):
        engine, endpoint = _single_endpoint_engine(
            retry_schedule=[0, 300],
            circuit_trip_threshold=99,
            jitter_fraction=0.5,
            rng=random.Random(seed),  # noqa: S311
        )
        record = DeliveryRecord(msg_id="msg_j", endpoint_id=endpoint.endpoint_id)
        engine.process_delivery_result(endpoint.endpoint_id, record, 500, None, "boom", now)
        assert now + 150 <= record.next_attempt_at <= now + 450
        seen.add(record.next_attempt_at)
    assert len(seen) > 1

    with pytest.raises(ValueError, match="jitter_fraction"):
        WebhookDeliveryEngine(jitter_fraction=1.0)


@pytest.mark.unit
def test_v2a_signature_is_bound_to_the_endpoint_id() -> None:
    """A signature made for endpoint A does not verify as a signature for endpoint B."""
    keypair = AsymmetricKeyPair.from_private_string(SPEC_ASYM_PRIV)
    ts = SPEC_TIMESTAMP
    header = sign_asymmetric(keypair.private_key, "ep_A", SPEC_MSG_ID, ts, SPEC_PAYLOAD)
    signature = base64.b64decode(header.removeprefix("v2a,"))
    assert len(signature) == 64

    def digest_for(endpoint_id: str) -> bytes:
        return hashlib.sha256(f"{endpoint_id}.{SPEC_MSG_ID}.{ts}.{SPEC_PAYLOAD}".encode()).digest()

    keypair.public_key.verify(signature, digest_for("ep_A"))
    with pytest.raises(InvalidSignature):
        keypair.public_key.verify(signature, digest_for("ep_B"))
    with pytest.raises(ValueError, match="must not contain"):
        sign_asymmetric(keypair.private_key, "ep.A", SPEC_MSG_ID, ts, SPEC_PAYLOAD)


@pytest.mark.unit
def test_verify_symmetric_signature_rejects_tampering_and_future_timestamps() -> None:
    """Verification fails on a changed body, wrong secret, missing header, or a future timestamp."""
    secret = SymmetricSecret.from_string(SPEC_SECRET_STR)
    engine, endpoint = _single_endpoint_engine()
    msg = WebhookMessage(SPEC_MSG_ID, "t", SPEC_PAYLOAD, SPEC_TIMESTAMP)
    headers, _ = engine.prepare_attempt(endpoint.endpoint_id, msg, 0, SPEC_TIMESTAMP)

    def check(h: dict[str, str], body: str = SPEC_PAYLOAD, key: bytes = secret.raw_bytes) -> bool:
        return verify_symmetric_signature(h, body, key, 300, current_timestamp=SPEC_TIMESTAMP)

    assert check(headers)
    assert check({k.title(): v for k, v in headers.items()})  # header names are case-insensitive
    assert not check(headers, body=SPEC_PAYLOAD + " ")
    assert not check(headers, key=b"another-secret-of-24-bytes!!")
    assert not check({k: v for k, v in headers.items() if k != HEADER_WEBHOOK_SIGNATURE})
    assert not verify_symmetric_signature(
        headers, SPEC_PAYLOAD, secret.raw_bytes, 300, current_timestamp=SPEC_TIMESTAMP - 301
    )

    # A retry that reuses the original timestamp 10 minutes later is rejected; a fresh one passes
    stale_now = SPEC_TIMESTAMP + 600
    assert not verify_symmetric_signature(
        headers, SPEC_PAYLOAD, secret.raw_bytes, 300, current_timestamp=stale_now
    )
    fresh, _ = engine.prepare_attempt(endpoint.endpoint_id, msg, 1, stale_now)
    assert fresh[HEADER_WEBHOOK_ID] == headers[HEADER_WEBHOOK_ID]
    assert verify_symmetric_signature(
        fresh, SPEC_PAYLOAD, secret.raw_bytes, 300, current_timestamp=stale_now
    )


@pytest.mark.asyncio
@pytest.mark.unit
async def test_in_process_asgi_delivery_and_signature_verification() -> None:
    """End-to-end delivery cycle against an in-process Starlette ASGI webhook receiver."""
    received_requests: list[dict[str, str]] = []
    secret = SymmetricSecret.from_string(SPEC_SECRET_STR)

    async def webhook_receiver_endpoint(request: Request) -> Response:
        # Check WEV challenge
        challenge = request.headers.get(HEADER_WEBHOOK_CHALLENGE)
        if challenge:
            resp_sig = compute_wev_response(challenge, secret.raw_bytes)
            return Response(
                status_code=204,
                headers={HEADER_WEBHOOK_CHALLENGE_RESPONSE: resp_sig},
            )

        body = await request.body()
        is_valid = verify_symmetric_signature(
            request.headers,
            body,
            secret.raw_bytes,
            tolerance_seconds=300,
        )
        if not is_valid:
            return JSONResponse({"error": "invalid signature"}, status_code=401)

        received_requests.append(
            {
                "id": request.headers.get(HEADER_WEBHOOK_ID, ""),
                "timestamp": request.headers.get(HEADER_WEBHOOK_TIMESTAMP, ""),
                "body": body.decode("utf-8"),
            },
        )
        return JSONResponse({"status": "received"}, status_code=200)

    app = Starlette(
        routes=[
            Route("/webhook", webhook_receiver_endpoint, methods=["POST"]),
        ],
    )

    engine = WebhookDeliveryEngine(ssrf_guard=SSRFGuard(allow_insecure_http=True))
    endpoint = WebhookEndpoint(
        endpoint_id="ep_asgi",
        target_url="http://test/webhook",
        symmetric_secrets=(secret.raw_bytes,),
    )
    engine.register_endpoint(endpoint)

    msg = WebhookMessage(
        msg_id="msg_live_delivery_001",
        event_type="user.created",
        payload='{"user_id":"usr_123","role":"admin"}',
        created_at=int(time.time()),
    )

    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app),
        base_url="http://test",
    ) as client:
        # 1. Test WEV challenge verification
        challenge = generate_wev_challenge()
        wev_headers = {HEADER_WEBHOOK_CHALLENGE: challenge}
        wev_resp = await client.post("/webhook", headers=wev_headers)
        assert wev_resp.status_code == 204
        resp_header = wev_resp.headers[HEADER_WEBHOOK_CHALLENGE_RESPONSE]
        assert verify_wev_response(challenge, resp_header, [secret.raw_bytes])

        # 2. Test authentic webhook delivery
        now = int(time.time())
        headers, body = engine.prepare_attempt(endpoint.endpoint_id, msg, 0, now)
        resp = await client.post("/webhook", headers=headers, content=body.encode("utf-8"))
        assert resp.status_code == 200
        assert resp.json() == {"status": "received"}

        assert len(received_requests) == 1
        assert received_requests[0]["id"] == "msg_live_delivery_001"
        assert received_requests[0]["body"] == msg.payload
