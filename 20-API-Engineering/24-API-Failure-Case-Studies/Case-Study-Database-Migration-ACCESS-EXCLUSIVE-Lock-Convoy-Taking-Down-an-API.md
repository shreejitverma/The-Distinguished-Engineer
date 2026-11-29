---
type: case-study
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.postgresql.org/docs/current/explicit-locking.html"
  - "https://www.postgresql.org/docs/current/sql-altertable.html"
  - "https://www.postgresql.org/docs/current/runtime-config-client.html"
  - "https://www.postgresql.org/docs/release/11.0/"
  - "https://www.postgresql.org/docs/release/9.5.0/"
  - "https://raw.githubusercontent.com/postgres/postgres/REL_18_0/src/backend/storage/lmgr/lock.c"
  - "https://raw.githubusercontent.com/postgres/postgres/REL_18_0/src/backend/storage/lmgr/proc.c"
  - "https://raw.githubusercontent.com/postgres/postgres/REL_18_0/src/include/storage/lockdefs.h"
  - "https://raw.githubusercontent.com/postgres/postgres/REL_18_0/src/backend/utils/errcodes.txt"
  - "https://gocardless.com/blog/zero-downtime-postgres-migrations-the-hard-parts/"
  - "https://docs.gitlab.com/development/migration_style_guide/"
  - "https://raw.githubusercontent.com/ankane/strong_migrations/master/README.md"
  - "https://squawkhq.com/docs/rules"
  - "https://www.postgresql.org/docs/18/explicit-locking.html"
  - "https://www.postgresql.org/docs/18/runtime-config-client.html"
  - "https://www.postgresql.org/docs/18/sql-altertable.html"
  - "https://www.postgresql.org/docs/18/sql-createindex.html"
  - "https://www.postgresql.org/docs/9.4/sql-altertable.html"
  - "https://www.postgresql.org/docs/9.5/sql-altertable.html"
  - "https://www.postgresql.org/docs/release/12.0/"
  - "https://raw.githubusercontent.com/postgres/postgres/REL_18_0/src/include/storage/lock.h"
  - "https://raw.githubusercontent.com/postgres/postgres/REL_18_0/src/backend/tcop/postgres.c"
  - "https://raw.githubusercontent.com/postgres/postgres/REL_18_0/src/backend/access/transam/xact.c"
  - "https://raw.githubusercontent.com/postgres/postgres/REL_18_0/src/backend/utils/misc/guc_funcs.c"
  - "https://raw.githubusercontent.com/postgres/postgres/REL_18_0/src/backend/utils/misc/guc_tables.c"
  - "https://raw.githubusercontent.com/postgres/postgres/REL_18_0/src/backend/commands/tablecmds.c"
  - "https://raw.githubusercontent.com/postgres/postgres/REL_18_0/src/backend/access/common/heaptuple.c"
  - "https://raw.githubusercontent.com/postgres/postgres/REL9_4_0/src/backend/storage/lmgr/lock.c"
  - "https://squawkhq.com/docs/require-lock-timeout"
  - "https://www.pgbouncer.org/config.html"
  - "https://github.com/shayonj/pg-osc"
  - "https://github.com/github/gh-ost"
  - "https://nginx.org/en/docs/http/ngx_http_proxy_module.html"
---

# Case Study: How a 50-Millisecond ALTER TABLE ADD COLUMN Blocked Behind a Long-Running Query and Queued Every API Request Behind an ACCESS EXCLUSIVE Lock Convoy

> [!summary] Claim
> An `ALTER TABLE ADD COLUMN` statement whose catalog mutation takes about a millisecond can take down an entire API fleet when it queues behind a long-running reader for an `ACCESS EXCLUSIVE` lock, because PostgreSQL's fair wait queue blocks every subsequent read query behind the waiting migration and exhausts application connection pools in milliseconds.

