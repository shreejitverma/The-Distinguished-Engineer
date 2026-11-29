"""Capstone 5: transactional outbox, signed webhook delivery, GCRA, SSRF pinning, W3C tracing.

Everything is deterministic: time is an injected integer (microseconds or seconds), randomness is
an injected `random.Random`, DNS is an injected resolver, and the network is an injected
`Transport`.  The outbox runs on stdlib `sqlite3`; the PostgreSQL `FOR UPDATE SKIP LOCKED`
equivalent of the claim statement is kept as text in `POSTGRES_CLAIM_SQL` and is NOT executed here.
"""

from __future__ import annotations

import asyncio
import base64
import binascii
import hashlib
import hmac
import ipaddress
import re
import sqlite3
from dataclasses import dataclass, field
from enum import Enum
from typing import TYPE_CHECKING, Literal, Protocol
from urllib.parse import urlsplit

import httpx
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import (
    Ed25519PrivateKey,
    Ed25519PublicKey,
)
from opentelemetry import trace
from opentelemetry.trace import Link, SpanKind
from opentelemetry.trace.propagation.tracecontext import TraceContextTextMapPropagator
from starlette.applications import Starlette
from starlette.responses import JSONResponse
from starlette.routing import Route

if TYPE_CHECKING:
    import random
    from collections.abc import Awaitable, Callable, Iterable, Mapping, Sequence

    from starlette.requests import Request

US_PER_SECOND = 1_000_000
PROPAGATOR = TraceContextTextMapPropagator()

# ---------------------------------------------------------------------------------------------
# Standard Webhooks 1.0.0: v1 (HMAC-SHA256) and v2a (Ed25519 over SHA-256 of endpoint-bound content)
# ---------------------------------------------------------------------------------------------

MAX_SIGNATURES_PER_HEADER = 16


class WebhookVerificationError(Exception):
    """Verification failed; `reason` is a stable machine-readable code."""

    def __init__(self, reason: str) -> None:
        super().__init__(reason)
        self.reason = reason


def decode_whsec(secret: str) -> bytes:
    """`whsec_<base64>` -> key bytes; the spec requires 24 to 64 random bytes."""
    if not secret.startswith("whsec_"):
        raise ValueError("secret must start with whsec_")
    key = base64.b64decode(secret.removeprefix("whsec_"), validate=True)
    if not 24 <= len(key) <= 64:
        raise ValueError("symmetric secret must be 24 to 64 bytes")
    return key


def signed_content(
    msg_id: str, timestamp: int, payload: bytes, endpoint_id: str | None = None
) -> bytes:
    """`msg_id.timestamp.payload`, or `endpoint_id.msg_id.timestamp.payload` for v2a."""
    for part in (msg_id, endpoint_id or ""):
        if "." in part:
            raise ValueError("id fields must not contain a full stop")
    head = (
        f"{msg_id}.{timestamp}." if endpoint_id is None else f"{endpoint_id}.{msg_id}.{timestamp}."
    )
    return head.encode("ascii") + payload


def sign_v1(secret: bytes, msg_id: str, timestamp: int, payload: bytes) -> str:
    mac = hmac.new(secret, signed_content(msg_id, timestamp, payload), hashlib.sha256).digest()
    return "v1," + base64.b64encode(mac).decode("ascii")


def sign_v2a(
    key: Ed25519PrivateKey, endpoint_id: str, msg_id: str, timestamp: int, payload: bytes
) -> str:
    digest = hashlib.sha256(signed_content(msg_id, timestamp, payload, endpoint_id)).digest()
    return "v2a," + base64.b64encode(key.sign(digest)).decode("ascii")


@dataclass(frozen=True, slots=True)
class SigningKeys:
    """Current-first HMAC secrets (a rotation overlap sends both) and an optional Ed25519 key."""

    endpoint_id: str
    hmac_secrets: tuple[bytes, ...] = ()
    ed25519_key: Ed25519PrivateKey | None = None


def webhook_headers(
    keys: SigningKeys, msg_id: str, timestamp: int, payload: bytes
) -> dict[str, str]:
    signatures = [sign_v1(s, msg_id, timestamp, payload) for s in keys.hmac_secrets]
    if keys.ed25519_key is not None:
        signatures.append(sign_v2a(keys.ed25519_key, keys.endpoint_id, msg_id, timestamp, payload))
    if not signatures:
        raise ValueError("no signing key configured")
    return {
        "webhook-id": msg_id,
        "webhook-timestamp": str(timestamp),
        "webhook-signature": " ".join(signatures),
    }


