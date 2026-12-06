---
type: case-study
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://docs.sqlalchemy.org/en/21/core/pooling.html"
  - "https://docs.sqlalchemy.org/en/21/errors.html"
  - "https://docs.sqlalchemy.org/en/21/orm/session_transaction.html"
  - "https://docs.sqlalchemy.org/en/21/orm/extensions/asyncio.html"
  - "https://fastapi.tiangolo.com/tutorial/dependencies/dependencies-with-yield/"
  - "https://www.python-httpx.org/advanced/timeouts/"
  - "https://requests.readthedocs.io/en/latest/user/quickstart/"
  - "https://docs.python.org/3/library/asyncio-task.html"
  - "https://www.postgresql.org/docs/current/runtime-config-connection.html"
  - "https://www.postgresql.org/docs/current/runtime-config-client.html"
  - "https://www.pgbouncer.org/config.html"
  - "https://api-security.owasp.org/editions/2023/en/0xa4-unrestricted-resource-consumption"
  - "https://doi.org/10.1287/opre.9.3.383"
  - "https://api.crossref.org/works/10.1287/opre.9.3.383"
  - "https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_0_57/lib/sqlalchemy/pool/impl.py"
  - "https://blog.val.town/post-mortem-host-connection-pool"
  - "https://clerk.com/blog/2025-09-18-database-incident-postmortem"
---

# Case Study: Database Connection Pool Starvation Caused by Holding a Request-Scoped SQLAlchemy Session Open While Awaiting a Slow Third-Party API

> [!summary] Claim
> A SQLAlchemy `Session` checks out a pooled connection on its first statement and keeps it until `commit()`, `rollback()`, or `close()`, so any `await` on a slow third party between those points pins one of the pool's few connections for the full duration of the call, and by Little's law `L = lambda * W` the pool is exhausted at `lambda * W >= pool_size + max_overflow` (5 requests per second times a 2 second call is exactly a 10-connection pool), after which every unrelated endpoint that needs the database queues for `pool_timeout` and fails while the process, the event loop, the CPU, and `/healthz` stay green.

