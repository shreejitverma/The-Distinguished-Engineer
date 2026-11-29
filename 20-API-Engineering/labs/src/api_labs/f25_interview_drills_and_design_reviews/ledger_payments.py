"""Double-entry ledger API reference: idempotent transfers, three locking modes, outbox webhooks.

One SQLite file stands in for PostgreSQL.
SQLite has a single writer and no row locks, so `BEGIN IMMEDIATE` plays the part of
`SELECT ... FOR UPDATE` and the lab proves the invariants, not PostgreSQL's lock manager.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import re
import sqlite3
from contextlib import closing, contextmanager
from dataclasses import dataclass, field, replace
from typing import TYPE_CHECKING, Any, Literal, cast

import anyio.to_thread
from starlette.applications import Starlette
from starlette.responses import JSONResponse
from starlette.routing import Route

if TYPE_CHECKING:
    from collections.abc import Callable, Generator

    from starlette.requests import Request

LockMode = Literal["pessimistic", "optimistic", "atomic"]
MAX_AMOUNT = 2**53 - 1  # RFC 8259 Section 6 / RFC 7493 Section 2.2 interoperable integer bound
MAX_KEY_LENGTH = 255  # Stripe's documented idempotency key limit, adopted by this lab
WORLD = "world"  # the one account allowed to go negative: where money enters the system
HOLDING = "holding"  # payouts parked between hold and settlement
SETTLEMENT = "settlement"  # money handed to the external processor
RETRY_DELAYS: tuple[float, ...] = (
    0.0,
    5.0,
    300.0,
    1800.0,
    7200.0,
)  # shortened Standard Webhooks example schedule
TIMESTAMP_TOLERANCE = 300  # seconds of clock skew a receiver accepts

_SF_STRING = re.compile(r'"((?:[\x20\x21\x23-\x5b\x5d-\x7e]|\\["\\])*)"')
_CURRENCY = re.compile(r"[A-Z]{3}")

SCHEMA = """
CREATE TABLE IF NOT EXISTS accounts (
    id TEXT PRIMARY KEY,
    currency TEXT NOT NULL,
    balance INTEGER NOT NULL DEFAULT 0,
    version INTEGER NOT NULL DEFAULT 0,
    allow_negative INTEGER NOT NULL DEFAULT 0,
    CHECK (allow_negative = 1 OR balance >= 0)
);
CREATE TABLE IF NOT EXISTS transfers (
    id TEXT PRIMARY KEY,
    kind TEXT NOT NULL,
    currency TEXT NOT NULL,
    amount INTEGER NOT NULL CHECK (amount > 0)
);
CREATE TABLE IF NOT EXISTS postings (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    transfer_id TEXT NOT NULL REFERENCES transfers (id),
    account_id TEXT NOT NULL REFERENCES accounts (id),
    amount INTEGER NOT NULL CHECK (amount != 0)
);
CREATE TABLE IF NOT EXISTS idempotency_keys (
    scope TEXT NOT NULL,
    key TEXT NOT NULL,
    request_hash TEXT NOT NULL,
    phase TEXT NOT NULL,
    external_ref TEXT,
    response_status INTEGER,
    response_body TEXT,
    PRIMARY KEY (scope, key)
);
CREATE TABLE IF NOT EXISTS outbox (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    event_id TEXT NOT NULL UNIQUE,
    event_type TEXT NOT NULL,
    payload TEXT NOT NULL,
    attempts INTEGER NOT NULL DEFAULT 0,
    next_attempt_at REAL NOT NULL DEFAULT 0,
    published INTEGER NOT NULL DEFAULT 0
);
"""


class ProblemError(Exception):
    """An RFC 9457 problem: `code` becomes the tail of the `type` URI."""

    def __init__(self, status: int, code: str, detail: str) -> None:
        super().__init__(detail)
        self.status = status
        self.code = code
        self.detail = detail


class StaleVersionError(Exception):
    """An optimistic version check failed: another writer changed a row after we read it."""


class SimulatedCrashError(Exception):
    """Raised by tests to kill a worker at a named recovery point."""


class PspNetworkDropError(Exception):
    """The processor may or may not have executed the call: the outcome is unknown."""


class PspDeclinedError(Exception):
    """The processor definitively refused the payout."""


@dataclass(frozen=True)
class AccountRow:
    id: str
    currency: str
    balance: int
    version: int
    allow_negative: bool


@dataclass(frozen=True)
class Outcome:
    status: int
    body: dict[str, Any]
    replayed: bool = False
    conflicts: int = 0


@dataclass(frozen=True)
class TransferRequest:
    source: str
    destination: str
    amount: int
    currency: str

    @staticmethod
    def parse(raw: object) -> TransferRequest:
        if not isinstance(raw, dict):
            raise ProblemError(400, "invalid-request", "Body must be a JSON object")
        body = cast("dict[str, Any]", raw)
        source, destination = body.get("source"), body.get("destination")
        amount, currency = body.get("amount"), body.get("currency")
        if not isinstance(source, str) or not isinstance(destination, str) or source == destination:
            raise ProblemError(400, "invalid-request", "source and destination must differ")
        if type(amount) is not int or not 1 <= amount <= MAX_AMOUNT:
            raise ProblemError(400, "invalid-request", "amount must be an integer in 1..2^53-1")
        if not isinstance(currency, str) or not _CURRENCY.fullmatch(currency):
            raise ProblemError(400, "invalid-request", "currency must be three capital letters")
        return TransferRequest(source, destination, amount, currency)

    def canonical(self) -> bytes:
        data = {"s": self.source, "d": self.destination, "a": self.amount, "c": self.currency}
        return json.dumps(data, sort_keys=True, separators=(",", ":")).encode("ascii")


def parse_idempotency_key(raw: str | None) -> str:
    """Parse the header as an RFC 9651 Section 3.3.3 String, as draft-08 Section 2.1 requires."""
    if raw is None:
        raise ProblemError(400, "idempotency-key-missing", "Idempotency-Key header is required")
    match = _SF_STRING.fullmatch(raw.strip(" "))
    if match is None:
        raise ProblemError(400, "idempotency-key-malformed", 'Use a quoted string: "abc-123"')
    key = re.sub(r"\\(.)", r"\1", match.group(1))
    if not key or len(key) > MAX_KEY_LENGTH:
        raise ProblemError(400, "idempotency-key-malformed", "Key must be 1..255 characters")
    return key


def fingerprint(method: str, path: str, canonical_body: bytes) -> str:
    return hashlib.sha256(
        method.encode() + b"|" + path.encode() + b"|" + canonical_body
    ).hexdigest()


def derive_id(prefix: str, scope: str, key: str) -> str:
    """Deterministic id: a crash-and-retry recomputes the same primary key."""
    digest = hashlib.sha256(f"{scope}\x00{key}".encode()).hexdigest()[:20]
    return f"{prefix}_{digest}"


@contextmanager
def write_transaction(conn: sqlite3.Connection) -> Generator[None]:
    """`BEGIN IMMEDIATE` takes SQLite's write lock up front: the lab's `FOR UPDATE`."""
    conn.execute("BEGIN IMMEDIATE")
    try:
        yield
    except BaseException:
        conn.execute("ROLLBACK")
        raise
    conn.execute("COMMIT")


class PspGateway:
    """Fake payment processor that is idempotent on the key it is given."""

    def __init__(self) -> None:
        self.calls = 0
        self.executed: dict[str, str] = {}
        self.amounts: dict[str, int] = {}
        self.decline_next = False
        self.drop_after_execute = False

    def payout(self, downstream_key: str, amount: int) -> str:
        self.calls += 1
        if downstream_key in self.executed:
            return self.executed[downstream_key]
        if self.decline_next:
            raise PspDeclinedError("destination bank refused")
        reference = f"po_{len(self.executed) + 1:06d}"
        self.executed[downstream_key] = reference
        self.amounts[downstream_key] = amount
        if self.drop_after_execute:
            self.drop_after_execute = False
            raise PspNetworkDropError("connection reset after the processor executed")
        return reference


@dataclass
class Ledger:
    """Accounts, balanced transfers, idempotency keys, and the outbox, in one database."""

    path: str
    max_attempts: int = 25
    read_hook: Callable[[], None] | None = field(default=None, repr=False)

    def connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.path, timeout=30, autocommit=True)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA foreign_keys = ON")
        return conn

    def init(self) -> None:
        with closing(self.connect()) as conn:
            conn.execute("PRAGMA journal_mode = WAL")
            conn.executescript(SCHEMA)

    def open_account(self, account_id: str, currency: str, *, allow_negative: bool = False) -> None:
        with closing(self.connect()) as conn:
            conn.execute(
                "INSERT INTO accounts (id, currency, allow_negative) VALUES (?, ?, ?)",
                (account_id, currency, int(allow_negative)),
            )

    def fund(self, funding_id: str, account_id: str, amount: int, currency: str = "USD") -> None:
        """Move money in from `world`: the only way supply enters the system."""
        with closing(self.connect()) as conn, write_transaction(conn):
            rows = self._load(conn, (WORLD, account_id))
            self._post(
                conn,
                f"fund_{funding_id}",
                "fund",
                currency,
                amount,
                rows[WORLD],
                rows[account_id],
                check_funds=False,
            )

    # ---- reads -----------------------------------------------------------------------------

    def _load(self, conn: sqlite3.Connection, ids: tuple[str, ...]) -> dict[str, AccountRow]:
        rows: dict[str, AccountRow] = {}
        for account_id in sorted(ids):  # a consistent order is what prevents lock deadlocks
            r = conn.execute("SELECT * FROM accounts WHERE id = ?", (account_id,)).fetchone()
            if r is None:
                raise ProblemError(404, "account-not-found", f"No such account {account_id}")
            rows[account_id] = AccountRow(
                r["id"], r["currency"], r["balance"], r["version"], bool(r["allow_negative"])
            )
        return rows

    def account(self, account_id: str) -> AccountRow:
        with closing(self.connect()) as conn:
            return self._load(conn, (account_id,))[account_id]

    # ---- the one place balances change ----------------------------------------------------

    def _post(
        self,
        conn: sqlite3.Connection,
        transfer_id: str,
        kind: str,
        currency: str,
        amount: int,
        source: AccountRow,
        destination: AccountRow,
        *,
        check_funds: bool = True,
    ) -> None:
        """Insert one balanced transfer; every balance write is a compare-and-set on version."""
        if source.currency != currency or destination.currency != currency:
            raise ProblemError(422, "currency-mismatch", "Accounts must hold the transfer currency")
        if check_funds and not source.allow_negative and source.balance < amount:
            raise ProblemError(422, "insufficient-funds", f"{source.id} holds {source.balance}")
        conn.execute(
            "INSERT INTO transfers (id, kind, currency, amount) VALUES (?, ?, ?, ?)",
            (transfer_id, kind, currency, amount),
        )
        for row, delta in sorted(((source, -amount), (destination, amount)), key=lambda p: p[0].id):
            conn.execute(
                "INSERT INTO postings (transfer_id, account_id, amount) VALUES (?, ?, ?)",
                (transfer_id, row.id, delta),
            )
            cur = conn.execute(
                "UPDATE accounts SET balance = ?, version = ? WHERE id = ? AND version = ?",
                (row.balance + delta, row.version + 1, row.id, row.version),
            )
            if cur.rowcount != 1:
                raise StaleVersionError(row.id)

    def _post_atomic(
        self, conn: sqlite3.Connection, transfer_id: str, req: TransferRequest
    ) -> None:
        """Guarded delta update: no read, so no stale decision to retry."""
        src = self._load(conn, (req.source,))[req.source]
        dst = self._load(conn, (req.destination,))[req.destination]
        if src.currency != req.currency or dst.currency != req.currency:
            raise ProblemError(422, "currency-mismatch", "Accounts must hold the transfer currency")
        for account_id in sorted((req.source, req.destination)):  # same lock order for everyone
            if account_id == req.source:
                cur = conn.execute(
                    "UPDATE accounts SET balance = balance - ?, version = version + 1 "
                    "WHERE id = ? AND (allow_negative = 1 OR balance >= ?)",
                    (req.amount, account_id, req.amount),
                )
                if cur.rowcount != 1:
                    raise ProblemError(422, "insufficient-funds", f"{account_id} holds too little")
            else:
                conn.execute(
                    "UPDATE accounts SET balance = balance + ?, version = version + 1 WHERE id = ?",
                    (req.amount, account_id),
                )
        conn.execute(
            "INSERT INTO transfers (id, kind, currency, amount) VALUES (?, 'transfer', ?, ?)",
            (transfer_id, req.currency, req.amount),
        )
        for account_id, delta in ((req.source, -req.amount), (req.destination, req.amount)):
            conn.execute(
                "INSERT INTO postings (transfer_id, account_id, amount) VALUES (?, ?, ?)",
                (transfer_id, account_id, delta),
            )

    # ---- idempotency ----------------------------------------------------------------------

    @staticmethod
    def _existing(
        conn: sqlite3.Connection, scope: str, key: str, request_hash: str
    ) -> sqlite3.Row | None:
        row: sqlite3.Row | None = conn.execute(
            "SELECT * FROM idempotency_keys WHERE scope = ? AND key = ?", (scope, key)
        ).fetchone()
        if row is not None and row["request_hash"] != request_hash:
            raise ProblemError(422, "idempotency-key-reused", "Key was used with another request")
        return row

    @staticmethod
    def _cached(row: sqlite3.Row) -> Outcome:
        return Outcome(int(row["response_status"]), json.loads(row["response_body"]), replayed=True)

    @staticmethod
    def _finalize(
        conn: sqlite3.Connection, scope: str, key: str, status: int, body: dict[str, Any]
    ) -> Outcome:
        conn.execute(
            "UPDATE idempotency_keys SET phase = 'FINALIZED', response_status = ?, "
            "response_body = ? WHERE scope = ? AND key = ?",
            (status, json.dumps(body, sort_keys=True), scope, key),
        )
        return Outcome(status, body)

    @staticmethod
    def _emit(
        conn: sqlite3.Connection, event_id: str, event_type: str, data: dict[str, Any]
    ) -> None:
        conn.execute(
            "INSERT INTO outbox (event_id, event_type, payload) VALUES (?, ?, ?)",
            (event_id, event_type, json.dumps(data, sort_keys=True)),
        )

    # ---- single-transaction transfer -----------------------------------------------------

    def transfer(
        self, scope: str, key: str, req: TransferRequest, mode: LockMode = "pessimistic"
    ) -> Outcome:
        """Key row, postings, balances, and outbox event commit together or not at all."""
        request_hash = fingerprint("POST", "/v1/transfers", req.canonical())
        transfer_id = derive_id("trf", scope, key)
        conflicts = 0
        for _ in range(self.max_attempts):
            with closing(self.connect()) as conn:
                snapshot = None
                if mode == "optimistic":
                    snapshot = self._load(conn, (req.source, req.destination))
                    if self.read_hook is not None:
                        self.read_hook()
                try:
                    with write_transaction(conn):
                        done = self._existing(conn, scope, key, request_hash)
                        if done is not None:
                            return replace(self._cached(done), conflicts=conflicts)
                        conn.execute(
                            "INSERT INTO idempotency_keys (scope, key, request_hash, phase) "
                            "VALUES (?, ?, ?, 'STARTED')",
                            (scope, key, request_hash),
                        )
                        rows = snapshot or self._load(conn, (req.source, req.destination))
                        status, body = self._run_transfer(conn, transfer_id, req, rows, mode)
                        out = self._finalize(conn, scope, key, status, body)
                        return Outcome(out.status, out.body, conflicts=conflicts)
                except StaleVersionError:
                    conflicts += 1
        raise ProblemError(409, "contention", f"{conflicts} version conflicts; retry later")

    def _run_transfer(
        self,
        conn: sqlite3.Connection,
        transfer_id: str,
        req: TransferRequest,
        rows: dict[str, AccountRow],
        mode: LockMode,
    ) -> tuple[int, dict[str, Any]]:
        conn.execute(
            "SAVEPOINT decision"
        )  # a decline must undo any partial writes, not commit them
        try:
            if mode == "atomic":
                self._post_atomic(conn, transfer_id, req)
            else:
                self._check_versions(conn, rows)
                self._post(
                    conn,
                    transfer_id,
                    "transfer",
                    req.currency,
                    req.amount,
                    rows[req.source],
                    rows[req.destination],
                )
        except ProblemError as exc:
            if exc.status != 422:
                raise
            conn.execute("ROLLBACK TO decision")
            conn.execute("RELEASE decision")
            return 422, {"type": exc.code, "status": 422, "detail": exc.detail}
        conn.execute("RELEASE decision")
        body = {
            "id": transfer_id,
            "source": req.source,
            "destination": req.destination,
            "amount": req.amount,
            "currency": req.currency,
            "status": "posted",
        }
        self._emit(conn, f"evt_{transfer_id}", "transfer.posted", body)
        return 201, body

    @staticmethod
    def _check_versions(conn: sqlite3.Connection, rows: dict[str, AccountRow]) -> None:
        """A decline must not be decided on a stale read, so re-validate before deciding."""
        for row in rows.values():
            cur = conn.execute("SELECT version FROM accounts WHERE id = ?", (row.id,)).fetchone()
            if cur is None or cur["version"] != row.version:
                raise StaleVersionError(row.id)

    # ---- multi-phase payout: hold, foreign call, settle -----------------------------------

    def payout(
        self,
        scope: str,
        key: str,
        req: TransferRequest,
        psp: PspGateway,
        crash_at: str | None = None,
    ) -> Outcome:
        """Atomic phase, foreign mutation, atomic phase, each behind a recovery point."""
        request_hash = fingerprint("POST", "/v1/payouts", req.canonical())
        base = derive_id("pay", scope, key)
        downstream_key = f"{base}:psp"
        with closing(self.connect()) as conn:
            with write_transaction(conn):  # atomic phase 1: key row and hold commit together
                row = self._existing(conn, scope, key, request_hash)
                if row is None:
                    conn.execute(
                        "INSERT INTO idempotency_keys (scope, key, request_hash, phase) "
                        "VALUES (?, ?, ?, 'HELD')",
                        (scope, key, request_hash),
                    )
                    rows = self._load(conn, (req.source, HOLDING))
                    try:
                        self._post(
                            conn,
                            f"{base}_hold",
                            "hold",
                            req.currency,
                            req.amount,
                            rows[req.source],
                            rows[HOLDING],
                        )
                    except ProblemError as exc:
                        if exc.status != 422:
                            raise
                        body = {"type": exc.code, "status": 422, "detail": exc.detail}
                        return self._finalize(conn, scope, key, 422, body)
                elif row["phase"] == "FINALIZED":
                    return self._cached(row)
            if crash_at == "after_hold":
                raise SimulatedCrashError(crash_at)
            row = conn.execute(
                "SELECT phase, external_ref FROM idempotency_keys WHERE scope = ? AND key = ?",
                (scope, key),
            ).fetchone()
            if row["phase"] == "HELD":  # foreign state mutation: never inside a transaction
                try:
                    reference = psp.payout(downstream_key, req.amount)
                    phase = "PSP_DONE"
                except PspDeclinedError:
                    reference, phase = None, "PSP_DECLINED"
                if crash_at == "after_psp":
                    raise SimulatedCrashError(crash_at)
                conn.execute(  # compare-and-set on the phase, committed alone
                    "UPDATE idempotency_keys SET phase = ?, external_ref = ? "
                    "WHERE scope = ? AND key = ? AND phase = 'HELD'",
                    (phase, reference, scope, key),
                )
                if crash_at == "after_record":
                    raise SimulatedCrashError(crash_at)
            with write_transaction(conn):  # atomic phase 3: settle or release, then finish
                row = conn.execute(
                    "SELECT * FROM idempotency_keys WHERE scope = ? AND key = ?", (scope, key)
                ).fetchone()
                if row["phase"] == "FINALIZED":
                    return self._cached(row)
                rows = self._load(conn, (req.source, HOLDING, SETTLEMENT))
                if row["phase"] == "PSP_DONE":
                    self._post(
                        conn,
                        f"{base}_settle",
                        "settle",
                        req.currency,
                        req.amount,
                        rows[HOLDING],
                        rows[SETTLEMENT],
                    )
                    body = {
                        "id": base,
                        "amount": req.amount,
                        "currency": req.currency,
                        "status": "paid",
                        "psp_reference": row["external_ref"],
                    }
                    self._emit(conn, f"evt_{base}", "payout.succeeded", body)
                    return self._finalize(conn, scope, key, 201, body)
                self._post(
                    conn,
                    f"{base}_release",
                    "release",
                    req.currency,
                    req.amount,
                    rows[HOLDING],
                    rows[req.source],
                )
                body = {"type": "payout-declined", "status": 422, "id": base}
                self._emit(conn, f"evt_{base}", "payout.failed", body)
                return self._finalize(conn, scope, key, 422, body)

    # ---- audit ----------------------------------------------------------------------------

    def audit(self) -> dict[str, Any]:
        """Conservation checks: every transfer sums to zero and balances equal their postings."""
        with closing(self.connect()) as conn:
            unbalanced = [
                r["transfer_id"]
                for r in conn.execute(
                    "SELECT transfer_id FROM postings GROUP BY transfer_id HAVING SUM(amount) != 0"
                )
            ]
            drift = [
                r["id"]
                for r in conn.execute(
                    "SELECT a.id FROM accounts a LEFT JOIN postings p ON p.account_id = a.id "
                    "GROUP BY a.id HAVING a.balance != COALESCE(SUM(p.amount), 0)"
                )
            ]
            total = conn.execute("SELECT COALESCE(SUM(amount), 0) FROM postings").fetchone()[0]
            transfers = conn.execute("SELECT COUNT(*) FROM transfers").fetchone()[0]
            events = conn.execute("SELECT COUNT(*) FROM outbox").fetchone()[0]
        return {
            "sum": total,
            "unbalanced": unbalanced,
            "drift": drift,
            "transfers": transfers,
            "events": events,
        }


# ---- webhooks: signing, receiver, relay ---------------------------------------------------


def sign_webhook(secret: bytes, msg_id: str, timestamp: int, body: bytes) -> str:
    """Standard Webhooks symmetric scheme: HMAC-SHA256 over `msg_id.timestamp.payload`."""
    signed = f"{msg_id}.{timestamp}.".encode() + body
    digest = hmac.new(secret, signed, hashlib.sha256).digest()
    return "v1," + base64.b64encode(digest).decode("ascii")


class WebhookReceiver:
    """Consumer test double: verify the raw bytes, check freshness, dedupe by `webhook-id`."""

    def __init__(self, secret: bytes, clock: Callable[[], float]) -> None:
        self.secret = secret
        self.clock = clock
        self.seen: set[str] = set()
        self.handled: list[dict[str, Any]] = []
        self.deliveries = 0

    def receive(self, msg_id: str, timestamp: int, signature: str, body: bytes) -> None:
        self.deliveries += 1
        if abs(self.clock() - timestamp) > TIMESTAMP_TOLERANCE:
            raise ProblemError(400, "stale-timestamp", "timestamp outside tolerance")
        expected = sign_webhook(self.secret, msg_id, timestamp, body)
        if not any(hmac.compare_digest(expected, part) for part in signature.split(" ")):
            raise ProblemError(400, "bad-signature", "signature does not match")
        if msg_id in self.seen:
            return
        self.seen.add(msg_id)
        self.handled.append(json.loads(body))


class OutboxRelay:
    """Polling publisher: at-least-once delivery, retry with a backoff schedule."""

    def __init__(
        self,
        ledger: Ledger,
        receiver: Callable[[str, int, str, bytes], None],
        secret: bytes,
        clock: Callable[[], float],
    ) -> None:
        self.ledger = ledger
        self.receiver = receiver
        self.secret = secret
        self.clock = clock

    def drain(self, after_send: Callable[[str], None] | None = None, limit: int = 100) -> int:
        """Deliver due events in id order; a failure delays that event, not the ones after it."""
        delivered = 0
        with closing(self.ledger.connect()) as conn:
            now = self.clock()
            due = conn.execute(
                "SELECT * FROM outbox WHERE published = 0 AND next_attempt_at <= ? "
                "ORDER BY id LIMIT ?",
                (now, limit),
            ).fetchall()
            for ev in due:
                body = json.dumps(
                    {
                        "id": ev["event_id"],
                        "type": ev["event_type"],
                        "sequence": ev["id"],
                        "data": json.loads(ev["payload"]),
                    },
                    sort_keys=True,
                    separators=(",", ":"),
                ).encode()
                stamp = int(now)
                try:
                    self.receiver(
                        ev["event_id"],
                        stamp,
                        sign_webhook(self.secret, ev["event_id"], stamp, body),
                        body,
                    )
                except ProblemError:
                    delay: float = RETRY_DELAYS[min(int(ev["attempts"]) + 1, len(RETRY_DELAYS) - 1)]
                    conn.execute(
                        "UPDATE outbox SET attempts = attempts + 1, "
                        "next_attempt_at = ? WHERE id = ?",
                        (now + delay, ev["id"]),
                    )
                    continue
                if after_send is not None:
                    after_send(ev["event_id"])  # a crash here leaves published = 0: a duplicate
                conn.execute("UPDATE outbox SET published = 1 WHERE id = ?", (ev["id"],))
                delivered += 1
        return delivered


# ---- HTTP surface -------------------------------------------------------------------------


def _problem(exc: ProblemError) -> JSONResponse:
    body = {
        "type": f"https://api.example.test/problems/{exc.code}",
        "title": exc.code,
        "status": exc.status,
        "detail": exc.detail,
    }
    headers = {"Retry-After": "1"} if exc.status == 409 else None
    return JSONResponse(
        body, status_code=exc.status, media_type="application/problem+json", headers=headers
    )


def create_app(ledger: Ledger, psp: PspGateway, mode: LockMode = "pessimistic") -> Starlette:
    async def post_transfer(request: Request) -> JSONResponse:
        try:
            key = parse_idempotency_key(request.headers.get("Idempotency-Key"))
            req = TransferRequest.parse(await request.json())
            scope = request.headers.get("X-Tenant", "tenant-1")
            out = await anyio.to_thread.run_sync(ledger.transfer, scope, key, req, mode)
        except ProblemError as exc:
            return _problem(exc)
        except ValueError:
            return _problem(ProblemError(400, "invalid-request", "Body is not valid JSON"))
        headers = {"Idempotent-Replayed": "true"} if out.replayed else None
        return JSONResponse(out.body, status_code=out.status, headers=headers)

    async def post_payout(request: Request) -> JSONResponse:
        try:
            key = parse_idempotency_key(request.headers.get("Idempotency-Key"))
            req = TransferRequest.parse(await request.json())
            scope = request.headers.get("X-Tenant", "tenant-1")
            out = await anyio.to_thread.run_sync(ledger.payout, scope, key, req, psp)
        except ProblemError as exc:
            return _problem(exc)
        except ValueError:
            return _problem(ProblemError(400, "invalid-request", "Body is not valid JSON"))
        except PspNetworkDropError:
            return _problem(ProblemError(503, "outcome-unknown", "Retry with the same key"))
        return JSONResponse(out.body, status_code=out.status)

    async def get_account(request: Request) -> JSONResponse:
        try:
            row = await anyio.to_thread.run_sync(ledger.account, request.path_params["account_id"])
        except ProblemError as exc:
            return _problem(exc)
        return JSONResponse(
            {"id": row.id, "balance": row.balance, "currency": row.currency},
            headers={"ETag": f'"{row.version}"'},
        )

    return Starlette(
        routes=[
            Route("/v1/transfers", post_transfer, methods=["POST"]),
            Route("/v1/payouts", post_payout, methods=["POST"]),
            Route("/v1/accounts/{account_id}", get_account, methods=["GET"]),
        ]
    )
