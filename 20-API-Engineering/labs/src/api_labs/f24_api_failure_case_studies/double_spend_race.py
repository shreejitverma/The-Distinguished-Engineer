"""Double-spend from a non-atomic idempotency check and a check-then-act balance test.

`Database` is a deterministic in-process model of the PostgreSQL behaviors the failure depends on:

* Read Committed reads: each statement sees the latest committed data plus the transaction's
  own writes (PostgreSQL docs 13.2.1).
* Row locks: `UPDATE` and `SELECT ... FOR UPDATE` wait for a row writer or locker to finish, then
  act on the newest committed version; locks are released at commit or rollback (docs 13.2.1 and
  13.3.2).
* Unique index inserts: an insert whose key is held by an uncommitted transaction waits for it to
  end, then re-checks; `ON CONFLICT DO NOTHING` returns "no row" instead of raising (docs 63.5
  and 13.2.1).

Every statement costs one event-loop round trip (`asyncio.sleep(0)`).
CPython's loop runs ready callbacks in FIFO order (`BaseEventLoop._run_once`), so N tasks started
together execute statement k in submission order before any of them executes statement k + 1.
That lock-step is what makes the race deterministic without sleeps or wall-clock timing.

`build_app` exposes `POST /accounts/{account_id}/withdrawals` with an `Idempotency-Key` header and a
strategy matrix: three idempotency strategies times three balance strategies.
`sqlite_overdraft_race` and `sqlite_idempotency_race` replay the same two races against a real
SQLite engine, so the failure is not an artifact of the model.
"""

from __future__ import annotations

import asyncio
import enum
from dataclasses import dataclass
from typing import TYPE_CHECKING, Annotated

import aiosqlite
from fastapi import FastAPI, Header, HTTPException
from fastapi.responses import JSONResponse
from pydantic import BaseModel, PositiveInt

if TYPE_CHECKING:
    from collections.abc import Mapping
    from pathlib import Path


class IdempotencyStrategy(enum.StrEnum):
    """How the handler decides that a request with this key already ran."""

    CHECK_THEN_INSERT = "check_then_insert"  # SELECT key, work, INSERT key; no unique index
    UNIQUE_BACKSTOP = "unique_backstop"  # same flow, but a UNIQUE index rejects the second INSERT
    CLAIM_FIRST = "claim_first"  # INSERT ... ON CONFLICT DO NOTHING first, work after


class BalanceStrategy(enum.StrEnum):
    """How the handler decides that the account can afford the amount."""

    CHECK_THEN_ACT = "check_then_act"  # SELECT balance, compare in Python, UPDATE balance - n
    FOR_UPDATE = "for_update"  # SELECT balance FOR UPDATE, compare, UPDATE
    GUARDED_UPDATE = "guarded_update"  # UPDATE ... WHERE balance >= n RETURNING balance


@dataclass(frozen=True, slots=True)
class Strategy:
    idempotency: IdempotencyStrategy
    balance: BalanceStrategy


NAIVE = Strategy(IdempotencyStrategy.CHECK_THEN_INSERT, BalanceStrategy.CHECK_THEN_ACT)
FIXED = Strategy(IdempotencyStrategy.CLAIM_FIRST, BalanceStrategy.FOR_UPDATE)


class UniqueViolation(Exception):
    """SQLSTATE 23505 `unique_violation`."""

    sqlstate = "23505"


@dataclass(frozen=True, slots=True)
class StoredReply:
    status: int
    body: dict[str, int | str]


@dataclass(frozen=True, slots=True)
class LedgerEntry:
    withdrawal_id: int
    account: str
    amount: int
    idempotency_key: str


@dataclass(slots=True)
class IdempotencyRow:
    key: str
    reply: StoredReply | None


