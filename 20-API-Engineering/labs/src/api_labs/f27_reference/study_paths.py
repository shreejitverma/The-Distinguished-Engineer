"""Reading-path planner for 20-API-Engineering.

A study plan is a prerequisite-closed selection of notes, put in topological order and packed
into weekly time boxes.
This module is the executable form of that rule: it validates picks, closes a selection over
the folder prerequisite graph, orders the result, and schedules it without ever reordering.
All time constants are planning assumptions, not measurements.
"""

from __future__ import annotations

import heapq
import re
from dataclasses import dataclass
from typing import TYPE_CHECKING, Final, Literal

if TYPE_CHECKING:
    from collections.abc import Iterable, Mapping

READ_MINUTES: Final = 60
LAB_MINUTES: Final = 30
README_MINUTES: Final = 15
NOTE_MINUTES: Final = READ_MINUTES + LAB_MINUTES
PREREQ_SKIM: Final = 3

Picks = frozenset[int] | None
Origin = Literal["selected", "prerequisite"]


class PlanError(ValueError):
    """Base class for every planning failure."""


class PrerequisiteCycleError(PlanError):
    """The prerequisite graph has a cycle; the message lists the folders stuck in it."""


class InvalidPickError(PlanError):
    """A pick is outside 1..notes, or a selected folder has no picks at all."""


class UnknownFolderError(PlanError):
    """A selection names a folder number that is not in the catalog."""


class InvalidBudgetError(PlanError):
    """The weekly budget cannot hold one note, so no schedule exists."""


@dataclass(frozen=True, slots=True)
class Folder:
    """One numbered folder of 20-API-Engineering."""

    number: int
    name: str
    notes: int
    prereqs: tuple[int, ...]


def _catalog(rows: Iterable[tuple[int, str, int, tuple[int, ...]]]) -> dict[int, Folder]:
    return {n: Folder(n, name, notes, pre) for n, name, notes, pre in rows}


# Note counts: files in each folder other than README.md, as of 2026-11-29.
# Prerequisite edges are editorial (derived from the concept map in the book README), not a spec.
CATALOG: Final[dict[int, Folder]] = _catalog(
    [
        (1, "HTTP Semantics and Wire Protocols", 18, ()),
        (2, "TLS Connections and Intermediaries", 14, (1,)),
        (3, "HTTP Caching and Conditional Requests", 14, (1,)),
        (4, "REST and Resource Modeling", 16, (1,)),
        (5, "Pagination Filtering and Query Patterns", 13, (4,)),
        (6, "Bulk Long Running and Error Contracts", 14, (4,)),
        (7, "Versioning Evolution and API Guidelines", 14, (4,)),
        (8, "OpenAPI JSON Schema and Contracts", 16, (4,)),
        (9, "Pydantic v2 Internals and Validation", 18, ()),
        (10, "ASGI and Starlette Internals", 15, (1,)),
        (11, "FastAPI Internals and Patterns", 18, (9, 10)),
        (12, "ASGI Servers and Async Runtime", 16, (10,)),
        (13, "Database Access and Transactions for APIs", 16, (12,)),
        (14, "API Authentication and Identity", 16, (1, 2)),
        (15, "API Authorization and OWASP Security", 16, (10, 14)),
        (16, "Resilience Rate Limiting and Idempotency", 16, (4, 12)),
        (17, "API Gateways Proxies and Edge Architecture", 13, (2, 16)),
        (18, "Observability Profiling and Operations", 14, (12,)),
        (19, "gRPC and Protocol Buffers", 13, (1,)),
        (20, "GraphQL JSON RPC and Event APIs", 14, (11,)),
        (21, "AI and LLM API Engineering", 10, (10, 16)),
        (22, "API Governance at Organizational Scale", 10, (7, 8)),
        (23, "History and Primary Sources", 10, (1,)),
        (24, "API Failure Case Studies", 12, (15, 16, 17)),
        (25, "Interview Drills and Design Reviews", 12, (11, 13, 15, 16)),
        (26, "Capstone Projects", 6, (8, 11, 13, 14, 16)),
        (27, "Reference", 10, ()),
    ]
)


