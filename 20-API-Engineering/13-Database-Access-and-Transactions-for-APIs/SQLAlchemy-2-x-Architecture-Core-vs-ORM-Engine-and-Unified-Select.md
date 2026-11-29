---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://docs.sqlalchemy.org/en/21/core/connections.html"
  - "https://docs.sqlalchemy.org/en/21/core/engines.html"
  - "https://docs.sqlalchemy.org/en/21/faq/performance.html"
  - "https://docs.sqlalchemy.org/en/21/changelog/migration_21.html"
  - "https://docs.sqlalchemy.org/en/21/changelog/migration_20.html"
  - "https://docs.sqlalchemy.org/en/20/changelog/whatsnew_20.html"
  - "https://docs.sqlalchemy.org/en/21/orm/queryguide/select.html"
  - "https://docs.sqlalchemy.org/en/21/orm/declarative_tables.html"
  - "https://docs.sqlalchemy.org/en/21/orm/quickstart.html"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/engine/create.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/engine/base.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/engine/default.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/engine/interfaces.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/engine/url.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/engine/row.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/sql/elements.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/sql/base.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/sql/cache_key.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/sql/_cache_key_cy.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/sql/compiler.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/sql/sqltypes.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/sql/type_api.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/util/_collections.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/orm/session.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/orm/context.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/orm/loading.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/orm/mapper.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/orm/attributes.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/orm/properties.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/orm/decl_api.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_1_8/lib/sqlalchemy/orm/decl_base.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/engine/base.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/engine/row.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/sql/elements.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/sql/sqltypes.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/orm/context.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/orm/session.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/orm/decl_base.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/orm/decl_api.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/sql/compiler.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/dialects/sqlite/base.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/engine/base.py"
  - "https://raw.githubusercontent.com/sqlalchemy/sqlalchemy/rel_2_0_57/lib/sqlalchemy/util/_collections.py"
  - "https://docs.sqlalchemy.org/en/21/changelog/changelog_21.html"
  - "https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_1_8/lib/sqlalchemy/engine/base.py"
  - "https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_1_8/lib/sqlalchemy/sql/elements.py"
  - "https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_1_8/lib/sqlalchemy/orm/context.py"
  - "https://owasp.org/API-Security/editions/2023/en/0x11-t10/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa3-broken-object-property-level-authorization/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/"
  - "https://owasp.org/API-Security/editions/2023/en/0xa8-security-misconfiguration/"
---

# SQLAlchemy 2.x (2.1.8 / 2.0.57) Architecture: Core vs ORM, Engine, Connection, Declarative Mapped[T], and 2.0 select() Compilation

> [!summary] Claim
> SQLAlchemy 2.x is one statement pipeline with two front ends: `select()` builds the same `Select` object for Core and ORM, an ORM entity or attribute in it sets `_propagate_attrs["compile_state_plugin"] = "orm"`, and that single marker routes the statement through the ORM compile state and result loader around an otherwise identical `Connection.execute`, so the engine-wide compiled cache (500 entries by default) decides whether your API pays a compile of roughly 38 microseconds (Core) to 70 microseconds (ORM) or only a cache-key generation of roughly 4 microseconds on every call.

