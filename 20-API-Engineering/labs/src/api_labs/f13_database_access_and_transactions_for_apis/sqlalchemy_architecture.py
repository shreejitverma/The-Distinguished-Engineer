"""SQLAlchemy 2.x architecture lab: Core and ORM over one Engine, with the compile cache observable.

Everything runs against SQLite (`pysqlite`), so no server or network is needed.
A `before_cursor_execute` listener records, for every statement that reaches the DBAPI cursor,
the `CacheStats` verdict, the identity of the `Compiled` object, and the `CompileState` class.
That makes the claims "same shape -> one compilation" and "an ORM-enabled select takes the
ORM compile plugin" checkable instead of asserted.
"""

from __future__ import annotations

import time
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Any, cast

from sqlalchemy import (
    Column,
    Double,
    ForeignKey,
    Integer,
    MetaData,
    Numeric,
    String,
    Table,
    create_engine,
    event,
    insert,
    select,
)
from sqlalchemy.engine.interfaces import CacheStats
from sqlalchemy.orm import DeclarativeBase, Mapped, Session, mapped_column, relationship
from sqlalchemy.pool import StaticPool

if TYPE_CHECKING:
    from collections.abc import Callable

    from sqlalchemy import Engine
    from sqlalchemy.sql.expression import ClauseElement


class Base(DeclarativeBase):
    """Declarative base: subclasses are mapped when the class statement finishes."""


class Account(Base):
    """ORM entity; `Account.__table__` is the Core `Table` the declarative scan produced."""

    __tablename__ = "account"

    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(30))
    nickname: Mapped[str | None]
    balance: Mapped[float]


account_table = cast("Table", Account.__table__)
"""`Account.__table__` narrowed to `Table`, which is what `insert()` accepts statically."""

core_metadata = MetaData()

core_account = Table(
    "account_core",
    core_metadata,
    Column("id", Integer, primary_key=True),
    Column("name", String(30), nullable=False),
    Column("nickname", String, nullable=True),
    Column("balance", Double, nullable=False),
)
"""A Core-only twin of `Account`: same columns, no mapper, no entity."""


class WideBase(DeclarativeBase):
    """A base whose `type_annotation_map` overrides the default Python-to-SQL type mapping."""

    type_annotation_map = {str: String(40), float: Numeric(12, 2)}  # noqa: RUF012


class Ledger(WideBase):
    __tablename__ = "ledger"

    id: Mapped[int] = mapped_column(primary_key=True)
    label: Mapped[str]
    amount: Mapped[float]


class ConfigBase(DeclarativeBase):
    """Own registry, so its mappers configure independently of every other lab."""


class Parent(ConfigBase):
    __tablename__ = "cfg_parent"

    id: Mapped[int] = mapped_column(primary_key=True)
    children: Mapped[list[Child]] = relationship(back_populates="parent")


class Child(ConfigBase):
    __tablename__ = "cfg_child"

    id: Mapped[int] = mapped_column(primary_key=True)
    parent_id: Mapped[int] = mapped_column(ForeignKey("cfg_parent.id"))
    parent: Mapped[Parent] = relationship(back_populates="children")


class BrokenBase(DeclarativeBase):
    """Own registry for a mapping whose relationship target does not exist."""


class Orphan(BrokenBase):
    __tablename__ = "broken_orphan"

    id: Mapped[int] = mapped_column(primary_key=True)
    ghost: Mapped[Any] = relationship("DoesNotExist")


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


def seed_rows(engine: Engine, count: int) -> None:
    """Insert `count` rows into `account` and `account_core`, then empty the compiled cache."""
    rows = [
        {"id": i, "name": f"user{i}", "nickname": None, "balance": float(i)}
        for i in range(1, count + 1)
    ]
    with engine.begin() as conn:
        conn.execute(insert(account_table), rows)
        conn.execute(insert(core_account), rows)
    engine.clear_compiled_cache()


def stack_summary(engine: Engine) -> dict[str, str]:
    """The classes that sit behind `create_engine(url)`."""
    return {
        "engine": type(engine).__name__,
        "dialect": type(engine.dialect).__name__,
        "driver": engine.dialect.driver,
        "pool": type(engine.pool).__name__,
    }


def compiled_sql(statement: ClauseElement, engine: Engine) -> tuple[str, dict[str, Any]]:
    """Whitespace-normalised SQL and extracted parameters for the engine's dialect."""
    compiled = statement.compile(dialect=engine.dialect)
    params = {str(key): value for key, value in (compiled.params or {}).items()}
    return " ".join(str(compiled).split()), params


def cache_key_and_values(statement: ClauseElement) -> tuple[tuple[Any, ...], list[Any]]:
    """The structural cache key of a statement and the literal values extracted from it."""
    cache_key = statement._generate_cache_key()  # pyright: ignore[reportPrivateUsage]
    if cache_key is None:
        raise AssertionError("statement is not cacheable")
    return cache_key.key, [bind.value for bind in cache_key.bindparams]


def plugin_of(statement: ClauseElement) -> str | None:
    """Name of the compile-state plugin a statement will use (`"orm"` or `None`)."""
    attrs = statement._propagate_attrs  # pyright: ignore[reportPrivateUsage]
    plugin = attrs.get("compile_state_plugin")
    return None if plugin is None else str(plugin)


def engine_cache_size(engine: Engine) -> int:
    """Entries in the engine's compiled cache (0 when `query_cache_size=0`)."""
    cache = engine._compiled_cache  # pyright: ignore[reportPrivateUsage]
    return 0 if cache is None else len(cache)


