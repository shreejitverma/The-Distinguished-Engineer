"""Lab for the API Engineering study-plan note: prerequisite closure, ordering, scheduling."""

from __future__ import annotations

import math
from itertools import pairwise
from typing import TYPE_CHECKING

import pytest
from hypothesis import given, settings
from hypothesis import strategies as st

from api_labs.f27_reference.study_paths import (
    CATALOG,
    LEARNING_ITEM,
    NAIVE_LEARNING_ITEM,
    NOTE_MINUTES,
    README_MINUTES,
    TRACKS,
    Folder,
    InvalidBudgetError,
    InvalidPickError,
    PlanError,
    PrerequisiteCycleError,
    Stop,
    UnknownFolderError,
    build_path,
    close_prerequisites,
    parse_learning_order,
    prerequisite_violations,
    schedule,
    summarize,
    topological_order,
    total_minutes,
)

if TYPE_CHECKING:
    from collections.abc import Mapping

TRACK_IDS = [t.key for t in TRACKS]
TRACK_BY_KEY = {t.key: t for t in TRACKS}


def _tiny(rows: dict[int, tuple[int, tuple[int, ...]]]) -> dict[int, Folder]:
    return {n: Folder(n, f"f{n}", notes, pre) for n, (notes, pre) in rows.items()}


def _transitive_prereqs(selected: set[int]) -> set[int]:
    seen: set[int] = set()
    stack = list(selected)
    while stack:
        for pre in CATALOG[stack.pop()].prereqs:
            if pre not in seen:
                seen.add(pre)
                stack.append(pre)
    return seen


@pytest.mark.unit
def test_catalog_pins_27_folders_and_374_notes() -> None:
    assert sorted(CATALOG) == list(range(1, 28))
    assert sum(f.notes for f in CATALOG.values()) == 374


@pytest.mark.unit
def test_full_catalog_is_acyclic_and_every_prerequisite_comes_first() -> None:
    order = topological_order(CATALOG, CATALOG)
    assert sorted(order) == list(range(1, 28))
    position = {n: i for i, n in enumerate(order)}
    for folder in CATALOG.values():
        for pre in folder.prereqs:
            assert position[pre] < position[folder.number]


@pytest.mark.unit
def test_cycle_is_reported_with_the_stuck_folders() -> None:
    cyclic = _tiny({1: (3, (2,)), 2: (3, (1,)), 3: (3, ())})
    with pytest.raises(PrerequisiteCycleError, match=r"\[1, 2\]"):
        topological_order(cyclic, cyclic)


@pytest.mark.unit
def test_ready_ties_are_broken_by_lowest_folder_number() -> None:
    # 3 unlocks after 1; a stack-based sort would emit [1, 3, 2].
    fan = _tiny({1: (1, ()), 2: (1, ()), 3: (1, (1,))})
    assert topological_order(fan, fan) == [1, 2, 3]
    # A dependency beats numeric order: 1 needs 3.
    inverted = _tiny({1: (1, (3,)), 2: (1, ()), 3: (1, ())})
    assert topological_order(inverted, inverted) == [2, 3, 1]


@pytest.mark.unit
def test_closure_pulls_transitive_prerequisites_as_three_note_skims() -> None:
    stops = close_prerequisites({17: None})
    assert set(stops) == {1, 2, 4, 10, 12, 16, 17}
    assert stops[17].origin == "selected"
    assert stops[17].notes == tuple(range(1, 14))
    for n in (1, 2, 4, 10, 12, 16):
        assert stops[n].origin == "prerequisite"
        assert stops[n].notes == (1, 2, 3)


@pytest.mark.unit
def test_closure_keeps_explicit_picks_for_a_folder_that_is_also_a_prerequisite() -> None:
    stops = close_prerequisites({14: None, 1: frozenset({1, 5})})
    assert stops[1].origin == "selected"
    assert stops[1].notes == (1, 5)
    assert stops[2].origin == "prerequisite"


@pytest.mark.unit
def test_skim_is_clamped_to_the_prerequisite_folder_size() -> None:
    small = _tiny({1: (2, ()), 2: (5, (1,))})
    stops = close_prerequisites({2: None}, small)
    assert stops[1].notes == (1, 2)


@pytest.mark.unit
@pytest.mark.parametrize(
    ("selection", "error"),
    [
        ({1: frozenset({0})}, InvalidPickError),
        ({1: frozenset({19})}, InvalidPickError),
        ({1: frozenset[int]()}, InvalidPickError),
        ({28: None}, UnknownFolderError),
    ],
    ids=["zero-pick", "past-end", "empty-picks", "unknown-folder"],
)
def test_bad_selections_are_rejected(
    selection: Mapping[int, frozenset[int] | None], error: type
) -> None:
    with pytest.raises(error):
        close_prerequisites(selection)


@pytest.mark.unit
def test_last_note_of_a_folder_is_a_valid_pick() -> None:
    assert close_prerequisites({1: frozenset({18})})[1].notes == (18,)


@pytest.mark.unit
@pytest.mark.parametrize("key", TRACK_IDS)
def test_every_track_path_is_closed_and_ordered(key: str) -> None:
    path = build_path(TRACK_BY_KEY[key].selection())
    assert prerequisite_violations(path) == []
    selected = set(TRACK_BY_KEY[key].selection())
    assert {s.folder for s in path} == selected | _transitive_prereqs(selected)


