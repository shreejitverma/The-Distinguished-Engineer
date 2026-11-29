---
type: problem
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc9112.html"
  - "https://peps.python.org/pep-0492/"
  - "https://peps.python.org/pep-0525/"
  - "https://peps.python.org/pep-0533/"
  - "https://github.com/encode/starlette/tree/1.10.0"
  - "https://github.com/fastapi/fastapi/tree/0.162.0"
  - "https://github.com/sqlalchemy/sqlalchemy/tree/rel_2_1_8"
  - "https://github.com/agronholm/anyio/tree/4.16.0"
  - "https://owasp.org/API-Security/editions/2023/en/0xa1-broken-object-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://github.com/encode/uvicorn/tree/0.54.0"
  - "https://asgi.readthedocs.io/en/latest/specs/www.html"
  - "https://anyio.readthedocs.io/en/stable/cancellation.html"
  - "https://docs.sqlalchemy.org/en/21/orm/extensions/asyncio.html"
  - "https://www.postgresql.org/docs/current/transaction-iso.html"
  - "https://www.postgresql.org/docs/current/sql-set-transaction.html"
  - "https://www.postgresql.org/docs/current/queries-limit.html"
  - "https://www.postgresql.org/docs/current/runtime-config-connection.html"
  - "https://www.postgresql.org/docs/current/errcodes-appendix.html"
  - "https://datatracker.ietf.org/doc/draft-ietf-httpapi-idempotency-key-header/"
  - "https://github.com/advisories/GHSA-2jv5-9r88-3w3p"
  - "https://docs.python.org/3/library/asyncio-dev.html"
  - "https://www.postgresql.org/docs/current/explicit-locking.html"
  - "https://krebsonsecurity.com/2018/11/usps-site-exposed-data-on-60-million-users/"
---

# Debug-This-API Drills: Diagnose and Fix 10 Broken Production FastAPI + SQLAlchemy Endpoints (Memory Leaks, N+1, Thread Starvation, BOLA, and Broken Retries)

> [!summary] Claim
> Most production outages in async FastAPI and SQLAlchemy services come from three boundary violations - blocking work on the event loop thread, ORM session state shared or abandoned across task and exception boundaries, and queries that trust the caller for scope or size - and each one is diagnosed by asking which thread, which session, and which predicate owns the work.

