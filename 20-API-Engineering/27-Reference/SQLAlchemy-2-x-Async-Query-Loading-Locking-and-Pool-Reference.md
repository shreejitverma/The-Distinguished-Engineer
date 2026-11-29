---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/doc/build/core/pooling.rst"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/doc/build/core/pooling.rst"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/doc/build/orm/extensions/asyncio.rst"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/doc/build/orm/queryguide/relationships.rst"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/doc/build/orm/queryguide/select.rst"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/doc/build/core/connections.rst"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/doc/build/changelog/migration_21.rst"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/doc/build/orm/session_transaction.rst"
  - "https://raw.githubusercontent.com/wiki/brettwooldridge/HikariCP/About-Pool-Sizing.md"
  - "https://www.postgresql.org/docs/current/runtime-config-connection.html"
  - "https://www.postgresql.org/docs/current/explicit-locking.html"
  - "https://www.postgresql.org/docs/current/sql-select.html"
  - "https://www.postgresql.org/docs/current/transaction-iso.html"
  - "https://www.pgbouncer.org/config.html"
  - "https://www.postgresql.org/docs/current/datatype-character.html"
  - "https://www.sqlite.org/faq.html"
  - "https://raw.githubusercontent.com/sqlalchemy/alembic/rel_1_20_1/alembic/runtime/environment.py"
  - "https://raw.githubusercontent.com/sqlalchemy/alembic/rel_1_20_1/alembic/templates/async/env.py"
  - "https://raw.githubusercontent.com/sqlalchemy/alembic/rel_1_20_1/alembic/command.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/orm/strategies.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/orm/strategy_options.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/orm/session.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/dialects/postgresql/base.py"
---

# SQLAlchemy 2.x (2.1.8 / 2.0.57) and Alembic (1.20.1) Reference: select() Patterns, Relationship Loaders, Isolation/Lock Modes, and Pool Sizing Formulas

> [!summary] Claim
> Four knobs decide whether an async SQLAlchemy API is correct under load: which terminal `Result` method you call, which loader option names each relationship, which isolation and lock clause the statement carries, and whether `pool_size + max_overflow` multiplied by every worker fits under the database's connection budget; this sheet states each knob's default, its failure mode, and the lab that proves it.

Part of [Reference](README.md) in [API Engineering](../README.md).

Scope: this is a lookup sheet, not a tutorial.
Each row names the mechanism, the number, and the sibling note that explains the internals.
Everything marked "lab" ran in `labs/src/api_labs/f27_reference/sqlalchemy_reference.py` against SQLAlchemy `2.1.8`, Alembic `1.20.1`, `aiosqlite` `0.22.1`, and `asyncpg` `0.32.0` (as of 2026-11).

## TL;DR

- Mechanism: a request runs `select()` on an `AsyncSession`, loader options decide how many statements the rows cost, the dialect renders an optional lock clause, the `Connection` is drawn from an `AsyncAdaptedQueuePool` with a hard ceiling of `pool_size + max_overflow`, and Alembic owns the schema the statements run against.
- Contract rule: name every relationship the response serializes in the statement (`selectinload` for collections, `joinedload` for many-to-one), set `isolation_level` and `with_for_update` explicitly on the statements that need them, and prove the fleet ceiling `pods x workers x (pool_size + max_overflow)` is below `max_connections` minus the reserved slots.
- Trap: `with_for_update()` compiles to nothing on SQLite and SQL Server, `Result.scalar()` and `Result.first()` silently discard extra rows, `joinedload` on a collection raises until `.unique()`, and the default pool (`5 + 10 = 15` per process) multiplies past PostgreSQL's default `max_connections` of about `100` with four pods of four workers (lab: `240 > 97`).
- Portability fact: the same code is not portable across drivers, because `postgresql+asyncpg` rejects `READ UNCOMMITTED` that `postgresql+psycopg` accepts, MySQL renders `read=True` as `LOCK IN SHARE MODE` unless the server is `>= 8.0.1`, and SQLAlchemy `2.1` moves several defaults (Python `>= 3.11`, `greenlet` behind `sqlalchemy[asyncio]`, session-level `execution_options`).
- When not to use it: a lock-heavy queue or ledger belongs on a real PostgreSQL test fixture, not on `aiosqlite`; this lab proves compiled text and pool arithmetic, not server lock behavior.

## Mental model

```mermaid
flowchart TD
    H["handler: select() + loader options"] --> S["AsyncSession.execute / scalars / stream"]
    S --> L{"lock or isolation set?"}
    L -->|"with_for_update(...)"| D["dialect renders FOR UPDATE / FOR SHARE<br/>or silently nothing"]
    L -->|"isolation_level option"| I["dialect set_isolation_level()<br/>before the first statement"]
    D --> P["pool checkout"]
    I --> P
    P -->|"idle conn"| C["connection, pre-ping if enabled"]
    P -->|"all pool_size busy"| O["overflow up to max_overflow"]
    O -->|"limit reached"| T["wait pool_timeout then TimeoutError"]
    C --> DB[("database: max_connections budget")]
    O --> DB
    M["Alembic: env.py + versions/"] -->|"upgrade head"| DB
```

The handler builds a statement; the session executes it on a connection it borrows from the pool at first use and returns at commit or rollback.
The lock clause and the isolation level are decided before the first statement of the transaction, and the dialect, not SQLAlchemy, decides whether the clause exists in the SQL at all.
The pool is a counter: connections are created lazily up to `pool_size + max_overflow`, and the next request waits `pool_timeout` seconds before raising `sqlalchemy.exc.TimeoutError`.
Alembic connects with its own engine (the async template uses `NullPool`) and changes the schema out of band, so the migration state and the running pool can disagree during a rollout.

## How it works

### `select()` patterns and what the terminal call does

`AsyncSession.execute()` returns a buffered `Result` (lab: `ChunkedIteratorResult`); `AsyncSession.scalars()` returns a `ScalarResult`; `AsyncSession.stream()` returns an `AsyncResult` and `stream_scalars()` an `AsyncScalarResult`, both over a live cursor opened with `stream_results=True` (sqlalchemy 2.1.8 `lib/sqlalchemy/ext/asyncio/session.py`, `AsyncSession.execute`, `scalars`, `stream`, `stream_scalars`, `_STREAM_OPTIONS`).
The terminal method decides what happens to rows you did not ask for.
The lab runs each method over 0, 1, and 3 matching rows:

| Call | 3 rows | 0 rows | Mechanism |
|---|---|---|---|
| `scalars().all()` | all values | `[]` | Plain fetch of column 0. |
| `scalar()` | first value, rest discarded | `None` | "No validation is performed to test if additional rows remain" and the result is closed (sqlalchemy 2.1.8 `lib/sqlalchemy/engine/result.py`, `Result.scalar`). |
| `scalar_one()` | `MultipleResultsFound` | `NoResultFound` | Strict single-row fetch. |
| `scalar_one_or_none()` | `MultipleResultsFound` | `None` | Strict at most one row. |
| `first()` | first row, rest discarded | `None` | "Closes the result set and discards remaining rows", and unlike legacy `Query.first()` "no limit is applied" to the SQL (`Result.first`). |
| `one()` | `MultipleResultsFound` | `NoResultFound` | Strict single row. |
| `one_or_none()` | `MultipleResultsFound` | `None` | Strict at most one row. |
| `mappings().first()` | `{'name': 'a1'}` | `None` | Row as a mapping. |
| `scalars().unique().all()` | de-duplicated | `[]` | Required after `joinedload` on a collection. |

So `first()` on an unlimited statement ships every row to the process and drops all but one; add `.limit(1)` yourself when the table is large.
`Session.get(entity, pk, with_for_update=..., populate_existing=...)` is the primary-key shortcut and also accepts a lock (sqlalchemy 2.1.8 `lib/sqlalchemy/orm/session.py`, `Session.get`); `AsyncSession.get_one` raises `NoResultFound` instead of returning `None` (lab probe, `ext/asyncio/session.py`, `AsyncSession.get_one`).

The lab executes this catalog against `aiosqlite` and records the compiled SQLite text (seed: 3 authors, 9 books of 100, 200, 300 pages):

