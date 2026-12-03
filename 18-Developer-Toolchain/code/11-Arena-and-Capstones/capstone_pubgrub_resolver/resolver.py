#!/usr/bin/env python3
"""Modular PubGrub Dependency Resolver with CDCL and Term Algebra.

Implements the PubGrub version solving algorithm developed by Natalie Weizenbaum
for Dart pub, adapted in pubgrub-rs and uv.
"""

from __future__ import annotations

import enum
import re
from dataclasses import dataclass
from typing import Any, Dict, List, Optional, Set, Tuple


@dataclass(frozen=True)
class SemVer:
    major: int
    minor: int
    patch: int
    prerelease: Optional[str] = None

    @classmethod
    def parse(cls, s: str) -> SemVer:
        s = s.strip()
        m = re.match(r"^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?$", s)
        if not m:
            raise ValueError(f"Invalid SemVer string: {s}")
        return cls(
            major=int(m.group(1)),
            minor=int(m.group(2)),
            patch=int(m.group(3)),
            prerelease=m.group(4),
        )

    def __lt__(self, other: SemVer) -> bool:
        if (self.major, self.minor, self.patch) != (other.major, other.minor, other.patch):
            return (self.major, self.minor, self.patch) < (other.major, other.minor, other.patch)
        if self.prerelease is None and other.prerelease is not None:
            return False
        if self.prerelease is not None and other.prerelease is None:
            return True
        if self.prerelease is not None and other.prerelease is not None:
            return self.prerelease < other.prerelease
        return False

    def __le__(self, other: SemVer) -> bool:
        return self == other or self < other

    def __gt__(self, other: SemVer) -> bool:
        return not (self <= other)

    def __ge__(self, other: SemVer) -> bool:
        return not (self < other)

    def __str__(self) -> str:
        base = f"{self.major}.{self.minor}.{self.patch}"
        if self.prerelease:
            return f"{base}-{self.prerelease}"
        return base

    def next_patch(self) -> SemVer:
        return SemVer(self.major, self.minor, self.patch + 1)

    def next_minor(self) -> SemVer:
        return SemVer(self.major, self.minor + 1, 0)

    def next_major(self) -> SemVer:
        return SemVer(self.major + 1, 0, 0)


@dataclass(frozen=True)
class VersionInterval:
    min_ver: Optional[SemVer]
    min_inclusive: bool
    max_ver: Optional[SemVer]
    max_inclusive: bool

    def contains(self, v: SemVer) -> bool:
        if self.min_ver is not None:
            if self.min_inclusive:
                if v < self.min_ver:
                    return False
            else:
                if v <= self.min_ver:
                    return False
        if self.max_ver is not None:
            if self.max_inclusive:
                if v > self.max_ver:
                    return False
            else:
                if v >= self.max_ver:
                    return False
        return True

    def is_empty(self) -> bool:
        if self.min_ver is not None and self.max_ver is not None:
            if self.min_ver > self.max_ver:
                return True
            if self.min_ver == self.max_ver and not (self.min_inclusive and self.max_inclusive):
                return True
        return False

    def intersect(self, other: VersionInterval) -> Optional[VersionInterval]:
        if self.min_ver is None:
            new_min = other.min_ver
            new_min_inc = other.min_inclusive
        elif other.min_ver is None:
            new_min = self.min_ver
            new_min_inc = self.min_inclusive
        else:
            if self.min_ver > other.min_ver:
                new_min = self.min_ver
                new_min_inc = self.min_inclusive
            elif self.min_ver < other.min_ver:
                new_min = other.min_ver
                new_min_inc = other.min_inclusive
            else:
                new_min = self.min_ver
                new_min_inc = self.min_inclusive and other.min_inclusive

        if self.max_ver is None:
            new_max = other.max_ver
            new_max_inc = other.max_inclusive
        elif other.max_ver is None:
            new_max = self.max_ver
            new_max_inc = self.max_inclusive
        else:
            if self.max_ver < other.max_ver:
                new_max = self.max_ver
                new_max_inc = self.max_inclusive
            elif self.max_ver > other.max_ver:
                new_max = other.max_ver
                new_max_inc = other.max_inclusive
            else:
                new_max = self.max_ver
                new_max_inc = self.max_inclusive and other.max_inclusive

        res = VersionInterval(new_min, new_min_inc, new_max, new_max_inc)
        if res.is_empty():
            return None
        return res

    def complement(self) -> Tuple[VersionInterval, ...]:
        if self.min_ver is None and self.max_ver is None:
            return ()
        res = []
        if self.min_ver is not None:
            res.append(VersionInterval(None, True, self.min_ver, not self.min_inclusive))
        if self.max_ver is not None:
            res.append(VersionInterval(self.max_ver, not self.max_inclusive, None, True))
        return tuple(res)

    def __str__(self) -> str:
        if self.min_ver is None and self.max_ver is None:
            return "*"
        if (
            self.min_ver is not None
            and self.max_ver is not None
            and self.min_ver == self.max_ver
            and self.min_inclusive
            and self.max_inclusive
        ):
            return f"={self.min_ver}"
        parts = []
        if self.min_ver is not None:
            op = ">=" if self.min_inclusive else ">"
            parts.append(f"{op}{self.min_ver}")
        if self.max_ver is not None:
            op = "<=" if self.max_inclusive else "<"
            parts.append(f"{op}{self.max_ver}")
        return ", ".join(parts)


