"""Test suite for 15 Asyncio and SQLAlchemy 2.1.8 Concurrency Traps."""

from __future__ import annotations

import sys

import pytest

from api_labs.f25_interview_drills_and_design_reviews.asyncio_sqlalchemy_concurrency_drills import (
    drill_01_swallow_cancellation,
    drill_02_shielded_vs_unshielded_cleanup,
    drill_03_cancelling_counter,
    drill_03_leftover_count_after_swallow,
    drill_04_taskgroup_sibling_cancellation,
    drill_05_eager_task_factory,
    drill_06_missing_greenlet_expired_scalar,
    drill_07_missing_greenlet_unloaded_relationship,
    drill_08_run_sync_coroutine_trap,
    drill_09_concurrent_session_collision,
    drill_10_lost_update_vs_atomic,
    drill_11_optimistic_locking_stale_data,
    drill_12_pending_rollback_after_flush,
    drill_13_timeout_partial_flush,
    drill_14_detached_instance_vs_merge,
    drill_15_gather_return_exceptions_masking,
)

pytestmark = pytest.mark.filterwarnings(
    "ignore:coroutine 'Connection.cursor' was never awaited:RuntimeWarning"
)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_01_swallowed_cancelled_error() -> None:
    # When swallowed, task reports cancelled=False and returns value
    cancelled_swallowed, res_swallowed = await drill_01_swallow_cancellation(swallow=True)
    assert not cancelled_swallowed
    assert res_swallowed == "recovered_from_cancel"

    # When not swallowed, CancelledError propagates and task reports cancelled=True
    cancelled_propagated, res_propagated = await drill_01_swallow_cancellation(swallow=False)
    assert cancelled_propagated
    assert res_propagated == "raised_cancelled_error"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_02_shielded_cleanup_in_finally() -> None:
    trace, immediate_done, eventual_done = await drill_02_shielded_vs_unshielded_cleanup()
    # Outer task was immediately cancelled and caught
    assert "outer_cancelled_caught" in trace
    assert "worker_cancelled_during_shield" in trace
    # Immediately after cancel, the shielded cleanup was still in flight
    assert not immediate_done
    # But inner cleanup ran shielded to eventual completion
    assert eventual_done
    assert "cleanup_start" in trace
    assert "cleanup_end" in trace


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_03_cancelling_counter_and_uncancel() -> None:
    if sys.version_info < (3, 13):
        # 3.12: uncancel() to zero does not clear _must_cancel, so the task
        # still ends cancelled (fixed in 3.13 by gh-116720).
        assert await drill_03_cancelling_counter(call_uncancel=True) == (-1, -1, -1, -1)
        assert await drill_03_cancelling_counter(call_uncancel=False) == (-1, -1, -1, -1)
        return

    # With uncancel(), count is decremented down to 0
    c_init, c_mid, c_final, rem_2 = await drill_03_cancelling_counter(call_uncancel=True)
    assert c_init == 2
    assert c_mid == 1
    assert c_final == 0
    assert rem_2 == 0

    # Without uncancel(), count remains 2
    c_init2, c_mid2, c_final2, rem_2_no = await drill_03_cancelling_counter(call_uncancel=False)
    assert c_init2 == 2
    assert c_mid2 == 2
    assert c_final2 == 2
    assert rem_2_no == 2


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_03_leftover_count_after_swallow() -> None:
    # A plain await after the swallow is not re-cancelled
    assert await drill_03_leftover_count_after_swallow(use_taskgroup=False) == (
        2,
        "next_await_ok",
    )
    # A failing TaskGroup re-cancels the parent because cancelling() > 0
    assert await drill_03_leftover_count_after_swallow(use_taskgroup=True) == (
        2,
        "next_await_cancelled",
    )


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_04_taskgroup_sibling_cancellation() -> None:
    events, handled_errors = await drill_04_taskgroup_sibling_cancellation()
    assert "child_1_raising" in events
    assert "child_2_cancelled" in events
    # Sibling cancellation is filtered out; only ValueError is in ExceptionGroup
    assert "ValueError" in handled_errors
    assert "CancelledError_surfaced" not in handled_errors


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_05_eager_task_factory_reordering() -> None:
    trace_eager = await drill_05_eager_task_factory(eager=True)
    trace_lazy = await drill_05_eager_task_factory(eager=False)

    # Eager task runs preamble synchronously before create_task returns
    assert trace_eager == [
        "worker_preamble",
        "caller_after_create_task",
        "worker_post_await",
    ]

    # Lazy task enqueues on loop; caller continues first
    assert trace_lazy == [
        "caller_after_create_task",
        "worker_preamble",
        "worker_post_await",
    ]


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_06_missing_greenlet_expired_scalar() -> None:
    # Default expire_on_commit=True triggers MissingGreenlet on scalar access
    val_err, err_type = await drill_06_missing_greenlet_expired_scalar(expire_on_commit=True)
    assert val_err == "failed"
    assert err_type == "MissingGreenlet"

    # With expire_on_commit=False, scalar is cached and readable
    val_ok, no_err = await drill_06_missing_greenlet_expired_scalar(expire_on_commit=False)
    assert val_ok == "Alice"
    assert no_err is None


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_07_missing_greenlet_unloaded_relationship() -> None:
    # Lazy loading relationship triggers MissingGreenlet
    count_err, err_type = await drill_07_missing_greenlet_unloaded_relationship(
        use_selectinload=False
    )
    assert count_err == -1
    assert err_type == "MissingGreenlet"

    # selectinload eagerly loads relationship successfully
    count_ok, no_err = await drill_07_missing_greenlet_unloaded_relationship(use_selectinload=True)
    assert count_ok == 1
    assert no_err is None


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_08_run_sync_async_def_trap() -> None:
    is_coro, finished = await drill_08_run_sync_coroutine_trap()
    assert is_coro
    assert finished


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_09_concurrent_session_collision() -> None:
    err_name = await drill_09_concurrent_session_collision()
    # The second execute() finds the transaction in PROVISIONING_CONNECTION
    assert err_name == "InvalidRequestError"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_10_lost_update_read_modify_write() -> None:
    # Read-modify-write causes lost update (150 instead of 200)
    final_lost = await drill_10_lost_update_vs_atomic(use_atomic=False)
    assert final_lost == 150

    # Atomic SQL update avoids lost update (200)
    final_atomic = await drill_10_lost_update_vs_atomic(use_atomic=True)
    assert final_atomic == 200


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_11_optimistic_locking_stale_data() -> None:
    status, version = await drill_11_optimistic_locking_stale_data()
    assert status == "StaleDataError"
    assert version == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_12_pending_rollback_after_flush() -> None:
    first_err, second_err = await drill_12_pending_rollback_after_flush()
    assert first_err == "IntegrityError"
    assert second_err == "PendingRollbackError"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_13_timeout_partial_flush() -> None:
    staged_in_identity_map, db_count = await drill_13_timeout_partial_flush()
    # The flushed but uncommitted row survived the timeout in the identity map
    assert staged_in_identity_map
    # But it never reached the committed database
    assert db_count == 1


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_14_detached_instance_vs_merge() -> None:
    detached_err, merged_name, is_same = await drill_14_detached_instance_vs_merge()
    assert detached_err == "DetachedInstanceError"
    assert merged_name == "DetachedAlice"
    assert not is_same


@pytest.mark.unit
@pytest.mark.asyncio
async def test_drill_15_gather_return_exceptions_masking() -> None:
    truthy_check, crashed, err_type = await drill_15_gather_return_exceptions_masking()
    # Trap 1: all() evaluates to True because Exception objects are truthy
    assert truthy_check
    # Trap 2: blind indexing crashes because result[1] is an Exception
    assert crashed
    assert err_type == "ConnectionResetError"
