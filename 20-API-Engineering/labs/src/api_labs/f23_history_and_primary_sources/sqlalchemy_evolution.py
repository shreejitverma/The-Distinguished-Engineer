"""Executable milestones of SQLAlchemy from the 0.x Data Mapper to the 2.1 typed, async ORM.

Each function proves one claim made by the note against the pinned SQLAlchemy release
(2.1.8 in the default dependency group, 2.0.57 in the `sqlalchemy20` group):

1. Data Mapper vs Active Record: a mapped class carries no persistence verbs, the Session owns them.
2. Unit of work: flush order follows foreign-key dependencies, not the order of `Session.add`.
3. 1.4/2.0 unification: `Query` and `select()` produce the same statement and the same objects.
4. 2.0 removals: connectionless execution, bound metadata, autocommit, list-style `select()`.
5. PEP 484 `Mapped[T]`: column type and nullability are derived from annotations.
6. 2.1 dataclass defaults are delivered by descriptor, not stored in `__dict__`.
7. 2.1 unconditional autoflush and the greenlet-only-in-the-asyncio-extra packaging change.
8. The greenlet bridge that lets sync ORM internals `await` through `AsyncSession`.
"""

from __future__ import annotations

import asyncio
import importlib.metadata
import inspect
import sqlite3
from dataclasses import dataclass
from typing import TYPE_CHECKING, Annotated, ClassVar

import sqlalchemy
from sqlalchemy import (
    Column,
    Engine,
    ForeignKey,
    Integer,
    MetaData,
    String,
    Table,
    create_engine,
    event,
    insert,
    select,
    text,
)
from sqlalchemy import exc as sa_exc
from sqlalchemy.ext.asyncio import AsyncAttrs, AsyncSession, create_async_engine
from sqlalchemy.orm import (
    DeclarativeBase,
    Mapped,
    MappedAsDataclass,
    Session,
    mapped_column,
    registry,
    relationship,
    selectinload,
)
from sqlalchemy.util import concurrency as sa_concurrency

if TYPE_CHECKING:
    from collections.abc import Sequence

    from sqlalchemy import Row, Select
    from sqlalchemy.engine.base import Connection
    from sqlalchemy.engine.interfaces import DBAPICursor, ExecutionContext


# 2.1 names the bridge `await_` and keeps `await_only` as an alias; 2.0.57 has only `await_only`.
await_ = getattr(sa_concurrency, "await_", None) or sa_concurrency.await_only
greenlet_spawn = sa_concurrency.greenlet_spawn


def sqlalchemy_series() -> tuple[int, int]:
    """Return the installed (major, minor) series, for example (2, 1)."""
    major, minor = sqlalchemy.__version__.split(".")[:2]
    return int(major), int(minor)


# ---------------------------------------------------------------------------
# 1. Data Mapper vs Active Record
# ---------------------------------------------------------------------------

PERSISTENCE_VERBS = frozenset({"save", "delete", "update", "insert", "commit"})


class ToyActiveRecord:
    """Fowler's Active Record: the domain object wraps a row and owns its database access."""

    connection: ClassVar[sqlite3.Connection]
    table: ClassVar[str]
    columns: ClassVar[tuple[str, ...]]

    def save(self) -> None:
        names = ", ".join(self.columns)
        marks = ", ".join("?" for _ in self.columns)
        values = tuple(getattr(self, name) for name in self.columns)
        sql = f"INSERT INTO {self.table} ({names}) VALUES ({marks})"  # noqa: S608
        self.connection.execute(sql, values)


class ToyAccount(ToyActiveRecord):
    table = "account"
    columns = ("id", "owner")

    def __init__(self, id: int, owner: str) -> None:
        self.id = id
        self.owner = owner


class PlainAccount:
    """A domain class with no base class and no persistence code (Data Mapper input)."""

    def __init__(self, id: int, owner: str) -> None:
        self.id = id
        self.owner = owner


class DeclarativeBank(DeclarativeBase):
    """Declarative base: the 'looks like Active Record' spelling of a Data Mapper."""


class DeclarativeAccount(DeclarativeBank):
    __tablename__ = "account"

    id: Mapped[int] = mapped_column(primary_key=True)
    owner: Mapped[str]


def persistence_surface(cls: type) -> frozenset[str]:
    """Return which persistence verbs the class itself exposes."""
    return frozenset(name for name in PERSISTENCE_VERBS if hasattr(cls, name))


