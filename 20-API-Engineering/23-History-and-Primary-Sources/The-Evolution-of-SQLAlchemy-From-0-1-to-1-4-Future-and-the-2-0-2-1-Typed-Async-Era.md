---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://aosabook.org/en/v2/sqlalchemy.html"
  - "https://martinfowler.com/eaaCatalog/dataMapper.html"
  - "https://martinfowler.com/eaaCatalog/activeRecord.html"
  - "https://docs.sqlalchemy.org/en/20/changelog/changelog_01.html"
  - "https://docs.sqlalchemy.org/en/20/changelog/changelog_14.html"
  - "https://docs.sqlalchemy.org/en/20/changelog/changelog_20.html"
  - "https://docs.sqlalchemy.org/en/21/changelog/changelog_21.html"
  - "https://docs.sqlalchemy.org/en/20/changelog/migration_14.html"
  - "https://docs.sqlalchemy.org/en/20/changelog/migration_20.html"
  - "https://docs.sqlalchemy.org/en/20/changelog/whatsnew_20.html"
  - "https://docs.sqlalchemy.org/en/21/changelog/migration_21.html"
  - "https://peps.python.org/pep-0484/"
  - "https://peps.python.org/pep-0526/"
  - "https://peps.python.org/pep-0593/"
  - "https://peps.python.org/pep-0646/"
  - "https://peps.python.org/pep-0681/"
  - "https://peps.python.org/pep-0750/"
  - "https://docs.sqlalchemy.org/en/21/index.html"
  - "https://greenlet.readthedocs.io/en/latest/changes.html"
  - "https://pypi.org/project/greenlet/3.5.6/"
  - "https://github.com/sqlalchemy/sqlalchemy/tree/rel_2_1_8"
  - "https://github.com/sqlalchemy/sqlalchemy/tree/rel_2_0_57"
---

# Mike Bayer's SQLAlchemy Architecture Across Two Decades: Data Mapper vs Active Record, the 1.4/2.0 Unified Query Rewrite, PEP 484 Mapped[T], and 2.1 Async Maturity

> [!summary] Claim
> SQLAlchemy kept one architectural bet for twenty years - a Core that models SQL and a Data Mapper ORM on top of it - and spent 1.4, 2.0, and 2.1 removing every spelling of that bet that hid the transaction, the statement, or the type from the caller, which is why `select()`, `Mapped[T]`, and an explicit greenlet bridge into `asyncio` are one design and not three features.

Part of [History and Primary Sources](README.md) in [API Engineering](../README.md).

## TL;DR

- Mechanism: the ORM is a Data Mapper (a `Table` plus a `Mapper` plus a `Session` that owns the identity map and the unit of work), so mapped classes carry no `save()`; every 1.4 to 2.1 change moves the caller toward explicit statements (`select()`), explicit transactions (`engine.begin()`), and statically visible types (`Mapped[T]`).
- Contract rule: 1.4 is the migration release, so run it with `SQLALCHEMY_WARN_20=1` until no `RemovedIn20Warning` remains, then move to 2.0; 2.1 changes behavior again (unconditional autoflush, dataclass defaults delivered by descriptor, `greenlet` only in the `asyncio` extra).
- Trap: `AsyncSession` runs synchronous ORM code inside a greenlet, so any attribute access that needs I/O (a lazy load, an expired attribute) raises `MissingGreenlet` instead of blocking; load eagerly or use `awaitable_attrs`.
- Portability fact: the lab passed on CPython 3.14.6 with SQLAlchemy 2.1.8 (re-run in verification); the drafter also reports passes on 3.12.13, 3.13.18, and 3.15.2 with 2.1.8 and on 3.14.6 with 2.0.57, and a segmentation fault during greenlet initialization on the uv-managed 3.15.0b3 interpreters (including free-threaded), so there is no 3.15.2t result.
- When not to use it: do not pick the ORM for bulk set-based SQL, reporting, or when a team cannot own `Session` lifetimes; use Core (`insert()`, `select()` against `Table`) or plain SQL, which SQLAlchemy exposes at the same level on purpose.

## Mental model

```mermaid
flowchart LR
    subgraph L1["Layer 1: DBAPI facade"]
        E["Engine<br/>Dialect + Pool"] --> C["Connection<br/>explicit begin/commit (2.0)"]
    end
    subgraph L2["Layer 2: Core"]
        T["Table / Column<br/>MetaData"] --> S["select() / insert()<br/>cached compile (1.4)"]
    end
    subgraph L3["Layer 3: ORM (Data Mapper)"]
        M["Mapper + Mapped[T]<br/>plain or Declarative class"] --> SE["Session<br/>identity map + unit of work"]
    end
    S --> C
    SE -->|"flush: topological sort of INSERT/UPDATE/DELETE"| C
    SE -.->|"AsyncSession.run_sync via greenlet"| AS["AsyncSession<br/>await at the edge"]
    M --> T
```

The Core is the lower layer: `Table` and `Column` describe the schema, `select()` and `insert()` build expression trees, and `Connection.execute()` runs them.
The ORM sits above it, not beside it: a `Mapper` ties a class to a `Table`, and a `Session` holds the identity map and the unit of work that turn attribute changes into a dependency-ordered series of Core statements at flush time.
The solid arrow from `Session` to `Connection` is that flush; the dotted arrow is the 1.4 asyncio design, in which `AsyncSession` does not reimplement the ORM but runs the unchanged synchronous code in a greenlet that hands each awaitable to the event loop.
The 2.0 rewrite removed the shortcuts that bypassed this stack (connectionless `engine.execute()`, bound metadata, library-level autocommit), and 2.1 pushes the typing and async edges further without changing the stack.

## How it works

### 1. Data Mapper versus Active Record, and why SQLAlchemy looks like the second but is the first

Fowler defines Active Record as an object that wraps a row and "encapsulates the database access", so the domain object carries its own `save()` (Fowler, Active Record, martinfowler.com/eaaCatalog/activeRecord.html).
He defines Data Mapper as a layer that moves data between objects and a database while keeping them independent, so that the in-memory objects "needn't know even that there's a database present" (Fowler, Data Mapper, martinfowler.com/eaaCatalog/dataMapper.html).
Bayer's chapter in The Architecture of Open Source Applications, Volume 2 says SQLAlchemy calls this "mapping" "following the well known Data Mapper pattern", and that the design is also influenced by Hibernate and by Ian Bicking's SQLObject (AOSA vol. 2, SQLAlchemy, section 20.6).
Early SQLAlchemy exposed the pattern literally ("classical mapping"): a user class and a `Table` were two independent objects joined by a `mapper(User, user_table)` call that "instruments" the class with attributes (AOSA section 20.6).
The Declarative extension then reorganized the spelling "to be less verbose" while preserving the same concepts; AOSA calls it "a configurational system that resembles the common active-record-like class declaration system" and describes the metaclass that builds the `Table` and calls `mapper` (AOSA section 20.6).
It deliberately reversed the direction of Elixir, which had grown out of the interim `ActiveMapper` extension and "redefines mapping constructs in a higher-level declaration system" (AOSA section 20.6).
The 0.1.6 changelog (2006-04-12) lists "ActiveMapper has preliminary support for inheritance", which dates that interim extension to the first year (SQLAlchemy 0.1 changelog).

