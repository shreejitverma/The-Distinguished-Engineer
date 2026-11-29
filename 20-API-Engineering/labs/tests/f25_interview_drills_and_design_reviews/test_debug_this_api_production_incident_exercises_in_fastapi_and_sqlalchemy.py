"""Test suite for Debug-This-API production incident drills in FastAPI + SQLAlchemy.

Verifies failure reproduction and architectural fixes across all 10 drills.
Every test is hermetic, in-process, and marked @pytest.mark.unit.
"""

from __future__ import annotations

import asyncio
import gc
import threading
from contextlib import asynccontextmanager
from typing import TYPE_CHECKING

import httpx
import pytest
from sqlalchemy import select
from sqlalchemy.exc import (
    IllegalStateChangeError,
    InvalidRequestError,
    MissingGreenlet,
    PendingRollbackError,
    StatementError,
)
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from api_labs.f25_interview_drills_and_design_reviews.production_incident_drills import (
    AuditLog,
    Department,
    Employee,
    EventLog,
    SessionLeakTracker,
    TenantInvoice,
    UniqueItem,
    Wallet,
    broken_access_lazy_relationship,
    broken_blocking_async_streaming_generator,
    broken_bulk_query_identity_map_leak,
    broken_concurrent_session_usage,
    broken_debit_balance,
    broken_dependency_with_leak,
    broken_retry_loop_without_rollback,
    broken_sync_in_async_endpoint,
    create_incident_drills_app,
    fixed_async_offload_endpoint,
    fixed_async_streaming_generator,
    fixed_atomic_debit_balance,
    fixed_bulk_query_core_or_expunge,
    fixed_concurrent_session_usage,
    fixed_dependency_guaranteed_cleanup,
    fixed_eager_load_relationship,
    fixed_retry_loop_with_rollback,
    init_drill_db,
    offloaded_sync_streaming_generator,
)

if TYPE_CHECKING:
    from collections.abc import AsyncGenerator, Awaitable, Callable


async def _loop_ticks_during(work: Callable[[], Awaitable[object]]) -> int:
    """Count how often a concurrently scheduled task ran while `work` was awaited."""
    ticks = 0
    stop = False

    async def ticker() -> None:
        nonlocal ticks
        while not stop:
            ticks += 1
            await asyncio.sleep(0)

    task = asyncio.create_task(ticker())
    try:
        await work()
    finally:
        observed = ticks
        stop = True
        await task
    return observed


@asynccontextmanager
async def drill_session_maker() -> AsyncGenerator[async_sessionmaker[AsyncSession], None]:
    """Provide an in-memory SQLite database harness for drill tests."""
    engine = await init_drill_db("sqlite+aiosqlite:///:memory:")
    sm = async_sessionmaker(engine, expire_on_commit=False)
    try:
        yield sm
    finally:
        await engine.dispose()


# ---------------------------------------------------------------------------
# Drill 1: Threadpool Starvation and Event Loop Blocking
# ---------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_01_event_loop_blocking_vs_cooperative_yield() -> None:
    """Drill 1: Verify sync blocking freezes concurrent coroutine while async offload yields."""
    # Broken: time.sleep inside async def never suspends, so no other task runs at all
    assert await _loop_ticks_during(broken_sync_in_async_endpoint) == 0
    # Fixed: the await hands control back to the loop, so the ticker progresses
    assert await _loop_ticks_during(fixed_async_offload_endpoint) > 0

    async with drill_session_maker() as test_db:
        engine = test_db.kw["bind"]
        app = create_incident_drills_app(engine)
        transport = httpx.ASGITransport(app=app)

        async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
            resp = await client.get("/drill1/fixed")
            assert resp.status_code == 200
            assert resp.json() == {"status": "ok"}


