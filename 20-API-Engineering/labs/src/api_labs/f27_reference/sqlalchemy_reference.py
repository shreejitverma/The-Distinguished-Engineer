"""Executable companion to the SQLAlchemy 2.x and Alembic reference sheet.

Every table row in the note maps to a function here that runs against SQLite through
``aiosqlite`` (no network) or compiles a statement for a server dialect without connecting.
Nothing here needs PostgreSQL: statements that only a server can execute (``FOR UPDATE``)
are proven by compiling them for the target dialect, and the SQLite run proves the
silent no-op that makes SQLite a poor stand-in for lock tests.
"""

from __future__ import annotations

import asyncio
import contextlib
import gc
import io
import math
import time
import warnings
from dataclasses import dataclass, field
from pathlib import Path
from typing import TYPE_CHECKING, Any

from alembic import command
from alembic.autogenerate import compare_metadata, produce_migrations, render_python_code
from alembic.config import Config
from alembic.migration import MigrationContext
from alembic.script import ScriptDirectory
from sqlalchemy import (
    Column,
    ForeignKey,
    Integer,
    MetaData,
    String,
    Table,
    create_engine,
    delete,
    event,
    exists,
    func,
    insert,
    literal,
    select,
    text,
    union_all,
    update,
)
from sqlalchemy import exc as sa_exc
from sqlalchemy.engine import make_url
from sqlalchemy.ext.asyncio import (
    AsyncAttrs,
    AsyncEngine,
    AsyncSession,
    async_sessionmaker,
    create_async_engine,
)
from sqlalchemy.orm import (
    DeclarativeBase,
    Mapped,
    aliased,
    immediateload,
    joinedload,
    mapped_column,
    raiseload,
    relationship,
    selectinload,
    subqueryload,
)

if TYPE_CHECKING:
    from collections.abc import AsyncGenerator, Awaitable, Callable

    from sqlalchemy.engine import Dialect
    from sqlalchemy.engine.interfaces import DBAPICursor, ExecutionContext
    from sqlalchemy.ext.asyncio import AsyncConnection
    from sqlalchemy.orm.interfaces import ORMOption
    from sqlalchemy.sql import Executable, Select


# --------------------------------------------------------------------------------------
# Models and plumbing
# --------------------------------------------------------------------------------------


class Base(AsyncAttrs, DeclarativeBase):
    pass


class Author(Base):
    __tablename__ = "ref_author"

    id: Mapped[int] = mapped_column(primary_key=True)
    name: Mapped[str] = mapped_column(String(50))
    books: Mapped[list[Book]] = relationship(back_populates="author", order_by="Book.id")


class Book(Base):
    __tablename__ = "ref_book"

    id: Mapped[int] = mapped_column(primary_key=True)
    author_id: Mapped[int] = mapped_column(ForeignKey("ref_author.id"))
    title: Mapped[str] = mapped_column(String(80))
    pages: Mapped[int]
    author: Mapped[Author] = relationship(back_populates="books")


@dataclass
class StatementRecorder:
    """Collects every string handed to ``cursor.execute`` on one engine."""

    statements: list[str] = field(default_factory=list[str])

    def attach(self, engine: AsyncEngine) -> None:
        event.listen(engine.sync_engine, "before_cursor_execute", self._record)

    def _record(
        self,
        conn: object,
        cursor: DBAPICursor,
        statement: str,
        parameters: object,
        context: ExecutionContext | None,
        executemany: bool,
    ) -> None:
        self.statements.append(statement)

    def clear(self) -> None:
        self.statements.clear()

    def count(self, prefix: str = "SELECT") -> int:
        return sum(1 for s in self.statements if s.lstrip().upper().startswith(prefix))


def file_url(path: Path) -> str:
    return f"sqlite+aiosqlite:///{path}"


async def create_schema(engine: AsyncEngine) -> None:
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)