Part of [Interview Drills and Design Reviews](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: `async def` endpoints and async generators run on the single event loop thread, sync `def` endpoints and sync generators are offloaded to AnyIO's 40-token threadpool, and `AsyncSession` is a proxy over a stateful sync `Session` that is "not safe for use in concurrent tasks".
- Contract rule: scope one session to one request and close it in `finally` or `async with`, eager-load relationships at the query, bound `limit` in validation, and put the tenant predicate and the balance check inside the SQL statement.
- Trap: retrying after a failed flush without `await session.rollback()` raises `PendingRollbackError`, and touching an unloaded relationship outside `greenlet_spawn` raises `StatementError` wrapping `MissingGreenlet`.
- Portability fact: these failure modes come from library and event loop semantics, not the GIL; free-threaded builds (PEP 703) do not make `AsyncSession` concurrency-safe, and the lab has only been run on CPython `3.14.6` (the other matrix legs were not run: lab matrix paused by the user on 2026-11-11).
- When not to use it: plain sync WSGI services on sync workers, or read-only cached edge services, where there is no event loop to starve and no async session to share.

## Mental model

```mermaid
flowchart TD
    Client["Client HTTP Request"] --> Uvicorn["ASGI Server (Uvicorn / Hypercorn)"]
    Uvicorn --> RouteMatch["FastAPI Router: Route Dispatch"]
    
    RouteMatch --> Branch{"Endpoint Signature"}
    Branch -- "async def" --> EventLoop["Event Loop Worker Thread<br/>(Single OS Thread)"]
    Branch -- "def" --> ThreadPool["AnyIO Default Worker Threadpool<br/>(CapacityLimiter: 40 Tokens)"]
    
    EventLoop --> DepResolver["Dependency Resolver<br/>(solve_dependencies)"]
    ThreadPool --> DepResolver
    
    DepResolver --> P1["P1: Event Loop Blocking<br/>(Sync call in async def blocks loop)"]
    DepResolver --> P4["P4: Connection Pool Leak<br/>(Exception at yield skips close)"]
    
    DepResolver --> ExecHandler["Endpoint Handler Body"]
    
    ExecHandler --> P2["P2: Concurrent Session Access<br/>(asyncio.gather on 1 AsyncSession)"]
    ExecHandler --> P6["P6: Broken Retries<br/>(Retry on dirty session -> PendingRollbackError)"]
    ExecHandler --> P7["P7: BOLA / IDOR<br/>(Query missing tenant_id predicate)"]
    ExecHandler --> P8["P8: Unbounded Pagination<br/>(Uncapped limit exhausts RAM)"]
    ExecHandler --> P9["P9: Streaming Freezing<br/>(Blocking call in async generator)"]
    ExecHandler --> P10["P10: Lost Update Race<br/>(Read-modify-write balance)"]
    
    ExecHandler --> SQLA["SQLAlchemy AsyncSession Layer"]
    SQLA --> P3["P3: MissingGreenlet & N+1<br/>(Un-awaited lazy relationship)"]
    SQLA --> P5["P5: Bulk Load Memory<br/>(scalars().all() keeps every instance alive)"]
    
    SQLA --> GreenletBridge["greenlet_spawn() Bridge"]
    GreenletBridge --> AsyncDriver["Async DB Driver (asyncpg / aiosqlite)"]
    AsyncDriver --> DB[("Database Engine")]
```

An incoming client HTTP request is accepted by the ASGI server and routed into FastAPI's dispatch pipeline.
The route dispatcher inspects the endpoint signature: functions declared as `async def` execute directly on the event loop thread, whereas `def` functions are offloaded into AnyIO's threadpool, whose default limiter is `CapacityLimiter(40)` in `anyio 4.16.0`.
FastAPI's dependency resolver runs dependencies first, wrapping each async-generator dependency in `contextlib.asynccontextmanager` so its post-`yield` code runs only if the endpoint finishes without raising.
Within the handler body, a blocking call inside `async def` freezes the loop for every connection on the worker, while sharing one `AsyncSession` across `asyncio.gather` tasks collides on the session's internal state machine.
SQLAlchemy runs its sync ORM core inside a greenlet started by `greenlet_spawn`, so a lazy load triggered outside that greenlet raises `MissingGreenlet`, and materializing a large ORM result keeps every instance alive at once.
On the write path, an exception at the dependency's `yield` skips cleanup and leaves the connection checked out, an unhandled flush error leaves the session needing `rollback()`, a primary-key-only lookup exposes another tenant's rows (BOLA), and a read-modify-write in Python memory loses concurrent debits.

## How it works

### 1. Threadpool Starvation and Event Loop Blocking

In FastAPI, the mechanism executing an endpoint depends on whether it is a coroutine function `(fastapi 0.162.0 fastapi/routing.py, run_endpoint_function)`.
When an endpoint is defined with `async def`, FastAPI awaits it directly on the event loop thread via `await dependant.call(**values)`.
If this coroutine executes a synchronous blocking call - such as `time.sleep()`, synchronous `requests.get()`, or a CPU-intensive loop - it never reaches a suspension point, so the event loop runs nothing else until it returns.
Every other connection on that worker process stalls: new bytes wait in the kernel socket buffer, timer callbacks fire late, and health checks time out.
The lab proves the "nothing else runs" part deterministically: a ticker task scheduled before the call records 0 iterations during `broken_sync_in_async_endpoint` and more than 0 during `fixed_async_offload_endpoint`.

```python
# fastapi 0.162.0 fastapi/routing.py, lines 363-376
async def run_endpoint_function(
    *, dependant: Dependant, values: dict[str, Any], is_coroutine: bool
) -> Any:
    # Only called by get_request_handler. Has been split into its own function to
    # facilitate profiling endpoints, since inner functions are harder to profile.
    assert dependant.call is not None, "dependant.call must be a function"

    if is_coroutine:
        with _operation(name="endpoint", function=dependant.call):
            return await dependant.call(**values)
    else:
        return await run_in_threadpool(
            _run_sync_endpoint, function=dependant.call, arguments=values
        )
```

Conversely, when an endpoint is declared with `def`, FastAPI calls `starlette.concurrency.run_in_threadpool`, which wraps the call in `functools.partial` and awaits `anyio.to_thread.run_sync(func)` `(starlette 1.10.0 starlette/concurrency.py, run_in_threadpool)`.
`run_sync` uses the default limiter when none is passed, and on the asyncio backend that limiter is created lazily as `CapacityLimiter(40)` and stored in a context variable `(anyio 4.16.0 anyio/_backends/_asyncio.py, AsyncIOBackend.current_default_thread_limiter)`; the public `anyio.to_thread.current_default_thread_limiter()` delegates to it `(anyio 4.16.0 anyio/to_thread.py, current_default_thread_limiter)`.
When all 40 tokens are borrowed, the next borrower parks on an `asyncio.Event` in the limiter's `_wait_queue` until a token is released `(anyio 4.16.0 anyio/_backends/_asyncio.py, CapacityLimiter.acquire_on_behalf_of)`.
The same 40 tokens are shared by sync endpoints, sync dependencies, and sync `StreamingResponse` iterators (Section 9), so one slow sync path starves the others.
If those threads also hold database connections, the threadpool and the connection pool saturate together: requests first queue on the limiter, then on the pool's `timeout`.

### 2. Concurrent Operations on a Single AsyncSession

The SQLAlchemy `AsyncSession` is a proxy for a traditional `Session` instance, and its docstring states it "is **not safe for use in concurrent tasks.**" `(sqlalchemy 2.1.8 sqlalchemy/ext/asyncio/session.py, AsyncSession)`.
The proxied `Session` holds mutable state: one active `SessionTransaction`, the identity map, the pending and dirty sets, and the connection checkout for each bind.

When an engineer fans out queries with `asyncio.gather(task_a(db), task_b(db))` on the same `AsyncSession`, both coroutines drive that state machine.
When the first coroutine awaits database I/O, the event loop runs the second, which then issues a query, provisions a connection, or flushes while the first operation is still in progress.
SQLAlchemy detects the overlap and raises one of several errors, depending on where the second task lands: `InvalidRequestError: Session is already flushing` (what the lab gets on `aiosqlite`, raised when `self._flushing` is already set in `(sqlalchemy 2.1.8 sqlalchemy/orm/session.py, Session.flush)`), `InvalidRequestError: This session is provisioning a new connection; concurrent operations are not permitted` (code `isce`, from `SessionTransaction._raise_for_prerequisite_state`), or `IllegalStateChangeError: Method '...()' can't be called here; method '...()' is already in progress and this would cause an unexpected state change to ...` `(sqlalchemy 2.1.8 sqlalchemy/orm/state_changes.py, _StateChange.declare_states)`.
To run queries in parallel, give each concurrent coroutine its own `AsyncSession` from the `async_sessionmaker`, and accept that they are then separate transactions with separate snapshots.

### 3. ORM N+1 Query Cascade and MissingGreenlet

In synchronous SQLAlchemy, reading an unloaded relationship (such as `department.employees`) goes through the instrumented attribute descriptor (`InstrumentedAttribute.__get__`), which emits a lazy `SELECT` and populates the collection.
In asynchronous SQLAlchemy the ORM core is still synchronous; it reaches the async driver through `await_()`, which only works inside a greenlet created by `greenlet_spawn` `(sqlalchemy 2.1.8 sqlalchemy/util/concurrency.py, await_)`.

```python
# sqlalchemy 2.1.8 sqlalchemy/util/concurrency.py, lines 143-160
def await_(awaitable: Awaitable[_T]) -> _T:
    """Awaits an async function in a sync method.

    The sync method must be inside a :func:`greenlet_spawn` context.
    :func:`await_` calls cannot be nested.

    :param awaitable: The coroutine to call.

    """
    # this is called in the context greenlet while running fn
    current = _concurrency_shim.getcurrent()
    if not getattr(current, "__sqlalchemy_greenlet_provider__", False):
        _safe_cancel_awaitable(awaitable)

        raise exc.MissingGreenlet(
            "greenlet_spawn has not been called; can't call await_() "
            "here. Was IO attempted in an unexpected place?"
        )
```

When an endpoint loads `select(Department)` and later reads `dept.employees` (directly, or inside Pydantic serialization), the lazy load runs on the plain event loop greenlet and `await_()` raises.
The lab observes it wrapped by the statement layer: `sqlalchemy.exc.StatementError: (sqlalchemy.exc.MissingGreenlet) greenlet_spawn has not been called; can't call await_() here. Was IO attempted in an unexpected place?` (CPython `3.14.6`, `aiosqlite 0.22.1`).
If an engineer works around it by awaiting one query per parent (`for dept in depts: await session.scalars(...)`), they reintroduce N+1: 500 departments cost 501 sequential round trips.
The fix is eager loading at the query boundary: `selectinload(Department.employees)` issues one parent query plus one `WHERE ... IN (...)` query per 500 parent keys (`_chunksize = 500` in `(sqlalchemy 2.1.8 sqlalchemy/orm/strategies.py, _SelectInLoader)`), while `joinedload` adds a `LEFT OUTER JOIN` to the parent query and duplicates parent columns per child row.

### 4. Connection Pool Exhaustion on Client Disconnect

HTTP clients abort constantly: mobile devices drop coverage, users close tabs, and reverse proxies give up on slow upstreams.
Under the ASGI HTTP specification, `http.disconnect` is "Sent to the application if receive is called after a response has been sent or after the HTTP connection has been closed"; the specification does not say the server cancels the application.
Uvicorn 0.54.0 follows that model: on `connection_lost` it sets `self.cycle.disconnected = True` and wakes `message_event`, and it does not cancel the request task `(uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, H11Protocol.connection_lost)`.
So a plain endpoint usually runs to completion after a disconnect; cancellation reaches it only when something cancels the task, such as server shutdown, a timeout wrapper (`asyncio.timeout`, `anyio.fail_after`), or a task group in middleware.

FastAPI wraps every async-generator dependency in `asynccontextmanager` `(fastapi 0.162.0 fastapi/dependencies/utils.py, _solve_generator)`, so any exception the endpoint raises - `CancelledError` or an ordinary error - is thrown into the generator at its `yield`.
A dependency without guaranteed cleanup therefore leaks on every failure path, not only on disconnects:

```python
# Simplified excerpt of the pattern in broken_dependency_with_leak (the lab version adds a leak tracker)
async def get_db():
    session = AsyncSession(engine)
    yield session
    # Any exception thrown in at the yield (including CancelledError) skips these lines:
    await session.commit()
    await session.close() # NEVER EXECUTED on the failure path
```

The exception propagates out of the `yield`, so `await session.close()` never runs and the session keeps its connection checked out of the pool.
`create_async_engine` uses `AsyncAdaptedQueuePool`, a subclass of `QueuePool` with identical arguments, whose defaults are `pool_size=5`, `max_overflow=10`, and `timeout=30.0` `(sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, QueuePool.__init__)`.
Once `pool_size + max_overflow` connections are leaked, later checkouts wait `timeout` seconds and fail with `sqlalchemy.exc.TimeoutError: QueuePool limit of size 5 overflow 10 reached, connection timed out, timeout 30.00` (code `3o7r`).
The fix is `try ... finally` around the `yield`, or `async with session_maker() as session: yield session`, both of which close the session on every exit path; the lab proves it by driving both dependencies through `asynccontextmanager` and raising `CancelledError` and `RuntimeError` inside the block.
Under AnyIO cancel scopes, cancellation is level-triggered, so an `await` inside `finally` is itself cancelled again; shield cleanup that must finish with `anyio.CancelScope(shield=True)` (AnyIO documentation, "Shielding").

### 5. Bulk Query Memory Growth and the Identity Map

SQLAlchemy's ORM keeps an identity map so that one database row maps to one Python object per session `(sqlalchemy 2.1.8 sqlalchemy/orm/identity.py, IdentityMap)`.
The `Session` uses the weak-referencing subclass `identity._WeakInstanceDict()` `(sqlalchemy 2.1.8 sqlalchemy/orm/identity.py, _WeakInstanceDict)`: an unmodified instance stays in `session.identity_map` only while something else references it, and only new, dirty, or deleted instances are held strongly through `InstanceState._strong_obj` `(sqlalchemy 2.1.8 sqlalchemy/orm/state.py, InstanceState)`.
The lab measures this on CPython `3.14.6`: 50 loaded rows give `len(session.identity_map) == 50` while the list is alive, 0 after `del` and `gc.collect()`, and 50 again if every row was modified first, until `session.expunge_all()`.

The real memory trap is materialization, not the map itself.
`AsyncSession.execute()` runs with `prebuffer_rows=True` `(sqlalchemy 2.1.8 sqlalchemy/ext/asyncio/session.py, _EXECUTE_OPTIONS)`, so the whole result is fetched before control returns, and `result.scalars().all()` then builds every ORM instance and its `InstanceState` in one list.
A 100,000-row export built that way holds 100,000 instances at once, and if the loop modifies them (for example stamping `exported_at`), they stay strongly referenced until flush or expunge.
Worker Resident Set Size grows with result size and can end in a Linux OOM kill (`SIGKILL`, exit status 137 in containers).
To process large result sets, use `await session.stream_scalars(stmt.execution_options(yield_per=1000))` and drop each partition after writing it, call `session.expunge_all()` per batch when objects were modified, or select Core columns (`select(AuditLog.id, AuditLog.action)`), which return `Row` tuples and create no ORM instances.

### 6. Broken Retries Poisoning Transactions with PendingRollbackError

Retry libraries (such as `tenacity` or `stamina`) are used to survive transient database errors: deadlocks (`SQLSTATE 40P01`), serialization failures (`SQLSTATE 40001`), and lock timeouts.
When a flush fails, SQLAlchemy rolls back the database transaction and moves the session's `SessionTransaction` to `SessionTransactionState.DEACTIVE`, remembering the original exception in `_rollback_exception` `(sqlalchemy 2.1.8 sqlalchemy/orm/session.py, SessionTransaction)`.
Every later operation hits the prerequisite-state check:

```python
# sqlalchemy 2.1.8 sqlalchemy/orm/session.py, lines 983-995
    def _raise_for_prerequisite_state(
        self, operation_name: str, state: _StateChangeState
    ) -> NoReturn:
        if state is SessionTransactionState.DEACTIVE:
            if self._rollback_exception:
                raise sa_exc.PendingRollbackError(
                    "This Session's transaction has been rolled back "
                    "due to a previous exception during flush."
                    " To begin a new transaction with this Session, "
                    "first issue Session.rollback()."
                    f" Original exception was: {self._rollback_exception}",
                    code="7s2a",
                )
```

If an endpoint catches the exception and retries on the same `AsyncSession` without `await session.rollback()`, every attempt raises `sqlalchemy.exc.PendingRollbackError` immediately; the lab's message ends with `Original exception was: (sqlite3.IntegrityError) UNIQUE constraint failed: unique_items.sku`.
A transient failure that would have succeeded on the second attempt becomes a guaranteed failure that burns every retry and returns `500 Internal Server Error`.
After `rollback()`, the objects added in the failed transaction are expunged, so the retry must rebuild its unit of work rather than just call `flush()` again.

### 7. Broken Object-Level Authorization (BOLA / IDOR)

Broken Object Level Authorization is ranked API1 in the OWASP API Security Top 10 2023, rated exploitability "Easy", prevalence "Widespread", and technical impact "Moderate".
It occurs when an endpoint accepts a resource identifier (such as `/api/v1/invoices/{invoice_id}`) and looks the record up by that identifier alone, without checking that the authenticated caller may access it.

```sql
-- Illustrative SQL for the un-scoped lookup in broken_get_invoice (not captured from the lab)
SELECT id, tenant_id, amount_cents, description 
FROM tenant_invoices 
WHERE id = :invoice_id;
```

An attacker authenticated as `tenant_beta` can enumerate invoice identifiers and read invoices belonging to `tenant_alpha`; the lab's broken endpoint returns `200 OK` with `"tenant_id": "tenant_alpha"` to an unscoped caller.
Put the authorization check in the data access layer: every query for a tenant-owned resource predicates on the caller's tenant (`WHERE id = :invoice_id AND tenant_id = :caller_tenant_id`).
When the scoped lookup finds nothing, return `404 Not Found` (RFC 9110 Section 15.5.5); RFC 9110 Section 15.5.4 explicitly allows an origin server that wishes to hide the existence of a forbidden resource to respond with `404` instead of `403 Forbidden`.
That only removes the existence oracle if the `404` for "exists but not yours" is indistinguishable from "does not exist", including body and timing.

### 8. Unbounded Pagination and Serialization Memory Exhaustion

APIs that expose list endpoints (such as `GET /api/v1/events`) usually take `limit` and `offset` query parameters.
When an endpoint declares `limit: int = 100` with no bounds, a client can send `GET /api/v1/events?limit=1000000`.
FastAPI validates only that it is an integer and passes it straight to SQLAlchemy's `.limit(limit)`; the lab's broken endpoint answers `limit=10000` with `200 OK`.

The database then produces up to a million rows, the driver buffers them (Section 5: `AsyncSession.execute()` prebuffers), the ORM builds a million instances, and FastAPI validates and serializes a million response objects.
The combined allocation can exhaust container memory and holds the event loop thread for the whole serialization.
Large `OFFSET` values are a separate cost: PostgreSQL documents that "The rows skipped by an OFFSET clause still have to be computed inside the server; therefore a large OFFSET might be inefficient."
OWASP API4:2023 lists "Number of records per page to return in a single request-response" among the limits an API must enforce, without prescribing a number.
Enforce bounds in validation with `Annotated[int, Query(ge=1, le=100)]` (the lab's fixed endpoint returns `422 Unprocessable Content` for `limit=10000`) and prefer keyset pagination (`WHERE id > :cursor ORDER BY id ASC LIMIT :limit`) for deep pages.

### 9. Event Loop Freezing via Blocking StreamingResponse Generators

Starlette's `StreamingResponse` accepts a sync or an async iterable, and treats them differently `(starlette 1.10.0 starlette/responses.py, StreamingResponse.__init__)`: an `AsyncIterable` is used as is, and anything else is wrapped in `iterate_in_threadpool(content)`.
`iterate_in_threadpool` calls `anyio.to_thread.run_sync(_next, as_iterator)` for every chunk `(starlette 1.10.0 starlette/concurrency.py, iterate_in_threadpool)`, so a sync generator that sleeps or does blocking I/O between `yield`s blocks a worker thread and one of the 40 limiter tokens, not the event loop.
The lab proves it: every `next()` of `offloaded_sync_streaming_generator` runs on a thread other than the event loop thread.

The freezing trap is the async generator that calls blocking code: `async def generate_csv(): time.sleep(...); yield chunk` runs on the event loop thread and never suspends between chunks.
In the lab, a ticker task makes 0 progress while `broken_blocking_async_streaming_generator` is drained, and more than 0 while `fixed_async_streaming_generator` (which awaits `asyncio.sleep`) is drained.
While such a stream runs, the worker cannot accept requests or service other connections.
Fix it by making every wait in an async generator a real `await` (`async for row in await session.stream(...)`), or by keeping the blocking work in a sync generator and sizing the threadpool for the number of concurrent streams.
For ASGI `spec_version` below `2.4` (Uvicorn's h11 protocol reports `"2.3"`), `StreamingResponse` also runs `listen_for_disconnect` in a task group and cancels the stream when `http.disconnect` arrives; at `2.4` and above it relies on `send()` raising `OSError` after disconnect.

### 10. Race Conditions and Lost Updates on Financial Balances

Under concurrency, read-modify-write in Python memory loses updates.
Consider a debit endpoint that queries an account balance:

```python
# Simplified excerpt of broken_debit_balance (the lab uses a Wallet model and an asyncio.sleep between read and write)
account = (await session.execute(select(Account).where(Account.id == acc_id))).scalar_one()
if account.balance >= amount:
    account.balance -= amount
    await session.commit()
```

Under PostgreSQL's default isolation level, `READ COMMITTED` (the SQL standard's default is `SERIALIZABLE`), two concurrent requests against a wallet holding $100 both read `account.balance == 100`.
Both evaluate `100 >= 100` as true, and the ORM emits `UPDATE accounts SET balance = 0 WHERE id = ...` in each transaction.
The second `UPDATE` waits for the first to commit, re-evaluates its `WHERE id = ...` against the new row version, still matches, and writes `0` again.
Both commits succeed: the balance is $0, but two $100 debits were approved - a double spend.

To guarantee correctness, the check and the write must be one atomic step.
This can be accomplished via pessimistic row-level locking (illustrative, not exercised by the lab, which runs on SQLite):

```python
stmt = select(Account).where(Account.id == acc_id).with_for_update()
```

Or via an atomic conditional SQL update (simplified excerpt of `fixed_atomic_debit_balance`; the lab returns a boolean instead of raising `HTTPException`):

```python
stmt = (
    update(Account)
    .where(Account.id == acc_id, Account.balance >= amount)
    .values(balance=Account.balance - amount)
)
result = await session.execute(stmt)
if result.rowcount == 0:
    raise HTTPException(status_code=400, detail="Insufficient funds")
```

The conditional update needs no separate `SELECT` round trip and holds the row lock only for one statement.
Its correctness under `READ COMMITTED` comes from PostgreSQL's update rule: the second updater waits for the first to commit, and "The search condition of the command (the WHERE clause) is re-evaluated" on the updated row, so `balance >= 100` is now false and `rowcount` is `0`.
Other engines differ (MySQL InnoDB defaults to `REPEATABLE READ`), so verify the re-check semantics on the engine you run.

## Numbers and limits

| Parameter / Limit | Default Value | Production Ceiling | Failure Mode / Consequence | Source / Verification (as of 2026-11) |
|---|---|---|---|---|
| AnyIO default threadpool tokens | 40 threads | 100 - 200 threads | Concurrency bottleneck on `def` endpoints, sync dependencies, and sync streams; queue latency spikes | `anyio 4.16.0 anyio/_backends/_asyncio.py, AsyncIOBackend.current_default_thread_limiter` |
| SQLAlchemy `QueuePool` size | 5 connections | 20 - 50 connections | Connection exhaustion under concurrent loads | `sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, QueuePool.__init__` |
| SQLAlchemy `QueuePool` max overflow | 10 connections | 10 - 20 connections | Spikes database backend process count | `sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, QueuePool.__init__` |
| SQLAlchemy `QueuePool` timeout | 30.0 seconds | 5.0 - 10.0 seconds | 30 s latency cliff before raising `TimeoutError` | `sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, QueuePool.__init__` |
| SQLAlchemy connection recycle | -1 (no recycle) | 300 - 1800 seconds | Silent connection drops by firewalls / NAT intermediaries | `sqlalchemy 2.1.8 sqlalchemy/pool/base.py, Pool.__init__` |
| asyncio slow-callback threshold | `loop.slow_callback_duration = 0.1` s, logged only in debug mode | < 20 ms per callback | Tail latency and missed heartbeats while one callback holds the loop | CPython `3.14.6` `asyncio/base_events.py, BaseEventLoop.__init__`; Python docs "Developing with asyncio" |
| Identity map retention | Weak references; only new, dirty, or deleted instances held strongly | Batches of < 1,000 instances | RSS growth comes from materialized lists and dirty objects, not clean map entries | `sqlalchemy 2.1.8 sqlalchemy/orm/identity.py, _WeakInstanceDict`; measured in the lab (50 -> 0 after `del` + `gc.collect()`) |
| Maximum pagination page size | Unbounded (naive) | 50 - 100 items | Serialization CPU saturation and memory exhaustion | OWASP API4:2023 requires a records-per-page limit but gives no number |
| PostgreSQL `max_connections` | Typically 100 connections | Bounded by RAM / PgBouncer | New connections rejected with `53300 too_many_connections` | PostgreSQL current docs, "Connections and Authentication" and Appendix A |
| SQLAlchemy `selectinload` batch | 500 parent keys per `IN` query | Keep the default | More round trips than "two queries" once parents exceed 500 | `sqlalchemy 2.1.8 sqlalchemy/orm/strategies.py, _SelectInLoader._chunksize` |

The "Production Ceiling" column is operating guidance from this note, not a sourced limit; size it from load tests and the database's connection budget.

## Portability

Only the CPython `3.14.6` leg and the installed-source readings below were executed or read here (as of 2026-11-28).
The other CPython legs, the Debian Trixie and Alpine containers, and HTTP/2 and HTTP/3 request drives were not run, because the user paused lab matrix, container, and coverage runs on 2026-11-11; a cell reading "Not run" makes no claim.

| Runtime / Component | Version / Specification | Drill 1 (Threadpool) | Drill 2 (Concurrent Session) | Drill 3 (MissingGreenlet) | Drill 4 (Disconnect Leak) | Notes and References |
|---|---|---|---|---|---|---|
| CPython 3.12 | `3.12.16` | Not run | Not run | Not run | Not run | Matrix leg paused (2026-11-11) |
| CPython 3.13 | `3.13.18` | Not run | Not run | Not run | Not run | Matrix leg paused (2026-11-11) |
| CPython 3.14 | `3.14.6` | Loop blocked: ticker 0 ticks | `InvalidRequestError: Session is already flushing` | `StatementError` wrapping `MissingGreenlet` | Leaks when an exception is thrown at `yield` | Lab run 2026-11-28, macOS 27.3 arm64 (Darwin `27.3.0`), uv CPython `3.14.6` |
| CPython 3.15 | `3.15.2` | Not run | Not run | Not run | Not run | Matrix leg paused (2026-11-11) |
| CPython 3.15t (free-threaded) | `3.15.2t` | Not run | Not run | Not run | Not run | Not run; the `AsyncSession` docstring forbids concurrent-task use regardless of build (`sqlalchemy 2.1.8 sqlalchemy/ext/asyncio/session.py, AsyncSession`) |
| Uvicorn | `0.54.0` | Not run against a live server; the in-process lab proves the loop-level mechanism | Library behavior, server-independent | Library behavior, server-independent | Sets `disconnected`, does not cancel the app task | `uvicorn 0.54.0 uvicorn/protocols/http/h11_impl.py, H11Protocol.connection_lost`; reports ASGI `spec_version` `"2.3"` (same file); `uvloop` `0.23.0` is installed in the lab venv |
| Hypercorn | `0.18.0` | Not run | Library behavior, server-independent | Library behavior, server-independent | Sends `http.disconnect` on stream close and does not cancel the app task | `hypercorn 0.18.0 hypercorn/protocol/http_stream.py, HTTPStream.handle` (`StreamClosed` -> `app_put({"type": "http.disconnect"})`); `_handle` in `hypercorn/asyncio/task_group.py` only re-raises `CancelledError`, and the `h11.py` protocol closes the stream with `StreamClosed` on `Closed()` |
| Granian | `2.8.7` | Not run, no claim | Library behavior, server-independent | Library behavior, server-independent | Not run, no claim | Rust HTTP runtime; its disconnect logic is compiled into `granian/_granian.cpython-314-darwin.so`, so no Python source was read |
| HTTP/1.1 | RFC 9112 | Not driven | Not driven | Not driven | Uvicorn h11 and Hypercorn `h11.py` paths read as above | RFC 9112 Section 9.6 ("Tear-down") defines connection close; the lab drives the ASGI app in-process, not a socket |
| HTTP/2 | RFC 9113 | Not driven | Not driven | Not driven | Hypercorn `h2.py` calls `stream.handle(StreamClosed(...))` when a stream closes, reaching the same `HTTPStream` code | `hypercorn 0.18.0 hypercorn/protocol/h2.py` (line 399 at this release) |
| HTTP/3 over QUIC | RFC 9114 | Not driven | Not driven | Not driven | Hypercorn `h3.py` also builds `HTTPStream` for each request stream | `hypercorn 0.18.0 hypercorn/protocol/h3.py`; Hypercorn needs the `h3` extra (`aioquic`, `1.7.2` in the lab venv) |

## Worked example

The complete implementation supporting these drills is located in [implementation](../labs/src/api_labs/f25_interview_drills_and_design_reviews/production_incident_drills.py), and its verified test suite is in [test](../labs/tests/f25_interview_drills_and_design_reviews/test_debug_this_api_production_incident_exercises_in_fastapi_and_sqlalchemy.py).

The following code provides a simplified excerpt demonstrating the core repairs for three critical production incidents: connection pool leaks on client cancellation, bulk-load memory retention, and atomic financial updates:

```python
# Simplified excerpt from production_incident_drills.py

from typing import AsyncGenerator
from fastapi import HTTPException
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

# Drill 4: Guaranteed Session Cleanup on Client Disconnect
async def fixed_dependency_guaranteed_cleanup(
    session_factory: async_sessionmaker[AsyncSession],
) -> AsyncGenerator[AsyncSession, None]:
    """Correct: session lifecycle bound in async context manager / try-finally."""
    session = session_factory()
    try:
        yield session
        await session.commit()
    except Exception:
        await session.rollback()
        raise
    finally:
        await session.close()


# Drill 5: Core Projection to Avoid Identity Map Memory Accumulation
async def fixed_bulk_query_core_or_expunge(session: AsyncSession) -> int:
    """Correct: a Core column projection returns Row tuples, not ORM instances."""
    stmt = select(AuditLog.id, AuditLog.action)
    result = await session.execute(stmt)
    _ = result.all()
    # No ORM instances were created, so nothing was registered in the identity map
    return len(session.identity_map)


# Drill 10: Atomic Conditional Update for Financial Balances
async def fixed_atomic_debit_balance(
    session: AsyncSession, wallet_id: int, amount: int
) -> bool:
    """Correct: atomic single-statement SQL update with conditional predicate."""
    stmt = (
        update(Wallet)
        .where(Wallet.id == wallet_id, Wallet.balance >= amount)
        .values(balance=Wallet.balance - amount)
    )
    result = await session.execute(stmt)
    await session.commit()
    return result.rowcount > 0
```

The test harness executes all 10 drills in-process against an async in-memory SQLite database via `aiosqlite 0.22.1`.
For a `:memory:` URL the `aiosqlite` dialect uses `StaticPool`, so every session in the lab shares one DBAPI connection; Drill 10 therefore demonstrates the Python-level race and the single-statement fix, not PostgreSQL's isolation semantics.
Drills 1 and 9 count iterations of a ticker task scheduled before the work, which is deterministic because the broken variants contain no suspension point.
Here is the captured test execution output (one run on 2026-11-28, macOS 27.3 arm64, Darwin `27.3.0`, uv CPython `3.14.6`):

```text
$ uv run --frozen pytest tests/f25_interview_drills_and_design_reviews/test_debug_this_api_production_incident_exercises_in_fastapi_and_sqlalchemy.py -v
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Debug-This-API-Production-Incident-Exercises-in-FastAPI-and-SQLAlchemy/verify/labs/.venv/bin/python
cachedir: .pytest_cache
hypothesis profile 'default'
rootdir: /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Debug-This-API-Production-Incident-Exercises-in-FastAPI-and-SQLAlchemy/verify/labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 10 items

tests/f25_interview_drills_and_design_reviews/test_debug_this_api_production_incident_exercises_in_fastapi_and_sqlalchemy.py::test_drill_01_event_loop_blocking_vs_cooperative_yield PASSED [ 10%]
tests/f25_interview_drills_and_design_reviews/test_debug_this_api_production_incident_exercises_in_fastapi_and_sqlalchemy.py::test_drill_02_shared_async_session_concurrency_collision PASSED [ 20%]
tests/f25_interview_drills_and_design_reviews/test_debug_this_api_production_incident_exercises_in_fastapi_and_sqlalchemy.py::test_drill_03_lazy_load_missing_greenlet_and_eager_fix PASSED [ 30%]
tests/f25_interview_drills_and_design_reviews/test_debug_this_api_production_incident_exercises_in_fastapi_and_sqlalchemy.py::test_drill_04_session_leak_on_cancellation_and_guaranteed_cleanup PASSED [ 40%]
tests/f25_interview_drills_and_design_reviews/test_debug_this_api_production_incident_exercises_in_fastapi_and_sqlalchemy.py::test_drill_05_identity_map_accumulation_and_core_fix PASSED [ 50%]
tests/f25_interview_drills_and_design_reviews/test_debug_this_api_production_incident_exercises_in_fastapi_and_sqlalchemy.py::test_drill_06_pending_rollback_error_on_unrolled_back_retry PASSED [ 60%]
tests/f25_interview_drills_and_design_reviews/test_debug_this_api_production_incident_exercises_in_fastapi_and_sqlalchemy.py::test_drill_07_bola_vulnerability_and_tenant_scoped_fix PASSED [ 70%]
tests/f25_interview_drills_and_design_reviews/test_debug_this_api_production_incident_exercises_in_fastapi_and_sqlalchemy.py::test_drill_08_unbounded_pagination_and_query_validation PASSED [ 80%]
tests/f25_interview_drills_and_design_reviews/test_debug_this_api_production_incident_exercises_in_fastapi_and_sqlalchemy.py::test_drill_09_streaming_response_async_generator PASSED [ 90%]
tests/f25_interview_drills_and_design_reviews/test_debug_this_api_production_incident_exercises_in_fastapi_and_sqlalchemy.py::test_drill_10_lost_update_race_condition_and_atomic_fix PASSED [100%]

======================== 10 passed, 2 warnings in 1.23s ========================
```

That run preceded a typing-only change (an `isinstance(result, CursorResult)` guard in Drill 10 and one `del` in the Drill 5 test); rerunning the same file with `-q` on the final code gave `10 passed, 2 warnings in 0.98s`.
The two warnings are an `SAWarning` from Drill 2 (`Session.add()` during flush, the collision itself) and a `RuntimeWarning: coroutine 'Connection.cursor' was never awaited` surfaced by `gc.collect()` in Drill 5 from a driver coroutine abandoned by an earlier drill (its origin was not traced).

## Pitfalls

> [!warning] Pitfall 1: Event Loop Starvation via Synchronous Cryptographic Verification
> Trigger: Performing CPU-heavy cryptographic operations (such as Argon2 password hashing or RSA signature verification) directly inside an `async def` endpoint.
> Symptom: P99 response latency across all endpoints spikes to several seconds; cluster load balancers evict healthy nodes due to failed HTTP health probes.
> Incident: CVE-2024-24762 (GHSA-2jv5-9r88-3w3p, published 2024-02-12, CVSS 7.5) in `python-multipart` `<= 0.0.6`: a crafted `Content-Type` option made a regular expression run for minutes "while holding the main event loop", so the process could not handle other requests; patched in `0.0.7`.
> Fix: Offload CPU-bound calculations explicitly using `await anyio.to_thread.run_sync(verify_password, password, hashed)` or delegate authentication to an external reverse proxy; the offload consumes one of the 40 default limiter tokens per call, so a login burst can still starve other sync work.

> [!warning] Pitfall 2: Silent Transaction Abandonment and Connection Exhaustion
> Trigger: An endpoint raises (an error, a timeout, or a cancellation) while its dependency yields the session without a `finally: await session.close()` block.
> Symptom: The pool reaches `pool_size + max_overflow` checked-out connections; logs show `QueuePool limit of size 5 overflow 10 reached, connection timed out, timeout 30.00`.
> Fix: Enforce structured resource lifecycles using `async with session_maker() as session: yield session` in all FastAPI database dependencies, and alert on pool checked-out count rather than on the timeout error.

> [!warning] Pitfall 3: Deadlock Cascades from Unordered Bulk Locking
> Trigger: Two concurrent transactions attempt to lock multiple rows (e.g. transferring assets between accounts) in conflicting order (Transaction 1 locks A then B; Transaction 2 locks B then A).
> Symptom: Database engines detect circular wait graphs and abort one transaction with `deadlock detected (SQLSTATE 40P01)`.
> Source: PostgreSQL documentation, "Deadlocks": "The best defense against deadlocks is generally to avoid them by being certain that all applications using a database acquire locks on multiple objects in a consistent order"; PostgreSQL aborts one transaction and which one "is difficult to predict".
> Fix: Always sort entity identifiers before acquiring row locks (`SELECT ... WHERE id IN (...) ORDER BY id FOR UPDATE`).

> [!warning] Pitfall 4: BOLA Vulnerability via Trusted Path Parameters (OWASP API1:2023)
> Trigger: Relying on client-supplied path or body identifiers to query database records without validating against session tenant context.
> Symptom: Unauthorized users access confidential records by incrementing or guessing entity IDs; severe compliance and security breach.
> Incident: in November 2018 KrebsOnSecurity reported that a USPS Informed Visibility API let any logged-in usps.com user query account details of some 60 million other users (email, username, account number, street address, phone), with wildcard search parameters returning whole data sets and no special tools needed (Krebs, 2018-11-21); the report describes the missing check, not the code, so it is an analogue of this drill rather than a reproduction.
> Fix: Hardcode tenant identity into the data layer filter predicates (`WHERE id = :id AND tenant_id = :current_tenant_id`) and return `404 Not Found` on mismatch; OWASP also recommends random, unpredictable record IDs as a secondary control, never as the authorization check.

## Security and robustness

Building robust production APIs requires rigorous boundary validation and defense-in-depth across the application lifecycle.

### Threat Modeling and OWASP API Top 10

The most critical vulnerabilities affecting FastAPI and SQLAlchemy applications map directly to the OWASP API Security Top 10 (2023):
- API1:2023 Broken Object Level Authorization (BOLA): Attackers exploit endpoints that fail to verify user ownership of targeted object IDs.
Enforce multi-tenant scoping in every database query.
Never trust path parameters without asserting that the referenced record belongs to `current_user.tenant_id`.
- API4:2023 Unrestricted Resource Consumption: Lack of execution limits leads to Denial of Service (DoS).
Protect list endpoints with strict Pydantic range constraints (`Query(ge=1, le=100)`), configure aggressive HTTP request body size limits, and enforce reverse proxy request rate limiting.
- API3:2023 Broken Object Property Level Authorization: Excessive data exposure occurs when internal entities are serialized directly to API outputs, and mass assignment occurs when request bodies are bound directly onto entities.
Never return SQLAlchemy ORM models directly from endpoint handlers, and never apply request bodies to models wholesale; declare explicit Pydantic input and response schemas that list only permitted fields.

### Transaction Isolation and Idempotency

`POST` and `PATCH` are not idempotent: RFC 9110 Section 9.2.2 lists only `PUT`, `DELETE`, and the safe methods as idempotent, so a retried `POST` can execute a mutation twice.
The `Idempotency-Key` request header is defined by an IETF Internet-Draft, `draft-ietf-httpapi-idempotency-key-header-09` (updated 2026-11-21), not an RFC (as of 2026-11).
Under that draft a server documents which operations require the header and SHOULD reply `400 Bad Request` when a required key is missing.
The server must record the idempotency key, a fingerprint of the request, and the response in the same database transaction as the mutation.
If a duplicate request arrives with the same key, the server returns the stored response without re-executing the mutation.

## The principal's view

At the staff and principal engineering level, architectural reliability is determined by the boundaries placed around developer ergonomics.
FastAPI and SQLAlchemy provide exceptional developer velocity, but their permissive defaults create traps for teams operating at scale.

A distinguished engineer enforces three foundational engineering policies across an API organization:
1. Choose one execution model per service:
Allowing engineers to mix `def` and `async def` routes arbitrarily creates unpredictable performance profiles.
An async-only service needs async drivers and explicit `to_thread` offloading for legacy libraries, and its downside is that one forgotten blocking call freezes the whole worker, where a `def` route would only have used a thread; enforce it with a lint rule such as Ruff's `ASYNC2xx` checks and an event loop lag alarm.
2. Treat ORM entities as internal implementation details:
SQLAlchemy ORM models must never cross the service boundary.
Keep ORM models inside data repositories and map them to immutable DTOs or Pydantic schemas before the session closes.
This removes lazy loads after the session boundary, the common source of `MissingGreenlet`, and stops request handlers from holding ORM instances (and their sessions) alive.
3. Migrate to streaming primitives for data movement:
When endpoints must transfer large volumes of data (ETL exports, report generation, analytics feeds), relying on traditional JSON arrays over REST is an architectural antipattern.
Migrate data-heavy interfaces to chunked NDJSON, Parquet streams, or dedicated gRPC streaming channels.

When an API's workload consists primarily of CPU-bound serialization or massive concurrent WebSockets (>100,000 connections), Python's single-threaded event loop becomes an organizational bottleneck.
In these high-density tiers, distinguished engineers evaluate dedicated microservices implemented in Go or Rust, preserving Python for domain-rich business workflows.

## Interview questions

> [!question] L5: Why does calling `time.sleep(1)` inside an `async def` FastAPI endpoint degrade the performance of other endpoints, whereas calling it inside a `def` endpoint does not?
>
> > [!success]- Answer
> > An `async def` endpoint runs directly on the single OS thread executing the asyncio event loop, and `time.sleep` never suspends, so no other coroutine on that worker runs for the full second.
> > A `def` endpoint is offloaded by FastAPI to AnyIO's worker threadpool via `run_in_threadpool`, leaving the event loop thread free to continue processing other concurrent requests.
> > However, it holds one of the 40 default limiter tokens for that second, and those tokens are shared with sync dependencies and sync streaming generators, so enough concurrent calls still queue every sync path.
> >
> > Follow-up: How would you monitor event loop blocking in a live production service without adding significant CPU overhead?

> [!question] L6: What causes `sqlalchemy.exc.PendingRollbackError` during an automated retry loop, and how must the retry mechanism be structured to recover cleanly?
>
> > [!success]- Answer
> > When a flush fails inside a transaction (e.g. from an integrity violation or deadlock), SQLAlchemy rolls back the database transaction and moves the session's `SessionTransaction` to `DEACTIVE`.
> > If an automated retry catches the exception and runs another statement on the same session without `await session.rollback()`, the prerequisite-state check raises `PendingRollbackError` (code `7s2a`), quoting the original exception.
> > The retry block must call `await session.rollback()` on the transient error and rebuild its unit of work, or open a fresh `AsyncSession` per attempt.
> >
> > Follow-up: What is the risk of calling `session.rollback()` if earlier operations in that same session were intended to be committed together?

> [!question] L6: Explain the exact mechanism behind `sqlalchemy.exc.MissingGreenlet: greenlet_spawn has not been called; can't call await_() here`.
>
> > [!success]- Answer
> > In SQLAlchemy's async extension, the ORM core is synchronous and reaches the async driver only through `await_()`, which switches to the parent greenlet created by `greenlet_spawn`.
> > When an unloaded relationship is read without eager loading, the instrumented attribute triggers a lazy load, which calls `await_()`.
> > If that access happens outside a `greenlet_spawn` context (for example during Pydantic response serialization), `await_()` finds no greenlet marked `__sqlalchemy_greenlet_provider__`, cancels the awaitable, and raises `MissingGreenlet`, which the statement layer wraps in `StatementError`.
> >
> > Follow-up: Why is `selectinload` preferred over `joinedload` for one-to-many collections in high-throughput APIs?

> [!question] L7: Predict the output: What happens when an ASGI client abruptly disconnects during the execution of an endpoint whose database dependency is written as `session = AsyncSession(engine); yield session; await session.close()`?
>
> > [!success]- Answer
> > Under Uvicorn 0.54.0 the disconnect itself does not cancel the endpoint: the server marks the cycle disconnected, the endpoint usually runs to completion, FastAPI resumes the generator normally, and `close()` runs.
> > The leak happens on any path that raises instead: a timeout wrapper or shutdown cancelling the task, or an ordinary exception in the endpoint, is thrown into the generator at `yield`, so the lines after it never run.
> > The `AsyncSession` then keeps its connection checked out, and repeated failures exhaust `pool_size + max_overflow` and turn into 30-second `TimeoutError`s.
> >
> > Follow-up: How does FastAPI's dependency resolution use `asynccontextmanager` and its exit stacks to run generator cleanup, and why does `try ... finally` alone not survive a re-cancelling AnyIO cancel scope?

> [!question] L6: Debug this API: An invoice retrieval endpoint `/invoices/{id}` returns `200 OK` with invoice data when queried by any authenticated user, regardless of organization. What is the defect and what is the fix?
>
> > [!success]- Answer
> > This is a classic Broken Object-Level Authorization (BOLA / IDOR) vulnerability where the query filters solely by primary key `id` without scoping to the caller's organization.
> > The query must be modified to include the caller's organization predicate: `select(Invoice).where(Invoice.id == id, Invoice.org_id == current_user.org_id)`.
> > If no matching record is found, return `404 Not Found` rather than `403 Forbidden` (RFC 9110 Section 15.5.4 permits this) so callers cannot discover which invoice IDs exist.
> >
> > Follow-up: How would you implement this check globally across hundreds of endpoints without duplicating tenant filtering in every query?

> [!question] L6: Why can streaming 50,000 ORM objects with `await session.stream_scalars(select(Item))` still inflate worker memory, even though rows arrive incrementally?
>
> > [!success]- Answer
> > The identity map itself is weak-referencing, so clean instances are freed as soon as the application drops them; memory grows only when something keeps them alive.
> > The usual culprits are collecting the streamed objects into a list for serialization, modifying them (dirty instances are held strongly until flush or expunge), or holding references from eagerly loaded relationships and caches built during the loop.
> > Stream with `yield_per`, write and drop each partition, call `session.expunge_all()` per batch when objects were modified, or select Core columns (`select(Item.id, Item.name)`) so no ORM instances are built.
> >
> > Follow-up: What are the trade-offs of using `yield_per()` with PostgreSQL's server-side cursors in an asynchronous connection pool?

> [!question] L7: Under high concurrency, an account balance update endpoint occasionally allows balances to go negative despite an explicit `if account.balance >= amount:` check. Explain the concurrency anomaly and provide two distinct architectural solutions.
>
> > [!success]- Answer
> > Under PostgreSQL's default `READ COMMITTED` isolation, two concurrent requests can read the same initial balance before either commits, both pass the check, and both write a balance computed from the stale read (a lost update).
> > Solution 1: Use pessimistic locking by executing `select(Account).where(Account.id == id).with_for_update()`, which forces concurrent transactions to queue until the first transaction commits.
> > Solution 2: Use an atomic conditional SQL update: `update(Account).where(Account.id == id, Account.balance >= amount).values(balance=Account.balance - amount)` and verify that `result.rowcount > 0`; PostgreSQL re-evaluates the `WHERE` clause on the committed row version, so the second debit matches 0 rows.
> >
> > Follow-up: Under what conditions would optimistic concurrency control (`version_id` column) be superior to pessimistic row locking?

> [!question] L5: What happens when an endpoint returns a `StreamingResponse` wrapping a standard synchronous generator that calls `time.sleep()`?
>
> > [!success]- Answer
> > Starlette wraps a sync iterable in `iterate_in_threadpool`, so each `next()` runs on an AnyIO worker thread and `time.sleep()` blocks that thread, not the event loop.
> > The cost is one of the 40 default limiter tokens per active stream, so many slow sync streams can starve `def` endpoints and sync dependencies.
> > The event loop freezes when the same `time.sleep()` sits inside an `async def` generator, because that code runs on the loop thread; the fix there is `await asyncio.sleep()` or an async data source.
> >
> > Follow-up: How does backpressure propagate from the client's TCP receive window through Starlette's `StreamingResponse` to the database stream?

## Related

Prerequisites: [[Predict-the-Output-Asyncio-TaskGroups-Cancellation-and-SQLAlchemy-Sessions]]

Next: [[API-Design-Review-Drill-Critiquing-and-Fixing-a-Flawed-REST-OpenAPI-Spec]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/04-FastAPI]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/06-SQL-and-SQLAlchemy]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/17-Concurrency-in-Web-Services-and-Coding]], [[What-Happens-When-a-Client-Calls-Your-FastAPI-Endpoint-End-to-End]], [[Predict-the-Output-FastAPI-Dependencies-Yield-Scopes-and-Starlette-Middleware]], [[Predict-the-Output-Pydantic-v2-Coercion-Validators-and-Serialization-Edge-Cases]], [[The-Staff-Principal-and-Distinguished-API-Engineering-Bar]], [[System-Design-Drill-Ledger-and-Payment-Processing-API-with-Idempotency-and-Webhooks]], [[System-Design-Drill-Multi-Tenant-Global-Rate-Limiter-and-Quota-Gateway]]