# ---------------------------------------------------------------------------
# Drill 2: Concurrent Operations on a Single AsyncSession
# ---------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_02_shared_async_session_concurrency_collision() -> None:
    """Drill 2: Verify sharing AsyncSession across tasks raises InvalidRequestError."""
    async with drill_session_maker() as test_db:
        async with test_db() as session:
            with pytest.raises((InvalidRequestError, IllegalStateChangeError)):
                await broken_concurrent_session_usage(session)

        # Fixed: independent sessions for concurrent tasks succeed
        r1, r2 = await fixed_concurrent_session_usage(test_db)
        assert r1 == 1
        assert r2 == 1


# ---------------------------------------------------------------------------
# Drill 3: ORM N+1 Query Cascade & MissingGreenlet
# ---------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_03_lazy_load_missing_greenlet_and_eager_fix() -> None:
    """Drill 3: Verify lazy loading raises MissingGreenlet; selectinload succeeds."""
    async with drill_session_maker() as test_db:
        async with test_db() as session:
            dept = Department(name="Engineering")
            emp1 = Employee(name="Alice", department=dept)
            emp2 = Employee(name="Bob", department=dept)
            session.add_all([dept, emp1, emp2])
            await session.commit()
            dept_id = dept.id

        # Broken: lazy dept.employees raises MissingGreenlet, wrapped in StatementError
        async with test_db() as session:
            with pytest.raises((MissingGreenlet, StatementError)):
                await broken_access_lazy_relationship(session, dept_id)

        # Fixed: explicit selectinload loads employees cleanly
        async with test_db() as session:
            employees = await fixed_eager_load_relationship(session, dept_id)
            assert len(employees) == 2
            assert {e.name for e in employees} == {"Alice", "Bob"}


# ---------------------------------------------------------------------------
# Drill 4: Connection Pool Exhaustion on Task Cancellation
# ---------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_04_session_leak_on_cancellation_and_guaranteed_cleanup() -> None:
    """Drill 4: Verify broken dependency leaks session on cancel; try-finally cleans up."""
    async with drill_session_maker() as test_db:
        # FastAPI wraps an async-generator dependency in contextlib.asynccontextmanager
        # (fastapi/dependencies/utils.py); an exception in the endpoint, including
        # CancelledError, is thrown into the generator at its `yield`.
        tracker_broken = SessionLeakTracker()
        broken_cm = asynccontextmanager(broken_dependency_with_leak)

        with pytest.raises(asyncio.CancelledError):
            async with broken_cm(test_db, tracker_broken):
                raise asyncio.CancelledError()
        # Leaked: the code after `yield` never ran, so close() was never awaited
        assert tracker_broken.leaked == 1

        tracker_fixed = SessionLeakTracker()
        fixed_cm = asynccontextmanager(fixed_dependency_guaranteed_cleanup)

        with pytest.raises(asyncio.CancelledError):
            async with fixed_cm(test_db, tracker_fixed):
                raise asyncio.CancelledError()
        # Guaranteed cleanup: the finally block closed the session
        assert tracker_fixed.leaked == 0

        # A plain endpoint exception leaks the broken dependency the same way
        tracker_exc = SessionLeakTracker()
        with pytest.raises(RuntimeError):
            async with broken_cm(test_db, tracker_exc):
                raise RuntimeError("endpoint failed")
        assert tracker_exc.leaked == 1


# ---------------------------------------------------------------------------
# Drill 5: Monotonic Memory Leak in Bulk Queries via Identity Map
# ---------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_05_identity_map_accumulation_and_core_fix() -> None:
    """Drill 5: Verify ORM scalars hold strong refs in identity map while Core stays empty."""
    async with drill_session_maker() as test_db:
        async with test_db() as session:
            logs = [AuditLog(action=f"login_event_{i}") for i in range(50)]
            session.add_all(logs)
            await session.commit()

        # Broken: loading 50 entities fills identity_map with 50 objects
        async with test_db() as session:
            map_size_broken = await broken_bulk_query_identity_map_leak(session)
            assert map_size_broken == 50

        # Fixed: Core projection leaves identity map completely empty (0 entries)
        async with test_db() as session:
            map_size_fixed = await fixed_bulk_query_core_or_expunge(session)
            assert map_size_fixed == 0

        # The identity map is weak-referencing: unmodified instances are released
        # as soon as the application drops its own references.
        async with test_db() as session:
            rows = list((await session.execute(select(AuditLog))).scalars().all())
            assert len(session.identity_map) == 50
            del rows
            gc.collect()
            assert len(session.identity_map) == 0

            # Modified (dirty) instances are held strongly until flush or expunge
            rows = list((await session.execute(select(AuditLog))).scalars().all())
            for row in rows:
                row.action += "_edited"
            del rows
            gc.collect()
            assert len(session.identity_map) == 50
            session.expunge_all()
            assert len(session.identity_map) == 0


