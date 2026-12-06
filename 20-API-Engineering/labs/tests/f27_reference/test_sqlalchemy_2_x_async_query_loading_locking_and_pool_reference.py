"""Lab for the SQLAlchemy 2.x and Alembic reference sheet (SQLAlchemy 2.1.8, Alembic 1.20.1)."""

from __future__ import annotations

from typing import TYPE_CHECKING

import pytest
import sqlalchemy
from sqlalchemy import pool as sa_pool
from sqlalchemy.ext.asyncio import async_sessionmaker

from api_labs.f27_reference import sqlalchemy_reference as ref

if TYPE_CHECKING:
    from pathlib import Path


# ---- select() patterns and Result methods ------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_terminal_result_methods_differ_in_what_they_do_with_extra_rows(
    tmp_path: Path,
) -> None:
    async with (
        ref.seeded_engine(tmp_path / "r.db") as engine,
        async_sessionmaker(engine)() as session,
    ):
        outcomes = await ref.result_method_outcomes(session)
    assert outcomes == {
        "scalars().all() on 3 rows": "['a1', 'a2', 'a3']",
        "scalar() on 3 rows": "'a1'",
        "scalar_one() on 3 rows": "MultipleResultsFound",
        "scalar_one() on 0 rows": "NoResultFound",
        "scalar_one_or_none() on 0 rows": "None",
        "scalar_one_or_none() on 3 rows": "MultipleResultsFound",
        "scalar_one() on 1 row": "'a1'",
        "first() on 3 rows": "('a1',)",
        "one() on 3 rows": "MultipleResultsFound",
        "one_or_none() on 0 rows": "None",
        "mappings().first()": "{'name': 'a1'}",
        "scalars().unique().all() on 3 rows": "['a1', 'a2', 'a3']",
    }


@pytest.mark.unit
@pytest.mark.asyncio
async def test_every_catalog_pattern_executes_and_returns_the_documented_row_count(
    tmp_path: Path,
) -> None:
    async with (
        ref.seeded_engine(tmp_path / "c.db") as engine,
        async_sessionmaker(engine)() as session,
    ):
        runs = await ref.run_select_catalog(session)
    by_name = {run.name: run for run in runs}
    assert [run.name for run in runs] == [spec.name for spec in ref.SELECT_PATTERNS]
    for spec in ref.SELECT_PATTERNS:
        assert by_name[spec.name].rows == spec.expected_rows, spec.name
    assert "IN (__[POSTCOMPILE_id_1])" in by_name["where_in"].sql
    assert by_name["limit_offset_ordered"].sql.endswith("ORDER BY ref_book.id LIMIT ? OFFSET ?")
    assert "EXISTS (SELECT * FROM ref_book" in by_name["exists"].sql
    assert by_name["cte"].sql.startswith("WITH anon_1 AS (SELECT ref_book.author_id")
    assert "LEFT OUTER JOIN ref_book" in by_name["outerjoin_group_having"].sql
    assert "ref_book AS ref_book_1" in by_name["self_join_alias"].sql


@pytest.mark.unit
@pytest.mark.asyncio
async def test_dml_returning_reports_rows_and_rollback_restores_them(tmp_path: Path) -> None:
    async with (
        ref.seeded_engine(tmp_path / "d.db") as engine,
        async_sessionmaker(engine)() as session,
    ):
        out = await ref.dml_returning_roundtrip(session)
    assert out == {
        "insert": [900],
        "update": [10, 20, 30, 900],
        "delete": [30, 31, 32],
        "after_rollback": [9],
    }


# ---- relationship loaders ----------------------------------------------------------------


