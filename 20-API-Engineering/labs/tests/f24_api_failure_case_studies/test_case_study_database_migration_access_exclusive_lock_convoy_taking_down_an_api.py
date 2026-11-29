"""Tests for Case Study: How a 50-Millisecond ALTER TABLE ADD COLUMN Blocked.

Validates the PostgreSQL kernel table-lock queueing behavior, connection pool starvation,
cascading 504 Gateway Timeout and 503 health check failures, and mitigation via
lock_timeout with retry.
"""

from __future__ import annotations

import asyncio

import httpx
import pytest

from api_labs.f24_api_failure_case_studies.lock_convoy import (
    CONFLICTS,
    DatabaseConnectionPool,
    LockMode,
    LockNotAvailableError,
    PoolTimeoutError,
    PostgresLockManager,
    conflicts,
    create_app,
    run_safe_migration,
)


@pytest.mark.unit
def test_conflict_matrix_invariants() -> None:
    """Validate the 8x8 conflict table against PostgreSQL Table 13.2."""
    for mode_a in LockMode:
        for mode_b in LockMode:
            assert conflicts(mode_a, mode_b) == conflicts(mode_b, mode_a)

    # ACCESS_SHARE only conflicts with ACCESS_EXCLUSIVE
    assert CONFLICTS[LockMode.ACCESS_SHARE] == frozenset({LockMode.ACCESS_EXCLUSIVE})

    # ACCESS_EXCLUSIVE conflicts with all 8 modes
    assert CONFLICTS[LockMode.ACCESS_EXCLUSIVE] == frozenset(LockMode)

    # Writers don't conflict with writers at relation level (row locks handle row conflicts)
    assert not conflicts(LockMode.ROW_EXCLUSIVE, LockMode.ROW_EXCLUSIVE)

    # Exactly 38 conflicting pairs in PostgreSQL Table 13.2
    pair_count = sum(conflicts(a, b) for a in LockMode for b in LockMode)
    assert pair_count == 38


@pytest.mark.asyncio
@pytest.mark.unit
async def test_lock_queue_convoy_head_of_line_blocking() -> None:
    """Prove that an ACCESS_EXCLUSIVE waiter blocks subsequent ACCESS_SHARE readers."""
    mgr = PostgresLockManager()
    events: list[str] = []

    # 1. Slow reader acquires ACCESS_SHARE
    await mgr.acquire(
        backend_id="reader-slow",
        relation="users",
        mode=LockMode.ACCESS_SHARE,
        query="SELECT * FROM users WHERE active = true",
    )
    events.append("reader1-acquired")

    # 2. DDL migration requests ACCESS_EXCLUSIVE (will queue behind reader 1)
    ddl_task = asyncio.create_task(
        mgr.acquire(
            backend_id="ddl-migration",
            relation="users",
            mode=LockMode.ACCESS_EXCLUSIVE,
            query="ALTER TABLE users ADD COLUMN age int",
        )
    )
    await asyncio.sleep(0.01)  # Ensure DDL task joins queue

    tbl = mgr.get_table("users")
    assert len(tbl.holders) == 1
    assert len(tbl.waiters) == 1
    assert tbl.waiters[0].backend_id == "ddl-migration"

    # 3. New fast API read requests ACCESS_SHARE
    reader2_task = asyncio.create_task(
        mgr.acquire(
            backend_id="reader-api-fast",
            relation="users",
            mode=LockMode.ACCESS_SHARE,
            query="SELECT id, name FROM users WHERE id = '123'",
        )
    )
    await asyncio.sleep(0.01)  # Ensure reader 2 attempts acquisition

    assert len(tbl.waiters) == 2
    assert tbl.waiters[1].backend_id == "reader-api-fast"
    assert not reader2_task.done()  # API reader is frozen in queue!

    # 4. Release reader 1: DDL should now be granted, but reader 2 still waits!
    await mgr.release("reader-slow", "users")
    holder_ddl = await ddl_task
    events.append("ddl-acquired")
    assert holder_ddl.backend_id == "ddl-migration"

    await asyncio.sleep(0.01)
    assert not reader2_task.done()  # Reader 2 still blocked behind DDL!
    assert len(tbl.holders) == 1
    assert tbl.holders[0].backend_id == "ddl-migration"

    # 5. Release DDL: now reader 2 is finally granted!
    await mgr.release("ddl-migration", "users")
    holder_reader2 = await reader2_task
    events.append("reader2-acquired")
    assert holder_reader2.backend_id == "reader-api-fast"

    assert events == ["reader1-acquired", "ddl-acquired", "reader2-acquired"]
    await mgr.release("reader-api-fast", "users")


