"""15 Asyncio and SQLAlchemy 2.1.8 Concurrency Traps and Predict-the-Output Drills.

Demonstrates low-level mechanics of:
1. Swallowed CancelledError (BaseException vs Exception)
2. Unshielded cleanup in finally blocks vs asyncio.shield
3. Python 3.11+ cancellation counter (Task.cancelling and Task.uncancel)
4. asyncio.TaskGroup sibling cancellation and filtered CancelledError
5. Python 3.12+ eager task factory execution reordering
6. SQLAlchemy 2.x MissingGreenlet on expired scalar attributes after commit
7. MissingGreenlet on unloaded relationships vs selectinload
8. AsyncSession.run_sync passing async def coroutines
9. Concurrent operations on a single AsyncSession
10. Lost update anomaly in concurrent read-modify-write
11. Optimistic locking and StaleDataError with version_id_col
12. PendingRollbackError after exception during flush
13. asyncio.timeout partial flush and dirty session state
14. DetachedInstanceError vs AsyncSession.merge
15. asyncio.gather(return_exceptions=True) masking transaction failures
"""

from __future__ import annotations

import asyncio
from typing import Any

from sqlalchemy import ForeignKey, String, exc, inspect, select, text, update
from sqlalchemy.ext.asyncio import (
    AsyncEngine,
    async_sessionmaker,
    create_async_engine,
)
from sqlalchemy.orm import (
    DeclarativeBase,
    Mapped,
    mapped_column,
    relationship,
    selectinload,
)
from sqlalchemy.orm.exc import DetachedInstanceError, StaleDataError

# --- Database Models ---------------------------------------------------------


class Base(DeclarativeBase):
    pass


class User(Base):
    __tablename__ = "users"

    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(50))
    addresses: Mapped[list[Address]] = relationship(
        back_populates="user",
        lazy="select",
    )


class Address(Base):
    __tablename__ = "addresses"

    id: Mapped[int] = mapped_column(primary_key=True)
    email: Mapped[str] = mapped_column(String(100))
    user_id: Mapped[int] = mapped_column(ForeignKey("users.id"))
    user: Mapped[User] = relationship(back_populates="addresses")


class Account(Base):
    __tablename__ = "accounts"

    id: Mapped[int] = mapped_column(primary_key=True)
    balance: Mapped[int] = mapped_column(default=0)


class VersionedItem(Base):
    __tablename__ = "versioned_items"

    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(50))
    version: Mapped[int] = mapped_column(default=1)

    __mapper_args__ = {"version_id_col": version}  # noqa: RUF012


async def create_tables(engine: AsyncEngine) -> None:
    """Create all database tables for testing."""
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)


# --- Drill 1: Swallowed CancelledError ---------------------------------------


async def drill_01_swallow_cancellation(swallow: bool) -> tuple[bool, str]:
    """Demonstrate how catching BaseException vs Exception affects cancellation."""
    trace: list[str] = []

    async def worker() -> str:
        try:
            await asyncio.sleep(0.05)
            return "completed"
        except BaseException as e:
            if swallow and isinstance(e, asyncio.CancelledError):
                trace.append("swallowed")
                return "recovered_from_cancel"
            raise

    task = asyncio.create_task(worker())
    await asyncio.sleep(0.005)
    task.cancel()

    try:
        res = await task
        return task.cancelled(), res
    except asyncio.CancelledError:
        return task.cancelled(), "raised_cancelled_error"


# --- Drill 2: Unshielded Cleanup in finally: vs asyncio.shield ---------------


