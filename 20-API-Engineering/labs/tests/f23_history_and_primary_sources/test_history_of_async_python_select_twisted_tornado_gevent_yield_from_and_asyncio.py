"""Tests for the evolutionary milestones of Python asynchronous programming.

Verifies:
1. SelectDispatcher buffer lifecycle and event-loop dispatching (asyncore).
2. SimpleDeferred callback chaining, errback routing, and inner Deferred resolution (Twisted).
3. GeneratorRunner driving coroutines, yield-from, and StopIteration return values (PEP 380/3156).
4. Unstructured concurrency orphan leakage in asyncio.gather.
5. Structured concurrency sibling cancellation and ExceptionGroup in asyncio.TaskGroup.
"""

from __future__ import annotations

import asyncio
from typing import TYPE_CHECKING, Any

import pytest

from api_labs.f23_history_and_primary_sources.async_evolution import (
    SelectDispatcher,
    SimpleDeferred,
    YieldFromFuture,
    poll_cycle,
    run_generator_coroutine,
    structured_worker_nursery,
    unstructured_worker_leak,
)

if TYPE_CHECKING:
    from collections.abc import Generator


@pytest.mark.unit
def test_select_dispatcher_lifecycle() -> None:
    """Demonstrate inverted control flow with select-based socket maps (asyncore pattern)."""
    disp1 = SelectDispatcher(fd=10)
    disp2 = SelectDispatcher(fd=11)
    disp2.out_buffer.extend(b"HTTP/1.1 200 OK\r\n\r\nHello")

    socket_map = {disp1.fd: disp1, disp2.fd: disp2}
    simulated_reads = {10: b"GET / HTTP/1.1\r\nHost: example.com\r\n\r\n"}

    written = poll_cycle(socket_map, simulated_reads)

    assert disp1.in_buffer == b"GET / HTTP/1.1\r\nHost: example.com\r\n\r\n"
    assert written[11] == b"HTTP/1.1 200 OK\r\n\r\nHello"
    assert len(disp2.out_buffer) == 0

    disp1.close()
    assert not disp1.readable()
    assert not disp1.writable()


@pytest.mark.unit
def test_deferred_callbacks_and_errback_recovery() -> None:
    """Demonstrate Twisted Deferred callback chains, errback transitions, and chaining."""
    log: list[str] = []

    d = SimpleDeferred()

    def step_one(val: int) -> int:
        log.append(f"step_one:{val}")
        return val * 2

    def step_two_fail(val: int) -> int:
        log.append(f"step_two_fail:{val}")
        raise ValueError("Invalid payload")

    def error_recovery(exc: Exception) -> str:
        log.append(f"recovered:{type(exc).__name__}")
        return "fallback_result"

    def step_three(val: str) -> SimpleDeferred:
        log.append(f"step_three:{val}")
        inner = SimpleDeferred()
        inner.callback(f"inner_resolved_from_{val}")
        return inner

    def final_step(val: str) -> str:
        log.append(f"final:{val}")
        return val.upper()

    d.add_callback(step_one)
    d.add_callback(step_two_fail)
    d.add_errback(error_recovery)
    d.add_callback(step_three)
    d.add_callback(final_step)

    d.callback(21)

    assert log == [
        "step_one:21",
        "step_two_fail:42",
        "recovered:ValueError",
        "step_three:fallback_result",
        "final:inner_resolved_from_fallback_result",
    ]


@pytest.mark.unit
def test_pep380_yield_from_trampoline_and_stopiteration() -> None:
    """Demonstrate PEP 380 delegation and PEP 3156 Task._step driving via StopIteration."""
    leaf_futs: list[YieldFromFuture] = []

    def subtask(name: str) -> Generator[YieldFromFuture, Any, str]:
        fut = YieldFromFuture()
        leaf_futs.append(fut)
        res = yield fut
        return f"{name}:{res}"

    def delegating_coroutine() -> Generator[YieldFromFuture, Any, dict[str, str]]:
        part1 = yield from subtask("auth")
        part2 = yield from subtask("profile")
        return {"auth": part1, "profile": part2}

    final_fut = run_generator_coroutine(delegating_coroutine())

    assert len(leaf_futs) == 1
    assert not final_fut.done()

    leaf_futs[0].set_result("ok")
    assert len(leaf_futs) == 2
    assert not final_fut.done()

    leaf_futs[1].set_result("shreejit")
    assert final_fut.done()
    assert final_fut.result() == {"auth": "auth:ok", "profile": "profile:shreejit"}