Part of [API Failure Case Studies](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: PostgreSQL enforces fair FIFO lock queueing where an incoming lock request is rejected and forced to queue if its mode conflicts with any lock mode currently requested by a waiter ahead in the queue (PostgreSQL 18 `src/backend/storage/lmgr/lock.c`, `LockAcquireExtended`, which checks `conflictTab[lockmode] & lock->waitMask`).
- Contract rule: Every DDL migration in production must execute inside an explicit transaction block prefixed with `SET LOCAL lock_timeout = '2s'` (or shorter) and wrapped in an application-level exponential-backoff retry loop.
- The trap: Mistaking metadata-only migration speed for safety; even though PostgreSQL 11+ avoids table rewrites for constant defaults, the statement still requires `ACCESS EXCLUSIVE`, turning a millisecond change into an unbounded outage if an analytical query or abandoned transaction is active.
- Portability: The 8 table-level lock modes and the 38-pair `LockConflicts[]` matrix are identical in the `REL9_4_0` and `REL_18_0` sources of `lock.c`; driver timeout exceptions map to SQLSTATE `55P03` (`psycopg.errors.LockNotAvailable` in `psycopg 3.3.8` and `asyncpg.exceptions.LockNotAvailableError` in `asyncpg 0.32.0`).
- When not to use it: Dedicated maintenance windows where API ingress traffic is completely stopped, or schemas partitioned into offline tables where zero API traffic is directed, do not require lock timeout retry loops.

## Mental model

```mermaid
sequenceDiagram
    participant R as Slow Report (ACCESS SHARE, 10 min)
    participant Q as PostgreSQL Relation Lock Queue
    participant M as Migration DDL (ACCESS EXCLUSIVE)
    participant P as API Connection Pool (15 connections)
    participant C as Ingress Gateway / API Clients

    R->>Q: t=0s: SELECT begins, granted ACCESS SHARE
    Note over R,Q: Report holds ACCESS SHARE lock
    M->>Q: t=10s: ALTER TABLE ADD COLUMN requests ACCESS EXCLUSIVE
    Q-->>M: Conflicts with R; M joins wait queue (waitMask bit 8 set)
    Note over M,Q: Migration is queued waiting for R
    loop High-Frequency API Reads (200 QPS)
        C->>P: GET /users/123
        P->>Q: SELECT requests ACCESS SHARE
        Q-->>P: Conflicts with waitMask (bit 8); queued behind M
        Note over P,Q: Connection checked out, blocked in Lock wait
    end
    Note over P: t=10.08s: All 15 pool connections exhausted!
    C->>P: GET /users/456 (New request)
    P-->>C: PoolTimeoutError -> 504 Gateway Timeout
    Note over C: API completely down across all pods!
    alt No lock_timeout configured
        R->>Q: t=10m: Report finishes and commits
        Q-->>M: Migration granted, executes in about 1 ms, commits
        Q-->>P: Queued queries unblocked (Thundering Herd spike)
    else SET LOCAL lock_timeout = '2s'
        Q-->>M: t=12s: Statement canceled (SQLSTATE 55P03 LockNotAvailable)
        M->>M: Rollback; DDL leaves wait queue
        Note over Q: ProcLockWakeup immediately unblocks API reads!
        Q-->>P: Queued queries granted ACCESS SHARE (2s total blip)
        M->>M: Sleep with exponential backoff and retry later
    end
```

A long-running analytical query or batch report begins execution and acquires `ACCESS SHARE` on the `users` table.
An automated deployment pipeline executes an `ALTER TABLE users ADD COLUMN feature_flags JSONB;` schema migration, which requires `ACCESS EXCLUSIVE`.
Because `ACCESS EXCLUSIVE` conflicts with the held `ACCESS SHARE`, the migration statement cannot execute immediately and enters the table's lock wait queue.
Once the migration is waiting in the queue, PostgreSQL updates the table's `waitMask` bitmask to include `ACCESS EXCLUSIVE` to ensure fair scheduling and prevent writer starvation.
When subsequent normal API read requests arrive, their `SELECT` queries request `ACCESS SHARE`; although `ACCESS SHARE` does not conflict with the active report, it conflicts with the waiting migration's `ACCESS EXCLUSIVE` in `waitMask`.
Every incoming API request is placed into the wait queue behind the migration, holding its database connection checked out from the application pool.
Within 75 milliseconds at 200 QPS, all 15 database connection pool slots are exhausted, worker coroutines freeze, and the ingress proxy returns `504 Gateway Timeout` to all users.
With `SET LOCAL lock_timeout = '2s'`, PostgreSQL aborts the waiting DDL after two seconds with SQLSTATE `55P03`, instantly clearing the wait queue and restoring full API availability while the migration runner backs off and retries.

## How it works

### 1. PostgreSQL Table Lock Hierarchy and the Conflict Matrix

PostgreSQL manages relational concurrency through eight table-level lock modes defined as preprocessor constants in `src/include/storage/lockdefs.h`.
Every SQL statement that accesses a table automatically acquires one of these eight lock modes and holds it until its enclosing transaction ends.
The modes, numbered 1 to 8, are (PostgreSQL `REL_18_0` `src/include/storage/lockdefs.h`, verbatim):

```c
/* NoLock is not a lock mode, but a flag value meaning "don't get a lock" */
#define NoLock					0

#define AccessShareLock			1	/* SELECT */
#define RowShareLock			2	/* SELECT FOR UPDATE/FOR SHARE */
#define RowExclusiveLock		3	/* INSERT, UPDATE, DELETE */
#define ShareUpdateExclusiveLock 4	/* VACUUM (non-FULL), ANALYZE, CREATE
									 * INDEX CONCURRENTLY */
#define ShareLock				5	/* CREATE INDEX (WITHOUT CONCURRENTLY) */
#define ShareRowExclusiveLock	6	/* like EXCLUSIVE MODE, but allows ROW
									 * SHARE */
#define ExclusiveLock			7	/* blocks ROW SHARE/SELECT...FOR UPDATE */
#define AccessExclusiveLock		8	/* ALTER TABLE, DROP TABLE, VACUUM FULL,
									 * and unqualified LOCK TABLE */
```

The documentation adds the commands the source comments omit: `SHARE ROW EXCLUSIVE` is acquired by `CREATE TRIGGER` and some forms of `ALTER TABLE`, and `EXCLUSIVE` by `REFRESH MATERIALIZED VIEW CONCURRENTLY` (PostgreSQL 18 documentation Section 13.3.1).
The conflict matrix between these modes is hardcoded as `LockConflicts[]` in `src/backend/storage/lmgr/lock.c` and documented as Table 13.2 (Conflicting Lock Modes) in Section 13.3.1.
Each entry is a bitmask built with `LOCKBIT_ON(lockmode)`, defined as `(1 << (lockmode))` in `src/include/storage/lock.h`.
Among the 64 ordered mode pairings, exactly 38 conflict (the lab's `test_conflict_matrix_invariants` counts them):

| Requested Lock Mode | `ACCESS SHARE` | `ROW SHARE` | `ROW EXCLUSIVE` | `SHARE UPDATE EXCL` | `SHARE` | `SHARE ROW EXCL` | `EXCLUSIVE` | `ACCESS EXCLUSIVE` |
|---|---|---|---|---|---|---|---|---|
| `ACCESS SHARE` | | | | | | | | X |
| `ROW SHARE` | | | | | | | X | X |
| `ROW EXCLUSIVE` | | | | | X | X | X | X |
| `SHARE UPDATE EXCLUSIVE` | | | | X | X | X | X | X |
| `SHARE` | | | X | X | | X | X | X |
| `SHARE ROW EXCLUSIVE` | | | X | X | X | X | X | X |
| `EXCLUSIVE` | | X | X | X | X | X | X | X |
| `ACCESS EXCLUSIVE` | X | X | X | X | X | X | X | X |

The critical architectural asymmetry lies in `ACCESS EXCLUSIVE` (mode 8).
It is the only lock mode that conflicts with `ACCESS SHARE` (mode 1).
Normal API reads (`SELECT`) only require `ACCESS SHARE`.
Normal API writes (`INSERT`, `UPDATE`, `DELETE`) only require `ROW EXCLUSIVE`.
Multiple concurrent `SELECT` queries never conflict with one another, and `SELECT` queries never conflict with `INSERT` or `UPDATE` queries on the relation level.
However, `ACCESS EXCLUSIVE` conflicts with all eight modes without exception.
`ALTER TABLE` acquires `ACCESS EXCLUSIVE` unless a subform is explicitly documented otherwise (PostgreSQL 18 `sql-altertable` documentation; `src/backend/commands/tablecmds.c`, `AlterTableGetLockLevel`, where `AT_AddColumn` maps to `AccessExclusiveLock`).
Adding a column, dropping a column, altering a column type, and adding a `CHECK` constraint all take it; `NOT VALID` skips only the validation scan, so `ADD CONSTRAINT ... CHECK (...) NOT VALID` still took `AccessExclusiveLock` when checked in `pg_locks` on PostgreSQL 18.7.
The notable exception is `ADD FOREIGN KEY`, which since PostgreSQL 9.5 takes `SHARE ROW EXCLUSIVE` on both the constrained and the referenced table (PostgreSQL 9.5 `sql-altertable` documentation); `VALIDATE CONSTRAINT` takes `SHARE UPDATE EXCLUSIVE`.

### 2. Kernel Queue Mechanics: LockAcquireExtended and ProcLockWakeup

When a backend process attempts to acquire a table lock, it calls `LockAcquireExtended` in `src/backend/storage/lmgr/lock.c`.
The lock manager maintains two primary bitmasks on the relation's `LOCK` struct (`src/include/storage/lock.h`, `LOCK`):
1. `lock->grantMask`: A bitmask of all lock modes currently granted on the object.
2. `lock->waitMask`: A bitmask of all lock modes currently awaited by processes in the wait queue.

The lock acquisition logic executes the following check (PostgreSQL `REL_18_0` `src/backend/storage/lmgr/lock.c`, `LockAcquireExtended`, verbatim):

```c
	/*
	 * If lock requested conflicts with locks requested by waiters, must join
	 * wait queue.  Otherwise, check for conflict with already-held locks.
	 * (That's last because most complex check.)
	 */
	if (lockMethodTable->conflictTab[lockmode] & lock->waitMask)
		found_conflict = true;
	else
		found_conflict = LockCheckConflicts(lockMethodTable, lockmode,
											lock, proclock);
```

`LockCheckConflicts` compares the request against `grantMask` while discounting locks held by the requester itself and by members of its parallel-query lock group.
This sequence is the heart of fair queueing.
PostgreSQL checks for conflicts against *waiting* locks before checking conflicts against *held* locks.
Why did the PostgreSQL authors design it this way?
If incoming readers were permitted to acquire locks as long as they did not conflict with current holders, a steady stream of 500 QPS read traffic would continuously hold `ACCESS SHARE` on the table.
An exclusive writer (`ACCESS EXCLUSIVE`) would suffer indefinite writer starvation and never be granted the lock.
To prevent starvation, PostgreSQL forces any request that conflicts with an existing *waiter* to join the wait queue behind that waiter (`src/backend/storage/lmgr/proc.c`, `JoinWaitQueue`).
`JoinWaitQueue` has one exception: a backend that already holds a lock that an earlier waiter's request conflicts with is inserted just in front of that waiter (or granted at once if nothing ahead of that point conflicts), because making it wait would be a deadlock the detector would undo anyway.
So a session that already read `users` earlier in its open transaction can still take further locks on `users` past the queued migration; a fresh API request holds nothing and goes to the tail.

Fast-path locking does not let readers escape the queue.
Weak relation locks (modes below `ShareUpdateExclusiveLock`) normally bypass the shared lock table through per-backend fast-path slots (`lock.c`, `EligibleForRelationFastPath`).
A strong request such as `AccessExclusiveLock` first increments `FastPathStrongRelationLocks` for the relation and moves every existing fast-path lock into the shared table (`lock.c`, `FastPathTransferRelationLocks`), so later `ACCESS SHARE` requests take the slow path and meet the `waitMask` check above.

When the migration process requests `ACCESS EXCLUSIVE` on the `users` table while a reporting query is holding `ACCESS SHARE`:
1. The migration conflicts with `lock->grantMask` (`ACCESS SHARE` is held).
2. The migration process joins `lock->waitProcs` (the FIFO wait queue) and sets bit 8 (`LOCKBIT_ON(8)`, value 256) in `lock->waitMask`.
3. Ten milliseconds later, an incoming API web worker issues `SELECT id, name FROM users WHERE id = $1` (`ACCESS SHARE`, mode 1).
4. `LockAcquireExtended` evaluates `lockMethodTable->conflictTab[AccessShareLock] & lock->waitMask`.
5. Since `conflictTab[1]` contains bit 8, and `waitMask` has bit 8 set, `found_conflict` evaluates to `true`!
6. The fast API `SELECT` is rejected from immediate grant and pushed into `lock->waitProcs` behind the DDL migration.
7. Every subsequent `SELECT`, `INSERT`, `UPDATE`, and `DELETE` on the `users` table is similarly appended to the queue.

When the blocking transaction commits or aborts, `LockReleaseAll` in `lock.c` releases its locks and `CleanUpLock` calls `ProcLockWakeup` in `src/backend/storage/lmgr/proc.c`.
`ProcLockWakeup` walks the `waitProcs` queue in FIFO order.
It grants locks to waiters only if the waiter's mode does not conflict with currently held locks AND does not conflict with any earlier waiter that could not yet be granted (`aheadRequests`).
If the migration's `lock_timeout` fires, `ProcessInterrupts` (`src/backend/tcop/postgres.c`) calls `LockErrorCleanup`, which calls `RemoveFromWaitQueue` (`lock.c`): the entry is unlinked from `waitProcs`, the `waitMask` bit is cleared once no other waiter requests that mode, and `CleanUpLock(..., wakeupNeeded = true)` runs `ProcLockWakeup`, which grants every queued `ACCESS SHARE` request in a single pass.
The backend then raises `ERRCODE_LOCK_NOT_AVAILABLE` (`55P03`) with the message `canceling statement due to lock timeout`.

The ordering reproduces on a real server.
On PostgreSQL 18.7 (Homebrew, macOS 27.3 arm64), with a 1,000,000-row `users` table, a report transaction holding `ACCESS SHARE` for 5 seconds, a migration `BEGIN; SET LOCAL lock_timeout = '2s'; ALTER TABLE users ADD COLUMN feature_flags jsonb;` started 0.5 s later, and `SELECT name FROM users WHERE id = 123` started 0.2 s after the migration, the run went as follows.
The migration failed after 2002 ms with `ERROR:  canceling statement due to lock timeout`, and the primary-key `SELECT` waited 1799 ms, completing the moment the migration left the queue while the report was still open.
Without `lock_timeout`, the same `SELECT` waited 4308 ms, until the report committed.

### 3. The 50-Millisecond Illusion and Catalog Mutations

Prior to PostgreSQL 11, adding a column with a default value (`ALTER TABLE users ADD COLUMN tier INT DEFAULT 0;`) required a full table rewrite.
The engine had to scan every heap page, rewrite every tuple with the new attribute, write full WAL records, and rebuild all indexes, holding `ACCESS EXCLUSIVE` for minutes or hours on large tables.
PostgreSQL 11 eliminated table rewrites for columns added with a constant default (PostgreSQL 11 Release Notes: "This is enabled when the default value is a constant"; the current `ALTER TABLE` documentation states the rule as a non-volatile `DEFAULT`).
The database stores the default value directly in the `pg_attribute` system catalog tuple:
- `pg_attribute.atthasmissing` is set to `true`.
- `pg_attribute.attmissingval` stores the serialized default value.

When the table is queried, tuple deformation (`src/backend/access/common/heaptuple.c`, `getmissingattr`) checks `atthasmissing`.
If a row on disk does not physically contain the new column, the engine seamlessly supplies `attmissingval` in memory.
Because the operation only writes system catalogs (`pg_attribute`, `pg_class`, and `pg_attrdef` for the default), the physical execution time of `ALTER TABLE ADD COLUMN` dropped from minutes or hours to about a millisecond.
Measured on PostgreSQL 18.7 (Homebrew, macOS 27.3 arm64) against a 1,000,000-row table with `psql` `\timing`, five runs each: `ADD COLUMN fN jsonb` took 0.536 to 0.565 ms, `ADD COLUMN tN int DEFAULT 0` took 0.480 to 5.941 ms (the 5.941 ms run was the first), and a volatile `ADD COLUMN v1 float8 DEFAULT random()`, which still rewrites the table, took 1269.659 ms.
On a fresh table, `ADD COLUMN tier int DEFAULT 0` left `atthasmissing = t` and `attmissingval = {0}` in `pg_attribute`.

This optimization created a widespread and dangerous engineering trap.
Engineers assumed: "Because the migration executes in a millisecond in staging, it is safe to run online in production during peak traffic without maintenance windows."
This reasoning fatally confuses *execution time* with *lock acquisition wait time*.
Even if the physical catalog mutation takes only 1 millisecond, obtaining permission to execute that mutation requires acquiring `ACCESS EXCLUSIVE`.
If a single transaction holds an `ACCESS SHARE` lock on the table for 10 minutes, the millisecond DDL will sit in the lock wait queue for 10 minutes, freezing every query on that table for the full 10 minutes.

### 4. The Application Layer Cascade: Connection Pool Starvation and Ingress Collapse

The catastrophic failure mode occurs when the database lock queue propagates upstream into the application tier.
Modern web frameworks (FastAPI, Starlette, Django, Rails, Spring Boot) use connection pooling libraries such as SQLAlchemy `QueuePool` or PgBouncer in transaction mode.
Under normal operation, a typical database query executes in 2 to 5 milliseconds.
A service handling 200 requests per second with an average query duration of 5 milliseconds requires an average of only:

$$L = \lambda \times W = 200 \times 0.005 = 1.0 \text{ active connections}$$

A connection pool size of 15 connections per pod easily handles normal traffic spikes with substantial headroom.
The moment the `ACCESS EXCLUSIVE` lock convoy forms:
1. Every incoming API request checks out a database connection from the pool and issues its `SELECT` query.
2. The query is transmitted over the wire protocol to PostgreSQL and enters `LockAcquireExtended`.
3. The query is placed into the kernel wait queue and blocks; PostgreSQL stops sending data back over the socket.
4. The application worker coroutine or thread suspends, waiting for socket read readiness (`epoll_wait` or `kqueue`).
5. Because the query never finishes, the connection is never checked back into `QueuePool`.
6. At an arrival rate of 200 requests per second, a 15-connection pool is completely depleted in:

$$t_{\text{exhaust}} = \frac{15}{200} = 0.075 \text{ seconds (75 milliseconds)}$$

Once the pool is exhausted, subsequent API requests attempt to check out a connection and block inside the pool's queue: a `threading.Condition` in `Queue`, or an `asyncio.Queue` in `AsyncAdaptedQueue` for async engines (sqlalchemy 2.1.8 sqlalchemy/util/queue.py, `Queue` and `AsyncAdaptedQueue`).
When the pool checkout timeout (`pool_timeout`, default `30.0` seconds; `pool_size` default `5`, `max_overflow` default `10`) expires, the pool raises `sqlalchemy.exc.TimeoutError` built from the format string `"QueuePool limit of size %d overflow %d reached, connection timed out, timeout %0.2f"` (sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, `QueuePool`).
For an engine created with `pool_size=10, max_overflow=5`, the message reads:
`QueuePool limit of size 10 overflow 5 reached, connection timed out, timeout 30.00`.

The API worker tier collapses in rapid succession:
- Memory saturation: Hundreds of suspended coroutines and pending ASGI request bodies accumulate in the event loop memory space.
- Health check failure: Kubernetes liveness and readiness probes (`/healthz`), which execute a database ping (`SELECT 1`), cannot check out a connection.
The probe times out, returns `503 Service Unavailable`, and Kubernetes marks the pod unready.
If liveness probes fail consecutively, the `kubelet` kills and restarts the container, and because the convoy starves every pod at once, every pod restarts at roughly the same time.
- Ingress gateway timeouts: The edge reverse proxy (Envoy, Nginx, AWS ALB) hits its configured upstream read timeout (nginx `proxy_read_timeout`, default `60s`) or gateway queue limit.
The gateway terminates client connections with `504 Gateway Timeout` (RFC 9110 Section 15.6.5) or `502 Bad Gateway` (RFC 9110 Section 15.6.3).
- Metastable retry storm: Mobile apps, web frontends, and external API partners detect HTTP 504 and immediately retry requests.
With three client retries per failed request, the incoming request rate can surge from 200 QPS toward 800 QPS, ensuring that even when the blocking query finishes, the database suffers a thundering herd connection stampede.

### 5. Real-World Incident Postmortems and Telemetry Forensics

The canonical industry postmortem for this failure mode was published by Chris Sinjakli at GoCardless: "Zero-downtime Postgres migrations - the hard parts" (the page shows no publication date, only "Last edited Jun 2024").
GoCardless engineers ran a migration that renamed a set of invoicing tables and then dropped and recreated their foreign key constraints, because the constraint names were out of date after the rename.
The migration was expected to be harmless: the tables were empty and no production code depended on them.
However, the post states that "Postgres takes `AccessExclusive` locks on both the table with the constraint, and the one it references", and the referenced `parent` table was one of their most heavily used.
That matches PostgreSQL 9.4 and earlier, where `ADD FOREIGN KEY` was not exempted from `ALTER TABLE`'s default `ACCESS EXCLUSIVE`; PostgreSQL 9.5 reduced it to `SHARE ROW EXCLUSIVE` (the post does not name its server version).
An unfortunately timed, long-running read query on `parent` collided with the migration.
The migration queued behind that read, and every API request touching `parent` queued behind the migration.
API requests timed out for around 15 seconds.
The post's fix is to set `lock_timeout` in migration scripts to a pause the application can tolerate, because aborting a deploy is better than taking the application down; it gives no specific value.

GitLab encodes the same lesson in its migration framework rather than in a policy memo (GitLab Migration Style Guide, as of 2026-11).
For transactional migrations the lock-retry mechanism is enabled by default (unless `disable_ddl_transaction!`), and the `with_lock_retries` helper iterates up to 50 times, each time under a pre-configured `SET LOCAL lock_timeout` (the guide's SQL example uses `'100ms'`), sleeping after each `LockWaitTimeout`.
In the worst case it executes the block 50 times over more than 40 minutes, and after the 50th retry it runs the block without `lock_timeout`, accepting a possible convoy rather than never finishing.

When an incident is unfolding live, on-call engineers frequently misdiagnose the root cause because they look at `pg_stat_activity` and see hundreds of blocked API queries and one waiting DDL migration.
Engineers often assume the DDL migration is actively consuming CPU or locking rows, and attempt to kill API connections.
The true root blocker is almost always an unassuming, quiet session at the top of the dependency tree.
PostgreSQL provides the `pg_blocking_pids()` function to trace the convoy to its root:

```sql
SELECT
    blocked.pid AS blocked_pid,
    blocked.usename AS blocked_user,
    blocking.pid AS blocking_pid,
    blocking.usename AS blocking_user,
    blocked.query AS blocked_statement,
    blocking.query AS current_statement_in_blocking_process,
    blocked.wait_event_type,
    blocked.wait_event
FROM pg_stat_activity AS blocked
JOIN LATERAL unnest(pg_blocking_pids(blocked.pid)) AS blocking_pid ON TRUE
JOIN pg_stat_activity AS blocking ON blocking.pid = blocking_pid
WHERE blocked.wait_event_type = 'Lock';
```

In the output, the API queries point to the migration DDL PID as their blocker, but the migration DDL PID points to an old, innocent `SELECT` query or an abandoned session whose state is `idle in transaction`.
In the PostgreSQL 18.7 reproduction above, this query returned exactly two rows: the `SELECT ... WHERE id = 123` blocked by the `ALTER TABLE` backend, and the `ALTER TABLE` backend blocked by the report backend, both with `wait_event_type = Lock` and `wait_event = relation`.

## Numbers and limits

The operational boundaries, kernel constants, and latency measurements governing lock convoys are detailed below (as of 2026-11):

| Parameter / Metric | Value | Primary Source | Production Impact |
|---|---|---|---|
| PostgreSQL Table Lock Modes | 8 modes (`AccessShareLock` = 1 to `AccessExclusiveLock` = 8, `MaxLockMode` = 8) | `REL_18_0` `src/include/storage/lockdefs.h` | Defines relation-level concurrency boundaries |
| Total Conflicting Lock Pairs | 38 ordered pairs (out of 64) | PostgreSQL 18 Documentation Table 13.2; counted by `test_conflict_matrix_invariants` | Exact conflict mapping in `LockConflicts[]` |
| Default `lock_timeout` | `0` (disabled / wait forever) | PostgreSQL 18 Documentation Section 19.11.1 | Allows unbounded lock queuing and total API outages |
| Default `statement_timeout` | `0` (disabled / wait forever) | PostgreSQL 18 Documentation Section 19.11.1 | Queries run indefinitely unless terminated externally |
| Default `idle_in_transaction_session_timeout` | `0` (disabled / wait forever) | PostgreSQL 18 Documentation Section 19.11.1 | Abandoned client connections hold locks indefinitely |
| `ADD COLUMN` Catalog Mutation Time | 0.480 ms - 5.941 ms (no rewrite; 1,000,000 rows); 1269.659 ms with volatile `DEFAULT random()` (rewrite) | Measured 2026-11-28: PostgreSQL 18.7 Homebrew, macOS 27.3 arm64, `psql` `\timing`, five runs | Deceives engineers into believing DDL is zero-risk |
| Convoyed `SELECT` wait behind a queued `ALTER TABLE` | 1799 ms with `lock_timeout = '2s'`; 4308 ms without (report held 5 s) | Measured 2026-11-28: PostgreSQL 18.7, same machine, see How it works section 2 | The stall a single API read sees equals the DDL's queue time |
| SQLAlchemy Default `pool_size` | 5 connections | sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, `QueuePool` | Saturated in 25 ms at 200 QPS under lock convoy |
| SQLAlchemy Default `max_overflow` | 10 connections (15 total pool slots) | sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, `QueuePool` | Total pool exhaustion occurs in 75 ms at 200 QPS |
| SQLAlchemy Default `pool_timeout` | 30.0 seconds | sqlalchemy 2.1.8 sqlalchemy/pool/impl.py, `QueuePool` | Max duration API coroutines hang before raising error |
| Production `lock_timeout` examples | GitLab helper SQL example `'100ms'`; squawk example `'1s'`; strong_migrations example `10.seconds`; this note uses `'2s'` | GitLab Migration Style Guide, squawk `require-lock-timeout`, strong_migrations README (as of 2026-11) | Caps the API stall at the chosen value; GoCardless gives no number, only "a pause your app can tolerate" |
| PostgreSQL Timeout Error Code | SQLSTATE `55P03` (`ERRCODE_LOCK_NOT_AVAILABLE`) | `REL_18_0` `src/backend/utils/errcodes.txt` | Standard error raised when `lock_timeout` expires |
| Hot standby replay conflict delay | `max_standby_streaming_delay` default 30 s | `REL_18_0` `src/backend/utils/misc/guc_tables.c` | Replica queries that block a replayed `AccessExclusiveLock` are canceled after this delay |
| Ingress Proxy Gateway Timeout | HTTP `504` (RFC 9110 Section 15.6.5) | RFC 9110 HTTP Semantics | Edge response returned when backend pool starves |
| Measured Lab Verification | 7 passed in 1.23s (CPython 3.14.6, macOS 27.3 arm64, Darwin 27.3.0, 2026-11-28) | `uv run --frozen pytest tests/f24_api_failure_case_studies/test_case_study_database_migration_access_exclusive_lock_convoy_taking_down_an_api.py -v` in `labs/` | Deterministic verification of queue convoy mechanics |

## Portability

The table below documents how lock queueing, lock timeouts, and driver exceptions behave across CPython versions, PostgreSQL releases, asynchronous drivers, and application servers:

| Component / Layer | Version / Matrix | Supported Behavior / Specification | Failure Mode or Deviation |
|---|---|---|---|
| CPython Runtime | 3.14.6 (workspace default) | 7/7 passed, rerun by the verifier 2026-11-28 on macOS 27.3 arm64 | Lab uses only `asyncio`, FastAPI, and `httpx`; no version-specific API |
| CPython Runtime | 3.12.16, 3.13.18, 3.14.10, 3.15.2, 3.15.2t free-threaded | Not run in verification (lab matrix paused by the user on 2026-11-11) | Unproven legs; no result is claimed for them |
| Container libc | Debian Trixie (glibc), Alpine (musl) | Not run in verification (lab matrix paused) | Unproven legs; the lab has no native code of its own |
| PostgreSQL Engine | PostgreSQL 9.4 | `ADD FOREIGN KEY` not exempted, so it took the default `ACCESS EXCLUSIVE` (9.4 `sql-altertable`: "An ACCESS EXCLUSIVE lock is held unless explicitly noted") | Both referencing and referenced tables blocked from reads (GoCardless outage) |
| PostgreSQL Engine | PostgreSQL 9.5.0 | "Reduce lock levels of some create and alter trigger and foreign key commands" (9.5 release notes); `ADD FOREIGN KEY` takes `SHARE ROW EXCLUSIVE` on both tables (9.5 `sql-altertable`) | `ADD FOREIGN KEY` blocks writes on the referenced table, but permits reads; confirmed in `pg_locks` on 18.7 |
| PostgreSQL Engine | PostgreSQL 11.0 | Fast `ADD COLUMN` with constant non-null default | Catalog-only mutation (`atthasmissing`), but still needs `ACCESS EXCLUSIVE` |
| PostgreSQL Engine | PostgreSQL 12.0 | `ALTER TABLE ... SET NOT NULL` can avoid the table scan "when the table's column constraints can be recognized as disallowing nulls" (12.0 release notes) | Skips the scan, for example when a valid `CHECK (col IS NOT NULL)` exists; still `ACCESS EXCLUSIVE` |
| PostgreSQL Engine | PostgreSQL 18.0 / 18.7 | `REL_18_0` source read; convoy reproduced on 18.7 | FIFO queueing with `waitMask` conflict checks in `lock.c`; `LockConflicts[]` unchanged from `REL9_4_0` |
| Python DB Driver | `psycopg 3.3.8` | `LockNotAvailable(OperationalError, code='55P03', name='LOCK_NOT_AVAILABLE')` (psycopg 3.3.8 psycopg/errors.py, `LockNotAvailable`) | Translates SQLSTATE `55P03` to `psycopg.errors.LockNotAvailable` |
| Python DB Driver | `asyncpg 0.32.0` | `LockNotAvailableError(ObjectNotInPrerequisiteStateError)` with `sqlstate = '55P03'` (asyncpg 0.32.0 asyncpg/exceptions/__init__.py, `LockNotAvailableError`) | Translates SQLSTATE `55P03` to `asyncpg.exceptions.LockNotAvailableError` |
| ORM / Pool Engine | `sqlalchemy 2.1.8` | `QueuePool` and `AsyncAdaptedQueuePool` (sqlalchemy 2.1.8 sqlalchemy/pool/impl.py) | Raises `sqlalchemy.exc.TimeoutError` (code `3o7r`) on connection pool starvation |
| Migration Tooling | `alembic 1.20.1` | `PostgresqlImpl.transactional_ddl = True` (alembic 1.20.1 alembic/ddl/postgresql.py, `PostgresqlImpl`); `MigrationContext.autocommit_block` (alembic/runtime/migration.py) | The package source contains no `lock_timeout` string; it must be added explicitly |
| ASGI Web Servers and HTTP versions | Uvicorn 0.54.0, Granian 2.8.7, Hypercorn 0.18.0 installed; HTTP/1.1, HTTP/2, HTTP/3 | Not exercised: the lab drives the app in-process through `httpx.ASGITransport` | Pool starvation happens below the ASGI server, so no server- or HTTP-version-specific behavior is claimed |

## Worked example

The runnable lab implementation lives in [implementation](../labs/src/api_labs/f24_api_failure_case_studies/lock_convoy.py) and its test suite lives in [test](../labs/tests/f24_api_failure_case_studies/test_case_study_database_migration_access_exclusive_lock_convoy_taking_down_an_api.py).

The lab is an in-process `asyncio` model of the lock manager, not PostgreSQL: it reproduces the `waitMask` and `ProcLockWakeup` ordering but not fast-path locks, the `JoinWaitQueue` held-lock exception, or deadlock detection; the real-server run in How it works section 2 confirms the same ordering on PostgreSQL 18.7.
`RelationLockTable` below omits the class's `granted_mask`, `wait_mask`, `acquire_sync`, and `release` members; `run_safe_migration` and the test function are byte-identical to the lab files.

Below is the core of the lock table simulation, demonstrating how `LockAcquireExtended` enforces `waitMask` conflicts, followed by the safe migration runner with exponential backoff:

```python
# Simplified excerpt from labs/src/api_labs/f24_api_failure_case_studies/lock_convoy.py


class RelationLockTable:
    """Kernel lock table for a single relation, tracking holders and FIFO wait queue."""

    def __init__(self, name: str) -> None:
        self.name = name
        self.holders: list[LockHolder] = []
        self.waiters: list[LockWaiter] = []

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
```

The test below demonstrates how unbuffered lock acquisition exhausts the connection pool and produces HTTP 504 errors on FastAPI endpoints, contrasted with the recovery enabled by `lock_timeout`:

```python
# Simplified excerpt from labs/tests/f24_api_failure_case_studies/test_case_study_database_migration_access_exclusive_lock_convoy_taking_down_an_api.py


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
```

The output captured on 2026-11-28 from executing the test module in `labs/` on macOS 27.3 arm64 (Darwin 27.3.0) under CPython 3.14.6:

```text
$ uv run --frozen pytest tests/f24_api_failure_case_studies/test_case_study_database_migration_access_exclusive_lock_convoy_taking_down_an_api.py -v
============================= test session starts ==============================
platform darwin -- Python 3.14.6, pytest-9.2.0, pluggy-1.7.0 -- /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Case-Study-Database-Migration-ACCESS-EXCLUSIVE-Lock-Convoy-Taking-Down-an-API/verify/labs/.venv/bin/python
cachedir: .pytest_cache
hypothesis profile 'default'
rootdir: /Users/shreejitverma/github/The-Distinguished-Engineer/build/api_notes/jobs/Case-Study-Database-Migration-ACCESS-EXCLUSIVE-Lock-Convoy-Taking-Down-an-API/labs
configfile: pyproject.toml
plugins: platformdirs-4.14.5, schemathesis-4.33.1, cov-7.1.0, hypothesis-6.170.14, inline-snapshot-0.36.1, Faker-40.44.0, locust-2.47.0, typeguard-4.6.0, anyio-4.16.0, asyncio-1.4.1.post1, respx-0.23.1
asyncio: mode=Mode.STRICT, debug=False, asyncio_default_fixture_loop_scope=function, asyncio_default_test_loop_scope=function
collecting ... collected 7 items

tests/f24_api_failure_case_studies/test_case_study_database_migration_access_exclusive_lock_convoy_taking_down_an_api.py::test_conflict_matrix_invariants PASSED [ 14%]
tests/f24_api_failure_case_studies/test_case_study_database_migration_access_exclusive_lock_convoy_taking_down_an_api.py::test_lock_queue_convoy_head_of_line_blocking PASSED [ 28%]
tests/f24_api_failure_case_studies/test_case_study_database_migration_access_exclusive_lock_convoy_taking_down_an_api.py::test_pg_blocking_pids_and_stat_activity_forensics PASSED [ 42%]
tests/f24_api_failure_case_studies/test_case_study_database_migration_access_exclusive_lock_convoy_taking_down_an_api.py::test_connection_pool_exhaustion_under_lock_convoy PASSED [ 57%]
tests/f24_api_failure_case_studies/test_case_study_database_migration_access_exclusive_lock_convoy_taking_down_an_api.py::test_api_504_gateway_timeout_and_healthcheck_failure PASSED [ 71%]
tests/f24_api_failure_case_studies/test_case_study_database_migration_access_exclusive_lock_convoy_taking_down_an_api.py::test_mitigation_lock_timeout_aborts_ddl_and_drains_convoy PASSED [ 85%]
tests/f24_api_failure_case_studies/test_case_study_database_migration_access_exclusive_lock_convoy_taking_down_an_api.py::test_migration_retry_loop_eventual_success PASSED [100%]

============================== 7 passed in 1.23s ===============================
```

## Pitfalls

> [!warning] Pitfall 1: Assuming fast catalog migrations are inherently safe in production
> Trigger: Running `ALTER TABLE t ADD COLUMN c text DEFAULT 'active';` without a lock timeout because PostgreSQL 11+ makes it a metadata-only change.
> Symptom: The deployment script hangs at the DDL statement; within seconds, application latency spikes to 30 seconds, connection pools exhaust across all pods, and the ingress proxy emits a flood of HTTP 504 errors (GoCardless saw around 15 seconds of API request timeouts from a migration on empty tables).
> Fix: Never run DDL without setting a short `lock_timeout`; prepend `SET LOCAL lock_timeout = '2s'` to every schema migration script.

> [!warning] Pitfall 2: Executing `SET LOCAL` outside an explicit transaction block
> Trigger: Executing `SET LOCAL lock_timeout = '2s';` in an autocommit or default connection session where no explicit `BEGIN` was issued.
> Symptom: PostgreSQL emits `WARNING:  SET LOCAL can only be used in transaction blocks` (`src/backend/access/transam/xact.c`, `WarnNoTransactionBlock`, called from `guc_funcs.c`; reproduced on 18.7), the setting dies with its single-statement implicit transaction, and subsequent DDL in later statements runs with `lock_timeout = 0` (unbounded wait).
> Exception: several statements sent as one simple-query string, such as `psql -c "SET LOCAL lock_timeout = '2s'; ALTER TABLE ..."`, run as an implicit transaction block, and there `SET LOCAL` does take effect (verified on 18.7 with `SHOW lock_timeout` returning `2s`).
> Fix: Always enclose migration commands in an explicit transaction block (`BEGIN; SET LOCAL lock_timeout = '2s'; ALTER TABLE ...; COMMIT;`), or confirm that Alembic wraps the migration in a transaction (`PostgresqlImpl.transactional_ddl = True` in alembic 1.20.1 alembic/ddl/postgresql.py, unless `context.configure(transactional_ddl=False)` overrides it).

> [!warning] Pitfall 3: Setting `statement_timeout` but neglecting `lock_timeout`
> Trigger: Relying on a global `statement_timeout = '30s'` to protect against hung migrations without setting `lock_timeout`.
> Symptom: The DDL waits for 30 seconds in the lock queue before timing out; a 30-second lock queue completely starves application connection pools, crashing the API for half a minute on every failed deploy.
> Fix: Set `lock_timeout` to 1 or 2 seconds, which is an order of magnitude smaller than `statement_timeout`; `lock_timeout` aborts the wait before connection pools exhaust.

> [!warning] Pitfall 4: Session pollution in connection pools when using `SET` instead of `SET LOCAL`
> Trigger: Issuing `SET lock_timeout = '2s';` without `LOCAL` over a pooled connection (e.g. through PgBouncer in transaction mode or a shared application connection pool).
> Symptom: Subsequent application queries checked out on that connection inherit the 2-second lock timeout, unexpectedly terminating complex business transactions or reporting queries with `55P03`.
> Fix: Use `SET LOCAL` so the parameter automatically resets at transaction boundary; PgBouncer does not clean up for you, because `server_reset_query` (default `DISCARD ALL`) runs only in session pooling unless `server_reset_query_always = 1` (PgBouncer configuration documentation); for application-wide timeouts behind transaction pooling, set them on the database role (`ALTER ROLE ... SET lock_timeout`), as the strong_migrations README also advises.

> [!warning] Pitfall 5: Terminating the waiting migration during an outage instead of the root blocker
> Trigger: Seeing hundreds of blocked queries in `pg_stat_activity` and killing the waiting `ALTER TABLE` process (`SELECT pg_cancel_backend(ddl_pid)`).
> Symptom: The lock queue temporarily drains, but the root cause - an unindexed reporting query or an abandoned `idle in transaction` session holding `ACCESS SHARE` - continues running and blocks the next deploy attempt.
> Fix: Query `pg_blocking_pids()` to identify the root transaction at the head of the dependency graph; terminate the root blocker session or enforce global `idle_in_transaction_session_timeout = '60s'`.

> [!warning] Pitfall 6: Failing to implement backoff retries when DDL times out
> Trigger: Setting `lock_timeout = '2s'` in CI/CD without automated retry logic.
> Symptom: Deployments fail frequently during peak traffic hours because the DDL correctly aborts after 2 seconds, requiring manual engineer intervention and blocking releases.
> Fix: Wrap the migration command in an automated retry loop with exponential backoff and randomized jitter (e.g. retry 5 times with intervals of 5s, 10s, 20s, 40s) to catch quiet traffic windows automatically.

## Security and robustness

From a security perspective, lock queue head-of-line blocking is an asymmetric Denial of Service (DoS) attack vector classified under CWE-400 (Uncontrolled Resource Consumption) and OWASP API Security Top 10 API4:2023 (Unrestricted Resource Consumption).

### Threat Model: Unprivileged Resource Starvation

Consider a multi-tenant or role-based API where standard authenticated users can execute reporting queries (e.g. `GET /api/v1/analytics/export?range=year`).
If the analytics query is executed against the operational primary database without a strict `statement_timeout`, an attacker or unoptimized client can initiate a long-running query that scans millions of rows, holding `ACCESS SHARE` on the `orders` or `users` table for several minutes.
When a platform administrator or automated deployment pipeline runs a routine schema migration (`ACCESS EXCLUSIVE`), the migration queues behind the user's analytical query.
The attacker's single unprivileged read request indirectly halts all high-privilege transactional traffic across the entire enterprise.

### Defense in Depth and Boundary Enforcement

1. Physical Database Workload Segregation:
Analytical queries, customer data exports, and batch reporting jobs must never execute against the primary read-write OLTP database cluster.
Route all read-heavy reporting queries to dedicated read replicas using streaming replication.
Replicas keep long readers out of the primary's lock queue, but they do not make the problem vanish.
The primary WAL-logs every `AccessExclusiveLock` (`xl_standby_lock` in `src/include/storage/lockdefs.h`), the standby replays it, and a long replica query that holds `ACCESS SHARE` on the table stalls replay until `max_standby_streaming_delay` (default 30 s) expires and the standby cancels it, so a migration still costs replica lag or canceled replica queries.

2. Enforcing Session Invariants:
Configure strict session and statement boundaries, scoped so they do not hit every session:
- `idle_in_transaction_session_timeout = '30s'`: Prevents abandoned connections (such as application threads that crashed or were killed before issuing `COMMIT` or `ROLLBACK`) from indefinitely holding table locks; this one can be set in `postgresql.conf`.
- `statement_timeout = '15s'`: Enforces an upper bound on any single OLTP statement; set it on the API role (`ALTER ROLE api SET statement_timeout = '15s'`), because the documentation says "Setting statement_timeout in postgresql.conf is not recommended because it would affect all sessions" (PostgreSQL 18 Section 19.11.1).
- `lock_timeout = '5s'`: A backstop against unbounded lock waits for the API role, set the same way; the documentation carries the same warning against setting `lock_timeout` in `postgresql.conf`.

3. Automated Migration CI Linting:
Enforce automated linting of database migration files in continuous integration pipelines.
`squawk` has a `require-lock-timeout` rule that flags DDL in a migration file that does not configure a `lock_timeout` first (its replacement for the deprecated `require-timeout-settings`).
`strong_migrations` (Rails) takes a different route: it lets the team configure `StrongMigrations.lock_timeout` (README example `10.seconds`) and experimental `lock_timeout_retries` and applies them to migrations, rather than failing a migration that lacks them.

## The principal's view

A staff-plus engineer views schema migrations not as database scripts, but as distributed state machine transitions executed across an active network of concurrent readers and writers.

### The Architectural Trade-Off: Fairness vs. Availability

PostgreSQL's lock queue architecture prioritizes fairness and serializability over uncoordinated availability.
By choosing fair FIFO queueing with `waitMask` checks, the database engine deliberately chooses to stall readers rather than starve exclusive writers.
In an OLTP system processing hundreds of transactions per second, this design guarantees that structural schema evolution can eventually complete without requiring the system to be manually drained.
However, in high-throughput API architectures, this trade-off creates an extreme vulnerability: the database's definition of fairness conflicts with the API's operational requirement for bounded latency.

The principal engineer resolves this tension by shifting the burden of fairness from the database kernel to the deployment orchestrator.
By configuring an aggressive `lock_timeout = '2s'`, we tell the database: "Do not enforce fairness at the expense of our latency budget."
"If you cannot grant the lock within two seconds, fail the migration and let the application continue serving traffic."
The deployment orchestrator then retries the operation during traffic lulls, or utilizes an expand-and-contract pattern across multiple progressive deployments.

### Organizational Policies and Guardrails

To eliminate migration-induced outages across large engineering organizations:
1. Ban DDL execution from personal developer workstations or manual SSH bastions; all schema changes must run through automated CD pipelines with verified timeouts.
2. Establish a mandatory architectural standard: every schema change must be backward-compatible with the currently running application code (expand-and-contract).
3. Require automated pre-flight checks: before acquiring locks, the migration runner queries `pg_stat_activity` for active queries exceeding 5 seconds on the target table and aborts early if blockers are present.
4. When a change would rewrite a table of several hundred gigabytes, move from in-place DDL to a shadow-table tool such as `pg-osc` (`pg-online-schema-change`), which copies rows into a shadow table and replays changes from trigger-fed audit rows.
It shrinks but does not remove the lock: its README says it "will acquire `ACCESS EXCLUSIVE` lock on the parent table twice" (trigger and shadow-table setup, then the swap), and it offers `--kill-backends` to clear competitors, so it still needs the same timeout discipline; `gh-ost` is the MySQL-only counterpart.

## Interview questions

> [!question] L5: Explain why a `SELECT` query can be blocked by another `SELECT` query in PostgreSQL during a deployment.
>
> > [!success]- Answer
> > In PostgreSQL, two `SELECT` queries both request `ACCESS SHARE` locks and never conflict with each other directly.
> > However, if an intermediate DDL migration (`ALTER TABLE`) requests an `ACCESS EXCLUSIVE` lock while the first `SELECT` is running, the migration enters the table's lock wait queue.
> > PostgreSQL's lock manager enforces fair queueing by checking `waitMask`; when the second `SELECT` arrives, it detects the waiting `ACCESS EXCLUSIVE` lock in the queue and is forced to wait behind it to prevent writer starvation.
> >
> > Follow-up: What parameter would you configure in the migration transaction to prevent this blocking cascade?

> [!question] L6: Predict the output: Given the sequence below, what happens to Session 3, and when does it complete?
> ```sql
> -- Session 1:
> BEGIN; SELECT * FROM orders WHERE status = 'pending'; -- Holds ACCESS SHARE
>
> -- Session 2 (100ms later):
> BEGIN; SET LOCAL lock_timeout = '3s';
> ALTER TABLE orders ADD COLUMN internal_notes TEXT; -- Requests ACCESS EXCLUSIVE
>
> -- Session 3 (200ms later):
> SELECT count(*) FROM orders; -- Requests ACCESS SHARE
> ```
>
> > [!success]- Answer
> > Session 2 requests `ACCESS EXCLUSIVE` and blocks behind Session 1, placing `ACCESS EXCLUSIVE` into the `orders` relation's `waitMask`.
> > Session 3 arrives 100 milliseconds later requesting `ACCESS SHARE`; because `ACCESS SHARE` conflicts with the `waitMask` set by Session 2, Session 3 is queued behind Session 2.
> > After 3.0 seconds of waiting (about 3.1 s into the timeline), Session 2's `lock_timeout` expires; PostgreSQL fails Session 2's statement with SQLSTATE `55P03` (`canceling statement due to lock timeout`) and aborts its transaction, which stays in the aborted state until the client sends `ROLLBACK`.
> > Session 2 is unlinked from the wait queue by `RemoveFromWaitQueue`, which runs `ProcLockWakeup`; Session 3 is immediately granted its `ACCESS SHARE` lock and finishes while Session 1 is still open.
> > The same sequence with a `2s` timeout on PostgreSQL 18.7 had the late `SELECT` wait 1799 ms and return the moment the `ALTER TABLE` failed at 2002 ms.
> >
> > Follow-up: What would happen to Session 3 if Session 2 had not specified `SET LOCAL lock_timeout`?

> [!question] L6: Debug this API: An API service using SQLAlchemy with `pool_size=10` and `max_overflow=5` crashes with `QueuePool limit of size 10 overflow 5 reached` during a midnight deployment. The migration script was a single `ALTER TABLE users ADD COLUMN bio VARCHAR(255);`. How do you diagnose and fix this?
>
> > [!success]- Answer
> > Query `pg_stat_activity` joining on `pg_blocking_pids()` to identify the lock dependency tree.
> > You will find a long-running transaction or an abandoned `idle in transaction` session holding `ACCESS SHARE` on `users`, which prevented the `ALTER TABLE` from acquiring `ACCESS EXCLUSIVE`.
> > Every incoming user request hitting `/users` checked out a connection from `QueuePool` and blocked waiting in PostgreSQL's lock queue behind the migration, exhausting all 15 pool slots within seconds.
> > Fix the immediate incident by terminating the root blocker session using `SELECT pg_terminate_backend(pid);`.
> > Prevent recurrence by adding `SET LOCAL lock_timeout = '2s'` to the migration script and configuring `idle_in_transaction_session_timeout = '60s'` globally.
> >
> > Follow-up: Why did adding a nullable column with no default still require an `ACCESS EXCLUSIVE` lock?

> [!question] L6: Explain the difference between `lock_timeout` and `statement_timeout`. What happens if `statement_timeout` is shorter than `lock_timeout`?
>
> > [!success]- Answer
> > `lock_timeout` limits only the time a statement spends waiting in the lock manager queue to acquire table or row locks.
> > `statement_timeout` limits the total execution time of the statement from the moment the server receives the query until execution completes, including both lock wait time and physical query execution time.
> > If `statement_timeout` is nonzero and no longer than `lock_timeout`, the statement timeout always triggers first, rendering `lock_timeout` ineffective; the documentation calls setting `lock_timeout` "to the same or larger value" "rather pointless" (PostgreSQL 18 Section 19.11.1).
> > For migrations, `lock_timeout` should be set to 1-2 seconds while `statement_timeout` is set to several minutes to allow safe, quick lock acquisition followed by schema validation.
> >
> > Follow-up: Which error SQLSTATE is raised if `lock_timeout` and `statement_timeout` expire at the exact same millisecond?

> [!question] L7: Why does PostgreSQL use a FIFO wait queue with a `waitMask` instead of allowing readers to jump ahead of waiting exclusive locks? What are the distributed systems trade-offs?
>
> > [!success]- Answer
> > If PostgreSQL permitted readers to jump ahead of waiting exclusive locks because readers do not conflict with active readers, high-throughput OLTP systems would experience indefinite writer starvation.
> > A table handling hundreds of read queries per second would almost never experience a window where active readers drop to zero, permanently blocking DDL and `VACUUM FULL` (plain `VACUUM` takes `SHARE UPDATE EXCLUSIVE`, which readers do not block).
> > The trade-off is choosing writer fairness and forward progress over read availability, introducing head-of-line blocking where a single blocked writer halts all subsequent readers.
> > It is the classic writer-preferring readers-writer lock trade-off: starvation-freedom for the exclusive party, paid for with head-of-line latency for everyone queued behind it.
> >
> > Follow-up: How do modern distributed databases (e.g. CockroachDB, Spanner) handle schema changes without table-level `ACCESS EXCLUSIVE` lock convoys?

> [!question] L7: Design an automated zero-downtime migration pipeline for an engineering organization executing 50 deploys a day across 100 microservices.
>
> > [!success]- Answer
> > The pipeline must enforce four mandatory architectural gates:
> > First, a CI static analysis gate (using `squawk` rules such as `require-lock-timeout`, or AST parsing) that rejects any migration adding unindexed foreign keys, non-concurrent indexes, or DDL lacking explicit lock timeouts.
> > Second, an automated migration runner wrapper that wraps every DDL transaction in `BEGIN; SET LOCAL lock_timeout = '2s'; <ddl>; COMMIT;` with an exponential-backoff retry loop of up to 5 attempts with randomized jitter.
> > Third, a pre-flight probe that queries `pg_stat_activity` for active queries running longer than 5 seconds on the target table, automatically pausing the deployment until blockers clear.
> > Fourth, strict separation of schema changes into two decoupled deployments using the expand-and-contract pattern: version N deploys the nullable new column, and version N+1 deploys application code utilizing it.
> >
> > Follow-up: How do you handle schema migrations that require backfilling data into millions of existing rows without causing replication lag or locking?

> [!question] L5: What happens if an engineer sets `SET lock_timeout = '2s';` instead of `SET LOCAL lock_timeout = '2s';` when using PgBouncer in transaction pooling mode?
>
> > [!success]- Answer
> > `SET lock_timeout` without the `LOCAL` keyword modifies the session-level setting on the underlying physical server connection.
> > In PgBouncer transaction pooling mode, server connections are returned to the pool as soon as a transaction ends and reassigned to completely different clients.
> > The modified `lock_timeout = '2s'` persists on that physical connection, polluting future transactions executed by other services on that connection.
> > Subsequent transactions that legitimately need to wait longer than 2 seconds for locks will unexpectedly abort with error `55P03`.
> >
> > Follow-up: How does `DISCARD ALL` or `server_reset_query` in PgBouncer protect against session setting leaks?

> [!question] L6: Explain why adding an index concurrently (`CREATE INDEX CONCURRENTLY`) does not cause an `ACCESS EXCLUSIVE` lock convoy, and why it cannot run inside an explicit transaction block.
>
> > [!success]- Answer
> > `CREATE INDEX CONCURRENTLY` acquires only `SHARE UPDATE EXCLUSIVE` locks instead of `SHARE` locks (the `lockdefs.h` comment on `ShareUpdateExclusiveLock` lists it), allowing concurrent `INSERT`, `UPDATE`, `DELETE`, and `SELECT` operations to proceed normally without blocking.
> > It runs in three transactions: the index is entered as an invalid index in the system catalogs in one transaction, then two table scans occur in two more transactions (build, then catch-up validation), with waits for older transactions between phases (PostgreSQL 18 `sql-createindex` documentation).
> > Because it must wait for old transactions to finish between phases and commit intermediate states, PostgreSQL prohibits `CREATE INDEX CONCURRENTLY` from running inside a user transaction block (`BEGIN ... COMMIT`).
> > In Alembic, concurrent index creation must be wrapped inside an `autocommit_block()` to prevent Alembic from wrapping it in a transaction.
> >
> > Follow-up: What happens to a concurrent index if the process is terminated mid-build, and how do you recover?

## Related

Prerequisites: [[Case-Study-CDN-Cache-Leak-of-Authenticated-PII-Responses]]

Next: [[Case-Study-Double-Spend-Race-Condition-from-Non-Atomic-Idempotency-and-Read-Committed]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/06-SQL-and-SQLAlchemy]], [[Case-Study-Connection-Pool-Exhaustion-from-Holding-DB-Sessions-Across-Slow-Outbound-HTTP-Calls]], [[Case-Study-Cascading-Retry-Storms-and-Metastable-Overload-Collapse]], [[Zero-Downtime-Schema-Migrations-Expand-Contract-and-Lock-Timeouts]], [[Sizing-Connection-Pools-Across-Workers-Pods-and-PgBouncer-Transaction-Mode]], [[Preventing-and-Recovering-from-Database-Deadlocks-in-API-Transactions]], [[Async-PostgreSQL-Drivers-Compared-Asyncpg-vs-Psycopg-3]], [[Graceful-Shutdown-SIGTERM-Drain-Windows-and-Kubernetes-PreStop-Hooks]]

- Lab: `labs/tests/f24_api_failure_case_studies/test_case_study_database_migration_access_exclusive_lock_convoy_taking_down_an_api.py`

## Further reading

- RFC 9110 HTTP Semantics (Sections 15.6.3 and 15.6.5): Official definitions and requirements for HTTP 502 Bad Gateway and HTTP 504 Gateway Timeout status codes.
- PostgreSQL Documentation Section 13.3.1 (Explicit Locking - Table-Level Locks): Complete specification of the eight table-level lock modes and their 64-cell conflict matrix.
- PostgreSQL Documentation Section 19.11.1 (Client Connection Defaults - Statement Behavior): Specification of `lock_timeout`, `statement_timeout`, and `idle_in_transaction_session_timeout`.
- PostgreSQL Source `src/backend/storage/lmgr/lock.c`: Kernel lock acquisition engine (`LockAcquireExtended`) and conflict table definitions (`LockConflicts[]`).
- PostgreSQL Source `src/backend/storage/lmgr/proc.c`: Kernel process wait queue mechanics, queue insertion (`JoinWaitQueue`), and FIFO wakeups (`ProcLockWakeup`).
- PostgreSQL 11 Release Notes: Architectural documentation of the table rewrite elimination for `ADD COLUMN` with constant defaults via `atthasmissing`.
- GoCardless Engineering (Chris Sinjakli): "Zero-downtime Postgres migrations - the hard parts": Canonical postmortem detailing the parent-table foreign key lock convoy outage.
- GitLab Migration Style Guide: The `with_lock_retries` helper, its default use in transactional migrations, and its 50-iteration `lock_timeout` retry schedule.
- PgBouncer configuration (`server_reset_query`, `server_reset_query_always`): Why transaction pooling does not reset session-level `SET` values.
- squawk `require-lock-timeout`: A migration linter rule that fails DDL lacking a `lock_timeout`.