async def drill_02_shielded_vs_unshielded_cleanup() -> tuple[list[str], bool, bool]:
    """Demonstrate asyncio.shield behavior when the outer task is cancelled."""
    trace: list[str] = []
    inner_completed = False

    async def critical_cleanup() -> None:
        nonlocal inner_completed
        trace.append("cleanup_start")
        await asyncio.sleep(0.04)
        inner_completed = True
        trace.append("cleanup_end")

    async def outer_worker() -> None:
        try:
            # Shielding protects the cleanup coroutine from outer cancellation
            await asyncio.shield(critical_cleanup())
            trace.append("worker_done")
        except asyncio.CancelledError:
            trace.append("worker_cancelled_during_shield")
            raise

    task = asyncio.create_task(outer_worker())
    await asyncio.sleep(0.01)  # Let worker enter cleanup
    task.cancel()  # Cancel worker while awaiting shield

    try:
        await task
    except asyncio.CancelledError:
        trace.append("outer_cancelled_caught")

    # The outer task raised CancelledError immediately, but shielded cleanup is still running
    immediate_completed = inner_completed
    await asyncio.sleep(0.05)  # Let shielded coroutine finish in the background
    eventual_completed = inner_completed
    return trace, immediate_completed, eventual_completed


# --- Drill 3: Python 3.11+ Cancellation Level Counter ------------------------


async def drill_03_cancelling_counter(
    call_uncancel: bool,
) -> tuple[int, int, int, int]:
    """Demonstrate Task.cancelling() counter and Task.uncancel()."""

    async def worker() -> tuple[int, int, int, int]:
        task = asyncio.current_task()
        if task is None:
            raise RuntimeError("no active task")

        # Cancel the task twice: increments cancellation counter
        task.cancel()
        task.cancel()
        count_initial = task.cancelling()

        if call_uncancel:
            # Each uncancel() decrements the counter
            _ = task.uncancel()
            count_mid = task.cancelling()
            rem_after_second = task.uncancel()
            count_final = task.cancelling()
        else:
            # Without uncancel(), counter stays at 2
            count_mid = count_initial
            rem_after_second = count_initial
            count_final = count_initial

        # Clear remaining cancellations before returning so task completes normally
        while task.uncancel() > 0:
            pass

        return count_initial, count_mid, count_final, rem_after_second

    child = asyncio.create_task(worker())
    try:
        return await child
    except asyncio.CancelledError:
        # CPython 3.12 Task.uncancel() decrements the counter but never clears
        # the pending _must_cancel flag, so the task still ends cancelled when
        # its coroutine returns. CPython 3.13 clears the flag when the count
        # reaches zero (gh-116720, GH-117407). -1 marks that outcome.
        return (-1, -1, -1, -1)


async def drill_03_leftover_count_after_swallow(use_taskgroup: bool) -> tuple[int, str]:
    """Show where a swallowed cancellation's leftover count actually bites.

    The task is cancelled twice and swallows the single CancelledError without
    calling uncancel(), so cancelling() stays at 2. A plain await afterwards
    runs normally; a later failing TaskGroup sees cancelling() > 0 in
    TaskGroup.__aexit__ and re-cancels the parent task.
    """

    async def boom() -> None:
        raise ValueError("child failed")

    async def worker() -> tuple[int, str]:
        swallowed = False
        try:
            await asyncio.sleep(1.0)
        except asyncio.CancelledError:
            swallowed = True  # swallowed without uncancel()
        if not swallowed:
            raise RuntimeError("worker was not cancelled")
        task = asyncio.current_task()
        if task is None:
            raise RuntimeError("no active task")
        leftover = task.cancelling()
        if use_taskgroup:
            try:
                async with asyncio.TaskGroup() as tg:
                    tg.create_task(boom())
                    await asyncio.sleep(1.0)
            except* ValueError:
                pass
        try:
            await asyncio.sleep(0.005)
            return leftover, "next_await_ok"
        except asyncio.CancelledError:
            return leftover, "next_await_cancelled"

    child = asyncio.create_task(worker())
    await asyncio.sleep(0)
    child.cancel()
    child.cancel()
    return await child


# --- Drill 4: TaskGroup Sibling Cancellation --------------------------------


async def drill_04_taskgroup_sibling_cancellation() -> tuple[list[str], list[str]]:
    """Demonstrate that TaskGroup filters out CancelledError from cancelled siblings."""
    events: list[str] = []
    handled_errors: list[str] = []

    async def failing_child() -> None:
        await asyncio.sleep(0.005)
        events.append("child_1_raising")
        raise ValueError("child_1_failed")

    async def sibling_child() -> None:
        try:
            await asyncio.sleep(1.0)
        except asyncio.CancelledError:
            events.append("child_2_cancelled")
            raise

    try:
        async with asyncio.TaskGroup() as tg:
            tg.create_task(failing_child())
            tg.create_task(sibling_child())
    except* ValueError as eg:
        for err in eg.exceptions:
            handled_errors.append(type(err).__name__)
    except* asyncio.CancelledError:
        handled_errors.append("CancelledError_surfaced")

    return events, handled_errors


