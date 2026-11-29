"""Acceptance tests for the capstone 5 outbox and signed webhook delivery engine."""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import random
import sqlite3
from typing import TYPE_CHECKING

import httpx
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey
from opentelemetry.sdk.trace import ReadableSpan, TracerProvider
from opentelemetry.sdk.trace.export import SimpleSpanProcessor
from opentelemetry.sdk.trace.export.in_memory_span_exporter import InMemorySpanExporter
from opentelemetry.trace import SpanKind

from api_labs.f26_capstone_projects.outbox_webhook_engine import (
    RETRY_AFTER_CAP_S,
    SCHEDULE_S,
    US_PER_SECOND,
    AsgiTransport,
    DeliveryEngine,
    GcraLimiter,
    MessageView,
    OutboxError,
    PinnedTarget,
    ReceiverState,
    SignatureInputError,
    SigningKeys,
    SsrfBlockedError,
    TransportResponse,
    TrustedKey,
    Verdict,
    WebhookVerificationError,
    claim_batch,
    classify,
    combine_headers,
    connect,
    content_digest,
    decode_whsec,
    derive_component,
    enqueue_event,
    finish_row,
    make_receiver,
    next_delay_s,
    parse_retry_after,
    place_order,
    resolve_target,
    sign_message,
    sign_v1,
    sign_v2a,
    signed_content,
    verify_message,
    verify_webhook,
    webhook_headers,
)

if TYPE_CHECKING:
    from collections.abc import Awaitable, Callable, Mapping, Sequence
    from pathlib import Path

    from starlette.applications import Starlette

    from api_labs.f26_capstone_projects.outbox_webhook_engine import Transport

    Resolver = Callable[[str, int], Awaitable[Sequence[str]]]

NOW = 1_700_000_000
NOW_US = NOW * US_PER_SECOND
SECRET = b"0123456789abcdef0123456789abcdef"
OLD_SECRET = b"fedcba9876543210fedcba9876543210"
ED_KEY = Ed25519PrivateKey.from_private_bytes(bytes(range(32)))
ED_PUB = ED_KEY.public_key()
PUBLIC_IP = "8.8.8.8"

# ---------------------------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------------------------


def make_tracing() -> tuple[TracerProvider, InMemorySpanExporter]:
    exporter = InMemorySpanExporter()
    provider = TracerProvider()
    provider.add_span_processor(SimpleSpanProcessor(exporter))
    return provider, exporter


def fixed_resolver(*ips: str) -> Resolver:
    async def resolve(host: str, port: int) -> Sequence[str]:
        del host, port
        return list(ips)

    return resolve


class ScriptedTransport:
    """Returns scripted responses in order and records every request."""

    def __init__(self, *script: TransportResponse | Exception) -> None:
        self.script = list(script)
        self.calls: list[tuple[PinnedTarget, dict[str, str], bytes]] = []

    async def send(
        self, target: PinnedTarget, headers: Mapping[str, str], body: bytes
    ) -> TransportResponse:
        self.calls.append((target, dict(headers), body))
        item = self.script.pop(0) if self.script else TransportResponse(200)
        if isinstance(item, Exception):
            raise item
        return item


class RecordingAsgi(AsgiTransport):
    def __init__(self, app: Starlette) -> None:
        super().__init__(app)
        self.headers: list[dict[str, str]] = []

    async def send(
        self, target: PinnedTarget, headers: Mapping[str, str], body: bytes
    ) -> TransportResponse:
        self.headers.append(dict(headers))
        return await super().send(target, headers, body)


def open_db(tmp_path: Path, endpoints: Sequence[str] = ("ep_1",)) -> sqlite3.Connection:
    conn = connect(str(tmp_path / "outbox.db"))
    for endpoint in endpoints:
        conn.execute(
            "INSERT OR IGNORE INTO endpoints(id, url) VALUES (?, ?)",
            (endpoint, f"https://{endpoint}.example.com/hooks"),
        )
    return conn


def add_event(
    conn: sqlite3.Connection, n: int, endpoint: str = "ep_1", at_us: int = NOW_US
) -> None:
    conn.execute("BEGIN IMMEDIATE")
    enqueue_event(
        conn,
        msg_id=f"msg_{n}",
        endpoint_ids=[endpoint],
        event_type="order.created",
        payload=json.dumps({"n": n}, separators=(",", ":")).encode(),
        now_us=at_us,
        carrier={},
    )
    conn.execute("COMMIT")


def make_engine(
    conn: sqlite3.Connection,
    transport: Transport,
    *,
    provider: TracerProvider | None = None,
    resolver: Resolver | None = None,
    limiter: GcraLimiter | None = None,
    http_signature: tuple[str, Ed25519PrivateKey] | None = None,
    worker: str = "worker-1",
) -> DeliveryEngine:
    tracer = (provider or TracerProvider()).get_tracer("test")
    return DeliveryEngine(
        conn=conn,
        tracer=tracer,
        transport=transport,
        resolver=resolver or fixed_resolver(PUBLIC_IP),
        keys=SigningKeys("ep_1", hmac_secrets=(SECRET,)),
        limiter=limiter or GcraLimiter(rate=1000, period_us=US_PER_SECOND, burst=1000),
        rng=random.Random(7),  # noqa: S311
        http_signature=http_signature,
        worker=worker,
    )


def row_state(conn: sqlite3.Connection, msg_id: str) -> tuple[str, int, int]:
    row = conn.execute(
        "SELECT state, attempts, next_attempt_us FROM outbox WHERE msg_id = ?", (msg_id,)
    ).fetchone()
    return (str(row[0]), int(row[1]), int(row[2]))


# ---------------------------------------------------------------------------------------------
# Standard Webhooks signatures
# ---------------------------------------------------------------------------------------------

SW_PAYLOAD = (
    b'{"type":"contact.created","timestamp":"2022-11-03T20:26:10.344522Z",'
    b'"data":{"id":"1f81eb52-5198-4599-803e-771906343485"}}'
)
SW_SECRET_KEY = base64.b64decode("4uKPjji/dhB8w6GW3YYDnIMYvXcdHrvH6lidTr4Z+EY=")
SW_PUBLIC = base64.b64decode("uWKK13PfwqyOgrqT0OrWKcS2uVD7e89+oUKnkoPjx7w=")


