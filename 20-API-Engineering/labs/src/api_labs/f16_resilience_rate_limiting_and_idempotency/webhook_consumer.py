"""Receiving side of Standard Webhooks v1: raw-bytes HMAC, a replay window, and a durable inbox."""

import base64
import binascii
import hashlib
import hmac
import re
import sqlite3
import time
from collections.abc import Callable, Iterable, Sequence
from dataclasses import dataclass, field
from enum import StrEnum
from typing import Any

from fastapi import FastAPI, Request, Response
from fastapi.responses import JSONResponse
from pydantic import BaseModel

KEY_PREFIX = "whsec_"
MIN_KEY_BYTES = 24
MAX_KEY_BYTES = 64
SCHEME_V1 = "v1"
_TIMESTAMP = re.compile(r"[1-9][0-9]{0,11}")
_MESSAGE_ID = re.compile(r"[A-Za-z0-9_:-]{1,255}")
_WATCHED = frozenset({"webhook-id", "webhook-timestamp", "webhook-signature"})


class Reason(StrEnum):
    """Machine-readable rejection reasons; none of them echoes request data."""

    MISSING_HEADER = "missing_header"
    DUPLICATE_HEADER = "duplicate_header"
    BAD_MESSAGE_ID = "bad_message_id"
    BAD_TIMESTAMP = "bad_timestamp"
    STALE_TIMESTAMP = "stale_timestamp"
    FUTURE_TIMESTAMP = "future_timestamp"
    BAD_SIGNATURE = "bad_signature"
    BODY_TOO_LARGE = "body_too_large"


class Rejection(Exception):
    """A request refused before it reaches the inbox, with the status to answer."""

    def __init__(self, status: int, reason: Reason) -> None:
        super().__init__(reason.value)
        self.status = status
        self.reason = reason


def parse_signing_key(value: str) -> bytes:
    """Decode a `whsec_<base64>` key strictly; a malformed key fails at startup, no fallback."""
    if not value.startswith(KEY_PREFIX):
        raise ValueError("signing key must start with 'whsec_'")
    encoded = value[len(KEY_PREFIX) :].rstrip("=")
    if len(encoded) % 4 == 1:
        raise ValueError("signing key is not valid base64")
    try:
        key = base64.b64decode(encoded + "=" * (-len(encoded) % 4), validate=True)
    except binascii.Error as err:
        raise ValueError("signing key is not valid base64") from err
    if not MIN_KEY_BYTES <= len(key) <= MAX_KEY_BYTES:
        raise ValueError(
            f"signing key must be {MIN_KEY_BYTES}-{MAX_KEY_BYTES} bytes, got {len(key)}"
        )
    return key


def signed_content(msg_id: str, timestamp: int, body: bytes) -> bytes:
    """The exact bytes that Standard Webhooks signs: `msg_id.timestamp.` then the raw body."""
    return f"{msg_id}.{timestamp}.".encode() + body


def compute_signature(key: bytes, msg_id: str, timestamp: int, body: bytes) -> str:
    """`base64(HMAC-SHA256(key, msg_id.timestamp.body))`, the value after `v1,`."""
    mac = hmac.new(key, signed_content(msg_id, timestamp, body), hashlib.sha256).digest()
    return base64.b64encode(mac).decode("ascii")


def signature_header(keys: Sequence[bytes], msg_id: str, timestamp: int, body: bytes) -> str:
    """Producer side (used by tests): one `v1,<sig>` token per key, space delimited."""
    return " ".join(f"{SCHEME_V1},{compute_signature(k, msg_id, timestamp, body)}" for k in keys)


@dataclass(frozen=True, slots=True)
class Delivery:
    """The three `webhook-*` headers after strict parsing."""

    msg_id: str
    timestamp: int
    signatures: tuple[str, ...]


def parse_headers(pairs: Iterable[tuple[str, str]]) -> Delivery:
    """Parse application-visible header pairs, rejecting duplicates and malformed metadata."""
    seen: dict[str, str] = {}
    for name, value in pairs:
        lowered = name.lower()
        if lowered in _WATCHED:
            if lowered in seen:
                raise Rejection(400, Reason.DUPLICATE_HEADER)
            seen[lowered] = value
    msg_id = seen.get("webhook-id")
    raw_timestamp = seen.get("webhook-timestamp")
    raw_signature = seen.get("webhook-signature")
    if not msg_id or not raw_timestamp or not raw_signature:
        raise Rejection(400, Reason.MISSING_HEADER)
    if not _MESSAGE_ID.fullmatch(msg_id):
        raise Rejection(400, Reason.BAD_MESSAGE_ID)
    if not _TIMESTAMP.fullmatch(raw_timestamp):
        raise Rejection(400, Reason.BAD_TIMESTAMP)
    candidates: list[str] = []
    for token in raw_signature.split():
        scheme, _, value = token.partition(",")
        if scheme == SCHEME_V1 and value:
            candidates.append(value)
    return Delivery(msg_id, int(raw_timestamp), tuple(candidates))