async def seed(engine: AsyncEngine, authors: int = 3, books_per_author: int = 3) -> None:
    """Insert ``authors`` authors with ``books_per_author`` books of 100, 200, ... pages."""
    factory = async_sessionmaker(engine, expire_on_commit=False)
    async with factory() as session:
        for a in range(1, authors + 1):
            session.add(
                Author(
                    id=a,
                    name=f"a{a}",
                    books=[
                        Book(id=a * 10 + b, title=f"a{a}-b{b}", pages=100 * (b + 1))
                        for b in range(books_per_author)
                    ],
                )
            )
        await session.commit()


@contextlib.asynccontextmanager
async def seeded_engine(path: Path, **engine_kwargs: Any) -> AsyncGenerator[AsyncEngine]:
    """Yield a file-backed aiosqlite engine with the schema created and 3x3 rows seeded."""
    engine = create_async_engine(file_url(path), **engine_kwargs)
    try:
        await create_schema(engine)
        await seed(engine)
        yield engine
    finally:
        await engine.dispose()


# --------------------------------------------------------------------------------------
# Result methods: what each terminal call does with the rows it does not return
# --------------------------------------------------------------------------------------


def _outcome(call: Callable[[], object]) -> str:
    try:
        value = call()
    except sa_exc.SQLAlchemyError as exc:
        return type(exc).__name__
    return repr(value)


async def result_method_outcomes(session: AsyncSession) -> dict[str, str]:
    """Run each terminal ``Result`` method against 0, 1, or 3 matching rows."""
    three = select(Author.name).order_by(Author.id)
    one = three.where(Author.id == 1)
    none = three.where(Author.id == 99)
    out: dict[str, str] = {}
    out["scalars().all() on 3 rows"] = _outcome((await session.scalars(three)).all)
    out["scalar() on 3 rows"] = _outcome((await session.execute(three)).scalar)
    out["scalar_one() on 3 rows"] = _outcome((await session.execute(three)).scalar_one)
    out["scalar_one() on 0 rows"] = _outcome((await session.execute(none)).scalar_one)
    out["scalar_one_or_none() on 0 rows"] = _outcome(
        (await session.execute(none)).scalar_one_or_none
    )
    out["scalar_one_or_none() on 3 rows"] = _outcome(
        (await session.execute(three)).scalar_one_or_none
    )
    out["scalar_one() on 1 row"] = _outcome((await session.execute(one)).scalar_one)
    out["first() on 3 rows"] = _outcome((await session.execute(three)).first)
    out["one() on 3 rows"] = _outcome((await session.execute(three)).one)
    out["one_or_none() on 0 rows"] = _outcome((await session.execute(none)).one_or_none)
    out["mappings().first()"] = _outcome((await session.execute(one)).mappings().first)
    out["scalars().unique().all() on 3 rows"] = _outcome(
        (await session.scalars(three)).unique().all
    )
    return out


# --------------------------------------------------------------------------------------
# select() pattern catalog
# --------------------------------------------------------------------------------------


@dataclass(frozen=True)
class SelectPattern:
    name: str
    build: Callable[[], Any]
    expected_rows: int


def _cte_pattern() -> Executable:
    big = select(Book.author_id, func.sum(Book.pages).label("total")).group_by(Book.author_id).cte()
    return select(Author.name, big.c.total).join(big, big.c.author_id == Author.id)


def _alias_pattern() -> Executable:
    other = aliased(Book)
    return (
        select(Book.title, other.title)
        .join(other, (Book.author_id == other.author_id) & (Book.id < other.id))
        .where(Book.author_id == 1)
    )