@pytest.mark.unit
def test_v2a_matches_the_standard_webhooks_spec_vector() -> None:
    key = Ed25519PrivateKey.from_private_bytes(SW_SECRET_KEY)
    sig = sign_v2a(
        key,
        "ep_2fVZdC8Kx9TR4ZoCqHWt3NnLgRb",
        "msg_2KWPBgLlAfxdpx2AI54pPJ85f4W",
        1674087231,
        SW_PAYLOAD,
    )
    assert sig == (
        "v2a,kG9XaxZjAEpKB8KeQQb5G1Xp73YH5Rf5gxoWe7cg1kYMiyspdtZXe9w+dAwKeOurAwxfqmlOG/"
        "QR4m9s37DzAg=="
    )
    content = signed_content(
        "msg_2KWPBgLlAfxdpx2AI54pPJ85f4W", 1674087231, SW_PAYLOAD, "ep_2fVZdC8Kx9TR4ZoCqHWt3NnLgRb"
    )
    assert base64.b64encode(hashlib.sha256(content).digest()).decode() == (
        "YXCi5iN+rjB+iEb6bvg1XbWbVBL+r2S+as3k3n1Ih/A="
    )
    pub = Ed25519PublicKey.from_public_bytes(SW_PUBLIC)
    headers = {
        "webhook-id": "msg_2KWPBgLlAfxdpx2AI54pPJ85f4W",
        "webhook-timestamp": "1674087231",
        "webhook-signature": sig,
    }
    assert (
        verify_webhook(
            headers,
            SW_PAYLOAD,
            now=1674087231,
            ed25519_keys=[pub],
            endpoint_id="ep_2fVZdC8Kx9TR4ZoCqHWt3NnLgRb",
        )
        == "msg_2KWPBgLlAfxdpx2AI54pPJ85f4W"
    )


@pytest.mark.unit
def test_v1_signature_equals_an_independent_hmac_and_binds_every_field() -> None:
    sig = sign_v1(SECRET, "msg_1", NOW, b'{"a":1}')
    oracle = hmac.new(SECRET, b'msg_1.1700000000.{"a":1}', hashlib.sha256).digest()
    assert sig == "v1," + base64.b64encode(oracle).decode()
    assert sig != sign_v1(SECRET, "msg_2", NOW, b'{"a":1}')
    assert sig != sign_v1(SECRET, "msg_1", NOW + 1, b'{"a":1}')
    assert sig != sign_v1(SECRET, "msg_1", NOW, b'{"a": 1}')


@pytest.mark.unit
def test_verification_accepts_any_signature_in_a_rotation_overlap() -> None:
    keys = SigningKeys("ep_1", hmac_secrets=(SECRET, OLD_SECRET))
    headers = webhook_headers(keys, "msg_1", NOW, b"{}")
    assert len(headers["webhook-signature"].split(" ")) == 2
    for secrets in ([SECRET], [OLD_SECRET], [b"x" * 32, OLD_SECRET]):
        assert verify_webhook(headers, b"{}", now=NOW, hmac_secrets=secrets) == "msg_1"
    with pytest.raises(WebhookVerificationError) as err:
        verify_webhook(headers, b"{}", now=NOW, hmac_secrets=[b"y" * 32])
    assert err.value.reason == "no_valid_signature"


@pytest.mark.unit
@pytest.mark.parametrize(
    ("skew", "ok"), [(0, True), (300, True), (-300, True), (301, False), (-301, False)]
)
def test_replay_window_is_symmetric_and_inclusive_at_300_seconds(skew: int, ok: bool) -> None:
    headers = webhook_headers(SigningKeys("ep_1", (SECRET,)), "msg_1", NOW - skew, b"{}")
    if ok:
        verify_webhook(headers, b"{}", now=NOW, hmac_secrets=[SECRET])
    else:
        with pytest.raises(WebhookVerificationError) as err:
            verify_webhook(headers, b"{}", now=NOW, hmac_secrets=[SECRET])
        assert err.value.reason == "outside_tolerance"


@pytest.mark.unit
@pytest.mark.parametrize(
    "bad",
    ["+1700000000", "1.7e9", " 1700000000", "\uff11\uff17\uff10\uff10", ""],
)
def test_timestamp_header_must_be_plain_ascii_digits(bad: str) -> None:
    headers = webhook_headers(SigningKeys("ep_1", (SECRET,)), "msg_1", NOW, b"{}")
    headers["webhook-timestamp"] = bad
    with pytest.raises(WebhookVerificationError) as err:
        verify_webhook(headers, b"{}", now=NOW, hmac_secrets=[SECRET])
    assert err.value.reason == "bad_header"


@pytest.mark.unit
def test_dot_in_ids_is_rejected_at_signing_time() -> None:
    with pytest.raises(ValueError, match="full stop"):
        sign_v1(SECRET, "msg.1", NOW, b"{}")
    with pytest.raises(ValueError, match="full stop"):
        sign_v2a(ED_KEY, "ep.1", "msg_1", NOW, b"{}")


@pytest.mark.unit
def test_v2a_signature_is_bound_to_the_endpoint_the_consumer_was_given() -> None:
    sig = sign_v2a(ED_KEY, "ep_A", "msg_1", NOW, b"{}")
    headers = {"webhook-id": "msg_1", "webhook-timestamp": str(NOW), "webhook-signature": sig}
    assert verify_webhook(headers, b"{}", now=NOW, ed25519_keys=[ED_PUB], endpoint_id="ep_A")
    with pytest.raises(WebhookVerificationError):
        verify_webhook(headers, b"{}", now=NOW, ed25519_keys=[ED_PUB], endpoint_id="ep_B")
    with pytest.raises(WebhookVerificationError):  # no trusted endpoint id: v2a is never accepted
        verify_webhook(headers, b"{}", now=NOW, ed25519_keys=[ED_PUB])


@pytest.mark.unit
def test_only_the_first_sixteen_signatures_are_examined() -> None:
    good = sign_v1(SECRET, "msg_1", NOW, b"{}")
    junk = ["v1," + base64.b64encode(bytes(32)).decode()] * 16
    headers = {"webhook-id": "msg_1", "webhook-timestamp": str(NOW)}
    ok = {**headers, "webhook-signature": " ".join([*junk[:15], good])}
    late = {**headers, "webhook-signature": " ".join([*junk, good])}
    assert verify_webhook(ok, b"{}", now=NOW, hmac_secrets=[SECRET]) == "msg_1"
    with pytest.raises(WebhookVerificationError):
        verify_webhook(late, b"{}", now=NOW, hmac_secrets=[SECRET])