def verify_webhook(
    headers: Mapping[str, str],
    payload: bytes,
    *,
    now: int,
    tolerance_s: int = 300,
    hmac_secrets: Sequence[bytes] = (),
    ed25519_keys: Sequence[Ed25519PublicKey] = (),
    endpoint_id: str | None = None,
) -> str:
    """Return the verified `webhook-id`, or raise `WebhookVerificationError`.

    `endpoint_id` must be the value the producer shared out of band, never one read from the
    request.  `payload` must be the raw received bytes, never a re-serialized parse.
    """
    h = {k.lower(): v for k, v in headers.items()}
    try:
        msg_id, raw_ts, raw_sig = h["webhook-id"], h["webhook-timestamp"], h["webhook-signature"]
    except KeyError as exc:
        raise WebhookVerificationError("missing_header") from exc
    if not (raw_ts.isascii() and raw_ts.isdigit() and len(raw_ts) <= 12) or "." in msg_id:
        raise WebhookVerificationError("bad_header")
    timestamp = int(raw_ts)
    if abs(now - timestamp) > tolerance_s:
        raise WebhookVerificationError("outside_tolerance")
    v1_content = signed_content(msg_id, timestamp, payload)
    v2a_digest = (
        hashlib.sha256(signed_content(msg_id, timestamp, payload, endpoint_id)).digest()
        if endpoint_id is not None
        else None
    )
    for token in raw_sig.split(" ")[:MAX_SIGNATURES_PER_HEADER]:
        version, _, b64 = token.partition(",")
        try:
            sig = base64.b64decode(b64, validate=True)
        except (binascii.Error, ValueError):
            continue
        if version == "v1":
            for secret in hmac_secrets:
                expected = hmac.new(secret, v1_content, hashlib.sha256).digest()
                if hmac.compare_digest(expected, sig):
                    return msg_id
        elif version == "v2a" and v2a_digest is not None:
            for public in ed25519_keys:
                try:
                    public.verify(sig, v2a_digest)
                except InvalidSignature:
                    continue
                return msg_id
    raise WebhookVerificationError("no_valid_signature")


# ---------------------------------------------------------------------------------------------
# RFC 9421 HTTP Message Signatures (subset: bare string component names, no component parameters)
# ---------------------------------------------------------------------------------------------

DERIVED = frozenset({"@method", "@authority", "@path", "@target-uri"})
_DEFAULT_PORT = {"https": ":443", "http": ":80"}
_PARAMS_RE = re.compile(r";(?P<k>[a-z][a-z0-9_.*-]*)=(?P<v>\d+|\"[^\"\\]*\")")
_MEMBER_RE = re.compile(r"^\((?P<items>(?:\"[^\"\\]+\"(?: \"[^\"\\]+\")*)?)\)(?P<params>(?:;.*)?)$")


class SignatureInputError(Exception):
    def __init__(self, reason: str) -> None:
        super().__init__(reason)
        self.reason = reason


@dataclass(frozen=True, slots=True)
class MessageView:
    """The parts of a request RFC 9421 can cover; `target` is the raw path plus query."""

    method: str
    scheme: str
    authority: str
    target: str
    headers: Mapping[str, str]
    body: bytes = b""


@dataclass(frozen=True, slots=True)
class TrustedKey:
    alg: Literal["ed25519", "hmac-sha256"]
    ed25519_public: Ed25519PublicKey | None = None
    hmac_secret: bytes | None = None


@dataclass(frozen=True, slots=True)
class VerifiedSignature:
    keyid: str
    created: int
    components: tuple[str, ...]


def combine_headers(raw: Iterable[tuple[bytes, bytes]]) -> dict[str, str]:
    """RFC 9421 Section 2.1: repeated fields combine with a comma and one space."""
    out: dict[str, list[str]] = {}
    for name, value in raw:
        out.setdefault(name.decode("latin-1").lower(), []).append(value.decode("latin-1").strip())
    return {k: ", ".join(v) for k, v in out.items()}


def content_digest(body: bytes, alg: str = "sha-256") -> str:
    """RFC 9530 Section 2: a Dictionary member with a Byte Sequence value."""
    algs = {"sha-256": hashlib.sha256, "sha-512": hashlib.sha512}
    return f"{alg}=:{base64.b64encode(algs[alg](body).digest()).decode('ascii')}:"


def _content_digest_matches(header: str, body: bytes) -> bool:
    for member in header.split(","):
        name, _, value = member.strip().partition("=")
        if name in {"sha-256", "sha-512"} and value == content_digest(body, name).partition("=")[2]:
            return True
    return False