# --- Drill 5: Eager Task Factory Execution Reordering ------------------------


async def drill_05_eager_task_factory(eager: bool) -> list[str]:
    """Demonstrate how eager task factory reorders synchronous preambles."""
    trace: list[str] = []
    loop = asyncio.get_running_loop()
    original_factory = loop.get_task_factory()

    if eager:
        loop.set_task_factory(asyncio.eager_task_factory)

    try:

        async def worker() -> None:
            trace.append("worker_preamble")
            await asyncio.sleep(0.005)
            trace.append("worker_post_await")

        task = loop.create_task(worker())
        trace.append("caller_after_create_task")
        await task
    finally:
        loop.set_task_factory(original_factory)

    return trace


# --- Drill 6: MissingGreenlet on Expired Scalar After Commit -----------------


async def drill_06_missing_greenlet_expired_scalar(
    expire_on_commit: bool,
) -> tuple[str, str | None]:
    """Demonstrate MissingGreenlet on scalar column access after commit."""
    engine = create_async_engine("sqlite+aiosqlite:///:memory:")
    await create_tables(engine)
    session_factory = async_sessionmaker(engine, expire_on_commit=expire_on_commit)

    try:
        async with session_factory() as session:
            user = User(id=1, name="Alice")
            session.add(user)
            await session.commit()

            # Attempt synchronous scalar attribute read
            try:
                name = user.name
                return name, None
            except exc.StatementError as e:
                orig_name = type(e.orig).__name__ if e.orig else type(e).__name__
                return "failed", orig_name
    finally:
        await engine.dispose()


# --- Drill 7: MissingGreenlet on Unloaded Relationship ----------------------


async def drill_07_missing_greenlet_unloaded_relationship(
    use_selectinload: bool,
) -> tuple[int, str | None]:
    """Demonstrate MissingGreenlet on relationship lazy loading vs selectinload."""
    engine = create_async_engine("sqlite+aiosqlite:///:memory:")
    await create_tables(engine)
    session_factory = async_sessionmaker(engine, expire_on_commit=False)

    try:
        async with session_factory() as session:
            user = User(id=1, name="Bob")
            session.add(user)
            addr = Address(id=10, email="bob@example.com", user=user)
            session.add(addr)
            await session.commit()

        async with session_factory() as session:
            if use_selectinload:
                stmt = select(User).where(User.id == 1).options(selectinload(User.addresses))
                loaded_user = (await session.execute(stmt)).scalar_one()
            else:
                stmt = select(User).where(User.id == 1)
                loaded_user = (await session.execute(stmt)).scalar_one()

            try:
                address_count = len(loaded_user.addresses)
                return address_count, None
            except exc.StatementError as e:
                orig_name = type(e.orig).__name__ if e.orig else type(e).__name__
                return -1, orig_name
    finally:
        await engine.dispose()


# --- Drill 8: AsyncSession.run_sync Passing async def Coroutine -------------


async def drill_08_run_sync_coroutine_trap() -> tuple[bool, bool]:
    """Demonstrate that passing async def to run_sync returns an unawaited coroutine."""
    engine = create_async_engine("sqlite+aiosqlite:///:memory:")
    await create_tables(engine)
    session_factory = async_sessionmaker(engine)

    try:
        async with session_factory() as session:

            async def invalid_sync_fn(sync_session: Any) -> int:
                return 42

            # run_sync expects a sync callable; passing an async def returns a coroutine object
            result = await session.run_sync(invalid_sync_fn)
            is_coro = asyncio.iscoroutine(result)
            if is_coro:
                result.close()  # clean up unawaited coroutine
            return is_coro, True
    finally:
        await engine.dispose()


# --- Drill 9: Concurrent Operations on a Single AsyncSession ----------------