@pytest.mark.unit
def test_whsec_decoding_enforces_prefix_and_length() -> None:
    good = "whsec_" + base64.b64encode(SECRET).decode()
    assert decode_whsec(good) == SECRET
    with pytest.raises(ValueError, match="whsec_"):
        decode_whsec(base64.b64encode(SECRET).decode())
    with pytest.raises(ValueError, match="24 to 64"):
        decode_whsec("whsec_" + base64.b64encode(b"short").decode())


# ---------------------------------------------------------------------------------------------
# RFC 9421
# ---------------------------------------------------------------------------------------------

RFC_BODY = b'{"hello": "world"}'
RFC_HEADERS = {
    "host": "example.com",
    "date": "Tue, 20 Apr 2021 02:07:55 GMT",
    "content-type": "application/json",
    "content-digest": (
        "sha-512=:WZDPaVn/7XgHaAy8pmojAkGWoRx2UFChF41A2svX+TaPm+AbwAgBWnrIiYllu7BNNyealdVLvRwEmTHWXvJwew==:"
    ),
    "content-length": "18",
}
RFC_MSG = MessageView(
    "POST", "https", "example.com", "/foo?param=Value&Pet=dog", RFC_HEADERS, RFC_BODY
)
RFC_ED_PRIVATE = Ed25519PrivateKey.from_private_bytes(
    base64.urlsafe_b64decode("n4Ni-HpISpVObnQMW0wOhCKROaIKqKtW_2ZYb2p9KcU=")
)
RFC_ED_PUBLIC = Ed25519PublicKey.from_public_bytes(
    base64.urlsafe_b64decode("JrQLj5P_89iXES9-vFgrIy29clF9CC_oPPsw3c5D0bs=")
)
RFC_SECRET = base64.b64decode(
    "uzvJfB4u3N0Jy4T7NZ75MDVcr8zSTInedJtkgcu46YW4XByzNJjxBdtjUkdJPBtbmHhIDi6pcl8jsasjlTMtDQ=="
)


@pytest.mark.unit
def test_rfc9421_appendix_b26_ed25519_signature_is_reproduced_byte_for_byte() -> None:
    comps = ("date", "@method", "@path", "@authority", "content-type", "content-length")
    out = sign_message(
        RFC_MSG,
        comps,
        key=RFC_ED_PRIVATE,
        keyid="test-key-ed25519",
        created=1618884473,
        label="sig-b26",
    )
    assert out["signature-input"] == (
        'sig-b26=("date" "@method" "@path" "@authority" "content-type" "content-length")'
        ';created=1618884473;keyid="test-key-ed25519"'
    )
    assert out["signature"] == (
        "sig-b26=:wqcAqbmYJ2ji2glfAMaRy4gruYYnx2nEFN2HN6jrnDnQCK1u02Gb04v9EDgwUPiu4A0w6vuQv5lIp5WPpBKRCw==:"
    )
    signed = MessageView(
        RFC_MSG.method,
        RFC_MSG.scheme,
        RFC_MSG.authority,
        RFC_MSG.target,
        {**RFC_HEADERS, **out},
        RFC_BODY,
    )
    verified = verify_message(
        signed,
        label="sig-b26",
        keys={"test-key-ed25519": TrustedKey("ed25519", ed25519_public=RFC_ED_PUBLIC)},
        required=frozenset({"@method", "@authority", "@path"}),
        now=1618884473 + 10,
    )  # fmt: skip
    assert verified.components == comps


@pytest.mark.unit
def test_rfc9421_appendix_b25_hmac_signature_is_reproduced_byte_for_byte() -> None:
    out = sign_message(
        RFC_MSG, ("date", "@authority", "content-type"), key=RFC_SECRET,
        keyid="test-shared-secret", created=1618884473, label="sig-b25",
    )  # fmt: skip
    assert out["signature"] == "sig-b25=:pxcQw6G3AjtMBQjwo8XzkZf/bws5LelbaMk5rGIGtE8=:"


def _signed_webhook_message(
    components: Sequence[str] = ("@method", "@authority", "@path", "content-digest", "webhook-id"),
    body: bytes = b'{"n":1}',
    key: Ed25519PrivateKey | bytes = ED_KEY,
    created: int = NOW,
) -> MessageView:
    headers = {
        "host": "hooks.example.com",
        "webhook-id": "msg_1",
        "content-digest": content_digest(body),
    }
    view = MessageView("POST", "https", "hooks.example.com", "/hooks", headers, body)
    sig = sign_message(view, components, key=key, keyid="k1", created=created)
    return MessageView("POST", "https", "hooks.example.com", "/hooks", {**headers, **sig}, body)


TRUSTED = {"k1": TrustedKey("ed25519", ed25519_public=ED_PUB)}
REQUIRED = frozenset({"@method", "@authority", "@path", "content-digest", "webhook-id"})


def _verify(msg: MessageView, **kw: int) -> None:
    verify_message(msg, label="sig1", keys=TRUSTED, required=REQUIRED, now=kw.get("now", NOW))


@pytest.mark.unit
def test_rfc9421_verifier_requires_the_application_coverage_policy() -> None:
    _verify(_signed_webhook_message())
    weak = _signed_webhook_message(components=("@method", "@authority", "@path", "webhook-id"))
    with pytest.raises(SignatureInputError) as err:
        _verify(weak)
    assert err.value.reason == "insufficient_coverage"


@pytest.mark.unit
def test_rfc9421_a_valid_signature_does_not_protect_a_body_unless_the_digest_is_recomputed() -> (
    None
):
    msg = _signed_webhook_message()
    tampered = MessageView(
        msg.method, msg.scheme, msg.authority, msg.target, msg.headers, b'{"n":2}'
    )
    with pytest.raises(SignatureInputError) as err:
        _verify(tampered)
    assert err.value.reason == "digest_mismatch"
    swapped = {**msg.headers, "content-digest": content_digest(b'{"n":2}')}
    forged = MessageView(msg.method, msg.scheme, msg.authority, msg.target, swapped, b'{"n":2}')
    with pytest.raises(SignatureInputError) as err2:
        _verify(forged)
    assert err2.value.reason == "bad_signature"