| Pattern | Core spelling | Compiled text (SQLite) | Rows |
|---|---|---|---|
| IN list | `select(Book.title).where(Book.id.in_([10, 11, 99]))` | `WHERE ref_book.id IN (__[POSTCOMPILE_id_1])` (expanding parameter) | 2 |
| Equality shortcut | `select(Author).filter_by(name="a1")` | `WHERE ref_author.name = ?` | 1 |
| Explicit join | `select(Author.name, Book.title).join_from(Author, Book).where(Book.pages >= 300)` | `FROM ref_author JOIN ref_book ON ref_author.id = ref_book.author_id` | 3 |
| Outer join, group, having | `.outerjoin(Author.books).group_by(Author.id).having(func.count(Book.id) >= 3)` | `LEFT OUTER JOIN ref_book ... GROUP BY ref_author.id HAVING count(ref_book.id) >= ?` | 3 |
| Correlated `EXISTS` | `where(exists().where(Book.author_id == Author.id, Book.pages > 250))` | `WHERE EXISTS (SELECT * FROM ref_book WHERE ...)` | 3 |
| Scalar subquery | `select(func.count(Book.id)).where(...).correlate(Author).scalar_subquery()` | `(SELECT count(ref_book.id) AS count_1 FROM ref_book WHERE ...) AS anon_1` | 3 |
| CTE | `select(...).group_by(Book.author_id).cte()` | `WITH anon_1 AS (SELECT ref_book.author_id AS author_id, sum(ref_book.pages) AS total ...)` | 3 |
| Self join | `aliased(Book)` joined on `Book.id < other.id` | `JOIN ref_book AS ref_book_1 ON ... AND ref_book.id < ref_book_1.id` | 3 |
| Stable paging | `order_by(Book.id).limit(2).offset(2)` | `ORDER BY ref_book.id LIMIT ? OFFSET ?` | 2 |
| Distinct | `select(Book.pages).distinct()` | `SELECT DISTINCT ref_book.pages` | 3 |
| Set union | `union_all(select(Author.name), select(literal("tail")))` | `... UNION ALL SELECT ? AS anon_1` | 4 |
| Count | `select(func.count()).select_from(Book)` | `SELECT count(*) AS count_1 FROM ref_book` | 1 |

DML with `RETURNING` works on SQLite `>= 3.35` (the dialect turns `insert_returning`, `update_returning`, and `delete_returning` off below `(3, 35)`, sqlalchemy 2.1.8 `lib/sqlalchemy/dialects/sqlite/base.py`, `SQLiteDialect.__init__`) and PostgreSQL: the lab's `insert(...).returning(Book.id)` returns `[900]`, `update(...).values(pages=Book.pages + 1).returning(...)` returns `[10, 20, 30, 900]`, `delete(...).returning(...)` returns `[30, 31, 32]`, and `rollback()` restores the count to 9.
Bulk and upsert forms (`insert().on_conflict_do_update`, `insertmanyvalues` batching) are in [[High-Throughput-Bulk-Writes-Upserts-and-RETURNING-in-SQLAlchemy-2-x]].
The Core-versus-ORM split behind `select(Author)` versus `select(Author.name)` is in [[SQLAlchemy-2-x-Architecture-Core-vs-ORM-Engine-and-Unified-Select]].

`yield_per` and `stream_results` are execution options, not statement clauses: set them with `.execution_options(yield_per=N)` and iterate an `AsyncResult` from `stream()` (sqlalchemy 2.1.8 `doc/build/core/connections.rst`, "Streaming with a fixed buffer via yield_per").
`yield_per` refuses `joinedload` on a collection and `subqueryload` with `InvalidRequestError("Can't use yield_per with eager loaders that require uniquing or row buffering, ...")` (sqlalchemy 2.1.8 `lib/sqlalchemy/orm/loading.py`, `instances`); [[Eliminating-N-Plus-1-Queries-Selectinload-Joinedload-Subqueryload-and-Raiseload]] explains why.

### Relationship loaders: statements per query

`relationship(lazy=...)` accepts `"select"` (default), `"joined"`, `"selectin"`, `"subquery"`, `"raise"`, `"raise_on_sql"`, `"noload"`, `"immediate"`, `"write_only"`, and `"dynamic"` (sqlalchemy 2.1.8 `lib/sqlalchemy/orm/relationships.py`, `_LazyLoadArgumentType`).
The per-statement options are `selectinload`, `joinedload`, `subqueryload`, `lazyload`, `immediateload`, `noload`, `raiseload`, `contains_eager`, `defaultload`, `load_only`, `defer`, `undefer`, and `with_expression` (sqlalchemy 2.1.8 `lib/sqlalchemy/orm/strategy_options.py`).
The lab loads 3 authors with 3 books each under every strategy on an `AsyncSession` and counts `SELECT` statements at the cursor:

| Option | `SELECT`s | Books seen | Why |
|---|---|---|---|
| none (default `lazy="select"`) | 1 | `StatementError` wrapping `MissingGreenlet` | Attribute access outside `greenlet_spawn` cannot emit IO. |
| `selectinload(Author.books)` | 2 | 9 | Post-load `WHERE author_id IN (...)`, chunked. |
| `joinedload(Author.books)` + `.unique()` | 1 | 9 | `LEFT OUTER JOIN`; rows are parents x children. |
| `subqueryload(Author.books)` | 2 | 9 | Child query joins to the parent query as a subquery. |
| `immediateload(Author.books)` | 4 | 9 | One lazy load per parent, issued eagerly: `1 + N`. |
| `raiseload(Author.books)` | 1 | `InvalidRequestError` | Fails loudly instead of loading. |
| `await author.awaitable_attrs.books` per author | 4 | 9 | Explicit lazy load per parent: `1 + N`. |

The strategy classes and their SQL shapes are `_SelectInLoader`, `_JoinedLoader`, `_SubqueryLoader`, `_ImmediateLoader`, `_LazyLoader`, and `_NoLoader` in `lib/sqlalchemy/orm/strategies.py` (sqlalchemy 2.1.8); `_SelectInLoader._chunksize = 500` splits the `IN` list.
Two 2.1 details the lab pins: `selectinload(Author.books, chunksize=2)` over 3 parents costs 3 statements (`1 + ceil(3 / 2)`) and `chunksize=1` costs 4, against 2 at the default `500`; and `chunksize` is marked `versionadded:: 2.1.0b3` in the docstring of `_AbstractLoad.selectinload` (sqlalchemy 2.1.8 `lib/sqlalchemy/orm/strategy_options.py`), and the `rel_2_0_57` file has no `chunksize` at all.
`joinedload` on a collection without `.unique()` raises `InvalidRequestError`, whose text starts "The unique() method must be invoked on this Result, as it contains results that include joined eager loads against collections" (lab).
The docs' selection rule: `selectinload` for one-to-many and many-to-many, `joinedload` for many-to-one, and for many-to-one `immediateload` only when there are very few distinct related values, because it fetches an object already in the `Session` without SQL (sqlalchemy 2.1.8 `doc/build/orm/queryguide/relationships.rst`, "What Kind of Loading to Use ?").
Wildcards: `joinedload`, `subqueryload`, `lazyload`, `selectinload`, and `raiseload` accept `"*"`, which overrides the mapping's `lazy` for every relationship except `write_only` and `dynamic`, and never overrides an option named explicitly in the same statement (same file, "Wildcard Loading Strategies").
Internals, `raiseload` coverage gaps, and the 2.0 versus 2.1 class renames are in [[Eliminating-N-Plus-1-Queries-Selectinload-Joinedload-Subqueryload-and-Raiseload]]; the greenlet bridge behind `MissingGreenlet` is in [[Async-SQLAlchemy-Under-the-Hood-Greenlet-Bridge-and-MissingGreenlet]].

The async-specific rules in one place (sqlalchemy 2.1.8 `doc/build/orm/extensions/asyncio.rst`):
- `AsyncSession` is "a mutable, stateful object which represents a single, stateful database transaction in progress", so use one per task, never one shared across `asyncio.gather()` (`asyncio_concurrency`); the failure mode is in [[Why-Sharing-an-AsyncSession-Across-Concurrent-Tasks-Corrupts-State]].
- Build sessions with `async_sessionmaker(engine, expire_on_commit=False)` so attributes stay readable after `commit()` without an implicit refresh.
- Mix in `AsyncAttrs` and use `await obj.awaitable_attrs.name` for an explicit lazy load, or `await session.run_sync(fn)` to run synchronous ORM code.
- Call `await engine.dispose()` before an `AsyncEngine` is reused on a different event loop, or the default pool raises `RuntimeError` ("got Future attached to a different loop"); if one engine must serve several loops use `poolclass=NullPool` (`asyncio.rst`, "Using multiple asyncio event loops").

### Isolation levels

