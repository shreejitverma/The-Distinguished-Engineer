"""PostgreSQL table lock queue simulation, connection pool exhaustion, and safe DDL migration.

Replicates the kernel locking mechanics of PostgreSQL 18 (src/backend/storage/lmgr/lock.c
and src/backend/storage/lmgr/proc.c):
1. LockAcquireExtended: an incoming lock request checks if it conflicts with locks held
   OR with lock modes requested by waiters ahead of it in the queue (waitMask).
2. ProcLockWakeup: when a lock is released or a waiter times out, PostgreSQL walks
   the wait queue in FIFO order to grant unconflicted requests.
3. Lock convoy cascade: an ACCESS EXCLUSIVE migration waiting on a slow reader blocks
   subsequent ACCESS SHARE API reads, rapidly exhausting the application connection pool.
4. Mitigation: SET LOCAL lock_timeout = '2s' aborts DDL with SQLSTATE 55P03,
   preventing the convoy, accompanied by an exponential-backoff retry wrapper.
"""

from __future__ import annotations

import asyncio
import time
from dataclasses import dataclass, field
from enum import IntEnum
from typing import Any

from fastapi import FastAPI, HTTPException, status
from fastapi.responses import JSONResponse

# ---------------------------------------------------------------------------
# Part 1: PostgreSQL Table-Level Lock Modes and Kernel Conflict Matrix
# ---------------------------------------------------------------------------


class LockMode(IntEnum):
    """The eight PostgreSQL table-level lock modes from src/include/storage/lockdefs.h."""

    ACCESS_SHARE = 1
    ROW_SHARE = 2
    ROW_EXCLUSIVE = 3
    SHARE_UPDATE_EXCLUSIVE = 4
    SHARE = 5
    SHARE_ROW_EXCLUSIVE = 6
    EXCLUSIVE = 7
    ACCESS_EXCLUSIVE = 8


# PostgreSQL 18 documentation Table 13.2 (Conflicting Lock Modes); lock.c LockConflicts[].
CONFLICTS: dict[LockMode, frozenset[LockMode]] = {
    LockMode.ACCESS_SHARE: frozenset({LockMode.ACCESS_EXCLUSIVE}),
    LockMode.ROW_SHARE: frozenset({LockMode.EXCLUSIVE, LockMode.ACCESS_EXCLUSIVE}),
    LockMode.ROW_EXCLUSIVE: frozenset(
        {
            LockMode.SHARE,
            LockMode.SHARE_ROW_EXCLUSIVE,
            LockMode.EXCLUSIVE,
            LockMode.ACCESS_EXCLUSIVE,
        }
    ),
    LockMode.SHARE_UPDATE_EXCLUSIVE: frozenset(
        {
            LockMode.SHARE_UPDATE_EXCLUSIVE,
            LockMode.SHARE,
            LockMode.SHARE_ROW_EXCLUSIVE,
            LockMode.EXCLUSIVE,
            LockMode.ACCESS_EXCLUSIVE,
        }
    ),
    LockMode.SHARE: frozenset(
        {
            LockMode.ROW_EXCLUSIVE,
            LockMode.SHARE_UPDATE_EXCLUSIVE,
            LockMode.SHARE_ROW_EXCLUSIVE,
            LockMode.EXCLUSIVE,
            LockMode.ACCESS_EXCLUSIVE,
        }
    ),
    LockMode.SHARE_ROW_EXCLUSIVE: frozenset(
        {
            LockMode.ROW_EXCLUSIVE,
            LockMode.SHARE_UPDATE_EXCLUSIVE,
            LockMode.SHARE,
            LockMode.SHARE_ROW_EXCLUSIVE,
            LockMode.EXCLUSIVE,
            LockMode.ACCESS_EXCLUSIVE,
        }
    ),
    LockMode.EXCLUSIVE: frozenset(set(LockMode) - {LockMode.ACCESS_SHARE}),
    LockMode.ACCESS_EXCLUSIVE: frozenset(LockMode),
}


def conflicts(requested: LockMode, other: LockMode) -> bool:
    """Return True when requested mode cannot coexist with other mode held by another backend."""
    return other in CONFLICTS[requested]


class LockNotAvailableError(Exception):
    """Raised when lock_timeout expires. Maps to SQLSTATE 55P03 (ERRCODE_LOCK_NOT_AVAILABLE)."""

    sqlstate: str = "55P03"

    def __init__(self, message: str = "canceling statement due to lock timeout") -> None:
        super().__init__(message)
        self.message = message


class PoolTimeoutError(Exception):
    """Raised when application connection pool is exhausted and checkout times out."""

    pass