- Lab: `labs/tests/f25_interview_drills_and_design_reviews/test_debug_this_api_production_incident_exercises_in_fastapi_and_sqlalchemy.py`

## Further reading

- RFC 9110: HTTP Semantics, Section 9.2.2 and Section 15: Authoritative standard defining method idempotency, status code contracts, and the `404` instead of `403` allowance.
- PEP 492: Coroutines with async and await syntax: Foundational specification governing Python asynchronous coroutine execution and event loop delegation.
- PEP 525: Asynchronous Generators: The async generator protocol that `StreamingResponse` consumes and that FastAPI wraps for yield dependencies.
- PEP 533: Deterministic cleanup for iterators (Deferred): Why abandoned generators do not run their cleanup promptly, and why `finally` plus explicit `aclose()` is still required.
- ASGI HTTP and WebSocket specification: `http.disconnect` semantics and the `spec_version` `2.4` change that makes `send()` raise after disconnect.
- SQLAlchemy 2.1 Documentation: Asynchronous I/O (asyncio): Maintainer reference for `AsyncSession`, `greenlet_spawn`, and the one-session-per-task rule.
- AnyIO Documentation: Running code in worker threads, and Cancellation and timeouts: Threadpool token management, `CapacityLimiter` behavior, and shielded cleanup.
- PostgreSQL Documentation, Transaction Isolation: The `READ COMMITTED` update re-check rule that makes conditional updates safe.
- OWASP API Security Top 10 (2023 Edition): Vulnerability definitions and mitigation strategies for BOLA, unrestricted resource consumption, and authorization defects.