Part of [API Failure Case Studies](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: the ORM `Session` is lazy, so the connection is taken at the first `session.get()` or `execute()` (autobegin) and returned only when the transaction ends; an `await http.post(...)` in between is paid for in connections, not in CPU.
- Contract rule: never `await` anything that is not the database between the first statement and the transaction end; the shape is short transaction, outbound call with no connection held, short transaction (or call first, write after).
- Trap: the failure is a queue, not a crash; `QueuePool limit of size N overflow M reached, connection timed out` appears only after `pool_timeout` (default 30 s), the database is idle, the event loop is not blocked, and a liveness probe that does not touch the pool keeps passing.
- Portability: the lab is proven only on CPython 3.14.6 with SQLAlchemy 2.1.8 (the other interpreters and SQLAlchemy 2.0.57 are not run for this draft), and only PostgreSQL adds the server-side `idle in transaction` and PgBouncer effects described below.
- When not to use the split: when the outbound call must be atomic with the database write and you cannot tolerate the intermediate `charging` state or a retry-safe saga; then bound the call with a hard deadline and a bulkhead instead of widening the pool.

## Mental model

```mermaid
sequenceDiagram
    participant C as Client
    participant A as Handler (event loop)
    participant P as QueuePool (size 10)
    participant D as Database
    participant T as Third party (2 s)
    C->>A: POST /charge (held)
    A->>P: first statement: checkout
    P-->>A: connection 1 of 10
    A->>D: SELECT order
    A->>T: await post(...)<br/>connection still checked out
    Note over A,P: 5 requests per second x 2 s = 10 connections pinned
    C->>A: GET /orders/7 (fast, unrelated)
    A->>P: checkout
    Note over P: none free: wait pool_timeout (30 s default)
    T-->>A: 200 after 2 s
    A->>D: UPDATE, COMMIT
    A->>P: checkin (first release)
```

The held handler takes connection 1 at its first query and does not return it until `commit()`, so the 2 second `await` to the third party is 2 seconds of a connection doing nothing; at 5 such requests per second all 10 connections are pinned on average.
The fast endpoint is unrelated to the third party but needs the same pool, so its checkout parks on the pool's queue until a held request commits; the event loop is idle the whole time because the wait is an `await`, which is why CPU, memory, and `/healthz` look normal while latency and 503s climb.

## How it works

**The Session is lazy, the connection is not free.**
`AsyncSession` wraps a sync `Session`.
Constructing the session or injecting it with `Depends` acquires nothing.
The first statement reaches `Session._connection_for_bind`, which calls `Session._autobegin_t` when no transaction exists; that creates a `SessionTransaction`, and `SessionTransaction._connection_for_bind` then calls `bind.connect()` (sqlalchemy 2.1.8 sqlalchemy/orm/session.py, `SessionTransaction._connection_for_bind`), which is a pool checkout.
The connection stays attached to the transaction until `SessionTransaction.close`, which calls `connection.close()` for every connection whose `autoclose` flag is set, that is, every connection the session checked out from an `Engine` rather than one passed in as the bind (sqlalchemy 2.1.8 sqlalchemy/orm/session.py, `SessionTransaction.close`); `commit()` ends by calling that same `close()` (`SessionTransaction.commit`), and `Session.rollback()` and `Session.close()` reach it too.
The documentation says the same thing at the API level: the session tracks a "virtual" transaction and uses the engine "to start real connection-level transactions using the Connection object as needed" (docs.sqlalchemy.org/en/21/orm/session_transaction.html), and the `Session.close()` docstring says the session "will release all database connections and ORM objects" (sqlalchemy 2.1.8 sqlalchemy/orm/session.py, `Session.close`).

**What the checkout waits on.**
`QueuePool` defaults are `pool_size=5`, `max_overflow=10`, `timeout=30.0` (sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, `QueuePool.__init__`).
The pool keeps a counter `_overflow` that starts at `0 - pool_size`, so it is negative until `pool_size` connections exist and reaches `max_overflow` at full capacity.
`QueuePool._do_get` computes `wait = use_overflow and self._overflow >= self._max_overflow`: once the pool is at `pool_size + max_overflow` it blocks on `self._pool.get(wait, self._timeout)`, and when that raises `Empty` it raises `exc.TimeoutError` with `code="3o7r"` and the message built from the two concatenated literals `"QueuePool limit of size %d overflow %d reached, "` and `"connection timed out, timeout %0.2f"`, formatted with `(self.size(), self.overflow(), self._timeout)` (sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, `QueuePool._do_get`).
If `max_overflow` is `-1` the pool never waits and creates connections without bound, which moves the failure to the database server (docs.sqlalchemy.org/en/21/errors.html, error `3o7r`).
For `create_async_engine` the pool is `AsyncAdaptedQueuePool`, whose `_queue_class` is `AsyncAdaptedQueue` over `asyncio.Queue`; `get` tries `get_nowait` first and otherwise awaits the queue through `compat.wait_for(timeout, self._queue.get)` (sqlalchemy 2.1.8 sqlalchemy/util/queue.py, `AsyncAdaptedQueue.get`; sqlalchemy/util/compat.py, `wait_for`).
That wait is cooperative: the waiting task is suspended, the loop keeps serving every endpoint that does not need a connection, and this is exactly why the blocked-loop case in [[Case-Study-Blocking-Call-Inside-Async-Def-Freezing-the-Entire-Worker-Fleet]] and this one look different on a dashboard: there the loop lag spikes, here it does not.
On return, `_do_return_conn` puts the record back with `put(record, False)`, and the pool by default rolls back on return (`pool_reset_on_return='rollback'`, sqlalchemy 2.1.8 sqlalchemy/engine/create.py).

**Why PostgreSQL makes it worse than SQLite.**
The lab runs on SQLite, whose DBAPI does not open a transaction for a `SELECT` (in the default legacy transaction control, `sqlite3.Connection.in_transaction` is `False` after a `SELECT` and `True` after an `INSERT`, executed on CPython 3.14.6); the pooled connection is still checked out, which is the part that starves the pool.
On PostgreSQL through the asyncpg adapter, `AsyncAdapt_asyncpg_cursor._prepare_and_execute` calls `_start_transaction()` before the first statement when no transaction is open (sqlalchemy 2.1.8 sqlalchemy/dialects/postgresql/asyncpg.py), so during the `await` the server session is `idle in transaction`.
The PostgreSQL documentation states what that costs: `idle_in_transaction_session_timeout` exists "to ensure that idle sessions do not hold locks for an unreasonable amount of time", and "an open transaction prevents vacuuming away recently-dead tuples that may be visible only to this transaction", contributing to table bloat; its default is `0`: "A value of zero (the default) disables the timeout" (postgresql.org/docs/current/runtime-config-client.html, PostgreSQL 19 documentation, as of 2026-11).
A write before the call (the `UPDATE ... SET status = 'charging'` in the split variant, or `SELECT ... FOR UPDATE`) additionally holds row locks across the call, which is the same convoy shape as [[Case-Study-Database-Migration-ACCESS-EXCLUSIVE-Lock-Convoy-Taking-Down-an-API]] at row granularity.
PgBouncer in `pool_mode = transaction` releases the server connection "after transaction finishes", so a request that holds a transaction open also holds a PgBouncer server connection, and the multiplexing that justified the pooler is lost (pgbouncer.org/config.html, `pool_mode`).
See [[Sizing-Connection-Pools-Across-Workers-Pods-and-PgBouncer-Transaction-Mode]] for the fleet arithmetic.

**When the connection is released relative to the response.**
FastAPI runs the dependencies' exit code in an `AsyncExitStack` that `request_response` keeps open until after `await response(scope, receive, send)` (fastapi 0.162.0 fastapi/routing.py, `request_response`), and `solve_dependencies` assigns a `yield` dependency to that request stack unless it was declared `Depends(..., scope="function")`, in which case it uses `function_astack`, which is closed after the endpoint returns and before the response is sent (fastapi 0.162.0 fastapi/dependencies/utils.py, `solve_dependencies`; fastapi.tiangolo.com "Early exit and scope").
So a session dependency that already holds a connection keeps it through serialization and, for a `StreamingResponse`, through the whole stream.
A request that never ran a statement owns no connection, so a session dependency by itself is harmless; the damage is done by the first query.

**The outbound call's own clocks.**
`httpx` enforces `connect`, `read`, `write`, and `pool` timeouts, and its documentation says the default is to raise a `TimeoutException` after 5 seconds of network inactivity (python-httpx.org/advanced/timeouts/; `DEFAULT_TIMEOUT_CONFIG = Timeout(timeout=5.0)` in httpx 0.28.1 httpx/_config.py).
These are per-operation inactivity timers, not a total budget: a peer that sends one byte every 4 seconds never trips a 5 second `read` timeout.
`requests` is worse: "If no timeout is specified explicitly, requests do not time out", and "Failure to do so can cause your program to hang indefinitely" (requests.readthedocs.io, Timeouts), so a held connection plus a missing timeout has an unbounded hold time.
The only total bound is a deadline around the whole call, `asyncio.timeout(deadline)`, which cancels the current task and raises `TimeoutError` outside the context manager (docs.python.org/3/library/asyncio-task.html, `asyncio.timeout`); the lab uses it in `call_third_party`.
Timeout design in depth is in [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]].