def derive_component(msg: MessageView, name: str) -> str:
    """Component value per RFC 9421 Section 2.1 and 2.2.1 to 2.2.6; raises if unavailable."""
    if name == "@method":
        return msg.method
    if name == "@authority":
        authority = msg.authority.lower()
        return authority.removesuffix(_DEFAULT_PORT.get(msg.scheme, "\0"))
    path = msg.target.partition("?")[0] or "/"
    if name == "@path":
        return path
    if name == "@target-uri":
        return f"{msg.scheme}://{derive_component(msg, '@authority')}{msg.target}"
    if name.startswith("@"):
        raise SignatureInputError("unknown_derived_component")
    if name not in msg.headers:
        raise SignatureInputError("component_missing")
    return msg.headers[name].strip()


def signature_params(
    components: Sequence[str], *, created: int, keyid: str, expires: int | None = None
) -> str:
    """The `@signature-params` value; also the `Signature-Input` member value (Section 2.3)."""
    inner = " ".join(f'"{c}"' for c in components)
    out = f"({inner});created={created}"
    if expires is not None:
        out += f";expires={expires}"
    return out + f';keyid="{keyid}"'


def signature_base(msg: MessageView, components: Sequence[str], params: str) -> bytes:
    """Section 2.5: one line per component, then the signature parameters line, no final LF."""
    if len(set(components)) != len(components):
        raise SignatureInputError("duplicate_component")
    lines = [f'"{c}": {derive_component(msg, c)}' for c in components]
    lines.append(f'"@signature-params": {params}')
    base = "\n".join(lines)
    if not base.isascii():
        raise SignatureInputError("non_ascii")
    return base.encode("ascii")


def sign_message(
    msg: MessageView,
    components: Sequence[str],
    *,
    key: Ed25519PrivateKey | bytes,
    keyid: str,
    created: int,
    label: str = "sig1",
    expires: int | None = None,
) -> dict[str, str]:
    """Return `signature-input` and `signature` header values for one label (Sections 3.1, 4)."""
    params = signature_params(components, created=created, keyid=keyid, expires=expires)
    base = signature_base(msg, components, params)
    if isinstance(key, Ed25519PrivateKey):
        sig = key.sign(base)
    else:
        sig = hmac.new(key, base, hashlib.sha256).digest()
    return {
        "signature-input": f"{label}={params}",
        "signature": f"{label}=:{base64.b64encode(sig).decode('ascii')}:",
    }


def _split_dictionary(value: str) -> dict[str, str]:
    """Split a Dictionary field into label -> raw member value, honouring quotes and parens."""
    members: dict[str, str] = {}
    depth, quoted, start = 0, False, 0
    pieces: list[str] = []
    for i, ch in enumerate(value):
        if ch == '"':
            quoted = not quoted
        elif not quoted and ch == "(":
            depth += 1
        elif not quoted and ch == ")":
            depth -= 1
        elif not quoted and depth == 0 and ch == ",":
            pieces.append(value[start:i])
            start = i + 1
    pieces.append(value[start:])
    for piece in pieces:
        label, eq, rest = piece.strip().partition("=")
        if not eq or not label or label in members:
            raise SignatureInputError("malformed_dictionary")
        members[label] = rest
    return members