@dataclass(frozen=True)
class VersionRange:
    intervals: Tuple[VersionInterval, ...]

    @classmethod
    def empty(cls) -> VersionRange:
        return cls(())

    @classmethod
    def any(cls) -> VersionRange:
        return cls((VersionInterval(None, True, None, True),))

    @classmethod
    def exact(cls, v: SemVer) -> VersionRange:
        return cls((VersionInterval(v, True, v, True),))

    @classmethod
    def parse(cls, spec: str) -> VersionRange:
        spec = spec.strip()
        if not spec or spec == "*":
            return cls.any()
        if spec.lower() == "none":
            return cls.empty()

        if spec.startswith("^"):
            v = SemVer.parse(spec[1:])
            if v.major > 0:
                upper = v.next_major()
            elif v.minor > 0:
                upper = v.next_minor()
            else:
                upper = v.next_patch()
            return cls((VersionInterval(v, True, upper, False),))

        if spec.startswith("~"):
            v = SemVer.parse(spec[1:])
            upper = v.next_minor()
            return cls((VersionInterval(v, True, upper, False),))

        if spec.startswith("==") or spec.startswith("="):
            v_str = spec.lstrip("=")
            v = SemVer.parse(v_str)
            return cls.exact(v)

        parts = [p.strip() for p in spec.split(",") if p.strip()]
        min_v: Optional[SemVer] = None
        min_inc = True
        max_v: Optional[SemVer] = None
        max_inc = False

        for p in parts:
            if p.startswith(">="):
                v = SemVer.parse(p[2:])
                if min_v is None or v > min_v:
                    min_v = v
                    min_inc = True
            elif p.startswith(">"):
                v = SemVer.parse(p[1:])
                if min_v is None or v >= min_v:
                    min_v = v
                    min_inc = False
            elif p.startswith("<="):
                v = SemVer.parse(p[2:])
                if max_v is None or v < max_v:
                    max_v = v
                    max_inc = True
            elif p.startswith("<"):
                v = SemVer.parse(p[1:])
                if max_v is None or v <= max_v:
                    max_v = v
                    max_inc = False
            elif re.match(r"^\d+\.\d+\.\d+", p):
                v = SemVer.parse(p)
                return cls.exact(v)
            else:
                raise ValueError(f"Unsupported version constraint: {p}")

        iv = VersionInterval(min_v, min_inc, max_v, max_inc)
        if iv.is_empty():
            return cls.empty()
        return cls((iv,))

    def contains(self, v: SemVer) -> bool:
        return any(iv.contains(v) for iv in self.intervals)

    def is_empty(self) -> bool:
        return len(self.intervals) == 0

    def is_any(self) -> bool:
        return len(self.intervals) == 1 and self.intervals[0].min_ver is None and self.intervals[0].max_ver is None

    def intersect(self, other: VersionRange) -> VersionRange:
        new_intervals = []
        for iv1 in self.intervals:
            for iv2 in other.intervals:
                inter = iv1.intersect(iv2)
                if inter is not None:
                    new_intervals.append(inter)
        return VersionRange(tuple(new_intervals))

    def complement(self) -> VersionRange:
        if self.is_empty():
            return VersionRange.any()
        if self.is_any():
            return VersionRange.empty()
        res = VersionRange.any()
        for iv in self.intervals:
            iv_comp = VersionRange(iv.complement())
            res = res.intersect(iv_comp)
        return res

    def allows_any(self, versions: List[SemVer]) -> bool:
        return any(self.contains(v) for v in versions)

    def matching_versions(self, versions: List[SemVer]) -> List[SemVer]:
        return [v for v in versions if self.contains(v)]

    def __str__(self) -> str:
        if self.is_empty():
            return "none"
        return " || ".join(str(iv) for iv in self.intervals)