**The arithmetic.**
In steady state the mean number of checked-out connections is `L = lambda * W`, where `lambda` is the arrival rate of connection-holding requests and `W` the time each holds one (Little's law: J. D. C. Little, "A Proof for the Queuing Formula: L = lambda W", Operations Research 9(3):383-387, June 1961, doi:10.1287/opre.9.3.383; bibliographic record confirmed through Crossref, the paper body is paywalled and was not read).
Held, `W` is the outbound latency plus database time; split, `W` is database time only.
At `lambda = 5` and `W = 2.0 s` the load is `10.0`, equal to `pool_size=10` with `max_overflow=0`, so there is no headroom for a single fast request; at `W = 2.010 s` the utilisation exceeds 1 and the queue grows without bound until `pool_timeout` starts failing requests.
The knife edge matters because third-party latency is a distribution: a 2 second mean with a 6 second tail is enough to cross it.
[[Adaptive-Concurrency-Limits-Littles-Law-Vegas-and-Gradient2]] covers the limit-setting side of the same law.

**Fix patterns, in order of preference.**
1. Do not hold: transaction 1 (`async with session.begin()`) reads what the call needs, copies it into plain values, and commits, which returns the connection; the call runs with `pool.checkedout() == 0`; transaction 2 writes the result.
2. Call first, write after, when the call does not need a prior database read: the lazy session has no connection until the write.
3. Make the intermediate state explicit: `charging`, then `charged` or `charge_failed`, with an idempotency key on the call so a crash between the two transactions is recoverable; for a durable hand-off use [[Transactional-Outbox-Pattern-Solving-Dual-Writes-Between-DB-and-Events]].
4. Bound what remains: a total deadline on the call, a per-dependency concurrency limit ([[Bulkhead-Isolation-and-Per-Dependency-Resource-Partitioning]]), a circuit breaker ([[Circuit-Breakers-State-Machines-Half-Open-Probing-and-When-Not-to-Use-Them]]), and fast failure with `503` and `Retry-After` when the pool is exhausted instead of 30 seconds of queueing ([[Load-Shedding-Priority-Traffic-Classes-and-LIFO-Queue-Management]]).
5. Do not "fix" it with `max_overflow=-1` or a bigger pool alone: the SQLAlchemy documentation calls the pool "a safety valve for connection use", and says it is "vastly preferable to repair the issue using up too many connections" than to allow unlimited overflow; the lab shows a bigger pool only moves the cliff (`test_raising_max_overflow_only_moves_the_cliff`).

## Numbers and limits

| Quantity | Value | Source or measurement |
| --- | --- | --- |
| `QueuePool` `pool_size`, `max_overflow`, `timeout` defaults | 5, 10, 30.0 s | sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, `QueuePool.__init__` (as of 2026-11) |
| Connections one process can hold | `pool_size + max_overflow` (15 by default) | docs.sqlalchemy.org/en/21/errors.html, error `3o7r` |
| Error text when the pool is full | `QueuePool limit of size S overflow O reached, connection timed out, timeout T`, code `3o7r` | sqlalchemy 2.1.8 `QueuePool._do_get`; asserted by the lab with `S=2, O=2, T=0.10` |
| `max_overflow=-1` | never waits, unbounded connections | docs.sqlalchemy.org/en/21/errors.html |
| PostgreSQL `max_connections` default | "typically 100" | postgresql.org/docs/current/runtime-config-connection.html, PostgreSQL 19 (as of 2026-11) |
| PostgreSQL `superuser_reserved_connections` default | 3 ("three connections") | same page |
| `idle_in_transaction_session_timeout` default | 0 (disabled) | postgresql.org/docs/current/runtime-config-client.html, PostgreSQL 19 (as of 2026-11) |
| `httpx` default timeout | 5.0 s per operation, not total | httpx 0.28.1 httpx/_config.py, `DEFAULT_TIMEOUT_CONFIG` |
| `requests` default timeout | none | requests.readthedocs.io Timeouts |
| Fleet worst case, 16 processes with default pools | 16 x 15 = 240 connections, above the PostgreSQL default 100 | `fleet_connections` in the lab, asserted by `test_every_worker_process_has_its_own_pool_so_the_fleet_multiplies_the_limit` |
| Load of 5 requests per second held 2.0 s | 10.0 connections | `little_load(5, 2.0)`, asserted by test |
| Model, 5 slow req/s (2.010 s held) + 50 fast req/s, capacity 10, 60 s | peak 10, fast wait p50 960 ms, p99 1860 ms, 0 timeouts | `simulate_pool`; a queueing model, not a SQLAlchemy measurement |
| Same model, split transactions | peak 2, fast wait p50 0 ms, p99 0 ms | same |
| Model at 10 slow req/s held | 1420 requests exceed the 30 s timeout (153 slow, 1267 fast) | same; split: 0 timeouts, peak 2 |

The model rows were produced by `simulate_pool` on CPython 3.14.6, macOS 27.3 arm64, and are deterministic (integer milliseconds, no clock).
They show a trend, not production latency: the 960 ms and 1860 ms waits are still growing at the end of the 60 second window because utilisation is above 1.

## Portability

| Dimension | Result | Evidence |
| --- | --- | --- |
| CPython 3.14.6 (workspace interpreter) | 13 of 13 lab tests pass | re-run by the independent verifier, `uv run --frozen pytest`, macOS 27.3 arm64 (`uname -r` = `27.3.0`), 2026-11 |
| CPython 3.12.16, 3.13.18, 3.15.2, 3.15.2t | not run for this draft | the brief paused matrix runs; `uv run --python <v>` was not invoked; a reviewer must run them |
| Pool wait implementation | `compat.wait_for` branches on interpreter version: `asyncio.wait_for` on 3.12 and newer, `asyncio.timeout` before | sqlalchemy 2.1.8 sqlalchemy/util/compat.py; the comment cites cpython gh-86296 fixed in 3.12 (read, not executed here) |
| SQLAlchemy 2.1.8 vs 2.0.57 | lab ran only against 2.1.8; 2.0.57 has the same `QueuePool.__init__` defaults (`5`, `10`, `30.0`) and the same `3o7r` message and code in `QueuePool._do_get` | sqlalchemy 2.0.57 lib/sqlalchemy/pool/impl.py at tag `rel_2_0_57` on GitHub (read, not executed) |
| SQLite file DB | `AsyncAdaptedQueuePool` is selected for file databases | sqlalchemy 2.1.8 sqlalchemy/dialects/sqlite/aiosqlite.py, `get_pool_class`; in-memory URLs get `StaticPool` instead and would hide the effect |
| PostgreSQL (asyncpg) | transaction begins at first statement, so `idle in transaction` during the call | read in sqlalchemy 2.1.8 asyncpg.py; not executed here (no server) |
| psycopg 3 | in non-autocommit mode the driver sends `BEGIN` before the first query when the server status is idle, so the session is `idle in transaction` during the call, as with asyncpg | psycopg 3.3.8 psycopg/_connection_base.py, `BaseConnection._start_query` (read, not executed here; no server) |
| Uvicorn, Hypercorn, Granian | not run; the failure is in the application and pool, not the server | the lab drives the ASGI app in process |
| HTTP/1.1, HTTP/2, HTTP/3 | not applicable to the pinning mechanism; the third-party call is a mock transport | `httpx.MockTransport` |
| Debian Trixie, Alpine musl | not run | brief paused container legs |

## Worked example

Implementation: [implementation](../labs/src/api_labs/f24_api_failure_case_studies/connection_pool_exhaustion.py).
Test: [test](../labs/tests/f24_api_failure_case_studies/test_case_study_connection_pool_exhaustion_from_holding_db_sessions_across_slow_outbound_http_calls.py).

The fake third party is an `httpx.MockTransport` handler parked on an `asyncio.Event`, so the test decides when the "2 second" call returns and no wall clock is involved; the pool is a real `AsyncAdaptedQueuePool` over a SQLite file.
The two handlers differ by where the transaction boundary sits (simplified excerpt of `create_app`):

```python
@app.post("/orders/{order_id}/charge/held")
async def charge_held(order_id: int, session: Annotated[AsyncSession, Depends(get_session)]):
    order = await load(session, order_id)  # autobegin: the connection is checked out here
    snapshot = OrderSnapshot(order.id, order.amount_cents)
    charge_id = await call_third_party(upstream, snapshot, deadline_s)  # ... and kept
    order.status, order.charge_id = "charged", charge_id
    await session.commit()  # first release of the connection
    return {"charge_id": charge_id}

@app.post("/orders/{order_id}/charge/split")
async def charge_split(order_id: int, session: Annotated[AsyncSession, Depends(get_session)]):
    async with session.begin():  # transaction 1: short
        order = await load(session, order_id)
        order.status = "charging"
        snapshot = OrderSnapshot(order.id, order.amount_cents)
    # `begin()` committed and the connection went back to the pool before this line.
    try:
        charge_id = await call_third_party(upstream, snapshot, deadline_s)
    except OutboundFailed:
        async with session.begin():  # transaction 2 (failure branch)
            (await load(session, order_id)).status = "charge_failed"
        raise
    async with session.begin():  # transaction 2: short
        order = await load(session, order_id)
        order.status, order.charge_id = "charged", charge_id
    return {"charge_id": charge_id}
```

`OrderSnapshot` is a frozen dataclass of plain values: the session uses the default `expire_on_commit=True`, so touching an ORM attribute after the commit would try to reload it, which fails under asyncio (see [[Async-SQLAlchemy-Under-the-Hood-Greenlet-Bridge-and-MissingGreenlet]]).
The pool-exhaustion response is a registered handler for `sqlalchemy.exc.TimeoutError` that returns `503` with `Retry-After: 1` and a body that does not echo pool sizes.

The queueing model is the same shape, used where waiting 2 real seconds per request is not an option (simplified excerpt):

```python
free_at = [0] * capacity  # min-heap of the time each connection becomes free
...
free = free_at[0]
start = max(now, free)
wait = start - now
if wait > pool_timeout_ms:
    timed_out[cls.name] += 1
    continue
heapq.heapreplace(free_at, start + span)
```

Captured on CPython 3.14.6, macOS 27.3 arm64, SQLAlchemy 2.1.8, FastAPI 0.162.0, httpx 0.28.1, SQLite 3.53.1, aiosqlite 0.22.1.
Command, from `labs/`: `uv run --frozen pytest tests/f24_api_failure_case_studies/test_case_study_connection_pool_exhaustion_from_holding_db_sessions_across_slow_outbound_http_calls.py -v` (path prefix `tests/f24_api_failure_case_studies/test_case_study_connection_pool_exhaustion_from_holding_db_sessions_across_slow_outbound_http_calls.py::` elided from each line):

```text
collected 13 items

::test_five_requests_per_second_for_two_seconds_needs_exactly_ten_connections PASSED [  7%]
::test_every_worker_process_has_its_own_pool_so_the_fleet_multiplies_the_limit PASSED [ 15%]
::test_model_held_session_pins_all_ten_connections_and_delays_the_fast_endpoint PASSED [ 23%]
::test_model_split_transactions_keep_the_same_traffic_at_two_connections PASSED [ 30%]
::test_model_double_the_rate_makes_held_sessions_time_out_but_not_split_ones PASSED [ 38%]
::test_held_requests_keep_one_connection_each_for_the_whole_outbound_call PASSED [ 46%]
::test_unrelated_endpoint_waits_pool_timeout_then_gets_503_while_healthz_stays_green PASSED [ 53%]
::test_split_transactions_hold_no_connection_during_the_outbound_call PASSED [ 61%]
::test_failed_upstream_rolls_back_a_held_order_but_records_failure_when_split PASSED [ 69%]
::test_session_without_a_statement_owns_no_connection_during_the_call PASSED [ 76%]
::test_outbound_deadline_bounds_how_long_a_held_connection_can_be_pinned PASSED [ 84%]
::test_default_dependency_scope_pins_the_connection_until_the_stream_ends PASSED [ 92%]
::test_raising_max_overflow_only_moves_the_cliff PASSED [100%]

============================== 13 passed in 2.55s ==============================
```

What the tests pin down, and what each would catch if the mechanism were absent:

- `held` with three parked requests and a pool of 3: `checked_out_when_called == [1, 2, 3]` and `probe.checked_out == 3`; if the handler committed before the call the samples would be `[0, 0, 0]`.
- Starvation: `GET /orders/10` waits at least 0.15 s (it queued for `pool_timeout=0.2`), returns `503` with `Retry-After: 1`, while `GET /healthz` returns `200`; after the gate opens the same `GET` returns `200`.
- `split` with nine parked requests on a pool of 3: nine calls in flight, `checked_out_when_called == [0] * 9`, a fast read succeeds, and the visible side effect is the `charging` state.
  When the gate opens, the nine finishing transactions queue for three connections, so only the tests about the timeout itself set a short `pool_timeout` (0.2 s or 0.1 s); the others use 30 s, because each finishing transaction commits, a SQLite commit on Linux is a real `fsync`, and on a loaded Linux host (about 0.5 s per commit in the Ubuntu 24.04 replica) some of the nine waited longer than 0.2 s and failed with `503`.
- Failure semantics differ: after an upstream `502`, the held order is back to `new` (rolled back) and the split order is `charge_failed`.
- A session that has run no statement owns no connection: `probe.checkouts == 0` during six parked calls.
- A deadline of 0.05 s turns an unanswered call into `504` and the connection returns (`checked_out == 0`, `in_flight == 0`).
- Default dependency scope keeps the connection for the life of a streamed response (`checked_out == 1`), `scope="function"` does not (`0`).

## Pitfalls

> [!warning] The session is a connection in disguise
> Trigger: a handler runs one query "just to validate" and then calls a payment, email, or LLM API before `commit()`.
> Symptom: `QueuePool limit of size N overflow M reached` (`3o7r`) on endpoints that never call the third party; DB CPU near zero; `pg_stat_activity` shows many `idle in transaction`.
> Fix: end the transaction before the call (`session.commit()` or `async with session.begin()` scoped to the DB work), copy the values you need into plain data first.
> The SQLAlchemy documentation names this directly: "A database transaction is a very expensive resource, and should never be left idle waiting for some event to occur" (docs.sqlalchemy.org/en/21/errors.html, error `3o7r`).

> [!warning] Raising the pool, or `max_overflow=-1`, converts a queue into a database outage
> Trigger: the first on-call response to `3o7r` is to raise `pool_size`.
> Symptom: the queue moves to PostgreSQL: with 16 processes at the default 15 connections each the fleet can open 240 connections against a documented default `max_connections` of "typically 100", and the new failure is on every client, including migrations and admin tools.
> Fix: size pools from `lambda * W` of the database-holding phase only, and cap total connections per [[Sizing-Connection-Pools-Across-Workers-Pods-and-PgBouncer-Transaction-Mode]].

> [!warning] The default timeouts are not a total budget
> Trigger: relying on `httpx` `Timeout(5.0)`, or using `requests` with no `timeout`.
> Symptom: a slow-drip peer keeps a held connection for minutes; with `requests` and no timeout the hold is unbounded (requests docs: "If no timeout is specified explicitly, requests do not time out").
> Fix: wrap the call in `asyncio.timeout(deadline)` sized from the caller's own deadline, and keep the deadline below the caller's own deadline so abandoned work does not occupy connections.

> [!warning] A 30 second `pool_timeout` is a latency bomb
> Trigger: the default `timeout=30.0` behind a gateway whose own timeout is shorter.
> Symptom: clients and proxies have already given up, retry, and the retries queue behind the originals (see [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]]); the pool does useful work for requests nobody is waiting for.
> Fix: set `pool_timeout` to a small fraction of the client deadline, map `sqlalchemy.exc.TimeoutError` to `503` with `Retry-After`, and alert on pool wait, not only on error rate.

