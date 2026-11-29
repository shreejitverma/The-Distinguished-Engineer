"""Evolutionary milestones of Python asynchronous programming.

Demonstrates the core mechanics of:
1. Inverted control flow via select-based socket dispatchers (asyncore pattern).
2. Callback chaining and error recovery via Deferreds (Twisted pattern).
3. Generator-based coroutine trampolines with bi-directional delegation (PEP 380 / PEP 3156).
4. Structured concurrency guarantees vs unstructured task leakage (PEP 654 / TaskGroup).
"""

from __future__ import annotations

import asyncio
from typing import TYPE_CHECKING, Any

if TYPE_CHECKING:
    from collections.abc import Callable, Generator


class SelectDispatcher:
    """Minimal event-loop dispatcher modeled after asyncore.dispatcher (1996-2023).

    Inverts program control flow: sockets register interest in read/write
    events and the central select loop invokes lifecycle hooks.
    """

    def __init__(self, fd: int) -> None:
        self.fd = fd
        self.in_buffer: bytearray = bytearray()
        self.out_buffer: bytearray = bytearray()
        self.closed: bool = False

    def readable(self) -> bool:
        return not self.closed

    def writable(self) -> bool:
        return not self.closed and len(self.out_buffer) > 0

    def handle_read(self, data: bytes) -> None:
        self.in_buffer.extend(data)

    def handle_write(self, chunk_size: int = 1024) -> bytes:
        chunk = bytes(self.out_buffer[:chunk_size])
        del self.out_buffer[:chunk_size]
        return chunk

    def close(self) -> None:
        self.closed = True


def poll_cycle(
    socket_map: dict[int, SelectDispatcher],
    simulated_reads: dict[int, bytes],
) -> dict[int, bytes]:
    """Execute one poll cycle across a socket map.

    Emulates select.select() dispatching read/write readiness.
    """
    written: dict[int, bytes] = {}

    # Read phase
    for fd, dispatcher in list(socket_map.items()):
        if dispatcher.readable() and fd in simulated_reads:
            data = simulated_reads[fd]
            dispatcher.handle_read(data)

    # Write phase
    for fd, dispatcher in list(socket_map.items()):
        if dispatcher.writable():
            written[fd] = dispatcher.handle_write()

    return written


class SimpleDeferred:
    """Minimal promise abstraction modeled after Twisted's Deferred (2002).

    Maintains dual callback and errback chains with state switching
    and recursive resolution for chained Deferred instances.
    """

    def __init__(self) -> None:
        self._callbacks: list[tuple[Callable[[Any], Any], Callable[[Exception], Any]]] = []
        self._called: bool = False
        self._result: Any = None
        self._is_error: bool = False

    def add_callbacks(
        self,
        callback: Callable[[Any], Any],
        errback: Callable[[Exception], Any] | None = None,
    ) -> SimpleDeferred:
        if errback is None:

            def default_errback(e: Exception) -> Any:
                raise e

            errback = default_errback

        self._callbacks.append((callback, errback))
        if self._called:
            self._run_callbacks()
        return self

    def add_callback(self, callback: Callable[[Any], Any]) -> SimpleDeferred:
        def pass_through_errback(e: Exception) -> Any:
            raise e

        return self.add_callbacks(callback, pass_through_errback)

    def add_errback(self, errback: Callable[[Exception], Any]) -> SimpleDeferred:
        def pass_through_callback(v: Any) -> Any:
            return v

        return self.add_callbacks(pass_through_callback, errback)

    def callback(self, result: Any) -> None:
        if self._called:
            raise RuntimeError("Deferred already called")
        self._called = True
        self._result = result
        self._is_error = False
        self._run_callbacks()

    def errback(self, exception: Exception) -> None:
        if self._called:
            raise RuntimeError("Deferred already called")
        self._called = True
        self._result = exception
        self._is_error = True
        self._run_callbacks()

    def _run_callbacks(self) -> None:
        while self._callbacks:
            cb, eb = self._callbacks.pop(0)
            try:
                if self._is_error:
                    if not isinstance(self._result, Exception):
                        raise TypeError("Expected exception in error branch")
                    self._result = eb(self._result)
                    self._is_error = False
                else:
                    self._result = cb(self._result)

                # Chaining: if callback returns a Deferred, pause until it fires
                if isinstance(self._result, SimpleDeferred):
                    inner_d = self._result

                    def make_success_handler(
                        remaining_cb: list[tuple[Callable[[Any], Any], Callable[[Exception], Any]]],
                    ) -> Callable[[Any], Any]:
                        def on_inner_success(val: Any) -> Any:
                            self._result = val
                            self._is_error = False
                            self._callbacks = remaining_cb
                            self._run_callbacks()
                            return val

                        return on_inner_success

                    def make_error_handler(
                        remaining_cb: list[tuple[Callable[[Any], Any], Callable[[Exception], Any]]],
                    ) -> Callable[[Exception], Any]:
                        def on_inner_error(err: Exception) -> Any:
                            self._result = err
                            self._is_error = True
                            self._callbacks = remaining_cb
                            self._run_callbacks()
                            return err

                        return on_inner_error

                    remaining = self._callbacks
                    self._callbacks = []
                    inner_d.add_callbacks(
                        make_success_handler(remaining),
                        make_error_handler(remaining),
                    )
                    break

            except Exception as e:
                self._result = e
                self._is_error = True