@pytest.mark.unit
@pytest.mark.asyncio
async def test_loader_strategies_cost_the_documented_number_of_selects(tmp_path: Path) -> None:
    async with ref.seeded_engine(tmp_path / "l.db") as engine:
        costs = await ref.loader_costs(engine)
    selects = {name: cost.selects for name, cost in costs.items()}
    assert selects == {
        "lazy_default": 1,
        "selectin": 2,
        "joined": 1,
        "subquery": 2,
        "immediate": 4,
        "raise": 1,
        "awaitable_attrs": 4,
    }
    for name in ("selectin", "joined", "subquery", "immediate", "awaitable_attrs"):
        assert costs[name].books_seen == 9, name
    assert costs["lazy_default"].books_seen == "StatementError"
    assert costs["raise"].books_seen == "InvalidRequestError"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_joinedload_on_a_collection_refuses_to_iterate_without_unique(
    tmp_path: Path,
) -> None:
    async with ref.seeded_engine(tmp_path / "u.db") as engine:
        message = await ref.joined_without_unique_error(engine)
    assert message.startswith("The unique() method must be invoked on this Result")


@pytest.mark.unit
@pytest.mark.asyncio
async def test_selectinload_chunksize_splits_the_in_list_into_extra_statements(
    tmp_path: Path,
) -> None:
    async with ref.seeded_engine(tmp_path / "k.db") as engine:
        default = await ref.selectin_chunk_statements(engine, 500)
        two = await ref.selectin_chunk_statements(engine, 2)
        one = await ref.selectin_chunk_statements(engine, 1)
    assert (default, two, one) == (2, 3, 4)


# ---- lock modes --------------------------------------------------------------------------


@pytest.mark.unit
def test_lock_clause_text_per_dialect_matches_the_reference_table() -> None:
    matrix = ref.lock_clause_matrix()
    assert matrix["postgresql+asyncpg"] == {
        "update": "FOR UPDATE",
        "read": "FOR SHARE",
        "nowait": "FOR UPDATE NOWAIT",
        "skip_locked": "FOR UPDATE SKIP LOCKED",
        "key_share": "FOR NO KEY UPDATE",
        "read_key_share": "FOR KEY SHARE",
        "of": "FOR UPDATE OF ref_author",
    }
    assert matrix["mysql"] == {
        "update": "FOR UPDATE",
        "read": "LOCK IN SHARE MODE",
        "nowait": "FOR UPDATE NOWAIT",
        "skip_locked": "FOR UPDATE SKIP LOCKED",
        "key_share": "FOR UPDATE",
        "read_key_share": "LOCK IN SHARE MODE",
        "of": "FOR UPDATE",
    }
    assert matrix["oracle"]["read"] == "FOR UPDATE"
    assert matrix["oracle"]["skip_locked"] == "FOR UPDATE SKIP LOCKED"
    assert set(matrix["sqlite+aiosqlite"].values()) == {""}
    assert set(matrix["mssql"].values()) == {""}


@pytest.mark.unit
def test_postgresql_row_lock_conflicts_follow_the_documented_matrix() -> None:
    modes = ref.PG_ROW_LOCK_MODES
    for a in modes:
        for b in modes:
            assert ref.pg_row_locks_conflict(a, b) == ref.pg_row_locks_conflict(b, a)
    assert [m for m in modes if ref.pg_row_locks_conflict("FOR KEY SHARE", m)] == ["FOR UPDATE"]
    assert all(ref.pg_row_locks_conflict("FOR UPDATE", m) for m in modes)
    assert not ref.pg_row_locks_conflict("FOR SHARE", "FOR SHARE")
    assert ref.pg_row_locks_conflict("FOR SHARE", "FOR NO KEY UPDATE")
    emitted = ref.lock_clause_matrix()["postgresql+asyncpg"]
    assert emitted["key_share"] == "FOR NO KEY UPDATE"
    assert emitted["read_key_share"] == "FOR KEY SHARE"
    assert emitted["update"] in modes


@pytest.mark.unit
@pytest.mark.asyncio
async def test_sqlite_silently_drops_with_for_update(tmp_path: Path) -> None:
    async with ref.seeded_engine(tmp_path / "f.db") as engine:
        statements, rows = await ref.sqlite_drops_for_update(engine)
    assert rows == ["a1"]
    assert len(statements) == 1
    assert "FOR UPDATE" not in statements[0].upper()


# ---- isolation levels --------------------------------------------------------------------


