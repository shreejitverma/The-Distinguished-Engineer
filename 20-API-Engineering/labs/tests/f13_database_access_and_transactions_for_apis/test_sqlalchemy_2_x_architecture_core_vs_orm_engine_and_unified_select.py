"""Lab for SQLAlchemy-2-x-Architecture-Core-vs-ORM-Engine-and-Unified-Select."""

from __future__ import annotations

from typing import TYPE_CHECKING, Any

import pytest
import sqlalchemy
from sqlalchemy import (
    Double,
    Float,
    Integer,
    create_engine,
    event,
    func,
    insert,
    inspect,
    select,
    text,
)
from sqlalchemy.dialects import sqlite
from sqlalchemy.engine.interfaces import CacheStats
from sqlalchemy.exc import InvalidRequestError, SAWarning
from sqlalchemy.orm import ColumnProperty, Mapper, Session
from sqlalchemy.pool import StaticPool
from sqlalchemy.sql.expression import ColumnClause

from api_labs.f13_database_access_and_transactions_for_apis.sqlalchemy_architecture import (
    Account,
    BrokenBase,
    Child,
    ExecutionRecorder,
    Ledger,
    Orphan,
    Parent,
    account_table,
    cache_key_and_values,
    compiled_sql,
    core_account,
    core_metadata,
    engine_cache_capacity,
    engine_cache_size,
    make_engine,
    measure_overhead,
    plugin_of,
    profile_cache,
    seed_rows,
    stack_summary,
)

if TYPE_CHECKING:
    from collections.abc import Iterator
    from pathlib import Path

    from sqlalchemy import Engine

HIT = CacheStats.CACHE_HIT
MISS = CacheStats.CACHE_MISS
DISABLED = CacheStats.CACHING_DISABLED
NO_KEY = CacheStats.NO_CACHE_KEY


class UncacheableColumn(ColumnClause[Any]):
    """A user-defined construct that never says whether it may reuse its parent's cache key."""


class CacheableColumn(ColumnClause[Any]):
    inherit_cache = True


@pytest.fixture
def lab() -> Iterator[tuple[Engine, ExecutionRecorder]]:
    engine, recorder = make_engine()
    seed_rows(engine, 3)
    recorder.clear()
    yield engine, recorder
    engine.dispose()


@pytest.mark.unit
def test_create_engine_connects_lazily_and_picks_dialect_and_pool_from_url(tmp_path: Path) -> None:
    engine = create_engine("sqlite://", poolclass=StaticPool)
    connects: list[int] = []

    def on_connect(dbapi_connection: Any, record: Any) -> None:
        connects.append(1)

    event.listen(engine, "connect", on_connect)
    assert connects == []  # create_engine opened nothing
    assert stack_summary(engine) == {
        "engine": "Engine",
        "dialect": "SQLiteDialect_pysqlite",
        "driver": "pysqlite",
        "pool": "StaticPool",
    }
    with engine.connect():
        pass
    assert connects == [1]  # the first connect() opened the DBAPI connection
    engine.dispose()

    memory = create_engine("sqlite://")
    file_db = create_engine(f"sqlite:///{tmp_path / 'pool.db'}")
    assert stack_summary(memory)["pool"] == "SingletonThreadPool"
    assert stack_summary(file_db)["pool"] == "QueuePool"
    memory.dispose()
    file_db.dispose()


@pytest.mark.unit
def test_connection_autobegins_and_uncommitted_work_is_rolled_back_on_close(tmp_path: Path) -> None:
    engine = create_engine(f"sqlite:///{tmp_path / 'tx.db'}")
    core_metadata.create_all(engine)
    row = {"id": 1, "name": "a", "balance": 1.0}
    count = select(func.count()).select_from(core_account)

    with engine.connect() as conn:
        assert not conn.in_transaction()
        conn.execute(insert(core_account).values(**row))
        assert conn.in_transaction()  # autobegin happened on first execute
    with engine.connect() as conn:
        assert conn.execute(count).scalar_one() == 0  # closing without commit rolled back
        conn.execute(insert(core_account).values(**row))
        conn.commit()
    with engine.connect() as conn:
        assert conn.execute(count).scalar_one() == 1
    engine.dispose()