`isolation_level` can be set on the engine, per engine copy via `engine.execution_options(...)`, per connection, or (2.1) per session; each scope is applied before the first statement of a transaction (lab).
It cannot be set per statement: `conn.execute(select(...).execution_options(isolation_level="SERIALIZABLE"))` raises `ArgumentError: 'isolation_level' execution option may only be specified on Connection.execution_options(), or per-engine using the isolation_level argument to create_engine().` (lab probe).
The values a dialect accepts come from `Dialect.get_isolation_level_values()`; the lab reads them without connecting:

| Dialect and driver | Accepted `isolation_level` values (lab) | Note |
|---|---|---|
| `postgresql+asyncpg` | `AUTOCOMMIT`, `READ COMMITTED`, `REPEATABLE READ`, `SERIALIZABLE` | No `READ UNCOMMITTED`: the lookup lists four values (sqlalchemy 2.1.8 `lib/sqlalchemy/dialects/postgresql/asyncpg.py`, `PGDialect_asyncpg._isolation_lookup`). |
| `postgresql+psycopg` | the same four plus `READ UNCOMMITTED` | PostgreSQL's Read Uncommitted mode behaves like Read Committed (PostgreSQL docs, "Transaction Isolation"). |
| `mysql` | `AUTOCOMMIT`, `READ COMMITTED`, `READ UNCOMMITTED`, `REPEATABLE READ`, `SERIALIZABLE` | `SET SESSION TRANSACTION ISOLATION LEVEL` (sqlalchemy 2.1.8 `lib/sqlalchemy/dialects/mysql/base.py`, `MySQLDialect.set_isolation_level`). |
| `mssql` | the five plus `SNAPSHOT` | `SET TRANSACTION ISOLATION LEVEL`, plus a commit after `SNAPSHOT` (`lib/sqlalchemy/dialects/mssql/base.py`, `MSDialect.set_isolation_level`). |
| `sqlite+aiosqlite` | `AUTOCOMMIT`, `READ UNCOMMITTED`, `SERIALIZABLE` | `REPEATABLE READ` raises `ArgumentError`. |

Scopes and their observed effects, all on a file-backed `aiosqlite` database:
- Default read-back is `SERIALIZABLE`; `engine.execution_options(isolation_level="READ UNCOMMITTED")` reads back `READ UNCOMMITTED`.
- A session-level option, `async_sessionmaker(engine, execution_options={"isolation_level": "READ UNCOMMITTED"})`, reaches the connection when the session first procures it; the 2.1 migration notes list `Session.execution_options` as new in 2.1 (sqlalchemy 2.1.8 `doc/build/changelog/migration_21.rst`, "Session-level execution options added"), and `2.0.57` does not have it.
- An unsupported value raises `ArgumentError: Invalid value 'REPEATABLE READ' for isolation_level. Valid isolation levels for 'sqlite' are READ UNCOMMITTED, SERIALIZABLE, AUTOCOMMIT`, and in this lab the checkout that preceded the error was left un-checked-in until garbage collection, which emitted an `SAWarning` ("The garbage collector is trying to clean up non-checked-in connection", sqlalchemy 2.1.8 `lib/sqlalchemy/pool/base.py`, `_finalize_fairy`); the lab records `invalid_level_leaks_checkout=True`.
- Changing the level after the first statement raises `InvalidRequestError: This connection has already initialized a SQLAlchemy Transaction() object via begin() or autobegin; isolation_level may not be altered unless rollback() or commit() is called first.`
- `AUTOCOMMIT` makes a write on one connection visible to a second connection immediately (lab: peer count rose above 9), while the default isolation left the same uncommitted insert invisible to the peer.

PostgreSQL anomaly semantics, retry on `SQLSTATE 40001`, and API-level choices are in [[Transaction-Isolation-Levels-and-Concurrency-Anomalies-in-APIs]]; PostgreSQL documents that serialization failures "always return with an SQLSTATE value of '40001'" (PostgreSQL docs, "Transaction Isolation", Serializable).

### Lock modes

`select(...).with_for_update(nowait=False, read=False, of=None, skip_locked=False, key_share=False)` builds a `ForUpdateArg` (sqlalchemy 2.1.8 `lib/sqlalchemy/sql/selectable.py`, `GenerativeSelect.with_for_update`, `ForUpdateArg`); each dialect's compiler turns it into text, or drops it.
The lab compiles one statement per dialect and variant and prints the suffix after `WHERE`:

| Variant | PostgreSQL | MySQL (server unknown) | Oracle | SQL Server | SQLite |
|---|---|---|---|---|---|
| `with_for_update()` | `FOR UPDATE` | `FOR UPDATE` | `FOR UPDATE` | (none) | (none) |
| `read=True` | `FOR SHARE` | `LOCK IN SHARE MODE` | `FOR UPDATE` | (none) | (none) |
| `nowait=True` | `FOR UPDATE NOWAIT` | `FOR UPDATE NOWAIT` | `FOR UPDATE NOWAIT` | (none) | (none) |
| `skip_locked=True` | `FOR UPDATE SKIP LOCKED` | `FOR UPDATE SKIP LOCKED` | `FOR UPDATE SKIP LOCKED` | (none) | (none) |
| `key_share=True` | `FOR NO KEY UPDATE` | `FOR UPDATE` | `FOR UPDATE` | (none) | (none) |
| `read=True, key_share=True` | `FOR KEY SHARE` | `LOCK IN SHARE MODE` | `FOR UPDATE` | (none) | (none) |
| `of=Author` | `FOR UPDATE OF ref_author` | `FOR UPDATE` | `FOR UPDATE OF` with an empty list | (none) | (none) |

Sources for the cells: PostgreSQL maps `read` and `key_share` to the four row-lock keywords and appends `OF`, `NOWAIT`, `SKIP LOCKED` in that order (sqlalchemy 2.1.8 `lib/sqlalchemy/dialects/postgresql/base.py`, `PGCompiler.for_update_clause`); MySQL renders `FOR SHARE` instead of `LOCK IN SHARE MODE` only when `use_mysql_for_share` is true, which `_initialize_mysql()` (called from `initialize()`) sets for server `>= (8, 0, 1)`, and it emits `OF` only when `supports_for_update_of` is true, set for server `>= (8,)`; both default to `False` on the class (`lib/sqlalchemy/dialects/mysql/base.py`, `MySQLCompiler.for_update_clause` and `MySQLDialect._initialize_mysql`); SQL Server and SQLite override `for_update_clause` (`lib/sqlalchemy/dialects/mssql/base.py`, `lib/sqlalchemy/dialects/sqlite/base.py`), and the SQL Server comment says `FOR UPDATE` is only allowed on `DECLARE CURSOR`.
The MySQL column is the dialect object before any connection, so it shows the pre-8 text; with both flags set to `True` by hand, as `_initialize_mysql()` does for an 8.0.1+ server, the same dialect compiles `read=True` to `FOR SHARE` and `of=Author` to `FOR UPDATE OF ref_author` (lab probe, compile only; no MySQL server run).
The Oracle `of=Author` cell renders an empty `OF` list because `OracleCompiler.for_update_clause` calls `self.process(elem)` on each `of` element without `asfrom` or `ashint`, and `SQLCompiler.visit_table` renders a table name only when one of those is set; PostgreSQL and MySQL pass `ashint=True` (sqlalchemy 2.1.8 `lib/sqlalchemy/dialects/oracle/base.py`, `lib/sqlalchemy/sql/compiler.py`, `visit_table`).
Pass columns on Oracle: `of=Author.id` compiles to `FOR UPDATE OF ref_author.id` (lab probe).

What each PostgreSQL lock means, from the PostgreSQL docs (PostgreSQL 19, current as of 2026-11, Section 13.3.2, Table 13.3, "Conflicting Row-Level Locks"): a requested mode waits when it conflicts with a mode already held.
The lab encodes the table and asserts it is symmetric:

| Requested \ held | `FOR KEY SHARE` | `FOR SHARE` | `FOR NO KEY UPDATE` | `FOR UPDATE` |
|---|---|---|---|---|
| `FOR KEY SHARE` | no | no | no | conflicts |
| `FOR SHARE` | no | no | conflicts | conflicts |
| `FOR NO KEY UPDATE` | no | conflicts | conflicts | conflicts |
| `FOR UPDATE` | conflicts | conflicts | conflicts | conflicts |