@pytest.mark.unit
def test_isolation_level_values_differ_by_driver() -> None:
    values = ref.isolation_levels_by_driver()
    assert "READ UNCOMMITTED" not in values["postgresql+asyncpg"]
    assert "READ UNCOMMITTED" in values["postgresql+psycopg"]
    assert values["sqlite+aiosqlite"] == ("AUTOCOMMIT", "READ UNCOMMITTED", "SERIALIZABLE")
    assert "SNAPSHOT" in values["mssql"]
    assert all("AUTOCOMMIT" in v for v in values.values())


@pytest.mark.unit
@pytest.mark.asyncio
async def test_isolation_level_scopes_validation_and_autocommit_visibility(
    tmp_path: Path,
) -> None:
    seen = await ref.isolation_observations(tmp_path / "i.db")
    assert seen.default == "SERIALIZABLE"
    assert seen.engine_option == "READ UNCOMMITTED"
    assert seen.session_option == "READ UNCOMMITTED"
    assert seen.invalid_message == (
        "Invalid value 'REPEATABLE READ' for isolation_level. "
        "Valid isolation levels for 'sqlite' are READ UNCOMMITTED, SERIALIZABLE, AUTOCOMMIT"
    )
    assert seen.invalid_level_leaks_checkout
    assert "isolation_level may not be altered unless rollback() or commit()" in seen.late_message
    assert seen.autocommit_visible_to_peer
    assert not seen.default_visible_to_peer


# ---- pool formulas and behavior ----------------------------------------------------------


@pytest.mark.unit
def test_fleet_ceiling_multiplies_pods_workers_and_pool_ceiling() -> None:
    assert ref.process_ceiling(5, 10) == 15
    assert ref.fleet_ceiling(4, 4, 5, 10) == 240
    with pytest.raises(ValueError, match="unbounded"):
        ref.process_ceiling(5, -1)
    with pytest.raises(ValueError, match="unbounded"):
        ref.process_ceiling(0, 10)


@pytest.mark.unit
def test_fleet_check_subtracts_reserved_slots_and_counts_rollout_surge() -> None:
    steady = ref.check_fleet(100, pods=4, workers_per_pod=2, pool_size=5, max_overflow=5)
    assert (steady.ceiling, steady.available, steady.fits, steady.max_pods) == (80, 97, True, 4)
    surged = ref.check_fleet(
        100, pods=4, workers_per_pod=2, pool_size=5, max_overflow=5, surge_pods=1
    )
    assert (surged.ceiling, surged.fits) == (100, False)
    other = ref.check_fleet(
        100, pods=4, workers_per_pod=2, pool_size=5, max_overflow=5, other_clients=20
    )
    assert (other.available, other.fits, other.max_pods) == (77, False, 3)
    assert ref.check_fleet(100, 1, 1, 5, 10, reserved=2).available == 95


@pytest.mark.unit
def test_sizing_formulas_match_their_published_worked_examples() -> None:
    assert ref.littles_law_pool_size(200.0, 0.025) == 5
    assert ref.littles_law_pool_size(200.0, 0.025, headroom=1.5) == 8
    assert ref.littles_law_pool_size(0.0, 0.025) == 1
    with pytest.raises(ValueError, match="headroom"):
        ref.littles_law_pool_size(1.0, 1.0, headroom=0.5)
    assert ref.hikari_pool_size(4, 1) == 9
    assert ref.deadlock_free_pool_size(3, 4) == 10
    assert ref.deadlock_free_pool_size(8, 3) == 17
    assert ref.pgbouncer_server_ceiling(2) == 40
    assert ref.pgbouncer_server_ceiling(2, default_pool_size=10, reserve_pool_size=5) == 30


@pytest.mark.unit
@pytest.mark.asyncio
async def test_queue_pool_refuses_the_connection_past_size_plus_overflow(
    tmp_path: Path,
) -> None:
    run = await ref.exhaust_queue_pool(tmp_path / "p.db", 2, 1, 0.2)
    assert run.opened == 3
    assert run.status_full == (
        "Pool size: 2  Connections in pool: 0 Current Overflow: 1 "
        "Current Checked out connections: 3"
    )
    assert run.error == (
        "QueuePool limit of size 2 overflow 1 reached, connection timed out, timeout 0.20"
    )
    assert run.waited_s >= 0.15
    assert run.status_after == (
        "Pool size: 2  Connections in pool: 2 Current Overflow: 0 "
        "Current Checked out connections: 0"
    )