class YieldFromFuture:
    """Minimal Future object for PEP 380 / PEP 3156 generator trampolines."""

    def __init__(self) -> None:
        self._done: bool = False
        self._result: Any = None
        self._exception: Exception | None = None
        self._callbacks: list[Callable[[YieldFromFuture], None]] = []

    def done(self) -> bool:
        return self._done

    def set_result(self, result: Any) -> None:
        if self._done:
            raise RuntimeError("Future already resolved")
        self._done = True
        self._result = result
        for cb in self._callbacks:
            cb(self)

    def set_exception(self, exception: Exception) -> None:
        if self._done:
            raise RuntimeError("Future already resolved")
        self._done = True
        self._exception = exception
        for cb in self._callbacks:
            cb(self)

    def add_done_callback(self, cb: Callable[[YieldFromFuture], None]) -> None:
        if self._done:
            cb(self)
        else:
            self._callbacks.append(cb)

    def result(self) -> Any:
        if not self._done:
            raise RuntimeError("Result not ready")
        if self._exception is not None:
            raise self._exception
        return self._result


def run_generator_coroutine[T](
    gen: Generator[YieldFromFuture, Any, T],
) -> YieldFromFuture:
    """Drive a generator-based coroutine using PEP 342 / PEP 380 bi-directional protocol.

    Emulates CPython asyncio.Task._step mechanics from Python 3.4.
    """
    final_future = YieldFromFuture()

    def step(next_value: Any = None, exc: Exception | None = None) -> None:
        try:
            yielded_fut = gen.throw(exc) if exc is not None else gen.send(next_value)

            def on_done(fut: YieldFromFuture) -> None:
                try:
                    res = fut.result()
                    step(next_value=res)
                except Exception as ex:
                    step(exc=ex)

            yielded_fut.add_done_callback(on_done)

        except StopIteration as stop:
            final_future.set_result(stop.value)
        except Exception as ex:
            final_future.set_exception(ex)

    step()
    return final_future


async def unstructured_worker_leak(duration: float, trace: list[str], worker_id: str) -> str:
    """Unstructured background task that continues running if abandoned."""
    trace.append(f"{worker_id}:start")
    try:
        await asyncio.sleep(duration)
        trace.append(f"{worker_id}:done")
        return f"{worker_id}:success"
    except asyncio.CancelledError:
        trace.append(f"{worker_id}:cancelled")
        raise


async def structured_worker_nursery(
    duration: float, trace: list[str], worker_id: str, should_fail: bool = False
) -> str:
    """Structured child task managed inside an asyncio.TaskGroup."""
    trace.append(f"{worker_id}:start")
    try:
        await asyncio.sleep(duration)
        if should_fail:
            trace.append(f"{worker_id}:fault")
            raise ValueError(f"{worker_id} crashed")
        trace.append(f"{worker_id}:done")
        return f"{worker_id}:success"
    except asyncio.CancelledError:
        trace.append(f"{worker_id}:cancelled")
        raise