async def drill_09_concurrent_session_collision() -> str:
    """Demonstrate InvalidRequestError when two tasks share one AsyncSession."""
    engine = create_async_engine("sqlite+aiosqlite:///:memory:")
    # Do NOT warm up the engine, so connection provisioning happens under concurrency
    session_factory = async_sessionmaker(engine)

    try:
        async with session_factory() as session:
            # Launch two queries concurrently on the same session
            task1 = asyncio.create_task(session.execute(text("SELECT 1")))
            task2 = asyncio.create_task(session.execute(text("SELECT 2")))

            results = await asyncio.gather(task1, task2, return_exceptions=True)
            for r in results:
                if isinstance(r, (exc.InvalidRequestError, exc.IllegalStateChangeError)):
                    return type(r).__name__
            return "no_error"
    finally:
        await engine.dispose()


# --- Drill 10: Lost Update Anomaly in Concurrent Read-Modify-Write ----------


async def drill_10_lost_update_vs_atomic(use_atomic: bool) -> int:
    """Demonstrate lost update in read-modify-write vs atomic SQL update."""
    engine = create_async_engine("sqlite+aiosqlite:///:memory:")
    await create_tables(engine)
    session_factory = async_sessionmaker(engine)

    try:
        async with session_factory() as session:
            session.add(Account(id=1, balance=100))
            await session.commit()

        if use_atomic:

            async def deposit_atomic(amount: int) -> None:
                async with session_factory() as s:
                    stmt = (
                        update(Account)
                        .where(Account.id == 1)
                        .values(balance=Account.balance + amount)
                    )
                    await s.execute(stmt)
                    await s.commit()

            await asyncio.gather(deposit_atomic(50), deposit_atomic(50))
        else:

            async def deposit_rmw(amount: int, pause: float) -> None:
                async with session_factory() as s:
                    acc = (await s.execute(select(Account).where(Account.id == 1))).scalar_one()
                    current = acc.balance
                    await asyncio.sleep(pause)
                    acc.balance = current + amount
                    await s.commit()

            # Task 1 reads 100, waits 0.02s, writes 150
            # Task 2 reads 100, waits 0.005s, writes 150
            await asyncio.gather(deposit_rmw(50, 0.02), deposit_rmw(50, 0.005))

        async with session_factory() as session:
            final_acc = (await session.execute(select(Account).where(Account.id == 1))).scalar_one()
            return final_acc.balance
    finally:
        await engine.dispose()


# --- Drill 11: Optimistic Locking and StaleDataError ------------------------


async def drill_11_optimistic_locking_stale_data() -> tuple[str, int]:
    """Demonstrate StaleDataError when version_id_col detect concurrent edit."""
    engine = create_async_engine("sqlite+aiosqlite:///:memory:")
    await create_tables(engine)
    session_factory = async_sessionmaker(engine)

    try:
        async with session_factory() as session:
            session.add(VersionedItem(id=1, name="Initial"))
            await session.commit()

        async with session_factory() as s1, session_factory() as s2:
            item1 = (
                await s1.execute(select(VersionedItem).where(VersionedItem.id == 1))
            ).scalar_one()
            item2 = (
                await s2.execute(select(VersionedItem).where(VersionedItem.id == 1))
            ).scalar_one()

            # S1 updates first and commits: version increments 1 -> 2
            item1.name = "Updated_By_S1"
            await s1.commit()

            # S2 tries to update with stale version 1
            item2.name = "Updated_By_S2"
            try:
                await s2.commit()
                return "committed", 2
            except StaleDataError as e:
                await s2.rollback()
                return type(e).__name__, 1
    finally:
        await engine.dispose()


# --- Drill 12: PendingRollbackError After Flush Failure ---------------------


async def drill_12_pending_rollback_after_flush() -> tuple[str, str]:
    """Demonstrate PendingRollbackError when reusing session after flush error."""
    engine = create_async_engine("sqlite+aiosqlite:///:memory:")
    await create_tables(engine)
    session_factory = async_sessionmaker(engine)

    try:
        async with session_factory() as session:
            session.add(User(id=1, name="Alice"))
            await session.flush()

            # Duplicate ID triggers IntegrityError during flush
            session.add(User(id=1, name="Duplicate"))
            first_err = ""
            try:
                await session.flush()
            except exc.IntegrityError as e:
                first_err = type(e).__name__

            # Reusing the session without rollback raises PendingRollbackError
            second_err = ""
            try:
                await session.execute(select(User))
            except exc.PendingRollbackError as e:
                second_err = type(e).__name__

            await session.rollback()
            return first_err, second_err
    finally:
        await engine.dispose()