@pytest.mark.unit
def test_pool_class_follows_the_driver_and_the_sqlite_url() -> None:
    assert ref.default_pool_classes() == {
        "postgresql+asyncpg://u:p@h/db": "AsyncAdaptedQueuePool",
        "postgresql+psycopg://u:p@h/db": "AsyncAdaptedQueuePool",
        "sqlite+aiosqlite:///:memory:": "StaticPool",
        "sqlite+aiosqlite:///file.db": "AsyncAdaptedQueuePool",
    }


@pytest.mark.unit
@pytest.mark.asyncio
async def test_use_lifo_reuses_the_most_recently_returned_connection(tmp_path: Path) -> None:
    assert await ref.lifo_next_checkout(tmp_path / "fifo.db", use_lifo=False) == "first"
    assert await ref.lifo_next_checkout(tmp_path / "lifo.db", use_lifo=True) == "second"


@pytest.mark.unit
@pytest.mark.asyncio
async def test_nullpool_connects_per_checkout_while_queuepool_reuses(tmp_path: Path) -> None:
    pooled = await ref.connects_for_three_sequential_uses(tmp_path / "q.db")
    unpooled = await ref.connects_for_three_sequential_uses(
        tmp_path / "n.db", poolclass=sa_pool.NullPool
    )
    assert (pooled, unpooled) == (1, 3)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_pool_recycle_replaces_connections_older_than_the_window(tmp_path: Path) -> None:
    # The window must outlast the first checkout, which a 50 ms window did not on a loaded
    # host (the pool recycled the fresh connection at once: 3 connects), and the pause must
    # outlast the window.
    recycled = await ref.connects_across_recycle_window(tmp_path / "r1.db", 0.5, 0.75)
    kept = await ref.connects_across_recycle_window(tmp_path / "r2.db", -1, 0.75)
    assert (recycled, kept) == (2, 1)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_pre_ping_replaces_a_dead_pooled_connection_instead_of_failing(
    tmp_path: Path,
) -> None:
    assert await ref.stale_connection_outcome(tmp_path / "s1.db", pre_ping=False) == (
        "OperationalError"
    )
    assert await ref.stale_connection_outcome(tmp_path / "s2.db", pre_ping=True) == "ok"


# ---- Alembic -----------------------------------------------------------------------------


@pytest.mark.unit
def test_autogenerate_detects_type_changes_by_default_and_defaults_only_on_request() -> None:
    default = ref.autogenerate_ops()
    assert default == [
        "add_table",
        "modify_nullable:id",
        "modify_type:age",
        "modify_type:name",
        "remove_table",
    ]
    assert ref.autogenerate_ops(compare_type=False) == [
        "add_table",
        "modify_nullable:id",
        "remove_table",
    ]
    assert "modify_default:age" in ref.autogenerate_ops(compare_server_default=True)
    assert "modify_default:age" not in default


@pytest.mark.unit
def test_autogenerate_renders_create_and_drop_for_unmatched_tables() -> None:
    code = ref.autogenerate_upgrade_code()
    assert "op.create_table('book'," in code
    assert "op.drop_table('legacy')" in code
    assert "please adjust!" in code


@pytest.mark.unit
def test_async_template_migrates_up_and_down_and_refuses_two_heads(tmp_path: Path) -> None:
    run = ref.run_async_template_migration(tmp_path)
    assert run.template_files == ["README", "env.py", "script.py.mako", "versions"]
    assert run.version_after_upgrade == ["0001"]
    assert run.tables_after_upgrade == ["alembic_version", "t"]
    assert run.version_after_downgrade == []
    assert "version_num VARCHAR(32) NOT NULL" in run.version_column_ddl
    assert run.heads_after_branch == ["0002", "0003"]
    assert run.multi_head_error.startswith("CommandError: Multiple head revisions")


@pytest.mark.unit
def test_lab_runs_on_the_pinned_series() -> None:
    assert sqlalchemy.__version__ == "2.1.8"