@pytest.mark.unit
def test_engine_begin_commits_on_clean_exit_and_rolls_back_on_exception(tmp_path: Path) -> None:
    engine = create_engine(f"sqlite:///{tmp_path / 'begin.db'}")
    core_metadata.create_all(engine)
    count = select(func.count()).select_from(core_account)

    with engine.begin() as conn:
        conn.execute(insert(core_account).values(id=1, name="a", balance=1.0))

    def failing_transaction() -> None:
        with engine.begin() as conn:
            conn.execute(insert(core_account).values(id=2, name="b", balance=2.0))
            raise RuntimeError("boom")

    with pytest.raises(RuntimeError, match="boom"):
        failing_transaction()
    with engine.connect() as conn:
        assert conn.execute(count).scalar_one() == 1
    engine.dispose()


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


@pytest.mark.unit
def test_cache_key_ignores_literal_values_but_not_statement_shape(
    lab: tuple[Engine, ExecutionRecorder],
) -> None:
    key_1, values_1 = cache_key_and_values(select(Account).where(Account.id == 1))
    key_2, values_2 = cache_key_and_values(select(Account).where(Account.id == 2))
    key_gt, _ = cache_key_and_values(select(Account).where(Account.id > 1))
    key_core, _ = cache_key_and_values(select(core_account).where(core_account.c.id == 1))
    assert key_1 == key_2
    assert (values_1, values_2) == ([1], [2])
    assert key_gt != key_1  # a different operator changes the SQL, so the key
    assert key_core != key_1  # a different table too
    engine, _ = lab
    assert compiled_sql(select(Account).where(Account.id == 5), engine) == (
        "SELECT account.id, account.name, account.nickname, account.balance "
        "FROM account WHERE account.id = ?",
        {"id_1": 5},
    )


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


@pytest.mark.unit
def test_orm_enabled_select_gets_the_orm_compile_state_and_core_select_does_not(
    lab: tuple[Engine, ExecutionRecorder],
) -> None:
    engine, recorder = lab
    with engine.connect() as conn:
        conn.execute(select(Account)).all()
        conn.execute(select(core_account)).all()
    orm_state, core_state = (e.compile_state for e in recorder.entries)
    assert orm_state is not None
    assert orm_state.endswith("ORMSelectCompileState")  # `_ORMSelectCompileState` in 2.1.8
    assert core_state == "SelectState"


@pytest.mark.unit
def test_core_connection_and_session_share_one_cache_entry_for_an_orm_select(
    lab: tuple[Engine, ExecutionRecorder],
) -> None:
    engine, recorder = lab
    with engine.connect() as conn:
        conn.execute(select(Account).where(Account.id == 1)).all()
    with Session(engine) as session:
        session.execute(select(Account).where(Account.id == 2)).all()
    assert recorder.cache_stats() == [MISS, HIT]
    assert recorder.distinct_compiled() == 1


@pytest.mark.unit
def test_core_connection_returns_columns_and_session_returns_entities_for_one_statement(
    lab: tuple[Engine, ExecutionRecorder],
) -> None:
    engine, _ = lab
    with engine.connect() as conn:
        core_result = conn.execute(select(Account).order_by(Account.id))
        assert type(core_result).__name__ == "CursorResult"
        assert list(core_result.keys()) == ["id", "name", "nickname", "balance"]
        assert core_result.first() == (1, "user1", None, 1.0)
    with Session(engine) as session:
        orm_result = session.execute(select(Account).order_by(Account.id))
        assert type(orm_result).__name__ == "ChunkedIteratorResult"
        assert list(orm_result.keys()) == ["Account"]
        first = orm_result.first()
        assert first is not None
        assert isinstance(first[0], Account)
        assert first[0].name == "user1"
        entities = session.scalars(select(Account).order_by(Account.id)).all()
        assert [type(e).__name__ for e in entities] == ["Account"] * 3