@pytest.mark.asyncio
@pytest.mark.unit
async def test_pg_blocking_pids_and_stat_activity_forensics() -> None:
    """Verify that pg_blocking_pids and pg_stat_activity identify the true root blocker."""
    mgr = PostgresLockManager()

    # Backend 1: slow report query
    await mgr.acquire(
        backend_id="pid-101",
        relation="users",
        mode=LockMode.ACCESS_SHARE,
        query="SELECT * FROM users",
    )

    # Backend 2: DDL waiting for ACCESS_EXCLUSIVE
    ddl_task = asyncio.create_task(
        mgr.acquire(
            backend_id="pid-102",
            relation="users",
            mode=LockMode.ACCESS_EXCLUSIVE,
            query="ALTER TABLE users ADD COLUMN email_verified boolean",
        )
    )
    await asyncio.sleep(0.01)

    # Backend 3: API SELECT waiting for ACCESS_SHARE
    api_task = asyncio.create_task(
        mgr.acquire(
            backend_id="pid-103",
            relation="users",
            mode=LockMode.ACCESS_SHARE,
            query="SELECT id FROM users WHERE id = 1",
        )
    )
    await asyncio.sleep(0.01)

    # Inspect blocking tree
    blockers_of_ddl = await mgr.get_blocking_pids("pid-102", "users")
    assert blockers_of_ddl == ["pid-101"]

    blockers_of_api = await mgr.get_blocking_pids("pid-103", "users")
    assert "pid-102" in blockers_of_api

    # Inspect pg_stat_activity
    activity = await mgr.get_stat_activity()
    assert len(activity) == 3

    waiting_sessions = [s for s in activity if s["wait_event_type"] == "Lock"]
    assert len(waiting_sessions) == 2
    assert {s["pid"] for s in waiting_sessions} == {"pid-102", "pid-103"}

    # Cleanup
    await mgr.release("pid-101", "users")
    await ddl_task
    await mgr.release("pid-102", "users")
    await api_task
    await mgr.release("pid-103", "users")


@pytest.mark.asyncio
@pytest.mark.unit
async def test_connection_pool_exhaustion_under_lock_convoy() -> None:
    """Demonstrate that lock queue blockage quickly exhausts application connection pool."""
    lock_mgr = PostgresLockManager()
    pool = DatabaseConnectionPool(lock_mgr, max_size=2, timeout_s=0.05)

    # Checkout conn 1 and hold ACCESS_SHARE (slow query)
    conn1 = await pool.checkout()
    t1 = asyncio.create_task(
        conn1.execute_query("users", LockMode.ACCESS_SHARE, "SLOW QUERY", duration_s=0.2)
    )
    await asyncio.sleep(0.01)

    # Checkout conn 2 for DDL; DDL waits for ACCESS_EXCLUSIVE
    conn2 = await pool.checkout()
    t2 = asyncio.create_task(
        conn2.execute_query(
            "users", LockMode.ACCESS_EXCLUSIVE, "ALTER TABLE users ADD COLUMN c int"
        )
    )
    await asyncio.sleep(0.01)

    assert pool.checked_out_count == 2
    assert pool.available_count == 0

    # Incoming connection 3 cannot checkout because pool is exhausted
    with pytest.raises(PoolTimeoutError) as exc_info:
        await pool.checkout(timeout_s=0.02)

    assert "QueuePool limit of size 2 overflow 0 reached" in str(exc_info.value)

    # Clean up background tasks
    await t1
    await pool.checkin(conn1)
    await t2
    await pool.checkin(conn2)