> [!warning] Streaming responses and the default dependency scope
> Trigger: an endpoint that reads from the database, returns a `StreamingResponse`, and uses a `yield` dependency with the default scope.
> Symptom: the connection is pinned for the whole stream, so slow clients consume the pool; reproduced by `test_default_dependency_scope_pins_the_connection_until_the_stream_ends`.
> Fix: materialize what the stream needs, then use `Depends(..., scope="function")` or end the transaction explicitly before returning the response.

> [!warning] A green liveness probe proves nothing here
> Trigger: `/healthz` returns a constant, so it never touches the pool.
> Symptom: the orchestrator keeps routing traffic to a worker whose every database endpoint returns `503`; contrast the blocked-loop case where the probe itself times out.
> Fix: separate liveness from readiness, make readiness check pool headroom (checked-out over capacity) without taking a connection, and never restart on pool exhaustion alone, because the restart drops the in-flight work and the backlog arrives at the new process.

This note cites no public incident in which a session was held across a slow outbound call: the public postmortems read for it describe neighbouring pool failures, and the scenario above is a reconstruction from the documented SQLAlchemy, FastAPI, and PostgreSQL behavior and the lab.
Val Town's postmortem of 2024-12-31 reports a server that "entirely exhausted its database connection pool" because "this pattern of requests caused a few database queries to deadlock", "our database connection pool lacked query timeouts and these locked connections permanently occupied slots in our connection pool", and "the lack of timeouts caused the server to reach capacity without exhibiting backpressure" (blog.val.town/post-mortem-host-connection-pool): the same pinned-slot, no-backpressure shape, with a deadlock rather than an outbound call as the thing that holds the connection.
Clerk's postmortem of 2025-09-14 to 2025-09-18 attributes request failures and latency spikes to synchronized connection recycling that was "eventually exhausting the pool of active connections", fixed by adding jitter (clerk.com/blog/2025-09-18-database-incident-postmortem): a pool exhaustion with a different trigger, listed to show that a green database does not mean a healthy pool.