def engine_cache_capacity(engine: Engine) -> int | None:
    """The `LRUCache.capacity` the engine was created with, or `None` when caching is off."""
    cache = engine._compiled_cache  # pyright: ignore[reportPrivateUsage]
    return None if cache is None else int(getattr(cache, "capacity", -1))


@dataclass(frozen=True)
class CacheProfile:
    """Aggregate cache verdicts for `executions` runs of one statement shape."""

    executions: int
    hits: int
    misses: int
    disabled: int
    distinct_compiled: int


def profile_cache(kind: str, *, iterations: int, cached: bool) -> CacheProfile:
    """Run one statement shape `iterations` times with a different literal each time.

    `kind` is `"core"` (select on the Core twin table) or `"orm"` (select of the entity).
    """
    engine, recorder = make_engine()
    seed_rows(engine, iterations + 1)
    recorder.clear()
    with Session(engine) as session:
        for i in range(1, iterations + 1):
            if kind == "orm":
                stmt = select(Account).where(Account.id == i)
            else:
                stmt = select(core_account).where(core_account.c.id == i)
            options: dict[str, Any] = {} if cached else {"compiled_cache": None}
            session.execute(stmt, execution_options=options).all()
    stats = recorder.cache_stats()
    profile = CacheProfile(
        executions=len(stats),
        hits=stats.count(CacheStats.CACHE_HIT),
        misses=stats.count(CacheStats.CACHE_MISS),
        disabled=stats.count(CacheStats.CACHING_DISABLED),
        distinct_compiled=recorder.distinct_compiled(),
    )
    engine.dispose()
    return profile


def _timed(fn: Callable[[int], object], iterations: int, repeats: int) -> float:
    """Minimum over `repeats` of the mean ns per call across `iterations` calls."""
    for i in range(min(50, iterations)):
        fn(i)
    best = float("inf")
    for _ in range(repeats):
        start = time.perf_counter_ns()
        for i in range(iterations):
            fn(i)
        best = min(best, (time.perf_counter_ns() - start) / iterations)
    return best


def measure_overhead(*, iterations: int = 2000, repeats: int = 5) -> dict[str, float]:
    """ns per call for building, keying, compiling, and executing Core vs ORM statements.

    The point lookups return one row, the range queries return 100 rows.
    The `_nocache` scenarios pass `compiled_cache=None`, so every call compiles from scratch.
    """
    engine, _ = make_engine()
    seed_rows(engine, 1000)
    dialect = engine.dialect
    table = core_account

    no_cache: dict[str, Any] = {"compiled_cache": None}

    def pid(i: int) -> int:
        return i % 900 + 1

    with engine.connect() as conn, Session(engine) as session:

        def core_point(i: int) -> object:
            return conn.execute(select(table).where(table.c.id == pid(i))).all()

        def core_point_nocache(i: int) -> object:
            stmt = select(table).where(table.c.id == pid(i))
            return conn.execute(stmt, execution_options=no_cache).all()

        def orm_entity_point(i: int) -> object:
            session.expunge_all()
            return session.execute(select(Account).where(Account.id == pid(i))).all()

        def orm_entity_point_nocache(i: int) -> object:
            session.expunge_all()
            stmt = select(Account).where(Account.id == pid(i))
            return session.execute(stmt, execution_options=no_cache).all()

        def orm_columns_point(i: int) -> object:
            stmt = select(Account.id, Account.name, Account.nickname, Account.balance)
            return session.execute(stmt.where(Account.id == pid(i))).all()

        def core_range(i: int) -> object:
            return conn.execute(select(table).where(table.c.id <= 100 + i % 5)).all()

        def orm_entity_range(i: int) -> object:
            session.expunge_all()
            return session.execute(select(Account).where(Account.id <= 100 + i % 5)).all()

        def orm_columns_range(i: int) -> object:
            stmt = select(Account.id, Account.name, Account.nickname, Account.balance)
            return session.execute(stmt.where(Account.id <= 100 + i % 5)).all()

        scenarios: dict[str, Callable[[int], object]] = {
            "build_core": lambda i: select(table).where(table.c.id == pid(i)),
            "build_orm": lambda i: select(Account).where(Account.id == pid(i)),
            "cache_key_core": lambda i: (
                select(table).where(table.c.id == pid(i))._generate_cache_key()  # pyright: ignore[reportPrivateUsage]
            ),
            "cache_key_orm": lambda i: (
                select(Account).where(Account.id == pid(i))._generate_cache_key()  # pyright: ignore[reportPrivateUsage]
            ),
            "compile_core": lambda i: (
                select(table).where(table.c.id == pid(i)).compile(dialect=dialect)
            ),
            "compile_orm": lambda i: (
                select(Account).where(Account.id == pid(i)).compile(dialect=dialect)
            ),
            "point_core_cached": core_point,
            "point_core_nocache": core_point_nocache,
            "point_orm_entity_cached": orm_entity_point,
            "point_orm_entity_nocache": orm_entity_point_nocache,
            "point_orm_columns_cached": orm_columns_point,
            "range100_core_cached": core_range,
            "range100_orm_entity_cached": orm_entity_range,
            "range100_orm_columns_cached": orm_columns_range,
        }
        result = {name: _timed(fn, iterations, repeats) for name, fn in scenarios.items()}
    engine.dispose()
    return result