`NOWAIT` "reports an error, rather than waiting, if a selected row cannot be locked immediately", and `SKIP LOCKED` skips rows that cannot be locked and "provides an inconsistent view of the data, so this is not suitable for general purpose work, but can be used to avoid lock contention with multiple consumers accessing a queue-like table" (PostgreSQL docs, `SELECT`, "The Locking Clause").
Under `READ COMMITTED`, `ORDER BY` plus a locking clause can return rows out of order if a blocked row changed meanwhile (same page); the documented workaround is a sub-query holding the lock clause, `SELECT * FROM (SELECT * FROM mytable FOR UPDATE) ss ORDER BY column1`.
Within a `REPEATABLE READ` or `SERIALIZABLE` transaction "an error will be thrown if a row to be locked has changed since the transaction started" (PostgreSQL docs, "Explicit Locking", Section 13.3.2, `FOR UPDATE`).

The silent no-op is the sharpest edge: on SQLite `select(Author.name).with_for_update().limit(1)` executes `SELECT ref_author.name FROM ref_author LIMIT ? OFFSET ?` and returns `['a1']` with no error (lab), so a concurrency test that passes on SQLite proves nothing about locking.
Optimistic versus pessimistic design, `version_id_col`, and `SKIP LOCKED` queue claims are in [[Optimistic-vs-Pessimistic-Locking-Version-ID-Col-and-FOR-UPDATE-SKIP-LOCKED]]; deadlock ordering is in [[Preventing-and-Recovering-from-Database-Deadlocks-in-API-Transactions]].

### Pool parameters and sizing formulas

`create_async_engine()` forwards pool arguments to `AsyncAdaptedQueuePool`, a `QueuePool` with an asyncio-compatible queue (sqlalchemy 2.1.8 `lib/sqlalchemy/pool/impl.py`, `QueuePool.__init__`, `AsyncAdaptedQueuePool`).
`QueuePool._do_get` first tries the queue, blocking up to `timeout` seconds only when `_overflow >= _max_overflow`; if the queue is empty and overflow is exhausted it raises `TimeoutError("QueuePool limit of size %d overflow %d reached, connection timed out, timeout %0.2f")`, and otherwise `_inc_overflow()` admits a new connection (same file, `QueuePool._do_get`, `QueuePool._inc_overflow`).
`_do_return_conn` puts a returned connection back if the queue has room and otherwise closes it, which is why the steady state holds at most `pool_size` idle connections while the ceiling is `pool_size + max_overflow`.

| Parameter (`create_async_engine`) | Default | Effect |
|---|---|---|
| `pool_size` | `5` | Idle connections kept; `0` means no limit (`QueuePool.__init__` forces `_max_overflow = -1`). |
| `max_overflow` | `10` | Extra connections beyond `pool_size`, closed on return; `-1` removes the cap. |
| `pool_timeout` | `30.0` s | Wait for a free slot before `TimeoutError`. |
| `pool_recycle` | `-1` | Replace a connection older than this many seconds at checkout. |
| `pool_pre_ping` | `False` | Ping at checkout, skipped for a connection created in this checkout. |
| `pool_use_lifo` | `False` | `True` reuses the most recently returned connection. |
| `pool_reset_on_return` | `"rollback"` | Roll back on checkin; `None` or `"commit"` change it. |
| `poolclass` | `AsyncAdaptedQueuePool` | `NullPool` opens and closes per checkout; `StaticPool` is one shared connection. |

Defaults from the `create_engine` docstring and `QueuePool.__init__` (sqlalchemy 2.1.8 `lib/sqlalchemy/engine/create.py`, `lib/sqlalchemy/pool/impl.py`); `Pool.__init__` has `recycle: int = -1` and `pre_ping: bool = False` (`lib/sqlalchemy/pool/base.py`).
Pool class selection (lab, no connection made): `postgresql+asyncpg://` and `postgresql+psycopg://` get `AsyncAdaptedQueuePool`; `sqlite+aiosqlite:///:memory:` gets `StaticPool`; `sqlite+aiosqlite:///file.db` gets `AsyncAdaptedQueuePool` (`aiosqlite.py`, `get_pool_class`).
2.1 deprecates selecting the single-connection pool through `?mode=memory` and tells you to pass `poolclass` (sqlalchemy 2.1.8 `lib/sqlalchemy/dialects/sqlite/pysqlite.py`, `_warn_memory_mode_pool_selection`, "ticket 13433").

Observed pool behavior (lab, `aiosqlite` file databases):
- `pool_size=2, max_overflow=1, pool_timeout=0.2`: three checkouts succeed, `status()` reads `Pool size: 2  Connections in pool: 0 Current Overflow: 1 Current Checked out connections: 3`, the fourth waits `0.2007` to `0.2014` s (three runs) then raises `QueuePool limit of size 2 overflow 1 reached, connection timed out, timeout 0.20`, and after closing all three the status is `Connections in pool: 2 Current Overflow: 0` (the overflow connection was closed, two stay idle).
- `pool_use_lifo=False` reuses the first-returned connection; `True` reuses the last-returned one.
- Three sequential checkouts open `1` DBAPI connection on the default pool and `3` on `NullPool`.
- `pool_recycle=0.05` with a `0.15` s pause opens `2` connections; `pool_recycle=-1` opens `1`.
- After the pooled driver connection is closed behind SQLAlchemy's back, the next checkout raises `OperationalError` without `pool_pre_ping` and succeeds on a new connection with it (a fresh connection skips the ping).
- Pre-ping docs say the pinger "will try up to three times before giving up" (`pooling.rst`, "Disconnect Handling - Pessimistic"); in source, `_ConnectionFairy._checkout` sets `attempts = 2` and its comment says "there are three attempts made here": the original connection plus up to two replacements; a replacement is fresh and skips the ping, so the second replacement happens only when a `checkout` listener raises `DisconnectionError`, and after it the loop raises `InvalidRequestError("This connection is closed")` (sqlalchemy 2.1.8 `lib/sqlalchemy/pool/base.py`, `_ConnectionFairy._checkout`; source read, not exercised).
- Pre-ping does not protect a connection dropped mid-transaction (SQLAlchemy 2.1.8 `doc/build/core/pooling.rst`, "Disconnect Handling - Pessimistic").

Sizing formulas, each with the lab's arithmetic:

| Formula | Statement | Lab result |
|---|---|---|
| Process ceiling | `pool_size + max_overflow` | `5 + 10 = 15` |
| Fleet ceiling | `pods x workers_per_pod x (pool_size + max_overflow)` | `4 x 4 x 15 = 240` |
| Server budget | `max_connections - superuser_reserved_connections - reserved_connections - other_clients` | `100 - 3 - 0 - 0 = 97` |
| Rollout surge | `(pods + surge_pods) x workers x ceiling` | `(4 + 1) x 2 x 10 = 100 > 97` |
| Max pods | `floor(budget / (workers x ceiling))` | `floor(77 / 20) = 3` with `20` other clients |
| Little's law | `L = lambda x W`, scaled by headroom | `200 req/s x 0.025 s = 5`; `x 1.5 = 8` |
| Starting heuristic | `core_count x 2 + effective_spindle_count` | `4 x 2 + 1 = 9` |
| Pool-locking bound | `T x (C - 1) + 1` | `3 x (4 - 1) + 1 = 10`; `8 x (3 - 1) + 1 = 17` |
| PgBouncer server ceiling | `user_database_pairs x (default_pool_size + reserve_pool_size)` | `2 x 20 = 40` |

The server-side inputs: PostgreSQL `max_connections` "default is typically 100 connections", `superuser_reserved_connections` default `3`, `reserved_connections` default `0` (PostgreSQL 19 docs, Section 19.3 "Connections and Authentication", as of 2026-11).
The `core_count x 2 + effective_spindle_count` heuristic is quoted by the HikariCP wiki as "provided by the PostgreSQL project as a starting point" and meant to be tuned by load test, and the pool-locking bound is from the same page (HikariCP wiki, "About Pool Sizing"); neither is a SQLAlchemy formula.
PgBouncer defaults: `default_pool_size` `20`, `reserve_pool_size` `0`, `reserve_pool_timeout` `5.0`, `server_idle_timeout` `600.0`, `pool_mode` default `session`, and in transaction or statement pooling a non-zero `max_prepared_statements` (default `200`; `0` disables it) makes it track protocol-level prepared statements, while SQL-level `PREPARE` and `EXECUTE` are forwarded untracked (PgBouncer docs, "Configuration", as of 2026-11).
Little's law is the queueing identity `L = lambda x W`; here `W` is the time a request holds the connection, not the request latency.
Derivations, PgBouncer transaction-mode traps, and prepared-statement caches are in [[Sizing-Connection-Pools-Across-Workers-Pods-and-PgBouncer-Transaction-Mode]]; pool internals are in [[Connection-Pooling-Internals-QueuePool-AsyncAdaptedQueuePool-and-Pre-Ping]]; driver differences are in [[Async-PostgreSQL-Drivers-Compared-Asyncpg-vs-Psycopg-3]].