## Security and robustness

- Availability is the security property at stake (OWASP API Security Top 10 2023, "API4:2023 Unrestricted Resource Consumption", whose list of limits that must not be "missing or set inappropriately" includes "Execution timeouts" and "Third-party service providers' spending limit"; api-security.owasp.org/editions/2023/en/0xa4-unrestricted-resource-consumption): an attacker who can make a held endpoint slow, or who triggers many of them, pins the pool and takes unrelated endpoints down with no volume of bytes that a WAF would flag.
- Amplification by the third party: if the upstream is attacker-influenced (a user-supplied callback, a slow-loris peer), the hold time `W` is attacker-controlled; the SSRF side of that is [[Case-Study-Webhook-Self-DDoS-and-Cloud-Metadata-SSRF-Exploit]].
- Bound `W` from both sides: a total deadline on the call, a per-dependency concurrency cap so the third party cannot consume more than its share of workers, and a database-side backstop, `idle_in_transaction_session_timeout`, which terminates sessions idle within a transaction and defaults to disabled.
  Caveat: killing the session mid-request makes the next statement fail with a connection error, so the application must handle it as a normal failure and the pool's `pre_ping` or invalidation must discard the dead connection.
- Do not leak internals in the `503` body: the exception text contains pool sizes and a documentation URL; the lab returns a fixed `database busy`.
- Idempotency: splitting the transaction creates a crash window between transaction 1 and transaction 2 where the third party may have charged but the row says `charging`; send an idempotency key derived from the order, and reconcile `charging` rows older than the deadline (see [[Case-Study-Double-Spend-Race-Condition-from-Non-Atomic-Idempotency-and-Read-Committed]]).
- Row locks: any write before the call holds its row locks across the call; take locks as late as possible and keep them out of the call window.