def verify_message(
    msg: MessageView,
    *,
    label: str,
    keys: Mapping[str, TrustedKey],
    required: frozenset[str],
    now: int,
    max_age_s: int = 300,
) -> VerifiedSignature:
    """Section 3.2 verification plus the application policy of Section 3.2.1."""
    try:
        inputs = _split_dictionary(msg.headers["signature-input"])
        sigs = _split_dictionary(msg.headers["signature"])
        params = inputs[label]
        raw_sig = sigs[label]
    except KeyError as exc:
        raise SignatureInputError("missing_signature") from exc
    member = _MEMBER_RE.match(params)
    if member is None:
        raise SignatureInputError("unsupported_input")
    components = tuple(re.findall(r'"([^"]+)"', member["items"]))
    meta = {m["k"]: m["v"].strip('"') for m in _PARAMS_RE.finditer(member["params"])}
    if member["params"] != "".join(m.group(0) for m in _PARAMS_RE.finditer(member["params"])):
        raise SignatureInputError("unsupported_parameter")
    if not required <= set(components):
        raise SignatureInputError("insufficient_coverage")
    if "keyid" not in meta or "created" not in meta:
        raise SignatureInputError("missing_parameter")
    key = keys.get(meta["keyid"])
    if key is None:
        raise SignatureInputError("unknown_key")
    if "alg" in meta and meta["alg"] != key.alg:
        raise SignatureInputError("algorithm_mismatch")
    created = int(meta["created"])
    if now - created > max_age_s or created - now > max_age_s:
        raise SignatureInputError("stale_signature")
    if "expires" in meta and int(meta["expires"]) <= now:
        raise SignatureInputError("expired_signature")
    if not (raw_sig.startswith(":") and raw_sig.endswith(":")):
        raise SignatureInputError("malformed_signature")
    try:
        sig = base64.b64decode(raw_sig[1:-1], validate=True)
    except (binascii.Error, ValueError) as exc:
        raise SignatureInputError("malformed_signature") from exc
    base = signature_base(msg, components, params)
    if key.alg == "ed25519" and key.ed25519_public is not None:
        try:
            key.ed25519_public.verify(sig, base)
        except InvalidSignature as exc:
            raise SignatureInputError("bad_signature") from exc
    elif key.alg == "hmac-sha256" and key.hmac_secret is not None:
        if not hmac.compare_digest(hmac.new(key.hmac_secret, base, hashlib.sha256).digest(), sig):
            raise SignatureInputError("bad_signature")
    else:
        raise SignatureInputError("key_material_mismatch")
    if "content-digest" in components and not _content_digest_matches(
        msg.headers["content-digest"], msg.body
    ):
        raise SignatureInputError("digest_mismatch")
    return VerifiedSignature(meta["keyid"], created, components)


# ---------------------------------------------------------------------------------------------
# GCRA (ATM Forum TM 4.0 virtual scheduling), integer microseconds, one TAT per endpoint
# ---------------------------------------------------------------------------------------------


@dataclass(frozen=True, slots=True)
class GcraDecision:
    allowed: bool
    retry_after_us: int


@dataclass(slots=True)
class GcraLimiter:
    """`rate` requests per `period_us`, at most `burst` back to back, per key."""

    rate: int
    period_us: int
    burst: int
    _tat: dict[str, int] = field(default_factory=lambda: {}, init=False)

    def check(self, key: str, now_us: int, cost: int = 1) -> GcraDecision:
        interval = self.period_us // self.rate
        tat = max(self._tat.get(key, now_us), now_us)
        new_tat = tat + cost * interval
        allow_at = new_tat - self.burst * interval
        if now_us < allow_at:
            return GcraDecision(False, allow_at - now_us)
        self._tat[key] = new_tat
        return GcraDecision(True, 0)


# ---------------------------------------------------------------------------------------------
# SSRF guard: resolve once, validate every answer, pin the connection to the validated IP
# ---------------------------------------------------------------------------------------------

BLOCKED_NETWORKS = tuple(
    ipaddress.ip_network(n)
    for n in (
        "0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16",
        "172.16.0.0/12", "192.0.0.0/24", "192.0.2.0/24", "192.88.99.0/24", "192.168.0.0/16",
        "198.18.0.0/15", "198.51.100.0/24", "203.0.113.0/24", "224.0.0.0/4", "240.0.0.0/4",
        "::/128", "::1/128", "64:ff9b:1::/48", "100::/64", "100:0:0:1::/64", "2001::/23",
        "2001:db8::/32",
        "2002::/16", "3fff::/20", "5f00::/16", "fc00::/7", "fe80::/10", "ff00::/8",
    )
)  # fmt: skip
NAT64 = ipaddress.ip_network("64:ff9b::/96")


class SsrfBlockedError(Exception):
    def __init__(self, reason: str) -> None:
        super().__init__(reason)
        self.reason = reason


def address_is_blocked(raw: str) -> bool:
    """True for anything outside the globally routable space, including embedded IPv4."""
    ip = ipaddress.ip_address(raw)
    if isinstance(ip, ipaddress.IPv6Address):
        if ip.ipv4_mapped is not None:
            return address_is_blocked(str(ip.ipv4_mapped))
        if ip in NAT64:
            return address_is_blocked(str(ipaddress.IPv4Address(int(ip) & 0xFFFFFFFF)))
        if ip.is_unspecified or ip.is_loopback:
            return True
    return any(ip in net for net in BLOCKED_NETWORKS if net.version == ip.version)


@dataclass(frozen=True, slots=True)
class PinnedTarget:
    """Connect to `ip`, send `Host: host`, verify TLS against `host`, never re-resolve."""

    ip: str
    host: str
    port: int
    path_query: str