@dataclass(frozen=True)
class MappingReport:
    """What changed on a plain class when it was mapped imperatively."""

    surface_before: frozenset[str]
    surface_after: frozenset[str]
    mro_names: tuple[str, ...]
    has_state_before: bool
    has_state_after: bool
    class_attribute_instrumented: bool
    same_object_in_one_session: bool
    same_object_across_sessions: bool
    rows_after_flush: int


def imperative_mapping_report() -> MappingReport:
    """Map `PlainAccount` onto a Core `Table` with `registry.map_imperatively`."""
    plain = type("PlainAccountCopy", (PlainAccount,), {})
    surface_before = persistence_surface(plain)
    has_state_before = hasattr(plain(1, "x"), "_sa_instance_state")

    reg = registry()
    table = Table(
        "account",
        reg.metadata,
        Column("id", Integer, primary_key=True),
        Column("owner", String),
    )
    reg.map_imperatively(plain, table)

    engine = create_engine("sqlite://")
    reg.metadata.create_all(engine)
    with Session(engine) as first:
        first.add(plain(1, "ada"))
        first.commit()
        one = first.get(plain, 1)
        two = first.get(plain, 1)
        rows_after_flush = (
            first.connection().execute(text("SELECT count(*) FROM account")).scalar_one()
        )
    with Session(engine) as second:
        elsewhere = second.get(plain, 1)
    engine.dispose()

    return MappingReport(
        surface_before=surface_before,
        surface_after=persistence_surface(plain),
        mro_names=tuple(klass.__name__ for klass in plain.__mro__),
        has_state_before=has_state_before,
        has_state_after=hasattr(plain(2, "y"), "_sa_instance_state"),
        class_attribute_instrumented=type(vars(plain)["id"]).__name__ == "InstrumentedAttribute",
        same_object_in_one_session=one is two,
        same_object_across_sessions=one is elsewhere,
        rows_after_flush=rows_after_flush,
    )


def toy_active_record_roundtrip() -> int:
    """Insert through `ToyAccount.save()` and return the persisted row count."""
    connection = sqlite3.connect(":memory:")
    connection.execute("CREATE TABLE account (id INTEGER PRIMARY KEY, owner TEXT)")
    ToyAccount.connection = connection
    ToyAccount(1, "ada").save()
    count = connection.execute("SELECT count(*) FROM account").fetchone()[0]
    connection.close()
    return int(count)


# ---------------------------------------------------------------------------
# 2. Typed declarative models shared by sections 2, 3, 5 and the static typing proof
# ---------------------------------------------------------------------------

str50 = Annotated[str, 50]
intpk = Annotated[int, mapped_column(primary_key=True)]


class TypedBase(DeclarativeBase):
    type_annotation_map: ClassVar[dict[object, object]] = {str50: String(50)}


class User(TypedBase):
    __tablename__ = "user_account"

    id: Mapped[intpk]
    name: Mapped[str50]
    fullname: Mapped[str | None]
    addresses: Mapped[list[Address]] = relationship(back_populates="user")


class Address(TypedBase):
    __tablename__ = "address"

    id: Mapped[intpk]
    email: Mapped[str]
    user_id: Mapped[int] = mapped_column(ForeignKey("user_account.id"))
    user: Mapped[User] = relationship(back_populates="addresses")


@dataclass(frozen=True)
class ColumnFacts:
    sql_type: str
    length: int | None
    nullable: bool
    primary_key: bool


def derived_columns() -> dict[str, ColumnFacts]:
    """Return the column facts SQLAlchemy derived from the `Mapped[T]` annotations of `User`."""
    facts: dict[str, ColumnFacts] = {}
    for column in User.__table__.columns:
        sql_type = column.type
        facts[column.name] = ColumnFacts(
            sql_type=type(sql_type).__name__,
            length=getattr(sql_type, "length", None),
            nullable=bool(column.nullable),
            primary_key=column.primary_key,
        )
    return facts


def unmapped_annotation_error() -> str:
    """Return the error class name for a plain `int` annotation on a `mapped_column()` attribute."""

    class Strict(DeclarativeBase):
        pass

    try:

        class Legacy(Strict):  # pyright: ignore[reportUnusedClass]
            __tablename__ = "legacy"
            id: int = mapped_column(primary_key=True)  # type: ignore[assignment]

    except sa_exc.ArgumentError as exc:
        return type(exc).__name__
    return "no-error"