# ---------------------------------------------------------------------------
# Part 2: PostgreSQL Lock Manager Engine (lock.c & proc.c simulation)
# ---------------------------------------------------------------------------


@dataclass
class LockWaiter:
    backend_id: str
    relation: str
    mode: LockMode
    query: str
    event: asyncio.Event = field(default_factory=asyncio.Event)
    granted: bool = False
    cancelled: bool = False


@dataclass
class LockHolder:
    backend_id: str
    relation: str
    mode: LockMode
    query: str
    acquired_at: float = field(default_factory=time.monotonic)


class RelationLockTable:
    """Kernel lock table for a single relation, tracking holders and FIFO wait queue."""

    def __init__(self, name: str) -> None:
        self.name = name
        self.holders: list[LockHolder] = []
        self.waiters: list[LockWaiter] = []

    @property
    def granted_mask(self) -> int:
        """Bitmask of lock modes currently held."""
        mask = 0
        for h in self.holders:
            mask |= 1 << h.mode
        return mask

    @property
    def wait_mask(self) -> int:
        """Bitmask of lock modes currently requested by waiters in the queue."""
        mask = 0
        for w in self.waiters:
            mask |= 1 << w.mode
        return mask

    def is_grantable(self, mode: LockMode, check_wait_queue: bool = True) -> bool:
        """Check if mode can be granted without conflict against holders and ahead waiters."""
        # 1. Conflict with currently held locks
        for h in self.holders:
            if conflicts(mode, h.mode):
                return False

        # 2. lock.c LockAcquireExtended: check conflict with lock->waitMask
        if check_wait_queue:
            for w in self.waiters:
                if conflicts(mode, w.mode):
                    return False
        return True

    def acquire_sync(self, backend_id: str, mode: LockMode, query: str) -> LockHolder | None:
        """Try immediate acquisition without queueing."""
        if self.is_grantable(mode, check_wait_queue=bool(self.waiters)):
            holder = LockHolder(backend_id=backend_id, relation=self.name, mode=mode, query=query)
            self.holders.append(holder)
            return holder
        return None

    def release(self, backend_id: str) -> list[LockWaiter]:
        """Release all locks held by backend_id and run ProcLockWakeup."""
        self.holders = [h for h in self.holders if h.backend_id != backend_id]
        return self.wakeup()

    def wakeup(self) -> list[LockWaiter]:
        """proc.c ProcLockWakeup: walk wait queue in FIFO order and grant all eligible waiters."""
        granted_waiters: list[LockWaiter] = []
        ahead_requests: set[LockMode] = set()

        for waiter in list(self.waiters):
            conflict_with_holders = any(conflicts(waiter.mode, h.mode) for h in self.holders)
            conflict_with_ahead = any(conflicts(waiter.mode, m) for m in ahead_requests)

            if not conflict_with_holders and not conflict_with_ahead:
                self.waiters.remove(waiter)
                holder = LockHolder(
                    backend_id=waiter.backend_id,
                    relation=self.name,
                    mode=waiter.mode,
                    query=waiter.query,
                )
                self.holders.append(holder)
                waiter.granted = True
                waiter.event.set()
                granted_waiters.append(waiter)
            else:
                ahead_requests.add(waiter.mode)

        return granted_waiters