## The principal's view

The decision is where the transaction boundary lives, and the rule that scales is organizational, not technical: no network call to a system you do not own may run inside a database transaction, and the code review checklist and a lint-level convention ("`await` on an HTTP client between `begin` and `commit`") enforce it.
The cost is real: splitting turns one atomic unit into a small state machine (`new`, `charging`, `charged`, `charge_failed`), adds a reconciler for the crash window, and makes the intermediate state visible to readers (the lab's `charging`); teams that want atomicity pay with a bulkheaded, deadline-bounded call and a pool sized for it, which is a capacity bill rather than a design fix.
Choose a different paradigm when the third party is on the critical path of many requests: an asynchronous workflow (outbox plus a worker, [[Transactional-Outbox-Pattern-Solving-Dual-Writes-Between-DB-and-Events]]) returns `202 Accepted` quickly and moves the slow call off the request path, at the cost of eventual consistency and a status endpoint.
Operationally, treat pool wait time, checked-out ratio, and `idle in transaction` count as first-class SLIs with the same priority as error rate; the early signal is checked-out ratio near 1 with low database CPU.
Do not buy capacity with pool size before you have removed the hold: the database connection is the scarcest shared resource in the architecture, and every process multiplies it.

## Interview questions

> [!question] L5: Why does `/orders/7`, which never calls the slow API, start failing?
>
> A FastAPI endpoint runs one `select` and then awaits a 2 second HTTP call before committing.
>
> > [!success]- Answer
> > The `select` made the `Session` autobegin, which checked out a pooled connection that stays attached until `commit()`, `rollback()`, or `close()`.
> > Each in-flight call to the slow API therefore pins one connection.
> > When `pool_size + max_overflow` connections are pinned, `/orders/7` queues for a connection until `pool_timeout` and then raises `QueuePool limit ... reached, connection timed out` (code `3o7r`).
> > The database and the event loop are idle, so CPU graphs look normal.
> >
> > Follow-up: What would you check first on PostgreSQL to confirm it?

> [!question] L5: Does constructing an `AsyncSession` or injecting it with `Depends` take a connection from the pool?
>
> > [!success]- Answer
> > No.
> > The session is lazy: the first statement autobegins a `SessionTransaction`, and its `_connection_for_bind` calls `engine.connect()`, which is the checkout.
> > A handler that calls the third party before running any statement holds zero connections during the call, as `test_session_without_a_statement_owns_no_connection_during_the_call` shows.
> >
> > Follow-up: Which statements, if any, would not trigger a checkout?

> [!question] L6: Predict the output: what are `pool.checkedout()` and the third request's result?
>
> Pool is `pool_size=2, max_overflow=0, pool_timeout=0.2`.
> Two concurrent requests run `await session.get(Order, i)`, then `await http.post(...)` (parked), then `await session.commit()`.
> A third request does `GET /orders/9` while both are parked.
>
> > [!success]- Answer
> > Both held requests own a connection, so `checkedout()` is `2`.
> > The third request waits `0.2` s and fails with `sqlalchemy.exc.TimeoutError` (`QueuePool limit of size 2 overflow 0 reached, connection timed out, timeout 0.20`).
> > In the lab's `503` handler that is `503` with `Retry-After: 1`, after at least about `0.2` s.
> > Once the parked calls return and commit, the connections are checked in and later requests succeed again.
> >
> > Follow-up: How does the answer change with `max_overflow=2`?

> [!question] L6: Debug this API: what is wrong and what do you change?
>
> Latency on every database endpoint is 30 seconds at p99 and error logs show `QueuePool limit of size 5 overflow 10 reached`.
> DB CPU is 3%, `/healthz` is green, and `pg_stat_activity` shows 15 sessions `idle in transaction` per pod.
>
> > [!success]- Answer
> > Fifteen is `pool_size + max_overflow`, so every connection in the pool is checked out, and `idle in transaction` means the application is not sending statements: something is awaited between a statement and the commit, most likely a call to a slow dependency.
> > Find it with a trace or by logging `pool.checkedout()` at each outbound call; the fix is to end the transaction before the call (split, or call first), not to raise the pool.
> > Add a total deadline on the call, set `pool_timeout` well below the client timeout, map pool exhaustion to `503` with `Retry-After`, and set `idle_in_transaction_session_timeout` as a backstop.
> >
> > Follow-up: Why would restarting the pods make it worse?

> [!question] L6: Why is `/healthz` green during this outage, and what should readiness check instead?
>
> > [!success]- Answer
> > The handler does not touch the pool and the event loop is not blocked, because the pool wait is an `await` on an `asyncio.Queue`.
> > Readiness should report pool headroom (checked-out over capacity, and recent pool wait) without taking a connection, so the load balancer sheds traffic while the pod drains.
> > Liveness should stay shallow: restarting a pod because the pool is full discards in-flight work.
> >
> > Follow-up: How is this different from the blocked event loop case?

> [!question] L6: Is it a bug that the split design shows `charging` to other readers during the call?
>
> > [!success]- Answer
> > It is the price of not holding the transaction: there are now two commits and a visible intermediate state, which the lab asserts on purpose.
> > Model it as a state machine with `charging`, `charged`, and `charge_failed`, send an idempotency key to the third party, and reconcile rows stuck in `charging` past the deadline.
> > If readers must never see it, the alternative is an asynchronous workflow, not a long transaction.
> >
> > Follow-up: What happens if the process dies between the call returning and transaction 2 committing?

> [!question] L7+: Why does a pool of 10 that works in staging fail in production at 5 requests per second held 2 seconds, and how do you size correctly?
>
> > [!success]- Answer
> > Utilisation is `10.0 / 10 = 1.0` before database time and variance: any extra latency (the lab's 2.010 s gives a load of 10.05, utilisation 1.005) puts utilisation above 1, so waits grow without bound until `pool_timeout`, and a tail spike in upstream latency does the same.
> > Staging has a fast mock and lower rate.
> > Size from the database-holding phase only (`lambda * W_db`), keep utilisation well below 1 on the pool, and make the slow phase not consume connections at all.
> > Also multiply by processes: each has its own pool, so 16 processes at the default 15 can ask PostgreSQL for 240 connections.
> >
> > Follow-up: What would you measure to set `W_db` and its tail?

> [!question] L7+: Evaluate the proposal of `pool_size=100`, `max_overflow=-1`, and PgBouncer in transaction mode so held sessions do not matter.
>
> > [!success]- Answer
> > It does not help.
> > PgBouncer releases the server connection when the transaction finishes, but a held session has an open transaction, so each request also pins a PgBouncer server connection for the call; the multiplexing is lost exactly on the slow path.
> > `max_overflow=-1` removes the pool as the safety valve and moves the failure to the database, where it affects every client.
> > Open transactions also block vacuum from removing recently-dead tuples, so bloat accrues during every slow call.
> > The correct answer is to remove the hold, then size the pool from the short phase.
> >
> > Follow-up: When is transaction pooling still incompatible with the fixed design?

> [!question] L7+: Design the guardrail that stops a future engineer from reintroducing this.
>
> > [!success]- Answer
> > Layer it.
> > A lint or code-review rule against awaiting an HTTP client between a session's first statement and its end; a SQLAlchemy event listener on `checkout` and `checkin` that records hold time and logs or traces holds longer than a threshold, with a metric for checked-out ratio; a test like the lab's that parks the third party and asserts `checked_out == 0` during the call; and `idle_in_transaction_session_timeout` as a database-side backstop.
> > Per-dependency bulkheads and deadlines contain what the rule misses.
> >
> > Follow-up: What false positives does the hold-time alert produce, and how do you tune it?

## Related

- Lab: `labs/tests/f24_api_failure_case_studies/test_case_study_connection_pool_exhaustion_from_holding_db_sessions_across_slow_outbound_http_calls.py`

Prerequisites: [[Case-Study-Blocking-Call-Inside-Async-Def-Freezing-the-Entire-Worker-Fleet]]

Next: [[Case-Study-JWT-Key-Confusion-and-Unverified-Header-KID-SSRF-Breaches]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/04-FastAPI]], [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/06-SQL-and-SQLAlchemy]], [[Connection-Pooling-Internals-QueuePool-AsyncAdaptedQueuePool-and-Pre-Ping]], [[Request-Scoped-Transaction-Patterns-Commit-As-You-Go-vs-Unit-of-Work]], [[Sizing-Connection-Pools-Across-Workers-Pods-and-PgBouncer-Transaction-Mode]], [[Session-Internals-Identity-Map-Unit-of-Work-Flush-and-Expire-On-Commit]], [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]], [[Bulkhead-Isolation-and-Per-Dependency-Resource-Partitioning]], [[Adaptive-Concurrency-Limits-Littles-Law-Vegas-and-Gradient2]], [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]]