# ---------------------------------------------------------------------------
# Drill 6: Broken Retries and PendingRollbackError
# ---------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_06_pending_rollback_error_on_unrolled_back_retry() -> None:
    """Drill 6: Verify retrying on failed transaction raises PendingRollbackError."""
    async with drill_session_maker() as test_db:
        async with test_db() as session:
            item = UniqueItem(sku="SKU-EXISTING")
            session.add(item)
            await session.commit()

        # Broken: retry without rollback raises PendingRollbackError
        async with test_db() as session:
            with pytest.raises(PendingRollbackError):
                await broken_retry_loop_without_rollback(session, sku="SKU-EXISTING")

        # Fixed: rollback before retry recovers session transaction
        async with test_db() as session:
            success = await fixed_retry_loop_with_rollback(
                session, sku="SKU-EXISTING", fallback_sku="SKU-NEW"
            )
            assert success is True


# ---------------------------------------------------------------------------
# Drill 7: Broken Object-Level Authorization (BOLA / IDOR)
# ---------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_07_bola_vulnerability_and_tenant_scoped_fix() -> None:
    """Drill 7: Verify broken endpoint leaks cross-tenant invoice; fixed returns 404."""
    async with drill_session_maker() as test_db:
        async with test_db() as session:
            inv_a = TenantInvoice(
                tenant_id="tenant_alpha", amount_cents=10000, description="Secret Alpha"
            )
            inv_b = TenantInvoice(
                tenant_id="tenant_beta", amount_cents=20000, description="Secret Beta"
            )
            session.add_all([inv_a, inv_b])
            await session.commit()
            inv_a_id = inv_a.id

        engine = test_db.kw["bind"]
        app = create_incident_drills_app(engine)
        transport = httpx.ASGITransport(app=app)

        async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
            # Broken: Tenant Beta can read Tenant Alpha's invoice (BOLA vulnerability!)
            resp_broken = await client.get(f"/drill7/broken/{inv_a_id}")
            assert resp_broken.status_code == 200
            assert resp_broken.json()["tenant_id"] == "tenant_alpha"

            # Fixed: Tenant Beta gets 404 Not Found when attempting to access Alpha's invoice
            resp_fixed = await client.get(
                f"/drill7/fixed/{inv_a_id}", params={"caller_tenant": "tenant_beta"}
            )
            assert resp_fixed.status_code == 404
            assert resp_fixed.json()["detail"] == "Invoice not found"


# ---------------------------------------------------------------------------
# Drill 8: Unbounded Pagination and Memory Exhaustion
# ---------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_08_unbounded_pagination_and_query_validation() -> None:
    """Drill 8: Verify unbounded limit allowed by broken; rejected with 422 by fixed."""
    async with drill_session_maker() as test_db:
        async with test_db() as session:
            events = [EventLog(message=f"msg_{i}") for i in range(10)]
            session.add_all(events)
            await session.commit()

        engine = test_db.kw["bind"]
        app = create_incident_drills_app(engine)
        transport = httpx.ASGITransport(app=app)

        async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
            # Broken: client passes limit=10000, endpoint processes without validation
            resp_broken = await client.get("/drill8/broken", params={"limit": 10000})
            assert resp_broken.status_code == 200

            # Fixed: client passes limit=10000, FastAPI validator rejects with 422
            resp_fixed = await client.get("/drill8/fixed", params={"limit": 10000})
            assert resp_fixed.status_code == 422
            # Valid bounded query returns 200
            resp_valid = await client.get("/drill8/fixed", params={"limit": 5, "offset": 0})
            assert resp_valid.status_code == 200
            assert len(resp_valid.json()) == 5


