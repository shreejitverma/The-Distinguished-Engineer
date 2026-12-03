#!/usr/bin/env python3
"""Walkthrough probes for the PubGrub capstone note.

Each section prints the facts that one step of the note quotes, so every
output block in the note is copied from expected/<platform>.txt.
Every assert below fails if the mechanism it describes is removed.
"""

from __future__ import annotations

from resolver import (
    Incompatibility,
    IncompatibilityKind,
    PackageRegistry,
    PartialSolution,
    PubGrubResolutionError,
    PubGrubSolver,
    Relation,
    SemVer,
    Term,
    VersionRange,
)


def w1_interval_algebra() -> None:
    print("=== Walkthrough 1: Interval Algebra and Caret Rules ===")
    r = VersionRange.parse("^1.2.0")
    print("Caret:", r)
    print("Contains 1.2.5:", r.contains(SemVer.parse("1.2.5")))
    print("Contains 2.0.0:", r.contains(SemVer.parse("2.0.0")))
    assert r.contains(SemVer.parse("1.2.5")) and not r.contains(SemVer.parse("2.0.0"))
    comp = VersionRange.exact(SemVer.parse("1.5.0")).complement()
    print("Complement of =1.5.0:", comp)
    assert not comp.contains(SemVer.parse("1.5.0")) and comp.contains(SemVer.parse("1.4.9"))
    for spec in ("^1.2.3", "^0.2.3", "^0.0.3"):
        print(f"{spec} parses to: {VersionRange.parse(spec)}")
    assert str(VersionRange.parse("^0.2.3")) == ">=0.2.3, <0.3.0"
    assert str(VersionRange.parse("^0.0.3")) == ">=0.0.3, <0.0.4"
    try:
        VersionRange.parse("^0.2")
    except ValueError as exc:
        print("Partial version ^0.2 raises ValueError:", exc)
    else:
        raise AssertionError("partial versions must be rejected by this parser")
    a10 = SemVer.parse("1.0.0-alpha.10")
    a2 = SemVer.parse("1.0.0-alpha.2")
    print("1.0.0-alpha.10 < 1.0.0-alpha.2 (lexical in this lab):", a10 < a2)
    assert a10 < a2
    leak = VersionRange.parse("^1.0.0").contains(SemVer.parse("1.0.1-alpha"))
    print("^1.0.0 contains 1.0.1-alpha (no pre-release gate):", leak)
    assert leak
    below = VersionRange.parse("^1.0.0").contains(SemVer.parse("1.0.0-alpha"))
    print("^1.0.0 contains 1.0.0-alpha:", below)
    assert not below
    print()


def w2_relations() -> None:
    print("=== Walkthrough 2: Three-Valued Term Relation ===")
    vers = [SemVer.parse("1.0.0"), SemVer.parse("1.1.0"), SemVer.parse("2.0.0")]
    t = Term("foo", VersionRange.parse("^1.0.0"), is_positive=True)
    cases = [
        ("No assignment", None),
        ("Assigned ^1.0.0", VersionRange.parse("^1.0.0")),
        ("Assigned =2.0.0", VersionRange.exact(SemVer.parse("2.0.0"))),
        ("Assigned >=1.0.0", VersionRange.parse(">=1.0.0")),
    ]
    got = {}
    for label, rng in cases:
        rel = t.relation(rng, vers)
        got[label] = rel
        print(f"{label}: {rel.name}")
    assert got["Assigned ^1.0.0"] == Relation.SATISFIED
    assert got["Assigned =2.0.0"] == Relation.CONTRADICTED
    assert got["Assigned >=1.0.0"] == Relation.INCONCLUSIVE
    # The relation depends on the registry: with 2.0.0 unpublished, >=1.0.0 is SATISFIED.
    only_1x = vers[:2]
    rel = t.relation(VersionRange.parse(">=1.0.0"), only_1x)
    print("Assigned >=1.0.0 with 2.0.0 unpublished:", rel.name)
    assert rel == Relation.SATISFIED
    print()