SELECT_PATTERNS: tuple[SelectPattern, ...] = (
    SelectPattern("where_in", lambda: select(Book.title).where(Book.id.in_([10, 11, 99])), 2),
    SelectPattern("filter_by", lambda: select(Author).filter_by(name="a1"), 1),
    SelectPattern(
        "join_from",
        lambda: select(Author.name, Book.title).join_from(Author, Book).where(Book.pages >= 300),
        3,
    ),
    SelectPattern(
        "outerjoin_group_having",
        lambda: (
            select(Author.name, func.count(Book.id))
            .outerjoin(Author.books)
            .group_by(Author.id)
            .having(func.count(Book.id) >= 3)
        ),
        3,
    ),
    SelectPattern(
        "exists",
        lambda: select(Author.name).where(
            exists().where(Book.author_id == Author.id, Book.pages > 250)
        ),
        3,
    ),
    SelectPattern(
        "scalar_subquery",
        lambda: select(
            Author.name,
            select(func.count(Book.id))
            .where(Book.author_id == Author.id)
            .correlate(Author)
            .scalar_subquery(),
        ),
        3,
    ),
    SelectPattern("cte", _cte_pattern, 3),
    SelectPattern("self_join_alias", _alias_pattern, 3),
    SelectPattern(
        "limit_offset_ordered", lambda: select(Book.id).order_by(Book.id).limit(2).offset(2), 2
    ),
    SelectPattern("distinct", lambda: select(Book.pages).distinct(), 3),
    SelectPattern(
        "union_all",
        lambda: union_all(select(Author.name), select(literal("tail"))),
        4,
    ),
    SelectPattern("count_star", lambda: select(func.count()).select_from(Book), 1),
)


@dataclass(frozen=True)
class PatternRun:
    name: str
    sql: str
    rows: int


async def run_select_catalog(session: AsyncSession) -> list[PatternRun]:
    """Execute every pattern and record its compiled SQLite text and row count."""
    runs: list[PatternRun] = []
    dialect = dialect_for("sqlite+aiosqlite")
    for spec in SELECT_PATTERNS:
        stmt = spec.build()
        rows = (await session.execute(stmt)).all()
        runs.append(
            PatternRun(spec.name, " ".join(str(stmt.compile(dialect=dialect)).split()), len(rows))
        )
    return runs


async def dml_returning_roundtrip(session: AsyncSession) -> dict[str, list[int]]:
    """Run INSERT, UPDATE, and DELETE ... RETURNING, then roll everything back."""
    out: dict[str, list[int]] = {}
    ins = insert(Book).values(id=900, author_id=1, title="new", pages=1).returning(Book.id)
    out["insert"] = [r[0] for r in await session.execute(ins)]
    upd = update(Book).where(Book.pages < 150).values(pages=Book.pages + 1).returning(Book.id)
    out["update"] = sorted(r[0] for r in await session.execute(upd))
    dele = delete(Book).where(Book.author_id == 3).returning(Book.id)
    out["delete"] = sorted(r[0] for r in await session.execute(dele))
    await session.rollback()
    out["after_rollback"] = [
        r[0] for r in await session.execute(select(func.count()).select_from(Book))
    ]
    return out


# --------------------------------------------------------------------------------------
# Relationship loaders: statements issued and rows touched
# --------------------------------------------------------------------------------------


@dataclass(frozen=True)
class LoaderCost:
    strategy: str
    selects: int
    books_seen: int | str


async def _measure(
    engine: AsyncEngine,
    recorder: StatementRecorder,
    strategy: str,
    option: ORMOption | None,
    unique: bool,
) -> LoaderCost:
    factory = async_sessionmaker(engine, expire_on_commit=False)
    stmt: Select[Any] = select(Author).order_by(Author.id)
    if option is not None:
        stmt = stmt.options(option)
    recorder.clear()
    async with factory() as session:
        result = await session.scalars(stmt)
        authors = result.unique().all() if unique else result.all()
        try:
            seen: int | str = sum(len(a.books) for a in authors)
        except sa_exc.SQLAlchemyError as exc:
            seen = type(exc).__name__
    return LoaderCost(strategy, recorder.count(), seen)