def user_and_address_engine() -> Engine:
    engine = create_engine("sqlite://")
    TypedBase.metadata.create_all(engine)
    return engine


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


def legacy_query_matches_select() -> tuple[bool, bool]:
    """Return (same SQL text, same objects) for `Session.query` versus `select()`."""
    engine = user_and_address_engine()
    with Session(engine) as session:
        session.add(User(id=1, name="ada"))
        session.flush()
        legacy = session.query(User).filter(User.name == "ada")
        modern = select(User).where(User.name == "ada")
        same_sql = str(legacy.statement) == str(modern)
        same_objects = legacy.all() == list(session.execute(modern).scalars())
    engine.dispose()
    return same_sql, same_objects


def user_pairs() -> list[tuple[int, str]]:
    """Statically typed row access: `select(User.id, User.name)` is `Select[int, str]` in 2.1."""
    engine = user_and_address_engine()
    stmt: Select[int, str] = select(User.id, User.name)
    with Session(engine) as session:
        session.add_all([User(id=2, name="grace"), User(id=1, name="ada")])
        session.flush()
        rows: Sequence[Row[int, str]] = session.execute(stmt.order_by(User.id)).all()
        pairs = [(row[0], row[1]) for row in rows]
    engine.dispose()
    return pairs


# ---------------------------------------------------------------------------
# 3. What 2.0 removed
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class RemovedApis:
    engine_has_execute: bool
    metadata_has_bind: bool
    list_select_error: str
    session_autocommit_error: str
    rows_visible_after_unmanaged_execute: int
    rows_visible_after_engine_begin: int


def removed_apis(database_path: str) -> RemovedApis:
    """Probe each API the 2.0 migration guide lists as removed, against a file SQLite database."""
    engine = create_engine(f"sqlite:///{database_path}")
    metadata = MetaData()
    things = Table("things", metadata, Column("id", Integer, primary_key=True))
    metadata.create_all(engine)

    try:
        select([things.c.id])  # type: ignore[call-overload]  # pyright: ignore[reportCallIssue,reportArgumentType]
        list_select_error = "no-error"
    except sa_exc.ArgumentError as exc:
        list_select_error = type(exc).__name__

    try:
        Session(engine, autocommit=True)  # type: ignore[arg-type]  # pyright: ignore[reportArgumentType]
        session_autocommit_error = "no-error"
    except sa_exc.ArgumentError as exc:
        session_autocommit_error = type(exc).__name__

    with engine.connect() as conn:
        conn.execute(insert(things).values(id=1))
    with engine.connect() as conn:
        unmanaged = conn.execute(text("SELECT count(*) FROM things")).scalar_one()

    with engine.begin() as conn:
        conn.execute(insert(things).values(id=2))
    with engine.connect() as conn:
        managed = conn.execute(text("SELECT count(*) FROM things")).scalar_one()
    engine.dispose()

    return RemovedApis(
        engine_has_execute=hasattr(engine, "execute"),
        metadata_has_bind=hasattr(metadata, "bind"),
        list_select_error=list_select_error,
        session_autocommit_error=session_autocommit_error,
        rows_visible_after_unmanaged_execute=unmanaged,
        rows_visible_after_engine_begin=managed,
    )


def compiled_cache_sizes() -> tuple[int, int]:
    """Return cache sizes after a re-run with a new literal and after a new statement shape."""
    engine = user_and_address_engine()
    cache: dict[object, object] = {}
    with engine.connect().execution_options(compiled_cache=cache) as conn:
        conn.execute(select(User).where(User.id == 1))
        conn.execute(select(User).where(User.id == 2))
        same_shape = len(cache)
        conn.execute(select(User).where(User.name == "ada"))
        new_shape = len(cache)
    engine.dispose()
    return same_shape, new_shape


# ---------------------------------------------------------------------------
# 4. 2.1 behavior changes
# ---------------------------------------------------------------------------


class DataclassBase(MappedAsDataclass, DeclarativeBase):
    pass


class Child(DataclassBase):
    __tablename__ = "child"

    id: Mapped[int] = mapped_column(primary_key=True, init=False)


class Parent(DataclassBase):
    __tablename__ = "parent"

    id: Mapped[int] = mapped_column(primary_key=True, init=False)
    status: Mapped[str] = mapped_column(default="default_status")
    related_id: Mapped[int | None] = mapped_column(ForeignKey("child.id"), default=None)
    related: Mapped[Child | None] = relationship(default=None)