@pytest.mark.unit
@pytest.mark.parametrize(
    ("field", "value"),
    [("method", "PUT"), ("authority", "evil.example.com"), ("target", "/other")],
)
def test_rfc9421_covered_derived_components_cannot_be_changed(field: str, value: str) -> None:
    msg = _signed_webhook_message()
    changed = MessageView(
        value if field == "method" else msg.method, msg.scheme,
        value if field == "authority" else msg.authority,
        value if field == "target" else msg.target, msg.headers, msg.body,
    )  # fmt: skip
    with pytest.raises(SignatureInputError) as err:
        _verify(changed)
    assert err.value.reason == "bad_signature"


@pytest.mark.unit
def test_rfc9421_stale_future_and_expired_signatures_are_rejected() -> None:
    with pytest.raises(SignatureInputError) as stale:
        _verify(_signed_webhook_message(created=NOW - 301))
    assert stale.value.reason == "stale_signature"
    with pytest.raises(SignatureInputError) as future:
        _verify(_signed_webhook_message(created=NOW + 301))
    assert future.value.reason == "stale_signature"
    _verify(_signed_webhook_message(created=NOW - 300))
    base = _signed_webhook_message()
    view = MessageView(
        "POST",
        "https",
        "hooks.example.com",
        "/hooks",
        {
            "host": "hooks.example.com",
            "webhook-id": "msg_1",
            "content-digest": content_digest(b'{"n":1}'),
        },
        b'{"n":1}',
    )
    sig = sign_message(view, tuple(REQUIRED), key=ED_KEY, keyid="k1", created=NOW, expires=NOW - 1)
    expired = MessageView(
        base.method, base.scheme, base.authority, base.target, {**view.headers, **sig}, base.body
    )
    with pytest.raises(SignatureInputError) as exp:
        _verify(expired)
    assert exp.value.reason == "expired_signature"


@pytest.mark.unit
def test_rfc9421_unknown_key_alg_mismatch_and_hmac_downgrade_are_rejected() -> None:
    msg = _signed_webhook_message()
    with pytest.raises(SignatureInputError) as unknown:
        verify_message(msg, label="sig1", keys={}, required=REQUIRED, now=NOW)
    assert unknown.value.reason == "unknown_key"
    with_alg = {
        **msg.headers,
        "signature-input": msg.headers["signature-input"] + ';alg="hmac-sha256"',
    }
    algo = MessageView(msg.method, msg.scheme, msg.authority, msg.target, with_alg, msg.body)
    with pytest.raises(SignatureInputError) as mismatch:
        _verify(algo)
    assert mismatch.value.reason == "algorithm_mismatch"
    public_bytes = ED_PUB.public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    forged = _signed_webhook_message(
        key=public_bytes
    )  # HMAC keyed with the public key (RFC 9421 7.3.6)
    with pytest.raises(SignatureInputError) as down:
        _verify(forged)
    assert down.value.reason == "bad_signature"


@pytest.mark.unit
def test_rfc9421_unsupported_syntax_and_duplicates_fail_closed() -> None:
    msg = _signed_webhook_message()
    param = msg.headers["signature-input"].replace('"webhook-id"', '"webhook-id";sf')
    with pytest.raises(SignatureInputError) as err:
        _verify(
            MessageView(
                msg.method,
                msg.scheme,
                msg.authority,
                msg.target,
                {**msg.headers, "signature-input": param},
                msg.body,
            )
        )
    assert err.value.reason == "unsupported_input"
    with pytest.raises(SignatureInputError) as missing:
        verify_message(msg, label="other", keys=TRUSTED, required=REQUIRED, now=NOW)
    assert missing.value.reason == "missing_signature"
    with pytest.raises(SignatureInputError) as dup:
        sign_message(msg, ("@method", "@method"), key=ED_KEY, keyid="k1", created=NOW)
    assert dup.value.reason == "duplicate_component"


@pytest.mark.unit
def test_rfc9421_component_derivation_and_header_combining() -> None:
    msg = MessageView("POST", "https", "EXAMPLE.com:443", "/a%2Fb?q=1", {"x": " v "})
    assert derive_component(msg, "@authority") == "example.com"
    assert derive_component(msg, "@path") == "/a%2Fb"
    assert derive_component(msg, "@target-uri") == "https://example.com:443/a%2Fb?q=1".replace(
        ":443", ""
    )
    assert derive_component(MessageView("GET", "https", "h", "?x=1", {}), "@path") == "/"
    assert derive_component(msg, "x") == "v"
    with pytest.raises(SignatureInputError):
        derive_component(msg, "missing")
    raw = [(b"Cache-Control", b"max-age=60"), (b"cache-control", b"   must-revalidate")]
    assert combine_headers(raw) == {"cache-control": "max-age=60, must-revalidate"}


# ---------------------------------------------------------------------------------------------
# GCRA
# ---------------------------------------------------------------------------------------------


@pytest.mark.unit
def test_gcra_allows_the_burst_denies_with_an_exact_wait_and_does_not_bill_denials() -> None:
    limiter = GcraLimiter(rate=10, period_us=US_PER_SECOND, burst=3)
    assert [limiter.check("a", 0).allowed for _ in range(3)] == [True, True, True]
    denied = limiter.check("a", 0)
    assert (denied.allowed, denied.retry_after_us) == (False, 100_000)
    assert limiter.check("a", 0).retry_after_us == 100_000  # a denial left the TAT unchanged
    assert limiter.check("a", 99_999).allowed is False
    assert limiter.check("a", 100_000).allowed is True
    assert limiter.check("b", 0).allowed is True  # keys are independent


@pytest.mark.unit
def test_gcra_idle_time_never_banks_more_than_the_burst() -> None:
    limiter = GcraLimiter(rate=10, period_us=US_PER_SECOND, burst=3)
    results = [limiter.check("a", 10 * US_PER_SECOND).allowed for _ in range(5)]
    assert results == [True, True, True, False, False]