def topological_order(catalog: Mapping[int, Folder], nodes: Iterable[int]) -> list[int]:
    """Kahn's algorithm over `nodes`, always emitting the lowest ready folder number first.

    Edges to folders outside `nodes` are ignored, so close the selection first.
    `graphlib.TopologicalSorter` breaks ties by insertion order, which is why this is not used.
    """
    members = set(nodes)
    needs = {n: set(catalog[n].prereqs) & members for n in members}
    unlocks: dict[int, list[int]] = {n: [] for n in members}
    for n, pres in needs.items():
        for p in pres:
            unlocks[p].append(n)
    waiting = {n: len(pres) for n, pres in needs.items()}
    ready = [n for n, count in waiting.items() if count == 0]
    heapq.heapify(ready)
    order: list[int] = []
    while ready:
        n = heapq.heappop(ready)
        order.append(n)
        for dependent in unlocks[n]:
            waiting[dependent] -= 1
            if waiting[dependent] == 0:
                heapq.heappush(ready, dependent)
    if len(order) != len(members):
        stuck = sorted(members - set(order))
        raise PrerequisiteCycleError(f"prerequisite cycle among folders {stuck}")
    return order


@dataclass(frozen=True, slots=True)
class Stop:
    """The notes to read in one folder, and why the folder is on the path."""

    folder: int
    notes: tuple[int, ...]
    origin: Origin

    @property
    def minutes(self) -> int:
        """README plus one read-and-lab block per note."""
        return README_MINUTES + NOTE_MINUTES * len(self.notes)


def _resolve(folder: Folder, picks: Picks) -> tuple[int, ...]:
    if picks is None:
        return tuple(range(1, folder.notes + 1))
    bad = sorted(p for p in picks if not 1 <= p <= folder.notes)
    if bad or not picks:
        raise InvalidPickError(f"folder {folder.number} has {folder.notes} notes; bad picks {bad}")
    return tuple(sorted(picks))


def close_prerequisites(
    selection: Mapping[int, Picks], catalog: Mapping[int, Folder] = CATALOG
) -> dict[int, Stop]:
    """Add every transitive prerequisite folder, skimming its first `PREREQ_SKIM` notes."""
    unknown = sorted(n for n in selection if n not in catalog)
    if unknown:
        raise UnknownFolderError(f"unknown folders {unknown}")
    stops = {n: Stop(n, _resolve(catalog[n], p), "selected") for n, p in selection.items()}
    pending = list(stops)
    while pending:
        for pre in catalog[pending.pop()].prereqs:
            if pre not in stops:
                skim = tuple(range(1, min(PREREQ_SKIM, catalog[pre].notes) + 1))
                stops[pre] = Stop(pre, skim, "prerequisite")
                pending.append(pre)
    return stops


def build_path(
    selection: Mapping[int, Picks], catalog: Mapping[int, Folder] = CATALOG
) -> tuple[Stop, ...]:
    """A prerequisite-closed, topologically ordered reading path."""
    stops = close_prerequisites(selection, catalog)
    return tuple(stops[n] for n in topological_order(catalog, stops))


def prerequisite_violations(
    path: Iterable[Stop], catalog: Mapping[int, Folder] = CATALOG
) -> list[tuple[int, int]]:
    """Pairs (prerequisite, dependent) where the prerequisite is absent or comes later."""
    stops = list(path)
    position = {s.folder: i for i, s in enumerate(stops)}
    return [
        (pre, s.folder)
        for s in stops
        for pre in catalog[s.folder].prereqs
        if pre not in position or position[pre] > position[s.folder]
    ]