@dataclass(frozen=True)
class DataclassDefaults:
    status_in_dict: bool
    status_value: str
    related_in_dict_when_only_fk_given: bool
    inserted_status: str


def dataclass_default_delivery() -> DataclassDefaults:
    engine = create_engine("sqlite://")
    DataclassBase.metadata.create_all(engine)
    bare = Parent()
    only_fk = Parent(related_id=5)
    with Session(engine) as session:
        session.add(Child())
        session.flush()
        stored = Parent()
        session.add(stored)
        session.flush()
        inserted = session.execute(
            text("SELECT status FROM parent WHERE id = :id"), {"id": stored.id}
        ).scalar_one()
    engine.dispose()
    return DataclassDefaults(
        status_in_dict="status" in bare.__dict__,
        status_value=bare.status,
        related_in_dict_when_only_fk_given="related" in only_fk.__dict__,
        inserted_status=inserted,
    )


def autoflush_reaches_textual_sql() -> bool:
    """Return True when a pending object is visible to a `text()` query (autoflush ran)."""
    engine = user_and_address_engine()
    with Session(engine) as session:
        session.add(User(id=1, name="ada"))
        count = session.execute(text("SELECT count(*) FROM user_account")).scalar_one()
    engine.dispose()
    return int(count) == 1


def greenlet_requirement_markers() -> list[str]:
    """Return the `Requires-Dist` lines of the installed SQLAlchemy that mention greenlet."""
    return [r for r in importlib.metadata.requires("sqlalchemy") or [] if r.startswith("greenlet")]


# ---------------------------------------------------------------------------
# 5. The asyncio greenlet bridge
# ---------------------------------------------------------------------------


async def greenlet_bridge_trace() -> tuple[int, list[str]]:
    """Run a sync function that awaits twice; return its result and the event trace."""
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


def await_outside_greenlet() -> tuple[str, str]:
    """Call `await_` from plain sync code; return the error name and the coroutine state."""

    async def never_runs() -> int:
        return 1

    coroutine = never_runs()
    try:
        await_(coroutine)
    except sa_exc.MissingGreenlet as exc:
        return type(exc).__name__, inspect.getcoroutinestate(coroutine)
    return "no-error", inspect.getcoroutinestate(coroutine)


class AsyncBase(AsyncAttrs, DeclarativeBase):
    pass


class Author(AsyncBase):
    __tablename__ = "author"

    id: Mapped[int] = mapped_column(primary_key=True)
    books: Mapped[list[Book]] = relationship()


class Book(AsyncBase):
    __tablename__ = "book"

    id: Mapped[int] = mapped_column(primary_key=True)
    author_id: Mapped[int] = mapped_column(ForeignKey("author.id"))


@dataclass(frozen=True)
class AsyncLoading:
    implicit_lazy_load_error: str
    lazy_error_wrapped_in_statement_error: bool
    awaitable_attrs_count: int
    selectin_count: int
    run_sync_count: int


async def async_loading_report() -> AsyncLoading:
    """Show which relationship loads work under `AsyncSession` and which raise."""
    engine = create_async_engine("sqlite+aiosqlite://")
    async with engine.begin() as conn:
        await conn.run_sync(AsyncBase.metadata.create_all)
    async with AsyncSession(engine, expire_on_commit=False) as session:
        session.add(Author(id=1, books=[Book(id=1), Book(id=2)]))
        await session.commit()
    async with AsyncSession(engine) as session:
        author = (await session.execute(select(Author))).scalar_one()
        try:
            _ = author.books
            lazy_error = "no-error"
            wrapped = False
        except sa_exc.MissingGreenlet as exc:
            lazy_error = type(exc).__name__
            wrapped = False
        except sa_exc.StatementError as exc:
            lazy_error = type(exc.orig).__name__
            wrapped = True
        awaited = len(await author.awaitable_attrs.books)
    async with AsyncSession(engine) as session:
        eager = (
            await session.execute(select(Author).options(selectinload(Author.books)))
        ).scalar_one()
        selectin = len(eager.books)
    async with AsyncSession(engine) as session:
        author = (await session.execute(select(Author))).scalar_one()
        via_run_sync = await session.run_sync(lambda sync_session: len(author.books))
    await engine.dispose()
    return AsyncLoading(lazy_error, wrapped, awaited, selectin, via_run_sync)