Part of [Database Access and Transactions for APIs](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: `create_engine(url)` returns an `Engine` that owns a `Dialect`, a `Pool`, and an `LRUCache` of `Compiled` objects; `Connection.execute(stmt)` computes a structural cache key (literal values excluded), compiles on a miss, binds the extracted literals, and runs the DBAPI cursor; `Session.execute(stmt)` wraps the same call with ORM pre-steps (autoflush, load options) and a post-step that turns the `CursorResult` into entities.
- Contract rule: build the statement fresh on every call with literals as plain values or `bindparam()`, never interpolate values into SQL text, give every custom construct `inherit_cache = True` (or a real `_traverse_internals`), and size `query_cache_size` to the number of distinct statement shapes your service emits.
- Trap: a custom construct without `inherit_cache` emits an `SAWarning` (code `cprf`) once and then reports `NO_CACHE_KEY` on every execution, and an f-string in `text()` creates one cache entry per value; in the lab, five interpolated values made five misses and five entries where five bound values made one miss, four hits, and one entry.
- Portability: the lab passes 28 of 28 tests on CPython 3.14.6 and macOS arm64 with SQLAlchemy 2.1.8; the 2.0.57 differences (`float` maps to `Float`, not `Double`; ORM compile-state classes lose their leading underscore; `Row` has a different base) were read from source at both tags, and no other interpreter or SQLAlchemy leg was run (lab checks were paused by the user on 2026-11-11).
- When not to use it: do not load entities on a hot read path that only serializes columns (100 rows cost 213 microseconds as entities, 97 as columns, 68 as Core rows), and do not reach for the ORM unit of work for bulk loads; use Core `insert()` with `executemany` or `RETURNING` ([[High-Throughput-Bulk-Writes-Upserts-and-RETURNING-in-SQLAlchemy-2-x]]).

## Mental model

```mermaid
flowchart TD
    A["select(Account).where(...)<br/>Select statement object"] --> B{"_propagate_attrs<br/>compile_state_plugin"}
    B -->|"orm: entity or attribute inside"| C["Session.execute<br/>_execute_internal: autoflush, load options"]
    B -->|"absent: Table or Column only"| D["Connection.execute<br/>_execute_clauseelement"]
    C --> D
    D --> E["_compile_w_cache<br/>key = dialect, cache_key, column_keys,<br/>translate_map, executemany"]
    E -->|hit| G["_init_compiled<br/>bind extracted literals"]
    E -->|miss, no key, disabled| F["SQLCompiler.visit_select<br/>CompileState.create_for_statement"]
    F -->|"ORM plugin: _ORMSelectCompileState<br/>rewrites to a Core Select"| G
    G --> H["DBAPI cursor.execute<br/>CursorResult of Row"]
    H -->|"Connection path: rows of columns"| J["caller"]
    H -->|"Session path: orm_setup_cursor_result<br/>loading.instances"| I["ChunkedIteratorResult<br/>entities or Row"]
    I --> J
```

A statement object carries a small dictionary, `_propagate_attrs`, that is empty for `select(table)` and set to `{"compile_state_plugin": "orm", "plugin_subject": <Mapper>}` as soon as a mapped class or an instrumented attribute is coerced into it.
`Session.execute` reads that marker to pick the ORM compile-state class, runs its pre-step, and then calls the same `Connection.execute` a Core caller would; `Connection.execute` never branches on the marker itself, which reaches it only through the cache key and the compile-state lookup on a miss, so two statements that print identical SQL but differ in the marker get separate cache entries.
On a miss the compiler asks `CompileState.create_for_statement` for the registered plugin class, and for an ORM select that class converts the ORM-level `Select` into a plain Core `Select` before the string is rendered, which is why the SQL text is the same either way.
The only fork after the cursor runs is on the way out: a `Connection` hands back the `CursorResult` of plain `Row` objects, while the `Session` passes it through `loading.instances`, which builds entities, applies the identity map, and returns a `ChunkedIteratorResult`.

## How it works

### The layers and what each owns

SQLAlchemy 2.x is a stack with a one-way dependency: the ORM (`sqlalchemy.orm`) is built on Core (`sqlalchemy.sql` for statements and compilation, `sqlalchemy.engine` for execution, `sqlalchemy.pool`, and `sqlalchemy.dialects`), and the ORM runs its statements on a Core `Connection` obtained from the `Session`, not on a private path to the DBAPI.
`Session._execute_internal` ends in `compile_state_cls.orm_execute_statement(...)`, whose base implementation is `conn.execute(statement, params or {}, execution_options=execution_options)` followed by `orm_setup_cursor_result`, and for a non-ORM statement it calls `conn.execute` directly `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/session.py, Session._execute_internal)` `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/context.py, _AbstractORMCompileState.orm_execute_statement)`.
The ownership split is:

| Object | Layer | Owns |
|---|---|---|
| `Engine` | Core `engine` | the `Dialect`, the `Pool`, the compiled cache, default execution options |
| `Dialect` | Core `engine` / `dialects` | the DBAPI module, SQL compiler class, execution-context class, paramstyle, `supports_statement_cache` |
| `Pool` | Core `pool` | DBAPI connections ([[Connection-Pooling-Internals-QueuePool-AsyncAdaptedQueuePool-and-Pre-Ping]]) |
| `Connection` | Core `engine` | one checked-out DBAPI connection, autobegin transaction state, execution events |
| `Select`, `Insert`, `Table`, `Column` | Core `sql` | immutable statement and schema objects, cache keys |
| `SQLCompiler` / `Compiled` | Core `sql` | SQL string, result-column map, `compile_state` |
| `CursorResult`, `Row` | Core `engine` | rows from the cursor, tuple-like access |
| `Mapper`, `registry`, `DeclarativeBase` | ORM | class-to-`Table` mapping, attribute instrumentation, configuration |
| `Session` | ORM | identity map, unit of work, transaction scope ([[Session-Internals-Identity-Map-Unit-of-Work-Flush-and-Expire-On-Commit]]) |
| `_ORMSelectCompileState` | ORM | rewriting an ORM `Select` into a Core `Select`, building the entity-loading plan |

### create_engine: URL, dialect, pool, and lazy connection

`create_engine` runs `u = _url.make_url(url)`, instantiates URL plugins, and calls `u._get_entrypoint()` then `entrypoint.get_dialect_cls(u)` (or `get_async_dialect_cls` for the async extension); the `drivername` `sqlite+pysqlite` selects `SQLiteDialect_pysqlite`, where the part before `+` is the backend and the part after is the DBAPI driver `(sqlalchemy 2.1.8 lib/sqlalchemy/engine/create.py, create_engine)`.
It then imports the DBAPI through the dialect's `import_dbapi` classmethod, builds the dialect with `dialect_cls(**dialect_args)`, and defines a `connect` closure that fires `do_connect` events and calls `dialect.connect(*cargs, **cparams)`.
The pool class comes from `dialect.get_dialect_pool_class(u)` unless the caller passes `poolclass`; the lab reads `QueuePool` for a SQLite file URL and `SingletonThreadPool` for `sqlite://` (the memory default), and passes `StaticPool` explicitly to share one in-memory connection.
The final step is `engine = engineclass(pool, dialect, u, **engine_args)`, followed by `event.listen(pool, "connect", ...)` for the dialect's `on_connect` hook and for a `first_connect` function registered with `_once_unless_exception=True`.
`first_connect` wraps the raw DBAPI connection in a `Connection` created with `_allow_autobegin=False`, calls `dialect.initialize(c)` (version probes, server defaults), and rolls back.

Nothing in that sequence opens a socket or a file: the documentation says `Engine` and `Pool` "have a lazy initialization behavior" and connect on first `Engine.connect()` or use by a `Session` (https://docs.sqlalchemy.org/en/21/core/engines.html).
The lab registers a pool `connect` listener on a fresh engine, asserts it has not fired, calls `engine.connect()`, and asserts it fired once.
The consequence for APIs is that a typo in a hostname or a revoked credential is not detected at import time; the first request pays for both the connect and the one-time `dialect.initialize` round trips, so run a `SELECT 1` readiness probe during startup.

`Engine.__init__` is where the compiled cache is created: `query_cache_size: int = 500`, and when it is nonzero `self._compiled_cache = util.LRUCache(query_cache_size, size_alert=self._lru_size_alert)`, otherwise `None` `(sqlalchemy 2.1.8 lib/sqlalchemy/engine/base.py, Engine.__init__)`.
The cache belongs to the `Engine`, not to the process: two engines never share entries, which the lab shows by executing one statement object on engine A, engine B, and engine A again and reading `[MISS, HIT]` for A and `[MISS]` for B.

### Connection: autobegin and the Core transaction contract

`Engine.connect()` returns a `Connection` that has checked a DBAPI connection out of the pool but has not begun anything.
The first `execute` calls `_autobegin`, which does `self.begin()` when `_allow_autobegin` is set and no begin is in progress `(sqlalchemy 2.1.8 lib/sqlalchemy/engine/base.py, Connection._autobegin)`.
There is no autocommit in 2.x: the documentation calls the pattern "commit as you go", where you call `Connection.commit()` yourself, and `Connection.close()` "unconditionally" releases transactional state through the DBAPI `rollback()` (https://docs.sqlalchemy.org/en/21/core/connections.html).
The lab proves both directions on a SQLite file: `conn.in_transaction()` is `False` before the first execute and `True` after it, an uncommitted `INSERT` is gone when a second connection counts the rows, and after `conn.commit()` the count is `1`.
`Engine.begin()` is the "begin once" form: the lab commits on a clean exit and rolls back when the body raises `RuntimeError`.
How a web framework should scope these calls is the subject of [[Request-Scoped-Transaction-Patterns-Commit-As-You-Go-vs-Unit-of-Work]]; here the point is that a `Session` is a client of this same `Connection` object, and `Session.connection()` returns it.
In the lab, a Core `insert()` executed through `session.connection()` is visible to the next ORM `select(Account.name)` and is undone together with ORM work by a single `session.rollback()`, which is only true if both ran on one DBAPI connection and one transaction.

### Statement construction is pure and generative

`select()` returns a `Select`; each method such as `where`, `order_by`, or `execution_options` is decorated with `@_generative`, which does `self = self._generate()`, runs the method on the copy, and asserts it returned that copy `(sqlalchemy 2.1.8 lib/sqlalchemy/sql/base.py, _generative)`.
The original is never mutated, so a module-level `base = select(Account)` is safe to share across threads and requests, and building statements touches no cursor: the lab compiles `base` and `base.where(...)` and sees an empty execution log.
Operators on column expressions produce `BinaryExpression` objects whose right-hand side is a `BindParameter` with an anonymous name; the lab compiles `select(Account).where(Account.id == 5)` for the SQLite dialect and gets the SQL below with `{"id_1": 5}` as the extracted parameter.
That separation of SQL structure from literal values is the whole basis of the cache.

### The compile cache: key, lookup, verdicts

`Connection.execute` distills the parameters with `_distill_params_20`, then calls `statement._execute_on_connection`; `ClauseElement._execute_on_connection` raises `ObjectNotExecutableError` unless `supports_execution`, and otherwise calls `connection._execute_clauseelement(self, distilled_params, execution_options)` `(sqlalchemy 2.1.8 lib/sqlalchemy/sql/elements.py, ClauseElement._execute_on_connection)`.
`_execute_clauseelement` merges the statement's, the connection's, and the call's execution options, fires `before_execute`, collects the sorted parameter names as `keys`, sets `for_executemany` when more than one parameter set is passed, and picks the cache with `exec_opts.get("compiled_cache", self.engine._compiled_cache)` `(sqlalchemy 2.1.8 lib/sqlalchemy/engine/base.py, Connection._execute_clauseelement)`.
It then calls `elem._compile_w_cache(dialect=..., compiled_cache=..., column_keys=keys, for_executemany=..., schema_translate_map=..., linting=...)` and hands the result to `_execute_context` together with `dialect.execution_ctx_cls._init_compiled`.

`_compile_w_cache` is the heart of it `(sqlalchemy 2.1.8 lib/sqlalchemy/sql/elements.py, ClauseElement._compile_w_cache)`:

1. If a cache is present and `dialect._supports_statement_cache`, it calls `self._generate_cache_key()`; otherwise the key is `None`.
2. A real key is a `CacheKey(key, bindparams, params)` named tuple: `key` is a hashable structural tuple, `bindparams` is the list of extracted `BindParameter` objects holding this call's literal values, and `params` is the dictionary form.
3. The lookup key is `(dialect, cache_key, tuple(column_keys), bool(schema_translate_map), for_executemany)`; the dialect instance, the sorted parameter names (which fix the column list of an `INSERT` or `UPDATE`), schema translation, and the `executemany` flag are all part of identity.
4. On a miss it compiles with `self._compiler(dialect, cache_key=..., ...)`, asserts the stored `Compiled` holds no parameters of the current call (`assert not compiled_sql._collect_params`, so a cached object never leaks one caller's values to the next), and stores it.
5. It returns `(compiled_sql, extracted_params, param_dict, cache_hit)`, and `_init_compiled` later maps the new literals onto the cached SQL string through `extracted_parameters`.

The `cache_hit` value is a `CacheStats` enum with five members `(sqlalchemy 2.1.8 lib/sqlalchemy/engine/interfaces.py, CacheStats)`: `CACHE_HIT`, `CACHE_MISS`, `CACHING_DISABLED` (cache is `None`, from `query_cache_size=0` or `compiled_cache=None`), `NO_CACHE_KEY` (the statement contains an element that cannot produce a key), and `NO_DIALECT_SUPPORT` (the dialect class did not set `supports_statement_cache`).
`DefaultExecutionContext._get_cache_stats` renders them as the badges in engine logs (format strings `%.5fs` for elapsed time and `%.4gs ago` for a hit): `raw sql`, `no key 0.00012s`, `generated in 0.00012s`, `cached since 12.5s ago`, `caching disabled 0.00012s` (with the reason in parentheses when `_cache_disable_reason` is set), and `dialect sqlite+pysqlite does not support caching 0.00012s` `(sqlalchemy 2.1.8 lib/sqlalchemy/engine/default.py, DefaultExecutionContext._get_cache_stats)`.
The lab's `ExecutionRecorder` reads `context.cache_hit` from a `before_cursor_execute` listener, so every verdict in this note is the value the engine itself assigned.

Two properties of the key matter for API code.
First, literal values are excluded: `select(Account).where(Account.id == 1)` and `... == 2` have equal `.key` tuples and different `bindparams` values (`[1]` versus `[2]`), while `>` instead of `==` or a different table changes the key.
Second, `IN` lists do not change the key: the lab runs `id.in_([1])`, `in_([1, 2])`, and `in_([1, 2, 3])` and gets `[MISS, HIT, HIT]` with one cache entry, because the list renders as a single "expanding" parameter that is expanded at execution time.

`HasCacheKey.inherit_cache` governs custom constructs `(sqlalchemy 2.1.8 lib/sqlalchemy/sql/cache_key.py, HasCacheKey._generate_cache_attrs)`.
If a subclass sets `inherit_cache = True` it reuses its parent's key traversal; if it defines `_cache_key_traversal` or `_traverse_internals` in its own `__dict__` it uses those; if it does neither and `inherit_cache` is `None`, the class gets `NO_CACHE` and `util.warn(..., code="cprf")` fires once: "Class UncacheableColumn will not make use of SQL compilation caching as it does not set the 'inherit_cache' attribute to ``True``".
The dialect has the same rule at class level: `DefaultDialect._supports_statement_cache` reads `supports_statement_cache` from the dialect class's own `__dict__`, so a subclass of a caching dialect that does not redeclare it triggers the same `cprf` warning and `NO_DIALECT_SUPPORT` `(sqlalchemy 2.1.8 lib/sqlalchemy/engine/default.py, DefaultDialect._supports_statement_cache)`.
The lab executes a `ColumnClause` subclass without the flag twice (`[NO_CACHE_KEY, NO_CACHE_KEY]`, two distinct `Compiled` objects, and a `pytest.warns(SAWarning, match="inherit_cache")`) and a sibling subclass with `inherit_cache = True` (`[CACHE_MISS, CACHE_HIT]`).

### Cache storage: LRUCache, size, and scope

`LRUCache` is a `typing.MutableMapping` over an internal `_data` dict whose `__getitem__` and `get` stamp each entry with an incrementing counter, with `capacity`, `threshold = 0.5`, and an optional `size_alert` `(sqlalchemy 2.1.8 lib/sqlalchemy/util/_collections.py, LRUCache)`.
Every `__setitem__` calls `_manage_size`, but it does not evict on every insert: `_manage_size` takes the mutex without blocking (`self._mutex.acquire(False)`, so a contended prune is simply skipped), and only when `len(self) > capacity + capacity * threshold` does it call `size_alert` once, sort entries by counter descending, and delete everything past `capacity`.
For the default of 500 that means the cache can hold up to 750 entries and prunes back to the 500 most recently used when entry 751 arrives; the documentation states the same "factor of 150%" rule (https://docs.sqlalchemy.org/en/21/core/connections.html).
`Engine._lru_size_alert` logs at INFO "Compiled cache size pruning from %d items to %d.  Increase cache size to reduce the frequency of pruning.", which is the signal that `query_cache_size` is too small.
The lab uses `query_cache_size=2`: four distinct shapes leave exactly `2` entries (the fourth insert crossed `2 + 1`), then replaying shapes 1, 4, and 3 gives `[MISS, HIT, HIT]`, so the least recently used entry was evicted and the two newest survived.

Scope rules:

- The default cache is per `Engine`; `query_cache_size=0` sets `_compiled_cache = None` and every execution reports `CACHING_DISABLED` (lab).
- `compiled_cache` is an execution option that may be a plain dict or `None`, accepted on `Connection.execution_options()` and on `Session.execute(..., execution_options=...)`; passing it on a statement raises `ArgumentError: 'compiled_cache' execution option may only be specified on Connection.execution_options(), not per statement.` `(sqlalchemy 2.1.8 lib/sqlalchemy/sql/base.py, Executable.execution_options)`, which the lab hit while being written.
- The unit of work keeps separate per-mapper caches: after `session.add_all(...); session.commit()` the lab's `INSERT` was a `CACHE_MISS` that left `engine_cache_size(engine) == 0`, and only the next `session.get(...)` `SELECT` made it `1`; the documentation says the same ("a separate cache that is local to each mapper") (https://docs.sqlalchemy.org/en/21/core/connections.html).
- The ORM turns the cache off for pathological loader-option paths: `orm_pre_session_exec` sets `compiled_cache=None` with `_cache_disable_reason = "excess depth for ORM loader options"` when `len(statement._compile_options._current_path) > 10` `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/context.py, _ORMCompileState.orm_pre_session_exec)`.
- Memory: the documentation measured "about 12K" per moderate Core statement and "about 20K" per small ORM statement, so 500 entries is on the order of 6 to 10 MB per engine (documented, not measured here).

`ClauseElement` inherits `MemoizedHasCacheKey`, so each statement object memoizes its own `_generate_cache_key`; the memo is dropped in `__getstate__` so pickled statements do not carry it `(sqlalchemy 2.1.8 lib/sqlalchemy/sql/elements.py, ClauseElement.__getstate__)`.
That is why rebuilding the statement in the request function costs a key generation each time (about `4.3` microseconds for both Core and ORM in the measurement below), while reusing one module-level statement object would amortize even that.
Values that cannot be cached are the documented `no key` cases: DDL, user constructs without `inherit_cache`, `Values`, and multi-values `Insert.values()` (https://docs.sqlalchemy.org/en/21/core/connections.html).

### From `select(Account)` to SQL: the ORM compile plugin

An ORM entity enters a statement through `Mapper.__clause_element__`, which annotates the mapped selectable with `entity_namespace`, `parententity`, and `parentmapper` and calls `._set_propagate_attrs({"compile_state_plugin": "orm", "plugin_subject": self})` `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/mapper.py, Mapper.__clause_element__)`.
An instrumented attribute such as `Account.name` does the same through `QueryableAttribute._memoized_attr__propagate_attrs`, so `select(Account.name)` is ORM-enabled while `select(Account.__table__.c.name)` is not; the lab's `plugin_of()` returns `"orm"` for the first and `None` for the second `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/attributes.py, QueryableAttribute)`.
The marker is part of the cache key: the `_PROPAGATE_ATTRS` branch of the key generator appends `obj["compile_state_plugin"]` and the `plugin_subject`'s own key `(sqlalchemy 2.1.8 lib/sqlalchemy/sql/_cache_key_cy.py, BaseHasCacheKey._gen_cache_key)`.
So `select(Account)` and `select(Account.__table__)` render the same SQL text but occupy two cache entries, which the lab shows as `[MISS, MISS]` with `engine_cache_size == 2` after executing both on one `Connection`.

Compilation picks the plugin through `CompileState.create_for_statement`: when `statement._propagate_attrs` is non-empty it looks up `plugins[(plugin_name, statement._effective_plugin_target)]`, where `_effective_plugin_target` is the statement's `__visit_name__` (`"select"`), falling back to `("default", "select")` `(sqlalchemy 2.1.8 lib/sqlalchemy/sql/base.py, CompileState.create_for_statement)`.
The ORM registers `@sql.base.CompileState.plugin_for("orm", "select")` on `_ORMSelectCompileState` `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/context.py, _ORMSelectCompileState)`.
`SQLCompiler.visit_select` calls `select_stmt._compile_state_factory(select_stmt, self, ...)` and then reassigns `select_stmt = compile_state.statement`; its source comment says `for ORM use this will convert from an ORM-state SELECT to a regular "Core" SELECT` `(sqlalchemy 2.1.8 lib/sqlalchemy/sql/compiler.py, SQLCompiler.visit_select)`.
The compiler stores the top-level state as `self.compile_state`, and the lab reads its class name from `context.compiled.compile_state` after execution: `_ORMSelectCompileState` for `select(Account)` and `SelectState` for `select(core_account)`.
Because the compile state is cached on the `Compiled` object, the ORM-specific planning (entity column lists, loader strategies, adapters) is part of what a cache hit skips.

### Session.execute: the ORM wrapper around the same call

`Session._execute_internal` coerces the statement with `coercions.expect(roles.StatementRole, statement)`, checks `statement._propagate_attrs.get("compile_state_plugin") == "orm"`, and obtains `compile_state_cls` with `CompileState._get_plugin_class_for_plugin(statement, "orm")`; otherwise `compile_state_cls` is `None` `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/session.py, Session._execute_internal)`.
It merges session-level execution options (new in 2.1: `Session(execution_options=...)`, https://docs.sqlalchemy.org/en/21/changelog/migration_21.html), runs `do_orm_execute` hooks, and calls `compile_state_cls.orm_pre_session_exec(...)` (consume `populate_existing`, `autoflush`, `yield_per`, set `bind_arguments["mapper"]` from `plugin_subject`, and autoflush when enabled).
Then `bind = self.get_bind(**bind_arguments)`, `conn = self._connection_for_bind(bind)`, and `compile_state_cls.orm_execute_statement(...)`, which is `conn.execute(...)` plus `orm_setup_cursor_result`.
For a Core statement the path is `self._autoflush()` (in 2.1.8 unconditional, source comment "Issue #9809: unconditionally autoflush for Core statements"; the 2.0.57 method has neither the comment nor an autoflush call on the Core branch) followed by plain `conn.execute` or `conn.scalar`.
`orm_setup_cursor_result` builds a `QueryContext` from the cached `compile_state` and calls `loading.instances(result, querycontext)`, which constructs a `ChunkedIteratorResult(row_metadata, chunks, source_supports_scalars=single_entity, raw=cursor, ...)` `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/loading.py, instances)`.
When `context.requires_uniquing` is set (joined eager loading of collections) it installs a `require_unique` filter that raises `InvalidRequestError: The unique() method must be invoked on this Result, as it contains results that include joined eager loads against collections`; the loading-strategy consequences are in [[Eliminating-N-Plus-1-Queries-Selectinload-Joinedload-Subqueryload-and-Raiseload]].
Autoflush, the identity map, and what `loading.instances` does per row are in [[Session-Internals-Identity-Map-Unit-of-Work-Flush-and-Expire-On-Commit]].

The unification is visible in the lab with one statement and two executors.
`conn.execute(select(Account))` returns a `CursorResult` whose keys are `["id", "name", "nickname", "balance"]` and whose first row equals `(1, "user1", None, 1.0)`: the `Connection` ran the ORM compile plugin for SQL but has no ORM loader, so you get columns.
`session.execute(select(Account))` returns a `ChunkedIteratorResult` whose keys are `["Account"]` and whose row element `[0]` is an `Account` instance; `session.scalars(...)` strips the one-element row.
`select(Account.id, Account.name)` returns equal rows through either executor, and `select(Account.__table__)` through a `Session` returns plain columns, because a `Table` is never turned into an entity.
The migration guide states the design intent: "The `select()` construct now suits both the Core and ORM use cases, which when invoked via the `Session.execute()` method will return ORM-oriented results", and legacy `Query` stays around as a legacy API (https://docs.sqlalchemy.org/en/21/changelog/migration_20.html).
In 2.1 the migration notes say `Query.filter_by()` behavior is deliberately left unchanged while `Select.filter_by()` now searches all FROM entities (https://docs.sqlalchemy.org/en/21/changelog/migration_21.html).

### Result and Row

A Core `CursorResult` yields `Row` objects; in 2.1.8 `Row(BaseRow, _RowBase[Unpack[_Ts]], Generic[Unpack[_Ts]])` with `BaseRow` imported from the Cython module `sqlalchemy.engine._row_cy`, where `_RowBase` is `typing.Tuple` only under `TYPE_CHECKING` and `collections.abc.Sequence` at runtime, and in 2.0.57 `Row(BaseRow, Sequence[Any], Generic[_TP])` with `BaseRow` imported from `._py_row` or `sqlalchemy.cyextension.resultproxy` `(sqlalchemy 2.1.8 lib/sqlalchemy/engine/row.py, Row)` `(sqlalchemy 2.0.57 lib/sqlalchemy/engine/row.py, Row)`.
The installed 2.1.8 wheel ships `engine/_row_cy`, `engine/_result_cy`, `engine/_processors_cy`, `engine/_util_cy`, `sql/_cache_key_cy`, `sql/_util_cy`, `util/_collections_cy`, and `util/_immutabledict_cy` as compiled `cpython-314-darwin.so` files next to their `.py` sources, so hot paths of both the cache-key generator and row access are compiled per interpreter version.
A row supports attribute access (`row.name`), integer index (`row[1]`), and `row._mapping["name"]`, and it compares equal to a tuple, which the lab uses to assert Core and Session results are interchangeable for column selects.
2.1 changes the static type of a row from `Row[Tuple[int, str]]` to `Row[int, str]` with PEP 646, with a documented limit of ten typed expressions for `select()` and eight for `Insert.returning()` (https://docs.sqlalchemy.org/en/21/changelog/migration_21.html).

### Declarative: how `Mapped[T]` becomes a Table, a Mapper, and descriptors

Defining `class Account(Base)` where `Base(DeclarativeBase)` runs `DeclarativeBase.__init_subclass__`, which calls `_ORMClassConfigurator._as_declarative(cls._sa_registry, cls, cls.__dict__)` `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/decl_api.py, DeclarativeBase.__init_subclass__)`.
`_as_declarative` returns an `_DeclarativeMapperConfig` (or `_DeferredDeclarativeConfig` for deferred reflection) `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/decl_base.py, _ORMClassConfigurator._as_declarative)`.
In 2.0.57 the same hook calls a module-level `_as_declarative(...)` function that builds `_ClassScanMapperConfig` `(sqlalchemy 2.0.57 lib/sqlalchemy/orm/decl_base.py, _as_declarative)`.
The configurator scans the class dictionary and annotations, builds a `Table` from `__tablename__` and the `mapped_column()` objects, constructs the `Mapper`, and installs `__table__` and `__mapper__`; each mapped property then instruments the class: `ColumnProperty.instrument_class` calls `attributes._register_descriptor(mapper.class_, self.key, comparator=..., parententity=mapper, doc=...)`, which installs an `InstrumentedAttribute` `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/properties.py, ColumnProperty.instrument_class)`.
Hence the two faces of `Mapped[T]`: on the class, `Account.name` is an `InstrumentedAttribute` whose `.property` is a `ColumnProperty` and whose `__clause_element__()` returns an annotated column (so `Account.name == "x"` is SQL); on an instance, `obj.name` reads `obj.__dict__`, so `inspect(obj).dict` holds `_sa_instance_state` plus only the attributes that were set, and an unset `nickname` reads as `None` without being stored.
The lab asserts all of that, including `Account.__mapper__ is inspect(Account)` and `mapper.local_table is Account.__table__`.
The 2.0 typing story is that the `Mapped[]` annotations are understood by type checkers without a plugin; the 2.0 notes warn that SQLAlchemy stub packages must be uninstalled for this to work (https://docs.sqlalchemy.org/en/20/changelog/whatsnew_20.html).

Type and nullability resolution happens per column in `MappedColumn._init_column_for_annotation`: `nullable = includes_none(de_stringified_argument)` is applied only `if not self._has_nullable`, then `our_type = de_optionalize_union_types(...)` strips `None`, `Annotated` (PEP 593) and PEP 695 aliases are unwrapped, and the base type is looked up by `registry._resolve_type_with_events`, which first lets `resolve_type_annotation` listeners (new `RegistryEvents` in 2.1) return a type and otherwise calls `registry._resolve_type`, which walks `python_type.__mro__` and checks `self.type_annotation_map` first and `sqltypes._type_map_get(pt)` second `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/properties.py, MappedColumn._init_column_for_annotation)` `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/decl_api.py, registry._resolve_type_with_events)` `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/decl_api.py, registry._resolve_type)`.
The nullability precedence documented for `mapped_column` is: an explicit `nullable=` wins; `primary_key=True` implies `NOT NULL`; otherwise `Optional[...]` (or `X | None`) means `NULL` and its absence means `NOT NULL` (https://docs.sqlalchemy.org/en/21/orm/declarative_tables.html).
The built-in map is `int: Integer()`, `float: Double()` (in 2.1.8), `bool: BOOLEANTYPE`, `str: _STRING` (a bare `String()`, which the lab compiles to `VARCHAR` with no length), `decimal.Decimal: Numeric()`, `datetime.datetime`, `date`, `time`, `timedelta: Interval()`, `bytes: LargeBinary()`, `uuid.UUID: Uuid()`, and `enum.Enum` / `Literal: Enum(...)` `(sqlalchemy 2.1.8 lib/sqlalchemy/sql/sqltypes.py, _type_map)`.
In 2.0.57 the `float` entry is `Float()` `(sqlalchemy 2.0.57 lib/sqlalchemy/sql/sqltypes.py, _type_map)`; the 2.1 notes document the user-visible side as "Python float literals now render as DOUBLE in CAST expressions" (https://docs.sqlalchemy.org/en/21/changelog/migration_21.html), and the lab asserts `type(cols.balance.type) is Double` on 2.1.8 and would assert `Float` on 2.0.
A `type_annotation_map` on the base overrides the defaults per registry: the lab's `WideBase` maps `str` to `String(40)` and `float` to `Numeric(12, 2)`, giving `VARCHAR(40)` and `NUMERIC(12, 2)` while `Account` keeps `VARCHAR`.

Mapper configuration is deferred.
Mapping a class creates the `Mapper` immediately, but `relationship()` targets, back-populates, and join conditions are resolved later by `registry.configure()`; `Mapper._check_configure` runs `_configure_registries({self.registry}, cascade=True)` when `self.registry._new_mappers` is set, and it is triggered by the first instantiation, the first query, or an explicit call `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/mapper.py, Mapper._check_configure)`.
The lab's `Parent` and `Child` report `configured is False` after import, both become `True` after `Parent()`, and a mapped class whose relationship target is the string `"DoesNotExist"` is defined without error but raises `InvalidRequestError` (message mentions `DoesNotExist`) from `registry.configure()`.
In production that means a wrong relationship string fails on the first request that touches the registry, not at import; call `registry.configure()` (or `sqlalchemy.orm.configure_mappers()`) in the application factory and in one test.

### Events: where to observe each stage

The four Core execution events fire in a fixed order that the lab records: `before_execute` (statement level, can replace the statement), `before_cursor_execute` (SQL string and parameters, has `context`), `after_cursor_execute`, `after_execute`.
`context.cache_hit`, `context.compiled`, and `context.compiled.compile_state` are available in the cursor events, which is exactly what the lab's recorder uses.
`create_engine(echo=True)` or the `sqlalchemy.engine` logger at INFO prints the badge; `hide_parameters=True` on `create_engine` suppresses bound values in logs and exception messages `(sqlalchemy 2.1.8 lib/sqlalchemy/engine/base.py, Engine.__init__)`.
The installed `opentelemetry-instrumentation-sqlalchemy` 0.66b2 (pinned in the lab workspace) registers `before_cursor_execute` (with `retval=True`), `after_cursor_execute`, `handle_error`, and pool `connect`, `close`, `checkin`, and `checkout` listeners on the engine in `EngineTracer.__init__` `(opentelemetry-instrumentation-sqlalchemy 0.66b2 opentelemetry/instrumentation/sqlalchemy/engine.py, EngineTracer.__init__)`.

## Numbers and limits

Measured on 2026-11-29 by the independent verifier (one run of `uv run --frozen python` on a script that calls the lab's `measure_overhead(iterations=2000, repeats=5)`, from `labs/`) on an Apple M3 Pro, macOS 27.3 (Darwin 27.3.0, arm64), CPython 3.14.6 (uv), SQLAlchemy 2.1.8, SQLite 3.53.1 (`sqlite3.sqlite_version`), in-memory database on a `StaticPool`; each value is the minimum over 5 repeats of the mean time per call, and each call builds a fresh statement, executes it, and fetches all rows.
ORM scenarios run on one reused `Session` with `expunge_all()` per call so entities are rebuilt, and Core scenarios run on one reused `Connection`; the ORM numbers therefore include `Session` bookkeeping such as the autoflush check.
This is one run on one machine with no noise controls; read the ratios, not the absolute values.

| Scenario | ns per call | Notes |
|---|---|---|
| Build `select(core_account).where(...)` | `6146` | statement construction only |
| Build `select(Account).where(...)` | `7592` | ORM attribute coercion adds `_propagate_attrs` |
| Build + `_generate_cache_key()` Core / ORM | `10474` / `11867` | key alone is about `4328` / `4275` after subtracting build |
| Build + `.compile(dialect=sqlite)` Core / ORM | `44114` / `77210` | compile alone is about `37968` / `69618` after subtracting build |
| Point lookup, Core `Connection`, cached | `26478` | 1 row |
| Point lookup, Core, `compiled_cache=None` | `79371` | `3.0x` the cached call; the cache saves about `67%` |
| Point lookup, ORM entity via `Session`, cached | `53685` | `2.03x` the cached Core call |
| Point lookup, ORM entity, `compiled_cache=None` | `146205` | `2.7x` the cached ORM call; the cache saves about `63%` |
| Point lookup, ORM column select via `Session`, cached | `51097` | `0.95x` the entity call at one row |
| 100-row range, Core, cached | `67925` | |
| 100-row range, ORM entity, cached | `212924` | `3.1x` Core |
| 100-row range, ORM columns, cached | `97308` | `1.43x` Core and `0.46x` the entity call |

Counts and limits:

| Quantity | Value | Source |
|---|---|---|
| Executions of one shape, 1000 runs, cached | `999` `CACHE_HIT`, `1` `CACHE_MISS`, `1` distinct `Compiled`, for both Core and ORM | lab `profile_cache`, measured 2026-11-29 |
| Executions of one shape, 1000 runs, `compiled_cache=None` | `1000` `CACHING_DISABLED`, `1000` distinct `Compiled`, for both Core and ORM | lab `profile_cache`, measured 2026-11-29 |
| Default `query_cache_size` | `500`; prune triggers above `750`, prunes to `500` | `(sqlalchemy 2.1.8 lib/sqlalchemy/engine/base.py, Engine.__init__)`, `(sqlalchemy 2.1.8 lib/sqlalchemy/util/_collections.py, LRUCache._manage_size)` |
| Pruning at capacity `2` | `4` distinct shapes leave `2` entries | lab `test_lru_cache_prunes_to_capacity_and_evicts_least_recently_used` |
| `query_cache_size=0` | `_compiled_cache is None`, every execution `CACHING_DISABLED` | lab `test_query_cache_size_zero_turns_caching_off_and_clear_compiled_cache_forces_a_miss` |
| Entries made by 5 interpolated `text(f"SELECT {v}")` | `5` misses, `5` entries; bound `text("SELECT :v")` gives `1` miss, `4` hits, `1` entry | lab `test_interpolated_text_makes_one_cache_entry_per_value_while_bound_parameters_share_one` |
| `IN` list lengths `1`, `2`, `3` | `[MISS, HIT, HIT]`, `1` entry | lab `test_in_list_length_does_not_change_the_cache_key` |
| ORM loader path depth that disables caching | more than `10` path elements, reason `excess depth for ORM loader options` | `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/context.py, _ORMCompileState.orm_pre_session_exec)` |
| Memory per cached statement | about `12K` (Core), about `20K` (small ORM statement) | documented in https://docs.sqlalchemy.org/en/21/core/connections.html, not measured here |
| Typed `Row` arity | `10` expressions for `select()`, `8` for `Insert.returning()` | https://docs.sqlalchemy.org/en/21/changelog/migration_21.html |
| Python floor | 2.1 requires CPython `3.11` or newer (3.10 dropped as of August 2026); 2.0 covered `3.7` through `3.15` | https://docs.sqlalchemy.org/en/21/changelog/migration_21.html |
| SQLite default pools | `QueuePool` for a file URL, `SingletonThreadPool` for `sqlite://` | lab `test_create_engine_connects_lazily_and_picks_dialect_and_pool_from_url` |

The point-lookup gap between cached Core and cached ORM entity (`27.2` microseconds) is not compile time, since both are cache hits; it is the `Session` pre-step, `loading.instances` row-to-entity construction, and identity-map work, which is why a column select through the same `Session` (`51.1` microseconds) lands close to the entity call at one row and far below it at 100 rows.
All timings are in-process SQLite with no network; against a networked server the fixed cost of a round trip dominates a point lookup and shrinks every ratio here, but the per-row entity cost still scales with row count (not measured here).

## Portability

Only the workspace leg ran; no other CPython or SQLAlchemy release was executed.
The lab checks were paused by the user's instruction of 2026-11-11, which limits the lab to one captured run, so every cell below is either "Proven" for that leg or "Source-read" (a claim made by reading both release tags, not by running them) or "Not run".

| Runtime / component | Version / target | Behavior and verification status |
|---|---|---|
| CPython `3.14` | `3.14.6` (workspace venv, `macos-aarch64`) | Proven by lab: `uv run --frozen pytest <test> -q` gives `28 passed` (output in Worked example) |
| CPython `3.12`, `3.13`, `3.15`, `3.15t` free-threaded | contract pins `3.12.16`, `3.13.18`, `3.15.2`, `3.15.2t` | Not run (lab checks paused); the workspace declares `requires-python = ">=3.12,<3.16"` and 2.1 supports `3.11` and newer, so the range is supported on paper but untested here; the installed 2.1.8 wheel carries `cpython-314-darwin` Cython modules, so compiled hot paths are interpreter-specific |
| SQLAlchemy `2.1.8` | pinned in the `sqlalchemy21` group | Proven by lab on `3.14.6`; the installed package was compared byte-for-byte (`cmp`) against the `rel_2_1_8` tag for 22 source files cited here (`engine/base.py`, `engine/create.py`, `engine/default.py`, `engine/interfaces.py`, `engine/row.py`, `engine/url.py`, `sql/base.py`, `sql/cache_key.py`, `sql/_cache_key_cy.py`, `sql/compiler.py`, `sql/elements.py`, `sql/sqltypes.py`, `sql/type_api.py`, `util/_collections.py`, and the `orm` files `attributes.py`, `context.py`, `decl_api.py`, `decl_base.py`, `loading.py`, `mapper.py`, `properties.py`, `session.py`) and was identical |
| SQLAlchemy `2.0.57` | pinned in the `sqlalchemy20` group | Source-read, not run: the cache key tuple, `query_cache_size=500`, `LRUCache` threshold `0.5`, and the `excess depth for ORM loader options` guard are the same at both tags; differences are in the next row |
| 2.0.57 vs 2.1.8 differences | source at both tags | `float` maps to `Float()` in 2.0.57 and `Double()` in 2.1.8 (`sqltypes._type_map`); the ORM compile-state classes are `ORMCompileState` / `ORMSelectCompileState` in 2.0.57 and `_ORMCompileState` / `_ORMSelectCompileState` in 2.1.8 (the lab matches with `endswith("ORMSelectCompileState")`); declarative dispatch is a module function `_as_declarative` building `_ClassScanMapperConfig` in 2.0.57 and `_ORMClassConfigurator._as_declarative` building `_DeclarativeMapperConfig` in 2.1.8; `Row` extends `Sequence[Any]` with a `_py_row` or `cyextension` base in 2.0.57 and an `Unpack`-generic `_RowBase` (`Sequence` at runtime, `Tuple` for type checkers) with the `_row_cy` base in 2.1.8; the `Issue #9809` unconditional Core autoflush (`self._autoflush()` in the non-ORM branch) exists in 2.1.8 `Session._execute_internal`, while the 2.0.57 method has no autoflush call on that branch (the 2.1 changelog lists it under `#9809`, https://docs.sqlalchemy.org/en/21/changelog/changelog_21.html); 2.1 needs the `sqlalchemy[asyncio]` extra for `greenlet` (https://docs.sqlalchemy.org/en/21/changelog/migration_21.html) |
| Engine DDL for `Mapped[float]` | `Float` vs `Double` | 2.1.8: the lab asserts `type(cols.balance.type) is Double`, and the verifier compiled it for SQLite as `DOUBLE`; 2.0.57: source-read, not run: the type is `Float`, and `GenericTypeCompiler.visit_float` returns `visit_FLOAT`, which returns `"FLOAT"`, with no `SQLiteTypeCompiler` override `(sqlalchemy 2.0.57 lib/sqlalchemy/sql/compiler.py, GenericTypeCompiler.visit_FLOAT)` |
| SQLite and `pysqlite` | SQLite `3.53.1`, driver `pysqlite` | Proven by lab for everything above; no server dialect (`asyncpg`, `psycopg`, `aiosqlite`) was exercised, and each third-party or subclassed dialect must set `supports_statement_cache` itself or it reports `NO_DIALECT_SUPPORT` (source-read) |
| ASGI servers (`Uvicorn`, `Hypercorn`, `Granian`) and HTTP/1.1, HTTP/2, HTTP/3 | `uvicorn 0.54.0`, `hypercorn 0.18.0`, `granian 2.8.7` | Not applicable: the lab has no HTTP surface, and nothing in the engine, cache, or compile path depends on the transport |
| Containers (Debian Trixie, Alpine musl libc) | n/a | Not run |

## Worked example

The [implementation](../labs/src/api_labs/f13_database_access_and_transactions_for_apis/sqlalchemy_architecture.py) and the [test](../labs/tests/f13_database_access_and_transactions_for_apis/test_sqlalchemy_2_x_architecture_core_vs_orm_engine_and_unified_select.py) run SQLite in memory (or in a pytest `tmp_path` for the transaction tests) and observe the engine through a `before_cursor_execute` listener, so every claim is checked against what the DBAPI cursor was handed.

The mapped entity and its Core twin (excerpt of `sqlalchemy_architecture.py`; each definition is copied unchanged, with the blank lines between definitions shortened to one):

```python
class Account(Base):
    """ORM entity; `Account.__table__` is the Core `Table` the declarative scan produced."""

    __tablename__ = "account"

    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(30))
    nickname: Mapped[str | None]
    balance: Mapped[float]

core_account = Table(
    "account_core",
    core_metadata,
    Column("id", Integer, primary_key=True),
    Column("name", String(30), nullable=False),
    Column("nickname", String, nullable=True),
    Column("balance", Double, nullable=False),
)
"""A Core-only twin of `Account`: same columns, no mapper, no entity."""
```

The recorder and engine factory (same excerpt rule):

```python
@dataclass(frozen=True)
class Execution:
    """One statement as the DBAPI cursor saw it."""

    statement: str
    cache: CacheStats
    compiled: object | None
    compile_state: str | None

    @property
    def compiled_id(self) -> int | None:
        return None if self.compiled is None else id(self.compiled)

@dataclass
class ExecutionRecorder:
    """Records every `before_cursor_execute` call, in order."""

    entries: list[Execution] = field(default_factory=list[Execution])

    def record(
        self,
        conn: Any,
        cursor: Any,
        statement: str,
        parameters: Any,
        context: Any,
        executemany: bool,
    ) -> None:
        compiled = context.compiled
        state = None if compiled is None else compiled.compile_state
        self.entries.append(
            Execution(
                statement=statement,
                cache=context.cache_hit,
                compiled=compiled,
                compile_state=None if state is None else type(state).__name__,
            )
        )

    def clear(self) -> None:
        self.entries.clear()

    def cache_stats(self) -> list[CacheStats]:
        return [entry.cache for entry in self.entries]

    def distinct_compiled(self) -> int:
        return len({e.compiled_id for e in self.entries if e.compiled_id is not None})

def make_engine(*, query_cache_size: int = 500) -> tuple[Engine, ExecutionRecorder]:
    """In-memory SQLite on one shared connection, both schemas created, recorder cleared."""
    engine = create_engine("sqlite://", poolclass=StaticPool, query_cache_size=query_cache_size)
    recorder = ExecutionRecorder()
    event.listen(engine, "before_cursor_execute", recorder.record)
    Base.metadata.create_all(engine)
    core_metadata.create_all(engine)
    recorder.clear()
    return engine, recorder
```

Test 1, one shape and three literals compile once (copied unchanged from the test file):

```python
@pytest.mark.unit
def test_same_shape_statement_compiles_once_and_hits_the_cache_for_other_literals(
    lab: tuple[Engine, ExecutionRecorder],
) -> None:
    engine, recorder = lab
    with engine.connect() as conn:
        for value in (1, 2, 3):
            conn.execute(select(core_account).where(core_account.c.id == value)).all()
    assert recorder.cache_stats() == [MISS, HIT, HIT]
    assert recorder.distinct_compiled() == 1
    assert engine_cache_size(engine) == 1
```

Test 2, the same SQL from an ORM select and a Core select occupies two cache entries (copied unchanged):

```python
@pytest.mark.unit
def test_orm_select_and_core_select_of_one_table_emit_equal_sql_but_use_separate_cache_entries(
    lab: tuple[Engine, ExecutionRecorder],
) -> None:
    engine, recorder = lab
    orm_stmt = select(Account).where(Account.id == 1)
    core_stmt = select(Account.__table__).where(Account.__table__.c.id == 1)
    assert plugin_of(orm_stmt) == "orm"
    assert plugin_of(core_stmt) is None
    assert compiled_sql(orm_stmt, engine) == compiled_sql(core_stmt, engine)
    with engine.connect() as conn:
        conn.execute(orm_stmt).all()
        conn.execute(core_stmt).all()
    assert recorder.entries[0].statement == recorder.entries[1].statement
    assert recorder.cache_stats() == [MISS, MISS]  # same SQL, two compilations
    assert engine_cache_size(engine) == 2
```

Test 3, a custom construct without `inherit_cache` is never cached (simplified excerpt: each definition copied unchanged, with the two helper classes it uses from near the top of the test file, and the blank lines between definitions shortened to one):

```python
class UncacheableColumn(ColumnClause[Any]):
    """A user-defined construct that never says whether it may reuse its parent's cache key."""

class CacheableColumn(ColumnClause[Any]):
    inherit_cache = True

@pytest.mark.unit
def test_custom_construct_without_inherit_cache_warns_and_is_never_cached(
    lab: tuple[Engine, ExecutionRecorder],
) -> None:
    engine, recorder = lab
    with engine.connect() as conn:
        with pytest.warns(SAWarning, match="inherit_cache"):
            conn.execute(select(UncacheableColumn("id")).select_from(core_account)).all()
        conn.execute(select(UncacheableColumn("id")).select_from(core_account)).all()
        assert recorder.cache_stats() == [NO_KEY, NO_KEY]
        assert recorder.distinct_compiled() == 2
        recorder.clear()
        for _ in range(2):
            conn.execute(select(CacheableColumn("id")).select_from(core_account)).all()
        assert recorder.cache_stats() == [MISS, HIT]
```

Captured test run (CPython 3.14.6, macOS 27.3 arm64, SQLAlchemy 2.1.8, run from `labs/` by the verifier, 2026-11-29):

```text
$ uv run --frozen pytest tests/f13_database_access_and_transactions_for_apis/test_sqlalchemy_2_x_architecture_core_vs_orm_engine_and_unified_select.py -q
............................                                             [100%]
28 passed in 1.01s
```

Captured output of the lab's own functions (`stack_summary`, `compiled_sql`, and `profile_cache(kind, iterations=1000, cached=True / False)`, from a throwaway script that imports the lab module, rerun by the verifier; same machine and interpreter):

```text
{'engine': 'Engine', 'dialect': 'SQLiteDialect_pysqlite', 'driver': 'pysqlite', 'pool': 'StaticPool'}
('SELECT account.id, account.name, account.nickname, account.balance FROM account WHERE account.id = ?', {'id_1': 5})
core CacheProfile(executions=1000, hits=999, misses=1, disabled=0, distinct_compiled=1)
core CacheProfile(executions=1000, hits=0, misses=0, disabled=1000, distinct_compiled=1000)
orm CacheProfile(executions=1000, hits=999, misses=1, disabled=0, distinct_compiled=1)
orm CacheProfile(executions=1000, hits=0, misses=0, disabled=1000, distinct_compiled=1000)
```

Every test is marked `@pytest.mark.unit`; none opens a socket.
The tests that need a second DBAPI connection (autobegin and rollback, `Session.connection()` sharing) use a SQLite file under pytest's `tmp_path`, because a `StaticPool` would share one connection and hide the difference.

## Pitfalls

> [!warning] A custom construct without `inherit_cache` silently disables caching
> Trigger: a `ColumnClause` or `FunctionElement` subclass that does not set `inherit_cache = True`, a dialect subclass that does not set `supports_statement_cache`, or a `TypeDecorator` that does not set `cache_ok` (`TypeDecorator.cache_ok` is the type-level equivalent `(sqlalchemy 2.1.8 lib/sqlalchemy/sql/type_api.py, TypeDecorator.cache_ok)`).
> Symptom: one `SAWarning` with code `cprf` (easy to miss in startup logs), then `[no key ...]` badges and `NO_CACHE_KEY` on every execution; the lab measured two distinct `Compiled` objects for two executions, and cold compilation costs about 38 microseconds (Core) to 70 microseconds (ORM) per call here.
> Fix: set `inherit_cache = True` when the SQL does not depend on attributes local to your subclass, or define `_traverse_internals`; run the suite with warnings as errors for `SAWarning`.
> Source: https://docs.sqlalchemy.org/en/21/faq/performance.html ("Why is my application slow after upgrading to 1.4 and/or 2.x?") and `(sqlalchemy 2.1.8 lib/sqlalchemy/sql/cache_key.py, HasCacheKey._generate_cache_attrs)`.

> [!warning] Interpolating values into `text()` makes one cache entry per value
> Trigger: `text(f"SELECT ... WHERE id = {user_id}")` or any string-built SQL.
> Symptom: `[generated in ...]` on every call, a cache that fills with near-identical entries until `Compiled cache size pruning` appears in INFO logs, and a SQL injection hole; the lab produced `5` misses and `5` entries for five values.
> Fix: bind values with `:name` parameters or Core expressions; `text("... :v")` with a dict gave `1` miss and `4` hits.
> Source: `(sqlalchemy 2.1.8 lib/sqlalchemy/util/_collections.py, LRUCache._manage_size)` and the lab test named in Numbers and limits.

> [!warning] Dynamic query shapes outgrow `query_cache_size`
> Trigger: a search endpoint that adds a `where()`, `order_by()`, or `join()` per optional filter, so `n` optional filters produce up to `2^n` distinct statements.
> Symptom: `generated` badges on a steady-state workload and pruning messages; `LRUCache` evicts the least recently used entry above `750` items with the default `500`.
> Fix: raise `query_cache_size` to cover the real shape count (documented memory is about 12K to 20K per entry), or bound the allowed filter combinations; measure the shape count with engine logging first.
> Source: https://docs.sqlalchemy.org/en/21/core/connections.html (sections "Estimating Cache Performance Using Logging" and "How much memory does the cache use?").

> [!warning] A new `Engine` per request starts with an empty cache and an empty pool
> Trigger: `create_engine(...)` inside a request handler or a dependency.
> Symptom: every request recompiles every statement (the lab: engine A `[MISS, HIT]`, engine B `[MISS]` for the same statement object) and opens a new DBAPI connection; engines that are never disposed also leak pooled connections (an exploratory script that skipped `engine.dispose()` printed `ResourceWarning: unclosed database in <sqlite3.Connection ...>`).
> Fix: one module- or application-scoped `Engine` per database URL, created at startup, disposed at shutdown, shared by all requests ([[Sizing-Connection-Pools-Across-Workers-Pods-and-PgBouncer-Transaction-Mode]]).
> Source: `(sqlalchemy 2.1.8 lib/sqlalchemy/engine/base.py, Engine.__init__)`.

> [!warning] Executing an ORM select on a Core `Connection` returns columns, not entities
> Trigger: `conn.execute(select(Account))`, or passing `engine.connect()` code into a function written for a `Session`.
> Symptom: rows are `(1, "user1", None, 1.0)` tuples and `.scalars()` returns the first column, not `Account` objects; no identity map, no change tracking.
> Fix: use `Session.execute` or `Session.scalars` for entity results, and `select(Account.id, Account.name)` when columns are what you want.
> Source: lab `test_core_connection_returns_columns_and_session_returns_entities_for_one_statement` and https://docs.sqlalchemy.org/en/21/changelog/migration_20.html.

> [!warning] Mapper configuration errors surface on the first query, not at import
> Trigger: a `relationship("Misspelled")`, a missing foreign key, or an unresolved `back_populates`.
> Symptom: the first request that instantiates or queries any class in that registry raises `InvalidRequestError` or `NoForeignKeysError` from deep inside `Mapper._check_configure`, often behind a `500`; the lab defines the broken class without error and only `registry.configure()` raises.
> Fix: call `registry.configure()` (or `sqlalchemy.orm.configure_mappers()`) in the app factory and add one test that imports every model module and configures.
> Source: `(sqlalchemy 2.1.8 lib/sqlalchemy/orm/mapper.py, Mapper._check_configure)`.

> [!warning] Passing `compiled_cache` on a statement raises
> Trigger: `select(...).execution_options(compiled_cache=None)` to "just disable the cache for one query".
> Symptom: `ArgumentError: 'compiled_cache' execution option may only be specified on Connection.execution_options(), not per statement.`
> Fix: `conn.execution_options(compiled_cache=None)` or `session.execute(stmt, execution_options={"compiled_cache": None})`; both are what the lab uses.
> Source: `(sqlalchemy 2.1.8 lib/sqlalchemy/sql/base.py, Executable.execution_options)`.

> [!warning] A one-element `Row` is not the entity
> Trigger: `session.execute(select(Account)).all()` and then `row.name`.
> Symptom: `AttributeError` or a list of `Row` objects instead of `Account` objects; legacy `Query.all()` returned entities directly.
> Fix: `session.scalars(select(Account)).all()`, and call `.unique()` before iterating when the statement uses a joined eager load of a collection.
> Source: https://docs.sqlalchemy.org/en/21/changelog/migration_20.html (the `Result.scalars()` and `Result.unique()` migration notes).

## Security and robustness

- SQL injection: the cache design makes the safe path the fast path, because values travel as bound parameters and never enter the SQL string; the unsafe path is `text()` with interpolation, which is both an injection vector and a cache-pollution surface (injection is not its own item in the OWASP API Security 2023 top ten listed at https://owasp.org/API-Security/editions/2023/en/0x11-t10/, so treat it as a baseline input-handling requirement under every item).
  If a column or table name must come from the caller, map it through an allowlist to a real `Column` object; bind parameters cannot carry identifiers.
- Resource consumption (API4:2023, https://owasp.org/API-Security/editions/2023/en/0xa4-unrestricted-resource-consumption/): an attacker who can vary query shape (free-form sort keys, optional filter combinations) can force one cache entry and one compile per shape; with the default `500` entries and about 12K to 20K each (documented), the bound on cache memory is real but small, while the CPU cost is the `38` to `70` microsecond compile per miss measured here, so cap the set of accepted shapes and cap result size.
  `Result.all()` on an entity `select()` builds every row as an entity; page with `limit()` and `offset` or keyset pagination ([[Eliminating-N-Plus-1-Queries-Selectinload-Joinedload-Subqueryload-and-Raiseload]]), or stream with `yield_per`.
- Object property exposure (API3:2023, https://owasp.org/API-Security/editions/2023/en/0xa3-broken-object-property-level-authorization/): `select(Account)` returns every mapped column, so serializing the entity with a permissive response model leaks columns added later; select explicit columns or use a response schema that whitelists fields.
- Logging (API8:2023 lists error messages that expose sensitive information, https://owasp.org/API-Security/editions/2023/en/0xa8-security-misconfiguration/): `echo=True` and the `sqlalchemy.engine` INFO logger print bound parameter values; set `hide_parameters=True` on production engines that handle PII, and log URLs through `repr(url)`, because `URL.render_as_string` defaults to `hide_password=True` and `__repr__` calls it `(sqlalchemy 2.1.8 lib/sqlalchemy/engine/url.py, URL.render_as_string)`.
- Startup robustness: engines connect lazily and mappers configure lazily, so a health check should execute `SELECT 1` through the engine and call `registry.configure()` before the service reports ready.
- Defense in depth: use a database role with only the privileges the API needs, set statement and lock timeouts at the database, and treat the ORM as a convenience layer, not an authorization layer (row-level authorization belongs in `where()` clauses and database policies).

## The principal's view

The architectural decision is to treat SQLAlchemy as two tools with one wire and to choose per call path, not per codebase.
Use the ORM `Session` where identity, change tracking, and relationship loading earn their cost (write paths with graphs of objects, small read models that are mutated), and use Core statements (`select(Account.id, ...)`, `insert()`, `update()`) on `Connection` or `Session` where the call is a projection or a bulk operation; the measurements here put the entity premium at `2.03x` for one row and `3.1x` for 100 rows against Core.
Because both go through one `Engine`, one pool, and one compiled cache, the choice is reversible per endpoint and does not require two data layers.
The organizational trade-off is that the ORM's convenience hides cost: lazy mapper configuration, autoflush, and expiry behave as hidden control flow, so a team needs a written rule for which layer may use entities, and a performance budget that is checked with the engine's cache badge, not with intuition.
Operationally, the cache is the lever that matters at scale: standardize on one `Engine` per database URL, log cache verdicts at DEBUG in staging, alert on `NO_CACHE_KEY` (a CI test that fails on `SAWarning` code `cprf` is cheaper than a production incident), and size `query_cache_size` from observed distinct shapes.
Choose differently when the workload is bulk ingestion or analytics (Core `executemany`, `COPY`, or a dedicated tool), when the database is a document store, or when the API is so thin that a query builder plus a row mapper is simpler; and for the 2.0-to-2.1 move, budget for the Python 3.11 floor, the `sqlalchemy[asyncio]` extra, and `float` columns changing to `Double`, ideally rolling the 2.0.57 compatibility series first so the diff is only the version bump ([[Alembic-Internals-Revision-Graph-Autogenerate-and-Async-Env]]).

## Interview questions

> [!question] L5: What does `Engine.connect()` do, and when does the database actually get contacted?
>
> > [!success]- Answer
> > `create_engine` only builds the `Engine`, its `Dialect`, its `Pool`, and the compiled cache; it opens no connection.
> > The first `Engine.connect()` (or first use by a `Session`) checks a DBAPI connection out of the pool, and the first connection of the engine also runs `dialect.initialize` through the one-time `first_connect` listener.
> > The returned `Connection` has not begun a transaction; the first `execute` autobegins one, and `close()` rolls back anything uncommitted.
> > The lab asserts the pool `connect` event count is `0` after `create_engine` and `1` after `connect()`.
> >
> > Follow-up: Where would you put a readiness check so a bad password fails deploy instead of the first user request?

> [!question] L5: Why is `session.execute(select(Account)).all()` a list of one-element rows, and how do you get the entities?
>
> > [!success]- Answer
> > In 2.x `select()` is the one query construct, and `Session.execute` returns a `Result` of `Row` objects like Core does, one element per selected entity or column.
> > `session.scalars(select(Account)).all()` (or `.scalars()` on the result) strips the row and yields `Account` objects.
> > Legacy `Query.all()` returned entities directly, which is why the migration guide tells you to call `Result.scalars()` and `Result.unique()` explicitly.
> > The lab shows the keys are `["Account"]` and `first[0]` is an `Account`.
> >
> > Follow-up: When does a `Result` demand `.unique()` before iteration?

> [!question] L5: Predict the output: three executions on one engine, then say which are cache hits.
>
> ```python
> engine, recorder = make_engine()
> with Session(engine) as s:
>     s.execute(select(Account).where(Account.id == 1)).all()
>     s.execute(select(Account).where(Account.id == 2)).all()
>     s.execute(select(Account.__table__).where(Account.__table__.c.id == 3)).all()
> print([stat.name for stat in recorder.cache_stats()])
> ```
>
> > [!success]- Answer
> > The output is `['CACHE_MISS', 'CACHE_HIT', 'CACHE_MISS']`.
> > The first two statements have equal cache keys because only the literal differs, so the second reuses the compiled object.
> > The third prints the same SQL text but has no ORM `_propagate_attrs`, so its key differs and it compiles again.
> > The lab proves the pieces with `test_core_connection_and_session_share_one_cache_entry_for_an_orm_select` (`[MISS, HIT]`) and `test_orm_select_and_core_select_of_one_table_emit_equal_sql_but_use_separate_cache_entries` (`[MISS, MISS]`).
> >
> > Follow-up: What would the list be if the second statement used `Account.id > 2` instead of `== 2`?

> [!question] L6: Debug this API: after the 2.x upgrade `GET /accounts?name=ada` is twice as slow with CPU in `visit_select`, the engine log shows `[no key 0.00012s]`, and the endpoint uses a custom `lower()` element subclassing `ColumnClause`; what is wrong?
>
> > [!success]- Answer
> > The subclass does not set `inherit_cache = True`, so `HasCacheKey._generate_cache_attrs` assigns it `NO_CACHE`, warns once with code `cprf`, and every statement containing it reports `NO_CACHE_KEY` and compiles from scratch.
> > The lab reproduces it: two executions give `[NO_CACHE_KEY, NO_CACHE_KEY]` with two distinct `Compiled` objects, versus `[CACHE_MISS, CACHE_HIT]` with `inherit_cache = True`.
> > Cold compilation measured about `38` microseconds for Core and `70` for ORM per call here, against a cached point lookup of `26` and `54` microseconds in total.
> > The fix is `inherit_cache = True` if the rendered SQL depends only on inherited state, or an explicit `_traverse_internals` otherwise, plus a CI test that turns `SAWarning` into an error.
> >
> > Follow-up: How would a subclassed dialect fail in the same way, and what is the symptom?

> [!question] L6: Why does `select(Account)` and `select(Account.__table__)` compile to identical SQL but use two cache entries?
>
> > [!success]- Answer
> > The cache key includes the `_propagate_attrs` marker: the key generator appends `compile_state_plugin` and the plugin subject's own key.
> > `select(Account)` carries `{"compile_state_plugin": "orm", "plugin_subject": Mapper}`, `select(Account.__table__)` carries nothing, so their keys differ even though `_ORMSelectCompileState` rewrites the ORM statement into a Core `Select` that prints the same text.
> > The compiled objects also differ: the ORM one carries a `_ORMSelectCompileState` with the entity-loading plan, the Core one a plain `SelectState`.
> > The lab asserts equal SQL and `[MISS, MISS]` with two entries.
> >
> > Follow-up: Does an ORM select executed on a Core `Connection` share the entry with the same select executed on a `Session`?

> [!question] L6: Your search endpoint has 8 optional filters; how do you decide `query_cache_size`, and what do you watch in production?
>
> > [!success]- Answer
> > Each distinct combination is a separate statement shape and cache entry, up to `2^8 = 256` here, plus the other endpoints' shapes, so the default `500` may or may not suffice.
> > Count the shapes from logging in staging (the number of distinct `generated` badges) and set the size above that, keeping in mind the documented 12K to 20K memory per entry and the prune rule (up to `1.5x` capacity, then back to capacity).
> > In production watch for steady-state `generated` badges and the INFO message `Compiled cache size pruning from %d items to %d`, and export the count of non-hit `CacheStats` verdicts from a `before_cursor_execute` listener.
> > Values and `IN` list lengths do not add shapes; only structural changes do, which the lab shows with `[MISS, HIT, HIT]` for lists of one, two, and three ids.
> >
> > Follow-up: What attacker-controlled input could still inflate the shape count?

> [!question] L6: Why must `compiled_cache=None` be set on the connection or in `Session.execute`, not on the statement, and which code uses a different cache anyway?
>
> > [!success]- Answer
> > `Executable.execution_options` rejects `compiled_cache` with `ArgumentError` because a cache is not a property of a statement, and carrying one along would pin the cache to the statement object; the lab hit this error.
> > The cache is chosen in `Connection._execute_clauseelement` with `exec_opts.get("compiled_cache", self.engine._compiled_cache)`, so a connection or a `Session.execute` execution option overrides the engine default.
> > The ORM unit of work uses per-mapper cache dictionaries for flush `INSERT`, `UPDATE`, and `DELETE`, which is why the lab's flush `INSERT` left `engine_cache_size(engine) == 0` while the next `session.get` `SELECT` made it `1`.
> >
> > Follow-up: Why does the key include `tuple(column_keys)` and `for_executemany`?

> [!question] L7: A fleet moves from SQLAlchemy 2.0.57 to 2.1.8; what do you check before and after, and what can silently change?
>
> > [!success]- Answer
> > Before: the Python floor is `3.11`, asyncio users must install `sqlalchemy[asyncio]` because `greenlet` is no longer pulled in by default, third-party dialects and custom constructs need `supports_statement_cache` and `inherit_cache`, and the default PostgreSQL driver is now psycopg 3.
> > Silent changes: `Mapped[float]` and `float` literals map to `Double` instead of `Float` (DDL and Alembic autogenerate diffs, `CAST` rendering), `Session.execute` autoflushes before Core statements (issue `#9809`), `Select.filter_by` searches all FROM entities, and typed rows become `Row[int, str]`.
> > Roll out by running the lab-style cache assertions (cache hit rate per hot statement) on both versions, then deploy 2.0.57 first as the compatibility baseline and bump only the version.
> > On SQLite the DDL keyword moves from `FLOAT` (2.0.57, read from `GenericTypeCompiler.visit_FLOAT`, not run) to `DOUBLE` (2.1.8, compiled by the verifier).
> >
> > Follow-up: How do you make the `Double` change safe for a table with billions of rows?

> [!question] L7: A team wants the service layer to return ORM entities everywhere "for consistency"; argue for or against, with numbers and failure modes.
>
> > [!success]- Answer
> > Against as a blanket rule: the entity premium measured here is `2.03x` for one row and `3.1x` for 100 rows against Core (`53.7` and `212.9` microseconds versus `26.5` and `67.9`), a column select through the same `Session` closes much of the gap (`97.3` microseconds at 100 rows), and entities leak every mapped column into serializers (API3:2023).
> > For: entities carry the identity map, change tracking, and relationship loading that make write paths short, and returning them avoids a second mapping layer when responses are small.
> > The principal's rule is per call path: entities on mutating paths, explicit column selects or Core on read-heavy projections, with the compile cache and `Row` types as the shared substrate; enforce it with a lint rule or review checklist, and measure with the cache verdict log.
> > Failure mode to name: detached or expired entities returning from a request scope and triggering hidden I/O, covered in [[Session-Internals-Identity-Map-Unit-of-Work-Flush-and-Expire-On-Commit]].
> >
> > Follow-up: How would you prove a read endpoint is entity-bound and not network-bound before rewriting it?

> [!question] L7: Explain how a `select()` carrying an ORM entity ends up as SQL and as entity objects, naming the extension points, and say where you would hook to measure each stage.
>
> > [!success]- Answer
> > The entity's `Mapper.__clause_element__` stamps `_propagate_attrs` with the `orm` plugin and the mapper; `Session._execute_internal` sees the stamp and runs `orm_pre_session_exec`, then `Connection.execute` computes the cache key (which includes the stamp), compiles on a miss with `CompileState.create_for_statement` choosing `_ORMSelectCompileState`, which rewrites the statement to a Core `Select` for `SQLCompiler.visit_select`, and finally `orm_setup_cursor_result` calls `loading.instances` to build a `ChunkedIteratorResult`.
> > Hooks: `Session.do_orm_execute` for the ORM stage, `before_execute` and `before_cursor_execute` for Core (the latter exposes `context.cache_hit` and `context.compiled.compile_state`), and the engine log badge for the cache.
> > The lab's recorder is exactly a `before_cursor_execute` listener reading those two attributes.
> >
> > Follow-up: Which stages does a cache hit skip, and which always run?

## Related

Prerequisites: [[Memory-Leaks-in-Long-Running-Python-API-Workers]]

Next: [[Session-Internals-Identity-Map-Unit-of-Work-Flush-and-Expire-On-Commit]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/06-SQL-and-SQLAlchemy]], [[sqlite3-from-the-Shell]], [[DuckDB-from-the-Shell]], [[Connection-Pooling-Internals-QueuePool-AsyncAdaptedQueuePool-and-Pre-Ping]], [[Async-SQLAlchemy-Under-the-Hood-Greenlet-Bridge-and-MissingGreenlet]], [[Eliminating-N-Plus-1-Queries-Selectinload-Joinedload-Subqueryload-and-Raiseload]], [[High-Throughput-Bulk-Writes-Upserts-and-RETURNING-in-SQLAlchemy-2-x]], [[Request-Scoped-Transaction-Patterns-Commit-As-You-Go-vs-Unit-of-Work]], [[Alembic-Internals-Revision-Graph-Autogenerate-and-Async-Env]], [[Sizing-Connection-Pools-Across-Workers-Pods-and-PgBouncer-Transaction-Mode]]

- Lab: `labs/tests/f13_database_access_and_transactions_for_apis/test_sqlalchemy_2_x_architecture_core_vs_orm_engine_and_unified_select.py`

## Further reading

- https://docs.sqlalchemy.org/en/21/core/connections.html - the "SQL Compilation Caching" section: configuration, log badges, memory, and `compiled_cache`.
- https://docs.sqlalchemy.org/en/21/faq/performance.html - the maintainers' own triage steps for "slow after upgrading to 1.4 and/or 2.x" (caching blocked by uncacheable constructs).
- https://docs.sqlalchemy.org/en/21/changelog/migration_20.html - "ORM Query Unified with Core Select": the design statement for the unified `select()`.
- https://docs.sqlalchemy.org/en/21/changelog/migration_21.html - everything that changes between 2.0 and 2.1, including the Python floor, the greenlet extra, `Double`, and `Row` typing.
- https://docs.sqlalchemy.org/en/21/orm/declarative_tables.html - the nullability and type-resolution rules for `Mapped[]` and `mapped_column()`.
- https://docs.sqlalchemy.org/en/21/core/engines.html - `create_engine` and the lazy-initialization contract.
- https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_1_8/lib/sqlalchemy/engine/base.py - `Engine.__init__`, `Connection._execute_clauseelement`.
- https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_1_8/lib/sqlalchemy/sql/elements.py - `ClauseElement._compile_w_cache`.
- https://github.com/sqlalchemy/sqlalchemy/blob/rel_2_1_8/lib/sqlalchemy/orm/context.py - `_ORMSelectCompileState` and `orm_setup_cursor_result`.
- https://owasp.org/API-Security/editions/2023/en/0x11-t10/ - the API Security risk list used in the security section.