class PostgresLockManager:
    """Multi-relation lock manager providing pg_stat_activity and pg_blocking_pids inspection."""

    def __init__(self) -> None:
        self.tables: dict[str, RelationLockTable] = {}
        self._lock = asyncio.Lock()

    def get_table(self, relation: str) -> RelationLockTable:
        if relation not in self.tables:
            self.tables[relation] = RelationLockTable(relation)
        return self.tables[relation]

    async def acquire(
        self,
        backend_id: str,
        relation: str,
        mode: LockMode,
        query: str,
        lock_timeout_s: float | None = None,
    ) -> LockHolder:
        """Acquire lock on relation, queueing behind conflicting waiters if necessary."""
        async with self._lock:
            tbl = self.get_table(relation)
            holder = tbl.acquire_sync(backend_id, mode, query)
            if holder is not None:
                return holder

            waiter = LockWaiter(backend_id=backend_id, relation=relation, mode=mode, query=query)
            tbl.waiters.append(waiter)

        try:
            if lock_timeout_s is not None and lock_timeout_s > 0:
                try:
                    await asyncio.wait_for(waiter.event.wait(), timeout=lock_timeout_s)
                except TimeoutError:
                    async with self._lock:
                        if not waiter.granted:
                            tbl.waiters.remove(waiter)
                            waiter.cancelled = True
                            tbl.wakeup()
                    raise LockNotAvailableError(
                        f"canceling statement due to lock timeout ({lock_timeout_s}s)"
                    ) from None
            else:
                await waiter.event.wait()
        except asyncio.CancelledError:
            async with self._lock:
                if not waiter.granted and waiter in tbl.waiters:
                    tbl.waiters.remove(waiter)
                    tbl.wakeup()
            raise

        async with self._lock:
            for h in tbl.holders:
                if h.backend_id == backend_id and h.mode == mode:
                    return h
        raise RuntimeError(f"Lock state inconsistency for {backend_id}")

    async def release(self, backend_id: str, relation: str) -> None:
        """Release lock held by backend_id on relation."""
        async with self._lock:
            tbl = self.get_table(relation)
            tbl.release(backend_id)

    async def get_blocking_pids(self, backend_id: str, relation: str) -> list[str]:
        """Simulate pg_blocking_pids(pid): return PIDs blocking this backend."""
        async with self._lock:
            tbl = self.get_table(relation)
            waiter_idx = -1
            target_waiter: LockWaiter | None = None
            for idx, w in enumerate(tbl.waiters):
                if w.backend_id == backend_id:
                    waiter_idx = idx
                    target_waiter = w
                    break

            if target_waiter is None:
                return []

            blockers: list[str] = []
            for h in tbl.holders:
                if conflicts(target_waiter.mode, h.mode) and h.backend_id not in blockers:
                    blockers.append(h.backend_id)

            for w in tbl.waiters[:waiter_idx]:
                if conflicts(target_waiter.mode, w.mode) and w.backend_id not in blockers:
                    blockers.append(w.backend_id)

            return blockers

    async def get_stat_activity(self) -> list[dict[str, Any]]:
        """Simulate pg_stat_activity view for active and waiting queries."""
        async with self._lock:
            activity: list[dict[str, Any]] = []
            for relation, tbl in self.tables.items():
                for h in tbl.holders:
                    activity.append(
                        {
                            "pid": h.backend_id,
                            "relation": relation,
                            "mode": h.mode.name,
                            "state": "active",
                            "wait_event_type": None,
                            "wait_event": None,
                            "query": h.query,
                        }
                    )
                for w in tbl.waiters:
                    activity.append(
                        {
                            "pid": w.backend_id,
                            "relation": relation,
                            "mode": w.mode.name,
                            "state": "active",
                            "wait_event_type": "Lock",
                            "wait_event": "relation",
                            "query": w.query,
                        }
                    )
            return activity


# ---------------------------------------------------------------------------
# Part 3: Application Connection Pool (QueuePool simulation)
# ---------------------------------------------------------------------------


class DatabaseConnection:
    """Simulated database connection wrapping a backend session."""

    def __init__(self, backend_id: str, lock_mgr: PostgresLockManager) -> None:
        self.backend_id = backend_id
        self.lock_mgr = lock_mgr
        self.held_relations: set[str] = set()

    async def execute_query(
        self,
        relation: str,
        mode: LockMode,
        query: str,
        duration_s: float = 0.0,
        lock_timeout_s: float | None = None,
    ) -> dict[str, Any]:
        """Execute query acquiring table lock, holding it for duration_s."""
        await self.lock_mgr.acquire(
            self.backend_id, relation, mode, query, lock_timeout_s=lock_timeout_s
        )
        self.held_relations.add(relation)
        try:
            if duration_s > 0:
                await asyncio.sleep(duration_s)
            return {"status": "success", "query": query, "backend_id": self.backend_id}
        finally:
            await self.close_transaction()

    async def close_transaction(self) -> None:
        for rel in list(self.held_relations):
            await self.lock_mgr.release(self.backend_id, rel)
        self.held_relations.clear()