### Alembic 1.20.1

Alembic's `async` template is `alembic init -t async`; the template directory also ships `generic`, `multidb`, `pyproject`, and `pyproject_async` (alembic 1.20.1 `alembic/templates/`).
Its `env.py` builds `async_engine_from_config(..., poolclass=pool.NullPool)`, opens `async with connectable.connect() as connection`, and calls `await connection.run_sync(do_run_migrations)`, so the migration engine never shares the application pool (alembic 1.20.1 `alembic/templates/async/env.py`, `run_async_migrations`).
The lab initializes that template, writes one revision, and runs it: `command.upgrade(cfg, "head")` leaves `alembic_version` holding `['0001']` and the table `t`; `command.downgrade(cfg, "base")` leaves the version table empty; the version table DDL is `version_num VARCHAR(32) NOT NULL` with `CONSTRAINT alembic_version_pkc PRIMARY KEY (version_num)`, so a revision id longer than 32 characters cannot be stamped.
Two revisions with the same `down_revision` produce `heads == ['0002', '0003']`, and `upgrade head` then fails with `CommandError: Multiple head revisions are present for given argument 'head'` (alembic 1.20.1 `alembic/script/base.py`, `ScriptDirectory._catch_revision_errors`); `command.revision(..., splice=True)` is required to branch from a non-head revision, otherwise `ScriptDirectory.generate_revision` refuses and asks for `--splice` (same file).

Autogenerate (`alembic.autogenerate.compare_metadata`, `produce_migrations`, `render_python_code`) diffs live reflection against `target_metadata`.
The lab builds `author(id, name VARCHAR(10), age VARCHAR(5) DEFAULT 'x')` plus `legacy`, against metadata with `name String(50)`, `age Integer`, and a new `book` table:

| Context option | Operations detected (lab) |
|---|---|
| defaults (`compare_type=True`, `compare_server_default=False`) | `add_table`, `remove_table`, `modify_type:name`, `modify_type:age`, `modify_nullable:id` |
| `compare_type=False` | `add_table`, `remove_table`, `modify_nullable:id` |
| `compare_server_default=True` | the defaults list plus `modify_default:age` |

`compare_type` defaults to `True` since Alembic `1.12.0` and `compare_server_default` to `False` (alembic 1.20.1 `alembic/runtime/environment.py`, `EnvironmentContext.configure`, docstring).
The rendered upgrade for an unmatched pair is `op.create_table('book', ...)` and `op.drop_table('legacy')` under the header `# ### commands auto generated by Alembic - please adjust! ###`.
`modify_nullable:id` appears because SQLite reflects `INTEGER PRIMARY KEY` as nullable; treat primary-key nullability diffs on SQLite as noise (observed).
Autogenerate never knows a rename: it emits a drop and an add, so review each script by hand.
Other `configure()` options that change behavior: `transaction_per_migration` (default `False`: one transaction around the whole run), `transactional_ddl`, `render_as_batch`, `include_object`, `include_name`, `include_schemas`, `version_table`, `version_table_pk`, `process_revision_directives` (alembic 1.20.1 `alembic/runtime/environment.py`).
Alembic marks PostgreSQL `transactional_ddl = True` and MySQL and SQLite `False` in its DDL impls (`alembic/ddl/postgresql.py`, `alembic/ddl/mysql.py`, `alembic/ddl/sqlite.py`), so a failed MySQL migration can leave a half-applied schema.
Commands in `alembic/command.py`: `init`, `revision`, `check`, `merge`, `upgrade`, `downgrade`, `show`, `history`, `heads`, `branches`, `current`, `stamp`, `edit`, `ensure_version`, `list_templates`.
Revision graph internals and zero-downtime sequencing are in [[Alembic-Internals-Revision-Graph-Autogenerate-and-Async-Env]] and [[Zero-Downtime-Schema-Migrations-Expand-Contract-and-Lock-Timeouts]].

### What changes between 2.0.57 and 2.1.8

All from the 2.1 migration notes unless stated (sqlalchemy 2.1.8 `doc/build/changelog/migration_21.rst`):
- Python `>= 3.11` is required; `2.1.8` metadata says `Requires-Python: >=3.11`.
- `greenlet` installs only with the `[asyncio]` extra, so a project that uses `AsyncSession` must depend on `sqlalchemy[asyncio]`.
- `Session`, `sessionmaker`, `AsyncSession`, and `async_sessionmaker` accept `execution_options` that apply to every operation, including flush and eager-loader queries.
- Autoflush is unconditional: it fires for Core and `text()` executions too, not only ORM statements.
- `Select.filter_by()` searches every entity in the `FROM` clause, not only the last joined one.
- Loader options from a deeper path no longer apply to an object loaded at the top; the shallowest path wins, so a `raiseload("*")` written for `A.b -> B.a` no longer leaks onto `A`.
- The default PostgreSQL driver for `postgresql://` is `psycopg` (3) instead of `psycopg2` (lab: `make_url("postgresql://").get_dialect()` is `PGDialect_psycopg`), so compiled statements now render casts such as `%(id_1)s::INTEGER` (asyncpg: `$1::INTEGER`); the casts come from `PGDialect.bind_typing = BindTyping.RENDER_CASTS`, present in both `2.0.57` and `2.1.8`, combined with driver types such as `_PGInteger` and `AsyncpgInteger` that set `render_bind_cast = True` (sqlalchemy 2.1.8 `lib/sqlalchemy/dialects/postgresql/base.py`, `psycopg.py`, `asyncpg.py`).
- Exceptions escaping `before_cursor_execute` and `after_cursor_execute` hooks now invalidate the connection and wrap raw DBAPI errors.
- `Session.binds` and `AsyncSession.binds` are public collections, and `AsyncSession.get_async_bind()` is new.
- Not in the migration notes: the loader strategy classes in `orm/strategies.py` are renamed (`SelectInLoader` at `rel_2_0_57` is `_SelectInLoader` in `2.1.8`, likewise `JoinedLoader`, `SubqueryLoader`, `ImmediateLoader`, `LazyLoader`, `NoLoader`), which breaks code that patched them (both files read; see the loader sibling note).

## Numbers and limits

| Number | Value | Source |
|---|---|---|
| `QueuePool` defaults | `pool_size=5`, `max_overflow=10`, `timeout=30.0`, `use_lifo=False` | sqlalchemy 2.1.8 `lib/sqlalchemy/pool/impl.py`, `QueuePool.__init__` |
| Pool recycle and pre-ping defaults | `-1`, `False` | sqlalchemy 2.1.8 `lib/sqlalchemy/pool/base.py`, `Pool.__init__` |
| Process pool ceiling | `15` (`5 + 10`) | formula; lab `process_ceiling(5, 10)` |
| Fleet ceiling, 4 pods x 4 workers | `240` | lab `fleet_ceiling(4, 4, 5, 10)` |
| PostgreSQL connection budget | `100 - 3 = 97` at defaults | PostgreSQL docs, `max_connections`, `superuser_reserved_connections` (as of 2026-11) |
| `selectinload` `IN` chunk | `500` keys per statement | sqlalchemy 2.1.8 `lib/sqlalchemy/orm/strategies.py`, `_SelectInLoader._chunksize` |
| Statements, 3 authors x 3 books | lazy `1` + error, selectin `2`, joined `1`, subquery `2`, immediate `4`, awaitable lazy `4` | lab `loader_costs`, CPython 3.14.6, Darwin arm64 |
| `selectinload(chunksize=)` over 3 parents | `2` statements at `500`, `3` at `2`, `4` at `1` | lab `selectin_chunk_statements` |
| Pool wait before `TimeoutError` | `0.2007` to `0.2014` s for `pool_timeout=0.2` | lab `exhaust_queue_pool`, three runs, CPython 3.14.6, macOS 27.3 (Darwin 27.3.0) arm64 |
| Connects, 3 sequential uses | `1` pooled, `3` `NullPool` | lab `connects_for_three_sequential_uses` |
| `alembic_version.version_num` | `VARCHAR(32)` | lab `run_async_template_migration` |
| PgBouncer | `default_pool_size 20`, `reserve_pool_size 0`, `server_idle_timeout 600.0`, `reserve_pool_timeout 5.0` | PgBouncer docs, "Configuration" (as of 2026-11) |
| Hikari-style starting pool | `core_count x 2 + effective_spindle_count` | HikariCP wiki, "About Pool Sizing" |