@pytest.mark.unit
def test_column_selects_return_identical_rows_through_connection_and_session(
    lab: tuple[Engine, ExecutionRecorder],
) -> None:
    engine, _ = lab
    stmt = select(Account.id, Account.name).order_by(Account.id)
    with engine.connect() as conn:
        core_rows = conn.execute(stmt).all()
    with Session(engine) as session:
        orm_rows = session.execute(stmt).all()
    assert core_rows == orm_rows == [(1, "user1"), (2, "user2"), (3, "user3")]
    row = orm_rows[0]
    by_key = row._mapping["name"]  # pyright: ignore[reportPrivateUsage]
    assert (row.name, row[1], by_key) == ("user1", "user1", "user1")
    with Session(engine) as session:
        table_rows = session.execute(select(Account.__table__).order_by("id")).all()
    assert table_rows[0] == (1, "user1", None, 1.0)  # a Table is never turned into an entity


@pytest.mark.unit
def test_session_connection_is_the_same_transaction_for_core_and_orm_statements(
    tmp_path: Path,
) -> None:
    engine = create_engine(f"sqlite:///{tmp_path / 'shared.db'}")
    Account.metadata.create_all(engine)
    with Session(engine) as session:
        session.connection().execute(insert(account_table).values(id=5, name="core", balance=1.0))
        assert session.scalars(select(Account.name)).all() == ["core"]  # ORM sees the Core write
        session.rollback()
        assert session.scalars(select(Account.name)).all() == []  # one rollback undid both
    engine.dispose()


@pytest.mark.unit
def test_select_construction_is_pure_and_each_generative_call_returns_a_new_statement(
    lab: tuple[Engine, ExecutionRecorder],
) -> None:
    engine, recorder = lab
    base = select(Account)
    filtered = base.where(Account.id == 1)
    assert base is not filtered
    assert compiled_sql(base, engine)[0].endswith("FROM account")
    assert compiled_sql(filtered, engine)[0].endswith("WHERE account.id = ?")
    assert recorder.entries == []  # building and compiling a statement touches no cursor


@pytest.mark.unit
def test_disabling_the_compiled_cache_recompiles_every_execution(
    lab: tuple[Engine, ExecutionRecorder],
) -> None:
    engine, recorder = lab
    with engine.connect().execution_options(compiled_cache=None) as conn:
        for value in (1, 2, 3):
            conn.execute(select(core_account).where(core_account.c.id == value)).all()
    assert recorder.cache_stats() == [DISABLED] * 3
    assert recorder.distinct_compiled() == 3
    assert engine_cache_size(engine) == 0


@pytest.mark.unit
def test_lru_cache_prunes_to_capacity_and_evicts_least_recently_used() -> None:
    engine, recorder = make_engine(query_cache_size=2)
    cols = core_account.c
    shapes = [select(cols.id), select(cols.name), select(cols.nickname), select(cols.balance)]
    assert engine_cache_capacity(engine) == 2
    with engine.connect() as conn:
        for stmt in shapes:
            conn.execute(stmt).all()
        assert engine_cache_size(engine) == 2  # the 4th insert crossed 1.5 x 2 and pruned
        recorder.clear()
        for stmt in (shapes[0], shapes[3], shapes[2]):
            conn.execute(stmt).all()
    assert recorder.cache_stats() == [MISS, HIT, HIT]  # oldest evicted, newest two kept
    engine.dispose()