class Relation(enum.Enum):
    SATISFIED = "satisfied"
    CONTRADICTED = "contradicted"
    INCONCLUSIVE = "inconclusive"


@dataclass(frozen=True)
class Term:
    package: str
    version_range: VersionRange
    is_positive: bool

    def invert(self) -> Term:
        return Term(self.package, self.version_range, not self.is_positive)

    def relation(self, assigned_range: Optional[VersionRange], available_versions: List[SemVer]) -> Relation:
        if assigned_range is None:
            return Relation.INCONCLUSIVE

        if assigned_range.is_empty():
            return Relation.CONTRADICTED if self.is_positive else Relation.SATISFIED

        assigned_versions = [v for v in available_versions if assigned_range.contains(v)]
        if not assigned_versions:
            return Relation.CONTRADICTED if self.is_positive else Relation.SATISFIED

        matching = [v for v in assigned_versions if self.version_range.contains(v)]

        if self.is_positive:
            if len(matching) == len(assigned_versions):
                return Relation.SATISFIED
            elif len(matching) == 0:
                return Relation.CONTRADICTED
            else:
                return Relation.INCONCLUSIVE
        else:
            if len(matching) == 0:
                return Relation.SATISFIED
            elif len(matching) == len(assigned_versions):
                return Relation.CONTRADICTED
            else:
                return Relation.INCONCLUSIVE

    def __str__(self) -> str:
        prefix = "" if self.is_positive else "not "
        return f"{prefix}{self.package} ({self.version_range})"


class IncompatibilityKind(enum.Enum):
    ROOT = "root"
    DEPENDENCY = "dependency"
    NO_VERSIONS = "no_versions"
    DERIVED = "derived"


@dataclass
class Incompatibility:
    id: int
    terms: List[Term]
    kind: IncompatibilityKind
    cause: Optional[Tuple[Incompatibility, Incompatibility]] = None
    description: str = ""

    def __str__(self) -> str:
        if self.description:
            return f"[{self.id}] {self.description}"
        terms_str = " and ".join(str(t) for t in self.terms)
        return f"[{self.id}] Incompatible: {terms_str}"


@dataclass
class Assignment:
    package: str
    allowed_range: VersionRange
    is_decision: bool
    decision_level: int
    cause: Optional[Incompatibility]
    decision_version: Optional[SemVer] = None

    def __str__(self) -> str:
        kind = f"Decision={self.decision_version}" if self.is_decision else f"Derivation({self.allowed_range})"
        cause_str = f" via [{self.cause.id}]" if self.cause else ""
        return f"L{self.decision_level}: {self.package} {kind}{cause_str}"