def total_minutes(path: Iterable[Stop]) -> int:
    """Total planned minutes for a path."""
    return sum(s.minutes for s in path)


@dataclass(frozen=True, slots=True)
class Item:
    """One schedulable unit; note 0 is the folder README."""

    folder: int
    note: int

    @property
    def minutes(self) -> int:
        """README items are short, note items are a full read plus lab."""
        return README_MINUTES if self.note == 0 else NOTE_MINUTES


@dataclass(frozen=True, slots=True)
class Week:
    """One time box of the schedule."""

    number: int
    items: tuple[Item, ...]
    minutes: int


def schedule(path: Iterable[Stop], hours_per_week: int) -> tuple[Week, ...]:
    """Pack items into weeks in path order; an item never splits and never moves earlier."""
    capacity = hours_per_week * 60
    if capacity < NOTE_MINUTES:
        raise InvalidBudgetError(f"{hours_per_week} h/week cannot hold a {NOTE_MINUTES} min note")
    items = [
        item
        for stop in path
        for item in (Item(stop.folder, 0), *(Item(stop.folder, n) for n in stop.notes))
    ]
    weeks: list[Week] = []
    current: list[Item] = []
    used = 0
    for item in items:
        if used + item.minutes > capacity:
            weeks.append(Week(len(weeks) + 1, tuple(current), used))
            current, used = [], 0
        current.append(item)
        used += item.minutes
    if current:
        weeks.append(Week(len(weeks) + 1, tuple(current), used))
    return tuple(weeks)


@dataclass(frozen=True, slots=True)
class Track:
    """A role-and-level reading track: ordered picks per folder and a weekly budget."""

    key: str
    levels: str
    hours_per_week: int
    entries: tuple[tuple[int, Picks], ...]

    def selection(self) -> dict[int, Picks]:
        """The picks as a mapping."""
        return dict(self.entries)


def _p(*notes: int) -> frozenset[int]:
    return frozenset(notes)


TRACKS: Final[tuple[Track, ...]] = (
    Track(
        "sde",
        "L4-L5",
        6,
        (
            (1, _p(1, 2, 3, 6, 15, 17)),
            (3, _p(1, 2, 3, 5, 6, 7)),
            (4, _p(3, 4, 5, 7, 8, 9)),
            (5, _p(1, 2, 3, 6)),
            (6, _p(1, 3, 5, 8, 14)),
            (8, _p(1, 3, 7, 10)),
            (9, _p(1, 2, 4, 5, 6, 7, 9)),
            (10, _p(2, 3, 5, 8, 14)),
            (11, _p(1, 3, 4, 5, 7, 11, 15)),
            (13, _p(2, 3, 5, 7, 8, 9, 12)),
            (14, _p(1, 2, 4, 7, 8)),
            (15, _p(1, 3, 4, 5, 6)),
            (16, _p(1, 4, 5, 8)),
            (25, _p(1, 2, 3, 4, 5, 6)),
        ),
    ),
    Track(
        "staff",
        "L6",
        10,
        (
            (1, _p(1, 3, 4, 5, 6, 7, 8, 11, 12, 13, 16)),
            (2, _p(1, 2, 3, 6, 7, 8, 9, 11)),
            (3, _p(1, 2, 3, 5, 6, 7, 8, 9, 11, 12)),
            (4, _p(1, 3, 5, 7, 9, 10)),
            (5, _p(1, 2, 3, 5, 6, 8)),
            (6, None),
            (7, _p(1, 2, 3, 4, 5, 6, 9, 12)),
            (8, _p(1, 3, 6, 7, 8, 9, 13, 14)),
            (9, _p(1, 2, 3, 4, 5, 6, 7, 9, 10, 12, 17)),
            (10, None),
            (11, None),
            (12, None),
            (13, None),
            (14, _p(1, 2, 4, 5, 7, 8, 9, 10, 11, 12)),
            (15, _p(1, 2, 3, 4, 5, 6, 7, 8, 11)),
            (16, None),
            (17, _p(1, 3, 4, 6, 9, 10, 13)),
            (18, _p(1, 2, 4, 5, 6, 8, 10, 14)),
            (22, _p(1, 2, 3, 4, 10)),
            (24, None),
            (25, None),
            (26, _p(2, 3)),
        ),
    ),
    Track(
        "security",
        "L5-L7",
        6,
        (
            (1, _p(1, 3, 5, 6, 8, 16)),
            (2, None),
            (3, _p(12, 14)),
            (9, _p(2, 5, 7)),
            (10, _p(2, 3, 8, 13)),
            (11, _p(3, 10, 11)),
            (14, None),
            (15, None),
            (16, _p(1, 4, 5, 6, 15, 16)),
            (17, _p(3, 6, 9, 10)),
            (24, _p(1, 5, 6, 7, 8, 11, 12)),
            (25, _p(5, 12)),
            (26, _p(4)),
        ),
    ),
    Track(
        "ai",
        "L4-L7",
        6,
        (
            (1, _p(1, 3, 6, 15)),
            (4, _p(5, 7, 9)),
            (6, _p(1, 4, 8, 9, 14)),
            (8, _p(1, 3, 10)),
            (9, _p(1, 2, 3, 4, 5, 6, 9, 17)),
            (10, _p(2, 3, 8, 11, 12, 14)),
            (11, _p(1, 3, 4, 5, 7, 8, 15)),
            (12, _p(1, 4, 8, 9, 10, 15)),
            (14, _p(1, 2, 4, 7, 12)),
            (16, _p(1, 3, 4, 7, 8, 9)),
            (18, _p(1, 2, 3, 4)),
            (20, _p(12, 14)),
            (21, None),
            (24, _p(2, 3, 4, 12)),
            (25, _p(10)),
        ),
    ),
    Track("principal", "L7-L8+", 10, tuple((n, None) for n in sorted(CATALOG))),
)