Persistence verbs are the observable difference.
The lab defines a toy Active Record (`ToyAccount.save()` issues its own `INSERT`) and maps a plain class both imperatively and declaratively; `persistence_surface` finds `{"save"}` on the toy and the empty set on both mapped classes, and after `registry.map_imperatively` the plain class gains instrumented attributes and its instances gain an `_sa_instance_state` attribute, but the class gains no verbs (lab: `persistence_surface`, `imperative_mapping_report`).
Persistence goes through the `Session`, which "presents the public interface" for loading and persisting and is "a facade for the identity map and unit of work patterns" (AOSA section 20.8).
In the lab, two `Session.get()` calls in one session return the same object and a second session returns a different one, which is the identity map's per-session scope (lab: `imperative_mapping_report`, `same_object_in_one_session`, `same_object_across_sessions`).
Session history matters for reading old code: in 0.1 there was "no need to call `Session.add`, nor was there any concept of an explicit `Session` at all", only a module-global, thread-local `objectstore` whose `commit` flushed everything, and the `Session` "was only introduced in version 0.2", modeled loosely on Hibernate's (AOSA section 20.8); the 0.1.3 changelog (2006-03-02) already says "added `refresh(*obj)` method to objectstore / Session", so the name predates the explicit 0.2 object (SQLAlchemy 0.1 changelog).
`DeclarativeBase` in 2.x maps subclasses from `__init_subclass__()`, not from the old `DeclarativeMeta`; its docstring says it "makes use of the `__init_subclass__()` method to set up new classes and metaclasses aren't used", but the class is still declared with `metaclass=DeclarativeAttributeIntercept`, a small metaclass whose `__setattr__` and `__delattr__` route attribute changes on an already-mapped class (one with `__mapper__`) into the mapping (sqlalchemy 2.1.8 sqlalchemy/orm/decl_api.py, `DeclarativeBase`, `DeclarativeBase.__init_subclass__`, `DeclarativeAttributeIntercept`, `_DynamicAttributesType`).

### 2. The unit of work: why flush order is a graph problem

`Session.flush()` hands its pending `new`, `dirty`, and `deleted` collections to the unit of work, which must emit `INSERT`, `UPDATE`, and `DELETE` in an order that satisfies foreign keys, copies new primary keys into dependent rows, and keeps `UPDATE` and `DELETE` ordering deterministic to reduce deadlocks (AOSA section 20.9).
Each persistence step is a node (the command pattern), and the order is a topological sort over a partial order derived mostly from relationships between mappers (AOSA section 20.9, Topological Sort).
The sort runs at two levels: first per-mapper "buckets" (all `User` rows, then all `Address` rows), then, only where self-reference or a cycle exists, per-object (AOSA section 20.9).
AOSA also records that the unit of work was rewritten from scratch in 0.6 after being "tangled" through 0.5 (AOSA section 20.9, History).
The lab adds the child before the parent and captures `before_cursor_execute`: the statements arrive as `['user_account', 'address']`, so dependency, not `Session.add` order, controls the flush (lab: `flush_statement_order`).
The mutation that makes both relationships `viewonly=True` removes the dependency and the test fails, which is the evidence that the relationship is what drives the order.

### 3. 1.4: the migration release