@pytest.mark.unit
def test_violation_checker_flags_reordered_and_missing_prerequisites() -> None:
    path = build_path({14: None})
    assert prerequisite_violations(tuple(reversed(path))) != []
    without_root = tuple(s for s in path if s.folder != 1)
    assert (1, 2) in prerequisite_violations(without_root)


@pytest.mark.unit
def test_sde_track_pulls_tls_and_runtime_folders_it_did_not_select() -> None:
    stops = close_prerequisites(TRACK_BY_KEY["sde"].selection())
    assert {n for n, s in stops.items() if s.origin == "prerequisite"} == {2, 12}


@pytest.mark.unit
def test_principal_track_is_everything() -> None:
    summary = summarize(TRACK_BY_KEY["principal"])
    assert summary.folders == 27
    assert summary.notes == 374
    assert summary.prerequisite_folders == 0
    assert summary.minutes == 374 * NOTE_MINUTES + 27 * README_MINUTES


@pytest.mark.unit
def test_exact_packing_example_never_splits_or_reorders() -> None:
    path = (Stop(1, (1, 2, 3, 4), "selected"),)
    weeks = schedule(path, 3)
    assert [[(i.folder, i.note) for i in w.items] for w in weeks] == [
        [(1, 0), (1, 1)],
        [(1, 2), (1, 3)],
        [(1, 4)],
    ]
    assert [w.minutes for w in weeks] == [105, 180, 90]


@pytest.mark.unit
def test_budget_below_one_note_is_rejected_and_two_hours_is_enough() -> None:
    path = (Stop(1, (1,), "selected"),)
    with pytest.raises(InvalidBudgetError):
        schedule(path, 1)
    assert len(schedule(path, 2)) == 1


@pytest.mark.unit
@pytest.mark.parametrize("key", TRACK_IDS)
def test_schedule_respects_budget_conserves_time_and_is_greedy_tight(key: str) -> None:
    track = TRACK_BY_KEY[key]
    path = build_path(track.selection())
    weeks = schedule(path, track.hours_per_week)
    capacity = track.hours_per_week * 60
    flat = [(s.folder, n) for s in path for n in (0, *s.notes)]
    assert [(i.folder, i.note) for w in weeks for i in w.items] == flat
    assert sum(w.minutes for w in weeks) == total_minutes(path)
    assert len(weeks) >= math.ceil(total_minutes(path) / capacity)
    for w in weeks:
        assert w.minutes == sum(i.minutes for i in w.items)
        assert w.minutes <= capacity
    for current, following in pairwise(weeks):
        assert capacity - current.minutes < following.items[0].minutes


@pytest.mark.unit
@pytest.mark.parametrize("key", TRACK_IDS)
def test_prerequisite_folders_finish_in_an_earlier_or_equal_week(key: str) -> None:
    track = TRACK_BY_KEY[key]
    path = build_path(track.selection())
    week_of: dict[tuple[int, int], int] = {}
    for w in schedule(path, track.hours_per_week):
        for i in w.items:
            week_of[(i.folder, i.note)] = w.number
    for s in path:
        first = week_of[(s.folder, 0)]
        for pre in CATALOG[s.folder].prereqs:
            last_pre = max(v for (f, _), v in week_of.items() if f == pre)
            assert last_pre <= first


README_FIXTURE = """# Folder

## Learning order

1. [Plain Title](Plain-Title.md)
2. [Second](Second.md)
3. [Query Patterns: LHS Brackets (price[gte]), Comma Lists](Query-Parameter-Filtering.md)

## Notes

1. [Not Part Of The Order](Other.md)
"""


@pytest.mark.unit
def test_parser_handles_brackets_in_titles_that_a_naive_pattern_misses() -> None:
    items = parse_learning_order(README_FIXTURE)
    assert [(i.index, i.stem) for i in items] == [
        (1, "Plain-Title"),
        (2, "Second"),
        (3, "Query-Parameter-Filtering"),
    ]
    bracket_line = (
        "3. [Query Patterns: LHS Brackets (price[gte]), Comma Lists](Query-Parameter-Filtering.md)"
    )
    assert LEARNING_ITEM.match(bracket_line) is not None
    assert NAIVE_LEARNING_ITEM.match(bracket_line) is None


@pytest.mark.unit
def test_parser_rejects_a_numbering_gap() -> None:
    gap = "## Learning order\n\n1. [A](A.md)\n3. [C](C.md)\n"
    with pytest.raises(PlanError, match=r"not 1\.\.n"):
        parse_learning_order(gap)


@given(st.sets(st.sampled_from(sorted(CATALOG)), min_size=1))
@settings(max_examples=60, deadline=None, derandomize=True)
@pytest.mark.unit
def test_any_selection_closes_minimally_and_orders_correctly(selected: set[int]) -> None:
    path = build_path(dict.fromkeys(selected))
    assert prerequisite_violations(path) == []
    assert {s.folder for s in path} == selected | _transitive_prereqs(selected)
    assert {s.folder for s in path if s.origin == "selected"} == selected