async def loader_costs(engine: AsyncEngine) -> dict[str, LoaderCost]:
    """Measure SELECT counts for one query over 3 authors with 3 books each."""
    recorder = StatementRecorder()
    recorder.attach(engine)
    costs: dict[str, LoaderCost] = {}
    cases: list[tuple[str, ORMOption | None, bool]] = [
        ("lazy_default", None, False),
        ("selectin", selectinload(Author.books), False),
        ("joined", joinedload(Author.books), True),
        ("subquery", subqueryload(Author.books), False),
        ("immediate", immediateload(Author.books), False),
        ("raise", raiseload(Author.books), False),
    ]
    for name, option, unique in cases:
        costs[name] = await _measure(engine, recorder, name, option, unique)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    recorder.clear()
    async with factory() as session:
        authors = (await session.scalars(select(Author).order_by(Author.id))).all()
        total = 0
        for author in authors:
            total += len(await author.awaitable_attrs.books)
    costs["awaitable_attrs"] = LoaderCost("awaitable_attrs", recorder.count(), total)
    return costs


async def joined_without_unique_error(engine: AsyncEngine) -> str:
    """Return the exception text for ``joinedload`` on a collection without ``.unique()``."""
    factory = async_sessionmaker(engine, expire_on_commit=False)
    async with factory() as session:
        result = await session.scalars(select(Author).options(joinedload(Author.books)))
        try:
            result.all()
        except sa_exc.InvalidRequestError as exc:
            return str(exc).split(" (Background")[0]
    return "no error"


async def selectin_chunk_statements(engine: AsyncEngine, chunksize: int) -> int:
    """Count SELECTs when ``selectinload(..., chunksize=)`` loads 3 authors (SQLAlchemy 2.1)."""
    recorder = StatementRecorder()
    recorder.attach(engine)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    async with factory() as session:
        stmt = select(Author).options(selectinload(Author.books, chunksize=chunksize))
        await session.scalars(stmt)
    return recorder.count()


# --------------------------------------------------------------------------------------
# Lock modes
# --------------------------------------------------------------------------------------

LOCK_VARIANTS: dict[str, dict[str, Any]] = {
    "update": {},
    "read": {"read": True},
    "nowait": {"nowait": True},
    "skip_locked": {"skip_locked": True},
    "key_share": {"key_share": True},
    "read_key_share": {"read": True, "key_share": True},
    "of": {"of": Author},
}


def dialect_for(name: str) -> Dialect:
    """Instantiate the dialect for a URL scheme without importing or connecting a DBAPI."""
    return make_url(f"{name}://").get_dialect()()


DIALECTS: dict[str, Dialect] = {
    name: dialect_for(name)
    for name in ("postgresql+asyncpg", "mysql", "oracle", "mssql", "sqlite+aiosqlite")
}


def lock_clause_matrix() -> dict[str, dict[str, str]]:
    """Return the lock suffix each dialect appends to the statement, per variant."""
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


# PostgreSQL 19 docs, "Explicit Locking", Table 13.3: True when the requested mode (row) must
# wait for the lock mode currently held (column).
PG_ROW_LOCK_MODES: tuple[str, ...] = (
    "FOR KEY SHARE",
    "FOR SHARE",
    "FOR NO KEY UPDATE",
    "FOR UPDATE",
)
_PG_CONFLICT_ROWS: dict[str, tuple[bool, bool, bool, bool]] = {
    "FOR KEY SHARE": (False, False, False, True),
    "FOR SHARE": (False, False, True, True),
    "FOR NO KEY UPDATE": (False, True, True, True),
    "FOR UPDATE": (True, True, True, True),
}


def pg_row_locks_conflict(requested: str, held: str) -> bool:
    return _PG_CONFLICT_ROWS[requested][PG_ROW_LOCK_MODES.index(held)]