async def resolve_target(
    url: str,
    resolver: Callable[[str, int], Awaitable[Sequence[str]]],
    *,
    ports: Sequence[int] = (443,),
) -> PinnedTarget:
    parts = urlsplit(url)
    if parts.scheme != "https":
        raise SsrfBlockedError("scheme")
    if parts.username is not None or parts.password is not None:
        raise SsrfBlockedError("userinfo")
    host = (parts.hostname or "").rstrip(".").lower()
    if not host or not host.isascii():
        raise SsrfBlockedError("host")
    port = parts.port or 443
    if port not in ports:
        raise SsrfBlockedError("port")
    try:
        literal = [str(ipaddress.ip_address(host))]
    except ValueError:
        literal = []
    answers = literal or list(await resolver(host, port))
    if not answers:
        raise SsrfBlockedError("no_addresses")
    for answer in answers:
        if address_is_blocked(answer):
            raise SsrfBlockedError("blocked_address")
    target = parts.path or "/"
    return PinnedTarget(answers[0], host, port, target + (f"?{parts.query}" if parts.query else ""))


# ---------------------------------------------------------------------------------------------
# Retry policy (Standard Webhooks 1.0.0 example schedule) and status classification
# ---------------------------------------------------------------------------------------------

SCHEDULE_S = (5, 300, 1_800, 7_200, 18_000, 36_000, 50_400, 72_000, 86_400)
RETRY_AFTER_CAP_S = 86_400


class Verdict(Enum):
    DELIVERED = "delivered"
    RETRY = "retry"
    GONE = "gone"


def classify(status: int | None) -> Verdict:
    """2xx delivered; 410 disables the endpoint; everything else, including 3xx, is a retry."""
    if status is not None and 200 <= status <= 299:
        return Verdict.DELIVERED
    if status == 410:
        return Verdict.GONE
    return Verdict.RETRY


def parse_retry_after(value: str | None) -> int:
    """Delay-seconds only (RFC 9110 Section 10.2.3); HTTP-date is ignored, result is capped."""
    if value is None or not (value.isascii() and value.isdigit()):
        return 0
    return min(int(value), RETRY_AFTER_CAP_S)


def next_delay_s(
    attempts_made: int, rng: random.Random, retry_after_s: int = 0, jitter: float = 0.2
) -> int | None:
    """Seconds until the next attempt, or None when the schedule is exhausted (dead letter)."""
    if attempts_made > len(SCHEDULE_S):
        return None
    base = SCHEDULE_S[attempts_made - 1]
    jittered = int(base * (1 + rng.uniform(-jitter, jitter)))
    return max(jittered, retry_after_s)


# ---------------------------------------------------------------------------------------------
# The outbox: same-transaction insert, lease-based claim, fenced completion
# ---------------------------------------------------------------------------------------------

SCHEMA = """
CREATE TABLE IF NOT EXISTS endpoints(
  id TEXT PRIMARY KEY, url TEXT NOT NULL, disabled INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS orders(
  id TEXT PRIMARY KEY, amount_cents INTEGER NOT NULL CHECK(amount_cents > 0));
CREATE TABLE IF NOT EXISTS outbox(
  seq INTEGER PRIMARY KEY AUTOINCREMENT,
  msg_id TEXT NOT NULL, endpoint_id TEXT NOT NULL REFERENCES endpoints(id),
  event_type TEXT NOT NULL, payload BLOB NOT NULL, traceparent TEXT, tracestate TEXT,
  state TEXT NOT NULL DEFAULT 'pending'
    CHECK(state IN ('pending', 'delivered', 'dead', 'disabled')),
  attempts INTEGER NOT NULL DEFAULT 0, next_attempt_us INTEGER NOT NULL,
  lease_owner TEXT, lease_expires_us INTEGER NOT NULL DEFAULT 0, last_error TEXT,
  UNIQUE(msg_id, endpoint_id));
CREATE INDEX IF NOT EXISTS outbox_ready ON outbox(next_attempt_us, seq) WHERE state = 'pending';
"""

CLAIM_SQL = """
UPDATE outbox SET lease_owner = :worker, lease_expires_us = :lease_until
WHERE seq IN (
  SELECT seq FROM outbox
  WHERE state = 'pending' AND next_attempt_us <= :now AND lease_expires_us <= :now
  ORDER BY next_attempt_us, seq LIMIT :limit)
RETURNING seq, msg_id, endpoint_id, event_type, payload, traceparent, tracestate, attempts
"""

