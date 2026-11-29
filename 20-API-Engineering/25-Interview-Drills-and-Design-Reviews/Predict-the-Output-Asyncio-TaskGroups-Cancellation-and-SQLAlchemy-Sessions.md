---
type: problem
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://peps.python.org/pep-3156/"
  - "https://peps.python.org/pep-0654/"
  - "https://docs.python.org/3/library/asyncio-task.html"
  - "https://docs.python.org/3/library/asyncio-exceptions.html"
  - "https://github.com/python/cpython/blob/v3.14.6/Lib/asyncio/taskgroups.py"
  - "https://github.com/python/cpython/blob/v3.14.6/Lib/asyncio/tasks.py"
  - "https://github.com/python/cpython/blob/v3.14.6/Lib/asyncio/timeouts.py"
  - "https://github.com/python/cpython/blob/v3.14.6/Modules/_asynciomodule.c"
  - "https://github.com/python/cpython/issues/116720"
  - "https://github.com/python/cpython/pull/117407"
  - "https://github.com/python/cpython/issues/102780"
  - "https://github.com/python/cpython/issues/97696"
  - "https://github.com/python/cpython/commit/602630ac18"
  - "https://github.com/python/cpython/pull/31270"
  - "https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_1_8/lib/sqlalchemy/pool/impl.py"
  - "https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_1_8/lib/sqlalchemy/pool/base.py"
  - "https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_1_8/lib/sqlalchemy/dialects/sqlite/aiosqlite.py"
  - "https://www.postgresql.org/docs/current/runtime-config-client.html"
  - "https://docs.python.org/3/library/sqlite3.html"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/"
  - "https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_1_8/lib/sqlalchemy/util/concurrency.py"
  - "https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_1_8/lib/sqlalchemy/orm/state_changes.py"
  - "https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_1_8/lib/sqlalchemy/orm/session.py"
  - "https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_1_8/lib/sqlalchemy/ext/asyncio/session.py"
  - "https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_1_8/lib/sqlalchemy/orm/exc.py"
  - "https://docs.sqlalchemy.org/en/20/orm/extensions/asyncio.html"
  - "https://www.postgresql.org/docs/current/transaction-iso.html"
  - "https://www.sqlite.org/wal.html"
---

# Predict-the-Output Drills: 15 Asyncio and SQLAlchemy 2.x (2.1.8) Concurrency Traps (Swallowed CancelledError, Eager Tasks, MissingGreenlet, and Lost Updates)

> [!summary] Claim
> Concurrency defects in modern Python API backends stem from runtime boundary leaks: `asyncio` tasks silently report false completion when `CancelledError` is caught without re-raising or when unshielded cleanup awaits a cancelled future, eager task execution in Python 3.12+ reorders task start relative to caller loops, SQLAlchemy 2.1.8 raises `MissingGreenlet` whenever implicit lazy loading escapes `greenlet_spawn` into synchronous descriptors, and concurrent operations on a shared `AsyncSession` produce `IllegalStateChangeError`, `PendingRollbackError`, or silent lost updates.