@dataclass(frozen=True, slots=True)
class ReplayWindow:
    """Accepted `webhook-timestamp` range around the receiver clock."""

    past_seconds: int = 300
    future_seconds: int = 300

    def __post_init__(self) -> None:
        if self.past_seconds < 1 or self.future_seconds < 0:
            raise ValueError("past_seconds must be >= 1 and future_seconds >= 0")

    @property
    def span_seconds(self) -> int:
        """How long one captured message stays acceptable: from `T - future` to `T + past`."""
        return self.past_seconds + self.future_seconds

    def check(self, timestamp: int, now: int) -> None:
        age = now - timestamp
        if age > self.past_seconds:
            raise Rejection(403, Reason.STALE_TIMESTAMP)
        if -age > self.future_seconds:
            raise Rejection(403, Reason.FUTURE_TIMESTAMP)


def signature_matches(keys: Sequence[bytes], delivery: Delivery, body: bytes) -> bool:
    """Compare every candidate against every key in constant time, with no early exit.

    The HMAC is computed once per key, so extra candidates cost one compare each, not one HMAC.
    A non-ASCII candidate cannot equal a base64 string and would make `compare_digest` raise
    `TypeError` on `str`, so it is skipped rather than normalised.
    """
    matched = False
    for key in keys:
        expected = compute_signature(key, delivery.msg_id, delivery.timestamp, body).encode("ascii")
        for candidate in delivery.signatures:
            if candidate.isascii():
                matched |= hmac.compare_digest(expected, candidate.encode("ascii"))
    return matched


def verify(
    pairs: Iterable[tuple[str, str]],
    body: bytes,
    keys: Sequence[bytes],
    window: ReplayWindow,
    now: int,
) -> Delivery:
    """Headers -> freshness -> HMAC over the raw bytes. Nothing here parses the body."""
    delivery = parse_headers(pairs)
    window.check(delivery.timestamp, now)
    if not signature_matches(keys, delivery, body):
        raise Rejection(403, Reason.BAD_SIGNATURE)
    return delivery


def endpoint_verification_response(key: bytes, challenge: str) -> str:
    """`webhook-challenge-response` value (Standard Webhooks endpoint-verification extension)."""
    verification_key = hmac.new(key, b"wev-v1", hashlib.sha256).digest()
    mac = hmac.new(verification_key, challenge.encode(), hashlib.sha256).digest()
    return f"{SCHEME_V1},{base64.b64encode(mac).decode('ascii')}"


def github_signature_header(key: bytes, body: bytes) -> str:
    """GitHub style `X-Hub-Signature-256`: hex HMAC over the body alone, so no freshness."""
    return "sha256=" + hmac.new(key, body, hashlib.sha256).hexdigest()


def verify_github_signature(key: bytes, body: bytes, header: str) -> bool:
    expected = github_signature_header(key, body)
    return header.isascii() and hmac.compare_digest(expected.encode(), header.encode())


class Outcome(StrEnum):
    ACCEPTED = "accepted"
    DUPLICATE = "duplicate"
    CONFLICT = "conflict"


@dataclass(frozen=True, slots=True)
class InboxRow:
    source: str
    event_id: str
    body: bytes
    attempts: int


_SCHEMA = """
CREATE TABLE IF NOT EXISTS inbox (
    source      TEXT    NOT NULL,
    event_id    TEXT    NOT NULL,
    body_sha256 BLOB    NOT NULL,
    body        BLOB    NOT NULL,
    received_at INTEGER NOT NULL,
    state       TEXT    NOT NULL DEFAULT 'pending',
    attempts    INTEGER NOT NULL DEFAULT 0,
    expires_at  INTEGER,
    PRIMARY KEY (source, event_id)
) WITHOUT ROWID
"""