class DatabaseConnectionPool:
    """Application-side database connection pool (analogous to SQLAlchemy QueuePool)."""

    def __init__(
        self, lock_mgr: PostgresLockManager, max_size: int = 5, timeout_s: float = 0.5
    ) -> None:
        self.lock_mgr = lock_mgr
        self.max_size = max_size
        self.timeout_s = timeout_s
        self._available: list[DatabaseConnection] = [
            DatabaseConnection(f"backend-{i + 1}", lock_mgr) for i in range(max_size)
        ]
        self._checked_out: set[DatabaseConnection] = set()
        self._cond = asyncio.Condition()

    @property
    def checked_out_count(self) -> int:
        return len(self._checked_out)

    @property
    def available_count(self) -> int:
        return len(self._available)

    async def checkout(self, timeout_s: float | None = None) -> DatabaseConnection:
        t = self.timeout_s if timeout_s is None else timeout_s
        async with self._cond:
            start = time.monotonic()
            while not self._available:
                remaining = t - (time.monotonic() - start)
                if remaining <= 0:
                    raise PoolTimeoutError(
                        f"QueuePool limit of size {self.max_size} overflow 0 reached, "
                        f"connection timed out, timeout {t:.2f}"
                    )
                try:
                    await asyncio.wait_for(self._cond.wait(), timeout=remaining)
                except TimeoutError:
                    raise PoolTimeoutError(
                        f"QueuePool limit of size {self.max_size} overflow 0 reached, "
                        f"connection timed out, timeout {t:.2f}"
                    ) from None

            conn = self._available.pop(0)
            self._checked_out.add(conn)
            return conn

    async def checkin(self, conn: DatabaseConnection) -> None:
        await conn.close_transaction()
        async with self._cond:
            if conn in self._checked_out:
                self._checked_out.remove(conn)
                self._available.append(conn)
                self._cond.notify()


# ---------------------------------------------------------------------------
# Part 4: Safe Migration Runner with Exponential Backoff
# ---------------------------------------------------------------------------


@dataclass
class MigrationAttemptResult:
    attempt: int
    success: bool
    error: str | None = None
    duration_s: float = 0.0


async def run_safe_migration(
    lock_mgr: PostgresLockManager,
    backend_id: str,
    relation: str,
    ddl_statement: str,
    lock_timeout_s: float = 0.05,
    max_retries: int = 3,
    initial_backoff_s: float = 0.02,
) -> list[MigrationAttemptResult]:
    """Execute DDL under SET LOCAL lock_timeout with exponential backoff retry loop."""
    results: list[MigrationAttemptResult] = []
    backoff = initial_backoff_s

    for attempt in range(1, max_retries + 1):
        t0 = time.monotonic()
        try:
            await lock_mgr.acquire(
                backend_id=backend_id,
                relation=relation,
                mode=LockMode.ACCESS_EXCLUSIVE,
                query=ddl_statement,
                lock_timeout_s=lock_timeout_s,
            )
            try:
                await asyncio.sleep(0.005)
                results.append(
                    MigrationAttemptResult(
                        attempt=attempt,
                        success=True,
                        duration_s=time.monotonic() - t0,
                    )
                )
                return results
            finally:
                await lock_mgr.release(backend_id, relation)
        except LockNotAvailableError as exc:
            results.append(
                MigrationAttemptResult(
                    attempt=attempt,
                    success=False,
                    error=f"{exc.sqlstate}: {exc.message}",
                    duration_s=time.monotonic() - t0,
                )
            )
            if attempt < max_retries:
                await asyncio.sleep(backoff)
                backoff *= 1.5

    return results


# ---------------------------------------------------------------------------
# Part 5: FastAPI ASGI Application
# ---------------------------------------------------------------------------


def create_app(pool: DatabaseConnectionPool) -> FastAPI:
    """Build ASGI application demonstrating connection pool starvation under lock convoy."""
    app = FastAPI(title="Users API - Lock Convoy Demonstration")

    @app.get("/users/{user_id}")
    async def get_user(user_id: str) -> dict[str, Any]:
        """Standard API read query requiring ACCESS_SHARE on users table."""
        try:
            conn = await pool.checkout(timeout_s=0.1)
        except PoolTimeoutError as e:
            raise HTTPException(
                status_code=status.HTTP_504_GATEWAY_TIMEOUT,
                detail=f"Database connection pool exhausted: {e}",
            ) from None

        try:
            # Query is parameterized in real production databases
            query_str = f"SELECT id, name FROM users WHERE id = {user_id}"  # noqa: S608
            res = await conn.execute_query(
                relation="users",
                mode=LockMode.ACCESS_SHARE,
                query=query_str,
                duration_s=0.005,
            )
            return {"user_id": user_id, "data": res}
        finally:
            await pool.checkin(conn)

    @app.get("/healthz")
    async def health_check() -> JSONResponse:
        """Kubernetes liveness and readiness probe checking pool availability."""
        try:
            conn = await pool.checkout(timeout_s=0.05)
            await pool.checkin(conn)
            return JSONResponse(status_code=status.HTTP_200_OK, content={"status": "healthy"})
        except PoolTimeoutError:
            return JSONResponse(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                content={"status": "unhealthy", "error": "database pool exhausted"},
            )

    @app.get("/pool/status")
    async def pool_status() -> dict[str, int]:
        return {
            "max_size": pool.max_size,
            "available": pool.available_count,
            "checked_out": pool.checked_out_count,
        }

    return app