The 1.4 guide states the intent directly: 1.4 "is in many ways attempting to serve as a potential migration point" to 2.0, and the "great separation between the `Select` construct in Core and the `Query` object in the ORM has been removed" (migration_14, What's New in SQLAlchemy 1.4).
All Core and ORM `SELECT` statements are rendered from a `Select`; a `Query` copies its state to a `Select` at invocation and runs through 2.0-style execution (migration_14, ORM Query is internally unified with select, update, delete).
The lab confirms the unification on 2.1.8: `str(session.query(User).filter(...).statement)` equals `str(select(User).where(...))` and both load the same objects (lab: `legacy_query_matches_select`).
The `future` flags were the opt-in switch for Core: `create_engine(..., future=True)` selected 2.0 behavior, including named-tuple `Row` containment where `"name" in row` tests values, not keys, while `Session.execute()` used that full named-tuple style "unconditionally" whatever the flag (migration_14, ORM Session.execute() uses "future" style Result sets in all cases); `Session(engine, future=True)` is the separate ORM flag of migration Step Five (migration_20, Migration to 2.0 Step Five).
`Result.mappings()` is the supported way to keep key containment (migration_14, same section).
The same release introduced transparent SQL compilation caching ("35-60% fewer CPU resources" for identical statement constructs), integrated Declarative into `sqlalchemy.orm` with a new `registry`, taught the `Mapper` about `dataclasses` and `attrs`, and added asyncio support described as "alpha level" (migration_14, sections of those names).
Cache behavior is observable through the public `compiled_cache` execution option: the lab runs `select(User).where(User.id == 1)` and `... == 2` against a dict cache and gets one entry, then a statement of a different shape and gets two (lab: `compiled_cache_sizes`).
The default engine cache holds 500 statements and prunes to 500 when it reaches 750 (sqlalchemy 2.1.8 sqlalchemy/engine/create.py, `create_engine`, `query_cache_size` docstring).

The migration path was designed to be incremental: the 2.0 guide says all the new APIs "are present and available within the 1.4 series" and that an application that runs on 1.4 with all warning flags on and emits no 2.0 deprecations "is now mostly cross-compatible" (migration_20, 1.x -> 2.x Migration Overview).
The mechanism is the `RemovedIn20Warning` class, emitted only when `SQLALCHEMY_WARN_20` is `true` or `1`, usually combined with `python -W always::DeprecationWarning` (migration_20, Migration to 2.0 Step Two).
After two prerequisites (a working 1.3 application with no deprecation warnings, then the same application on 1.4), the guide's seven steps are: Python 3 only (3.7 minimum), turn on `RemovedIn20Warning`, resolve every one, the `future` flag on `Engine`, the `future` flag on `Session`, `__allow_unmapped__` for explicitly typed legacy models, and a final test against a real 2.0 release (migration_20, headings First Prerequisite and Step One to Step Seven).

### 4. 2.0: removal, explicit transactions, and `Mapped[T]`

The 2.0 migration guide lists what is finalized as removed: bound `MetaData` and connectionless execution, emulated autocommit on `Connection`, the `Session.autocommit` parameter, list or keyword arguments to `select()`, and Python 2 (migration_20, The 1.4->2.0 Migration Path).
The rationale for removing `engine.execute()` is mostly about resource scope and transaction honesty: it implicitly procured a `Connection`, relied on "application level autocommit", and returned a result whose cursor still held the connection open (migration_20, "Implicit" and "Connectionless" execution, "bound metadata" removed).
The guide notes that bound metadata and `result = some_statement.execute()` were "SQLAlchemy's very first advertised usage model in version 0.1" (migration_20, same section).
The lab probes each removal against SQLite and reports `Engine.execute` absent, `MetaData.bind` absent, `select([col])` raising `ArgumentError`, `Session(engine, autocommit=True)` raising `ArgumentError` ("autocommit=True is no longer supported"), a plain `engine.connect()` execute that is rolled back on close (0 rows visible), and `engine.begin()` that commits (1 row visible) (lab: `removed_apis`).

The typing change is the larger conceptual shift.
The 2.0 notes say typing is "deep integration with PEP 484" and that stubs are no longer used; the 1.4-era `sqlalchemy2-stubs` modeled `Column[Integer]` (generic on the SQL type), but because PEP 484 lacks "higher kinded TypeVars" that path could not carry the Python type, so 2.0 returned to the original Dropbox `sqlalchemy-stubs` choice: `Column("id", Integer)` is `Column[int]` (whatsnew_20, Rationale and Overview).
The ORM form is derived at class-construction time from the left-hand annotation: it must be inside `Mapped[...]` or the attribute is not mapped; `mapped_column()` on the right is optional; absence of `Optional` means `nullable=False` (whatsnew_20, ORM Declarative Models, Overview and Step four).
The design is "inspired by" `dataclasses` (annotation left, optional `field()` right) but strictly opt-in, so un-annotated `Column` mappings keep working (whatsnew_20, Overview).
`declarative_base()` is superseded by `DeclarativeBase` because type checkers cannot understand a class returned by a function (whatsnew_20, Step one).
PEP 593 `Annotated` packs repeated column directives: `registry.type_annotation_map` can map `Annotated[str, 50]` to `String(50)`, and `Annotated[int, mapped_column(primary_key=True)]` extracts a whole column definition (whatsnew_20, Step five; PEP 593).
The lab models `User` with `Mapped[intpk]`, `Mapped[str50]`, and `Mapped[str | None]` and reads back `String(50)`, `nullable=False`, and `nullable=True` from the generated `Table`; a plain `id: int = mapped_column(...)` raises `MappedAnnotationError` (lab: `derived_columns`, `unmapped_annotation_error`).
Dataclass mapping uses PEP 681: mapped classes become real dataclasses, and `mapped_column()` and `relationship()` accept `init`, `default`, and `default_factory` as `dataclasses.field()` would (whatsnew_20, Native Support for Dataclasses; PEP 681).
`MappedAsDataclass` in `sqlalchemy/orm/decl_api.py` is declared with `metaclass=DCTransformDeclarative`, and that metaclass is decorated with `@compat_typing.dataclass_transform(field_specifiers=(MappedColumn, RelationshipProperty, ..., mapped_column, relationship, ...))`, which is how type checkers learn the generated `__init__` (sqlalchemy 2.1.8 sqlalchemy/orm/decl_api.py, `MappedAsDataclass`, `DCTransformDeclarative`).

Other 2.0 changes that shape APIs: the ORM bulk-insert path now batches `INSERT ... RETURNING` for every backend with `RETURNING` except MySQL, replacing one statement per row where `cursor.lastrowid` was used (whatsnew_20, Optimized ORM bulk insert); the C extensions were ported to Cython; `str(engine.url)` obfuscates the password by default; and `Session` raises proactively on illegal concurrent or reentrant state changes (issue 7433) using attribute set-and-test, "intentionally" without locks, so it also catches a `Session` shared between asyncio tasks (whatsnew_20, Session raises proactively...).

### 5. 2.1: behavior changes on top of the same architecture

SQLAlchemy 2.1.0 was released 2026-09-24 after 2.1.0b1 (2026-01-21), b2 (2026-04-16), b3 (2026-06-27), rc1 (2026-08-31), and rc2 (2026-09-08); the series needs Python 3.11 because 3.10 was dropped "as of August, 2026" (changelog_21; migration_21, Python version compatibility starts at version 3.11); 2.1.0b1 had required only 3.10, and the 3.11 floor arrived in 2.1.0rc1 (changelog_21, platform entries) and is the `Requires-Python: >=3.11` of the installed 2.1.8 metadata.
The guide states the 1.4 and 2.0 series "each had four-year lifespans" and expects 2.1 to cover fewer Python releases (migration_21, same section).
Four 2.1 changes matter for the history in this note.

**Autoflush is unconditional.**
In 2.0, `Session.execute(text(...))` did not autoflush because only ORM statements triggered it; in 2.1 every execution flushes pending state (migration_21, Session autoflush behavior simplified to be unconditional).
The lab measures this: a pending `User` is visible to `SELECT count(*)` through `text()` on 2.1.8 and invisible on 2.0.57 (lab: `autoflush_reaches_textual_sql`).

**Dataclass defaults are delivered by descriptor.**
In 2.0, a `default=None` on a many-to-one `relationship()` put `None` into `__dict__` for an object created with only the foreign key, so SQLAlchemy "favors the non-present related Child" and inserts `NULL`; in 2.1 the generated `__init__` uses the `DONT_SET` constant and the default is delivered by the attribute descriptor without entering `__dict__` (migration_21, ORM Mapped Dataclasses no longer populate implicit default...; sqlalchemy 2.1.8 sqlalchemy/orm/base.py, `LoaderCallableStatus.DONT_SET`).
The lab asserts `status` is absent from `__dict__` yet reads `"default_status"` and inserts it on 2.1.8, and that both keys are present on 2.0.57 (lab: `dataclass_default_delivery`).

**Typed rows without `Tuple`.**
PEP 646 integration lets `select(User.id, User.name)` be `Select[int, str]` and the rows `Row[int, str]`, instead of `Select[Tuple[int, str]]` in 2.0; mypy needs 1.7 or later; the guide states hard limits of ten expressions for `select()` and eight for `Insert.returning()` before types fall back to `Any`, and that `row.x` name access stays `Any` (migration_21, Row now represents individual column types directly without Tuple).
The lab annotates `stmt: Select[int, str]` and `rows: Sequence[Row[int, str]]` in `user_pairs`, and `mypy --strict` and `pyright` accept it (lab: `user_pairs`).
Changing the `stmt` annotation to `Select[str, str]` is caught differently by the two checkers: pyright 1.1.414 rejects that assignment directly (the `_Ts@Select` parameter is invariant), while mypy 2.4.1 accepts it, because it solves the `select()` overload from the declared type, and reports the mismatch only one line later, at `rows: Sequence[Row[int, str]]`; a standalone `bad: Select[str, str] = select(User.id, User.name)` passes `mypy --strict` even though `reveal_type` shows `Select[int, str]` (verification probe, `uv run --frozen mypy --strict` and `uv run --frozen pyright`, CPython 3.14.6, SQLAlchemy 2.1.8).
2.1 also makes `Table` and most `FromClause` subclasses generic over the column collection through `TypedColumns` (migration_21, New type checker integration structures for Core FROM clauses).

**`greenlet` is no longer a default dependency.**
The 2.1 changelog says the dependency "no longer installs by default" because it "does not publish wheel files for every architecture and is not needed for applications that aren't using asyncio features"; the install target is `sqlalchemy[asyncio]` (changelog_21, 2.1.0b1 platform change, issue 10197; migration_21, Asyncio "greenlet" dependency no longer installs by default).
The lab reads installed metadata: 2.1.8 declares `greenlet>=1; extra == "asyncio"` only, while 2.0.57 also declares a base (no-extra) requirement gated only on the machine, `greenlet>=1; platform_machine == "aarch64" or (platform_machine == "ppc64le" or ...)` covering `x86_64`, `amd64`, `AMD64`, `win32`, and `WIN32` (lab: `greenlet_requirement_markers`; sqlalchemy 2.0.57 `METADATA`, `Requires-Dist`).

Smaller 2.1 items worth knowing by name: `tstring()` for PEP 750 template strings on Python 3.14 and later, where interpolated Python values become bound parameters and string literals are not scanned for `:name` markers (changed in 2.1.2); the default PostgreSQL driver changing from `psycopg2` to `psycopg` (psycopg 3); `Select.filter_by()` searching every FROM entity and raising `AmbiguousColumnError` on ambiguity; and `AsyncSession.binds` and `AsyncSession.get_async_bind()` (migration_21, those headings).

### 6. Asyncio: a greenlet bridge, not an async rewrite

The 1.4 guide describes asyncio support as using "the greenlet library in order to adapt the flow of execution within SQLAlchemy's internals to propagate asyncio `await` keywords outwards from the database driver to the end-user API" with "a single greenlet context switch per await call" and an extension that is "less than 20 lines of code" (migration_14, Asynchronous IO Support for Core and ORM); these are the guide's claims, not lab measurements.
It states explicitly that this is not `gevent` or `eventlet` and uses no extra threads (migration_14, same section).
The implementation is in `sqlalchemy/util/concurrency.py` (2.1.8) and, under older names, `sqlalchemy/util/_concurrency_py3k.py` (2.0.57):

- `_concurrency_shim_cls._initialize` imports `greenlet` lazily and defines `_AsyncIoGreenlet`, a `greenlet` subclass flagged `__sqlalchemy_greenlet_provider__ = True` that copies `gr_context` from its driver so context variables propagate (sqlalchemy 2.1.8 sqlalchemy/util/concurrency.py, `_concurrency_shim_cls._initialize`).
- `greenlet_spawn(fn, *args, **kwargs)` creates that greenlet with the current greenlet as its parent, switches into it, and loops: while the child is not dead, it `await`s the awaitable the child switched out, then `switch`es the value back in, or `throw`s the exception into the child (sqlalchemy 2.1.8 sqlalchemy/util/concurrency.py, `greenlet_spawn`).
- `await_(awaitable)` (2.0 name `await_only`) runs in the child, verifies the provider flag, then does `current.parent.switch(awaitable)`; outside a greenlet it closes the coroutine and raises `MissingGreenlet` (sqlalchemy 2.1.8 sqlalchemy/util/concurrency.py, `await_`; 2.0.57 sqlalchemy/util/_concurrency_py3k.py, `await_only`).
- `greenlet_spawn(..., _require_await=True)` raises `AwaitRequired` if no switch ever happened, which detects a non-async DBAPI behind an async dialect (sqlalchemy 2.1.8 sqlalchemy/util/concurrency.py, `greenlet_spawn`).

The lab traces the control flow with a sync function that awaits twice.
The trace on 2.1.8 is `sync:enter`, `loop:start:1`, `loop:end:1`, `sync:resumed`, `loop:start:2`, `loop:end:2`, `sync:done`, so each `await_` yields to the event loop exactly once and the sync code resumes with the awaited value (lab: `greenlet_bridge_trace`).
Calling `await_` from plain synchronous code raises `MissingGreenlet` and leaves the coroutine in state `CORO_CLOSED`, so no "never awaited" leak comes from that path (lab: `await_outside_greenlet`).
The ORM consequences follow from the design: implicit I/O inside attribute access cannot work, so the 1.4 guide tells asyncio applications to use eager loading and to forgo expire-on-commit, offers `AsyncSession.run_sync()` for code that wants lazy loading inside a greenlet, and does not support the legacy `Query` on `AsyncSession` (migration_14, same section).
In the lab, an implicit lazy load of `author.books` raises `MissingGreenlet` (error code `xd2s`), while `await author.awaitable_attrs.books`, `selectinload`, and `session.run_sync(...)` each load two books (lab: `async_loading_report`).
Observed difference: on 2.1.8 the `MissingGreenlet` arrives wrapped in `StatementError` (`exc.orig` is the `MissingGreenlet`), and on 2.0.57 it propagates bare; the lab asserts both.
The cause is where the aiosqlite adapter first awaits.
In 2.1.8 the adapted cursor's constructor calls `_aenter_cursor`, which does `await_(cursor.__aenter__())`, so the failure happens while `Connection._execute_context` builds the execution context; that handler calls `_handle_dbapi_exception` with `context=None`, and `should_wrap` is true for any non-DBAPI, non-exit exception when `context is None`, producing `StatementError` (sqlalchemy 2.1.8 sqlalchemy/connectors/asyncio.py, `AsyncAdapt_dbapi_cursor.__init__`, `_aenter_cursor`; sqlalchemy/engine/base.py, `Connection._execute_context`, `Connection._handle_dbapi_exception`).
In 2.0.57 the adapter awaits `self._connection.cursor()` inside `AsyncAdapt_aiosqlite_cursor.execute`, reached from `do_execute` after the context exists, so `should_wrap` is false and the exception is re-raised unchanged (sqlalchemy 2.0.57 sqlalchemy/dialects/sqlite/aiosqlite.py, `AsyncAdapt_aiosqlite_cursor.execute`; sqlalchemy/engine/base.py, `Connection._handle_dbapi_exception`; tracebacks captured in verification on CPython 3.14.6).
Catch both shapes (`MissingGreenlet`, or `StatementError` whose `.orig` is one) in code that must run on both series; asyncpg and psycopg were not probed.
The depth on this bridge, the pool, and shared-session hazards lives in [[Async-SQLAlchemy-Under-the-Hood-Greenlet-Bridge-and-MissingGreenlet]] and [[Why-Sharing-an-AsyncSession-Across-Concurrent-Tasks-Corrupts-State]].

### 7. Timeline

| Date | Event | Source |
|---|---|---|
| 2005 | "First introduced" | AOSA vol. 2, SQLAlchemy, introduction |
| 2006-02-23 | 0.1.1, the earliest entry in the 0.1 changelog | SQLAlchemy 0.1 changelog |
| 2006-04-12 | 0.1.6: MS-SQL support, SQLSoup, `ActiveMapper` inheritance | SQLAlchemy 0.1 changelog |
| 2006-05-05 | 0.1.7: `construct_new` flag, DISTINCT ON for PostgreSQL | SQLAlchemy 0.1 changelog |
| 2009-01, 2010-04, 2011-05 | 0.5, 0.6 (unit of work rewrite), 0.7 | AOSA introduction and section 20.9 |
| 2020-11-02 | 1.4.0b1 | changelog_14 |
| 2021-03-15 | 1.4.0 | changelog_14 |
| 2022-10-13 | 2.0.0b1 | changelog_20 |
| 2023-01-26 | 2.0.0 | changelog_20 |
| 2024-09-05 | 1.4.54, the last released 1.4 version (1.4.55 is listed with "no release date") | changelog_14 |
| 2026-01-21 | 2.1.0b1 | changelog_21 |
| 2026-04-16, 2026-06-27 | 2.1.0b2, 2.1.0b3 | changelog_21 |
| 2026-08-31, 2026-09-08 | 2.1.0rc1 (Python 3.11 floor), 2.1.0rc2 | changelog_21 |
| 2026-09-24 | 2.1.0 | changelog_21 |
| 2026-11-03 | 2.0.57 and 2.1.8 (2.1.7 shipped the same day), the releases pinned in the lab | changelog_20, changelog_21 |
| 2026-11-16 | 2.0.58 and 2.1.9 | changelog_20, changelog_21 (fetched 2026-11-29) |

Python typing PEPs that the 2.x design depends on: PEP 484 (created 2014-09-29, Python 3.5), PEP 526 variable annotations (2016-08-09, 3.6), PEP 593 `Annotated` (2019-04-26, 3.9), PEP 646 variadic generics (2020-09-16, 3.11), and PEP 681 `dataclass_transform` (2021-12-02, 3.11), each Final (the PEP headers).

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| 1.4 compiled-cache saving, identical statements | 35-60% fewer CPU resources | migration_14, Transparent SQL Compilation Caching (docs claim) |
| 1.3 vs 1.4, 10000 single-row ORM queries | 3.440652 s vs 2.367934 s | migration_14, same section; Dell XPS13 on Linux, not reproduced here |
| 1.4 with lambda statements, same test | 1.247092 s | migration_14, same section |
| ORM flush of 100000 objects without primary keys (`test_flush_no_pk`), `sqlite+pysqlite2 (memory)` | 6.204843 s (1.4) vs 3.554856 s (2.0) | whatsnew_20, Optimized ORM bulk insert, Benchmarks |
| Same, `postgresql+asyncpg` over a local network connection | 88.292285 s (1.4) vs 4.561492 s (2.0) | whatsnew_20, same table |
| Engine statement cache | 500 entries, pruned from 750 | sqlalchemy 2.1.8 sqlalchemy/engine/create.py, `create_engine` docstring |
| Typed `select()` positions | 10 columns; `returning()` 8 | migration_21, Row now represents individual column types |
| `greenlet` context switches per `await` | 1 (docs claim) | migration_14, Asynchronous IO Support; lab trace shows one hand-off per `await_` |
| Python floor | 3.6 (1.4), 3.7 (2.0), 3.11 (2.1) | migration_14, migration_20, migration_21; `Requires-Python` `>=3.7` in 2.0.57 and `>=3.11` in 2.1.8 `METADATA` |
| `sqlalchemy/util/concurrency.py` length | 272 lines | `wc -l`, sqlalchemy 2.1.8 installed source |
| Lab: statements cached for 2 statements of 1 shape | 1 entry; new shape -> 2 | lab `compiled_cache_sizes`, CPython 3.14.6, macOS 27.3 arm64, SQLAlchemy 2.1.8 (re-run 2026-11-29) |
| Lab: test run time | 16 tests, 0.22 s warm; 1.07 s on the first (cold) run | `uv run --frozen pytest ...`, CPython 3.14.6, macOS 27.3 arm64 (Darwin 27.3.0), run twice on 2026-11-29 |

The benchmark rows are the SQLAlchemy documentation's own figures on its hardware (as of 2026-11); this note did not rerun them.

## Portability

| Cell | Result | Proof |
|---|---|---|
| CPython 3.12.13 (the pinned 3.12.16 is not installed here), SQLAlchemy 2.1.8 | 16 passed | drafter's lab run, `uv run --frozen --python 3.12`; not re-run in verification (matrix checks paused) |
| CPython 3.13.18, SQLAlchemy 2.1.8 | 16 passed; one run emitted a `RuntimeWarning: coroutine 'Connection.cursor' was never awaited` | drafter's lab run; not re-run in verification |
| CPython 3.14.6 (uv build; Homebrew 3.14.10 is installed but is not the workspace interpreter), SQLAlchemy 2.1.8 | 16 passed | lab run in verification, default workspace interpreter, 2026-11-29 |
| CPython 3.14.6, SQLAlchemy 2.0.57 (`sqlalchemy20` group) | 16 passed (version-gated tests expect 2.0 behavior) | drafter's lab run, `--group sqlalchemy20`; verification re-checked only the bare `MissingGreenlet` and the `Requires-Dist` lines against the unpacked 2.0.57 wheel |
| CPython 3.15.2 (Homebrew), SQLAlchemy 2.1.8 | 16 passed | drafter's lab run; not re-run in verification |
| CPython 3.15.0b3 (uv build) | segmentation fault at `sqlalchemy/util/concurrency.py` line 85, `hasattr(getcurrent(), "gr_context")`, with `greenlet` 3.5.6; no test ran | drafter's lab run; verification reproduced it without SQLAlchemy (`uv venv --python 3.15.0b3`, `greenlet==3.5.6`, `python -X faulthandler -c "import greenlet; hasattr(greenlet.getcurrent(), 'gr_context')"` -> `Fatal Python error: Segmentation fault`, C frames `green_getcontext` and `greenlet::Greenlet::context` in `_greenlet.cpython-315-darwin.so`, macOS 27.3 arm64); the same probe on CPython 3.15.2 printed `True`; cause: the greenlet changelog states the 3.5.5 binary 3.15 wheels are built with 3.15.0rc1 and are believed compatible with 3.15b4 "but not earlier versions", and 3.15.0b3 is earlier |
| CPython 3.15.0b3 free-threaded | full lock install fails (`psycopg-binary` has no wheel; `aioquic` build fails); a minimal environment imported but crashed the same way | drafter's lab run, not re-run; 3.15.2t is not installed here, so the matrix leg 3.15.2t is untested |
| Debian Trixie, Alpine musl | not run | no container run (checks paused by instruction) |
| Servers (Uvicorn, Hypercorn, Granian), HTTP/1.1, HTTP/2, HTTP/3 | not applicable | the lab has no HTTP surface; SQLAlchemy sits below the server |
| `greenlet` Requires-Dist | 2.1.8: extra `asyncio` only; 2.0.57: also an unconditional `platform_machine` requirement | lab `greenlet_requirement_markers`, both versions |
| `await_` name | 2.1.8 has `await_` and alias `await_only`; 2.0.57 has only `await_only` | lab import failed on 2.0.57 until `getattr` fallback was added |
| `MissingGreenlet` wrapped in `StatementError` (aiosqlite) | 2.1.8 yes; 2.0.57 no | lab `async_loading_report`; verification tracebacks on both releases show the 2.1.8 await at cursor construction and the 2.0.57 await inside `cursor.execute` (see section 6) |
| aiosqlite 0.22.1 | used for every async test; asyncpg and psycopg async not run | pinned in `labs/pyproject.toml` |

## Worked example

The lab is one module and one test file.

- [implementation](../labs/src/api_labs/f23_history_and_primary_sources/sqlalchemy_evolution.py)
- [test](../labs/tests/f23_history_and_primary_sources/test_the_evolution_of_sqlalchemy_from_0_1_to_1_4_future_and_the_2_0_2_1_typed_async_era.py)

Excerpt, byte-identical to the lab file: the unit-of-work probe adds the child first and records which table each `INSERT` targets.

```python
def flush_statement_order() -> list[str]:
    """Add the child before the parent and return the tables INSERTed into, in order."""
    engine = user_and_address_engine()
    seen: list[str] = []

    def record(
        conn: Connection,
        cursor: DBAPICursor,
        statement: str,
        parameters: object,
        context: ExecutionContext | None,
        executemany: bool,
    ) -> None:
        if statement.startswith("INSERT INTO "):
            seen.append(statement.split()[2])

    event.listen(engine, "before_cursor_execute", record)
    with Session(engine) as session:
        address = Address(id=1, email="ada@example.test")
        user = User(id=1, name="ada")
        session.add(address)
        session.add(user)
        user.addresses.append(address)
        session.flush()
    engine.dispose()
    return seen
```

Excerpt, byte-identical to the lab file: the 2.1 dataclass model that exercises `DONT_SET`.

```python
class Parent(DataclassBase):
    __tablename__ = "parent"

    id: Mapped[int] = mapped_column(primary_key=True, init=False)
    status: Mapped[str] = mapped_column(default="default_status")
    related_id: Mapped[int | None] = mapped_column(ForeignKey("child.id"), default=None)
    related: Mapped[Child | None] = relationship(default=None)
```

Simplified excerpt (docstring removed): the greenlet bridge trace.

```python
async def greenlet_bridge_trace() -> tuple[int, list[str]]:
    trace: list[str] = []

    async def fetch(value: int) -> int:
        trace.append(f"loop:start:{value}")
        await asyncio.sleep(0)
        trace.append(f"loop:end:{value}")
        return value * 10

    def sync_code() -> int:
        trace.append("sync:enter")
        first = await_(fetch(1))
        trace.append("sync:resumed")
        second = await_(fetch(2))
        trace.append("sync:done")
        return first + second

    result = await greenlet_spawn(sync_code)
    return result, trace
```

Captured values from calling the lab functions (`flush_statement_order`, `dataclass_default_delivery`, `compiled_cache_sizes` with `greenlet_requirement_markers`, `greenlet_bridge_trace`, `await_outside_greenlet`, `removed_apis`), re-run in verification on 2026-11-29 on CPython 3.14.6, macOS 27.3 arm64, SQLAlchemy 2.1.8, greenlet 3.5.6, aiosqlite 0.22.1, identical to the drafter's capture:

```text
['user_account', 'address']
DataclassDefaults(status_in_dict=False, status_value='default_status', related_in_dict_when_only_fk_given=False, inserted_status='default_status')
(1, 2) ['greenlet>=1; extra == "asyncio"']
(30, ['sync:enter', 'loop:start:1', 'loop:end:1', 'sync:resumed', 'loop:start:2', 'loop:end:2', 'sync:done'])
('MissingGreenlet', 'CORO_CLOSED')
RemovedApis(engine_has_execute=False, metadata_has_bind=False, list_select_error='ArgumentError', session_autocommit_error='ArgumentError', rows_visible_after_unmanaged_execute=0, rows_visible_after_engine_begin=1)
```

Captured test run, from `labs/`:

```text
$ uv run --frozen pytest tests/f23_history_and_primary_sources/test_the_evolution_of_sqlalchemy_from_0_1_to_1_4_future_and_the_2_0_2_1_typed_async_era.py -q
................                                                         [100%]
16 passed in 0.22s
```

That is the second verification run; the first, cold run printed `16 passed, 1 warning in 1.07s`; only the tail of that summary was captured, and its hint line ("Enable tracemalloc to get traceback where the object was allocated") is the form Python prints for a `ResourceWarning`, so the warning is only counted here: its text and origin were not captured and it did not recur on the second run, and no claim is made about it.
The drafter reports that the same command on the `sqlalchemy20` group (`uv run --frozen --no-default-groups --group dev --group sqlalchemy20 pytest ...`) printed `16 passed in 0.23s` on CPython 3.14.6; verification did not re-sync the workspace to 2.0.57 to repeat it.
The drafter also reports that every mutation listed in its report (a verb added to the plain class, an expunge between two `get()` calls, a commit on the unmanaged connection, a changed statement shape, calling the sync function without `greenlet_spawn`, dropping `selectinload`, swapping `default` for `default_factory`, and others) failed at least one test; mutation runs were paused for verification and were not repeated.

## Pitfalls

> [!warning] Lazy loads and expired attributes under `AsyncSession`
> Trigger: attribute access on a relationship or an expired column on an object loaded through `AsyncSession`, typically after `commit()` with the default `expire_on_commit=True`, or a response model that walks `user.addresses`.
> Symptom: `MissingGreenlet` ("greenlet_spawn has not been called; can't call await_() here. Was IO attempted in an unexpected place?" on 2.1.8; `await_only()` in the 2.0.57 wording), code `xd2s`, plus a `RuntimeWarning` that a driver coroutine was never awaited (seen in the lab on aiosqlite, and on 2.1.8 wrapped in `StatementError`).
> Fix: `selectinload` or `joinedload` in the statement, `await obj.awaitable_attrs.rel`, `AsyncSession(..., expire_on_commit=False)`, or `await session.run_sync(...)` (migration_14, Asynchronous IO Support; lab: `async_loading_report`).
> See [[Eliminating-N-Plus-1-Queries-Selectinload-Joinedload-Subqueryload-and-Raiseload]].

> [!warning] 2.1 autoflush now fires for every execution
> Trigger: upgrading to 2.1 with code that adds a half-built object and then runs a `text()` query, relying on 2.0 not flushing.
> Symptom: the pending object is `INSERT`ed (or an `IntegrityError` appears) at the `text()` call; the lab shows the pending row visible on 2.1.8 and invisible on 2.0.57.
> Fix: build objects completely before `add`, wrap the query in `with session.no_autoflush:`, or disable autoflush on the `Session` deliberately (migration_21, Session autoflush behavior simplified; lab: `autoflush_reaches_textual_sql`).

> [!warning] Dataclass-mapped objects created with only a foreign key
> Trigger: `MappedAsDataclass` models with `relationship(default=None)`, creating `Parent(related_id=5)`.
> Symptom: on 2.0 the generated `__init__` puts `related=None` in `__dict__` and the `INSERT` writes `NULL` for `related_id` (migration_21); the lab shows `"related" in __dict__` on 2.0.57 and not on 2.1.8, but does not flush that object, so the `NULL` versus `5` insert is the guide's statement, not a lab result.
> Fix: upgrade to 2.1 semantics, or pass the relationship object, or do not give the relationship a dataclass default on 2.0 (migration_21, ORM Mapped Dataclasses no longer populate implicit default...).

> [!warning] Unmanaged `Connection.execute()` silently rolls back in 2.0
> Trigger: porting 1.x code that relied on library-level autocommit (`conn.execute(insert(...))` then close).
> Symptom: no error, no row; the lab shows 0 rows visible after an unmanaged execute and 1 after `engine.begin()`.
> Fix: use `with engine.begin() as conn:` or `conn.commit()`; find the sites on 1.4 with `SQLALCHEMY_WARN_20=1` (migration_20, Library-level "Autocommit" removed; lab: `removed_apis`).

> [!warning] 2.1 without the `asyncio` extra
> Trigger: `pip install sqlalchemy==2.1.*` in an image that used 2.0 and got `greenlet` for free on common architectures.
> Symptom: `ImportError` from the lazy greenlet shim when the first async call runs, with the message "use the 'sqlalchemy[asyncio]' install target" (sqlalchemy 2.1.8 sqlalchemy/util/concurrency.py, `_ERROR_MESSAGE`).
> Fix: depend on `sqlalchemy[asyncio]`; the lab's `greenlet_requirement_markers` proves the extra-only marker.

> [!warning] A beta interpreter with a binary extension
> Trigger: running the lab on a 3.15.0b3 build with `greenlet` 3.5.6.
> Symptom: segmentation fault inside `getcurrent()` during SQLAlchemy's lazy `greenlet` initialization, before any test; the same code passes on 3.15.2.
> Fix: pin interpreters to final releases for async SQLAlchemy services; the cause is documented upstream: greenlet's changelog (3.5.5 entry, as of 2026-11) says binary 3.15 wheels are built with 3.15.0rc1 and are believed compatible with 3.15b4 but not earlier betas, and the crash is inside the compiled `Greenlet::context()` (the changelog does not name the field); a minimal `hasattr(greenlet.getcurrent(), 'gr_context')` reproduces the crash without SQLAlchemy.

## Security and robustness

- SQL injection: the Core and ORM bind values as parameters by construction, which is the reason to prefer `select().where(User.name == name)` over string building; `text()` with an f-string reopens the hole.
- `tstring()` (2.1, Python 3.14) automatically turns interpolated Python values into bound parameters, but its template literal text is rendered verbatim, so identifiers still must not come from users (migration_21, Template String Support).
- Credentials: since 2.0 `str(engine.url)` renders the password as `***`; use `URL.render_as_string(hide_password=False)` only where cleartext is required (whatsnew_20, `str(engine.url)` will obfuscate the password by default).
- Transaction boundaries are a robustness property: 2.0 removed library-level autocommit so a code path that forgets to commit loses data loudly in tests instead of depending on statement type; request handlers should own exactly one `Session` per unit of work.
- Concurrency: a `Session` and an `AsyncSession` are not safe to share across threads or tasks; 2.0 added state-change guards that "intentionally don't use explicit locks" and so catch many, not all, misuse cases (whatsnew_20, Session raises proactively...).
- Resource limits: the Engine pool and the 500-entry statement cache bound memory and connections, but unbounded distinct statement shapes (dynamic column lists) defeat the cache; see [[Connection-Pooling-Internals-QueuePool-AsyncAdaptedQueuePool-and-Pre-Ping]].
- Supply chain: 2.1 moves `greenlet` out of the base install, which also narrows the default binary surface; pin the extra explicitly.

## The principal's view

The decision is how much of the SQLAlchemy stack a team adopts, and the history says the layers are separable on purpose: Bayer's chapter states the goal is a "toolkit" that exposes relational concepts and treats abstraction as intentionally leaky (AOSA section 20.1).
For a FastAPI service the defensible default is Core `select()` and `insert()` for hot read and bulk paths, the ORM for aggregate-style write paths where the unit of work earns its keep, one `Session` per request, and `Mapped[T]` typing enforced by `mypy` or `pyright` in CI.
The organizational trade-off is migration cost: 1.4 exists so that a large codebase can reach 2.0 style one module at a time with `SQLALCHEMY_WARN_20=1`, and a team that skips straight from 1.3 to 2.x pays that cost in one outage window; 2.1 is cheaper from 2.0 but introduces silent behavior shifts (autoflush, dataclass defaults) that tests must pin before the bump.
Async is a deployment decision, not a performance default: the greenlet bridge preserves ORM semantics but forbids implicit I/O, so teams that cannot enforce eager loading will pay in `MissingGreenlet` incidents; a synchronous `Session` in a threadpool is a legitimate alternative.
Choose a different tool when the data model is not relational (use the store's native client), when every query is hand-written SQL (a thin driver plus typed row mapping is simpler), or when a team's strongest invariant is "the domain object saves itself" (an Active Record library such as Django's ORM matches that model; SQLAlchemy fights it by design).
Treat SQLAlchemy versions as a supported-window problem: the last released 1.4 version in the changelog is 1.4.54 (2024-09-05) and the docs label the 2.0 series "legacy version" while 2.1.9 is "current release" (as of 2026-11); this note did not fetch a formal support policy.

## Interview questions

> [!question] L5: Why does a SQLAlchemy model class have no `save()` method, and what object persists it?
>
> > [!success]- Answer
> > The ORM follows the Data Mapper pattern, so the domain class is independent of the database.
> > A `Mapper` ties the class to a `Table`, and a `Session` owns the identity map and the unit of work.
> > `session.add(obj)` registers the object and `flush()` or `commit()` emits the statements.
> > The lab shows `persistence_surface` returns the empty set for declaratively and imperatively mapped classes and `{"save"}` for a toy Active Record.
> >
> > Follow-up: What does `registry.map_imperatively` add to a plain class?

> [!question] L5: What is the difference between `engine.begin()` and `engine.connect()` in 2.0, and what happens to an `INSERT` run on a plain `connect()` block?
>
> > [!success]- Answer
> > `engine.begin()` opens a transaction that commits on clean exit and rolls back on error.
> > `engine.connect()` gives a connection with no automatic commit in 2.0 because library-level autocommit was removed.
> > An `INSERT` executed there and not committed is rolled back when the connection closes.
> > The lab shows 0 rows visible after the unmanaged execute and 1 after `engine.begin()`.
> >
> > Follow-up: How did you find the affected call sites on 1.4?

> [!question] L5: What does `Mapped[str | None]` change compared with `Mapped[str]` in a declarative model?
>
> > [!success]- Answer
> > The annotation decides nullability: without `Optional` the column is `NOT NULL`, with it the column is nullable.
> > The Python type also selects the SQL type, so `str` becomes `String`, and `type_annotation_map` can override it, for example `Annotated[str, 50]` to `String(50)`.
> > The lab reads `nullable` and `length` from the generated `Table`.
> >
> > Follow-up: Why does a bare `id: int = mapped_column(primary_key=True)` raise?

> [!question] L6: Predict the output on SQLAlchemy 2.1.8 and on 2.0.57: `p = Parent(related_id=5)` where `related` has `default=None` in a `MappedAsDataclass`. What is `"related" in p.__dict__`, and what is inserted for `related_id`?
>
> > [!success]- Answer
> > On 2.1.8 the result is `False`, because the generated `__init__` uses `DONT_SET` and the default is delivered by the descriptor.
> > `related_id=5` is inserted.
> > On 2.0.57 the result is `True` with value `None`, and SQLAlchemy favors the empty relationship, so `NULL` is inserted for `related_id`.
> > The lab asserts the `__dict__` outcome on both pinned releases; the inserted `related_id` values are from the 2.1 migration guide, because the lab does not flush that object.
> >
> > Follow-up: What does `p.status` return when `status` has `default="default_status"` and was not passed?

> [!question] L6: Debug this API: a FastAPI endpoint using `AsyncSession` returns `user.addresses` and fails with `MissingGreenlet` only after the first request commits.
>
> > [!success]- Answer
> > The relationship was never loaded, and `commit()` with `expire_on_commit=True` expired the loaded state, so the attribute access needs implicit I/O inside `getattr`.
> > Asyncio forbids that, and the greenlet bridge raises `MissingGreenlet` when `await_` runs outside `greenlet_spawn`.
> > Fix it by adding `selectinload(User.addresses)` to the statement, or `await user.awaitable_attrs.addresses`, or set `expire_on_commit=False` and load before returning.
> > The lab shows all three forms returning two rows while the implicit access raises.
> >
> > Follow-up: Why is `expire_on_commit=False` a trade-off?

> [!question] L6: Why did 1.4 exist as a separate release instead of shipping 2.0 directly?
>
> > [!success]- Answer
> > The 2.0 migration guide says every 2.0 API is available in 1.4 so applications can migrate iteratively.
> > The `future` flags and `SQLALCHEMY_WARN_20=1` let a program on 1.4 report every removed pattern as a `RemovedIn20Warning`.
> > A clean warning run means the program is "mostly cross-compatible" with 2.0, and the final step is still testing on a real 2.0 release.
> >
> > Follow-up: Which behaviors does the guide say can still differ after a clean warning run?

> [!question] L7+: Explain `greenlet_spawn` and `await_` well enough to implement them, and say what breaks if two tasks share one `AsyncSession`.
>
> > [!success]- Answer
> > `greenlet_spawn` creates a child greenlet with the current greenlet as parent and switches into it.
> > While the child is not dead, the parent awaits the awaitable the child switched out, then switches the result back in, or throws the exception into the child.
> > `await_` called inside the child does `parent.switch(awaitable)`, so a synchronous call stack can "await" without being a coroutine.
> > Outside a spawned greenlet it raises `MissingGreenlet` and closes the coroutine.
> > Two tasks sharing one session interleave state transitions on one `Session`, which 2.0's state guards partly catch with an `InvalidRequestError`; the safe design is one session per task.
> >
> > Follow-up: What does `_require_await=True` detect?

> [!question] L7+: Your team must upgrade a large service from 1.4 to 2.1. Give the sequence, the checks, and the 2.1-specific risks.
>
> > [!success]- Answer
> > Run on the latest 1.4 with `SQLALCHEMY_WARN_20=1` and warnings as errors until no `RemovedIn20Warning` remains, then turn on the `future` flags.
> > Move to 2.0, replace `declarative_base()` with `DeclarativeBase` and add `Mapped[T]` incrementally, using `__allow_unmapped__` for legacy annotated models.
> > Add tests that pin autoflush and dataclass-default behavior before moving to 2.1.
> > In 2.1 expect unconditional autoflush for `text()`, `DONT_SET` dataclass defaults, `greenlet` only via `sqlalchemy[asyncio]`, `filter_by()` ambiguity errors, and a Python 3.11 floor.
> > Roll out behind a canary, because the changes are behavioral, not syntactic.
> >
> > Follow-up: How do you prove the lock file resolves both 2.0 and 2.1 legs?

> [!question] L7+: When is the ORM the wrong choice for an API service, and what does SQLAlchemy offer instead without leaving the library?
>
> > [!success]- Answer
> > Bulk loads, reporting queries, and hot read paths do not need identity map or unit of work overhead.
> > Core `select()` and `insert()` against `Table` give the same compiled-cache and driver layer without the ORM.
> > The 2.0 ORM bulk insert path batches `INSERT ... RETURNING` where the backend supports it, which narrows the gap for writes.
> > The 1.4-to-2.0 benchmark table in the docs shows a 100000-object flush going from 88.29 s to 4.56 s on `asyncpg` over a network, which is the docs' number and not a lab result.
> >
> > Follow-up: What would you measure before moving a path from ORM to Core?

## Related

Prerequisites: [[The-Origin-and-Architecture-of-Pydantic-Starlette-and-FastAPI]]

Next: [[Annotated-Primary-Source-Reading-Canon-for-Distinguished-API-Engineers]]

See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/06-SQL-and-SQLAlchemy]]

- [[SQLAlchemy-2-x-Architecture-Core-vs-ORM-Engine-and-Unified-Select]]
- [[Session-Internals-Identity-Map-Unit-of-Work-Flush-and-Expire-On-Commit]]
- [[Async-SQLAlchemy-Under-the-Hood-Greenlet-Bridge-and-MissingGreenlet]]
- [[Why-Sharing-an-AsyncSession-Across-Concurrent-Tasks-Corrupts-State]]
- [[Eliminating-N-Plus-1-Queries-Selectinload-Joinedload-Subqueryload-and-Raiseload]]
- [[History-of-Async-Python-Select-Twisted-Tornado-Gevent-Yield-From-and-Asyncio]]
- Lab: `labs/tests/f23_history_and_primary_sources/test_the_evolution_of_sqlalchemy_from_0_1_to_1_4_future_and_the_2_0_2_1_typed_async_era.py`

## Further reading

- Michael Bayer, "SQLAlchemy", The Architecture of Open Source Applications, Volume 2 (aosabook.org/en/v2/sqlalchemy.html): the author's own account of Core/ORM, classical vs Declarative, and the unit of work.
- Martin Fowler, Data Mapper and Active Record entries (martinfowler.com/eaaCatalog): the pattern definitions SQLAlchemy cites.
- SQLAlchemy 1.4 "What's New" (migration_14): the unified `select()`, caching, and asyncio design in the maintainers' words.
- SQLAlchemy 2.0 "Major Migration Guide" and "What's New" (migration_20, whatsnew_20): the removal list, `Mapped[T]`, and typing rationale.
- SQLAlchemy 2.1 "What's New" (migration_21): autoflush, dataclass `DONT_SET`, PEP 646 rows, and the greenlet extra.
- SQLAlchemy changelogs 0.1, 1.4, 2.0, 2.1: release dates and per-change issue numbers.
- PEP 484, PEP 526, PEP 593, PEP 646, PEP 681: the typing standards the 2.x ORM is built on.
- `sqlalchemy/util/concurrency.py` at tag `rel_2_1_8`: 272 lines that explain the whole asyncio design.
