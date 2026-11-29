"""Tests for the SQLAlchemy evolution lab: Data Mapper, unified query, Mapped[T], 2.1, asyncio."""

from __future__ import annotations

from typing import TYPE_CHECKING

import pytest

from api_labs.f23_history_and_primary_sources.sqlalchemy_evolution import (
    DeclarativeAccount,
    ToyAccount,
    User,
    async_loading_report,
    autoflush_reaches_textual_sql,
    await_outside_greenlet,
    compiled_cache_sizes,
    dataclass_default_delivery,
    derived_columns,
    flush_statement_order,
    greenlet_bridge_trace,
    greenlet_requirement_markers,
    imperative_mapping_report,
    legacy_query_matches_select,
    persistence_surface,
    removed_apis,
    sqlalchemy_series,
    toy_active_record_roundtrip,
    unmapped_annotation_error,
    user_pairs,
)

if TYPE_CHECKING:
    from pathlib import Path

IS_21 = sqlalchemy_series() >= (2, 1)


@pytest.mark.unit
def test_series_is_one_of_the_pinned_groups() -> None:
    assert sqlalchemy_series() in {(2, 0), (2, 1)}


@pytest.mark.unit
def test_active_record_owns_save_but_mapped_classes_do_not() -> None:
    assert persistence_surface(ToyAccount) == {"save"}
    assert persistence_surface(DeclarativeAccount) == frozenset()
    assert toy_active_record_roundtrip() == 1


@pytest.mark.unit
def test_imperative_mapping_instruments_plain_class_and_session_owns_identity() -> None:
    report = imperative_mapping_report()
    assert report.surface_before == frozenset()
    assert report.surface_after == frozenset()
    assert report.mro_names[-2:] == ("PlainAccount", "object")
    assert report.has_state_before is False
    assert report.has_state_after is True
    assert report.class_attribute_instrumented is True
    assert report.same_object_in_one_session is True
    assert report.same_object_across_sessions is False
    assert report.rows_after_flush == 1


@pytest.mark.unit
def test_flush_inserts_parent_before_child_regardless_of_add_order() -> None:
    assert flush_statement_order() == ["user_account", "address"]


@pytest.mark.unit
def test_legacy_query_compiles_to_the_same_select_and_loads_the_same_objects() -> None:
    same_sql, same_objects = legacy_query_matches_select()
    assert same_sql is True
    assert same_objects is True


@pytest.mark.unit
def test_mapped_annotations_derive_type_length_and_nullability() -> None:
    facts = derived_columns()
    assert facts["id"].primary_key is True
    assert facts["id"].sql_type == "Integer"
    assert facts["name"].sql_type == "String"
    assert facts["name"].length == 50
    assert facts["name"].nullable is False
    assert facts["fullname"].nullable is True
    assert facts["fullname"].length is None
    assert set(facts) == {"id", "name", "fullname"}
    assert set(User.__mapper__.relationships.keys()) == {"addresses"}


@pytest.mark.unit
def test_plain_annotation_beside_mapped_column_is_rejected() -> None:
    assert unmapped_annotation_error() == "MappedAnnotationError"


@pytest.mark.unit
def test_typed_select_returns_positional_rows() -> None:
    assert user_pairs() == [(1, "ada"), (2, "grace")]


@pytest.mark.unit
def test_2_0_removed_connectionless_execution_bound_metadata_and_autocommit(
    tmp_path: Path,
) -> None:
    report = removed_apis(str(tmp_path / "removed.db"))
    assert report.engine_has_execute is False
    assert report.metadata_has_bind is False
    assert report.list_select_error == "ArgumentError"
    assert report.session_autocommit_error == "ArgumentError"
    assert report.rows_visible_after_unmanaged_execute == 0
    assert report.rows_visible_after_engine_begin == 1


@pytest.mark.unit
def test_compiled_cache_keys_on_statement_shape_not_literal_values() -> None:
    assert compiled_cache_sizes() == (1, 2)


@pytest.mark.unit
def test_dataclass_defaults_follow_the_series_rules() -> None:
    report = dataclass_default_delivery()
    assert report.status_value == "default_status"
    assert report.inserted_status == "default_status"
    assert report.status_in_dict is (not IS_21)
    assert report.related_in_dict_when_only_fk_given is (not IS_21)


@pytest.mark.unit
def test_autoflush_reaches_textual_sql_only_from_2_1() -> None:
    assert autoflush_reaches_textual_sql() is IS_21


@pytest.mark.unit
def test_greenlet_is_extra_only_from_2_1() -> None:
    markers = greenlet_requirement_markers()
    assert markers, "the asyncio extra must still depend on greenlet"
    if IS_21:
        assert markers == ['greenlet>=1; extra == "asyncio"']
    else:
        assert any(m.startswith("greenlet>=1; platform_machine ==") for m in markers)


@pytest.mark.unit
@pytest.mark.asyncio
async def test_greenlet_bridge_hands_each_await_to_the_event_loop() -> None:
    result, trace = await greenlet_bridge_trace()
    assert result == 30
    assert trace == [
        "sync:enter",
        "loop:start:1",
        "loop:end:1",
        "sync:resumed",
        "loop:start:2",
        "loop:end:2",
        "sync:done",
    ]


@pytest.mark.unit
def test_await_outside_a_greenlet_raises_and_closes_the_coroutine() -> None:
    assert await_outside_greenlet() == ("MissingGreenlet", "CORO_CLOSED")


@pytest.mark.unit
@pytest.mark.asyncio
@pytest.mark.filterwarnings("ignore:coroutine .* was never awaited:RuntimeWarning")
async def test_async_session_forbids_implicit_lazy_load_but_allows_explicit_ones() -> None:
    report = await async_loading_report()
    assert report.implicit_lazy_load_error == "MissingGreenlet"
    assert report.lazy_error_wrapped_in_statement_error is IS_21
    assert report.awaitable_attrs_count == 2
    assert report.selectin_count == 2
    assert report.run_sync_count == 2