def w3_trail() -> None:
    print("=== Walkthrough 3: Decisions, Derivations, and Backjump ===")
    trail = PartialSolution()
    trail.decide("root", SemVer.parse("1.0.0"))
    print("Level after decide root:", trail.decision_level)
    inc = Incompatibility(
        1,
        [
            Term("root", VersionRange.exact(SemVer.parse("1.0.0")), True),
            Term("dep", VersionRange.parse("^1.0.0"), False),
        ],
        IncompatibilityKind.DEPENDENCY,
        description="root requires dep ^1.0.0",
    )
    trail.derive("dep", VersionRange.parse("^1.0.0"), inc)
    print("Dep range:", trail.current_range("dep"))
    print("Trail length:", len(trail.assignments))
    trail.backjump(0)
    print("Trail length after backjump(0):", len(trail.assignments))
    assert len(trail.assignments) == 0 and trail.decision_level == 0

    reg = PackageRegistry()
    reg.add_package_version("root", "1.0.0", {"dep": "^1.0.0"})
    reg.add_package_version("dep", "1.1.0")
    reg.add_package_version("dep", "1.0.0")
    solver = PubGrubSolver(reg)
    sol = solver.solve("root", SemVer.parse("1.0.0"))
    print("Final trail of a two-package solve:")
    for a in solver.partial_solution.assignments:
        print("  " + str(a))
    levels = {a.package: a.decision_level for a in solver.partial_solution.assignments if a.is_decision}
    print("Decision level of root:", levels["root"], "| of dep:", levels["dep"])
    assert levels["root"] == 1 and levels["dep"] == 2
    assert str(sol["dep"]) == "1.1.0"
    print()


def w4_unit_propagation() -> None:
    print("=== Walkthrough 4: Unit Propagation on the Root Incompatibility ===")
    reg = PackageRegistry()
    reg.add_package_version("root", "1.0.0", {"dep": "^1.0.0"})
    reg.add_package_version("dep", "1.0.0")
    solver = PubGrubSolver(reg)
    root_term = Term("root", VersionRange.exact(SemVer.parse("1.0.0")), is_positive=False)
    solver.add_incompatibility(terms=[root_term], kind=IncompatibilityKind.ROOT)
    conflict = solver.unit_propagation()
    print("Conflict:", conflict)
    print("Root range deduced:", solver.partial_solution.current_range("root"))
    print("Derivations count:", solver.num_derivations)
    assert conflict is None and solver.num_derivations == 1
    print()


def w5_predict_the_output() -> None:
    print("=== Walkthrough 5: Predict-the-Output Registry (app, alpha, beta, shared) ===")
    reg = PackageRegistry()
    reg.add_package_version("app", "1.0.0", {"alpha": "^1.0.0", "beta": "^1.0.0"})
    reg.add_package_version("alpha", "1.1.0", {"shared": "=2.0.0"})
    reg.add_package_version("alpha", "1.0.0", {"shared": "=1.0.0"})
    reg.add_package_version("beta", "1.0.0", {"shared": "=1.0.0"})
    reg.add_package_version("shared", "1.0.0")
    reg.add_package_version("shared", "2.0.0")
    solver = PubGrubSolver(reg)
    sol = solver.solve("app", SemVer.parse("1.0.0"))
    for pkg in sorted(sol):
        print(f"  {pkg}: {sol[pkg]}")
    print(
        f"decisions={solver.num_decisions}, derivations={solver.num_derivations}, "
        f"conflicts={solver.num_conflicts}, learned_clauses={solver.num_learned_clauses}, "
        f"backjumps={solver.num_backjumps}"
    )
    assert str(sol["alpha"]) == "1.0.0" and str(sol["shared"]) == "1.0.0"
    assert solver.num_conflicts == 1
    print()


def w6_cycle() -> None:
    print("=== Walkthrough 6: A Dependency Cycle Resolves ===")
    reg = PackageRegistry()
    reg.add_package_version("app", "1.0.0", {"lib-x": ">=1.0.0"})
    reg.add_package_version("lib-x", "1.0.0", {"lib-y": ">=1.0.0"})
    reg.add_package_version("lib-y", "1.0.0", {"lib-x": ">=1.0.0"})
    solver = PubGrubSolver(reg)
    sol = solver.solve("app", SemVer.parse("1.0.0"))
    for pkg in sorted(sol):
        print(f"  {pkg}: {sol[pkg]}")
    print(f"decisions={solver.num_decisions}, conflicts={solver.num_conflicts}")
    assert str(sol["lib-x"]) == "1.0.0" and str(sol["lib-y"]) == "1.0.0"
    print()