async def sqlite_drops_for_update(engine: AsyncEngine) -> tuple[list[str], list[str]]:
    """Run ``with_for_update()`` on SQLite and return (statements seen, rows)."""
    recorder = StatementRecorder()
    recorder.attach(engine)
    factory = async_sessionmaker(engine)
    async with factory() as session:
        rows = (await session.scalars(select(Author.name).with_for_update().limit(1))).all()
    return recorder.statements, list(rows)


# --------------------------------------------------------------------------------------
# Isolation levels
# --------------------------------------------------------------------------------------


def isolation_levels_by_driver() -> dict[str, tuple[str, ...]]:
    """Values each dialect accepts for ``isolation_level`` (no connection needed)."""
    drivers = {
        name: dialect_for(name)
        for name in (
            "postgresql+asyncpg",
            "postgresql+psycopg",
            "mysql",
            "mssql",
            "sqlite+aiosqlite",
        )
    }
    # The values do not depend on a live connection for any dialect listed here.
    return {
        name: tuple(sorted(d.get_isolation_level_values(None)))  # type: ignore[arg-type]
        for name, d in drivers.items()
    }


@dataclass(frozen=True)
class IsolationObservation:
    default: str
    engine_option: str
    session_option: str
    invalid_message: str
    invalid_level_leaks_checkout: bool
    late_message: str
    autocommit_visible_to_peer: bool
    default_visible_to_peer: bool


async def _peer_count(engine: AsyncEngine) -> int:
    async with engine.connect() as peer:
        return int((await peer.execute(select(func.count()).select_from(Book))).scalar_one())


async def _insert_then_peek(engine: AsyncEngine, book_id: int) -> int:
    async with engine.connect() as writer:
        await writer.execute(insert(Book).values(id=book_id, author_id=1, title="peek", pages=1))
        return await _peer_count(engine)


async def isolation_observations(path: Path) -> IsolationObservation:
    async with seeded_engine(path) as engine:
        async with engine.connect() as conn:
            default = await conn.get_isolation_level()
        ru = engine.execution_options(isolation_level="READ UNCOMMITTED")
        async with ru.connect() as conn:
            engine_option = await conn.get_isolation_level()
        factory = async_sessionmaker(
            engine, execution_options={"isolation_level": "READ UNCOMMITTED"}
        )
        async with factory() as session:
            session_option = await (await session.connection()).get_isolation_level()
        invalid = ""
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            try:
                async with engine.execution_options(isolation_level="REPEATABLE READ").connect():
                    pass
            except sa_exc.ArgumentError as exc:
                invalid = str(exc)
            gc.collect()
        leaked = any("non-checked-in connection" in str(w.message) for w in caught)
        late = ""
        async with engine.connect() as conn:
            await conn.execute(text("SELECT 1"))
            try:
                await conn.execution_options(isolation_level="SERIALIZABLE")
            except sa_exc.InvalidRequestError as exc:
                late = str(exc)
        default_visible = await _insert_then_peek(engine, 901) > 9
        auto = engine.execution_options(isolation_level="AUTOCOMMIT")
        autocommit_visible = await _insert_then_peek(auto, 902) > 9
    return IsolationObservation(
        default,
        engine_option,
        session_option,
        invalid,
        leaked,
        late,
        autocommit_visible,
        default_visible,
    )


# --------------------------------------------------------------------------------------
# Pool sizing formulas
# --------------------------------------------------------------------------------------


def process_ceiling(pool_size: int, max_overflow: int) -> int:
    """Most connections one ``QueuePool`` will hold open at once (sleeping + overflow)."""
    if pool_size < 0:
        raise ValueError("pool_size must be >= 0")
    if pool_size == 0 or max_overflow < 0:
        raise ValueError("pool_size=0 or max_overflow=-1 means the ceiling is unbounded")
    return pool_size + max_overflow


def fleet_ceiling(pods: int, workers_per_pod: int, pool_size: int, max_overflow: int) -> int:
    """Worst-case server connections: every worker of every pod at its pool ceiling."""
    return pods * workers_per_pod * process_ceiling(pool_size, max_overflow)