# --- Drill 13: asyncio.timeout Partial Flush and Dirty Session --------------


async def drill_13_timeout_partial_flush() -> tuple[bool, int]:
    """Demonstrate flushed but uncommitted state remaining after a timeout."""
    engine = create_async_engine("sqlite+aiosqlite:///:memory:")
    await create_tables(engine)
    session_factory = async_sessionmaker(engine)

    try:
        async with session_factory() as session:
            session.add(User(id=1, name="Alice"))
            await session.commit()

        async with session_factory() as session:
            bob = User(id=2, name="Bob")
            try:
                async with asyncio.timeout(0.01):
                    session.add(bob)
                    await session.flush()
                    # Staged in session, now block until timeout triggers
                    await asyncio.sleep(0.05)
            except TimeoutError:
                pass

            # The flushed row is persistent in the identity map of the still-open
            # transaction; it is neither new nor dirty, so session.new and
            # session.dirty are both empty here. The identity map holds clean
            # objects weakly, so keep a strong reference (bob) to inspect it.
            staged_in_identity_map = inspect(bob).persistent and session.in_transaction()

            # The transaction was never committed; rollback discards the row
            await session.rollback()

        async with session_factory() as verify_session:
            rows = (await verify_session.execute(select(User))).scalars().all()
            db_count = len(rows)

        return staged_in_identity_map, db_count
    finally:
        await engine.dispose()


# --- Drill 14: DetachedInstanceError vs AsyncSession.merge ------------------


async def drill_14_detached_instance_vs_merge() -> tuple[str, str, bool]:
    """Demonstrate DetachedInstanceError on closed session vs merge recovery."""
    engine = create_async_engine("sqlite+aiosqlite:///:memory:")
    await create_tables(engine)
    session_factory = async_sessionmaker(engine, expire_on_commit=True)

    try:
        async with session_factory() as session:
            user = User(id=1, name="DetachedAlice")
            session.add(user)
            await session.commit()

        # Session is closed. Accessing user.name triggers DetachedInstanceError
        detached_err = ""
        try:
            _ = user.name
        except DetachedInstanceError as e:
            detached_err = type(e).__name__

        # Merge into a new session creates a fresh attached instance
        async with session_factory() as session2:
            merged_user = await session2.merge(user)
            merged_name = merged_user.name
            is_same_object = merged_user is user

        return detached_err, merged_name, is_same_object
    finally:
        await engine.dispose()


# --- Drill 15: asyncio.gather return_exceptions Masking Failure -------------


async def drill_15_gather_return_exceptions_masking() -> tuple[bool, bool, str]:
    """Demonstrate how gather(return_exceptions=True) masks failures in caller logic."""

    async def fetch_user() -> dict[str, str]:
        await asyncio.sleep(0.005)
        return {"id": "1", "name": "Alice"}

    async def fetch_permissions() -> dict[str, list[str]]:
        await asyncio.sleep(0.005)
        raise ConnectionResetError("database pool timeout")

    # Run with return_exceptions=True
    results = await asyncio.gather(fetch_user(), fetch_permissions(), return_exceptions=True)

    # Trap 1: checking all(results) evaluates to True because Exception is truthy!
    truthy_check = bool(all(results))

    # Trap 2: blind indexing crashes at runtime with AttributeError
    crashed = False
    try:
        # Caller expects a dict with get("roles"), but gets ConnectionResetError
        _ = results[1].get("roles")  # type: ignore[union-attr]
    except AttributeError:
        crashed = True

    # Proper handling: inspect with isinstance(r, BaseException)
    error_type = ""
    for r in results:
        if isinstance(r, BaseException):
            error_type = type(r).__name__

    return truthy_check, crashed, error_type