class PartialSolution:
    def __init__(self) -> None:
        self.assignments: List[Assignment] = []
        self.decision_level: int = 0
        self._package_ranges: Dict[str, VersionRange] = {}

    def decide(self, package: str, version: SemVer) -> None:
        self.decision_level += 1
        r = VersionRange.exact(version)
        assign = Assignment(
            package=package,
            allowed_range=r,
            is_decision=True,
            decision_level=self.decision_level,
            cause=None,
            decision_version=version,
        )
        self.assignments.append(assign)
        self._recompute_ranges()

    def derive(self, package: str, allowed_range: VersionRange, cause: Incompatibility) -> None:
        assign = Assignment(
            package=package,
            allowed_range=allowed_range,
            is_decision=False,
            decision_level=self.decision_level,
            cause=cause,
        )
        self.assignments.append(assign)
        self._recompute_ranges()

    def backjump(self, target_level: int) -> None:
        self.assignments = [a for a in self.assignments if a.decision_level <= target_level]
        self.decision_level = target_level
        self._recompute_ranges()

    def _recompute_ranges(self) -> None:
        self._package_ranges.clear()
        for a in self.assignments:
            if a.package not in self._package_ranges:
                self._package_ranges[a.package] = a.allowed_range
            else:
                self._package_ranges[a.package] = self._package_ranges[a.package].intersect(a.allowed_range)

    def current_range(self, package: str) -> Optional[VersionRange]:
        return self._package_ranges.get(package)

    def decided_version(self, package: str) -> Optional[SemVer]:
        for a in reversed(self.assignments):
            if a.package == package and a.is_decision:
                return a.decision_version
        return None

    def packages(self) -> Set[str]:
        return set(self._package_ranges.keys())

    def decision_level_for(self, term: Term, available_versions: List[SemVer]) -> int:
        cum_range = VersionRange.any()
        for a in self.assignments:
            if a.package == term.package:
                cum_range = cum_range.intersect(a.allowed_range)
                if term.relation(cum_range, available_versions) == Relation.SATISFIED:
                    return a.decision_level
        return 0


class PackageRegistry:
    def __init__(self) -> None:
        self._versions: Dict[str, List[SemVer]] = {}
        self._dependencies: Dict[Tuple[str, SemVer], Dict[str, VersionRange]] = {}

    def add_package_version(self, package: str, version_str: str, dependencies: Optional[Dict[str, str]] = None) -> None:
        v = SemVer.parse(version_str)
        if package not in self._versions:
            self._versions[package] = []
        if v not in self._versions[package]:
            self._versions[package].append(v)
            self._versions[package].sort(reverse=True)

        dep_ranges = {}
        if dependencies:
            for dep_pkg, dep_spec in dependencies.items():
                dep_ranges[dep_pkg] = VersionRange.parse(dep_spec)
        self._dependencies[(package, v)] = dep_ranges

    def versions(self, package: str) -> List[SemVer]:
        return self._versions.get(package, [])

    def dependencies(self, package: str, version: SemVer) -> Dict[str, VersionRange]:
        return self._dependencies.get((package, version), {})


class PubGrubResolutionError(Exception):
    def __init__(self, message: str, derivation_tree: Optional[Incompatibility] = None) -> None:
        super().__init__(message)
        self.derivation_tree = derivation_tree