# Not executed in this lab (SQLite has no row-level locks).  The PostgreSQL form of the claim:
POSTGRES_CLAIM_SQL = """
WITH batch AS (
  SELECT seq FROM outbox
  WHERE state = 'pending' AND next_attempt_us <= $1 AND lease_expires_us <= $1
  ORDER BY next_attempt_us, seq LIMIT $2
  FOR UPDATE SKIP LOCKED)
UPDATE outbox SET lease_owner = $3, lease_expires_us = $4
FROM batch WHERE outbox.seq = batch.seq
RETURNING outbox.*
"""


HTTP_REQUIRED = frozenset({"@method", "@authority", "@path", "content-digest", "webhook-id"})


class OutboxError(Exception):
    pass


def connect(path: str) -> sqlite3.Connection:
    """Autocommit mode so every transaction boundary in this module is an explicit BEGIN."""
    conn = sqlite3.connect(path, isolation_level=None, timeout=5.0)
    conn.execute("PRAGMA foreign_keys = ON")
    conn.executescript(SCHEMA)
    return conn


@dataclass(frozen=True, slots=True)
class OutboxRow:
    seq: int
    msg_id: str
    endpoint_id: str
    event_type: str
    payload: bytes
    traceparent: str | None
    tracestate: str | None
    attempts: int


def enqueue_event(
    conn: sqlite3.Connection,
    *,
    msg_id: str,
    endpoint_ids: Sequence[str],
    event_type: str,
    payload: bytes,
    now_us: int,
    carrier: Mapping[str, str],
) -> None:
    """Insert one row per endpoint inside the caller's open transaction; never commits."""
    if not conn.in_transaction:
        raise OutboxError("enqueue_event must run inside the business transaction")
    for endpoint_id in endpoint_ids:
        conn.execute(
            "INSERT INTO outbox(msg_id, endpoint_id, event_type, payload, traceparent, tracestate,"
            " next_attempt_us) VALUES (?, ?, ?, ?, ?, ?, ?)",
            (msg_id, endpoint_id, event_type, payload, carrier.get("traceparent"),
             carrier.get("tracestate"), now_us),
        )  # fmt: skip


def place_order(
    conn: sqlite3.Connection,
    tracer: trace.Tracer,
    *,
    order_id: str,
    amount_cents: int,
    endpoint_ids: Sequence[str],
    now_us: int,
    fail_after_outbox: bool = False,
) -> None:
    """Business write and outbox write in one transaction; the span is the creation context."""
    with tracer.start_as_current_span("order.place", kind=SpanKind.PRODUCER):
        carrier: dict[str, str] = {}
        PROPAGATOR.inject(carrier)
        conn.execute("BEGIN IMMEDIATE")
        try:
            conn.execute(
                "INSERT INTO orders(id, amount_cents) VALUES (?, ?)", (order_id, amount_cents)
            )
            body = f'{{"type":"order.created","data":{{"id":"{order_id}"}}}}'.encode()
            enqueue_event(
                conn, msg_id=f"msg_{order_id}", endpoint_ids=endpoint_ids,
                event_type="order.created", payload=body, now_us=now_us, carrier=carrier,
            )  # fmt: skip
            if fail_after_outbox:
                raise RuntimeError("simulated crash between outbox insert and commit")
            conn.execute("COMMIT")
        except BaseException:
            conn.execute("ROLLBACK")
            raise


def claim_batch(
    conn: sqlite3.Connection, worker: str, now_us: int, *, limit: int, lease_us: int
) -> list[OutboxRow]:
    """Atomically lease up to `limit` due rows; expired leases are reclaimable (crash recovery)."""
    conn.execute("BEGIN IMMEDIATE")
    try:
        cur = conn.execute(
            CLAIM_SQL,
            {"worker": worker, "lease_until": now_us + lease_us, "now": now_us, "limit": limit},
        )
        rows = [OutboxRow(*r) for r in cur.fetchall()]
        conn.execute("COMMIT")
    except BaseException:
        conn.execute("ROLLBACK")
        raise
    return sorted(rows, key=lambda r: r.seq)


def finish_row(
    conn: sqlite3.Connection,
    seq: int,
    worker: str,
    *,
    state: str,
    attempts: int,
    next_attempt_us: int,
    error: str | None,
) -> bool:
    """Fenced completion: only the current lease owner may write; False means the lease was lost."""
    cur = conn.execute(
        "UPDATE outbox SET state = ?, attempts = ?, next_attempt_us = ?, last_error = ?,"
        " lease_owner = NULL, lease_expires_us = 0 WHERE seq = ? AND lease_owner = ?",
        (state, attempts, next_attempt_us, error, seq, worker),
    )
    return cur.rowcount == 1


# ---------------------------------------------------------------------------------------------
# Transport contract, the delivery engine, and an in-process ASGI receiver
# ---------------------------------------------------------------------------------------------