## Further reading

- SQLAlchemy, "QueuePool limit of size <x> overflow <y> reached, connection timed out" (https://docs.sqlalchemy.org/en/21/errors.html): the maintainers' own explanation of why long-held transactions exhaust the pool, and why unlimited overflow is not a fix.
- SQLAlchemy, Connection Pooling (https://docs.sqlalchemy.org/en/21/core/pooling.html): `pool_size`, `max_overflow`, `pool_timeout`, and reset-on-return.
- SQLAlchemy, Session Transactions (https://docs.sqlalchemy.org/en/21/orm/session_transaction.html): autobegin, `Session.begin()`, and when connections are released.
- SQLAlchemy, asyncio extension (https://docs.sqlalchemy.org/en/21/orm/extensions/asyncio.html): `AsyncSession` semantics and `expire_on_commit` under asyncio.
- FastAPI, Dependencies with yield (https://fastapi.tiangolo.com/tutorial/dependencies/dependencies-with-yield/): exit-code timing and `scope="function"`.
- HTTPX, Timeouts (https://www.python-httpx.org/advanced/timeouts/): the four per-operation timeouts and the 5 second default.
- Requests, Timeouts (https://requests.readthedocs.io/en/latest/user/quickstart/): why a missing timeout means an unbounded hold.
- Python, `asyncio.timeout` (https://docs.python.org/3/library/asyncio-task.html): the total-deadline primitive.
- PostgreSQL, Connection Settings and Client Connection Defaults (https://www.postgresql.org/docs/current/runtime-config-connection.html, https://www.postgresql.org/docs/current/runtime-config-client.html): `max_connections`, reserved slots, `idle_in_transaction_session_timeout`.
- PgBouncer configuration (https://www.pgbouncer.org/config.html): `pool_mode` semantics for session, transaction, and statement pooling.
- J. D. C. Little, "A Proof for the Queuing Formula: L = lambda W", Operations Research 9(3):383-387, 1961 (https://doi.org/10.1287/opre.9.3.383): the law behind the sizing arithmetic.
- OWASP API Security Top 10 2023, API4:2023 Unrestricted Resource Consumption (https://api-security.owasp.org/editions/2023/en/0xa4-unrestricted-resource-consumption): the risk class that a pool-pinning slow dependency falls under.
- Val Town, "Post-mortem: Exhausted Host Connection Pool", 2024-12-31 (https://blog.val.town/post-mortem-host-connection-pool): a real pool exhaustion where pinned connections and missing timeouts gave no backpressure.
- Clerk, "Database incident postmortem", September 2025 (https://clerk.com/blog/2025-09-18-database-incident-postmortem): a real pool exhaustion with a different trigger, showing why pool health needs its own signal.