class PubGrubSolver:
    def __init__(self, registry: PackageRegistry) -> None:
        self.registry = registry
        self.incompatibilities: List[Incompatibility] = []
        self.partial_solution = PartialSolution()
        self._next_id = 1
        # Metrics
        self.num_decisions = 0
        self.num_derivations = 0
        self.num_conflicts = 0
        self.num_learned_clauses = 0
        self.num_backjumps = 0

    def _alloc_id(self) -> int:
        i = self._next_id
        self._next_id += 1
        return i

    def add_incompatibility(
        self,
        terms: List[Term],
        kind: IncompatibilityKind,
        cause: Optional[Tuple[Incompatibility, Incompatibility]] = None,
        description: str = "",
    ) -> Incompatibility:
        inc = Incompatibility(
            id=self._alloc_id(),
            terms=terms,
            kind=kind,
            cause=cause,
            description=description,
        )
        self.incompatibilities.append(inc)
        return inc

    def unit_propagation(self) -> Optional[Incompatibility]:
        changed = True
        while changed:
            changed = False
            for inc in list(self.incompatibilities):
                res = self._check_incompatibility(inc)
                if res == Relation.SATISFIED:
                    self.num_conflicts += 1
                    return inc
                elif isinstance(res, Term):
                    if res.is_positive:
                        forced_range = res.version_range.complement()
                    else:
                        forced_range = res.version_range

                    curr = self.partial_solution.current_range(res.package)
                    if curr is None:
                        self.partial_solution.derive(res.package, forced_range, inc)
                        self.num_derivations += 1
                        changed = True
                        break
                    else:
                        inter = curr.intersect(forced_range)
                        matching = inter.matching_versions(self.registry.versions(res.package))
                        curr_matching = curr.matching_versions(self.registry.versions(res.package))
                        if len(matching) < len(curr_matching):
                            self.partial_solution.derive(res.package, forced_range, inc)
                            self.num_derivations += 1
                            changed = True
                            if inter.is_empty() or len(matching) == 0:
                                self.num_conflicts += 1
                                return inc
                            break
        return None

    def _check_incompatibility(self, inc: Incompatibility) -> Any:
        satisfied_terms = []
        inconclusive_terms = []
        contradicted_terms = []

        for term in inc.terms:
            versions = self.registry.versions(term.package)
            assigned_range = self.partial_solution.current_range(term.package)
            rel = term.relation(assigned_range, versions)
            if rel == Relation.SATISFIED:
                satisfied_terms.append(term)
            elif rel == Relation.CONTRADICTED:
                contradicted_terms.append(term)
            else:
                inconclusive_terms.append(term)

        if len(contradicted_terms) > 0:
            return Relation.CONTRADICTED

        if len(inconclusive_terms) == 0:
            return Relation.SATISFIED

        if len(inconclusive_terms) == 1 and len(satisfied_terms) == len(inc.terms) - 1:
            return inconclusive_terms[0]

        return Relation.INCONCLUSIVE

    def resolve_conflict(self, conflict: Incompatibility) -> int:
        current_inc = conflict

        while True:
            term_levels = {}
            for t in current_inc.terms:
                versions = self.registry.versions(t.package)
                lvl = self.partial_solution.decision_level_for(t, versions)
                term_levels[t] = lvl

            max_level = max(term_levels.values()) if term_levels else 0
            if max_level == 0:
                return 0

            terms_at_max = [t for t, lvl in term_levels.items() if lvl == max_level]

            if len(terms_at_max) <= 1:
                break

            latest_assignment = None
            matching_term = None
            for a in reversed(self.partial_solution.assignments):
                for t in terms_at_max:
                    if a.package == t.package:
                        latest_assignment = a
                        matching_term = t
                        break
                if latest_assignment is not None:
                    break

            if latest_assignment is None or latest_assignment.cause is None:
                break

            prior_inc = latest_assignment.cause
            new_terms = [t for t in current_inc.terms if t.package != matching_term.package]
            for pt in prior_inc.terms:
                if pt.package != matching_term.package:
                    if not any(t.package == pt.package for t in new_terms):
                        new_terms.append(pt)

            self.num_learned_clauses += 1
            current_inc = self.add_incompatibility(
                terms=new_terms,
                kind=IncompatibilityKind.DERIVED,
                cause=(current_inc, prior_inc),
                description=f"Derived from [{current_inc.id}] and [{prior_inc.id}]",
            )

        remaining_levels = [lvl for t, lvl in term_levels.items() if lvl < max_level]
        backjump_level = max(remaining_levels) if remaining_levels else 0

        self.num_backjumps += 1
        self.partial_solution.backjump(backjump_level)

        if current_inc not in self.incompatibilities:
            self.incompatibilities.append(current_inc)

        return backjump_level

    def solve(self, root_package: str, root_version: SemVer) -> Dict[str, SemVer]:
        if root_package not in self.registry._versions:
            self.registry.add_package_version(root_package, str(root_version))

        root_term = Term(root_package, VersionRange.exact(root_version), is_positive=False)
        self.add_incompatibility(
            terms=[root_term],
            kind=IncompatibilityKind.ROOT,
            description=f"Root requirement {root_package} == {root_version}",
        )

        while True:
            conflict = self.unit_propagation()
            while conflict is not None:
                if self.partial_solution.decision_level == 0:
                    explanation = self.explain_failure(conflict)
                    raise PubGrubResolutionError(explanation, derivation_tree=conflict)

                backjump_lvl = self.resolve_conflict(conflict)
                conflict = self.unit_propagation()

            next_pkg = self._choose_package()
            if next_pkg is None:
                solution: Dict[str, SemVer] = {}
                for pkg in self.partial_solution.packages():
                    ver = self.partial_solution.decided_version(pkg)
                    if ver is not None:
                        solution[pkg] = ver
                return solution

            target_range = self.partial_solution.current_range(next_pkg)
            assert target_range is not None
            available = self.registry.versions(next_pkg)
            candidates = target_range.matching_versions(available)

            if not candidates:
                self.add_incompatibility(
                    terms=[Term(next_pkg, target_range, is_positive=True)],
                    kind=IncompatibilityKind.NO_VERSIONS,
                    description=f"{next_pkg} has no versions matching {target_range}",
                )
                continue

            chosen_version = candidates[0]
            self.partial_solution.decide(next_pkg, chosen_version)
            self.num_decisions += 1

            deps = self.registry.dependencies(next_pkg, chosen_version)
            for dep_pkg, dep_range in deps.items():
                self.add_incompatibility(
                    terms=[
                        Term(next_pkg, VersionRange.exact(chosen_version), is_positive=True),
                        Term(dep_pkg, dep_range, is_positive=False),
                    ],
                    kind=IncompatibilityKind.DEPENDENCY,
                    description=f"{next_pkg} ({chosen_version}) requires {dep_pkg} ({dep_range})",
                )

    def _choose_package(self) -> Optional[str]:
        candidates = []
        for pkg in sorted(self.partial_solution.packages()):
            if self.partial_solution.decided_version(pkg) is None:
                r = self.partial_solution.current_range(pkg)
                if r is not None and not r.is_empty():
                    candidates.append(pkg)
        if not candidates:
            return None
        candidates.sort(
            key=lambda p: (
                len(self.partial_solution.current_range(p).matching_versions(self.registry.versions(p))),
                p,
            )
        )
        return candidates[0]

    def explain_failure(self, root_conflict: Incompatibility) -> str:
        lines = []
        lines.append("Dependency resolution failed:")
        visited = set()
        step_num = 1

        def traverse(inc: Incompatibility) -> None:
            nonlocal step_num
            if inc.id in visited:
                return
            visited.add(inc.id)
            if inc.cause is not None:
                c1, c2 = inc.cause
                traverse(c1)
                traverse(c2)
                lines.append(f"  ({step_num}) Because {c1.description} and {c2.description}, {inc.description}.")
                step_num += 1
            else:
                # A leaf incompatibility (dependency or no-versions) is only the last
                # fact needed for the contradiction. Walk the trail causes of each
                # package it mentions so the earlier facts that made its terms true
                # are listed first.
                for t in inc.terms:
                    for a in self.partial_solution.assignments:
                        if a.package == t.package and a.cause is not None:
                            traverse(a.cause)
                if inc.description:
                    lines.append(f"  * {inc.description}")

        traverse(root_conflict)
        lines.append("  These facts cannot all hold, so no version set satisfies the root requirement.")
        return "\n".join(lines)