# ---------------------------------------------------------------------------------------------
# SSRF
# ---------------------------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize(
    "ip",
    [
        "127.0.0.1", "10.0.0.5", "172.16.0.1", "192.168.1.1", "169.254.169.254", "100.64.0.1",
        "0.0.0.0",  # noqa: S104
        "198.18.0.1", "192.0.0.9", "224.0.0.1", "255.255.255.255", "::1", "::",
        "fe80::1", "fc00::1", "::ffff:127.0.0.1", "::ffff:169.254.169.254", "64:ff9b::7f00:1",
        "64:ff9b:1::1", "2002:7f00:1::1", "2001:db8::1", "ff02::1", "5f00::1", "100::1",
        "100:0:0:1::1",  # RFC 9780 Dummy IPv6 Prefix; CPython 3.14.6 reports it is_global
        "3fff::1", "2001:2::1",
    ],
)  # fmt: skip
async def test_ssrf_blocks_every_non_global_answer(ip: str) -> None:
    with pytest.raises(SsrfBlockedError) as err:
        await resolve_target("https://hooks.example.com/x", fixed_resolver(ip))
    assert err.value.reason == "blocked_address"


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize("ip", ["8.8.8.8", "1.1.1.1", "2606:4700:4700::1111", "64:ff9b::808:808"])
async def test_ssrf_allows_global_addresses_and_pins_the_first_answer(ip: str) -> None:
    target = await resolve_target("https://Hooks.Example.com./a?b=1", fixed_resolver(ip, "9.9.9.9"))
    assert target == PinnedTarget(ip, "hooks.example.com", 443, "/a?b=1")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_ssrf_one_private_answer_among_public_ones_blocks_the_whole_set() -> None:
    with pytest.raises(SsrfBlockedError):
        await resolve_target("https://h.example.com/", fixed_resolver(PUBLIC_IP, "10.0.0.1"))
    with pytest.raises(SsrfBlockedError) as empty:
        await resolve_target("https://h.example.com/", fixed_resolver())
    assert empty.value.reason == "no_addresses"


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("url", "reason"),
    [
        ("http://h.example.com/", "scheme"),
        ("ftp://h.example.com/", "scheme"),
        ("https://user:pw@h.example.com/", "userinfo"),
        ("https://h.example.com:8443/", "port"),
        ("https:///x", "host"),
        ("https://h\u00e9.example.com/", "host"),
        ("https://127.0.0.1/", "blocked_address"),
        ("https://[::1]/", "blocked_address"),
        ("https://[::ffff:10.0.0.1]/", "blocked_address"),
    ],
)
async def test_ssrf_rejects_url_shapes_before_or_without_trusting_dns(
    url: str, reason: str
) -> None:
    async def never(host: str, port: int) -> Sequence[str]:
        raise AssertionError(f"resolver called for IP literal or rejected URL: {host}:{port}")

    with pytest.raises(SsrfBlockedError) as err:
        await resolve_target(url, never)
    assert err.value.reason == reason


@pytest.mark.unit
@pytest.mark.asyncio
async def test_ssrf_integer_form_hosts_are_judged_by_what_the_resolver_returns() -> None:
    # getaddrinfo("2130706433") yields 127.0.0.1; the guard checks the answer, not the spelling.
    with pytest.raises(SsrfBlockedError):
        await resolve_target("https://2130706433/", fixed_resolver("127.0.0.1"))


@pytest.mark.unit
@pytest.mark.asyncio
async def test_dns_rebinding_cannot_redirect_a_pinned_delivery(tmp_path: Path) -> None:
    calls = {"n": 0}

    async def rebinding(host: str, port: int) -> Sequence[str]:
        del host, port
        calls["n"] += 1
        return [PUBLIC_IP] if calls["n"] == 1 else ["127.0.0.1"]

    # Negative control: validate-then-reresolve connects to loopback on the second lookup.
    checked = (await rebinding("evil.example.com", 443))[0]
    connected = (await rebinding("evil.example.com", 443))[0]
    assert (checked, connected) == (PUBLIC_IP, "127.0.0.1")

    calls["n"] = 0
    conn = open_db(tmp_path)
    add_event(conn, 1)
    transport = ScriptedTransport(TransportResponse(200))
    engine = make_engine(conn, transport, resolver=rebinding)
    (result,) = await engine.run_once(NOW_US)
    assert result.outcome == "delivered"
    assert calls["n"] == 1  # resolved exactly once per attempt
    assert transport.calls[0][0].ip == PUBLIC_IP  # the transport was told to dial the vetted IP


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_blocked_destination_is_a_failed_attempt_with_no_request_sent(
    tmp_path: Path,
) -> None:
    conn = open_db(tmp_path)
    add_event(conn, 1)
    transport = ScriptedTransport()
    engine = make_engine(conn, transport, resolver=fixed_resolver("169.254.169.254"))
    (result,) = await engine.run_once(NOW_US)
    assert (result.outcome, transport.calls) == ("retry", [])
    assert conn.execute("SELECT last_error FROM outbox").fetchone()[0] == "ssrf:blocked_address"


# ---------------------------------------------------------------------------------------------
# Outbox atomicity, claiming, leases, fencing
# ---------------------------------------------------------------------------------------------


def counts(path: Path) -> tuple[int, int]:
    other = sqlite3.connect(str(path / "outbox.db"))
    try:
        orders = int(other.execute("SELECT count(*) FROM orders").fetchone()[0])
        outbox = int(other.execute("SELECT count(*) FROM outbox").fetchone()[0])
    finally:
        other.close()
    return orders, outbox


@pytest.mark.unit
def test_business_row_and_outbox_row_commit_together(tmp_path: Path) -> None:
    conn = open_db(tmp_path, ("ep_1", "ep_2"))
    tracer = TracerProvider().get_tracer("t")
    place_order(
        conn, tracer, order_id="o1", amount_cents=500, endpoint_ids=["ep_1", "ep_2"], now_us=NOW_US
    )
    assert counts(tmp_path) == (1, 2)


@pytest.mark.unit
def test_a_crash_after_the_outbox_insert_leaves_neither_row(tmp_path: Path) -> None:
    conn = open_db(tmp_path)
    tracer = TracerProvider().get_tracer("t")
    with pytest.raises(RuntimeError, match="simulated crash"):
        place_order(
            conn,
            tracer,
            order_id="o1",
            amount_cents=500,
            endpoint_ids=["ep_1"],
            now_us=NOW_US,
            fail_after_outbox=True,
        )
    assert counts(tmp_path) == (0, 0)
    assert not conn.in_transaction


@pytest.mark.unit
def test_an_outbox_failure_rolls_back_the_business_row_too(tmp_path: Path) -> None:
    conn = open_db(tmp_path)
    tracer = TracerProvider().get_tracer("t")
    with pytest.raises(sqlite3.IntegrityError):  # FK violation on the outbox insert
        place_order(
            conn,
            tracer,
            order_id="o1",
            amount_cents=500,
            endpoint_ids=["ep_missing"],
            now_us=NOW_US,
        )
    assert counts(tmp_path) == (0, 0)