@dataclass(frozen=True, slots=True)
class TransportResponse:
    status: int
    headers: Mapping[str, str] = field(default_factory=lambda: {})


class Transport(Protocol):
    async def send(
        self, target: PinnedTarget, headers: Mapping[str, str], body: bytes
    ) -> TransportResponse: ...


@dataclass(frozen=True, slots=True)
class AttemptResult:
    seq: int
    outcome: str
    status: int | None
    next_attempt_us: int | None
    trace_id: str | None


@dataclass(slots=True)
class DeliveryEngine:
    conn: sqlite3.Connection
    tracer: trace.Tracer
    transport: Transport
    resolver: Callable[[str, int], Awaitable[Sequence[str]]]
    keys: SigningKeys
    limiter: GcraLimiter
    rng: random.Random
    worker: str = "worker-1"
    lease_us: int = 60 * US_PER_SECOND
    timeout_s: float = 15.0
    http_signature: tuple[str, Ed25519PrivateKey] | None = None

    async def run_once(self, now_us: int, *, limit: int = 10) -> list[AttemptResult]:
        rows = claim_batch(self.conn, self.worker, now_us, limit=limit, lease_us=self.lease_us)
        return [await self._deliver(row, now_us) for row in rows]

    async def _deliver(self, row: OutboxRow, now_us: int) -> AttemptResult:
        endpoint = self.conn.execute(
            "SELECT url, disabled FROM endpoints WHERE id = ?", (row.endpoint_id,)
        ).fetchone()
        if endpoint is None or endpoint[1]:
            finish_row(self.conn, row.seq, self.worker, state="disabled", attempts=row.attempts,
                       next_attempt_us=now_us, error="endpoint_disabled")  # fmt: skip
            return AttemptResult(row.seq, "disabled", None, None, None)
        decision = self.limiter.check(row.endpoint_id, now_us)
        if not decision.allowed:  # a throttled row is released without consuming an attempt
            retry_us = now_us + decision.retry_after_us
            finish_row(self.conn, row.seq, self.worker, state="pending", attempts=row.attempts,
                       next_attempt_us=retry_us, error="rate_limited")  # fmt: skip
            return AttemptResult(row.seq, "rate_limited", None, retry_us, None)
        carrier = {
            k: v for k, v in (("traceparent", row.traceparent), ("tracestate", row.tracestate)) if v
        }
        creation = PROPAGATOR.extract(carrier)
        creation_ctx = trace.get_current_span(creation).get_span_context()
        links = [Link(creation_ctx)] if creation_ctx.is_valid else []
        with self.tracer.start_as_current_span(
            "outbox.process", context=creation, kind=SpanKind.CONSUMER, links=links,
            attributes={"webhook.attempt": row.attempts + 1, "webhook.msg_id": row.msg_id},
        ) as process:  # fmt: skip
            trace_id = f"{process.get_span_context().trace_id:032x}"
            status, retry_after, error = await self._send(row, str(endpoint[0]), now_us)
        attempts = row.attempts + 1
        verdict = classify(status)
        if verdict is Verdict.DELIVERED:
            finish_row(self.conn, row.seq, self.worker, state="delivered", attempts=attempts,
                       next_attempt_us=now_us, error=None)  # fmt: skip
            return AttemptResult(row.seq, "delivered", status, None, trace_id)
        if verdict is Verdict.GONE:
            self.conn.execute("UPDATE endpoints SET disabled = 1 WHERE id = ?", (row.endpoint_id,))
            finish_row(self.conn, row.seq, self.worker, state="disabled", attempts=attempts,
                       next_attempt_us=now_us, error="410_gone")  # fmt: skip
            return AttemptResult(row.seq, "gone", status, None, trace_id)
        delay = next_delay_s(attempts, self.rng, retry_after)
        if delay is None:
            finish_row(self.conn, row.seq, self.worker, state="dead", attempts=attempts,
                       next_attempt_us=now_us, error=error)  # fmt: skip
            return AttemptResult(row.seq, "dead", status, None, trace_id)
        retry_us = now_us + delay * US_PER_SECOND
        finish_row(self.conn, row.seq, self.worker, state="pending", attempts=attempts,
                   next_attempt_us=retry_us, error=error)  # fmt: skip
        return AttemptResult(row.seq, "retry", status, retry_us, trace_id)

    async def _send(self, row: OutboxRow, url: str, now_us: int) -> tuple[int | None, int, str]:
        try:
            target = await resolve_target(url, self.resolver)
        except SsrfBlockedError as exc:
            return None, 0, f"ssrf:{exc.reason}"
        timestamp = now_us // US_PER_SECOND
        headers = {"content-type": "application/json"}
        headers.update(webhook_headers(self.keys, row.msg_id, timestamp, row.payload))
        with self.tracer.start_as_current_span("webhook.send", kind=SpanKind.CLIENT) as span:
            span.set_attribute("server.address", target.host)
            PROPAGATOR.inject(headers)
            if self.http_signature is not None:
                headers.update(
                    self._http_signature_headers(
                        self.http_signature, target, headers, row.payload, timestamp
                    )
                )
            try:
                async with asyncio.timeout(self.timeout_s):
                    response = await self.transport.send(target, headers, row.payload)
            except (TimeoutError, httpx.TransportError) as exc:
                span.set_status(trace.StatusCode.ERROR)
                return None, 0, f"transport:{type(exc).__name__}"
            span.set_attribute("http.response.status_code", response.status)
            if response.status >= 400:
                span.set_status(trace.StatusCode.ERROR)
            lowered = {k.lower(): v for k, v in response.headers.items()}
            return (
                response.status,
                parse_retry_after(lowered.get("retry-after")),
                f"http:{response.status}",
            )

    @staticmethod
    def _http_signature_headers(
        signer: tuple[str, Ed25519PrivateKey],
        target: PinnedTarget,
        headers: dict[str, str],
        body: bytes,
        timestamp: int,
    ) -> dict[str, str]:
        keyid, key = signer
        digest = content_digest(body)
        view = MessageView(
            "POST", "https", f"{target.host}", target.path_query,
            {**headers, "content-digest": digest},
            body,
        )  # fmt: skip
        comps = ("@method", "@authority", "@path", "content-type", "content-digest", "webhook-id")
        return {
            "content-digest": digest,
            **sign_message(view, comps, key=key, keyid=keyid, created=timestamp),
        }