@dataclass(frozen=True, slots=True)
class TrackSummary:
    """Headline numbers for one built track."""

    key: str
    folders: int
    notes: int
    prerequisite_folders: int
    minutes: int
    weeks: int


def summarize(track: Track, catalog: Mapping[int, Folder] = CATALOG) -> TrackSummary:
    """Build and schedule a track, then report its size."""
    path = build_path(track.selection(), catalog)
    return TrackSummary(
        key=track.key,
        folders=len(path),
        notes=sum(len(s.notes) for s in path),
        prerequisite_folders=sum(1 for s in path if s.origin == "prerequisite"),
        minutes=total_minutes(path),
        weeks=len(schedule(path, track.hours_per_week)),
    )


@dataclass(frozen=True, slots=True)
class LearningItem:
    """One numbered entry of a folder README `## Learning order` list."""

    index: int
    stem: str


# The title may itself contain brackets and parentheses, so anchor on the LAST `](target.md)`.
LEARNING_ITEM: Final = re.compile(r"^(?P<index>\d+)\.\s+\[.*\]\((?P<target>[^()\s]+)\.md\)\s*$")
NAIVE_LEARNING_ITEM: Final = re.compile(r"^(\d+)\.\s+\[([^\]]*)\]\(([^)]*)\.md\)\s*$")


def parse_learning_order(readme: str) -> tuple[LearningItem, ...]:
    """Extract the numbered `## Learning order` list; the numbering must run 1..n without gaps."""
    items: list[LearningItem] = []
    in_section = False
    for line in readme.splitlines():
        if line.startswith("## "):
            in_section = line.strip() == "## Learning order"
        elif in_section and (match := LEARNING_ITEM.match(line)):
            items.append(LearningItem(int(match["index"]), match["target"]))
    if [i.index for i in items] != list(range(1, len(items) + 1)):
        raise PlanError(f"learning order numbering is not 1..n: {[i.index for i in items]}")
    return tuple(items)