class Database:
    """Committed state plus the lock tables that make concurrent transactions interact."""

    def __init__(self, balances: Mapping[str, int], *, unique_idempotency_index: bool) -> None:
        self.balances = dict(balances)
        self.initial_balances = dict(balances)
        self.idempotency_rows: list[IdempotencyRow] = []
        self.ledger: list[LedgerEntry] = []
        self.unique_idempotency_index = unique_idempotency_index
        self.claims: dict[str, Transaction] = {}  # uncommitted unique-index entries
        self._row_locks: dict[str, asyncio.Lock] = {}
        self._sequence = 0

    def begin(self) -> Transaction:
        return Transaction(self)

    def row_lock(self, account: str) -> asyncio.Lock:
        return self._row_locks.setdefault(account, asyncio.Lock())

    def nextval(self) -> int:
        """A sequence: never rolled back, so a failed transaction leaves a gap."""
        self._sequence += 1
        return self._sequence


class Transaction:
    """One Read Committed transaction; writes are buffered until `commit`."""

    def __init__(self, db: Database) -> None:
        self._db = db
        self._balances: dict[str, int] = {}
        self._ledger: list[LedgerEntry] = []
        self._idempotency: list[IdempotencyRow] = []
        self._held: dict[str, asyncio.Lock] = {}
        self._claimed: list[str] = []
        self.finished = asyncio.Event()

    @staticmethod
    async def _round_trip() -> None:
        await asyncio.sleep(0)

    def _visible_balance(self, account: str) -> int:
        return self._balances.get(account, self._db.balances[account])

    async def _lock_row(self, account: str) -> None:
        if account not in self._held:
            lock = self._db.row_lock(account)
            await lock.acquire()
            self._held[account] = lock

    async def select_balance(self, account: str) -> int:
        """`SELECT balance`: committed data only, no lock."""
        await self._round_trip()
        return self._visible_balance(account)

    async def select_balance_for_update(self, account: str) -> int:
        """`SELECT balance ... FOR UPDATE`: wait for the row lock, then read the newest version."""
        await self._round_trip()
        await self._lock_row(account)
        return self._visible_balance(account)

    async def debit(self, account: str, amount: int, *, guard: bool = False) -> int | None:
        """`UPDATE ... SET balance = balance - n [WHERE balance >= n] RETURNING balance`.

        The write waits for the row lock and then applies to the newest committed value, so a
        relative update never loses a concurrent decrement.
        Returns the new balance, or `None` when the guard matched no row.
        """
        await self._round_trip()
        await self._lock_row(account)
        current = self._visible_balance(account)
        if guard and current < amount:
            return None
        self._balances[account] = current - amount
        return current - amount

    async def select_idempotency(self, key: str) -> StoredReply | None:
        await self._round_trip()
        for row in [*self._idempotency, *self._db.idempotency_rows]:
            if row.key == key:
                return row.reply
        return None

    async def insert_idempotency(
        self, key: str, reply: StoredReply | None, *, on_conflict_do_nothing: bool
    ) -> bool:
        """`INSERT INTO idempotency ...`; `False` means `ON CONFLICT DO NOTHING` skipped the row."""
        await self._round_trip()
        db = self._db
        if db.unique_idempotency_index:
            while (holder := db.claims.get(key)) is not None and holder is not self:
                await holder.finished.wait()  # uncommitted conflicting insert: wait, then re-check
            if holder is self or any(row.key == key for row in db.idempotency_rows):
                if on_conflict_do_nothing:
                    return False
                raise UniqueViolation(key)
            db.claims[key] = self
            self._claimed.append(key)
        elif on_conflict_do_nothing:
            raise RuntimeError("ON CONFLICT requires a unique index")
        self._idempotency.append(IdempotencyRow(key, reply))
        return True

    async def set_idempotency_reply(self, key: str, reply: StoredReply) -> None:
        await self._round_trip()
        for row in self._idempotency:
            if row.key == key:
                row.reply = reply

    async def insert_ledger(self, account: str, amount: int, key: str) -> int:
        await self._round_trip()
        withdrawal_id = self._db.nextval()
        self._ledger.append(LedgerEntry(withdrawal_id, account, amount, key))
        return withdrawal_id

    async def commit(self) -> None:
        await self._round_trip()
        self._db.balances.update(self._balances)
        self._db.ledger.extend(self._ledger)
        self._db.idempotency_rows.extend(self._idempotency)
        self._finish()

    def rollback(self) -> None:
        self._finish()

    def _finish(self) -> None:
        for key in self._claimed:
            self._db.claims.pop(key, None)
        for lock in self._held.values():
            lock.release()
        self._claimed.clear()
        self._held.clear()
        self.finished.set()