Part of [Interview Drills and Design Reviews](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: `asyncio` cooperatively propagates cancellation by injecting `CancelledError` (`BaseException`) into awaiting coroutine frames, while SQLAlchemy 2.1.8 bridges synchronous ORM operations to asynchronous drivers using an internal coroutine moderation loop in `greenlet_spawn` (`sqlalchemy 2.1.8 sqlalchemy/util/concurrency.py, greenlet_spawn`).
- Contract rule: Every `except BaseException:` or `except asyncio.CancelledError:` block must re-raise; only the party that requested the cancellation may absorb it, and it must balance its `cancel()` with `task.uncancel()` (`cpython 3.14.6 Lib/asyncio/tasks.py, Task.uncancel`); each concurrent request or background task must own a dedicated `AsyncSession` instance.
- Trap: Catching `Exception` will not catch cancellation, but catching `BaseException` and returning a recovery value causes `task.cancelled()` to return `False`, while accessing an expired scalar column on an ORM instance after `session.commit()` raises `sqlalchemy.exc.MissingGreenlet` because synchronous property reads lack an active greenlet bridge.
- Portability fact: In CPython 3.12, `task.uncancel()` decrements the count but never clears the pending `_must_cancel` flag, so a task that calls `cancel()` and then `uncancel()` back to zero still ends cancelled; CPython 3.13 clears the flag when the count reaches zero (gh-116720, GH-117407).
- When not to use it: Never share a single `AsyncSession` instance across `asyncio.gather()`, `asyncio.TaskGroup`, or background workers; spawn dedicated sessions via `async_sessionmaker` and execute atomic SQL expressions or pessimistic locks (`SELECT ... FOR UPDATE`) to prevent lost updates under `READ COMMITTED` isolation.

## Mental model

```mermaid
flowchart TD
    subgraph Client["ASGI Request Boundary"]
        Req["Client HTTP Request"] --> Router["FastAPI Endpoint"]
        Router --> TaskA["asyncio Task A"]
        Router --> TaskB["asyncio Task B"]
    end

    subgraph AsyncioLoop["Asyncio Event Loop & Structured Concurrency"]
        TaskA --> TG["TaskGroup / gather"]
        TG --> Child1["Child Task 1<br/>Raises ValueError"]
        TG --> Child2["Child Task 2<br/>Cancelled by TaskGroup"]
        Child1 -. "Triggers Cancel" .-> Child2
        Child2 -- "Suppresses CancelledError<br/>in _on_task_done" --> TG
        TG --> ExGroup["ExceptionGroup([ValueError])<br/>CancelledError Filtered Out"]
    end

    subgraph GreenletBridge["SQLAlchemy 2.1.8 Async Bridge"]
        TaskA --> Session["AsyncSession<br/>(One per Task)"]
        Session --> GSpawn["greenlet_spawn(fn)"]
        GSpawn --> ChildGL["_AsyncIoGreenlet<br/>(__sqlalchemy_greenlet_provider__=True)"]
        ChildGL --> SyncORM["Sync ORM Logic<br/>session.flush() / queries"]
        SyncORM --> AwaitBridge["await_(coro)<br/>parent.switch(awaitable)"]
        AwaitBridge --> MainGL["Parent Greenlet<br/>value = await result"]
        MainGL --> DBAPI["Async Driver<br/>(aiosqlite / asyncpg)"]
    end

    subgraph TrapZone["Concurrency Traps"]
        SyncORM -. "Unloaded Property Read<br/>Outside greenlet_spawn" .-> MG["MissingGreenlet<br/>StatementError"]
        TaskA -. "Concurrent Execute on<br/>Same Session" .-> ISCE["InvalidRequestError /<br/>IllegalStateChangeError"]
        TaskB -. "Read-Modify-Write<br/>Without Row Lock" .-> LU["Silent Lost Update<br/>(150 instead of 200)"]
    end
```

The diagram maps an incoming request fan-out into `asyncio` task scheduling and SQLAlchemy's greenlet bridge.
At the top, client requests trigger coroutines managed by the event loop.
Within a `TaskGroup`, a failure in child task 1 immediately cancels child task 2; `TaskGroup._on_task_done` checks `task.cancelled()` and filters out the child cancellation error so the outer handler sees only `ExceptionGroup([ValueError])`.
In the greenlet bridge, `AsyncSession` executes database operations by launching an `_AsyncIoGreenlet`.
Synchronous ORM code calls `await_()`, which switches execution to the parent greenlet to await asynchronous I/O on the driver before switching back with the result.
When application code accesses unloaded or expired attributes outside this moderated stack, the loader reaches the driver's `await_()`, which discovers that `__sqlalchemy_greenlet_provider__` is absent on the current greenlet and raises `MissingGreenlet`.
Simultaneously, sharing an `AsyncSession` between concurrent tasks collides during connection provisioning, while parallel read-modify-write flows without row locks cause silent lost updates under `READ COMMITTED`.

## How it works

### Phase 1: Asyncio Task Cancellation Mechanics and the Cancellation Counter

Cancellation in `asyncio` is cooperative and relies on exception injection into suspended coroutine frames (`PEP 3156`).
Prior to Python 3.8, `asyncio.CancelledError` inherited from `Exception`.
This design caused applications with blanket `except Exception:` handlers to inadvertently swallow task cancellation, preventing event loops from terminating tasks.
Beginning in Python 3.8, `asyncio.CancelledError` inherits directly from `BaseException` (`cpython 3.14.6 Lib/asyncio/exceptions.py, CancelledError`; the `asyncio` exceptions documentation records "Changed in version 3.8: CancelledError is now a subclass of BaseException rather than Exception").
Consequently, `except Exception:` ignores cancellation, allowing `CancelledError` to propagate cleanly out of task frames.

```python
# CPython 3.14.6 Lib/asyncio/exceptions.py
class CancelledError(BaseException):
    """The Future or Task was cancelled."""
```

When code catches `BaseException` (or catches `CancelledError` explicitly) without re-raising, the cancellation is suppressed.
CPython decides whether a task ends cancelled from how its coroutine terminates (`cpython 3.14.6 Modules/_asynciomodule.c, task_step_impl`).
If the coroutine raises `CancelledError`, the task is cancelled; if it returns while `task_must_cancel` is still set, the task is cancelled anyway; otherwise the return value becomes the result, `task.cancelled()` evaluates to `False`, and the caller receives the returned value.

Python 3.11 added an integer count of cancellation requests next to the boolean `_must_cancel` flag, exposed as `Task.cancelling()` and `Task.uncancel()`, in the same change that added `asyncio.TaskGroup` (bpo-46752, GH-31270, commit `602630ac18`).
Every invocation of `task.cancel()` increments this counter, accessible via `task.cancelling()`.
When `CancelledError` is delivered into a suspended frame, the counter is not decremented.
If multiple cancellation requests arrived (such as an external timeout combined with an explicit shutdown signal), the count stays at the number of requests.
The leftover count does not by itself re-cancel the task: in the lab on CPython 3.14.6, a task cancelled twice that swallows the single `CancelledError` keeps `task.cancelling() == 2` and its next `await asyncio.sleep(0.005)` completes normally (`drill_03_leftover_count_after_swallow`).
The count misleads the structured-concurrency primitives that read it instead: `TaskGroup.__aexit__` sees `self._parent_task.cancelling()` as nonzero after a child failure and calls `uncancel()` then `cancel()` on the parent to "keep the cancel count stable" (`cpython 3.14.6 Lib/asyncio/taskgroups.py, TaskGroup.__aexit__`), so in the same drill the first `await` after a failing `TaskGroup` raises `CancelledError`.
`asyncio.timeout` records `self._task.cancelling()` on entry and converts to `TimeoutError` only when `self._task.uncancel() <= self._cancelling` (`cpython 3.14.6 Lib/asyncio/timeouts.py, Timeout.__aexit__`); the upstream report of a leftover count breaking timeouts is gh-102780.
Only code that itself called `cancel()` (a timeout, a supervisor) may absorb a cancellation, and it balances its own request with `task.uncancel()`:

```python
# CPython 3.14.6 Lib/asyncio/tasks.py, Task.uncancel (docstring omitted)
def uncancel(self):
    if self._num_cancels_requested > 0:
        self._num_cancels_requested -= 1
        if self._num_cancels_requested == 0:
            self._must_cancel = False
    return self._num_cancels_requested
```

The two lines that clear `_must_cancel` are absent in CPython 3.12.13 `Lib/asyncio/tasks.py` and present in 3.13.18; they arrived with gh-116720 (GH-117407).

### Phase 2: TaskGroup Sibling Cancellation and ExceptionGroup Unwinding

Python 3.11 introduced `asyncio.TaskGroup` as the standard structured concurrency primitive (bpo-46752), built on the `ExceptionGroup` and `except*` machinery of `PEP 654`.
When a child task inside a `TaskGroup` raises an unhandled exception, the task group initiates an abort sequence (`cpython 3.14.6 Lib/asyncio/taskgroups.py, TaskGroup._abort`).
It iterates through all remaining managed tasks and calls `t.cancel()` on each unfinished child.

```python
# simplified excerpt: CPython 3.14.6 Lib/asyncio/taskgroups.py, TaskGroup._on_task_done
# (the awaited-by bookkeeping and on-completed future lines are omitted)
def _on_task_done(self, task):
    self._tasks.discard(task)
    if task.cancelled():
        return

    exc = task.exception()
    if exc is None:
        return

    self._errors.append(exc)
```

The critical mechanism is lines 237-238 of `taskgroups.py`: if a child task terminates in the cancelled state (`task.cancelled() is True`), `_on_task_done` executes `return` without appending the exception to `self._errors`.
Therefore, `CancelledError` raised by siblings due to internal abortion is filtered out and never bundled into the resulting `ExceptionGroup`.
The enclosing caller's `try...except*` block receives an `ExceptionGroup` containing only the root cause exception (for example, `ValueError`), and an `except* asyncio.CancelledError:` handler will not match.
`CancelledError` is only surfaced from a `TaskGroup` if the task executing the `TaskGroup` context manager was itself cancelled from the outside.

### Phase 3: Python 3.12+ Eager Task Execution Engine

Python 3.12 introduced `asyncio.eager_task_factory` ("Added in version 3.12" in the `asyncio` task documentation; upstream gh-97696, no PEP).
In standard `asyncio` execution, calling `asyncio.create_task(coro)` instantiates a task, schedules its initial step as a callback on the event loop's ready queue (`loop.call_soon`), and immediately returns execution to the caller.
The coroutine does not execute its first instruction until the caller yields control back to the event loop.

```python
# simplified excerpt: CPython 3.14.6 Lib/asyncio/tasks.py, create_eager_task_factory
# (docstring omitted)
def create_eager_task_factory(custom_task_constructor):
    def factory(loop, coro, *, eager_start=True, **kwargs):
        return custom_task_constructor(
            coro, loop=loop, eager_start=eager_start, **kwargs)

    return factory


eager_task_factory = create_eager_task_factory(Task)
```

Under `eager_task_factory`, the task constructor receives `eager_start=True`.
The C task constructor then calls `task_eager_start`, which registers the task and runs its first step through `task_step_impl` synchronously on the current thread during `create_task()` (`cpython 3.14.6 Modules/_asynciomodule.c, task_eager_start`).
The coroutine runs synchronously until it reaches an `await` on an uncompleted future or I/O boundary.
If the coroutine executes synchronous setup logic before its first `await`, that setup logic runs before `create_task()` returns to the calling frame.
If the coroutine completes entirely without awaiting a pending future (for example, an in-memory cache hit), the task is already done when `create_task()` returns (a probe on CPython 3.14.6 printed `task.done() == True` for `async def quick(): return 1`); its done callbacks are still scheduled through `call_soon` (`cpython 3.14.6 Modules/_asynciomodule.c, future_schedule_callbacks`).
This inverts the execution ordering of tasks relative to caller code and introduces race conditions in code that expects tasks to begin only after subsequent caller instructions complete.

### Phase 4: SQLAlchemy 2.1.8 Greenlet Bridge and MissingGreenlet

SQLAlchemy 2.x supports asynchronous drivers (`asyncpg`, `aiosqlite`) while preserving its core relational mapper, unit of work, and SQL compilation engines, which are synchronous.
To reconcile synchronous ORM execution with asynchronous I/O, SQLAlchemy uses the `greenlet` C-extension library (`sqlalchemy 2.1.8 sqlalchemy/util/concurrency.py`).

```python
# simplified excerpt: SQLAlchemy 2.1.8 sqlalchemy/util/concurrency.py, greenlet_spawn
# (docstring, comments, and the _require_await / switch_occurred check omitted)
async def greenlet_spawn(fn, *args, _require_await=False, **kwargs):
    context = _concurrency_shim._AsyncIoGreenlet(
        fn, _concurrency_shim.getcurrent()
    )
    result = context.switch(*args, **kwargs)
    while not context.dead:
        try:
            value = await result
        except BaseException:
            result = context.throw(*sys.exc_info())
        else:
            result = context.switch(value)
    return result
```

When an async ORM method such as `await session.execute()` or `await session.commit()` is called, `greenlet_spawn` creates an `_AsyncIoGreenlet` instance, a `greenlet` subclass that carries the class attribute `__sqlalchemy_greenlet_provider__ = True` (`sqlalchemy 2.1.8 sqlalchemy/util/concurrency.py, _concurrency_shim_cls._initialize`).
It then switches execution to this child greenlet, which executes the synchronous ORM code.
When the ORM needs database I/O, the dialect calls `await_(awaitable)`.

```python
# simplified excerpt: SQLAlchemy 2.1.8 sqlalchemy/util/concurrency.py, await_
# (docstring, comments, and `assert current.parent` omitted)
def await_(awaitable: Awaitable[_T]) -> _T:
    current = _concurrency_shim.getcurrent()
    if not getattr(current, "__sqlalchemy_greenlet_provider__", False):
        _safe_cancel_awaitable(awaitable)
        raise exc.MissingGreenlet(
            "greenlet_spawn has not been called; can't call await_() "
            "here. Was IO attempted in an unexpected place?"
        )
    return current.parent.switch(awaitable)
```

The function `await_` inspects the active greenlet.
If the active greenlet is an `_AsyncIoGreenlet`, it yields control back to its parent greenlet (`current.parent.switch(awaitable)`); otherwise it closes the coroutine (`_safe_cancel_awaitable`) and raises `MissingGreenlet`.
The parent greenlet, suspended inside `greenlet_spawn`, awaits the coroutine on the `asyncio` event loop.
Once the database driver returns a result, `greenlet_spawn` resumes the child greenlet via `context.switch(value)`.

The trap occurs during implicit lazy loading.
By default, relationship attributes declare `lazy="select"`.
When code reads `user.addresses`, Python invokes the relationship descriptor's `__get__` method synchronously.
If this access occurs in normal application code outside an active `greenlet_spawn` call, the descriptor invokes `await_()` to emit a `SELECT` query.
Because `current` is the main thread greenlet (lacking `__sqlalchemy_greenlet_provider__`), `await_()` raises `sqlalchemy.exc.MissingGreenlet`.
Similarly, `async_sessionmaker` defaults to `expire_on_commit=True` (`sqlalchemy 2.1.8 sqlalchemy/ext/asyncio/session.py, async_sessionmaker.__init__`).
Upon `await session.commit()`, all instance column attributes are expired.
Accessing a scalar column like `user.name` afterward triggers an implicit refresh, calling `await_()` outside `greenlet_spawn` and raising `MissingGreenlet` wrapped in `StatementError`.

### Phase 5: Session Concurrency Guardrails and Transaction Invariants

An `AsyncSession` is strictly non-thread-safe and non-coroutine-concurrent.
The session maintains internal transaction state machines (`sqlalchemy 2.1.8 sqlalchemy/orm/state_changes.py, _StateChange`).
When a coroutine invokes an operation that acquires a database connection, the `SessionTransaction` moves to `SessionTransactionState.PROVISIONING_CONNECTION` until the connection is in hand; any state-guarded method called in that window fails in `SessionTransaction._raise_for_prerequisite_state` (`sqlalchemy 2.1.8 sqlalchemy/orm/session.py, SessionTransaction._raise_for_prerequisite_state`).

```python
# SQLAlchemy 2.1.8 sqlalchemy/orm/session.py, _prepare_impl
@_StateChange.declare_states(
    (SessionTransactionState.ACTIVE,), SessionTransactionState.PREPARED
)
def _prepare_impl(self) -> None:
    ...
```

If two concurrent `asyncio` tasks share a single `AsyncSession` (for example, via `asyncio.gather(s.execute(q1), s.execute(q2))`), both attempt to enter state transitions simultaneously.
If task 2 calls `execute()` while task 1 is provisioning a pooled connection, SQLAlchemy aborts with (error code `isce`):
`sqlalchemy.exc.InvalidRequestError: This session is provisioning a new connection; concurrent operations are not permitted`.
The lab reproduces exactly this error with `asyncio.gather(session.execute(text("SELECT 1")), session.execute(text("SELECT 2")))` on a cold engine (`drill_09_concurrent_session_collision`).
If one task is inside a state-changing method such as `commit()` while another calls a method that would move the transaction elsewhere, `_StateChange.declare_states` raises `sqlalchemy.exc.IllegalStateChangeError` with a message of the form "Method 'close()' can't be called here; method 'commit()' is already in progress" (`sqlalchemy 2.1.8 sqlalchemy/orm/state_changes.py, _StateChange.declare_states`); the lab does not exercise this variant.

Furthermore, if an operation fails during `session.flush()` (such as an `IntegrityError` from a unique constraint collision), SQLAlchemy rolls back the transaction and records the error as the transaction's `_rollback_exception`, leaving it in `SessionTransactionState.DEACTIVE`.
If application code catches the `IntegrityError` (or masks it with `asyncio.gather(..., return_exceptions=True)`) and attempts subsequent queries on that session without issuing `await session.rollback()`, SQLAlchemy refuses the operation with (error code `7s2a`):
`sqlalchemy.exc.PendingRollbackError: This Session's transaction has been rolled back due to a previous exception during flush. To begin a new transaction with this Session, first issue Session.rollback(). Original exception was: ...` (`sqlalchemy 2.1.8 sqlalchemy/orm/session.py, SessionTransaction._raise_for_prerequisite_state`).

### Phase 6: The 15 Concurrency Drills End-to-End Walkthrough

| Drill # | Concurrency Trap / Mechanism | Trigger Scenario | Result / Exception Raised | Architectural Remedy |
|---|---|---|---|---|
| 01 | Swallowed `CancelledError` | `except BaseException:` catches cancel without `raise` | Task returns value; `task.cancelled() == False` | Catch `Exception` for errors; re-raise `BaseException` |
| 02 | `asyncio.shield` caller cancel | Outer task cancelled while awaiting `shield(cleanup())` | Caller raises `CancelledError`; cleanup runs detached | Await cleanup in taskgroup or track background future |
| 03 | Cancellation counter accumulation | Task cancelled twice; catch without `task.uncancel()` | `task.cancelling() == 2`; plain next await runs, but a later failing `TaskGroup` re-cancels the task | Re-raise; only the canceller absorbs, balancing each `cancel()` with one `uncancel()` |
| 04 | `TaskGroup` cancellation filtering | Sibling fails with `ValueError`; other sibling cancelled | `ExceptionGroup([ValueError])`; cancel filtered out | Handle originating errors in `except*`; do not expect cancel |
| 05 | Eager task factory reordering | `eager_task_factory` set; coroutine has preamble | Preamble runs before `create_task()` returns | Avoid state assumptions between create and first await |
| 06 | `MissingGreenlet` on expired scalar | `expire_on_commit=True`; read `user.name` after commit | `StatementError` wrapping `MissingGreenlet` | Configure `expire_on_commit=False` on sessionmaker |
| 07 | `MissingGreenlet` on relationship | Read `user.addresses` with default `lazy="select"` | `StatementError` wrapping `MissingGreenlet` | Use `options(selectinload(User.addresses))` |
| 08 | `AsyncSession.run_sync` with `async def` | Pass coroutine function `async def fn()` to `run_sync` | Returns unawaited coroutine; `RuntimeWarning` once it is garbage-collected unawaited | Pass synchronous `def fn(sync_session)` to `run_sync` |
| 09 | Concurrent `AsyncSession` collision | Run concurrent queries on shared session via `gather` | `InvalidRequestError: connection provisioning` | Isolate sessions per coroutine / FastAPI request |
| 10 | Lost update in read-modify-write | Two tasks read 100, add 50, and commit (lab: SQLite `:memory:`, which `aiosqlite` serves from one `StaticPool` connection, so the race is purely application-side; PostgreSQL `READ COMMITTED` behaves the same) | Balance is 150 instead of 200 (silent update loss) | Atomic `update().values()` or `SELECT ... FOR UPDATE` |
| 11 | Optimistic concurrency collision | Two sessions edit same row with `version_id_col` | Second commit raises `StaleDataError` (0 rows) | Catch `StaleDataError`, rollback, re-fetch, and retry |
| 12 | Flush error transaction invalidation | Catch `IntegrityError` on flush; execute next query | `PendingRollbackError: transaction rolled back` | Always issue `await session.rollback()` on error |
| 13 | Timeout partial flush persistence | `asyncio.timeout` triggers after flush before commit | Flushed row stays persistent in the still-open transaction (`session.new` and `session.dirty` are empty) until rollback | Wrap transactions in `async with session.begin():` |
| 14 | Detached instance attribute read | Read expired attribute on object after session close | `DetachedInstanceError: not bound to a Session` | Load attributes before close or call `session.merge()` |
| 15 | `gather(return_exceptions=True)` masking | Check `all(results)` when query raised an exception | `all()` returns `True`; blind attribute access fails | Inspect elements with `isinstance(r, BaseException)` |

## Numbers and limits

The three timing rows were measured on macOS 27.3 (Darwin 27.3.0) arm64 Apple silicon, CPython 3.14.6 from uv, greenlet 3.5.6, with an ad hoc `time.perf_counter_ns` script run as `uv run --frozen python bench.py` from `labs/` (not part of the lab): 200,000 `greenlet.switch()` round trips to a child that switches straight back, median of 7 runs; and `loop.create_task(noop())` for 1,000 trivial coroutines plus `await asyncio.gather(*tasks)`, median of 51 runs per factory (as of 2026-11).
They are single-machine microbenchmarks and move with CPU frequency and load.

| Limit / Metric | Value | Standard / Upstream Source | Concurrency Consequence |
|---|---|---|---|
| Greenlet switch round trip | 274 ns | measured (method above) | Paid on every `await_()` hop between the ORM greenlet and the event loop, so it is negligible next to a database round trip |
| Create and complete 1,000 tasks (default factory) | 1,588 us | measured (method above) | Each task waits for an event loop turn before its first step |
| Create and complete 1,000 tasks (`eager_task_factory`) | 702 us | measured (method above) | Coroutines that finish without suspending skip the scheduling turn |
| CPython cancellation request counter | C `int task_num_cancels_requested`; the pure-Python `Task._num_cancels_requested` is an unbounded `int` | `cpython 3.14.6 Modules/_asynciomodule.c, TaskObj` | Counts every `cancel()` until balanced by `uncancel()` |
| Flush loop guard inside `commit()` | 100 flushes | `sqlalchemy 2.1.8 sqlalchemy/orm/session.py, SessionTransaction._prepare_impl` | Raises `FlushError: Over 100 subsequent flushes have occurred within session.commit() - is an after_flush() hook creating new objects?` |
| Default `QueuePool` pool size | 5 connections | `sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, QueuePool.__init__` (`AsyncAdaptedQueuePool` inherits it) | Persistent connections kept in the pool |
| Default `QueuePool` max overflow | 10 connections | `sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, QueuePool.__init__` | Extra connections opened beyond `pool_size` before callers wait |
| Default `QueuePool` pool timeout | 30.0 seconds | `sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, QueuePool.__init__` | Wait before raising `sqlalchemy.exc.TimeoutError` on pool exhaustion |
| Pool for `sqlite+aiosqlite:///:memory:` | `StaticPool` (one shared connection) | `sqlalchemy 2.1.8 sqlalchemy/dialects/sqlite/aiosqlite.py, get_pool_class` | Lab sessions on `:memory:` share one connection, so lab races are application-side only |
| Python `sqlite3` busy timeout | 5.0 seconds | Python `sqlite3.connect` documentation (`timeout`, "Default five seconds") | Wait on a locked table before `OperationalError` |
| SQLite WAL auto-checkpoint threshold | 1,000 pages | sqlite.org WAL documentation | Triggers an automatic checkpoint back into the database file |
| PostgreSQL default transaction isolation | `read committed` | PostgreSQL `default_transaction_isolation` documentation and Section 13.2.1 | Application read-modify-write loses updates without locks |
| PostgreSQL `lock_timeout` default | 0 (disabled) | PostgreSQL `lock_timeout` documentation | A statement can wait on a row lock indefinitely; deadlocks are still detected separately |

## Portability

The verifier ran the lab only on the workspace interpreter; the other matrix legs were not run because lab checks are paused (the user's instruction, 2026-11-11).
Behavior cells for other versions cite the CPython source at that release.

| Environment / Runtime | Engine / Loop Layer | Drill Test Status | Portability & Concurrency Behavior |
|---|---|---|---|
| CPython 3.12.13 | asyncio default | Not run in verification | `Task.uncancel()` lacks the `_must_cancel = False` reset (3.12.13 `Lib/asyncio/tasks.py`), so a task that cancels itself and uncancels to zero still ends cancelled (one-off probe on 3.12.13 confirmed); `test_drill_03_cancelling_counter_and_uncancel` branches on this |
| CPython 3.13.18 | asyncio default | Not run in verification | `uncancel()` clears `_must_cancel` at zero (gh-116720, GH-117407); `TaskGroup` keeps external and internal cancellation counts separate ("Changed in version 3.13" in the `asyncio` task documentation) |
| CPython 3.14.6 (workspace) | asyncio default | Verified (16 passed in 0.43s) | Behavior shown in this note; see the Worked example output |
| CPython 3.14.10, 3.15.2, 3.15.2t (free-threaded) | asyncio default | Not run in verification | No source difference checked for these releases; run the matrix before relying on them |
| Uvicorn 0.54.0, Hypercorn 0.18.0, Granian 2.8.7 (pinned in `labs/pyproject.toml`) | Server layer | Not exercised by this lab | The drills run directly on an `asyncio` loop with no server; whether and when each server cancels the request task on client disconnect is not verified here |

## Worked example

The executable lab is implemented in [implementation](../labs/src/api_labs/f25_interview_drills_and_design_reviews/asyncio_sqlalchemy_concurrency_drills.py) and validated by [test](../labs/tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py).

Below are three functions copied byte for byte from `labs/src/api_labs/f25_interview_drills_and_design_reviews/asyncio_sqlalchemy_concurrency_drills.py` (other functions omitted): Drill 01 (swallowed cancellation), Drill 06 (scalar `MissingGreenlet`), and Drill 10 (lost update):

```python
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
```

The test execution output captured by the verifier on macOS 27.3 (Darwin 27.3.0) arm64 under CPython 3.14.6 (absolute paths shortened to `labs`; the `hypothesis profile` and `plugins:` header lines omitted):

```text
$ uv run --frozen pytest tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py -v
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- labs/.venv/bin/python
cachedir: .pytest_cache
rootdir: labs
configfile: pyproject.toml
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 16 items

tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_01_swallowed_cancelled_error PASSED [  6%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_02_shielded_cleanup_in_finally PASSED [ 12%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_03_cancelling_counter_and_uncancel PASSED [ 18%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_03_leftover_count_after_swallow PASSED [ 25%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_04_taskgroup_sibling_cancellation PASSED [ 31%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_05_eager_task_factory_reordering PASSED [ 37%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_06_missing_greenlet_expired_scalar PASSED [ 43%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_07_missing_greenlet_unloaded_relationship PASSED [ 50%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_08_run_sync_async_def_trap PASSED [ 56%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_09_concurrent_session_collision PASSED [ 62%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_10_lost_update_read_modify_write PASSED [ 68%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_11_optimistic_locking_stale_data PASSED [ 75%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_12_pending_rollback_after_flush PASSED [ 81%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_13_timeout_partial_flush PASSED [ 87%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_14_detached_instance_vs_merge PASSED [ 93%]
tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py::test_drill_15_gather_return_exceptions_masking PASSED [100%]

============================== 16 passed in 0.43s ==============================
```

## Pitfalls

> [!warning] Pitfall 1: Swallowing `CancelledError` in Background Workers Leaves Orphaned Tasks Running
> - Trigger: Catching `BaseException` in a worker loop or retry block without re-raising `asyncio.CancelledError`.
> - Symptom: Server process hangs on `SIGTERM` shutdown because the worker never finishes; Kubernetes then force-kills the pod when its termination grace period expires, which defaults to 30 seconds (Kubernetes Pod Lifecycle documentation, as of 2026-11).
> - Fix: Always check `if isinstance(e, asyncio.CancelledError): raise` when catching `BaseException`, or restrict exception handling strictly to `except Exception:`.

> [!warning] Pitfall 2: `MissingGreenlet` in Pydantic Serialization After Commit
> - Trigger: Returning an ORM entity directly from a FastAPI endpoint when the session was created with default `expire_on_commit=True`.
> - Symptom: The route logic succeeds, but FastAPI crashes during response serialization with `sqlalchemy.exc.MissingGreenlet: greenlet_spawn has not been called; can't call await_() here. Was IO attempted in an unexpected place?` (`sqlalchemy 2.1.8 sqlalchemy/util/concurrency.py, await_`).
> - Fix: Instantiate `async_sessionmaker(engine, expire_on_commit=False)` or eagerly load all returned attributes into Pydantic DTOs before committing.

> [!warning] Pitfall 3: Reusing an `AsyncSession` After a Caught Flush Exception
> - Trigger: Catching an `IntegrityError` during a bulk insert or user creation attempt and subsequently issuing another query on the same session.
> - Symptom: The second query crashes with `sqlalchemy.exc.PendingRollbackError: This Session's transaction has been rolled back due to a previous exception during flush. To begin a new transaction with this Session, first issue Session.rollback().` followed by the original exception.
> - Fix: Wrap transactional operations in `async with session.begin():` or execute `await session.rollback()` immediately inside the error handling block.

> [!warning] Pitfall 4: Concurrent Execution on a Shared `AsyncSession` Dependency
> - Trigger: Registering `AsyncSession` as a singleton dependency or firing concurrent database operations via `asyncio.gather()` within a single request.
> - Symptom: Randomly intermittent production crashes with `sqlalchemy.exc.InvalidRequestError: This session is provisioning a new connection; concurrent operations are not permitted`.
> - Fix: Guarantee 1:1 mapping between `AsyncSession` and `asyncio.Task`; never pass an active session to multiple coroutines running in `gather` or `TaskGroup`.

> [!warning] Pitfall 5: Silent Lost Updates Under Default PostgreSQL Isolation
> - Trigger: Executing `acc = (await session.execute(select(Account)...)).scalar_one()` followed by `acc.balance += 50` in concurrent API endpoints.
> - Symptom: Under high traffic, account balances or inventory counts drop below expected totals without raising any SQL errors or exceptions.
> - Fix: Enforce pessimistic locking via `with_for_update()` on the select statement, or execute atomic SQL updates (`update(Account).values(balance=Account.balance + 50)`).

## Security and robustness

Concurrency defects in API transactional boundaries represent critical security vulnerabilities.
In the OWASP API Security Top 10 (2023), the closest category is API4:2023 Unrestricted Resource Consumption (pool and worker exhaustion from orphaned or shielded work); race-driven overdrafts are business-logic flaws that the list does not number separately.

1. Time-of-Check to Time-of-Use (TOCTOU) Overdrafts:
When an endpoint verifies account funds before executing a debit, concurrent requests can pass the check simultaneously under `READ COMMITTED` isolation.
If both requests read balance = $100, pass a `balance >= 80` check, and then apply `balance = balance - 80`, both succeed and leave the account at -$60 without tripping validation.
Preventing this requires pessimistic row locks (`SELECT ... FOR UPDATE`) or conditional atomic updates (`UPDATE accounts SET balance = balance - 80 WHERE id = :id AND balance >= 80`).

2. Transaction Poisoning and Connection Leakage:
When an `asyncio.timeout` cancels an active database request, the underlying socket connection may be left in the middle of wire-frame streaming.
If the connection is returned to the connection pool without being reset or discarded, the next HTTP request checking out that connection receives leftover bytes or an aborted transaction state.
SQLAlchemy's pools roll back a connection when it is returned (`reset_on_return=True`, meaning `"rollback"`, is the default in `sqlalchemy 2.1.8 sqlalchemy/pool/base.py, Pool.__init__`), and `pool_pre_ping=True` adds a liveness check on checkout; applications must still ensure that cancellations end in `await session.rollback()` or `await session.close()`.

3. Orphaned Background Tasks via `asyncio.shield`:
Shielding long-running tasks from client disconnects without timeout bounds allows unauthenticated or malicious clients to initiate expensive database queries, disconnect immediately, and exhaust server connection pools.
All shielded operations must have an absolute, bounded timeout independent of the client request connection.

## The principal's view

Staff-plus and distinguished engineers evaluate asynchronous concurrency not as an optimization for raw compute speed, but as an architectural model for high-density I/O multiplexing that trades cognitive complexity for resource efficiency.

1. The Lifespan and Scope of Database Sessions:
In an API service, the `AsyncSession` boundary must align strictly with the unit of work.
A common architectural flaw is attempting to share a session across asynchronous helper services or passing ORM entities across domain layers.
The principal standard is:
- Fast, explicit boundary: Sessions are opened within an endpoint dependency, committed exactly once, and closed before response streaming begins.
- Strict DTO conversion: ORM models are never returned directly to presentation layers; entities are mapped to immutable Pydantic or dataclass objects while the session remains active.
- `expire_on_commit=False`: Enforced across all production session factories to prevent deferred I/O crashes during serialization.

2. Structured Concurrency Over Ad-Hoc Tasks:
Bare `asyncio.create_task` calls that float detached from the request lifecycle create memory leaks, unhandled exception black holes, and broken telemetry.
Staff engineers mandate `asyncio.TaskGroup` for all parallel operations within a request boundary, guaranteeing that child task failures cancel siblings and propagate structured `ExceptionGroup` hierarchies.

3. Transaction Isolation Versus Atomic SQL:
Raising transaction isolation to `SERIALIZABLE` introduces serialization failures (`SQLSTATE 40001`) that demand robust, backoff-driven retry middleware.
For high-throughput transactional hotspots (such as ledger deposits, view counters, or inventory decrements), principal engineers avoid ORM read-modify-write patterns entirely in favor of atomic SQL expressions (`UPDATE ... SET count = count + 1 RETURNING count`) which execute in a single round-trip and eliminate concurrency anomalies at the database engine level.

## Interview questions

> [!question] L5: Explain why catching `Exception` will not catch an `asyncio` task cancellation, but catching `BaseException` will.
>
> > [!success]- Answer
> > Prior to Python 3.8, `asyncio.CancelledError` inherited from `Exception`, which caused blanket exception handlers to accidentally catch and swallow cancellation requests.
> > In Python 3.8 and newer, `CancelledError` inherits directly from `BaseException` (`cpython 3.14.6 Lib/asyncio/exceptions.py, CancelledError`).
> > Because `Exception` also inherits from `BaseException`, an `except Exception:` clause does not intercept `CancelledError`, allowing cancellation to unwind the coroutine frame cleanly.
> > If an engineer writes `except BaseException:`, `CancelledError` will be caught; if the block returns a value instead of re-raising, the task completes normally and reports `task.cancelled() is False`.
> >
> > Follow-up: What happens to a task if `task.cancel()` is called twice and the single `CancelledError` is swallowed, and where does the leftover `cancelling()` count bite?

> [!question] L6: Predict the output: What happens when child task 1 raises a `ValueError` inside an `asyncio.TaskGroup`, and how does `except* asyncio.CancelledError` behave?
>
> > [!success]- Answer
> > When child task 1 raises `ValueError`, `TaskGroup._on_task_done` calls `_abort()`, cancelling all remaining child tasks including child task 2 (`cpython 3.14.6 Lib/asyncio/taskgroups.py, TaskGroup._on_task_done`).
> > Child task 2 unwinds and raises `asyncio.CancelledError`.
> > In `TaskGroup._on_task_done`, line 237 of the 3.14.6 file checks `if task.cancelled(): return`, which filters out `CancelledError` originating from internal sibling aborts.
> > The resulting `ExceptionGroup` contains only `ValueError`, so an `except* asyncio.CancelledError:` block will not execute; only `except* ValueError:` catches the failure.
> >
> > Follow-up: Under what specific circumstance will a `TaskGroup` actually raise or propagate a `CancelledError`?

> [!question] L6: Debug this API: A developer writes `await session.run_sync(do_db_work)` where `async def do_db_work(session): return await session.execute(select(User))`. What happens in production?
>
> > [!success]- Answer
> > `AsyncSession.run_sync` requires a synchronous callable `fn(sync_session)` to run inside a new greenlet via `greenlet_spawn`.
> > Because `do_db_work` was declared with `async def`, invoking `do_db_work(sync_session)` returns a `coroutine` object immediately without executing its body.
> > `run_sync` receives this coroutine object, does not await it, and returns it to the caller.
> > No SQL statement is ever dispatched to the database, the endpoint returns an unawaited coroutine, and CPython emits `RuntimeWarning: coroutine 'do_db_work' was never awaited` when that coroutine object is garbage-collected (the lab calls `result.close()` to suppress it).
> >
> > Follow-up: How do you fix this function so it executes valid ORM operations within `run_sync`?

> [!question] L6: Why does accessing `user.name` after `await session.commit()` raise `MissingGreenlet` in SQLAlchemy 2.1.8, and why does scalar access behave differently from relationship access?
>
> > [!success]- Answer
> > By default, `AsyncSession` sets `expire_on_commit=True`, which expires all mapped attributes in the session identity map when `commit()` succeeds.
> > When code accesses `user.name`, SQLAlchemy detects an expired attribute and initiates an implicit refresh by calling `await_()`.
> > Because `user.name` is accessed in synchronous code outside of `greenlet_spawn`, `await_()` discovers that the active greenlet lacks `__sqlalchemy_greenlet_provider__` and raises `MissingGreenlet` wrapped in `StatementError`.
> > Relationship access raises the same error even without commit if declared with default `lazy="select"`, because navigating the relationship triggers synchronous on-demand query dispatch.
> >
> > Follow-up: What configuration flag on `async_sessionmaker` prevents scalar attribute expiration upon commit?

> [!question] L7: Under Python 3.12+, how does `asyncio.eager_task_factory` alter execution ordering relative to the default task factory, and what race conditions does it expose?
>
> > [!success]- Answer
> > Under the default task factory, `loop.create_task(coro)` schedules the coroutine on the event loop queue via `loop.call_soon`, returning immediately so the calling code runs before the task begins.
> > Under `asyncio.eager_task_factory` (added in 3.12, gh-97696), `create_task()` runs `task_eager_start`, which calls `task_step_impl` synchronously and executes the coroutine until its first uncompleted `await` (`cpython 3.14.6 Modules/_asynciomodule.c, task_eager_start`).
> > Any synchronous preamble inside the coroutine executes before `create_task()` returns to the caller.
> > This exposes race conditions if the caller initializes context variables, acquires locks, or registers callbacks after `create_task()` that the child task assumed would already be in place.
> >
> > Follow-up: If an eager task completes without ever encountering an uncompleted await, does it ever schedule a callback on the event loop?

> [!question] L7: Explain how a lost update occurs under PostgreSQL `READ COMMITTED` isolation during concurrent `balance += 50` updates, and contrast optimistic locking with pessimistic locking fixes.
>
> > [!success]- Answer
> > In `READ COMMITTED`, each query sees a snapshot of committed data at the moment the query begins.
> > Two concurrent transactions both execute `SELECT balance FROM accounts WHERE id = 1` and read `balance = 100`.
> > Both calculate `100 + 50 = 150` in Python application memory.
> > Transaction A executes `UPDATE accounts SET balance = 150` and commits.
> > Transaction B then executes `UPDATE accounts SET balance = 150` and commits, completely overwriting Transaction A's deposit and resulting in $150 instead of $200.
> > Pessimistic locking fixes this by adding `with_for_update()`, forcing Transaction B to block at the `SELECT` until Transaction A commits, allowing B to read 150.
> > Optimistic locking uses `version_id_col` to include `WHERE version = 1` in the update; Transaction B's update matches 0 rows and raises `sqlalchemy.orm.exc.StaleDataError`.
> >
> > Follow-up: How can this update be executed in a single SQL statement that requires neither row locking nor version columns?

> [!question] L6: Predict the output: A developer catches an `IntegrityError` during `await session.flush()` and then executes `await session.execute(select(User))`. What exception is raised and why?
>
> > [!success]- Answer
> > The second execute call raises `sqlalchemy.exc.PendingRollbackError: This Session's transaction has been rolled back due to a previous exception during flush.`
> > When an error occurs during flush, SQLAlchemy's `SessionTransaction` marks the active transaction as broken and automatically rolls it back at the database level.
> > The session remains bound to the failed transaction state to protect data integrity until the caller explicitly acknowledges the failure.
> > The developer must invoke `await session.rollback()` to clear the failed transaction state before any new queries can be issued on that session.
> >
> > Follow-up: How does `async with session.begin():` automate this behavior?

> [!question] L7: What is the exact danger of using `asyncio.shield()` inside a request handler to protect a database write from client disconnection?
>
> > [!success]- Answer
> > `asyncio.shield()` protects the wrapped coroutine from being cancelled when the outer task is cancelled, but it does NOT prevent `CancelledError` from being raised into the outer task awaiting the shield.
> > When the server cancels the request task (for example on client disconnect; which servers do this, and when, is not verified here), the outer task is the one that receives the cancellation.
> > The outer task raises `CancelledError` at its `await shield(...)` and terminates, while the shielded database write continues executing in the background unmonitored.
> > If the caller performs resource cleanup or assumes the write aborted, race conditions occur; furthermore, untracked shielded tasks can accumulate and exhaust database connection pools.
> >
> > Follow-up: How should asynchronous background work be architected if it must reliably outlive client HTTP request lifecycles?

## Related

Prerequisites: [[Predict-the-Output-FastAPI-Dependencies-Yield-Scopes-and-Starlette-Middleware]]

Next: [[Debug-This-API-Production-Incident-Exercises-in-FastAPI-and-SQLAlchemy]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/06-SQL-and-SQLAlchemy]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/16-Asyncio-Deep-Dive]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/17-Concurrency-in-Web-Services-and-Coding]]