class AsgiTransport:
    """Delivers into an in-process ASGI app and records the IP each request was pinned to."""

    def __init__(self, app: Starlette) -> None:
        self._app = app
        self.connected_ips: list[str] = []

    async def send(
        self, target: PinnedTarget, headers: Mapping[str, str], body: bytes
    ) -> TransportResponse:
        self.connected_ips.append(target.ip)
        transport = httpx.ASGITransport(app=self._app)
        async with httpx.AsyncClient(
            transport=transport, base_url=f"https://{target.host}"
        ) as client:
            response = await client.post(target.path_query, content=body, headers=dict(headers))
        return TransportResponse(response.status_code, dict(response.headers))


@dataclass(slots=True)
class ReceiverState:
    processed: list[str] = field(default_factory=lambda: [])
    seen: set[str] = field(default_factory=lambda: set[str]())
    now: int = 0


def make_receiver(
    state: ReceiverState,
    tracer: trace.Tracer,
    *,
    hmac_secrets: Sequence[bytes],
    ed25519_keys: Sequence[Ed25519PublicKey] = (),
    endpoint_id: str | None = None,
    http_keys: Mapping[str, TrustedKey] | None = None,
) -> Starlette:
    """Verify on the raw bytes first, then dedupe on `webhook-id`, then act."""

    async def hook(request: Request) -> JSONResponse:
        raw = await request.body()
        headers = combine_headers(request.headers.raw)
        context = PROPAGATOR.extract(headers)
        with tracer.start_as_current_span("webhook.receive", context=context, kind=SpanKind.SERVER):
            try:
                msg_id = verify_webhook(
                    headers, raw, now=state.now, hmac_secrets=hmac_secrets,
                    ed25519_keys=ed25519_keys, endpoint_id=endpoint_id,
                )  # fmt: skip
                if http_keys is not None:
                    target = (request.scope.get("raw_path") or request.url.path.encode()).decode(
                        "latin-1"
                    )
                    if request.url.query:
                        target += "?" + request.url.query
                    verify_message(
                        MessageView(
                            request.method,
                            request.url.scheme,
                            headers["host"],
                            target,
                            headers,
                            raw,
                        ),
                        label="sig1",
                        keys=http_keys,
                        now=state.now,
                        required=HTTP_REQUIRED,
                    )
            except (WebhookVerificationError, SignatureInputError) as exc:
                return JSONResponse({"error": exc.reason}, status_code=400)
            if msg_id not in state.seen:
                state.seen.add(msg_id)
                state.processed.append(msg_id)
            return JSONResponse({"ok": True})

    return Starlette(routes=[Route("/hooks", hook, methods=["POST"])])