def new_database(strategy: Strategy, balances: Mapping[str, int]) -> Database:
    """A database whose schema matches the strategy: only the naive flow has no unique index."""
    unique = strategy.idempotency is not IdempotencyStrategy.CHECK_THEN_INSERT
    return Database(balances, unique_idempotency_index=unique)


def _insufficient() -> StoredReply:
    return StoredReply(422, {"error": "insufficient_funds"})


async def _debit(
    tx: Transaction, strategy: BalanceStrategy, account: str, amount: int
) -> int | None:
    match strategy:
        case BalanceStrategy.CHECK_THEN_ACT:
            if await tx.select_balance(account) < amount:
                return None
            return await tx.debit(account, amount)
        case BalanceStrategy.FOR_UPDATE:
            if await tx.select_balance_for_update(account) < amount:
                return None
            return await tx.debit(account, amount)
        case BalanceStrategy.GUARDED_UPDATE:
            return await tx.debit(account, amount, guard=True)


async def _run(
    tx: Transaction, strategy: Strategy, account: str, key: str, amount: int
) -> StoredReply:
    claim_first = strategy.idempotency is IdempotencyStrategy.CLAIM_FIRST
    if claim_first:
        if not await tx.insert_idempotency(key, None, on_conflict_do_nothing=True):
            stored = await tx.select_idempotency(key)  # a new statement sees the winner's commit
            if stored is None:
                raise RuntimeError("claim conflicted but no committed reply is visible")
            return stored
    elif (stored := await tx.select_idempotency(key)) is not None:
        return stored

    new_balance = await _debit(tx, strategy.balance, account, amount)
    if new_balance is None:
        reply = _insufficient()
    else:
        withdrawal_id = await tx.insert_ledger(account, amount, key)
        reply = StoredReply(201, {"withdrawal_id": withdrawal_id, "balance": new_balance})

    if claim_first:
        await tx.set_idempotency_reply(key, reply)
    else:
        await tx.insert_idempotency(key, reply, on_conflict_do_nothing=False)
    return reply


async def withdraw(
    db: Database, strategy: Strategy, account: str, key: str, amount: int
) -> StoredReply:
    """One request: a single transaction, committed on success and rolled back on any error."""
    tx = db.begin()
    try:
        reply = await _run(tx, strategy, account, key, amount)
        await tx.commit()
    except UniqueViolation:
        tx.rollback()
        return StoredReply(409, {"error": "idempotency_key_conflict"})
    except BaseException:
        tx.rollback()
        raise
    return reply


class WithdrawalRequest(BaseModel):
    amount: PositiveInt


def build_app(db: Database, strategy: Strategy) -> FastAPI:
    app = FastAPI()

    @app.post("/accounts/{account_id}/withdrawals")
    async def create_withdrawal(
        account_id: str,
        body: WithdrawalRequest,
        idempotency_key: Annotated[str, Header(min_length=1, max_length=255)],
    ) -> JSONResponse:
        if account_id not in db.balances:
            raise HTTPException(status_code=404, detail="unknown account")
        reply = await withdraw(db, strategy, account_id, idempotency_key, body.amount)
        return JSONResponse(reply.body, status_code=reply.status)

    return app


@dataclass(frozen=True, slots=True)
class Audit:
    """The two invariants an operator checks after an incident."""

    initial: int
    balance: int
    ledger_rows: int
    withdrawn: int
    max_rows_per_key: int

    @property
    def overdrawn(self) -> bool:
        return self.balance < 0

    @property
    def conserved(self) -> bool:
        """Money left in the account plus money in the ledger equals the opening balance."""
        return self.balance + self.withdrawn == self.initial