class Inbox:
    """Transactional inbox: the dedup record and the durable enqueue are one `INSERT`.

    A `done` row is kept through the exact retention boundary, including the last accepted
    second of the replay window when retention equals the window span.
    """

    def __init__(self, retention_seconds: int, database: str = ":memory:") -> None:
        self._retention = retention_seconds
        self._db = sqlite3.connect(database)
        self._db.execute(_SCHEMA)

    def accept(self, source: str, event_id: str, body: bytes, now: int) -> Outcome:
        digest = hashlib.sha256(body).digest()
        with self._db:
            self._db.execute(
                "DELETE FROM inbox WHERE state = 'done' AND expires_at < ?",
                (now,),
            )
            cursor = self._db.execute(
                "INSERT INTO inbox (source, event_id, body_sha256, body, received_at)"
                " VALUES (?, ?, ?, ?, ?) ON CONFLICT (source, event_id) DO NOTHING",
                (source, event_id, digest, body, now),
            )
            if cursor.rowcount == 1:
                return Outcome.ACCEPTED
            row = self._db.execute(
                "SELECT body_sha256 FROM inbox WHERE source = ? AND event_id = ?",
                (source, event_id),
            ).fetchone()
        return Outcome.DUPLICATE if hmac.compare_digest(row[0], digest) else Outcome.CONFLICT

    def process_pending(
        self, handler: Callable[[InboxRow], None], now: int, limit: int = 100
    ) -> tuple[int, int]:
        """Run `handler` over pending rows; return `(done, failed)`. A failure stays pending."""
        rows = self._db.execute(
            "SELECT source, event_id, body, attempts FROM inbox WHERE state = 'pending'"
            " ORDER BY received_at, event_id LIMIT ?",
            (limit,),
        ).fetchall()
        done = failed = 0
        for source, event_id, body, attempts in rows:
            try:
                handler(InboxRow(source, event_id, bytes(body), attempts))
            except Exception:
                with self._db:
                    self._db.execute(
                        "UPDATE inbox SET attempts = attempts + 1"
                        " WHERE source = ? AND event_id = ?",
                        (source, event_id),
                    )
                failed += 1
            else:
                with self._db:
                    self._db.execute(
                        "UPDATE inbox SET state = 'done', attempts = attempts + 1, expires_at = ?"
                        " WHERE source = ? AND event_id = ?",
                        (now + self._retention, source, event_id),
                    )
                done += 1
        return done, failed

    def state_of(self, source: str, event_id: str) -> tuple[str, int] | None:
        """`(state, attempts)` of a row, or `None` when it is absent."""
        row = self._db.execute(
            "SELECT state, attempts FROM inbox WHERE source = ? AND event_id = ?",
            (source, event_id),
        ).fetchone()
        return None if row is None else (row[0], row[1])

    def count(self) -> int:
        return int(self._db.execute("SELECT COUNT(*) FROM inbox").fetchone()[0])


@dataclass(frozen=True, slots=True)
class ConsumerConfig:
    """Receiver policy. Keys are newest first; the first one answers endpoint-verification."""

    keys: tuple[bytes, ...]
    source: str = "default"
    window: ReplayWindow = field(default_factory=ReplayWindow)
    retention_seconds: int = 7 * 24 * 3600
    max_body_bytes: int = 1_048_576

    def __post_init__(self) -> None:
        if not self.keys:
            raise ValueError("at least one signing key is required")
        if self.retention_seconds < self.window.span_seconds:
            raise ValueError(
                f"retention {self.retention_seconds}s is shorter than the replay window span "
                f"{self.window.span_seconds}s; a replay could outlive its dedup record"
            )


async def read_capped_body(request: Request, limit: int) -> bytes:
    """Read the raw body, refusing early on a declared or streamed size above `limit`.

    `Request.body()` buffers without a bound, so the cap has to be enforced on `stream()`.
    """
    declared = request.headers.get("content-length")
    if declared is not None and declared.isascii() and declared.isdigit():
        digits = declared.lstrip("0") or "0"
        cap = str(limit)
        # Length orders decimal magnitudes, and equal-length strings sort numerically.
        if (len(digits), digits) > (len(cap), cap):
            raise Rejection(413, Reason.BODY_TOO_LARGE)
    chunks: list[bytes] = []
    size = 0
    async for chunk in request.stream():
        size += len(chunk)
        if size > limit:
            raise Rejection(413, Reason.BODY_TOO_LARGE)
        chunks.append(chunk)
    return b"".join(chunks)


def create_app(
    config: ConsumerConfig, inbox: Inbox, clock: Callable[[], float] = time.time
) -> FastAPI:
    """Verify raw bytes, persist atomically, answer `202`. Processing happens elsewhere."""
    app = FastAPI(title="Webhook consumer")

    @app.post("/webhook")
    async def receive(request: Request) -> Response:
        challenge = request.headers.get("webhook-challenge")
        if challenge is not None:
            answer = endpoint_verification_response(config.keys[0], challenge)
            return Response(status_code=204, headers={"webhook-challenge-response": answer})
        try:
            body = await read_capped_body(request, config.max_body_bytes)
            now = int(clock())
            delivery = verify(request.headers.items(), body, config.keys, config.window, now)
        except Rejection as rejection:
            return JSONResponse({"error": rejection.reason.value}, status_code=rejection.status)
        try:
            outcome = inbox.accept(config.source, delivery.msg_id, body, now)
        except sqlite3.Error:
            return JSONResponse(
                {"error": "inbox_unavailable"}, status_code=503, headers={"Retry-After": "30"}
            )
        if outcome is Outcome.CONFLICT:
            return JSONResponse({"error": "event_id_reused"}, status_code=409)
        return JSONResponse({"status": outcome.value}, status_code=202)

    return app


class Event(BaseModel):
    type: str
    data: dict[str, Any]


def create_naive_app(config: ConsumerConfig, clock: Callable[[], float] = time.time) -> FastAPI:
    """The anti-pattern: FastAPI parses the JSON, then the handler re-serialises it to verify."""
    app = FastAPI(title="Naive webhook consumer")

    @app.post("/webhook")
    async def receive(event: Event, request: Request) -> Response:
        rebuilt = event.model_dump_json().encode()
        try:
            verify(request.headers.items(), rebuilt, config.keys, config.window, int(clock()))
        except Rejection as rejection:
            return JSONResponse({"error": rejection.reason.value}, status_code=rejection.status)
        return JSONResponse({"status": "accepted"}, status_code=202)

    return app