@pytest.mark.unit
def test_enqueue_outside_a_transaction_is_refused(tmp_path: Path) -> None:
    conn = open_db(tmp_path)
    with pytest.raises(OutboxError, match="business transaction"):
        enqueue_event(
            conn,
            msg_id="m",
            endpoint_ids=["ep_1"],
            event_type="t",
            payload=b"{}",
            now_us=0,
            carrier={},
        )
    assert counts(tmp_path) == (0, 0)


@pytest.mark.unit
def test_two_workers_claim_disjoint_rows_and_nothing_is_lost(tmp_path: Path) -> None:
    conn_a = open_db(tmp_path)
    conn_b = connect(str(tmp_path / "outbox.db"))
    for n in range(6):
        add_event(conn_a, n)
    a = claim_batch(conn_a, "A", NOW_US, limit=3, lease_us=60 * US_PER_SECOND)
    b = claim_batch(conn_b, "B", NOW_US, limit=3, lease_us=60 * US_PER_SECOND)
    assert [r.seq for r in a] == [1, 2, 3]
    assert [r.seq for r in b] == [4, 5, 6]
    assert claim_batch(conn_a, "A", NOW_US, limit=3, lease_us=60 * US_PER_SECOND) == []


@pytest.mark.unit
def test_rows_that_are_not_due_are_not_claimed(tmp_path: Path) -> None:
    conn = open_db(tmp_path)
    add_event(conn, 1, at_us=NOW_US + 10 * US_PER_SECOND)
    assert claim_batch(conn, "A", NOW_US, limit=5, lease_us=US_PER_SECOND) == []
    assert (
        len(claim_batch(conn, "A", NOW_US + 10 * US_PER_SECOND, limit=5, lease_us=US_PER_SECOND))
        == 1
    )


@pytest.mark.unit
def test_an_expired_lease_is_reclaimed_and_the_stale_worker_is_fenced_out(tmp_path: Path) -> None:
    conn_a = open_db(tmp_path)
    conn_b = connect(str(tmp_path / "outbox.db"))
    add_event(conn_a, 1)
    lease = 60 * US_PER_SECOND
    (row,) = claim_batch(conn_a, "A", NOW_US, limit=1, lease_us=lease)
    assert claim_batch(conn_b, "B", NOW_US + lease - 1, limit=1, lease_us=lease) == []
    (stolen,) = claim_batch(conn_b, "B", NOW_US + lease, limit=1, lease_us=lease)
    assert stolen.seq == row.seq
    stale = finish_row(
        conn_a, row.seq, "A", state="delivered", attempts=1, next_attempt_us=0, error=None
    )
    assert stale is False
    assert row_state(conn_a, "msg_1")[0] == "pending"
    assert finish_row(
        conn_b, row.seq, "B", state="delivered", attempts=1, next_attempt_us=0, error=None
    )
    assert row_state(conn_a, "msg_1")[0] == "delivered"


# ---------------------------------------------------------------------------------------------
# Retry policy and status handling
# ---------------------------------------------------------------------------------------------


@pytest.mark.unit
def test_schedule_matches_the_standard_webhooks_example_and_totals_75h35m05s() -> None:
    assert SCHEDULE_S == (5, 300, 1800, 7200, 18000, 36000, 50400, 72000, 86400)
    assert sum(SCHEDULE_S) == 75 * 3600 + 35 * 60 + 5


@pytest.mark.unit
def test_delay_is_jittered_within_twenty_percent_and_exhausts_after_ten_attempts() -> None:
    rng = random.Random(1)  # noqa: S311
    for attempt, base in enumerate(SCHEDULE_S, start=1):
        delay = next_delay_s(attempt, rng)
        assert delay is not None
        assert 0.8 * base - 1 <= delay <= 1.2 * base + 1
    assert next_delay_s(len(SCHEDULE_S) + 1, rng) is None


@pytest.mark.unit
def test_retry_after_raises_the_floor_and_is_capped() -> None:
    rng = random.Random(1)  # noqa: S311
    assert next_delay_s(1, rng, retry_after_s=7200) == 7200
    assert parse_retry_after("120") == 120
    assert parse_retry_after("999999999") == RETRY_AFTER_CAP_S
    assert parse_retry_after("Fri, 31 Dec 1999 23:59:59 GMT") == 0
    assert parse_retry_after("-5") == 0
    assert parse_retry_after(None) == 0


@pytest.mark.unit
@pytest.mark.parametrize(
    ("status", "verdict"),
    [(200, Verdict.DELIVERED), (204, Verdict.DELIVERED), (299, Verdict.DELIVERED),
     (301, Verdict.RETRY), (307, Verdict.RETRY), (404, Verdict.RETRY), (410, Verdict.GONE),
     (429, Verdict.RETRY), (500, Verdict.RETRY), (502, Verdict.RETRY), (504, Verdict.RETRY),
     (None, Verdict.RETRY)],
)  # fmt: skip
def test_status_classification(status: int | None, verdict: Verdict) -> None:
    assert classify(status) is verdict


@pytest.mark.unit
@pytest.mark.asyncio
async def test_full_schedule_then_dead_letter_with_stable_message_id(tmp_path: Path) -> None:
    conn = open_db(tmp_path)
    add_event(conn, 1)
    transport = ScriptedTransport(*[TransportResponse(500)] * 10)
    engine = make_engine(conn, transport)
    now_us = NOW_US
    outcomes: list[str] = []
    for attempt in range(1, 11):
        (result,) = await engine.run_once(now_us)
        outcomes.append(result.outcome)
        if result.next_attempt_us is not None:
            base = SCHEDULE_S[attempt - 1] * US_PER_SECOND
            assert (
                0.8 * base - US_PER_SECOND
                <= result.next_attempt_us - now_us
                <= 1.2 * base + US_PER_SECOND
            )
            now_us = result.next_attempt_us
    assert outcomes == ["retry"] * 9 + ["dead"]
    assert row_state(conn, "msg_1")[:2] == ("dead", 10)
    assert {c[1]["webhook-id"] for c in transport.calls} == {"msg_1"}
    assert len({c[1]["webhook-timestamp"] for c in transport.calls}) == 10
    assert await engine.run_once(now_us + 10**12) == []  # nothing left to claim