@dataclass(frozen=True)
class FleetCheck:
    ceiling: int
    available: int
    fits: bool
    max_pods: int


def check_fleet(
    max_connections: int,
    pods: int,
    workers_per_pod: int,
    pool_size: int,
    max_overflow: int,
    *,
    superuser_reserved: int = 3,
    reserved: int = 0,
    other_clients: int = 0,
    surge_pods: int = 0,
) -> FleetCheck:
    """Compare a fleet's ceiling, including rollout surge pods, with PostgreSQL's budget."""
    available = max_connections - superuser_reserved - reserved - other_clients
    per_pod = workers_per_pod * process_ceiling(pool_size, max_overflow)
    ceiling = (pods + surge_pods) * per_pod
    return FleetCheck(ceiling, available, ceiling <= available, max(available // per_pod, 0))


def littles_law_pool_size(rate_per_s: float, mean_hold_s: float, headroom: float = 1.0) -> int:
    """Connections in use on average is ``rate * hold`` (L = lambda W); scale by headroom."""
    if rate_per_s < 0 or mean_hold_s < 0 or headroom < 1.0:
        raise ValueError("rate and hold must be >= 0 and headroom >= 1")
    return max(1, math.ceil(rate_per_s * mean_hold_s * headroom))


def hikari_pool_size(core_count: int, effective_spindle_count: int) -> int:
    """HikariCP wiki starting point: ``core_count * 2 + effective_spindle_count``."""
    return core_count * 2 + effective_spindle_count


def deadlock_free_pool_size(max_tasks: int, max_connections_per_task: int) -> int:
    """HikariCP wiki: ``T * (C - 1) + 1`` connections make pool-locking impossible."""
    return max_tasks * (max_connections_per_task - 1) + 1


def pgbouncer_server_ceiling(
    user_database_pairs: int, default_pool_size: int = 20, reserve_pool_size: int = 0
) -> int:
    """Server connections PgBouncer may open: one pool per user/database pair."""
    return user_database_pairs * (default_pool_size + reserve_pool_size)


# --------------------------------------------------------------------------------------
# Pool behavior on a real engine
# --------------------------------------------------------------------------------------


@dataclass(frozen=True)
class PoolExhaustion:
    opened: int
    status_full: str
    error: str
    waited_s: float
    status_after: str


async def exhaust_queue_pool(
    path: Path, pool_size: int, max_overflow: int, pool_timeout: float
) -> PoolExhaustion:
    """Check out ``pool_size + max_overflow`` connections, then ask for one more."""
    engine = create_async_engine(
        file_url(path), pool_size=pool_size, max_overflow=max_overflow, pool_timeout=pool_timeout
    )
    held: list[AsyncConnection] = []
    try:
        for _ in range(pool_size + max_overflow):
            held.append(await engine.connect())
        status_full = engine.pool.status()
        started = time.monotonic()
        error = ""
        try:
            await engine.connect()
        except sa_exc.TimeoutError as exc:
            error = str(exc).split(" (Background")[0]
        waited = time.monotonic() - started
        for conn in held:
            await conn.close()
        status_after = engine.pool.status()
    finally:
        await engine.dispose()
    return PoolExhaustion(len(held), status_full, error, waited, status_after)


def default_pool_classes() -> dict[str, str]:
    """Pool class chosen for each async URL when ``poolclass`` is not given."""
    out: dict[str, str] = {}
    for url in (
        "postgresql+asyncpg://u:p@h/db",
        "postgresql+psycopg://u:p@h/db",
        "sqlite+aiosqlite:///:memory:",
        "sqlite+aiosqlite:///file.db",
    ):
        engine = create_async_engine(url)
        out[url] = type(engine.pool).__name__
    return out


async def _checkout_ids(engine: AsyncEngine) -> tuple[int, int, int]:
    first = await engine.connect()
    second = await engine.connect()
    ids: list[int] = []
    for conn in (first, second):
        raw = await conn.get_raw_connection()
        ids.append(id(raw.dbapi_connection))
    await first.close()
    await second.close()
    third = await engine.connect()
    raw = await third.get_raw_connection()
    third_id = id(raw.dbapi_connection)
    await third.close()
    return ids[0], ids[1], third_id


async def lifo_next_checkout(path: Path, use_lifo: bool) -> str:
    """Return ``"first"`` or ``"second"``: which returned connection the next checkout reuses."""
    engine = create_async_engine(
        file_url(path), pool_size=2, max_overflow=0, pool_use_lifo=use_lifo
    )
    try:
        first, second, third = await _checkout_ids(engine)
    finally:
        await engine.dispose()
    return "first" if third == first else "second" if third == second else "other"


async def connects_for_three_sequential_uses(path: Path, **engine_kwargs: Any) -> int:
    """Count DBAPI connects over three sequential checkouts."""
    engine = create_async_engine(file_url(path), **engine_kwargs)
    connects: list[int] = []
    event.listen(engine.sync_engine, "connect", lambda *_: connects.append(1))
    try:
        for _ in range(3):
            async with engine.connect() as conn:
                await conn.execute(text("SELECT 1"))
    finally:
        await engine.dispose()
    return len(connects)


async def connects_across_recycle_window(path: Path, recycle: float, pause: float) -> int:
    engine = create_async_engine(file_url(path), pool_recycle=recycle)
    connects: list[int] = []
    event.listen(engine.sync_engine, "connect", lambda *_: connects.append(1))
    try:
        async with engine.connect() as conn:
            await conn.execute(text("SELECT 1"))
        await asyncio.sleep(pause)
        async with engine.connect() as conn:
            await conn.execute(text("SELECT 1"))
    finally:
        await engine.dispose()
    return len(connects)


async def stale_connection_outcome(path: Path, pre_ping: bool) -> str:
    """Kill the pooled driver connection, then check out again; return ``ok`` or the error."""
    engine = create_async_engine(file_url(path), pool_pre_ping=pre_ping, pool_size=1)
    try:
        async with engine.connect() as conn:
            await conn.execute(text("SELECT 1"))
            raw = await conn.get_raw_connection()
            driver = raw.driver_connection
        if driver is None:
            raise RuntimeError("pooled connection has no driver connection")
        await driver.close()
        try:
            async with engine.connect() as conn:
                await conn.execute(text("SELECT 1"))
        except sa_exc.DBAPIError as exc:
            return type(exc).__name__
        return "ok"
    finally:
        await engine.dispose()


# --------------------------------------------------------------------------------------
# Alembic
# --------------------------------------------------------------------------------------


def autogenerate_ops(**context_opts: Any) -> list[str]:
    """Diff a hand-built SQLite schema against metadata; return the operation kinds, sorted."""
    engine = create_engine("sqlite://")
    with engine.begin() as conn:
        conn.execute(
            text(
                "CREATE TABLE author (id INTEGER PRIMARY KEY, name VARCHAR(10), "
                "age VARCHAR(5) DEFAULT 'x')"
            )
        )
        conn.execute(text("CREATE TABLE legacy (id INTEGER PRIMARY KEY)"))
    metadata = MetaData()
    Table(
        "author",
        metadata,
        Column("id", Integer, primary_key=True),
        Column("name", String(50)),
        Column("age", Integer),
    )
    Table("book", metadata, Column("id", Integer, primary_key=True))
    with engine.connect() as conn:
        ctx = MigrationContext.configure(conn, opts=context_opts)
        kinds: list[str] = []
        diffs: list[Any] = compare_metadata(ctx, metadata)
        for diff in diffs:
            items: list[Any] = list(diff) if isinstance(diff, list) else [diff]  # pyright: ignore[reportUnknownArgumentType]
            for item in items:
                kind = str(item[0])
                target = item[3] if kind.startswith("modify") else None
                kinds.append(f"{kind}:{target}" if target else kind)
    engine.dispose()
    return sorted(kinds)


def autogenerate_upgrade_code() -> str:
    engine = create_engine("sqlite://")
    with engine.begin() as conn:
        conn.execute(text("CREATE TABLE legacy (id INTEGER PRIMARY KEY)"))
    metadata = MetaData()
    Table("book", metadata, Column("id", Integer, primary_key=True))
    with engine.connect() as conn:
        ctx = MigrationContext.configure(conn)
        script = produce_migrations(ctx, metadata)
        if script.upgrade_ops is None:
            raise RuntimeError("autogenerate produced no upgrade ops")
        code = render_python_code(script.upgrade_ops)
    engine.dispose()
    return code


@dataclass(frozen=True)
class MigrationRun:
    template_files: list[str]
    version_after_upgrade: list[str]
    tables_after_upgrade: list[str]
    version_after_downgrade: list[str]
    version_column_ddl: str
    heads_after_branch: list[str]
    multi_head_error: str


def _quiet(call: Callable[[], object]) -> None:
    with contextlib.redirect_stdout(io.StringIO()):
        call()


def run_async_template_migration(workdir: Path) -> MigrationRun:
    """Init the ``async`` template, run one revision up and down, then create two heads."""
    import sqlite3

    cfg = Config(str(workdir / "alembic.ini"))
    script_dir = workdir / "migrations"
    cfg.set_main_option("script_location", str(script_dir))
    db = workdir / "mig.db"
    cfg.set_main_option("sqlalchemy.url", file_url(db))
    _quiet(lambda: command.init(cfg, str(script_dir), template="async"))
    env = script_dir / "env.py"
    # fileConfig() would disable every existing logger in the pytest process.
    env.write_text(env.read_text().replace("fileConfig(config.config_file_name)", "pass"))
    created: list[object] = []
    _quiet(lambda: created.append(command.revision(cfg, message="create t", rev_id="0001")))
    rev = created[0]
    if rev is None or isinstance(rev, list):
        raise RuntimeError("command.revision returned no single script")
    path = Path(rev.path)  # type: ignore[attr-defined]
    body = path.read_text()
    body = body.replace(
        '    """Upgrade schema."""\n    pass',
        "    op.create_table('t', sa.Column('id', sa.Integer(), primary_key=True))",
    ).replace('    """Downgrade schema."""\n    pass', "    op.drop_table('t')")
    path.write_text(body)
    command.upgrade(cfg, "head")
    conn = sqlite3.connect(db)
    try:
        version_up = [r[0] for r in conn.execute("SELECT version_num FROM alembic_version")]
        tables = sorted(
            r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type = 'table'")
        )
        ddl = str(
            conn.execute("SELECT sql FROM sqlite_master WHERE name = 'alembic_version'").fetchone()[
                0
            ]
        )
        command.downgrade(cfg, "base")
        version_down = [r[0] for r in conn.execute("SELECT version_num FROM alembic_version")]
    finally:
        conn.close()
    _quiet(lambda: command.revision(cfg, message="branch a", rev_id="0002", head="0001"))
    _quiet(
        lambda: command.revision(cfg, message="branch b", rev_id="0003", head="0001", splice=True)
    )
    heads = sorted(ScriptDirectory.from_config(cfg).get_heads())
    error = ""
    try:
        command.upgrade(cfg, "head")
    except Exception as exc:
        error = f"{type(exc).__name__}: {str(exc)[:60]}"
    names = sorted(p.name for p in script_dir.iterdir() if p.name != "__pycache__")
    return MigrationRun(names, version_up, tables, version_down, ddl, heads, error)


def sync_awaitable(call: Awaitable[Any]) -> Any:
    """Run one coroutine to completion from sync test code."""
    return asyncio.run(_wrap(call))


async def _wrap(call: Awaitable[Any]) -> Any:
    return await call