- Lab: `labs/tests/f25_interview_drills_and_design_reviews/test_predict_the_output_asyncio_taskgroups_cancellation_and_sqlalchemy_sessions.py`

## Further reading

- Python PEP 3156: Asynchronous IO Support Rebooted (the foundational architecture of Python event loops, futures, and cancellation semantics).
- Python PEP 654: Exception Groups and `except*` (the specification for structured concurrency exception propagation and handling).
- CPython gh-97696: Add eager task creation API to asyncio (the upstream issue behind `eager_task_factory` in CPython 3.12; there is no PEP).
- SQLAlchemy 2.0 AsyncIO Architecture Documentation (maintainer guide detailing the `greenlet_spawn` bridge, `AsyncSession` lifespan, and `MissingGreenlet` prevention).
- PostgreSQL Official Documentation: Chapter 13 Concurrency Control (authoritative specification of transaction isolation levels, row-level locks, and serialization anomalies).
- SQLite WAL Mode Specification (detailed breakdown of single-writer multiple-reader concurrency and lock transitions).
- CPython gh-116720 and GH-117407: Fix corner cases of taskgroups (makes `uncancel()` clear `_must_cancel` at zero and keeps external cancellations from being dropped, CPython 3.13).
- CPython bpo-46752 (GH-31270, commit `602630ac18`): Add TaskGroup; add `Task.cancelling()` and `Task.uncancel()` (the CPython 3.11 origin of the cancellation counter).
- CPython gh-102780: Catching CancelledError requires use of `task.uncancel()` (the upstream report of a leftover cancellation count breaking `asyncio.timeout`).