@pytest.mark.unit
@pytest.mark.asyncio
async def test_retry_after_on_429_delays_the_next_attempt_and_timeouts_are_failures(
    tmp_path: Path,
) -> None:
    conn = open_db(tmp_path)
    add_event(conn, 1)
    transport = ScriptedTransport(
        TransportResponse(429, {"Retry-After": "7200"}),
        httpx.ConnectError("boom"),
        TransportResponse(200),
    )
    engine = make_engine(conn, transport)
    (first,) = await engine.run_once(NOW_US)
    assert first.next_attempt_us == NOW_US + 7200 * US_PER_SECOND
    (second,) = await engine.run_once(first.next_attempt_us or 0)
    assert second.outcome == "retry"
    assert conn.execute("SELECT last_error FROM outbox").fetchone()[0] == "transport:ConnectError"
    (third,) = await engine.run_once(second.next_attempt_us or 0)
    assert third.outcome == "delivered"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_410_gone_disables_the_endpoint_and_later_rows_are_never_sent(tmp_path: Path) -> None:
    conn = open_db(tmp_path)
    add_event(conn, 1)
    add_event(conn, 2)
    transport = ScriptedTransport(TransportResponse(410))
    engine = make_engine(conn, transport)
    results = await engine.run_once(NOW_US)
    assert [r.outcome for r in results] == ["gone", "disabled"]
    assert len(transport.calls) == 1
    assert conn.execute("SELECT disabled FROM endpoints").fetchone()[0] == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_redirects_are_failures_and_never_followed(tmp_path: Path) -> None:
    conn = open_db(tmp_path)
    add_event(conn, 1)
    transport = ScriptedTransport(TransportResponse(307, {"Location": "https://169.254.169.254/"}))
    engine = make_engine(conn, transport)
    (result,) = await engine.run_once(NOW_US)
    assert result.outcome == "retry"
    assert len(transport.calls) == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_a_gcra_denial_defers_the_row_without_consuming_an_attempt(tmp_path: Path) -> None:
    conn = open_db(tmp_path)
    for n in range(3):
        add_event(conn, n)
    transport = ScriptedTransport()
    engine = make_engine(
        conn, transport, limiter=GcraLimiter(rate=1, period_us=US_PER_SECOND, burst=2)
    )
    results = await engine.run_once(NOW_US)
    assert [r.outcome for r in results] == ["delivered", "delivered", "rate_limited"]
    assert len(transport.calls) == 2
    assert row_state(conn, "msg_2") == ("pending", 0, NOW_US + US_PER_SECOND)
    (later,) = await engine.run_once(NOW_US + US_PER_SECOND)
    assert later.outcome == "delivered"


# ---------------------------------------------------------------------------------------------
# Receiver, end to end, idempotency
# ---------------------------------------------------------------------------------------------