The wait was measured by calling `exhaust_queue_pool(path, 2, 1, 0.2)` three times from a one-off script under `uv run --frozen` in `labs/`; three runs on one machine support "the wait is about the timeout" and nothing more precise.

## Portability

| Dimension | Cell | Evidence |
|---|---|---|
| CPython `3.14.6`, Darwin 27.3.0 arm64 | all `24` lab tests pass | run recorded under Worked example |
| CPython `3.12`, `3.13`, `3.15`, `3.15t` | NOT RUN | matrix paused by the maintainer's instruction of 2026-11-11 |
| SQLAlchemy `2.1.8` | lab green | run recorded under Worked example |
| SQLAlchemy `2.0.57` | NOT RUN; `selectinload(chunksize=)` and `Session.execution_options` are absent, pool code is unchanged by the docs diff | `2.0.57` pooling doc differs from `2.1.8` by one `versionadded` line (fetched and diffed); `chunksize` docstring says `versionadded:: 2.1.0b3` |
| Alembic `1.20.1` | `async` template runs up, down, and two-head refusal | lab `run_async_template_migration` |
| `postgresql+asyncpg` versus `postgresql+psycopg` | `READ UNCOMMITTED` valid only on psycopg | lab `isolation_levels_by_driver` |
| MySQL `< 8.0.1` versus `>= 8.0.1` | `LOCK IN SHARE MODE` versus `FOR SHARE`; `OF` honored only `>= 8` | source `MySQLDialect._initialize_mysql`, plus a compile with the two flags forced; no MySQL server run |
| SQLite and SQL Server | `with_for_update()` renders nothing | lab compile matrix; SQLite run |
| Servers (Uvicorn, Hypercorn, Granian) | not applicable: the pool is per worker process, so workers multiply the ceiling | see [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]] |
| HTTP/1.1, HTTP/2, HTTP/3 | not applicable to this note | |
| Debian Trixie and Alpine containers | NOT RUN | container checks paused |

## Worked example

Implementation: [implementation](../labs/src/api_labs/f27_reference/sqlalchemy_reference.py).
Test: [test](../labs/tests/f27_reference/test_sqlalchemy_2_x_async_query_loading_locking_and_pool_reference.py).

Simplified excerpt of the lock matrix, which compiles without connecting:

```python
DIALECTS: dict[str, Dialect] = {
    name: dialect_for(name)
    for name in ("postgresql+asyncpg", "mysql", "oracle", "mssql", "sqlite+aiosqlite")
}


def lock_clause_matrix() -> dict[str, dict[str, str]]:
    base = select(Author.id).where(Author.id == 1)
    out: dict[str, dict[str, str]] = {}
    for dialect_name, dialect in DIALECTS.items():
        plain = " ".join(str(base.compile(dialect=dialect)).split())
        row: dict[str, str] = {}
        for variant, kwargs in LOCK_VARIANTS.items():
            locked = " ".join(str(base.with_for_update(**kwargs).compile(dialect=dialect)).split())
            row[variant] = locked.removeprefix(plain).strip()
        out[dialect_name] = row
    return out
```

Simplified excerpt of the pool exhaustion run:

```python
engine = create_async_engine(
    file_url(path), pool_size=pool_size, max_overflow=max_overflow, pool_timeout=pool_timeout
)
for _ in range(pool_size + max_overflow):
    held.append(await engine.connect())
status_full = engine.pool.status()
try:
    await engine.connect()
except sa_exc.TimeoutError as exc:
    error = str(exc).split(" (Background")[0]
```

Simplified excerpt of the test that pins the pool numbers:

```python
run = await ref.exhaust_queue_pool(tmp_path / "p.db", 2, 1, 0.2)
assert run.opened == 3
assert run.error == (
    "QueuePool limit of size 2 overflow 1 reached, connection timed out, timeout 0.20"
)
assert run.waited_s >= 0.15
```

Captured run (command from `labs/`, CPython `3.14.6`, macOS 27.3 (Darwin 27.3.0) arm64, absolute path prefix shortened to `.venv/`):

```text
$ uv run --frozen pytest tests/f27_reference/test_sqlalchemy_2_x_async_query_loading_locking_and_pool_reference.py -q
........................                                                 [100%]
=============================== warnings summary ===============================
tests/f27_reference/test_sqlalchemy_2_x_async_query_loading_locking_and_pool_reference.py::test_loader_strategies_cost_the_documented_number_of_selects
  .venv/lib/python3.14/site-packages/sqlalchemy/orm/loading.py:819: RuntimeWarning: coroutine 'Connection.cursor' was never awaited
    def _instance_processor(
  Enable tracemalloc to get traceback where the object was allocated.
  See https://docs.pytest.org/en/stable/how-to/capture-warnings.html#resource-warnings for more info.

-- Docs: https://docs.pytest.org/en/stable/how-to/capture-warnings.html
24 passed, 1 warning in 1.30s
```

The warning is real and comes from the deliberately failing lazy load in `loader_costs`: accessing an unloaded relationship under `aiosqlite` raises `MissingGreenlet` but leaves a `Connection.cursor` coroutine un-awaited.
A one-off probe that loads one `Author` and touches `author.books` records exactly this `RuntimeWarning`, and the same probe without the attribute access records none.
The test id, file, and line in the summary are only where garbage collection happened to run, so they vary between runs (an earlier run attributed it to `test_joinedload_on_a_collection_refuses_to_iterate_without_unique` at `util/topological.py:101`).

## Pitfalls

> [!warning] `with_for_update()` is a no-op where the dialect has no syntax
> Trigger: a test suite on `sqlite+aiosqlite` exercises a "claim one job" query with `with_for_update(skip_locked=True)`.
> Symptom: the query passes, two workers claim the same row in production, and the SQL in the test log has no lock clause (lab: `SELECT ref_author.name FROM ref_author LIMIT ? OFFSET ?`).
> Fix: assert on compiled PostgreSQL text as the lab does, and run lock tests against a real PostgreSQL service.

> [!warning] `scalar()` and `first()` hide extra rows
> Trigger: `(await session.execute(select(User.id).where(User.email == e))).scalar()` on a column that is not unique.
> Symptom: the first of several rows is returned with no error (lab: `'a1'` from 3 rows) and `first()` pulls every row before dropping them because no `LIMIT` is added.
> Fix: use `scalar_one_or_none()` where uniqueness is the contract, and add `.limit(1)` where it is not.

> [!warning] The default pool multiplies by workers and pods
> Trigger: `pool_size=5, max_overflow=10` per worker, four workers per pod, four pods, plus one surge pod during a rollout.
> Symptom: `240` possible connections against a budget of `97` at PostgreSQL defaults, so new connections fail with the server's "too many clients" error during a deploy; the lab shows `100 > 97` for a smaller fleet with one surge pod.
> Fix: compute `check_fleet` in CI from the real manifest, lower `max_overflow`, or put PgBouncer in front (see [[Sizing-Connection-Pools-Across-Workers-Pods-and-PgBouncer-Transaction-Mode]]).

> [!warning] A saturated pool surfaces as a timeout, not a queue
> Trigger: handlers hold a connection while awaiting a slow upstream HTTP call.
> Symptom: after `pool_size + max_overflow` concurrent holders every further request waits `pool_timeout` (default `30` s) and then raises `TimeoutError`, longer than most client or gateway timeouts, so callers see `504` before the application error.
> Fix: release the connection before the upstream call (commit or close the session), set `pool_timeout` below the gateway timeout, and size from Little's law with `W` equal to the hold time.

> [!warning] Lazy loading under `AsyncSession` fails and may leave a coroutine behind
> Trigger: a serializer touches `author.books` on an object loaded without `selectinload`.
> Symptom: `StatementError` wrapping `MissingGreenlet`, and a `RuntimeWarning: coroutine 'Connection.cursor' was never awaited` in the log (lab, `aiosqlite`).
> Fix: name the relationship in the statement, use `raiseload("*")` in tests so the failure is immediate and names the attribute, and never `await` lazily per row (lab: `1 + N` statements).