# ---------------------------------------------------------------------------
# Drill 9: Synchronous Streaming Generator
# ---------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_09_streaming_response_async_generator() -> None:
    """Drill 9: Verify blocking async generator starves the loop; sync is offloaded."""

    async def drain(gen: AsyncGenerator[bytes, None]) -> list[bytes]:
        return [chunk async for chunk in gen]

    # Broken: time.sleep inside an async generator never yields to the event loop
    assert await _loop_ticks_during(lambda: drain(broken_blocking_async_streaming_generator())) == 0
    # Fixed: await asyncio.sleep between chunks lets other tasks run
    assert await _loop_ticks_during(lambda: drain(fixed_async_streaming_generator())) > 0

    async with drill_session_maker() as test_db:
        engine = test_db.kw["bind"]
        app = create_incident_drills_app(engine)
        transport = httpx.ASGITransport(app=app)

        async with httpx.AsyncClient(transport=transport, base_url="http://test") as client:
            for path in ("/drill9/broken", "/drill9/offloaded", "/drill9/fixed"):
                resp = await client.get(path)
                assert resp.status_code == 200
                assert "data: chunk 0" in resp.text
                assert "data: chunk 2" in resp.text

    # A sync generator handed to StreamingResponse is wrapped in iterate_in_threadpool,
    # so each next() runs on an AnyIO worker thread, never on the event loop thread.
    from fastapi.responses import StreamingResponse

    thread_ids: list[int] = []
    response = StreamingResponse(offloaded_sync_streaming_generator(thread_ids))
    chunks = [chunk async for chunk in response.body_iterator]
    assert len(chunks) == 3
    assert len(thread_ids) == 3
    assert threading.get_ident() not in thread_ids


# ---------------------------------------------------------------------------
# Drill 10: Race Condition / Lost Updates on Balances
# ---------------------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_10_lost_update_race_condition_and_atomic_fix() -> None:
    """Drill 10: Verify concurrent debits cause overdraft in broken; prevented by atomic update."""
    async with drill_session_maker() as test_db:
        # 1. Broken race condition: balance is 100, two concurrent requests each debit 100
        async with test_db() as session:
            w_broken = Wallet(balance=100)
            session.add(w_broken)
            await session.commit()
            w_broken_id = w_broken.id

        async with test_db() as s1, test_db() as s2:
            res1, res2 = await asyncio.gather(
                broken_debit_balance(s1, w_broken_id, 100),
                broken_debit_balance(s2, w_broken_id, 100),
            )
            # In broken read-modify-write with slight delay, both transactions see balance >= 100!
            assert res1 is True
            assert res2 is True

        # 2. Fixed atomic update: balance is 100, two concurrent requests each debit 100
        async with test_db() as session:
            w_fixed = Wallet(balance=100)
            session.add(w_fixed)
            await session.commit()
            w_fixed_id = w_fixed.id

        async with test_db() as s1, test_db() as s2:
            r1, r2 = await asyncio.gather(
                fixed_atomic_debit_balance(s1, w_fixed_id, 100),
                fixed_atomic_debit_balance(s2, w_fixed_id, 100),
            )
            # Exactly one debit succeeds; the other is rejected (insufficient funds)
            assert (r1 is True and r2 is False) or (r1 is False and r2 is True)

        async with test_db() as session:
            final_wallet = (
                await session.execute(select(Wallet).where(Wallet.id == w_fixed_id))
            ).scalar_one()
            assert final_wallet.balance == 0  # No negative balance!