@pytest.mark.unit
def test_query_cache_size_zero_turns_caching_off_and_clear_compiled_cache_forces_a_miss() -> None:
    off, off_recorder = make_engine(query_cache_size=0)
    assert engine_cache_capacity(off) is None
    with off.connect() as conn:
        conn.execute(select(core_account)).all()
        conn.execute(select(core_account)).all()
    assert off_recorder.cache_stats() == [DISABLED, DISABLED]
    off.dispose()

    engine, recorder = make_engine()
    with engine.connect() as conn:
        conn.execute(select(core_account)).all()
        engine.clear_compiled_cache()
        assert engine_cache_size(engine) == 0
        conn.execute(select(core_account)).all()
    assert recorder.cache_stats() == [MISS, MISS]
    engine.dispose()


@pytest.mark.unit
def test_unit_of_work_statements_use_a_per_mapper_cache_not_the_engine_cache(
    lab: tuple[Engine, ExecutionRecorder],
) -> None:
    engine, recorder = lab
    with Session(engine) as session:
        session.add_all(
            [Account(id=10, name="x", balance=1.0), Account(id=11, name="y", balance=2.0)]
        )
        session.commit()
        assert [e.statement.split()[0] for e in recorder.entries][-1] == "INSERT"
        assert engine_cache_size(engine) == 0  # the INSERT is cached on the mapper, not the engine
        session.get(Account, 10)
        assert engine_cache_size(engine) == 1  # the refresh SELECT went through the engine cache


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


@pytest.mark.unit
def test_interpolated_text_makes_one_cache_entry_per_value_while_bound_parameters_share_one(
    lab: tuple[Engine, ExecutionRecorder],
) -> None:
    engine, recorder = lab
    with engine.connect() as conn:
        for value in range(5):
            conn.execute(text(f"SELECT {value}")).all()
        assert recorder.cache_stats() == [MISS] * 5
        assert engine_cache_size(engine) == 5
        engine.clear_compiled_cache()
        recorder.clear()
        for value in range(5):
            conn.execute(text("SELECT :v"), {"v": value}).all()
        assert recorder.cache_stats() == [MISS, HIT, HIT, HIT, HIT]
        assert engine_cache_size(engine) == 1


@pytest.mark.unit
def test_in_list_length_does_not_change_the_cache_key(
    lab: tuple[Engine, ExecutionRecorder],
) -> None:
    engine, recorder = lab
    with engine.connect() as conn:
        for ids in ([1], [1, 2], [1, 2, 3]):
            conn.execute(select(core_account).where(core_account.c.id.in_(ids))).all()
    assert recorder.cache_stats() == [MISS, HIT, HIT]
    assert engine_cache_size(engine) == 1


@pytest.mark.unit
def test_each_engine_owns_its_compiled_cache() -> None:
    first, first_recorder = make_engine()
    second, second_recorder = make_engine()
    stmt = select(core_account)
    for engine in (first, second, first):
        with engine.connect() as conn:
            conn.execute(stmt).all()
    assert first_recorder.cache_stats() == [MISS, HIT]
    assert second_recorder.cache_stats() == [MISS]  # first's cached entry did not help second
    first.dispose()
    second.dispose()


@pytest.mark.unit
def test_execute_events_fire_in_statement_then_cursor_order(
    lab: tuple[Engine, ExecutionRecorder],
) -> None:
    engine, _ = lab
    seen: list[str] = []
    for name in (
        "before_execute",
        "before_cursor_execute",
        "after_cursor_execute",
        "after_execute",
    ):

        def listener(*args: Any, _name: str = name, **kwargs: Any) -> None:
            seen.append(_name)

        event.listen(engine, name, listener)
    with engine.connect() as conn:
        conn.execute(select(core_account)).all()
    assert seen == [
        "before_execute",
        "before_cursor_execute",
        "after_cursor_execute",
        "after_execute",
    ]