@pytest.mark.asyncio
@pytest.mark.unit
async def test_api_504_gateway_timeout_and_healthcheck_failure() -> None:
    """Prove that an unbuffered lock convoy causes HTTP 504 and 503 health check collapse."""
    lock_mgr = PostgresLockManager()
    pool = DatabaseConnectionPool(lock_mgr, max_size=2, timeout_s=0.05)
    app = create_app(pool)

    # 1. Start a slow analytical query holding ACCESS_SHARE
    slow_conn = await pool.checkout()
    slow_task = asyncio.create_task(
        slow_conn.execute_query("users", LockMode.ACCESS_SHARE, "REPORT QUERY", duration_s=0.3)
    )
    await asyncio.sleep(0.01)

    # 2. DDL migration acquires conn 2 and queues waiting for ACCESS_EXCLUSIVE
    ddl_conn = await pool.checkout()
    ddl_task = asyncio.create_task(
        ddl_conn.execute_query(
            "users", LockMode.ACCESS_EXCLUSIVE, "ALTER TABLE users ADD COLUMN status text"
        )
    )
    await asyncio.sleep(0.01)

    # At this point, pool is 100% saturated (2 of 2 checked out)
    assert pool.available_count == 0

    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        # 3. New API request cannot get a connection -> 504 Gateway Timeout
        resp = await client.get("/users/42")
        assert resp.status_code == 504
        assert "Database connection pool exhausted" in resp.json()["detail"]

        # 4. Kubernetes health check probe fails -> 503 Service Unavailable
        health_resp = await client.get("/healthz")
        assert health_resp.status_code == 503
        assert health_resp.json()["status"] == "unhealthy"

    # Clean up
    await slow_task
    await pool.checkin(slow_conn)
    await ddl_task
    await pool.checkin(ddl_conn)


@pytest.mark.asyncio
@pytest.mark.unit
async def test_mitigation_lock_timeout_aborts_ddl_and_drains_convoy() -> None:
    """Prove that SET LOCAL lock_timeout fails fast, releasing waitMask and saving the API."""
    lock_mgr = PostgresLockManager()
    pool = DatabaseConnectionPool(lock_mgr, max_size=2, timeout_s=0.05)
    app = create_app(pool)

    # 1. Slow reader holds ACCESS_SHARE for 150ms
    slow_conn = await pool.checkout()
    slow_task = asyncio.create_task(
        slow_conn.execute_query("users", LockMode.ACCESS_SHARE, "REPORT QUERY", duration_s=0.15)
    )
    await asyncio.sleep(0.01)

    # 2. DDL attempts acquisition with lock_timeout_s = 0.04 (40ms)
    ddl_conn = await pool.checkout()
    with pytest.raises(LockNotAvailableError) as exc_info:
        await ddl_conn.execute_query(
            "users",
            LockMode.ACCESS_EXCLUSIVE,
            "ALTER TABLE users ADD COLUMN c text",
            lock_timeout_s=0.04,
        )
    assert exc_info.value.sqlstate == "55P03"

    # DDL failed fast! Checkin connection
    await pool.checkin(ddl_conn)
    assert pool.available_count == 1  # 1 connection freed!

    # 3. Now API requests can checkout the connection and execute
    transport = httpx.ASGITransport(app=app)
    async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
        resp = await client.get("/users/101")
        assert resp.status_code == 200
        assert resp.json()["user_id"] == "101"

        # Health check is healthy
        health_resp = await client.get("/healthz")
        assert health_resp.status_code == 200
        assert health_resp.json()["status"] == "healthy"

    await slow_task
    await pool.checkin(slow_conn)


@pytest.mark.asyncio
@pytest.mark.unit
async def test_migration_retry_loop_eventual_success() -> None:
    """Verify that safe migration retries with backoff and succeeds when blockers clear."""
    lock_mgr = PostgresLockManager()

    # Slow query holds lock for 50ms
    await lock_mgr.acquire("slow-pid", "users", LockMode.ACCESS_SHARE, "SLOW BATCH QUERY")

    async def release_after_delay() -> None:
        await asyncio.sleep(0.04)
        await lock_mgr.release("slow-pid", "users")

    release_task = asyncio.create_task(release_after_delay())

    # Migration with lock_timeout=0.02 and retries
    results = await run_safe_migration(
        lock_mgr=lock_mgr,
        backend_id="migration-runner",
        relation="users",
        ddl_statement="ALTER TABLE users ADD COLUMN updated_at timestamp",
        lock_timeout_s=0.02,
        max_retries=4,
        initial_backoff_s=0.015,
    )

    await release_task

    assert len(results) >= 2
    assert results[0].success is False
    assert "55P03" in (results[0].error or "")
    assert results[-1].success is True