> [!warning] Invalid `isolation_level` can leak a checkout
> Trigger: an unsupported level such as `REPEATABLE READ` on SQLite, or `READ UNCOMMITTED` on `asyncpg`.
> Symptom: `ArgumentError`, then an `SAWarning` about a non-checked-in connection when the object is garbage collected (lab: `invalid_level_leaks_checkout=True`).
> Fix: validate the level against `dialect.get_isolation_level_values()` at startup instead of discovering it at the first request.

> [!warning] Alembic on MySQL and SQLite is not transactional
> Trigger: a multi-statement migration fails midway.
> Symptom: on PostgreSQL the whole run rolls back (`transactional_ddl = True`); on MySQL and SQLite part of the schema stays changed and `alembic_version` was not advanced, so the next `upgrade` re-runs a half-applied step.
> Fix: keep one DDL statement per revision on MySQL, and use expand and contract ([[Zero-Downtime-Schema-Migrations-Expand-Contract-and-Lock-Timeouts]]).

> [!warning] Revision identifiers longer than 32 characters
> Trigger: a hand-written `rev_id` such as a long descriptive slug.
> Symptom: the `alembic_version.version_num` column is `VARCHAR(32)` in the lab's DDL (alembic 1.20.1 `alembic/ddl/impl.py`, `DefaultImpl.version_table_impl`, `String(32)`); on PostgreSQL "an attempt to store a longer string into a column of these types will result in an error, unless the excess characters are all spaces" (PostgreSQL docs, "Character Types"), so stamping fails; "SQLite does not enforce the length of a VARCHAR" (SQLite FAQ), so a SQLite test suite never sees it (no PostgreSQL run here).
> Fix: keep generated 12-character identifiers, or create `alembic_version` yourself with a wider `version_num` before the first run, since Alembic creates the table with `checkfirst=True` and keeps an existing one (`alembic/runtime/migration.py`, `MigrationContext._ensure_version_table`); `version_table` only renames the table.

## Security and robustness

- Threat: connection exhaustion as a denial of service (OWASP API4:2023 Unrestricted Resource Consumption, see [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]]).
  Each in-flight request can pin one connection for its whole handler, so an attacker who can make requests slow pins the pool; bound handler time, set `pool_timeout` low, and keep admission control (concurrency limit per worker) at or below `pool_size + max_overflow`.
- Never build SQL with string interpolation: pass values as bound parameters (`where(Book.id.in_(ids))` renders an expanding parameter, lab `__[POSTCOMPILE_id_1]`), and use `text()` only with `bindparams`.
- `with_for_update()` takes row locks that a client can hold open by stalling a request; combine it with `lock_timeout` or `NOWAIT` on PostgreSQL and a request deadline, and keep the locked transaction short.
- Isolation level is a correctness boundary, not a security boundary; use row-level security or application authorization checks (see [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]]) for tenant isolation, and do not rely on `SERIALIZABLE` to hide rows.
- Migrations run with schema-changing privilege; give the Alembic role `CREATE`/`ALTER` and the application role only DML, and run `upgrade` from a release job, not at application start in every pod.
- Treat `echo=True` logs as sensitive: statement parameters are logged unless `hide_parameters=True` (sqlalchemy 2.1.8 `lib/sqlalchemy/engine/create.py`, `create_engine`).
- Defense in depth for pools: `pool_pre_ping` for stale connections, `pool_recycle` below the server or proxy idle timeout (PgBouncer `server_idle_timeout` default `600.0` s), `pool_reset_on_return="rollback"` left on so a leaked transaction cannot carry state to the next request.

## The principal's view

The decision is where connection scarcity is enforced.
Per-process pools with optimistic sizing push the failure to the database; a connection budget owned by the platform (PgBouncer or a managed pooler) with small per-worker pools makes the ceiling a number you can review.
Make the fleet ceiling a CI check on the deployment manifest (`pods`, `workers`, `pool_size`, `max_overflow`, surge) against `max_connections`, the way you check resource requests.

The organizational trade-off is who may add a worker or a pod.
If every team can raise replica counts, the aggregate ceiling is nobody's number; one platform-owned pooler per database converts it into a quota.
The cost is a hop and a mode restriction: in transaction pooling the server connection is released after each transaction, so session-scoped state does not persist, and protocol-level prepared statements need a non-zero `max_prepared_statements`.

Choose the isolation and lock strategy by contention, not habit: optimistic `version_id_col` for low contention, `FOR UPDATE` for short critical sections, `SKIP LOCKED` for queues, `SERIALIZABLE` with a retry loop when invariants span rows.
Choose a different tool when the access pattern is a work queue at scale (a broker), a cache (key-value store), or analytics scans (a warehouse); SQLAlchemy is the right layer for transactional state.
Pin `sqlalchemy[asyncio]==2.1.x` for new services, keep a CI leg on `2.0.57` only while any service still needs it, and treat the `2.1` autoflush and loader-path changes as the upgrade risk, since they alter behavior silently rather than raising.

## Interview questions

> [!question] L5: What is the difference between `Result.scalar()`, `scalar_one()`, and `first()` on a query that matches three rows?
>
> > [!success]- Answer
> > `scalar()` returns the first column of the first row and closes the result without checking that more rows exist.
> > `first()` returns the first row and discards the rest, and it adds no `LIMIT`, so every row is still fetched.
> > `scalar_one()` raises `MultipleResultsFound` for three rows and `NoResultFound` for none.
> > Use `scalar_one_or_none()` when "at most one" is the contract.
> >
> > Follow-up: How do you make `first()` cheap on a large table?

> [!question] L5: Why does `joinedload(Author.books)` raise until you call `.unique()`, and what do you use instead for a collection?
>
> > [!success]- Answer
> > A joined collection load returns one row per child, so parents repeat, and SQLAlchemy refuses to silently change the row count of the result.
> > The `InvalidRequestError` says the `unique()` method must be invoked on this `Result`.
> > Prefer `selectinload`, which leaves the parent statement alone and costs `1 + ceil(N / 500)` statements; the lab shows `2` statements for 3 authors against `1` for `joinedload`.
> >
> > Follow-up: Why does `yield_per` reject `joinedload` on a collection?

> [!question] L5: Predict the output of a fourth checkout from an engine with `pool_size=2, max_overflow=1, pool_timeout=0.2` while three connections are held.
> Also give `pool.status()` after the three are closed.
>
> > [!success]- Answer
> > After about `0.2` seconds the fourth request raises `sqlalchemy.exc.TimeoutError: QueuePool limit of size 2 overflow 1 reached, connection timed out, timeout 0.20`.
> > While all three are held, `status()` is `Pool size: 2  Connections in pool: 0 Current Overflow: 1 Current Checked out connections: 3`.
> > After closing them it is `Pool size: 2  Connections in pool: 2 Current Overflow: 0 Current Checked out connections: 0`, because the overflow connection is closed on return.
> >
> > Follow-up: What changes if `max_overflow=-1`?

> [!question] L6: Debug this API: a FastAPI handler runs `authors = (await session.scalars(select(Author))).all()` and returns `[a.books for a in authors]`.
> It works in a sync test and returns `500` with `MissingGreenlet` in production.
> Why, and what is the fix?
>
> > [!success]- Answer
> > The `books` relationship is lazy by default, and under `AsyncSession` the lazy load would need IO outside a `greenlet_spawn`, so SQLAlchemy raises `MissingGreenlet` (lab: `StatementError`).
> > The sync test passed because a sync `Session` can lazy-load, hiding the `1 + N` cost.
> > Fix the statement: `select(Author).options(selectinload(Author.books))`, and add `raiseload("*")` in tests so any missed relationship fails with the attribute name instead.
> > Awaiting `author.awaitable_attrs.books` per author also works but costs `1 + N` statements (lab: `4` for 3 authors).
> >
> > Follow-up: Why set `expire_on_commit=False` on the session factory?

> [!question] L6: A job-claiming query uses `with_for_update(skip_locked=True)` and its test on SQLite passes.
> Why is that test worthless, and how do you test the clause?
>
> > [!success]- Answer
> > The SQLite compiler overrides `for_update_clause` and returns an empty string, so the executed SQL has no lock clause at all (lab: `SELECT ref_author.name FROM ref_author LIMIT ? OFFSET ?`).
> > Compile the statement for `postgresql+asyncpg` and assert `FOR UPDATE SKIP LOCKED` to pin the text.
> > Prove the behavior with two concurrent transactions against a real PostgreSQL service, since `SKIP LOCKED` semantics belong to the server.
> >
> > Follow-up: Which lock does `key_share=True` request on PostgreSQL, and what does it conflict with?