@pytest.mark.unit
def test_pep380_exception_throw_propagation() -> None:
    """Demonstrate PEP 380 bi-directional exception injection via generator.throw()."""
    leaf_futs: list[YieldFromFuture] = []
    log: list[str] = []

    def resilient_subtask() -> Generator[YieldFromFuture, Any, str]:
        fut = YieldFromFuture()
        leaf_futs.append(fut)
        try:
            yield fut
            return "unexpected_success"
        except ConnectionResetError:
            log.append("caught_connection_reset_in_subtask")
            return "recovered_from_reset"

    def delegating_wrapper() -> Generator[YieldFromFuture, Any, str]:
        result = yield from resilient_subtask()
        return f"final_{result}"

    final_fut = run_generator_coroutine(delegating_wrapper())
    assert len(leaf_futs) == 1

    leaf_futs[0].set_exception(ConnectionResetError("Peer reset"))

    assert final_fut.done()
    assert log == ["caught_connection_reset_in_subtask"]
    assert final_fut.result() == "final_recovered_from_reset"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_unstructured_gather_leaks_orphans() -> None:
    """Demonstrate unstructured concurrency: gather abandons sibling tasks on failure."""
    trace: list[str] = []

    async def faulty_task() -> None:
        trace.append("faulty:start")
        await asyncio.sleep(0.01)
        trace.append("faulty:raise")
        raise RuntimeError("Service failure")

    t1 = asyncio.create_task(faulty_task())
    # The sibling outlives the 10 ms failure by 490 ms, a margin no observed host stall
    # (at most 200 ms in a CPU-capped container) closes; a 40 ms margin did close.
    t2 = asyncio.create_task(unstructured_worker_leak(0.5, trace, "sibling"))

    with pytest.raises(RuntimeError, match="Service failure"):
        await asyncio.gather(t1, t2, return_exceptions=False)

    assert not t2.done()
    assert "sibling:done" not in trace

    await asyncio.wait_for(t2, timeout=30)  # the orphan runs on to completion, uncancelled
    assert t2.done()
    assert "sibling:done" in trace


@pytest.mark.unit
@pytest.mark.asyncio
async def test_structured_taskgroup_cancels_siblings_and_gathers_errors() -> None:
    """Demonstrate structured concurrency: TaskGroup cancels siblings and raises ExceptionGroup."""
    trace: list[str] = []

    async def execute_taskgroup() -> None:
        async with asyncio.TaskGroup() as tg:
            # Only cancellation can end the sibling's hour-long sleep: when both timers came
            # due in one loop iteration on a stalled host, a 50 ms sibling finished first.
            tg.create_task(structured_worker_nursery(3600, trace, "sibling"))
            tg.create_task(structured_worker_nursery(0.01, trace, "crasher", should_fail=True))

    with pytest.raises(ExceptionGroup) as exc_info:
        await execute_taskgroup()

    assert "crasher:fault" in trace
    assert "sibling:cancelled" in trace
    assert "sibling:done" not in trace

    eg = exc_info.value
    assert len(eg.exceptions) == 1
    assert isinstance(eg.exceptions[0], ValueError)
    assert str(eg.exceptions[0]) == "crasher crashed"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_structured_taskgroup_cancellation_preservation() -> None:
    """Verify TaskGroup cancels pending tasks when the host task itself is cancelled."""
    trace: list[str] = []
    parent_cancelled = False

    async def runner() -> None:
        async with asyncio.TaskGroup() as tg:
            tg.create_task(structured_worker_nursery(3600, trace, "child1"))  # ended only by
            tg.create_task(structured_worker_nursery(3600, trace, "child2"))  # cancellation
            await asyncio.sleep(0.01)

    task = asyncio.create_task(runner())
    await asyncio.sleep(0.02)
    task.cancel()

    try:
        await task
    except asyncio.CancelledError:
        parent_cancelled = True

    assert parent_cancelled
    assert "child1:cancelled" in trace
    assert "child2:cancelled" in trace
    assert "child1:done" not in trace
    assert "child2:done" not in trace