def receiver_for(
    provider: TracerProvider | None = None,
    http_keys: Mapping[str, TrustedKey] | None = None,
) -> tuple[ReceiverState, RecordingAsgi]:
    state = ReceiverState(now=NOW)
    app = make_receiver(
        state,
        (provider or TracerProvider()).get_tracer("rx"),
        hmac_secrets=[SECRET],
        http_keys=http_keys,
    )
    return state, RecordingAsgi(app)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_end_to_end_delivery_is_verified_and_a_redelivery_is_processed_once(
    tmp_path: Path,
) -> None:
    conn = open_db(tmp_path)
    add_event(conn, 1)
    state, rx = receiver_for()
    engine = make_engine(conn, rx)
    (first,) = await engine.run_once(NOW_US)
    assert first.outcome == "delivered"
    assert state.processed == ["msg_1"]
    # Crash after the 2xx but before the row was marked delivered: the row comes back.
    conn.execute(
        "UPDATE outbox SET state = 'pending', attempts = 0, next_attempt_us = ?",
        (NOW_US + 5 * US_PER_SECOND,),
    )
    state.now = NOW + 5
    (second,) = await engine.run_once(NOW_US + 5 * US_PER_SECOND)
    assert second.outcome == "delivered"
    assert state.processed == ["msg_1"]  # same webhook-id, handled once
    assert rx.headers[0]["webhook-id"] == rx.headers[1]["webhook-id"]
    assert rx.headers[0]["webhook-timestamp"] != rx.headers[1]["webhook-timestamp"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_receiver_rejects_tampered_reserialized_stale_and_unsigned_requests() -> None:
    state = ReceiverState(now=NOW)
    app = make_receiver(state, TracerProvider().get_tracer("rx"), hmac_secrets=[SECRET])
    body = b'{"a":1}'
    good = webhook_headers(SigningKeys("ep_1", (SECRET,)), "msg_1", NOW, body)
    async with httpx.AsyncClient(
        transport=httpx.ASGITransport(app=app), base_url="http://test"
    ) as client:

        async def post(content: bytes, headers: dict[str, str]) -> httpx.Response:
            return await client.post("/hooks", content=content, headers=headers)

        assert (await post(body, good)).status_code == 200
        reserialized = json.dumps(json.loads(body)).encode()  # b'{"a": 1}'
        assert reserialized != body
        assert (await post(reserialized, good)).json() == {"error": "no_valid_signature"}
        assert (await post(b'{"a":2}', good)).status_code == 400
        stale = webhook_headers(SigningKeys("ep_1", (SECRET,)), "msg_2", NOW - 1000, body)
        assert (await post(body, stale)).json() == {"error": "outside_tolerance"}
        assert (await post(body, {})).json() == {"error": "missing_header"}
    assert state.processed == ["msg_1"]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_engine_dual_signs_with_rfc9421_and_the_receiver_verifies_both(
    tmp_path: Path,
) -> None:
    conn = open_db(tmp_path)
    add_event(conn, 1)
    state, rx = receiver_for(http_keys={"k1": TrustedKey("ed25519", ed25519_public=ED_PUB)})
    engine = make_engine(conn, rx, http_signature=("k1", ED_KEY))
    (result,) = await engine.run_once(NOW_US)
    assert (result.outcome, state.processed) == ("delivered", ["msg_1"])
    sent = rx.headers[0]
    assert sent["signature-input"].startswith('sig1=("@method" "@authority" "@path"')
    assert sent["content-digest"].startswith("sha-256=:")
    # The same wire message with the wrong trusted key must be refused by the receiver.
    other = Ed25519PrivateKey.from_private_bytes(bytes(range(1, 33))).public_key()
    state2, rx2 = receiver_for(http_keys={"k1": TrustedKey("ed25519", ed25519_public=other)})
    conn.execute(
        "UPDATE outbox SET state = 'pending', attempts = 0, next_attempt_us = ?", (NOW_US,)
    )
    engine2 = make_engine(conn, rx2, http_signature=("k1", ED_KEY))
    (rejected,) = await engine2.run_once(NOW_US)
    assert (rejected.outcome, rejected.status, state2.processed) == ("retry", 400, [])


# ---------------------------------------------------------------------------------------------
# W3C Trace Context and OpenTelemetry
# ---------------------------------------------------------------------------------------------


def spans_by_name(exporter: InMemorySpanExporter) -> dict[str, list[ReadableSpan]]:
    out: dict[str, list[ReadableSpan]] = {}
    for span in exporter.get_finished_spans():
        out.setdefault(span.name, []).append(span)
    return out


def sid(span: ReadableSpan) -> int:
    assert span.context is not None
    return int(span.context.span_id)


def tid(span: ReadableSpan) -> int:
    assert span.context is not None
    return int(span.context.trace_id)


def attempt_of(span: ReadableSpan) -> int:
    value = (span.attributes or {})["webhook.attempt"]
    assert isinstance(value, int)
    return value


def parent_id(span: ReadableSpan) -> int | None:
    return span.parent.span_id if span.parent is not None else None


@pytest.mark.unit
@pytest.mark.asyncio
async def test_one_unbroken_trace_tree_from_the_order_to_the_receiver(tmp_path: Path) -> None:
    provider, exporter = make_tracing()
    conn = open_db(tmp_path)
    place_order(
        conn,
        provider.get_tracer("api"),
        order_id="o1",
        amount_cents=100,
        endpoint_ids=["ep_1"],
        now_us=NOW_US,
    )
    _, rx = receiver_for(provider)
    engine = make_engine(conn, rx, provider=provider)
    (result,) = await engine.run_once(NOW_US + 3_000_000)  # relay runs later, outside the request
    assert result.outcome == "delivered"
    spans = spans_by_name(exporter)
    order, process, send, receive = (
        spans[n][0] for n in ("order.place", "outbox.process", "webhook.send", "webhook.receive")
    )
    assert len({tid(s) for s in (order, process, send, receive)}) == 1
    assert parent_id(process) == sid(order)
    assert parent_id(send) == sid(process)
    assert parent_id(receive) == sid(send)
    assert [process.kind, send.kind, receive.kind] == [
        SpanKind.CONSUMER,
        SpanKind.CLIENT,
        SpanKind.SERVER,
    ]
    assert [link.context.span_id for link in process.links] == [sid(order)]
    assert f"{tid(order):032x}" == result.trace_id
    # opentelemetry-sdk 1.45.2 also sets the Trace Context Level 2 random-trace-id bit (0x02).
    assert rx.headers[0]["traceparent"] == f"00-{tid(send):032x}-{sid(send):016x}-03"
    flags = int(rx.headers[0]["traceparent"].rsplit("-", 1)[1], 16)
    assert (flags & 0x01, flags & 0x02) == (0x01, 0x02)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_retries_are_sibling_attempts_under_the_same_creation_context(tmp_path: Path) -> None:
    provider, exporter = make_tracing()
    conn = open_db(tmp_path)
    place_order(
        conn,
        provider.get_tracer("api"),
        order_id="o1",
        amount_cents=100,
        endpoint_ids=["ep_1"],
        now_us=NOW_US,
    )
    engine = make_engine(
        conn, ScriptedTransport(TransportResponse(503), TransportResponse(200)), provider=provider
    )
    (first,) = await engine.run_once(NOW_US)
    await engine.run_once(first.next_attempt_us or 0)
    spans = spans_by_name(exporter)
    order = spans["order.place"][0]
    attempts = sorted(spans["outbox.process"], key=attempt_of)
    assert [attempt_of(s) for s in attempts] == [1, 2]
    assert {parent_id(s) for s in attempts} == {sid(order)}
    assert {tid(s) for s in attempts} == {tid(order)}
    assert len({sid(s) for s in attempts}) == 2


@pytest.mark.unit
@pytest.mark.asyncio
async def test_an_unsampled_creation_context_stays_unsampled_but_keeps_propagating(
    tmp_path: Path,
) -> None:
    provider, exporter = make_tracing()
    conn = open_db(tmp_path)
    trace_id = "4bf92f3577b34da6a3ce929d0e0e4736"
    conn.execute("BEGIN IMMEDIATE")
    carrier = {"traceparent": f"00-{trace_id}-00f067aa0ba902b7-00"}
    enqueue_event(
        conn,
        msg_id="msg_1",
        endpoint_ids=["ep_1"],
        event_type="t",
        payload=b"{}",
        now_us=NOW_US,
        carrier=carrier,
    )
    conn.execute("COMMIT")
    transport = ScriptedTransport()
    await make_engine(conn, transport, provider=provider).run_once(NOW_US)
    assert exporter.get_finished_spans() == ()
    outbound = transport.calls[0][1]["traceparent"]
    assert outbound.startswith(f"00-{trace_id}-")
    assert outbound.endswith("-00")
    assert outbound.split("-")[2] != "00f067aa0ba902b7"  # a new parent-id was minted


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.parametrize(
    "stored",
    [
        None,
        "garbage",
        "00-" + "0" * 32 + "-00f067aa0ba902b7-01",
        "ff-" + "a" * 32 + "-" + "b" * 16 + "-01",
    ],
)
async def test_a_missing_or_invalid_stored_traceparent_starts_a_new_root(
    tmp_path: Path, stored: str | None
) -> None:
    provider, exporter = make_tracing()
    conn = open_db(tmp_path)
    conn.execute("BEGIN IMMEDIATE")
    carrier = {} if stored is None else {"traceparent": stored}
    enqueue_event(
        conn,
        msg_id="msg_1",
        endpoint_ids=["ep_1"],
        event_type="t",
        payload=b"{}",
        now_us=NOW_US,
        carrier=carrier,
    )
    conn.execute("COMMIT")
    await make_engine(conn, ScriptedTransport(), provider=provider).run_once(NOW_US)
    (process,) = spans_by_name(exporter)["outbox.process"]
    assert process.parent is None
    assert process.links == ()