# Registries transcribed from the worked examples in the Dart pub solver specification
# (doc/solver.md, Examples section). Each entry is (package, version, dependencies).
SPEC_EXAMPLES = {
    "Avoiding Conflict During Decision Making": (
        [
            ("root", "1.0.0", {"foo": "^1.0.0", "bar": "^1.0.0"}),
            ("foo", "1.1.0", {"bar": "^2.0.0"}),
            ("foo", "1.0.0", {}),
            ("bar", "1.0.0", {}),
            ("bar", "1.1.0", {}),
            ("bar", "2.0.0", {}),
        ],
        {"root": "1.0.0", "foo": "1.0.0", "bar": "1.1.0"},
    ),
    "Performing Conflict Resolution": (
        [
            ("root", "1.0.0", {"foo": ">=1.0.0"}),
            ("foo", "2.0.0", {"bar": "^1.0.0"}),
            ("foo", "1.0.0", {}),
            ("bar", "1.0.0", {"foo": "^1.0.0"}),
        ],
        {"root": "1.0.0", "foo": "1.0.0"},
    ),
    "Conflict Resolution With a Partial Satisfier": (
        [
            ("root", "1.0.0", {"foo": "^1.0.0", "target": "^2.0.0"}),
            ("foo", "1.1.0", {"left": "^1.0.0", "right": "^1.0.0"}),
            ("foo", "1.0.0", {}),
            ("left", "1.0.0", {"shared": ">=1.0.0"}),
            ("right", "1.0.0", {"shared": "<2.0.0"}),
            ("shared", "2.0.0", {}),
            ("shared", "1.0.0", {"target": "^1.0.0"}),
            ("target", "2.0.0", {}),
            ("target", "1.0.0", {}),
        ],
        {"root": "1.0.0", "foo": "1.0.0", "target": "2.0.0"},
    ),
    "Linear Error Reporting": (
        [
            ("root", "1.0.0", {"foo": "^1.0.0", "baz": "^1.0.0"}),
            ("foo", "1.0.0", {"bar": "^2.0.0"}),
            ("bar", "2.0.0", {"baz": "^3.0.0"}),
            ("baz", "1.0.0", {}),
            ("baz", "3.0.0", {}),
        ],
        None,
    ),
    "Branching Error Reporting": (
        [
            ("root", "1.0.0", {"foo": "^1.0.0"}),
            ("foo", "1.0.0", {"a": "^1.0.0", "b": "^1.0.0"}),
            ("foo", "1.1.0", {"x": "^1.0.0", "y": "^1.0.0"}),
            ("a", "1.0.0", {"b": "^2.0.0"}),
            ("b", "1.0.0", {}),
            ("b", "2.0.0", {}),
            ("x", "1.0.0", {"y": "^2.0.0"}),
            ("y", "1.0.0", {}),
            ("y", "2.0.0", {}),
        ],
        None,
    ),
}


class LivelockSuspected(Exception):
    pass


class BudgetedSolver(PubGrubSolver):
    """PubGrubSolver that stops when it adds the same NO_VERSIONS clause too often.

    The unmodified solver never terminates on one of the specification examples, so the
    walkthrough bounds it instead of hanging.
    """

    LIMIT = 50

    def __init__(self, registry: PackageRegistry) -> None:
        super().__init__(registry)
        self.no_versions_seen: dict[str, int] = {}

    def add_incompatibility(self, terms, kind, cause=None, description=""):  # type: ignore[no-untyped-def]
        if kind == IncompatibilityKind.NO_VERSIONS:
            n = self.no_versions_seen.get(description, 0) + 1
            self.no_versions_seen[description] = n
            if n > self.LIMIT:
                raise LivelockSuspected(description)
        return super().add_incompatibility(terms, kind, cause, description)


def w7_spec_examples() -> None:
    print("=== Walkthrough 7: The Dart Specification Examples Through This Solver ===")
    for name, (packages, expected) in SPEC_EXAMPLES.items():
        reg = PackageRegistry()
        for pkg, ver, deps in packages:
            reg.add_package_version(pkg, ver, deps)
        solver = BudgetedSolver(reg)
        try:
            sol = solver.solve("root", SemVer.parse("1.0.0"))
            got = {k: str(v) for k, v in sol.items()}
            outcome = "solved " + ", ".join(f"{k} {got[k]}" for k in sorted(got))
            matches = got == expected
        except PubGrubResolutionError:
            outcome = "unsatisfiable"
            matches = expected is None
        except LivelockSuspected as exc:
            outcome = f"no termination: added '{exc}' more than {BudgetedSolver.LIMIT} times"
            matches = False
        counters = (
            f"decisions={solver.num_decisions}, conflicts={solver.num_conflicts}, "
            f"learned_clauses={solver.num_learned_clauses}, backjumps={solver.num_backjumps}"
        )
        print(f"{name}: {outcome}")
        print(f"  spec outcome reproduced: {matches}")
        print(f"  {counters}")
    print()


def main() -> None:
    w1_interval_algebra()
    w2_relations()
    w3_trail()
    w4_unit_propagation()
    w5_predict_the_output()
    w6_cycle()
    w7_spec_examples()
    print("WALKTHROUGH COMPLETE.")


if __name__ == "__main__":
    main()