@pytest.mark.unit
def test_declarative_annotations_resolve_column_types_and_nullability() -> None:
    cols = Account.__table__.c
    dialect = sqlite.dialect()
    assert [(c.name, c.nullable, c.primary_key) for c in cols] == [
        ("id", False, True),
        ("name", False, False),
        ("nickname", True, False),
        ("balance", False, False),
    ]
    assert isinstance(cols.id.type, Integer)
    assert cols.name.type.compile(dialect=dialect) == "VARCHAR(30)"  # explicit String(30) wins
    assert cols.nickname.type.compile(dialect=dialect) == "VARCHAR"  # `str | None` -> nullable
    major_minor = tuple(map(int, sqlalchemy.__version__.split(".")[:2]))
    expected = Double if major_minor >= (2, 1) else Float
    assert type(cols.balance.type) is expected  # `float` maps to Double from 2.1, Float in 2.0


@pytest.mark.unit
def test_type_annotation_map_on_the_base_overrides_the_default_mapping() -> None:
    dialect = sqlite.dialect()
    cols = Ledger.__table__.c
    assert cols.label.type.compile(dialect=dialect) == "VARCHAR(40)"
    assert cols.amount.type.compile(dialect=dialect) == "NUMERIC(12, 2)"
    assert Account.__table__.c.nickname.type.compile(dialect=dialect) == "VARCHAR"


@pytest.mark.unit
def test_mapped_attribute_is_a_descriptor_on_the_class_and_a_value_on_the_instance() -> None:
    mapper = inspect(Account)
    assert isinstance(mapper, Mapper)
    assert Account.__mapper__ is mapper
    assert mapper.local_table is Account.__table__
    assert type(Account.name).__name__ == "InstrumentedAttribute"
    assert isinstance(Account.name.property, ColumnProperty)
    assert plugin_of(select(Account.name)) == "orm"  # an ORM attribute marks the statement
    assert plugin_of(select(Account.__table__.c.name)) is None

    obj = Account(id=9, name="n", balance=1.5)
    assert (obj.name, obj.nickname) == ("n", None)
    state = inspect(obj)
    assert state.transient
    assert set(state.dict) - {"_sa_instance_state"} == {"id", "name", "balance"}  # no `nickname`


@pytest.mark.unit
def test_mapper_configuration_is_deferred_until_first_use_and_fails_late_for_bad_targets() -> None:
    assert inspect(Parent).configured is False
    assert inspect(Child).configured is False
    Parent()  # first instantiation triggers registry configuration
    assert inspect(Parent).configured is True
    assert inspect(Child).configured is True  # configured together: same registry

    assert inspect(Orphan).configured is False  # the class statement did not raise
    with pytest.raises(InvalidRequestError, match="DoesNotExist"):
        BrokenBase.registry.configure()
    assert inspect(Orphan).configured is False


@pytest.mark.unit
@pytest.mark.parametrize("kind", ["core", "orm"])
def test_cache_profile_is_one_miss_then_hits_and_disabling_compiles_every_call(kind: str) -> None:
    cached = profile_cache(kind, iterations=5, cached=True)
    uncached = profile_cache(kind, iterations=5, cached=False)
    assert (cached.executions, cached.hits, cached.misses, cached.distinct_compiled) == (5, 4, 1, 1)
    assert (uncached.executions, uncached.disabled, uncached.hits, uncached.distinct_compiled) == (
        5,
        5,
        0,
        5,
    )


@pytest.mark.unit
def test_measure_overhead_reports_every_scenario_with_positive_timings() -> None:
    result = measure_overhead(iterations=3, repeats=1)
    assert set(result) == {
        "build_core",
        "build_orm",
        "cache_key_core",
        "cache_key_orm",
        "compile_core",
        "compile_orm",
        "point_core_cached",
        "point_core_nocache",
        "point_orm_entity_cached",
        "point_orm_entity_nocache",
        "point_orm_columns_cached",
        "range100_core_cached",
        "range100_orm_entity_cached",
        "range100_orm_columns_cached",
    }
    assert all(ns > 0 for ns in result.values())