> [!question] L6: Size the pool for four pods with four workers each on a PostgreSQL with default `max_connections`.
>
> > [!success]- Answer
> > The default pool ceiling is `5 + 10 = 15` per worker, so the fleet ceiling is `4 x 4 x 15 = 240`.
> > The budget is `100 - 3 = 97` at defaults, so the fleet does not fit.
> > Choose `pool_size x workers x pods` from the average hold time with Little's law (`L = lambda x W`), cap `max_overflow` small, and add rollout surge pods to the ceiling.
> > Or put PgBouncer in front and size server-side pools there, remembering `default_pool_size` is per user and database pair.
> >
> > Follow-up: Why is `W` in Little's law the connection hold time and not the request latency?

> [!question] L6: Which `isolation_level` values can you set, where, and when must you set them?
>
> > [!success]- Answer
> > The accepted values come from the dialect: `postgresql+asyncpg` accepts `AUTOCOMMIT`, `READ COMMITTED`, `REPEATABLE READ`, `SERIALIZABLE` and rejects `READ UNCOMMITTED`, which `postgresql+psycopg` accepts and PostgreSQL treats as `READ COMMITTED`.
> > Scopes are engine, `engine.execution_options(...)`, connection, and in 2.1 the session via `execution_options`; a statement-level `execution_options(isolation_level=...)` raises `ArgumentError`.
> > The level must be set before the first statement; afterwards `InvalidRequestError` says it may not be altered until `rollback()` or `commit()`.
> > An unsupported value raises `ArgumentError` listing the valid values.
> >
> > Follow-up: What does `AUTOCOMMIT` change about visibility to a second connection?

> [!question] L7+: Design the connection strategy for 40 async API pods behind PgBouncer in transaction mode with `asyncpg`.
>
> > [!success]- Answer
> > Keep the application pool small (`pool_size` about the per-process concurrency, `max_overflow` low) because PgBouncer, not the pod, owns server connections; size `default_pool_size` per user and database pair against `max_connections - reserved`.
> > Transaction mode breaks protocol-level prepared statements unless `max_prepared_statements` is non-zero (PgBouncer's default is `200` as of 2026-11; `0` disables tracking), so keep it above the number of commonly used statements or disable the driver's statement cache.
> > Set `pool_recycle` below `server_idle_timeout` (`600.0` s default) so the application never holds a connection the pooler already closed.
> > Enforce the arithmetic as a CI check, and keep migrations on a direct, non-pooled connection.
> >
> > Follow-up: What session-scoped state stops surviving between transactions in transaction pooling?

> [!question] L7+: What do you require of an Alembic setup before allowing autogenerate in CI, and what can it not detect?
>
> > [!success]- Answer
> > Use the `async` template with `NullPool`, a single head enforced by `alembic heads` in CI (two heads make `upgrade head` fail with `Multiple head revisions`), and review every generated script by hand.
> > Autogenerate compares types by default (`compare_type=True` since 1.12) but not server defaults (`compare_server_default=False`), and it emits drop plus add for a rename, so data-preserving changes need manual `op.alter_column` or expand and contract.
> > Run `upgrade` as a release job, with the DDL role separate from the application role, and treat MySQL and SQLite as non-transactional DDL.
> >
> > Follow-up: Why is a revision id longer than 32 characters a problem?

> [!question] L7+: What are the silent behavior changes in SQLAlchemy 2.1 that you would test before upgrading a service from 2.0.57?
>
> > [!success]- Answer
> > Autoflush becomes unconditional, so `session.execute(text(...))` now flushes pending objects, which can change query results and lock timing.
> > Loader options from a deeper path no longer apply to an object loaded at the top, which can change `raiseload("*")` coverage.
> > `filter_by()` searches all `FROM` entities, which can change which column matches an ambiguous name.
> > Python `>= 3.11` and `sqlalchemy[asyncio]` for `greenlet` are install-time changes, and `postgresql://` defaults to `psycopg`.
> > Run the suite on both the `sqlalchemy21` and `sqlalchemy20` groups until the migration finishes.
> >
> > Follow-up: Which of these raises an error, and which changes results silently?

## Related

Prerequisites: [[FastAPI-Starlette-and-ASGI-3-0-Lifecycle-and-Event-Reference]]

Next: [[API-Security-and-OWASP-Top-10-2023-Verification-Checklist]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/06-SQL-and-SQLAlchemy]]

- Siblings in this folder: [[API-Engineering-Glossary]], [[Numbers-Every-API-Engineer-Should-Know-Latencies-Limits-and-Throughput]], [[Pydantic-v2-ConfigDict-Validators-Serializers-and-Types-Cheat-Sheet]]
- Deep dives behind this sheet: [[SQLAlchemy-2-x-Architecture-Core-vs-ORM-Engine-and-Unified-Select]], [[Eliminating-N-Plus-1-Queries-Selectinload-Joinedload-Subqueryload-and-Raiseload]], [[Async-SQLAlchemy-Under-the-Hood-Greenlet-Bridge-and-MissingGreenlet]], [[Session-Internals-Identity-Map-Unit-of-Work-Flush-and-Expire-On-Commit]], [[Why-Sharing-an-AsyncSession-Across-Concurrent-Tasks-Corrupts-State]], [[Request-Scoped-Transaction-Patterns-Commit-As-You-Go-vs-Unit-of-Work]], [[Transaction-Isolation-Levels-and-Concurrency-Anomalies-in-APIs]], [[Optimistic-vs-Pessimistic-Locking-Version-ID-Col-and-FOR-UPDATE-SKIP-LOCKED]], [[Preventing-and-Recovering-from-Database-Deadlocks-in-API-Transactions]], [[Connection-Pooling-Internals-QueuePool-AsyncAdaptedQueuePool-and-Pre-Ping]], [[Sizing-Connection-Pools-Across-Workers-Pods-and-PgBouncer-Transaction-Mode]], [[Async-PostgreSQL-Drivers-Compared-Asyncpg-vs-Psycopg-3]], [[High-Throughput-Bulk-Writes-Upserts-and-RETURNING-in-SQLAlchemy-2-x]], [[Alembic-Internals-Revision-Graph-Autogenerate-and-Async-Env]], [[Zero-Downtime-Schema-Migrations-Expand-Contract-and-Lock-Timeouts]]
- Lab: `labs/tests/f27_reference/test_sqlalchemy_2_x_async_query_loading_locking_and_pool_reference.py`

## Further reading

- SQLAlchemy 2.1 pooling documentation (`doc/build/core/pooling.rst` at `rel_2_1_8`): the reference for reset-on-return, pre-ping, recycle, LIFO, and multiprocessing behavior.
- SQLAlchemy 2.1 asyncio documentation (`doc/build/orm/extensions/asyncio.rst`): the concurrency, lazy-load, and multiple-event-loop rules for `AsyncSession` and `AsyncEngine`.
- SQLAlchemy 2.1 relationship loading guide (`doc/build/orm/queryguide/relationships.rst`): the "What Kind of Loading to Use ?" and wildcard sections.
- SQLAlchemy "What's New in SQLAlchemy 2.1?" (`doc/build/changelog/migration_21.rst`): every behavior change between the 2.0 and 2.1 series.
- SQLAlchemy source at `rel_2_1_8`: `lib/sqlalchemy/pool/impl.py`, `lib/sqlalchemy/orm/strategies.py`, `lib/sqlalchemy/dialects/postgresql/base.py` (`for_update_clause`), the primary evidence for every default and rendered clause above.
- PostgreSQL documentation, "Explicit Locking" and `SELECT` (The Locking Clause): the row-lock conflict table and `NOWAIT` and `SKIP LOCKED` semantics.
- PostgreSQL documentation, "Transaction Isolation": the mapping of `READ UNCOMMITTED` to `READ COMMITTED` and the `40001` retry rule.
- PostgreSQL documentation, "Connections and Authentication": `max_connections` and the reserved-slot parameters that bound the pool arithmetic.
- PgBouncer configuration reference: `default_pool_size`, `pool_mode`, `max_prepared_statements`, and the server-connection ceiling.
- HikariCP wiki, "About Pool Sizing": the sizing heuristic and the pool-locking bound quoted above.
- Alembic 1.20.1 source (`alembic/runtime/environment.py`, `alembic/templates/async/env.py`, `alembic/command.py`): the `configure()` options and the async template used by the lab.