def audit(db: Database, account: str) -> Audit:
    rows = [entry for entry in db.ledger if entry.account == account]
    per_key: dict[str, int] = {}
    for entry in rows:
        per_key[entry.idempotency_key] = per_key.get(entry.idempotency_key, 0) + 1
    return Audit(
        initial=db.initial_balances[account],
        balance=db.balances[account],
        ledger_rows=len(rows),
        withdrawn=sum(entry.amount for entry in rows),
        max_rows_per_key=max(per_key.values(), default=0),
    )


@dataclass(frozen=True, slots=True)
class SqliteOutcome:
    final_balance: int
    approved: int


_SCHEMA = """
CREATE TABLE accounts (id INTEGER PRIMARY KEY, balance INTEGER NOT NULL);
CREATE TABLE idempotency (key TEXT NOT NULL);
CREATE TABLE executions (key TEXT NOT NULL);
"""


async def _create_schema(path: Path, *, unique_key: bool, initial: int) -> None:
    async with aiosqlite.connect(path) as conn:
        await conn.executescript(_SCHEMA)
        if unique_key:
            await conn.execute("CREATE UNIQUE INDEX idempotency_key ON idempotency (key)")
        await conn.execute("INSERT INTO accounts (id, balance) VALUES (1, ?)", (initial,))
        await conn.commit()


async def sqlite_overdraft_race(
    path: Path, *, workers: int, amount: int, initial: int, guarded: bool
) -> SqliteOutcome:
    """`workers` connections read the balance, meet at a barrier, then all try to debit.

    Each statement autocommits (`isolation_level=None`), so a read sees the latest committed
    balance, the same exposure a Read Committed transaction has between two statements.
    """
    await _create_schema(path, unique_key=False, initial=initial)
    barrier = asyncio.Barrier(workers)

    async def worker() -> bool:
        async with aiosqlite.connect(path, isolation_level=None) as conn:
            rows = list(await conn.execute_fetchall("SELECT balance FROM accounts WHERE id = 1"))
            seen = int(rows[0][0])
            await barrier.wait()  # every worker has read before any worker writes
            if guarded:
                cursor = await conn.execute(
                    "UPDATE accounts SET balance = balance - ? WHERE id = 1 AND balance >= ?",
                    (amount, amount),
                )
                return cursor.rowcount == 1
            if seen < amount:
                return False
            await conn.execute("UPDATE accounts SET balance = balance - ? WHERE id = 1", (amount,))
            return True

    results = await asyncio.gather(*(worker() for _ in range(workers)))
    async with aiosqlite.connect(path) as conn:
        rows = list(await conn.execute_fetchall("SELECT balance FROM accounts WHERE id = 1"))
    return SqliteOutcome(final_balance=int(rows[0][0]), approved=sum(results))


async def sqlite_idempotency_race(path: Path, *, workers: int, claim_first: bool) -> int:
    """`workers` connections run one idempotency key; returns how many ran the side effect."""
    await _create_schema(path, unique_key=claim_first, initial=0)
    barrier = asyncio.Barrier(workers)
    key = "key-1"

    async def worker() -> None:
        async with aiosqlite.connect(path, isolation_level=None) as conn:
            if claim_first:
                await barrier.wait()
                cursor = await conn.execute(
                    "INSERT INTO idempotency (key) VALUES (?) ON CONFLICT (key) DO NOTHING",
                    (key,),
                )
                if cursor.rowcount != 1:
                    return
            else:
                seen = list(
                    await conn.execute_fetchall("SELECT key FROM idempotency WHERE key = ?", (key,))
                )
                await barrier.wait()  # every worker has looked before any worker records the key
                if seen:
                    return
                await conn.execute("INSERT INTO idempotency (key) VALUES (?)", (key,))
            await conn.execute("INSERT INTO executions (key) VALUES (?)", (key,))

    await asyncio.gather(*(worker() for _ in range(workers)))
    async with aiosqlite.connect(path) as conn:
        rows = list(await conn.execute_fetchall("SELECT count(*) FROM executions"))
    return int(rows[0][0])
